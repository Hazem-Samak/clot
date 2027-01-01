#!/bin/sh
# Clot menu-bar packaging (macOS).
#   menubar/build.sh [--output /absolute/path/Clot.app]
#   menubar/build.sh --test [all|menu|cli|panel|preview|policy|controller|engine|pro]
#   menubar/build.sh [--popover|--basic|--pro] [--output /absolute/path/Clot.app]
set -eu
umask 022
ID=local.clot.menubar
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
. "$REPO/packaging/toolchain.conf"
BLOOD=$BLOOD_VERSION
MACOS=$MACOS_TARGET
POPOVER=0
BASIC=0
PRO=0
VERSION=0.4.0
OUT= WORK= STAGE= NEW= BACKUP= PARENT=

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--popover|--basic|--pro] [--output /absolute/path/Clot.app] | %s --test [all|menu|cli|panel|preview|policy|controller|engine|pro]\n' "$0" "$0" >&2; exit 2; }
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
    export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$WORK/blood-cache}"
}
check_blood() {
    command -v blood >/dev/null 2>&1 || die "blood not found (need $BLOOD)"
    v=$(cd "$WORK" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood --version 2>&1) || die "blood --version failed"
    case $v in "blood $BLOOD"|"blood $BLOOD "*) ;; *) die "Blood $BLOOD required (found: $v)" ;; esac
}
run() { (cd "$STAGE" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET="$MACOS" "$@"); }
stage_build() {
    STAGE="$WORK/src"; mkdir "$STAGE"
    if [ "$BASIC" = 1 ] || [ "$PRO" = 1 ]; then
        edition=basic pkg=basic_package
        if [ "$PRO" = 1 ]; then edition=pro pkg=pro_package; fi
        for f in battery.blood power_sources.blood menubar/main.blood menubar/platform.blood \
            menubar/presentation.blood menubar/state.blood menubar/standard.blood \
            pro/engine/intent.blood pro/engine/resolver.blood pro/engine/state_manager.blood \
            pro/engine/schedule.blood pro/engine/calibration.blood \
            menubar/pro/pro_settings_model.blood menubar/pro/pro_status_model.blood \
            menubar/pro/pro_history_model.blood \
            menubar/pro/pro_bridge.blood menubar/pro/pro_surface.blood \
            "menubar/pro/edition_$edition.blood"; do
            cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
        done
        cp "$REPO/menubar/pro/$pkg.blood" "$STAGE/package.blood" || die "missing package: $pkg"
        mkdir -p "$STAGE/bridge" "$STAGE/helper"
        cp "$REPO/pro/bridge/clot_powerui.h" "$REPO/pro/bridge/clot_powerui.m" "$STAGE/bridge/" || die "missing PowerUI bridge"
        cp "$REPO/pro/helper/clot_helper_protocol.h" "$STAGE/helper/" || die "missing helper protocol"
        cp "$REPO/menubar/pro/pro_ui.h" "$REPO/menubar/pro/pro_ui.m" \
            "$REPO/menubar/pro/pro_services.h" "$REPO/menubar/pro/pro_services.m" \
            "$REPO/menubar/pro/pro_storage.h" "$REPO/menubar/pro/pro_storage.m" \
            "$REPO/menubar/popover/power_assertion.m" "$STAGE/" || die "missing Pro UI sources"
        if [ "$PRO" = 1 ]; then
            cp "$REPO/pro/bridge/clot_pro_client.h" "$REPO/pro/bridge/clot_pro_client.m" "$STAGE/bridge/" || die "missing Pro helper client"
        fi
    elif [ "$POPOVER" = 1 ]; then
        variant="menubar/experimental/launcher.blood"
        for unit in dashboard header design settings settings_model details details_model estimate estimate_model; do
            variant="$variant menubar/preview/$unit.blood"
        done
        cp "$REPO/menubar/popover/notifications.m" "$REPO/menubar/popover/history_file.m" "$REPO/menubar/popover/review_file.m" "$REPO/menubar/popover/power_assertion.m" "$STAGE/"
        variant="$variant menubar/preview/onboarding_model.blood"
        for unit in package content surface meter meter_model energy_model energy_view coach coach_model session_pace_model coach_view routine_model routine_time_model routine_view routine planner_model planner planner_view raw_level_model selection charge_control_model limit_watch_model guide controls preferences preferences_view window_presentation appearance appearance_model history history_model health_model insights_model history_store history_io history_protection history_navigation history_view insights insights_view trends_model trends_view load_model runtime_model charge_time_model charge_time power power_model pack_service pack_temperature pack_temperature_model capacity_reader live_power power_view departure_model cycles_model flow_model alerts alerts_model heat_model alerts_view reminder reminder_view reminder_model onboarding_view onboarding; do
            variant="$variant menubar/popover/$unit.blood"
        done
    else
        variant="menubar/package.blood menubar/standard.blood menubar/classic.blood"
    fi
    if [ "$BASIC" = 0 ] && [ "$PRO" = 0 ]; then
        if [ "$POPOVER" = 0 ]; then variant="$variant menubar/plain.blood"; fi
        for f in battery.blood power_sources.blood menubar/main.blood menubar/platform.blood menubar/presentation.blood menubar/state.blood $variant; do
            cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
        done
    fi
}
stage_panel() {
    STAGE="$WORK/panel"; mkdir "$STAGE"
    cp "$REPO/menubar/experimental/panel/popover_package.blood" "$STAGE/package.blood"
    cp "$REPO/menubar/experimental/panel/dialog_theme.blood" "$STAGE/"
    cp "$REPO/controller/preview/controller.blood" "$REPO/controller/preview/sailing.blood" "$STAGE/"
    for f in main choice limits safety dialog sail_dialog power powerui request_model request; do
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
    sh "$SCRIPT_DIR/stdio-imports.sh" "$reader" "$STAGE" registration > "$WORK/registration-imports" || die "cannot inspect registration reader"
    sh "$source_dir/audit.sh" "$WORK/registration-imports" "$WORK/charge-registration.strings" || die "registration executable failed safety checks"
}
stage_test() {
    STAGE="$WORK/src"; mkdir "$STAGE"
    for f in battery.blood menubar/presentation.blood menubar/state.blood menubar/presentation_tests.blood menubar/state_tests.blood; do
        cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
    done
    printf 'Package {\n    name: "clot"\n    version: "0.1.0"\n    toolchain: "%s"\n}\n' "$BLOOD" > "$STAGE/package.blood"
}
stage_cli_tests() {
    STAGE="$WORK/cli-tests"; mkdir "$STAGE"
    # Pure CLI tests only: no power_sources.blood, FFI manifest or live read capability.
    for f in battery.blood report.blood battery_tests.blood; do
        cp "$REPO/$f" "$STAGE/" || die "missing CLI test source: $f"
    done
    printf 'Package {\n    name: "clot"\n    version: "0.1.0"\n    toolchain: "%s"\n}\n' "$BLOOD" > "$STAGE/package.blood"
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
    if [ "$POPOVER" = 0 ]; then
        sh "$SCRIPT_DIR/stdio-imports.sh" "$1" "$STAGE" monitor > "$WORK/nm" || die "Monitor import check failed"
    else
        nm -u "$1" > "$WORK/nm" || die "nm -u failed"
    fi
    awk 'NF { s=$NF; sub(/^_+/, "", s); print s }' "$WORK/nm" | LC_ALL=C sort -u > "$WORK/imports" || die "cannot parse nm output"
    [ -s "$WORK/imports" ] || die "nm -u reported no imports"
    for s in IOPSCopyPowerSourcesInfo IOPSCopyPowerSourcesList IOPSGetPowerSourceDescription IOPSGetProvidingPowerSourceType IOPSNotificationCreateRunLoopSource; do
        grep -Fqx "$s" "$WORK/imports" || die "missing required import: $s"
    done
    bad=$(awk -v popover="$POPOVER" '
        BEGIN { ok = "^(IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource)$" }
        popover && /^(IOPMAssertionCreateWithName|IOPMAssertionRelease)$/ { next }
        popover && /^(IOServiceMatching|IOServiceGetMatchingService|IORegistryEntryCreateCFProperty|IOObjectRelease)$/ { next }
        popover && /^(IOPSCopyExternalPowerAdapterDetails|IOServiceGetMatchingServices|IOIteratorNext|IOIteratorIsValid)$/ { next }
        $0 ~ /^IO/ && $0 !~ ok { print; next }
        !popover && /OBJC_CLASS_\$_(SMAppService|NSUserDefaults)$/ { print; next }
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
    cp "$REPO/assets/Clot.icns" "$NEW/Contents/Resources/Clot.icns" || die "missing icon: assets/Clot.icns"
    plutil -insert CFBundleIconFile -string Clot.icns "$NEW/Contents/Info.plist"
    # Embed the revision before ad-hoc signing. Extracted archives may lack Git.
    revision=archive
    if [ -e "$REPO/.git" ] && git -C "$REPO" rev-parse --verify HEAD >/dev/null 2>&1; then
        revision=$(git -C "$REPO" rev-parse --short=12 HEAD)
        if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]; then
            revision="$revision-dirty"
        fi
    fi
    plutil -insert ClotSourceRevision -string "$revision" "$NEW/Contents/Info.plist"
    plutil -insert CFBundleGetInfoString -string "Clot $VERSION ($revision)" "$NEW/Contents/Info.plist"
    printf 'source revision: %s\n' "$revision"
    if [ "$POPOVER" = 1 ] || [ "$BASIC" = 1 ] || [ "$PRO" = 1 ]; then stage_icons; fi
    chmod 755 "$NEW/Contents/MacOS/Clot"
    if [ "$POPOVER" = 1 ]; then
        panel="$NEW/Contents/MacOS/ClotLimit"
        cp "$WORK/out/ClotLimit" "$panel"
        chmod 755 "$panel"
        codesign --force --sign - --identifier "$ID.limit" --timestamp=none "$panel"
        codesign --verify --strict "$panel"
        plutil -replace CFBundleIdentifier -string "$ID" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleDisplayName -string "Clot Preview" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleShortVersionString -string "$VERSION" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleVersion -string "$BUILD" "$NEW/Contents/Info.plist"
        registration="$NEW/Contents/MacOS/ClotRegistration"
        cp "$WORK/out/ClotRegistration" "$registration"
        chmod 755 "$registration"
        codesign --force --sign - --identifier "$ID.registration" --timestamp=none "$registration"
        codesign --verify --strict "$registration"
    elif [ "$BASIC" = 1 ] || [ "$PRO" = 1 ]; then
        plutil -replace CFBundleIdentifier -string "$ID" "$NEW/Contents/Info.plist"
        if [ "$PRO" = 1 ]; then
            plutil -replace CFBundleDisplayName -string "Clot Pro" "$NEW/Contents/Info.plist"
        else
            plutil -replace CFBundleDisplayName -string "Clot Basic" "$NEW/Contents/Info.plist"
        fi
        plutil -replace CFBundleShortVersionString -string "$VERSION" "$NEW/Contents/Info.plist"
        plutil -replace CFBundleVersion -string "$BUILD" "$NEW/Contents/Info.plist"
        if [ "$PRO" = 1 ]; then
            helper="$NEW/Contents/MacOS/ClotProHelper"
            cp "$WORK/out/ClotProHelper" "$helper" || die "cannot copy ClotProHelper"
            chmod 755 "$helper"
            codesign --force --sign - --identifier local.clot.pro.helper --timestamp=none "$helper" \
                || die "ClotProHelper ad-hoc codesign failed"
            codesign --verify --strict "$helper" || die "ClotProHelper codesign verify failed"
            daemon_dir="$NEW/Contents/Library/LaunchDaemons"
            mkdir -p "$daemon_dir" || die "cannot create LaunchDaemons directory"
            cp "$REPO/pro/helper/local.clot.pro.helper.plist" "$daemon_dir/local.clot.pro.helper.plist" \
                || die "cannot copy helper plist"
            chmod 644 "$daemon_dir/local.clot.pro.helper.plist"
            plutil -lint "$daemon_dir/local.clot.pro.helper.plist" >/dev/null || die "invalid helper plist"
        fi
    else
        plutil -replace CFBundleDisplayName -string "Clot Monitor" "$NEW/Contents/Info.plist"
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
    # Count declarations in the source set independently of the staging list.
    # A forgotten test file, a skipped test or a partial run must fail.
    expected=$(awk -f "$SCRIPT_DIR/test-count.awk" "$@")
    staged=$(awk -f "$SCRIPT_DIR/test-count.awk" "$STAGE"/*.blood)
    [ "$expected" = "$staged" ] || die "staged $staged tests; source declares $expected"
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
    make_work; check_blood; test_charge_guard
    if [ "$suite" = all ] || [ "$suite" = menu ]; then
        stage_test
        test_suite "$REPO/menubar"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = cli ]; then
        stage_cli_tests
        test_suite "$REPO"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = panel ]; then
        STAGE="$WORK/panel-tests"; mkdir "$STAGE"
        for f in choice limits safety; do
            cp "$REPO/menubar/experimental/panel/$f.blood" "$REPO/menubar/experimental/panel/${f}_tests.blood" "$STAGE/"
        done
        cp "$REPO/menubar/experimental/panel/request_model.blood" "$REPO/menubar/experimental/panel/request_tests.blood" "$STAGE/"
        sed '/^    entry:/d' "$REPO/menubar/experimental/panel/package.blood" > "$STAGE/package.blood"
        test_suite "$REPO/menubar/experimental/panel"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = preview ]; then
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
        for f in meter energy coach session_pace routine routine_time planner raw_level cycles flow power alerts load runtime charge_time reminder departure charge_control limit_watch trends pack_temperature heat; do
            cp "$REPO/menubar/popover/${f}_model.blood" "$REPO/menubar/popover/${f}_tests.blood" "$STAGE/"
        done
        cp "$REPO/menubar/popover/selection.blood" "$REPO/menubar/popover/selection_tests.blood" "$STAGE/"
        cp "$REPO/menubar/popover/guide.blood" "$REPO/menubar/popover/guide_tests.blood" "$STAGE/"
        cp "$REPO/menubar/popover/connected_tests.blood" "$STAGE/"
        printf 'Package {\n    name: "clot"\n    version: "0.1.0"\n    toolchain: "%s"\n}\n' "$BLOOD" > "$STAGE/package.blood"
        cp "$REPO/battery.blood" "$STAGE/"
        cp "$REPO/menubar/popover/charge_time.blood" "$REPO/menubar/popover/charge_time_hint_tests.blood" "$STAGE/"
        test_suite "$REPO/menubar/preview"/*.blood "$REPO/menubar/popover"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = policy ]; then
        # Keep the simulated policy in its own package, outside all app and CLI builds.
        STAGE="$WORK/policy-tests"; mkdir "$STAGE"
        for f in package policy policy_tests engine engine_tests thermal thermal_matrix_tests \
                top_up top_up_tests discharge discharge_tests ownership_tests schedule schedule_tests session_tests \
                coordinator coordinator_tests coordination_tests completion_tests \
                weekly weekly_tests calibration calibration_tests driver driver_tests; do
            cp "$REPO/policy/$f.blood" "$STAGE/"
        done
        test_suite "$REPO/policy"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = controller ]; then
        # The standalone administrator diagnostic is never installed or run here.
        STAGE="$WORK/controller"; mkdir "$STAGE"
        # The isolated diagnostic stage contains no Preview source tree.
        sed '/^    unloaded:/d' "$REPO/controller/package.blood" > "$STAGE/package.blood"
        for f in main reader reader_tests recovery recovery_tests; do
            cp "$REPO/controller/$f.blood" "$STAGE/"
        done
        test_suite "$REPO/controller"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = engine ]; then
        STAGE="$WORK/engine-tests"; mkdir "$STAGE"
        for f in intent resolver state_manager schedule calibration engine_tests package; do
            cp "$REPO/pro/engine/$f.blood" "$STAGE/" || die "missing engine source: $f"
        done
        test_suite "$REPO/pro/engine"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = pro ]; then
        STAGE="$WORK/pro-tests"; mkdir "$STAGE"
        for f in intent resolver state_manager schedule calibration package; do
            cp "$REPO/pro/engine/$f.blood" "$STAGE/" || die "missing engine source: $f"
        done
        for f in pro_settings_model pro_status_model pro_history_model pro_bridge pro_models_tests pro_runtime_tests; do
            cp "$REPO/menubar/pro/$f.blood" "$STAGE/" || die "missing Pro model source: $f"
        done
        cp "$REPO/menubar/pro/blood-lint.json" "$STAGE/" || die "missing Pro lint config"
        test_suite "$REPO/pro/engine/calibration.blood" "$REPO/pro/engine/intent.blood" \
            "$REPO/pro/engine/package.blood" "$REPO/pro/engine/resolver.blood" \
            "$REPO/pro/engine/schedule.blood" "$REPO/pro/engine/state_manager.blood" \
            "$REPO/menubar/pro/pro_settings_model.blood" "$REPO/menubar/pro/pro_status_model.blood" \
            "$REPO/menubar/pro/pro_history_model.blood" \
            "$REPO/menubar/pro/pro_bridge.blood" "$REPO/menubar/pro/pro_models_tests.blood" \
            "$REPO/menubar/pro/pro_runtime_tests.blood"
        sh "$REPO/pro/helper/tests/test.sh" || die "Pro helper tests failed"
        sh "$REPO/pro/bridge/tests/test.sh" || die "Pro bridge tests failed"
        sh "$REPO/menubar/pro/tests/test_ui.sh" || die "Pro UI tests failed"
    fi
    [ "$suite" = all ] || return 0
    sh "$REPO/menubar/experimental/registration/fixtures/test.sh"
    sh "$REPO/controller/fixtures/test.sh"
    sh "$REPO/controller/fixtures/record-store/test.sh"
    STAGE="$WORK/controller"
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
        sh "$REPO/menubar/experimental/panel/fixtures/sail-window/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/review-parent/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/planner-bridge/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/adapter/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/pack-service/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/window-presentation/test.sh" "$mode"
        sh "$REPO/menubar/popover/fixtures/history-io/test.sh" "$mode"
    done
}
check_basic_symbols() {
    nm "$1" > "$WORK/edition-symbols" || die "cannot inspect Basic symbols: $1"
    for sym in clot_pro_helper_ clot_pro_apply_backend clot_pro_probe_caps clot_pro_set_magsafe_led \
        clot_pro_set_sleep_policy clot_pro_release_discharge clot_pro_client_ clot_smc_ \
        daemonServiceWithPlistName agentServiceWithPlistName loginItemServiceWithIdentifier \
        AppleSMC IOConnectCallStructMethod Authorization SMJob setuid seteuid; do
        if grep -Fq "$sym" "$WORK/edition-symbols"; then die "forbidden Basic symbol: $sym"; fi
    done
    # Basic links ServiceManagement solely for the unprivileged
    # SMAppService.mainAppService Launch at Login. The privileged daemon/agent
    # APIs above remain forbidden.
    LC_ALL=C /usr/bin/strings -a "$1" > "$WORK/basic-strings" || die "cannot inspect Basic strings: $1"
    for marker in local.clot.pro.helper local.clot.pro.helper.plist AppleSMC \
        daemonServiceWithPlistName agentServiceWithPlistName loginItemServiceWithIdentifier; do
        if grep -Fq "$marker" "$WORK/basic-strings"; then die "forbidden Basic string: $marker"; fi
    done
    for sym in clot_powerui_apply_intent clot_pro_ui_init clot_login_item_status clot_notify_status; do
        awk -v want="_$sym" '$NF == want { ok = 1 } END { exit !ok }' "$WORK/edition-symbols" \
            || die "missing Basic symbol: $sym"
    done
}
check_pro_symbols() {
    nm "$1" > "$WORK/edition-symbols" || die "cannot inspect Pro symbols: $1"
    for sym in clot_powerui_apply_intent clot_pro_apply_backend; do
        awk -v want="_$sym" '$NF == want { ok = 1 } END { exit !ok }' "$WORK/edition-symbols" \
            || die "missing Pro symbol: $sym"
    done
}
build_pro_helper() {
    sdk=$(xcrun --show-sdk-path) || die "cannot locate macOS SDK"
    xcrun clang -arch arm64 -mmacosx-version-min="$MACOS" -isysroot "$sdk" \
        -fobjc-arc -Wall -Wextra -Werror -O2 \
        -o "$WORK/out/ClotProHelper" \
        "$REPO/pro/helper/main.m" \
        "$REPO/pro/helper/helper_server.m" \
        "$REPO/pro/helper/prefs_driver.m" \
        "$REPO/pro/helper/sleep_driver.m" \
        "$REPO/pro/helper/smc_driver.c" \
        -framework Foundation -framework CoreFoundation -framework IOKit -framework Security \
        -lbsm \
        || die "ClotProHelper compile failed"
    plutil -lint "$REPO/pro/helper/local.clot.pro.helper.plist" >/dev/null || die "invalid helper plist"
}
build_mode() {
    if [ "$POPOVER" = 1 ]; then
        ID=local.clot.menubar.preview10
        VERSION=0.14.0 BUILD=175
        [ -n "$OUT" ] || OUT="$REPO/build/Phase-10/Clot.app"
    elif [ "$BASIC" = 1 ]; then
        ID=local.clot.menubar.basic
        VERSION=1.0.0
        BUILD=1
        [ -n "$OUT" ] || OUT="$REPO/build/ClotBasic.app"
    elif [ "$PRO" = 1 ]; then
        ID=local.clot.menubar.pro
        VERSION=1.0.0
        BUILD=1
        [ -n "$OUT" ] || OUT="$REPO/build/ClotPro.app"
    fi
    [ -n "$OUT" ] || OUT="$REPO/build/Clot.app"
    case $OUT in /*) ;; *) die "output must be absolute: $OUT" ;; esac
    while [ "${OUT%/}" != "$OUT" ]; do OUT=${OUT%/}; done
    case ${OUT##*/} in .app|'') die "output must name a .app bundle" ;; *.app) ;; *) die "output must end in .app: $OUT" ;; esac
    check_dest; check_plist; make_work; check_blood; stage_build; mkdir "$WORK/out"
    run blood check
    run blood build --release -o "$WORK/out/Clot"
    if [ "$BASIC" = 1 ] || [ "$PRO" = 1 ]; then
        check_local_only "$WORK/out/Clot" 0
        if [ "$BASIC" = 1 ]; then
            check_basic_symbols "$WORK/out/Clot"
        else
            check_pro_symbols "$WORK/out/Clot"
            build_pro_helper
            check_local_only "$WORK/out/ClotProHelper" 0
        fi
    else
        check_imports "$WORK/out/Clot"
        check_local_only "$WORK/out/Clot" "$POPOVER"
        check_charge_boundary parent "$WORK/out/Clot"
    fi
    if [ "$POPOVER" = 1 ]; then stage_panel; stage_registration; fi
    install "$WORK/out/Clot"
    printf 'built: %s\n' "$OUT"
}

suite=all
if [ "${1:-}" = --test ]; then
    [ "$#" -le 2 ] || usage
    suite=${2-all}
    case $suite in all|menu|cli|panel|preview|policy|controller|engine|pro) ;; *) usage ;; esac
    test_mode
    exit 0
fi
if [ "${1:-}" = --popover ]; then
    POPOVER=1; shift
elif [ "${1:-}" = --basic ]; then
    BASIC=1; shift
elif [ "${1:-}" = --pro ]; then
    PRO=1; shift
fi
case $# in
    0) ;;
    2) [ "$1" = --output ] && [ -n "$2" ] || usage; OUT=$2 ;;
    *) usage ;;
esac
build_mode
