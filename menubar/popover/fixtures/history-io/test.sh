#!/bin/sh
# Offline History I/O integration fixture (macOS).
# Stages real production history_io/history_store/history_protection and
# history_file.m with fixture.m; in the staged copy only, clot_history_path is
# renamed unused and replaced by a temporary-root path (fail closed otherwise).
# Never launches or registers an app, uses AppKit, hardware or real user paths.
set -eu

fail() { printf 'history-io fixture: %s\n' "$*" >&2; exit 1; }

cd "$(dirname "$0")"
fixtures=$(pwd -P)
popover=$(CDPATH= cd -- "$fixtures/../.." && pwd -P)
repo=$(CDPATH= cd -- "$popover/../.." && pwd -P)
. "$repo/packaging/toolchain.conf"

[ "$#" -le 1 ] || fail "usage: sh test.sh [dev|release]"
case ${1:-release} in
    release) buildflag=--release ;;
    dev) buildflag=--dev ;;
    *) fail "usage: sh test.sh [dev|release]" ;;
esac

command -v python3 >/dev/null 2>&1 || fail "python3 not found"
command -v blood >/dev/null 2>&1 || fail "blood not found (need $BLOOD_VERSION)"
version=$(BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood --version 2>&1) || fail "blood --version failed"
case $version in
    "blood $BLOOD_VERSION"|"blood $BLOOD_VERSION "*) ;;
    *) fail "Blood $BLOOD_VERSION required (found: $version)" ;;
esac

tmp=${TMPDIR:-/tmp}
case $tmp in /*) tmp=${tmp%/} ;; *) tmp=/tmp ;; esac
[ -d "$tmp" ] || tmp=/tmp
# A developer or runner can have TMPDIR under HOME. Use the system temporary
# directory instead so the executable can always reject paths inside HOME.
case "$tmp/" in "${HOME:-/}/"*) tmp=/tmp ;; esac
work=$(mktemp -d "$tmp/clot-history-io.XXXXXXXX") || fail "mktemp failed under $tmp"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
[ -n "$work" ] && [ -d "$work" ] || fail "missing temporary work root"
state="$work/state"
mkdir "$state"
chmod 700 "$state"
[ -d "$state" ] || fail "missing temporary state root"

stage="$work/pkg"
mkdir "$stage"
cp "$repo/battery.blood" "$stage/" || fail "missing battery.blood"
cp "$repo/menubar/preview/estimate_model.blood" "$stage/" || fail "missing estimate_model.blood"
for unit in load_model runtime_model flow_model health_model history_model history_store history_protection history_io; do
    cp "$popover/$unit.blood" "$stage/" || fail "missing $unit.blood"
done
cp "$popover/history_file.m" "$stage/" || fail "missing history_file.m"
cp "$fixtures/package.blood" "$fixtures/main.blood" "$fixtures/fixture.m" "$stage/" || fail "missing fixture source"

grep -Fq 'const char *clot_history_path(void) {' "$fixtures/fixture.m" || fail "missing fixture path replacement"
sed -i '' 's/^const char \*clot_history_path(void) {/const char *clot_history_path_unused(void) {/' "$stage/history_file.m"
grep -Fq 'const char *clot_history_path_unused(void) {' "$stage/history_file.m" || fail "missing staged unused definition"
if grep -Fq 'const char *clot_history_path(void) {' "$stage/history_file.m"; then
    fail "staged original clot_history_path definition remains"
fi
[ "$(grep -Fc 'clot_history_path_unused' "$stage/history_file.m")" = 1 ] || fail "staged unused definition is referenced"

run_blood() {
    (cd "$stage" && BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET="$MACOS_TARGET" blood "$@")
}
if ! run_blood check >"$work/check.log" 2>&1; then cat "$work/check.log" >&2; fail "blood check failed"; fi
if ! run_blood build "$buildflag" -o "$work/fixture" >"$work/build.log" 2>&1; then cat "$work/build.log" >&2; fail "blood build failed"; fi

nm -u "$work/fixture" > "$work/imports" || fail "cannot inspect imports"
nm "$work/fixture" > "$work/symbols" || fail "cannot inspect symbols"
strings -a "$work/fixture" > "$work/strings"
otool -L "$work/fixture" > "$work/libs"
grep -q ' _clot_history_path$' "$work/symbols" || fail "fixture path replacement missing"
if ! awk '/\.(dylib|framework)/ && !/(Foundation|CoreFoundation)\.framework|libobjc\.A\.dylib|libSystem\.B\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    fail "unexpected linked library in History I/O fixture"
fi
if grep -Eq '_(dlopen|IOService|IOConnect|AppleSMC|SMC|Authorization|IOPSCopyPowerSourcesInfo|IOPSCopyPowerSourcesList|IOPSGetPowerSourceDescription|IOPSGetProvidingPowerSourceType|IOPSNotificationCreateRunLoopSource|sysctlbyname|posix_spawn|execv|execve|system|setuid|seteuid|geteuid|getuid)$' "$work/imports" ||
   grep -Eq 'OBJC_CLASS_\$_(NSApplication|SMAppService|UNUserNotificationCenter)|AppKit|IOKit|UserNotifications|Security|ServiceManagement' "$work/libs" "$work/strings"; then
    fail "unexpected live dependency in History I/O fixture"
fi

status=0
CLOT_FIXTURE_ROOT= CLOT_FIXTURE_TMP= "$work/fixture" upgrade 0 >/dev/null 2>&1 || status=$?
[ "$status" = 10 ] || fail "missing temporary root did not fail closed"
python3 "$fixtures/check.py" listing "$state" || fail "missing-root run created files"

run_fixture() {
    phase=$1
    shift
    status=0
    CLOT_FIXTURE_ROOT="$state" CLOT_FIXTURE_TMP="$tmp" "$work/fixture" "$@" || status=$?
    [ "$status" = 0 ] || fail "phase $phase failed (exit $status)"
}

crc=$(python3 "$fixtures/check.py" v1 "$state/history.bin") || fail "v1 generation failed"
[ -n "$crc" ] || fail "missing v1 CRC"
run_fixture upgrade upgrade "$crc"
python3 "$fixtures/check.py" backup "$state/history.v1.bin" || fail "backup check failed"
python3 "$fixtures/check.py" v2 "$state/history.bin" 78 60 78 0 1800000001000000000 1800000060000000000 || fail "upgraded v2 check failed"
python3 "$fixtures/check.py" listing "$state" history.bin history.v1.bin || fail "unexpected files after upgrade"

python3 "$fixtures/check.py" external "$state/external.bin" || fail "external generation failed"
run_fixture replace replace-guard
python3 "$fixtures/check.py" external-check "$state/history.bin" || fail "external replacement was not preserved"
python3 "$fixtures/check.py" backup "$state/history.v1.bin" || fail "backup changed after replace conflict"
python3 "$fixtures/check.py" listing "$state" history.bin history.v1.bin || fail "unexpected files after replace conflict"

run_fixture delete delete-clear-save
python3 "$fixtures/check.py" absent "$state/history.v1.bin" || fail "backup survived Clear"
python3 "$fixtures/check.py" v2 "$state/history.bin" 56 55 56 0 1800000060000000000 1800000060000000000 || fail "post-Clear v2 check failed"
python3 "$fixtures/check.py" listing "$state" history.bin || fail "unexpected files after Clear/save"
printf 'Offline History I/O fixture (%s): passed\n' "${1:-release}"
