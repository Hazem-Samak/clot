#!/bin/sh
# Emit nm -u for targets that cannot open files. Blood repairs missing stdio
# descriptors with /dev/null (and a pipe fallback) before entering Clot.
# Check the pinned arm64 runtime's call sites before discounting those imports.
# This is a regression check for reviewed builds, not a sandbox.
set -eu
export LC_ALL=C
[ "$#" = 3 ] || exit 2
exe=$1 stage=$2 role=$3
case $role in monitor|registration|fixture) ;; *) exit 2 ;; esac
fail() { echo "unexpected file access in $role: $*" >&2; exit 1; }

# An extra caller can share an existing import. Check staged FFI declarations
# and native sources too, including address-taking and Darwin symbol aliases.
set -- "$stage"/*.blood
for src in "$stage"/*.c "$stage"/*.m; do
    if [ -f "$src" ]; then set -- "$@" "$src"; fi
done
awk -v role="$role" '
    /^[[:space:]]*\/\// { next }
    FILENAME ~ /\.blood$/ {
        if (/"_*open(\$|")|\.open[[:space:]]*\(/) exit 1
        if (role == "monitor" && /"_*close(\$|")|\.close[[:space:]]*\(/) exit 1
        next
    }
    /(^|[^[:alnum:]_])_*open([^[:alnum:]_]|$)/ { exit 1 }
    role == "monitor" && /(^|[^[:alnum:]_])_*close([^[:alnum:]_]|$)/ { exit 1 }
' "$@" || fail "direct open/close reference"

work=$(mktemp -d "${TMPDIR:-/tmp}/clot-stdio.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
nm -u "$exe" > "$work/imports"
otool -tvV "$exe" > "$work/code"
awk -v role="$role" '
    /symbol stub for: _open$/ {
        opens++
        # Dev: one shared call. Release: stdin plus an outlined stdout/stderr call.
        if (prev ~ /literal pool for: "\/dev\/null"$/ && $2 == "bl") dev++
        else if (third ~ /literal pool for: "\/dev\/null"$/ && prev ~ /mov[[:space:]]+w1, #0x0$/ && $2 == "bl") input++
        else if (prev ~ /mov[[:space:]]+w1, #0x1$/ && $2 == "b") output++
        else bad = 1
    }
    /symbol stub for: _close$/ { closes++ }
    { third = second; second = prev; prev = $0 }
    END {
        if (bad || !((opens == 1 && dev == 1) ||
                     (opens == 2 && input == 1 && output == 1))) exit 1
        # Monitor ships in release mode: stdio cleanup and runtime wake descriptors.
        if (role == "monitor" && (opens != 2 || closes != 5)) exit 1
    }
' "$work/code" || fail "review Blood runtime call sites"
awk -v role="$role" '
    $NF == "_open" { opens++; next }
    $NF == "_close" && role == "monitor" { closes++; next }
    $NF ~ /^_+(open|close)(\$|$)/ && $NF != "_close" { exit 1 }
    { print }
    END { if (opens != 1 || (role == "monitor" && closes != 1)) exit 1 }
' "$work/imports" || fail "unexpected runtime imports"
