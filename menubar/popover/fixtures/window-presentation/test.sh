#!/bin/sh
# Offline utility-window presentation fixture. Builds the production
# menubar/popover/window_presentation.blood against isolated fake services,
# checks the binary before executing, and never loads AppKit or launches the app.
set -eu
cd "$(dirname "$0")"
fixtures=$(pwd -P)
popover=$(CDPATH= cd -- "$fixtures/../.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-presentation.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
case ${1:-release} in
    release) buildflag=--release ;;
    dev) buildflag=--dev ;;
    *) exit 2 ;;
esac
stage="$work/pkg"
mkdir "$stage"
cp "$popover/window_presentation.blood" "$stage/"
cp "$fixtures/package.blood" "$fixtures/main.blood" "$fixtures/support.blood" "$fixtures/fake.c" "$stage/"
run_blood() {
    (cd "$stage" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4 blood "$@")
}
if ! run_blood check >"$work/check.log" 2>&1; then
    cat "$work/check.log" >&2
    exit 1
fi
if ! run_blood build "$buildflag" -o "$work/fixture" >"$work/build.log" 2>&1; then
    cat "$work/build.log" >&2
    exit 1
fi
sh "$fixtures/../../../stdio-imports.sh" "$work/fixture" "$stage" fixture > "$work/imports"
nm "$work/fixture" > "$work/symbols"
strings -a "$work/fixture" > "$work/strings"
otool -L "$work/fixture" > "$work/libs"
grep -q clot_fixture_animate "$work/symbols"
if ! awk '/\.(dylib|framework)/ && !/(Foundation|CoreFoundation)\.framework|libobjc\.A\.dylib|libSystem\.B\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    echo "Unexpected linked library in presentation fixture" >&2
    exit 1
fi
if grep -Eq '_(dlopen|IOService|IOConnect|AppleSMC|SMC|Authorization|IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource|sysctlbyname|posix_spawn|execv|execve|system|setuid|seteuid|geteuid|getuid)$' "$work/imports" ||
   grep -Eq '_(open|openat|rename|renameat|renamex_np|renameatx_np|link|linkat|unlink|unlinkat|fsync|fchmod|mkdir|chmod)$' "$work/imports" ||
   grep -Eq 'NSApplication|NSWindow|NSPopover|AppKit|IOKit|UserNotifications|Security' "$work/libs" "$work/strings"; then
    echo "Unexpected live dependency in presentation fixture" >&2
    exit 1
fi
"$work/fixture"
echo "Offline window presentation fixture (${1:-release}): passed"
