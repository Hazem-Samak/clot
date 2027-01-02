#!/bin/sh
# Clot menu-bar packaging (macOS): Clot Basic and Clot Pro.
#   menubar/build.sh [--basic|--pro] [--output /absolute/path/ClotBasic.app]
#   menubar/build.sh --test [all|menu|cli|policy|controller|engine|pro]
set -eu
umask 022
ID=local.clot.menubar
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
. "$REPO/packaging/toolchain.conf"
BLOOD=$BLOOD_VERSION
MACOS=$MACOS_TARGET
BASIC=0
PRO=0
VERSION=1.0.0
BUILD=1
OUT= WORK= STAGE= NEW= BACKUP= PARENT=

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() { printf 'usage: %s [--basic|--pro] [--output /absolute/path/ClotBasic.app] | %s --test [all|menu|cli|policy|controller|engine|pro]\n' "$0" "$0" >&2; exit 2; }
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
        "$REPO/menubar/pro/power_assertion.m" "$STAGE/" || die "missing Pro UI sources"
    if [ "$PRO" = 1 ]; then
        cp "$REPO/pro/bridge/clot_pro_client.h" "$REPO/pro/bridge/clot_pro_client.m" "$STAGE/bridge/" || die "missing Pro helper client"
    fi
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
stage_icons() {
    assets="$REPO/menubar/assets"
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
    stage_icons
    chmod 755 "$NEW/Contents/MacOS/Clot"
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
test_mode() {
    make_work; check_blood
    if [ "$suite" = all ] || [ "$suite" = menu ]; then
        stage_test
        test_suite "$REPO/menubar"/*.blood
    fi
    if [ "$suite" = all ] || [ "$suite" = cli ]; then
        stage_cli_tests
        test_suite "$REPO"/*.blood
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
    sh "$REPO/controller/fixtures/test.sh"
    sh "$REPO/controller/fixtures/record-store/test.sh"
    STAGE="$WORK/controller"
    run blood build --release -o "$WORK/ClotInspect"
    nm -u "$WORK/ClotInspect" > "$WORK/inspect-imports"
    grep -q '_CFPreferencesCopyMultiple$' "$WORK/inspect-imports" || die "missing diagnostic reader"
    if grep -Eq '_(CFPreferences(Set|App|.*Synchronize)|notify_|IOService|IOConnect|setuid|seteuid|Authorization|execv|system$|posix_spawn)' "$WORK/inspect-imports"; then
        die "unexpected diagnostic import"
    fi
}
check_basic_symbols() {
    nm "$1" > "$WORK/edition-symbols" || die "cannot inspect Basic symbols: $1"
    for sym in _clot_edition_helper_ _clot_pro_ui_set_helper_legacy clot_pro_helper_ \
        ClotProHelper "Clot Pro Helper" "GoldenGate SMC" "Tahoe SMC" \
        clot_pro_apply_backend clot_pro_probe_caps clot_pro_set_magsafe_led \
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
        ClotProHelper "Clot Pro Helper" "Install Helper" "Uninstall Helper" \
        "GoldenGate SMC" "Tahoe SMC" "MagSafe LED" "MagSafeLed" \
        "ClotProMagSafeLedMode" helper-not-initialized \
        daemonServiceWithPlistName agentServiceWithPlistName loginItemServiceWithIdentifier; do
        if grep -Fq "$marker" "$WORK/basic-strings"; then die "forbidden Basic string: $marker"; fi
    done
    if grep -iFq magsafe "$WORK/basic-strings"; then
        die "forbidden Basic string: magsafe"
    fi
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
    if [ "$PRO" = 1 ]; then
        ID=local.clot.menubar.pro
        [ -n "$OUT" ] || OUT="$REPO/build/ClotPro.app"
    else
        BASIC=1
        ID=local.clot.menubar.basic
        [ -n "$OUT" ] || OUT="$REPO/build/ClotBasic.app"
    fi
    case $OUT in /*) ;; *) die "output must be absolute: $OUT" ;; esac
    while [ "${OUT%/}" != "$OUT" ]; do OUT=${OUT%/}; done
    case ${OUT##*/} in .app|'') die "output must name a .app bundle" ;; *.app) ;; *) die "output must end in .app: $OUT" ;; esac
    check_dest; check_plist; make_work; check_blood; stage_build; mkdir "$WORK/out"
    run blood check
    run blood build --release -o "$WORK/out/Clot"
    check_local_only "$WORK/out/Clot" 0
    if [ "$PRO" = 1 ]; then
        check_pro_symbols "$WORK/out/Clot"
        build_pro_helper
        check_local_only "$WORK/out/ClotProHelper" 0
    else
        check_basic_symbols "$WORK/out/Clot"
    fi
    install "$WORK/out/Clot"
    printf 'built: %s\n' "$OUT"
}

if [ "${1:-}" = --test ]; then
    [ "$#" -le 2 ] || usage
    suite=${2-all}
    case $suite in all|menu|cli|policy|controller|engine|pro) ;; *) usage ;; esac
    test_mode
    exit 0
fi
while [ $# -gt 0 ]; do
    case $1 in
        --basic) [ "$PRO" = 0 ] || usage; BASIC=1; shift ;;
        --pro) [ "$BASIC" = 0 ] || usage; PRO=1; shift ;;
        --output) [ $# -ge 2 ] && [ -n "$2" ] || usage; OUT=$2; shift 2 ;;
        *) usage ;;
    esac
done
build_mode
