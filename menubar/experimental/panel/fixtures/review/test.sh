#!/bin/sh
# Compile the panel flow and guarded setter against an in-memory client only.
set -eu
cd "$(dirname "$0")"
mode=${1:-release}
case "$mode" in dev|release) ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-review.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/pkg"
mkdir "$stage"
cp ../../choice.blood ../../limits.blood ../../request_model.blood main.blood fake.m package.blood "$stage/"
controller=../../../../../controller/preview
cp "$controller/controller.blood" "$controller/sailing.blood" "$stage/"
# Keep production logic intact. Replace the entry point, service bindings,
# library path and class name in the disposable package.
sed 's/@objc_class("NSProcessInfo")/@objc_class("ClotFixtureArguments")/' \
    ../../request.blood > "$stage/request.blood"
sed -e '/^pub fn main()/,$d' \
    -e 's/"sleep"/"fixture_wait"/' \
    -e 's/"notify_register_check"/"fixture_register"/' \
    -e 's/"notify_get_state"/"fixture_state"/' \
    -e 's/"notify_check"/"fixture_check"/' \
    -e 's/"notify_cancel"/"fixture_cancel"/' \
    -e 's/"clock_gettime_nsec_np"/"fixture_clock"/' ../../main.blood > "$stage/review.blood"
sed -e 's/"dlopen"/"fixture_load"/' \
    -e 's@"/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI"@"fixture"@' \
    -e 's/"PowerUISmartChargeClient"/"ClotFixtureReview"/' ../../powerui.blood > "$stage/powerui.blood"
(
    cd "$stage"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4
    blood check
    blood build "--$mode" -o "$work/fixture"
)
nm -u "$work/fixture" > "$work/imports"
otool -L "$work/fixture" > "$work/libs"
strings -a "$work/fixture" > "$work/strings"
grep -q 'ClotFixtureReview' "$work/strings"
grep -q 'ClotFixtureArguments' "$work/strings"
# Blood's debug runtime also links generic POSIX helpers. Check the
# production binary against the full denylist as well as both builds for
# direct power, notification and dynamic loader bindings.
if [ "$mode" = release ] && grep -Eq '(^|[[:space:]])_(posix_spawn|execv|system$|sysctlbyname|socket|connect$)' "$work/imports"; then
    echo "Unexpected production import in confirmation fixture" >&2
    exit 1
fi
if grep -Eq '(^|[[:space:]])_(IO|notify_|dlopen|proc_|setuid|seteuid)' "$work/imports" ||
   grep -Eq 'PowerUI\.framework|PowerUISmartChargeClient|AppleSMC' "$work/strings" ||
   ! awk '/\.(dylib|framework)/ && !/(Foundation|CoreFoundation)\.framework|libobjc\.A\.dylib|libSystem\.B\.dylib/ { bad = 1 } END { exit bad }' "$work/libs"; then
    echo "Unexpected live dependency in confirmation fixture" >&2
    exit 1
fi
"$work/fixture"
# Run controller unit tests with the same substituted services as the fixture.
cp "$controller"/*_tests.blood "$stage/"
expected=$(awk -f ../../../../test-count.awk "$controller"/*.blood)
(
    cd "$stage"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4
    blood check
    blood lint
    blood test "--$mode" --engine native > "$work/results" 2>&1 || { cat "$work/results"; exit 1; }
)
cat "$work/results"
grep -Eq "^ok .* passed=$expected failed=0 skipped=0 refused=0$" "$work/results"
echo "Offline confirmation guard ($mode): passed"
