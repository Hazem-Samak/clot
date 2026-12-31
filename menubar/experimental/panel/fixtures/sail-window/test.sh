#!/bin/sh
# Exercise the real AppKit content and Stop target without showing a window,
# activating Clot, touching preferences, or staging any power code.
set -eu
cd "$(dirname "$0")"
mode=${1:-release}
case "$mode" in dev|release) ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-sail-window.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/pkg"
mkdir "$stage"
cp ../../dialog.blood ../../sail_dialog.blood ../../choice.blood ../../limits.blood inspect.m "$stage/"
cp main.blood.in "$stage/main.blood"
sed -e 's/, "IOKit"//' -e '/symbols: \[/a\
            "fixture_inspect",
' -e '/macos: Link {/a\
            c_sources: ["inspect.m"]\
            c_flags: ["-fobjc-arc", "-Wall", "-Wextra", "-Werror"]
' ../../popover_package.blood > "$stage/package.blood"
(
    cd "$stage"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4
    blood check
    blood build "--$mode" -o "$work/fixture"
)
nm -u "$work/fixture" > "$work/imports"
otool -L "$work/fixture" > "$work/libs"
strings -a "$work/fixture" > "$work/strings"
if grep -Eq ' _(IO|dlopen|notify_|proc_|sysctlbyname|Authorization|setuid|seteuid)' "$work/imports" ||
   grep -Eq 'PowerUI|IOKit|AppleSMC|setMCLLimit|NSUserDefaults|makeKeyAndOrderFront|activateIgnoringOtherApps|runModal$' "$work/libs" "$work/strings"; then
    echo "Unexpected live dependency in Sailing UI fixture" >&2
    exit 1
fi
"$work/fixture"
echo "Offscreen Sailing status and Stop ($mode): passed"
