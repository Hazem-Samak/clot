#!/bin/sh
# Exercise the production lookup and raw-capacity reader against local C fakes, with no IOKit link.
set -eu
cd "$(dirname "$0")"
case ${1:-release} in dev|release) ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-pack.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/pkg"
cp ../../pack_service.blood ../../raw_level_model.blood main.blood package.blood fake.c "$work/pkg/"
(
    cd "$work/pkg"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=13.0
    blood check
    blood build "--${1:-release}" -o "$work/fixture"
)
nm -u "$work/fixture" > "$work/imports"
otool -L "$work/fixture" > "$work/libs"
if grep -Eq ' _(IO|dlopen|posix_spawn|execv|system$)' "$work/imports" ||
   grep -Eq 'IOKit|AppKit|UserNotifications' "$work/libs"; then
    echo "Unexpected live dependency in pack lookup fixture" >&2
    exit 1
fi
"$work/fixture"
echo "Offline pack service lookup (8 cases) and raw-level registry fixture (22 scenarios): passed (${1:-release})"
