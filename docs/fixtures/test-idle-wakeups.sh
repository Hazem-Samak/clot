#!/bin/sh
# Only synthetic input. No process queries or app launches.
set -eu
export LC_ALL=C
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
parser=$here/idle-wakeups.awk

stream() {
    i=0
    while [ "$i" -lt "${1:-13}" ]; do
        printf 'Processes: synthetic\n2026/12/27 12:00:00\nLoad Avg: 0\n\n'
        printf '  PID\t IDLEW  \n'
        if [ "$i" = 0 ]; then value=999; else value=${2:-$i}; fi
        printf '\t1234    %s  \n' "$value"
        i=$((i + 1))
    done
}

accept() {
    out=$(stream 13 "$1" | /usr/bin/awk -v pid=1234 -f "$parser")
    [ "$out" = "samples=12 idle_wakeups=$2 peak_interval=$3" ] || {
        printf 'Unexpected totals: %s\n' "$out" >&2
        exit 1
    }
}

reject() {
    if out=$(/usr/bin/awk -v pid="${2-1234}" -f "$parser" 2>&1) || [ -n "$out" ]; then
        printf 'Expected silent rejection: %s\n' "$1" >&2
        exit 1
    fi
}

accept '' 78 12
accept 0 0 0
accept 1000000000000 12000000000000 1000000000000
for pid in '' 0 01234 +1234 1234x 1.234e3 2147483648; do
    stream | reject "pid: $pid" "$pid"
done
for value in +0 -1 1+ 1- 1e3 1.0 0x10 -- '1 2' 1000000000001 999999999999999999999; do
    stream 13 "$value" | reject "IDLEW: $value"
done
for header in 'PID' 'PID IDLEW EXTRA' 'PID IDLE' 'FOO IDLEW' 'pid idlew'; do
    stream | sed "5s/.*/$header/" | reject "header: $header"
done
for row in '4321 1' '01234 1' '1234x 1' '1234' '1234 -1' '1234 1000000000001'; do
    stream | sed "6s/.*/$row/" | reject "baseline: $row"
done
stream | sed '12p' | reject 'duplicate row'
stream | sed '12d' | reject 'missing row'
stream 12 | reject 'too few samples'
stream 14 | reject 'too many samples'
{ stream 12; printf 'PID IDLEW\n'; } | reject 'interrupted'
{ stream; printf '1234 1\n'; } | reject 'extra row'
reject 'empty' </dev/null
printf 'ok: idle wakeup parser tests passed\n'
