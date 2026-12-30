#!/bin/sh
# Standalone opt-in synthetic History format v2 codec benchmark.
#
# Usage: ./menubar/benchmarks/history_v2.sh [--hotpaths]
# --hotpaths adds sparse data, chart queries and observation timings; its
# iteration counts differ from the default full-store benchmark below.
#
# Builds and runs only inside a temporary directory. It never touches the real
# History file, Application Support, Downloads, hardware, AppKit/IOKit, or the
# network, and it does not modify the repository or the app build scripts.
# Input is synthetic: a full 30-day store (8,640 occupied buckets in each of
# battery, load and capacity; 656,672 bytes in v2). Five release-mode process
# runs each perform 20 warmup and 1,000 timed encodes, returning decodes and
# in-place decodes; the harness retains outputs and verifies byte/data hashes
# so release optimization cannot elide the work.
set -eu
umask 022
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd -P)
. "$REPO/packaging/toolchain.conf"
BLOOD=$BLOOD_VERSION
WORK=

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
cleanup() {
    s=$?; trap - EXIT HUP INT TERM
    [ -z "$WORK" ] || rm -rf -- "$WORK"
    exit "$s"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

make_work() {
    t=${TMPDIR:-/tmp}
    case $t in /*) t=${t%/} ;; *) t=/tmp ;; esac
    [ -d "$t" ] || t=/tmp
    WORK=$(mktemp -d "$t/clot-history-v2-bench.XXXXXX") || die "mktemp failed under $t"
    export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$WORK/blood-cache}"
}

check_blood() {
    command -v blood >/dev/null 2>&1 || die "blood not found (need $BLOOD)"
    v=$(cd "$WORK" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood --version 2>&1) || die "blood --version failed"
    case $v in "blood $BLOOD"|"blood $BLOOD "*) ;; *) die "Blood $BLOOD required (found: $v)" ;; esac
}

source=history_v2_bench
case "$#:${1:-}" in
    0:) ;;
    1:--hotpaths) source=history_hotpaths_bench ;;
    *) die "usage: $0 [--hotpaths]" ;;
esac

make_work
check_blood
STAGE="$WORK/src"
mkdir "$STAGE"
for f in \
    battery.blood \
    menubar/preview/estimate_model.blood \
    menubar/popover/runtime_model.blood \
    menubar/popover/load_model.blood \
    menubar/popover/health_model.blood \
    menubar/popover/flow_model.blood \
    menubar/popover/history_model.blood \
    menubar/popover/history_store.blood \
    menubar/benchmarks/$source.blood \
    menubar/benchmarks/package.blood; do
    cp "$REPO/$f" "$STAGE/" || die "missing source: $f"
done

run() {
    (cd "$STAGE" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 \
        MACOSX_DEPLOYMENT_TARGET="$MACOS_TARGET" "$@")
}
run blood check
run blood build --release -o "$WORK/history-v2-bench"
nm "$WORK/history-v2-bench" > "$WORK/symbols" || die "cannot inspect benchmark symbols"
if grep -Fq 'clot_history_' "$WORK/symbols"; then
    die "benchmark unexpectedly references History file bridge symbols"
fi

printf '%s (Blood %s, release, synthetic)\n' "$source" "$BLOOD"
i=1
while [ "$i" -le 5 ]; do
    printf 'run %s: ' "$i"
    "$WORK/history-v2-bench"
    i=$((i + 1))
done
