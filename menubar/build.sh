#!/bin/sh
# Clot menu-bar packaging (macOS, Blood 0.0.22).
#   menubar/build.sh [--output /absolute/path/Clot.app]
#   menubar/build.sh --test
#   menubar/build.sh --experimental [--output /absolute/path/Clot.app]
#   menubar/build.sh --preview [--output /absolute/path/Clot.app]
#   menubar/build.sh --popover [--output /absolute/path/Clot.app]
set -eu
umask 022
BLOOD=0.0.22
ID=local.clot.menubar
MACOS=13.0
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
EXPERIMENT=0
PREVIEW=0
POPOVER=0
VERSION=0.8.6 BUILD=86
MODE=build OUT= WORK= STAGE= NEW= BACKUP= PARENT=

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--experimental | --preview | --popover] [--output /absolute/path/Clot.app] | %s --test\n' "$0" "$0" >&2; exit 2; }
signals() { trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM; }
cleanup() {
    s=$?; trap - EXIT HUP INT TERM
    [ -z "$NEW" ] || rm -rf -- "$NEW" 2>/dev/null || true
    if [ -n "$BACKUP" ]; then
        if [ -d "$BACKUP/previous" ]; then
            if [ -n "$OUT" ] && [ ! -e "$OUT" ] && [ ! -L "$OUT" ] && mv "$BACKUP/previous" "$OUT" 2>/dev/null; then rm -rf -- "$BACKUP" 2>/dev/null || true
            else printf 'warning: previous bundle preserved at %s\n' "$BACKUP/previous" >&2; fi
        else rm -rf -- "$BACKUP" 2>/dev/null || true; fi
    fi
    [ -z "$WORK" ] || rm -rf -- "$WORK" 2>/dev/null || true
    exit "$s"
}
trap cleanup EXIT; signals

make_work() {
    t=${TMPDIR:-/tmp}
    case $t in /*) t=${t%/} ;; *) t=/tmp ;; esac
    [ -d "$t" ] || t=/tmp
    WORK=$(mktemp -d "$t/clot-menubar.XXXXXX") || die "mktemp failed under $t"
}
check_blood() {
    command -v blood >/dev/null 2>&1 || die "blood not found (need $BLOOD)"
    v=$(cd "$WORK" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood --version 2>&1) || die "blood --version failed"
    case $v in "blood $BLOOD"|"blood $BLOOD "*) ;; *) die "Blood $BLOOD required (found: $v)" ;; esac
}
run() { (cd "$STAGE" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET="$MACOS" "$@"); }
stage_build() {
    STAGE="$WORK/src"; mkdir "$STAGE"
    if [ "$PREVIEW" = 1 ]; then
        variant="menubar/experimental/launcher.blood"
        for unit in dashboard header design settings settings_model details details_model estimate estimate_model; do
            variant="$variant menubar/preview/$unit.blood"
        done
        if [ "$POPOVER" = 1 ]; then
            cp "$REPO/menubar/popover/notifications.m" "$REPO/menubar/popover/history_file.m" "$REPO/menubar/popover/review_file.m" "$STAGE/"
            variant="$variant menubar/preview/onboarding_model.blood"
            for unit in package content surface coach coach_model coach_view planner_model planner planner_view raw_level_model selection limit_watch_model guide controls preferences preferences_view window_presentation appearance appearance_model history history_model health_model insights_model history_store history_io history_protection history_navigation history_view insights insights_view trends_model trends_view load_model runtime_model charge_time_model charge_time power power_model pack_service pack_temperature pack_temperature_model capacity_reader live_power power_view departure_model cycles_model flow_model alerts alerts_model heat_model alerts_view reminder reminder_view reminder_model onboarding_view onboarding; do
                variant="$variant menubar/popover/$unit.blood"
            done
        else
            variant="$variant menubar/preview/package.blood"
        fi
    elif [ "$EXPERIMENT" = 1 ]; then
        variant="menubar/experimental/package.blood menubar/experimental/launcher.blood menubar/classic.blood"
    else
        variant="menubar/package.blood menubar/standard.blood menubar/classic.blood"
    fi
    if [ "$POPOVER" = 0 ]; then variant="$variant menubar/plain.blood"; fi
    for f in battery.blood power_sources.blood menubar/main.blood menubar/platform.blood menubar/presentation.blood menubar/state.blood $variant; do
        cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
    done
}
stage_panel() {
    STAGE="$WORK/panel"; mkdir "$STAGE"
    if [ "$POPOVER" = 1 ]; then
        cp "$REPO/menubar/experimental/panel/popover_package.blood" "$STAGE/package.blood"
        cp "$REPO/menubar/experimental/panel/dialog_theme.blood" "$STAGE/"
        mode=request
    else
        cp "$REPO/menubar/experimental/panel/package.blood" "$STAGE/package.blood"
        mode=classic_request
    fi
    for f in main choice limits safety dialog power powerui request_model "$mode"; do
        cp "$REPO/menubar/experimental/panel/$f.blood" "$STAGE/" || die "missing panel source: $f"
    done
    run blood check
    run blood lint
    run blood build --release -o "$WORK/out/ClotLimit"
    check_local_only "$WORK/out/ClotLimit" 0
    check_charge_boundary panel "$WORK/out/ClotLimit"
    nm -u "$WORK/out/ClotLimit" > "$WORK/panel-imports" || die "cannot inspect panel"
    if grep -Eq '_(IOService|IOConnect|AppleSMC|SMC|Authorization|setuid|seteuid|system$|execv|posix_spawn)' "$WORK/panel-imports"; then
        die "forbidden panel import"
    fi
    # Confirmation can only register, read, check and cancel. No posting, state
    # changes, delivery callbacks or background notification services.
    actual=$(awk '$NF ~ /^_notify_/ {print $NF}' "$WORK/panel-imports" | LC_ALL=C sort)
    [ "$actual" = "_notify_cancel
_notify_check
_notify_get_state
_notify_register_check" ] || die "unexpected panel notification imports"
}
# Only the popover preview can cross-check an external, view-only limit.
# Keep the fixed pmset bridge out of the parent and the charge-control panel.
stage_registration() {
    STAGE="$WORK/registration"; mkdir "$STAGE"
    source_dir="$REPO/menubar/experimental/registration"
    for unit in main.blood safety.blood package.blood registration.blood registration.c; do
        cp "$source_dir/$unit" "$STAGE/"
    done
    run blood check
    run blood lint
    reader="$WORK/out/ClotRegistration"
    run blood build --release -o "$reader"
    check_local_only "$reader" 0
    check_charge_boundary registration "$reader"
    nm -u "$reader" > "$WORK/registration-imports" || die "cannot inspect registration reader"
    if grep -Eq '_(IO[A-Z]|CFPreferences|SMJob|Authorization|notify_|setuid|seteuid|setgid|setegid|system$|popen|exec[vle]|posix_spawnp|fork|dlopen|objc_msgSend|NSTask)' "$WORK/registration-imports"; then
        die "unexpected registration reader import"
    fi
    grep -Eq '(^|[[:space:]])_posix_spawn$' "$WORK/registration-imports" || die "missing fixed registration query"
}
stage_test() {
    STAGE="$WORK/src"; mkdir "$STAGE"
    for f in battery.blood menubar/presentation.blood menubar/state.blood menubar/presentation_tests.blood menubar/state_tests.blood; do
        cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
    done
    printf 'Package {\n    name: "clot"\n    version: "0.1.0"\n    toolchain: "0.0.22"\n}\n' > "$STAGE/package.blood"
}
stage_cli_tests() {
    STAGE="$WORK/cli-tests"; mkdir "$STAGE"
    # Pure CLI tests only: no power_sources.blood, FFI manifest or live read capability.
    for f in battery.blood report.blood battery_tests.blood; do
        cp "$REPO/$f" "$STAGE/" || die "missing CLI test source: $f"
    done
    printf 'Package {\n    name: "clot"\n    version: "0.1.0"\n    toolchain: "0.0.22"\n}\n' > "$STAGE/package.blood"
}
check_plist() {
    p="$REPO/menubar/Info.plist"
    plutil -lint "$p" >/dev/null || die "invalid Info.plist"
    for kv in ATSApplicationFontsPath=Fonts CFBundleExecutable=Clot CFBundleIdentifier=local.clot.menubar CFBundlePackageType=APPL \
        CFBundleShortVersionString=0.4.0 CFBundleVersion=4 LSMinimumSystemVersion="$MACOS" \
        LSUIElement=true NSHighResolutionCapable=true; do
        got=$(plutil -extract "${kv%%=*}" raw -o - "$p" 2>/dev/null) || die "Info.plist missing ${kv%%=*}"
        [ "$got" = "${kv#*=}" ] || die "Info.plist ${kv%%=*}='$got' (want '${kv#*=}')"
    done
}
check_dest() {
    PARENT=${OUT%/*}; [ -n "$PARENT" ] || PARENT=/
    [ ! -L "$OUT" ] || die "refusing symlink output: $OUT"
    if [ -e "$OUT" ]; then
        p="$OUT/Contents/Info.plist"
        [ -d "$OUT" ] && [ ! -L "$OUT/Contents" ] && [ -f "$p" ] && [ ! -L "$p" ] || die "refusing foreign path: $OUT"
        id=$(plutil -extract CFBundleIdentifier raw -o - "$p" 2>/dev/null || true)
        ex=$(plutil -extract CFBundleExecutable raw -o - "$p" 2>/dev/null || true)
        [ "$id" = "$ID" ] && [ "$ex" = Clot ] || die "not an identified Clot menu-bar bundle: $OUT"
    fi
    { [ ! -e "$PARENT" ] || [ -d "$PARENT" ]; } && { [ ! -L "$PARENT" ] || [ -d "$PARENT" ]; } || die "output parent is not a usable directory: $PARENT"
}
# Inspect the full symbol table: linked-in Objective-C functions do not appear
# in nm -u. This catches accidental dependencies, not dynamic lookups.
check_local_only() {
    nm "$1" > "$WORK/symbols" || die "cannot inspect symbols: $1"
    [ -s "$WORK/symbols" ] || die "empty symbol table: $1"
    bad=$(awk -v history="$2" '
        {
            s = $NF
            sub(/^_+/, "", s)
            sub(/\$.*/, "", s)
            if (!history && s ~ /^clot_history_/) print $NF
            if (s ~ /^(socket|connect|connectx|getaddrinfo|sendto|recvfrom|nw_connection_.*|CFHTTPStream.*|CFReadStreamCreateForHTTPRequest)$/ ||
                $NF ~ /OBJC_CLASS_\$_(NSURLSession|NSURLConnection|NWConnection)$/) print $NF
        }
    ' "$WORK/symbols") || die "cannot scan symbols: $1"
    [ -z "$bad" ] || die "unexpected network or History symbols in $1: $bad"
}
charge_verdict() {
    LC_ALL=C /usr/bin/awk -v role="$1" -f "$SCRIPT_DIR/charge-boundary.awk" "$2"
}
check_charge_boundary() {
    charge_file="$WORK/charge-$1.strings"
    LC_ALL=C /usr/bin/strings -a "$2" > "$charge_file" || die "cannot inspect $1 charging markers"
    charge_verdict "$1" "$charge_file" || die "unexpected or missing $1 charging markers"
}
check_imports() {
    nm -u "$1" > "$WORK/nm" 2>"$WORK/nm.err" || die "nm -u failed: $(cat "$WORK/nm.err" 2>/dev/null)"
    awk 'NF { s=$NF; sub(/^_+/, "", s); print s }' "$WORK/nm" | LC_ALL=C sort -u > "$WORK/imports" || die "cannot parse nm output"
    [ -s "$WORK/imports" ] || die "nm -u reported no imports"
    for s in IOPSCopyPowerSourcesInfo IOPSCopyPowerSourcesList IOPSGetPowerSourceDescription IOPSGetProvidingPowerSourceType IOPSNotificationCreateRunLoopSource; do
        grep -Fqx "$s" "$WORK/imports" || die "missing required import: $s"
    done
    bad=$(awk -v preview="$PREVIEW" -v popover="$POPOVER" '
        BEGIN { ok = "^(IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource)$" }
        preview && /^(IOServiceMatching|IOServiceGetMatchingService|IORegistryEntryCreateCFProperty|IOObjectRelease)$/ { next }
        popover && /^(IOPSCopyExternalPowerAdapterDetails|IOServiceGetMatchingServices|IOIteratorNext|IOIteratorIsValid)$/ { next }
        $0 ~ /^IO/ && $0 !~ ok { print; next }
        !preview && /OBJC_CLASS_\$_(SMAppService|NSUserDefaults)$/ { print; next }
        !popover && /OBJC_CLASS_\$_UN(UserNotificationCenter|NotificationRequest|MutableNotificationContent|CalendarNotificationTrigger)$/ { print; next }
        $0 ~ /^(Authorization|SMJob|SMC|AppleSMC|mach_|task_)/ { print; next }
        $0 ~ /^(geteuid|getuid|seteuid|setuid|setreuid|setresuid)$/ { print; next }
        !popover && /^sysctlbyname$/ { print; next }
        !popover && /^(open|openat|rename|renameat|renamex_np|renameatx_np|link|linkat|unlink|unlinkat|fsync|fchmod|mkdir|stat|lstat|fstat|fstatat|read|pread|close|chmod)$/ { print }
    ' "$WORK/imports") || die "cannot scan imports"
    [ -z "$bad" ] || die "forbidden imports: $(echo $bad)"
}
stage_icons() {
    assets="$REPO/menubar/popover/assets"
    resources="$NEW/Contents/Resources"
    iconset="$WORK/Clot.iconset"
    iconutil -c iconset "$REPO/assets/Clot.icns" -o "$iconset" || die "cannot unpack Clot.icns"
    cp "$iconset/icon_32x32@2x.png" "$resources/ClotMark.png"
    cp "$iconset/icon_128x128.png" "$resources/ClotMark@2x.png"
    for name in ClotDrop ClotBolt ClotIdle; do
        sips -s format png -Z 25 "$assets/$name.svg" --out "$resources/$name.png" >/dev/null
        sips -s format png -Z 50 "$assets/$name.svg" --out "$resources/$name@2x.png" >/dev/null
    done
}
install() {
    check_dest
    mkdir -p "$PARENT" || die "cannot create $PARENT"
    NEW=$(mktemp -d "$PARENT/.clot-new.XXXXXX") || die "mktemp failed"
    mkdir -p "$NEW/Contents/MacOS"
    cp "$1" "$NEW/Contents/MacOS/Clot" || die "cannot copy executable"
    cp "$REPO/menubar/Info.plist" "$NEW/Contents/Info.plist" || die "cannot copy Info.plist"
    # AppKit loads the same process-local OpenMono faces in both executables.
    mkdir -p "$NEW/Contents/Resources/Fonts"
    for font in OpenMono-Regular.ttf OpenMono-SemiBold.ttf OFL.txt; do
        cp "$REPO/menubar/fonts/$font" "$NEW/Contents/Resources/Fonts/$font"
    done
    cp "$REPO/LICENSE" "$REPO/THIRD_PARTY_NOTICES.md" "$NEW/Contents/Resources/"
    # Finder icon: standard read-only monitor and Phase 10 popover; older previews unchanged.
    if [ "$POPOVER" = 1 ] || [ "$EXPERIMENT" = 0 ]; then
        cp "$REPO/assets/Clot.icns" "$NEW/Contents/Resources/Clot.icns" || die "missing icon: assets/Clot.icns"
        plutil -insert CFBundleIconFile -string Clot.icns "$NEW/Contents/Info.plist"
    fi
    if [ "$POPOVER" = 1 ]; then stage_icons; fi
    chmod 755 "$NEW/Contents/MacOS/Clot"
    if [ "$EXPERIMENT" = 1 ]; then
        panel="$NEW/Contents/MacOS/ClotLimit"
        cp "$WORK/out/ClotLimit" "$panel"
        chmod 755 "$panel"
        codesign --force --sign - --identifier "$ID.limit" --timestamp=none "$panel"
        codesign --verify --strict "$panel"
        plutil -replace CFBundleIdentifier -string "$ID" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleDisplayName -string "Clot Preview" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleShortVersionString -string "$VERSION" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleVersion -string "$BUILD" "$NEW/Contents/Info.plist"
    fi
    if [ "$POPOVER" = 1 ]; then
        registration="$NEW/Contents/MacOS/ClotRegistration"
        cp "$WORK/out/ClotRegistration" "$registration"
        chmod 755 "$registration"
        codesign --force --sign - --identifier "$ID.registration" --timestamp=none "$registration"
        codesign --verify --strict "$registration"
    fi
    codesign --force --sign - --identifier "$ID" --timestamp=none "$NEW" || die "ad-hoc codesign failed"
    codesign --verify --deep --strict --verbose=2 "$NEW" || die "codesign verify failed"
    check_dest
    trap '' HUP INT TERM
    if [ -e "$OUT" ]; then
        BACKUP=$(mktemp -d "$PARENT/.clot-old.XXXXXX") || die "mktemp failed"
        mv "$OUT" "$BACKUP/previous" || { rmdir "$BACKUP" 2>/dev/null || true; BACKUP=; die "cannot move old bundle aside"; }
    fi
    moved=0
    mv "$NEW" "$OUT" 2>/dev/null && { moved=1; NEW=; }
    if [ "$moved" = 1 ] && codesign --verify --strict "$OUT" >/dev/null 2>&1 && [ -x "$OUT/Contents/MacOS/Clot" ]; then
        [ -z "$BACKUP" ] || rm -rf -- "$BACKUP" 2>/dev/null || printf 'warning: old bundle left at %s\n' "$BACKUP" >&2
        BACKUP=; signals; return 0
    fi
    [ "$moved" = 0 ] || rm -rf -- "$OUT" 2>/dev/null || true
    signals
    die "install failed; previous bundle restored or preserved"
}

test_suite() {
    expected=$1
    run blood check
    run blood lint
    for pair in "dev --dev" "release --release"; do
        set -- $pair; label=$1; shift
        log="$WORK/$label.log"
        if ! run blood test "$@" --engine native >"$log" 2>&1; then cat "$log" >&2; die "offline $label tests failed"; fi
        cat "$log"
        grep -Eq "^ok .* passed=$expected failed=0 skipped=0 refused=0$" "$log" || die "offline $label tests did not pass exactly $expected with zero failures or skips"
    done
    printf 'offline tests passed: dev and release (%s each)\n' "$expected"
}
charge_expect() {
    charge_status=0
    printf '%s\n' "$3" > "$WORK/charge-fixture"
    charge_verdict "$2" "$WORK/charge-fixture" || charge_status=$?
    [ "$charge_status" = "$1" ] || die "unexpected $2 charge check result for fixture: $3"
}
test_charge_guard() {
    charge_panel='PowerUISmartChargeClient setMCLLimit:error:'
    charge_expect 0 parent 'Clot NSApplication'
    charge_expect 0 panel "$charge_panel"
    charge_query='/usr/bin/pmset
battlimit'
    charge_expect 0 registration "$charge_query"
    charge_expect 1 registration '/usr/bin/pmset'
    charge_expect 1 registration 'battlimit'
    charge_expect 1 registration "$charge_query
$charge_panel"
    charge_expect 1 parent "$charge_query"
    charge_expect 1 panel "$charge_panel
$charge_query"
    charge_expect 2 invalid 'Clot'
    charge_expect 1 parent ''
    charge_expect 1 panel 'PowerUISmartChargeClient'
    charge_expect 1 panel 'setMCLLimit:error:'
    for marker in PowerUI.framework PowerUISmartChargeClient getMCLLimitWithError: \
            isMCLSupported isMCLCurrentlyEnabled: setMCLLimit:error: availableChargeLimitsWithError:; do
        charge_expect 1 parent "Clot $marker"
    done
    for marker in temporarilyOverrideMCLTargetSoC:error: temporarilyDisableMCL: disableMCL enableMCL \
            ClotFixturePowerUIClient ClotTestChargeClient ClotTestSavedOnlyClient ClotStatusProbe \
            --saved-only AppleSMC; do
        charge_expect 1 panel "$charge_panel $marker"
        charge_expect 1 parent "Clot $marker"
    done
    printf 'Offline charging marker checks passed\n'
}
test_mode() {
    make_work; check_blood; stage_test
    test_charge_guard
    test_suite 44
    stage_cli_tests
    test_suite 23
    STAGE="$WORK/panel-tests"; mkdir "$STAGE"
    for f in choice limits safety; do
        cp "$REPO/menubar/experimental/panel/$f.blood" "$REPO/menubar/experimental/panel/${f}_tests.blood" "$STAGE/"
    done
    cp "$REPO/menubar/experimental/panel/request_model.blood" "$REPO/menubar/experimental/panel/request_tests.blood" "$STAGE/"
    sed '/^    entry:/d' "$REPO/menubar/experimental/panel/package.blood" > "$STAGE/package.blood"
    test_suite 48
    STAGE="$WORK/preview-tests"; mkdir "$STAGE"
    for f in details_model settings_model onboarding_model; do
        cp "$REPO/menubar/preview/$f.blood" "$REPO/menubar/preview/${f}_tests.blood" "$STAGE/"
    done
    cp "$REPO/menubar/popover/appearance_model.blood" "$REPO/menubar/popover/appearance_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/history_navigation.blood" "$REPO/menubar/popover/history_navigation_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/history_model.blood" "$REPO/menubar/popover/history_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/health_model.blood" "$REPO/menubar/popover/health_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/insights_model.blood" "$REPO/menubar/popover/insights_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/history_store.blood" "$REPO/menubar/popover/history_store_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/history_protection.blood" "$REPO/menubar/popover/history_protection_tests.blood" "$STAGE/"
    cp "$REPO/menubar/preview/estimate_model.blood" "$REPO/menubar/preview/estimate_tests.blood" "$STAGE/"
    for f in coach planner raw_level cycles flow power alerts load runtime charge_time reminder departure limit_watch trends pack_temperature heat; do
        cp "$REPO/menubar/popover/${f}_model.blood" "$REPO/menubar/popover/${f}_tests.blood" "$STAGE/"
    done
    cp "$REPO/menubar/popover/selection.blood" "$REPO/menubar/popover/selection_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/guide.blood" "$REPO/menubar/popover/guide_tests.blood" "$STAGE/"
    cp "$REPO/menubar/popover/connected_tests.blood" "$STAGE/"
    cp "$WORK/src/package.blood" "$REPO/battery.blood" "$STAGE/"
    cp "$REPO/menubar/popover/charge_time.blood" "$REPO/menubar/popover/charge_time_hint_tests.blood" "$STAGE/"
    test_suite 503
    # Keep the simulated policy in its own package, outside all app and CLI builds.
    STAGE="$WORK/policy-tests"; mkdir "$STAGE"
    for f in package policy policy_tests engine engine_tests thermal thermal_matrix_tests \
            top_up top_up_tests discharge discharge_tests ownership_tests schedule schedule_tests session_tests \
            coordinator coordinator_tests coordination_tests completion_tests \
            weekly weekly_tests calibration calibration_tests driver driver_tests; do
        cp "$REPO/policy/$f.blood" "$STAGE/"
    done
    test_suite 147
    # The standalone administrator diagnostic is never installed or run here.
    STAGE="$WORK/controller"; mkdir "$STAGE"
    for f in package main reader reader_tests recovery recovery_tests; do
        cp "$REPO/controller/$f.blood" "$STAGE/"
    done
    test_suite 20
    sh "$REPO/menubar/experimental/registration/fixtures/test.sh"
    sh "$REPO/controller/fixtures/test.sh"
    sh "$REPO/controller/fixtures/record-store/test.sh"
    run blood build --release -o "$WORK/ClotInspect"
    nm -u "$WORK/ClotInspect" > "$WORK/inspect-imports"
    grep -q '_CFPreferencesCopyMultiple$' "$WORK/inspect-imports" || die "missing diagnostic reader"
    if grep -Eq '_(CFPreferences(Set|App|.*Synchronize)|notify_|IOService|IOConnect|setuid|seteuid|Authorization|execv|system$|posix_spawn)' "$WORK/inspect-imports"; then
        die "unexpected diagnostic import"
    fi
    xcrun clang -fobjc-arc -mmacosx-version-min="$MACOS" -framework AppKit -framework UserNotifications \
        "$REPO/menubar/popover/notifications_test.m" -o "$WORK/test-notifications"
    nm -u "$WORK/test-notifications" > "$WORK/notification-imports"
    if grep -Fq '$_UNUserNotificationCenter' "$WORK/notification-imports"; then die "test uses the real notification center"; fi
    "$WORK/test-notifications"
    xcrun clang -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min="$MACOS" -framework Foundation \
        "$REPO/menubar/popover/history_file.m" "$REPO/menubar/popover/history_file_test.m" -o "$WORK/test-history-file"
    "$WORK/test-history-file"
    xcrun clang -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min="$MACOS" -framework Foundation \
        "$REPO/menubar/popover/review_file_test.m" -o "$WORK/test-review-file"
    "$WORK/test-review-file"
    sh "$REPO/menubar/experimental/charge-status/test.sh"
    for mode in dev release; do
        sh "$REPO/menubar/experimental/panel/fixtures/test.sh" "$mode"
        sh "$REPO/menubar/experimental/panel/fixtures/unplugged/test.sh" "$mode"
        sh "$REPO/menubar/experimental/panel/fixtures/review/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/planner-bridge/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/adapter/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/pack-service/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/window-presentation/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/history-io/test.sh" "$mode"
    done
}
build_mode() {
    if [ "$POPOVER" = 1 ]; then
        ID=local.clot.menubar.preview10
        VERSION=0.12.1 BUILD=121
        [ -n "$OUT" ] || OUT="$REPO/build/Phase-10/Clot.app"
    elif [ "$PREVIEW" = 1 ]; then
        ID=local.clot.menubar.preview9
        VERSION=0.9.1 BUILD=91
        [ -n "$OUT" ] || OUT="$REPO/build/Phase-9/Clot.app"
    elif [ "$EXPERIMENT" = 1 ]; then
        ID=local.clot.menubar.preview86
        [ -n "$OUT" ] || OUT="$REPO/build/Phase-8.6/Clot.app"
    fi
    [ -n "$OUT" ] || OUT="$REPO/build/Clot.app"
    case $OUT in /*) ;; *) die "output must be absolute: $OUT" ;; esac
    while [ "${OUT%/}" != "$OUT" ]; do OUT=${OUT%/}; done
    case ${OUT##*/} in .app|'') die "output must name a .app bundle" ;; *.app) ;; *) die "output must end in .app: $OUT" ;; esac
    check_dest; check_plist; make_work; check_blood; stage_build; mkdir "$WORK/out"
    run blood check
    run blood build --release -o "$WORK/out/Clot"
    check_imports "$WORK/out/Clot"
    check_local_only "$WORK/out/Clot" "$POPOVER"
    check_charge_boundary parent "$WORK/out/Clot"
    if [ "$EXPERIMENT" = 1 ]; then stage_panel; fi
    if [ "$POPOVER" = 1 ]; then stage_registration; fi
    install "$WORK/out/Clot"
    printf 'built: %s\n' "$OUT"
}

if [ "${1:-}" = --experimental ] || [ "${1:-}" = --preview ] || [ "${1:-}" = --popover ]; then
    if [ "$1" = --popover ]; then PREVIEW=1; POPOVER=1; fi
    if [ "$1" = --preview ]; then PREVIEW=1; fi
    EXPERIMENT=1; shift
    [ "$#" = 0 ] || [ "$#" = 2 ] || usage
fi
case $# in
    0) ;;
    1) [ "$1" = --test ] || usage; MODE=test ;;
    2) [ "$1" = --output ] && [ -n "$2" ] || usage; OUT=$2 ;;
    *) usage ;;
esac
if [ "$MODE" = test ]; then test_mode; else build_mode; fi
