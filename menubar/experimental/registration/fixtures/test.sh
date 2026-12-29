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
blood_bin=${BLOOD:-blood}
version=$("$blood_bin" --version 2>/dev/null | sed -n '1p')
case "$version" in "blood 0.0.22"*) ;; *) echo "refuse: Blood 0.0.22 required: $version" >&2; exit 1 ;; esac

work=$(mktemp -d "${TMPDIR:-/tmp}/reg49.XXXXXX")
trap 'rm -rf -- "$work"' EXIT INT TERM HUP
mkdir -p "$work/prod" "$work/fixture" "$work/fakelog" "$work/unit" "$work/pywork" "$work/blood-tmp"
export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1
export MACOSX_DEPLOYMENT_TARGET=13.0
sdk_min="-mmacosx-version-min=13.0"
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
test "$(grep -Ec '^ok .* passed=10 failed=0 skipped=0 refused=0$' "$work/prod.log")" = 2
echo 'offline tests passed: dev and release (10 each)'
grep -q '0 lint findings' "$work/prod.log"

nm "$work/ClotRegistration.prod" > "$work/prod.symbols"
nm -u "$work/ClotRegistration.prod" > "$work/prod.imports"
grep -q ' _registration_copy$' "$work/prod.symbols" || { echo 'missing registration_copy' >&2; exit 1; }
for sym in clock_gettime_nsec_np getuid geteuid getppid getpid sysctlbyname proc_pidpath posix_spawn posix_spawn_file_actions_addchdir_np posix_spawn_file_actions_addopen posix_spawn_file_actions_adddup2 posix_spawn_file_actions_addclose posix_spawn_file_actions_init posix_spawn_file_actions_destroy posix_spawnattr_init posix_spawnattr_destroy posix_spawnattr_setflags pipe poll read close waitpid kill; do
    grep -q "_$sym\$" "$work/prod.imports" || { echo "missing expected import _$sym" >&2; cat "$work/prod.imports" >&2; exit 1; }
done
if grep -Eq '_(Authorization|SMJob|IOService|IOConnect|IOPSCopy|IOPS[A-Za-z]*|CFPreferences|notify_|system|popen|posix_spawnp|execv|execve|fork|socket$|connect|bind|listen|accept|proc_listallpids|proc_name|setuid|seteuid|setgid|setgroups|open$)' "$work/prod.imports"; then
    echo 'forbidden production import' >&2; grep -E '_(Authorization|SMJob|IOService|IOConnect|IOPSCopy|IOPS[A-Za-z]*|CFPreferences|notify_|system|popen|posix_spawnp|execv|execve|fork|socket$|connect|bind|listen|accept|proc_listallpids|proc_name|setuid|seteuid|setgid|setgroups|open$)' "$work/prod.imports" >&2; exit 1
fi
LC_ALL=C /usr/bin/strings -a "$work/ClotRegistration.prod" > "$work/prod.strings"
grep -Fq '/usr/bin/pmset' "$work/prod.strings" || { echo 'production fixed pmset path missing' >&2; exit 1; }
grep -Fq 'battlimit' "$work/prod.strings" || { echo 'production fixed battlimit arg missing' >&2; exit 1; }
if grep -Eq 'PowerUI|IOKit|IOService|IOPowerSources|AppleSMC|CFPreferences|Authorization|SMJob|launchd|launchctl|osascript|/bin/sh|sudo|IOPSLimit' "$work/prod.strings"; then
    echo 'forbidden live-action string in production binary' >&2; exit 1
fi
echo 'PASS production offline build/import/string checks (production binary was not executed)'

# 2. Fixture fake command and fake Clot parent (fixtures only).
FAKELOG="$work/fakelog"
xcrun clang -Wall -Wextra -Werror "$sdk_min" -DFAKE_LOG_DIR="\"$FAKELOG\"" "$here/fake_pmset.c" -o "$FAKELOG/pmset"
xcrun clang -Wall -Wextra -Werror "$sdk_min" "$here/fake_clot_parent.c" -o "$work/fake-clot-parent"

# 3. Fixture ClotRegistration bundle: the fixed command path is replaced,
#    pointing at the fake command. Never uses /usr/bin/pmset.
cp "$root"/*.blood "$work/fixture/"
# Emulate the supported host in the disposable copy so the fixture also
# works on other Apple silicon Macs. Keep the uid and path checks real.
sed -i '' 's/!host_supported()/!host_rule(true, true, true)/' "$work/fixture/main.blood"
grep -Fq '!host_rule(true, true, true)' "$work/fixture/main.blood"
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
