#!/bin/sh
# Compile the unchanged battery guard with local IOPS fakes only.
set -eu
cd "$(dirname "$0")"
mode=${1:-release}
case "$mode" in dev|release) ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-unplugged.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/pkg"
cp ../../power.blood main.blood package.blood fake.c "$work/pkg/"
(
    cd "$work/pkg"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=13.0
    blood check
    blood build "--$mode" -o "$work/fixture"
)
nm -u "$work/fixture" > "$work/imports"
otool -L "$work/fixture" > "$work/libs"
if grep -Eq ' _(IO|dlopen|posix_spawn|execv|system$)' "$work/imports" ||
   grep -Eq 'IOKit|PowerUI|AppKit|UserNotifications' "$work/libs"; then
    echo "Unexpected live dependency in unplugged power fixture" >&2
    exit 1
fi
"$work/fixture" || {
    code=$?
    echo "Unplugged power fixture failed with status $code" >&2
    exit "$code"
}
echo "Offline unplugged power guard ($mode): 24 scenarios passed"
