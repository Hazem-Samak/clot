#!/bin/sh
# Offline adapter fixture: builds production power.blood against synthetic
# CoreFoundation dictionaries and local fake IOPS functions only. No live
# hardware, IOKit, AppKit, preferences, files or user data are used.
set -eu
cd "$(dirname "$0")"
fixtures=$(pwd -P)
popover=$(CDPATH= cd -- "$fixtures/../.." && pwd -P)
repo=$(CDPATH= cd -- "$popover/../.." && pwd -P)
mode=${1:-release}
case "$mode" in
    release) buildflag=--release ;;
    dev) buildflag=--dev ;;
    *) printf 'usage: %s [dev|release]\n' "$0" >&2; exit 2 ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-adapter.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/pkg"
mkdir "$stage"
cp "$repo/battery.blood" "$repo/power_sources.blood" "$stage/"
cp "$popover/power_model.blood" "$popover/flow_model.blood" "$popover/power.blood" "$stage/"
cp "$fixtures/package.blood" "$fixtures/support.blood" "$fixtures/main.blood" "$fixtures/fake.c" "$stage/"
run_blood() {
    (cd "$stage" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=13.0 blood "$@")
}
if ! run_blood check >"$work/check.log" 2>&1; then cat "$work/check.log" >&2; exit 1; fi
if ! run_blood build "$buildflag" -o "$work/fixture" >"$work/build.log" 2>&1; then cat "$work/build.log" >&2; exit 1; fi
nm -u "$work/fixture" > "$work/imports"
nm "$work/fixture" > "$work/symbols"
strings -a "$work/fixture" > "$work/strings"
otool -L "$work/fixture" > "$work/libs"
if grep -Eq ' _(IO|dlopen|posix_spawn|execv|system$)' "$work/imports"; then
    printf 'error: unexpected live import in adapter fixture\n' >&2
    cat "$work/imports" >&2
    exit 1
fi
if ! awk '/\.(dylib|framework)/ && !/CoreFoundation\.framework|libSystem\.B\.dylib|libobjc\.A\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    printf 'error: unexpected linked library in adapter fixture:\n' >&2
    cat "$work/libs" >&2
    exit 1
fi
if grep -Eq 'IOKit|PowerUI|AppKit|UserNotifications|Security|ServiceManagement|NSWindow|NSPopover|NSUserDefaults|NSApplication|IOPSCopyPowerSourcesInfo' "$work/libs" "$work/strings"; then
    printf 'error: forbidden live symbol or string in adapter fixture\n' >&2
    exit 1
fi
"$work/fixture"
printf 'Offline adapter fixture (%s): 18 synthetic CF dictionary scenarios passed\n' "$mode"
