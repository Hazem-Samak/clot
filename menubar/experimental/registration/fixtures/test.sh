#!/bin/sh
# Isolated, offline, ordinary-user fixture tests for ClotRegistration.
# Never runs /usr/bin/pmset, the production binary, Clot, the app, SMC, IOKit,
# power, authorization, network or any elevated/service tool. The fixture
# bundle uses a synthetic host and a fixed fake command in its temp dir.
set -eu
umask 077
test "$(id -u)" != 0 || { echo 'refuse: run fixtures as ordinary user' >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$root/../../../packaging/toolchain.conf"
blood_bin=${BLOOD:-blood}
version=$(BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 "$blood_bin" --version)
case "$version" in "blood $BLOOD_VERSION"|"blood $BLOOD_VERSION "*) ;; *) echo "refuse: Blood $BLOOD_VERSION required: $version" >&2; exit 1 ;; esac

work=$(mktemp -d "${TMPDIR:-/tmp}/reg49.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$work/prod" "$work/fixture" "$work/fakelog" "$work/unit" "$work/pywork" "$work/blood-tmp"
export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1
export MACOSX_DEPLOYMENT_TARGET="$MACOS_TARGET"
sdk_min="-mmacosx-version-min=$MACOS_TARGET"
unset PYTHONOPTIMIZE

# 1. Production offline build (compile/test/lint/import checks; NEVER executed).
cp "$root"/*.blood "$root"/registration.c "$work/prod/"
(
    cd "$work/prod"
    TMPDIR="$work/blood-tmp" "$blood_bin" check .
    for mode in dev release; do
        TMPDIR="$work/blood-tmp" "$blood_bin" test "--$mode" --engine native
    done
    TMPDIR="$work/blood-tmp" "$blood_bin" lint .
    TMPDIR="$work/blood-tmp" "$blood_bin" build --release -o "$work/ClotRegistration.prod"
) > "$work/prod.log" 2>&1 || { cat "$work/prod.log" >&2; exit 1; }
cat "$work/prod.log"
expected=$(awk -f "$root/../../test-count.awk" "$root"/*.blood)
test "$(grep -Ec "^ok .* passed=$expected failed=0 skipped=0 refused=0$" "$work/prod.log")" = 2
echo "offline tests passed: dev and release ($expected each)"
grep -q '0 lint findings' "$work/prod.log"

nm "$work/ClotRegistration.prod" > "$work/prod.symbols"
sh "$root/../../stdio-imports.sh" "$work/ClotRegistration.prod" "$work/prod" registration > "$work/prod.imports"
grep -q ' _registration_copy$' "$work/prod.symbols" || { echo 'missing registration_copy' >&2; exit 1; }
LC_ALL=C /usr/bin/strings -a "$work/ClotRegistration.prod" > "$work/prod.strings"
sh "$root/audit.sh" "$work/prod.imports" "$work/prod.strings"
# A second call can reuse the runtime import. Reject it at the source boundary.
printf '%s\n' 'int bad(void) { return open("unexpected", 0); }' > "$work/prod/unexpected.c"
if sh "$root/../../stdio-imports.sh" "$work/ClotRegistration.prod" "$work/prod" registration >/dev/null 2>&1; then exit 1; fi
rm "$work/prod/unexpected.c"
for bad in _open '_openat$NOCANCEL' _accept _IOServiceMatching _posix_spawnp _execve; do
    { cat "$work/prod.imports"; printf '\n%s\n' "$bad"; } > "$work/bad.imports"
    if sh "$root/audit.sh" "$work/bad.imports" "$work/prod.strings"; then exit 1; fi
done
for bad in /bin/sh launchctl AppleSMC fixture_host; do
    { cat "$work/prod.strings"; printf '\n%s\n' "$bad"; } > "$work/bad.strings"
    if sh "$root/audit.sh" "$work/prod.imports" "$work/bad.strings"; then exit 1; fi
done
echo 'PASS production offline build/import/string checks (production binary was not executed)'

# 2. Fixture fake command and fake Clot parent (fixtures only).
FAKELOG="$work/fakelog"
xcrun clang -Wall -Wextra -Werror "$sdk_min" -DFAKE_LOG_DIR="\"$FAKELOG\"" "$here/fake_pmset.c" -o "$FAKELOG/pmset"
xcrun clang -Wall -Wextra -Werror "$sdk_min" "$here/fake_clot_parent.c" -o "$work/fake-clot-parent"

# 3. Fixture ClotRegistration bundle with simulated host: the fixed command path is replaced,
#    pointing at the fake command. Never uses /usr/bin/pmset.
cp "$root"/*.blood "$work/fixture/"
# Substitute only the sysctl function, exercising the real host decoder
# and argument ABI on supported and unsupported synthetic hosts.
sed -i '' 's/"sysctlbyname"/"fixture_host"/g' "$work/fixture/safety.blood" "$work/fixture/package.blood"
sed -i '' 's/"registration.c"/"registration.c", "fake_host.c"/' "$work/fixture/package.blood"
cp "$here/fake_host.c" "$work/fixture/"
python3 - "$root/registration.c" "$work/fixture/registration.c" "$FAKELOG/pmset" <<'PY'
import sys
from pathlib import Path
src, dst, fake = sys.argv[1:4]
text = Path(src).read_text()
needle = '"/usr/bin/pmset"'
assert text.count(needle) == 1
Path(dst).write_text(text.replace(needle, '"' + fake + '"'))
PY
(
    cd "$work/fixture"
    TMPDIR="$work/blood-tmp" "$blood_bin" check . >/dev/null
    TMPDIR="$work/blood-tmp" "$blood_bin" lint . >/dev/null
    TMPDIR="$work/blood-tmp" "$blood_bin" build --release -o "$work/ClotRegistration.fixture"
) > "$work/fixture.log" 2>&1 || { cat "$work/fixture.log" >&2; exit 1; }
LC_ALL=C /usr/bin/strings -a "$work/ClotRegistration.fixture" > "$work/fixture.strings"
if grep -Fq '/usr/bin/pmset' "$work/fixture.strings"; then
    echo 'fixture binary unexpectedly contains /usr/bin/pmset' >&2; exit 1
fi
grep -Fq "$FAKELOG/pmset" "$work/fixture.strings" || { echo 'fixture fake command path missing' >&2; exit 1; }
BUNDLE="$work/ClotFixture.app"
mkdir -p "$BUNDLE/Contents/MacOS"
cp "$work/ClotRegistration.fixture" "$BUNDLE/Contents/MacOS/ClotRegistration"
cp "$work/fake-clot-parent" "$BUNDLE/Contents/MacOS/Clot"
chmod 0755 "$BUNDLE/Contents/MacOS/ClotRegistration" "$BUNDLE/Contents/MacOS/Clot"
echo 'PASS fixture bundle built with fake command substituted; production pmset path absent from fixture'

# The host gate is evaluated before any fake query can run.
for mode in model build arch error empty overflow truncated embedded; do
    status=0
    CLOT_FIXTURE_HOST="$mode" "$BUNDLE/Contents/MacOS/Clot" --registration >"$work/out" 2>"$work/err" || status=$?
    test "$status" = 2 && test ! -s "$work/out" && test ! -s "$work/err" && test ! -e "$FAKELOG/invocations.log" || exit 1
done
printf 'ok75\n' > "$FAKELOG/scenario"
status=0
CLOT_FIXTURE_HOST=without-nul "$BUNDLE/Contents/MacOS/Clot" --registration || status=$?
test "$status" = 195
unset CLOT_FIXTURE_HOST
echo 'PASS host FFI: wrong model/build/arch, errors and sizes, exact bytes without counted terminator'

# 4. C transport unit: real interval signals interrupt poll/sleep/waitpid paths;
#    success still captured and strict buffer/args refusals hold.
cp "$work/fixture/registration.c" "$work/unit/registration_fixture.c"
cp "$here/test_transport.c" "$work/unit/test_transport.c"
rm -f "$FAKELOG/count" "$FAKELOG/invocations.log" "$FAKELOG/hang.pid"
printf 'slow300\n' > "$FAKELOG/scenario"
(
    cd "$work/unit"
    xcrun clang -Wall -Wextra -Werror "$sdk_min" -I. test_transport.c -o test_transport
)
LC_ALL=C /usr/bin/strings -a "$work/unit/test_transport" | grep -Fq "$FAKELOG/pmset" || { echo 'unit fixture missing fake path' >&2; exit 1; }
if LC_ALL=C /usr/bin/strings -a "$work/unit/test_transport" | grep -Fq '/usr/bin/pmset'; then echo 'unit harness unexpectedly references real pmset' >&2; exit 1; fi

"$work/unit/test_transport"

# 5. Real two-process fixture bundle scenarios (fake parent Clot -> fixture
#    ClotRegistration -> fake command child) with fake logs under temp dir.
python3 -B "$here/test_registration.py" "$BUNDLE" "$FAKELOG" "$work/pywork"

echo 'All isolated ClotRegistration fixture tests passed; no real pmset, power, SMC, IOKit, authorization, network or live app was used.'
