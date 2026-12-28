#!/bin/sh
# No real client or dynamic loader is linked into the test program.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-status.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
case ${1:-release} in
    release) set -- -O2 ;;
    dev) set -- -O0 ;;
    asan) set -- -O1 -fsanitize=address ;;
    ubsan) set -- -O1 -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) exit 2 ;;
esac
xcrun clang -arch arm64 -Wall -Wextra -Werror "$@" -framework Foundation \
    -framework CoreFoundation reader.m -o "$work/test"
nm -u "$work/test" > "$work/imports"
strings -a "$work/test" > "$work/strings"
grep -q ClotTestChargeClient "$work/strings"
if grep -Eq '_(dlopen|IOConnect|IOService|IOPS|Authorization)' "$work/imports" ||
   grep -Eq 'PowerUI\.framework|PowerUISmartChargeClient|setMCLLimit|temporarilyOverride|disableMCL|enableMCL' "$work/strings"; then
    echo "Unexpected live dependency" >&2
    exit 1
fi

count=0
diagnostic=''
verify() {
    scenario=$1 expected=$2 output=$3
    shift 3
    status=0
    actual=$(CLOT_TEST_CASE="$scenario" "$work/test" "$@" 2>"$work/error") || status=$?
    error=$(cat "$work/error")
    if [ "$status" != "$expected" ] || [ "$actual" != "$output" ] || [ "$error" != "${diagnostic:-}" ]; then
        echo "Failed: $scenario, exit $status: $actual" >&2
        cat "$work/error" >&2
        exit 1
    fi
    count=$((count + 1))
}
reject() {
    code=$1
    shift
    for scenario do verify "$scenario" "$code" '' --read-once; done
}
reject_saved() {
    code=$1
    shift
    for scenario do verify "$scenario" "$code" '' --saved-only; done
}

verify default 2 ''
verify default 2 '' --read
verify default 2 '' --read-once extra
reject 10 unsupported options disabled malformed configured-error float short wrong-type
reject 11 current-error zero
reject 12 ui-error ui-failed ui-missing ui-state-missing ui-allowed-missing ui-late-error
reject 13 flags-error flags-failed flags-missing engaged-missing limited-missing flags-late-error
reject 3 missing-methods
reject 4 no-client
diagnostic='conflict current=80 uiLimit=80 uiOverride=1 flagsOverride=0'
reject 16 conflict
diagnostic='conflict current=100 uiLimit=100 uiOverride=0 flagsOverride=1'
reject 16 ui-denies-full
diagnostic='conflict current=100 uiLimit=80 uiOverride=1 flagsOverride=1'
reject 17 limit-conflict
diagnostic='conflict current=100 uiLimit=80 uiOverride=1 flagsOverride=0'
reject 18 both
diagnostic=''
reject 15 changed
reject 5 exception
verify default 0 'configured=80 current=80 uiLimit=80 uiState=7 obc=0 limited=1 uiOverride=1 flagsOverride=1' --read-once
verify denied 0 'configured=80 current=80 uiLimit=80 uiState=7 obc=0 limited=1 uiOverride=0 flagsOverride=0' --read-once
verify unknown 0 'configured=80 current=80 uiLimit=80 uiState=77 obc=0 limited=1 uiOverride=1 flagsOverride=1' --read-once
verify different 0 'configured=80 current=100 uiLimit=100 uiState=7 obc=0 limited=1 uiOverride=1 flagsOverride=1' --read-once
verify full 0 'configured=100 current=100 uiLimit=100 uiState=7 obc=0 limited=1 uiOverride=1 flagsOverride=1' --read-once
diagnostic=''
verify default 2 '' --saved
verify default 2 '' --saved-only extra
verify default 2 '' --saved-only --read-once
verify default 2 '' --read-once --saved-only
verify default 2 '' ''
verify missing-methods 3 '' --saved-only
verify saved-subset 3 '' --read-once
verify saved-subset 0 'configured=80' --saved-only
reject_saved 10 options-error out-of-range unsupported options disabled malformed configured-error enabled-error float short wrong-type
reject_saved 4 no-client second-no-client
reject_saved 5 exception second-exception
reject_saved 15 second-options-error second-out-of-range changed second-changed second-disabled second-malformed second-configured-error second-enabled-error second-options second-float second-unsupported
for scenario in current-error zero ui-error ui-failed ui-missing ui-state-missing ui-allowed-missing ui-late-error flags-error flags-failed flags-missing engaged-missing limited-missing flags-late-error conflict ui-denies-full limit-conflict both different denied unknown; do
    verify "$scenario" 0 'configured=80' --saved-only
done
verify default 0 'configured=80' --saved-only
for target in 85 90 95; do
    verify "saved-$target" 0 "configured=$target" --saved-only
done
verify full 0 'configured=100' --saved-only
verify saved-proof 0 'configured=80' --saved-only
[ "$count" = 99 ] || { echo "Missing charge-status cases" >&2; exit 1; }
echo "Offline charge status: $count cases passed"
