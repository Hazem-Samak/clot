#!/bin/sh
# Offline native layout smoke check for Clot's real Blood view factories.
# Standalone opt-in: stages a temporary package, builds with Blood
# offline, checks the binary's imports, then constructs AppKit views offscreen
# with deterministic synthetic data in light and dark appearances.
# Optional --output DIR (outside the repository) writes private PNG snapshots.
set -eu
cd "$(dirname "$0")"
fixtures=$(pwd -P)
popover=$(CDPATH= cd -- "$fixtures/../.." && pwd -P)
repo=$(CDPATH= cd -- "$popover/../.." && pwd -P)
. "$repo/packaging/toolchain.conf"

usage() {
    printf 'usage: %s [dev|release] [--output DIR]\n' "$0" >&2
    printf '  DIR must be an existing directory outside the repository.\n' >&2
    exit 2
}

mode=release
out=
while [ "$#" -gt 0 ]; do
    case $1 in
        dev|release) mode=$1; shift ;;
        --output)
            [ "$#" -ge 2 ] || usage
            out=$2
            shift 2
            ;;
        --output=*)
            out=${1#--output=}
            shift
            ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
done

out_abs=
if [ -n "$out" ]; then
    [ -d "$out" ] || { printf 'error: --output must name an existing directory: %s\n' "$out" >&2; exit 2; }
    out_abs=$(CDPATH= cd -- "$out" && pwd -P)
    case "$out_abs" in
        "$repo"|"$repo"/*)
            printf 'error: --output must be outside the repository (private inspection only): %s\n' "$out_abs" >&2
            exit 2
            ;;
    esac
    [ -w "$out_abs" ] || { printf 'error: --output directory is not writable: %s\n' "$out_abs" >&2; exit 2; }
fi

command -v blood >/dev/null 2>&1 || { printf 'error: blood %s not found on PATH\n' "$BLOOD_VERSION" >&2; exit 1; }
version=$(BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood --version 2>&1) || { printf 'error: blood --version failed\n' >&2; exit 1; }
case $version in
    "blood $BLOOD_VERSION"|"blood $BLOOD_VERSION "*) ;;
    *) printf 'error: Blood %s required (found: %s)\n' "$BLOOD_VERSION" "$version" >&2; exit 1 ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/clot-layout.XXXXXXXX")
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$work/blood-cache}"
trap 'rm -rf "$work"' EXIT
case $mode in
    release) buildflag=--release ;;
    dev) buildflag=--dev ;;
esac

# Production sources staged into a disposable package: real view factories,
# pure models and shared layout helpers only. No entry point, live power
# services, notifications bridge, History file bridge or preferences code.
stage="$work/pkg"
mkdir "$stage"
for source in \
    battery.blood \
    menubar/preview/design.blood \
    menubar/preview/onboarding_model.blood \
    menubar/preview/settings_model.blood \
    menubar/preview/estimate_model.blood \
    menubar/popover/appearance_model.blood \
    menubar/popover/preferences_view.blood \
    menubar/popover/onboarding_view.blood \
    menubar/popover/power_model.blood \
    menubar/popover/power_view.blood \
    menubar/popover/departure_model.blood \
    menubar/popover/health_model.blood \
    menubar/popover/load_model.blood \
    menubar/popover/runtime_model.blood \
    menubar/popover/history_model.blood \
    menubar/popover/history_store.blood \
    menubar/popover/history_protection.blood \
    menubar/popover/meter_model.blood \
    menubar/popover/energy_model.blood \
    menubar/popover/energy_view.blood \
    menubar/popover/flow_model.blood \
    menubar/popover/history_view.blood \
    menubar/popover/history_navigation.blood \
    menubar/popover/raw_level_model.blood \
    menubar/popover/insights_model.blood \
    menubar/popover/insights_view.blood \
    menubar/popover/trends_model.blood \
    menubar/popover/trends_view.blood \
    menubar/popover/alerts_model.blood \
    menubar/popover/heat_model.blood \
    menubar/popover/alerts_view.blood \
    menubar/popover/reminder_model.blood \
    menubar/popover/reminder_view.blood \
    menubar/popover/routine_model.blood \
    menubar/popover/routine_view.blood \
    menubar/popover/planner_model.blood \
    menubar/popover/planner_view.blood \
    menubar/popover/charge_time_model.blood \
    menubar/popover/charge_time.blood \
    menubar/popover/guide.blood \
    menubar/popover/selection.blood \
    menubar/popover/charge_control_model.blood \
    menubar/popover/limit_watch_model.blood \
    menubar/popover/content.blood \
    menubar/popover/coach_model.blood \
    menubar/popover/session_pace_model.blood \
    menubar/popover/coach_view.blood
do
    cp "$repo/$source" "$stage/" || { printf 'error: missing source: %s\n' "$source" >&2; exit 1; }
done
cp "$fixtures/package.blood" "$fixtures/support.blood" "$fixtures/main.blood" "$fixtures/inspect.m" "$stage/"
mkdir "$work/fonts"
cp "$repo/menubar/fonts/OpenMono-Regular.ttf" "$repo/menubar/fonts/OpenMono-SemiBold.ttf" "$work/fonts/"

run_blood() {
    (cd "$stage" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET="$MACOS_TARGET" blood "$@")
}
if ! run_blood check >"$work/check.log" 2>&1; then
    cat "$work/check.log" >&2
    exit 1
fi
if ! run_blood build "$buildflag" -o "$work/fixture" >"$work/build.log" 2>&1; then
    cat "$work/build.log" >&2
    exit 1
fi

nm "$work/fixture" >"$work/symbols" 2>"$work/nm.err" || { cat "$work/nm.err" >&2; exit 1; }
sh "$fixtures/../../../stdio-imports.sh" "$work/fixture" "$stage" fixture >"$work/imports" 2>"$work/nm.err" || { cat "$work/nm.err" >&2; exit 1; }
strings -a "$work/fixture" >"$work/strings"
otool -L "$work/fixture" >"$work/libs"

grep -q clot_layout_check_tree "$work/symbols" || { printf 'error: fixture helper symbols missing\n' >&2; exit 1; }
if ! awk '/\.(dylib|framework)/ && !/(AppKit|Foundation|CoreFoundation|CoreText)\.framework|libobjc\.A\.dylib|libSystem\.B\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    printf 'error: unexpected linked library in layout fixture:\n' >&2
    cat "$work/libs" >&2
    exit 1
fi

awk 'NF { s=$NF; sub(/^_+/, "", s); print s }' "$work/imports" | LC_ALL=C sort -u >"$work/imports-clean"
if grep -Eq '^(IOPSCopyExternalPowerAdapterDetails|clot_plan_.*|IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource|IOServiceMatching|IOServiceGetMatchingService|IOServiceGetMatchingServices|IOIteratorNext|IOIteratorIsValid|IORegistryEntryCreateCFProperty|IOObjectRelease|IOConnect|AppleSMC|Authorization|SMJob|sysctlbyname|posix_spawn|execv|execve|system|setuid|seteuid|geteuid|getuid|dlopen|clot_history_.*|clot_alert_.*|clot_reminder_.*|clot_surface_action)$' "$work/imports-clean"; then
    printf 'error: forbidden live/hardware/History import in layout fixture\n' >&2
    exit 1
fi
if grep -Eq '^(open|openat|rename|renameat|renameatx_np|link|linkat|unlink|unlinkat|fsync|fchmod|mkdir|chmod)$' "$work/imports-clean"; then
    printf 'error: direct filesystem mutation import in layout fixture\n' >&2
    exit 1
fi
if grep -Eq '^OBJC_CLASS_\$_(NSWindow|NSPopover|NSAlert|NSOpenPanel|NSSavePanel|NSUserDefaults|NSStatusBar|NSStatusItem|NSMenu|NSMenuItem|NSViewController|SMAppService|UNUserNotificationCenter|NSTask|NSBundle|NSWorkspace|NSNotificationCenter)$' "$work/imports-clean"; then
    printf 'error: forbidden window/preferences/notification class in layout fixture\n' >&2
    exit 1
fi
if grep -Eq 'NSWindow|NSPopover|NSAlert|NSUserDefaults|SMAppService|UNUserNotificationCenter|IOPS|IOKit|PowerUI|PowerSources|AppleSMC|ServiceManagement|UserNotifications|clot_history_|clot_alert_|clot_reminder_|clot_surface_action|DS_Store' "$work/libs" "$work/strings"; then
    printf 'error: forbidden live/window/preferences string in layout fixture\n' >&2
    exit 1
fi

if [ -n "$out_abs" ]; then
    if ! CLOT_LAYOUT_FONTS="$work/fonts" CLOT_LAYOUT_OUTPUT="$out_abs" "$work/fixture"; then
        printf 'error: offline native layout fixture failed (mode: %s)\n' "$mode" >&2
        exit 1
    fi
    printf 'Offline native layout fixture (%s): passed; snapshots written to %s\n' "$mode" "$out_abs"
else
    if ! CLOT_LAYOUT_FONTS="$work/fonts" CLOT_LAYOUT_OUTPUT= "$work/fixture"; then
        printf 'error: offline native layout fixture failed (mode: %s)\n' "$mode" >&2
        exit 1
    fi
    printf 'Offline native layout fixture (%s): passed\n' "$mode"
fi
