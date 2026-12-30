#!/bin/sh
# Optional, supervised observation of an already running Clot. Never invoked by
# the app, the build or CI. Keep process paths and raw top summaries private.
set -eu
export LC_ALL=C
fail() { printf '%s\n' "$1" >&2; exit 1; }
resources=0
if [ "${1-}" = "--resources" ]; then
    resources=1
    shift
fi
[ "$#" -eq 2 ] || fail "usage: sample-idle.sh [--resources] PID /absolute/path/to/Clot.app"
pid=$1
case $pid in ''|0*|*[!0-9]*) fail "Expected a positive decimal PID." ;; esac
[ "$pid" -le 99999 ] 2>/dev/null || fail "PID out of range."
case $2 in /*.app) ;; *) fail "Expected an absolute app bundle path." ;; esac
exe=$2/Contents/MacOS/Clot
[ -f "$exe" ] && [ -x "$exe" ] || fail "Clot executable not found."
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)

if [ "$resources" -eq 1 ]; then
    stats=pid,idlew,cpu,mem
    metrics='idle wakeups, CPU and memory'
else
    stats=pid,idlew
    metrics='idle wakeups'
fi

identity() {
    /bin/ps -ww -p "$pid" -o lstart= -o comm= 2>/dev/null
}
before=$(identity) || fail "Process unavailable."
[ "/${before#*/}" = "$exe" ] || fail "The PID does not match this Clot app."

start=$(/bin/date +%s)
raw=$(/usr/bin/top -c d -l 13 -s 5 -pid "$pid" -stats "$stats" 2>/dev/null) ||
    fail "Sampling failed. Record $metrics as unavailable."
end=$(/bin/date +%s)
after=$(identity) || fail "Process ended. Discard this sample."
[ "$before" = "$after" ] || fail "Process changed. Discard this sample."
elapsed=$((end - start))
[ "$elapsed" -ge 59 ] && [ "$elapsed" -le 65 ] || fail "Timing interrupted. Discard this sample."

printf '%s\n' "$raw" | /usr/bin/awk -v pid="$pid" -v resources="$resources" -f "$here/idle-wakeups.awk" ||
    fail "Incomplete or unsupported top output. Record $metrics as unavailable."
