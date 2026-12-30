#!/bin/sh
# Offline PowerUI guard-drift fixture. Builds the production read/guard code
# against isolated fake Objective-C classes, checks the binary before running,
# and never loads or touches the real PowerUI framework or any hardware.
set -eu
cd "$(dirname "$0")"
fixtures=$(pwd -P)
panel=$(CDPATH= cd -- "$fixtures/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-powerui.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
case ${1:-release} in
    release) buildflag=--release ;;
    dev) buildflag=--dev ;;
    *) exit 2 ;;
esac
stage="$work/pkg"
mkdir "$stage"
cp "$panel/choice.blood" "$panel/limits.blood" "$panel/powerui.blood" "$panel/request_model.blood" "$stage/"
cp "$fixtures/package.blood" "$fixtures/main.blood" "$fixtures/support.blood" "$fixtures/fake.m" "$stage/"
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
strings -a "$work/fixture" > "$work/strings"
otool -L "$work/fixture" > "$work/libs"
grep -q ClotFixturePowerUIClient "$work/strings"
# Blood's native runtime contributes generic libSystem helpers of its own;
# allow only its Foundation/CoreFoundation/libobjc/libSystem dependencies and
# forbid fixture/production loader, framework, diagnostic, writer or hardware
# entry points before the binary is executed.
if ! awk '/\.(dylib|framework)/ && !/(Foundation|CoreFoundation)\.framework|libobjc\.A\.dylib|libSystem\.B\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    echo "Unexpected linked library in PowerUI fixture" >&2
    exit 1
fi
if grep -Eq '_(dlopen|IOService|IOConnect|AppleSMC|SMC|Authorization|IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource|sysctlbyname|proc_pidpath|proc_listallpids|proc_name|posix_spawn|execv|execve|system|socket|connect|setuid|seteuid|geteuid|getuid)$' "$work/imports" ||
   grep -Eq '_(open|openat|rename|renameat|renamex_np|renameatx_np|link|linkat|unlink|unlinkat|fsync|fchmod|mkdir|chmod)$' "$work/imports" ||
   grep -Eq 'PowerUI\.framework|PowerUISmartChargeClient|temporarilyOverride|disableMCL|enableMCL|powerui_attempt_change|powerui_verify_fresh|clot_history_|sysctlbyname|proc_pidpath|proc_listallpids|proc_name|IOPSCopy|IOService|AppleSMC|PrivateFrameworks/PowerUI' "$work/strings" ||
   grep -Eq 'PowerUI|IOKit|AppKit|UserNotifications|Security|SMC' "$work/libs"; then
    echo "Unexpected live dependency in PowerUI fixture" >&2
    exit 1
fi
"$work/fixture"
echo "Offline PowerUI fixture: static checks passed"
