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

rstream() {
    count=${1:-13}
    idlew=${2-}
    cpu=${3-}
    mem=${4-}
    i=0
    while [ "$i" -lt "$count" ]; do
        printf 'Processes: synthetic\n2026/12/27 12:00:00\nLoad Avg: 0\n\n'
        printf '  PID\t IDLEW  %%CPU   MEM\n'
        if [ "$i" = 0 ]; then
            printf '\t1234    999      ?      10M\n'
        else
            if [ -n "$idlew" ]; then value_idle=$idlew; else value_idle=$i; fi
            if [ -n "$cpu" ]; then value_cpu=$cpu; else value_cpu=${i}.5; fi
            if [ -n "$mem" ]; then value_mem=$mem; else value_mem=${i}M; fi
            printf '\t1234    %s      %s     %s\n' "$value_idle" "$value_cpu" "$value_mem"
        fi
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

expect_resources() {
    out=$(/usr/bin/awk -v pid=1234 -v resources=1 -f "$parser")
    [ "$out" = "$1" ] || {
        printf 'Unexpected resource totals: %s\n' "$out" >&2
        exit 1
    }
}

reject_resources() {
    if out=$(/usr/bin/awk -v pid="${2-1234}" -v resources=1 -f "$parser" 2>&1) || [ -n "$out" ]; then
        printf 'Expected silent rejection (resources): %s\n' "$1" >&2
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

rstream | expect_resources 'samples=12 idle_wakeups=78 peak_interval=12 cpu_percent_avg=7.00 cpu_percent_peak=12.50 memory_mib_avg=6.50 memory_mib_peak=12.00'
rstream 13 0 0 1024K | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=1.00 memory_mib_peak=1.00'
rstream 13 0 0 1048576B | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=1.00 memory_mib_peak=1.00'
rstream 13 0 0 1.5M | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=1.50 memory_mib_peak=1.50'
rstream 13 0 0 2G+ | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=2048.00 memory_mib_peak=2048.00'
rstream 13 0 0 1T | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=1048576.00 memory_mib_peak=1048576.00'
rstream 13 0 0 0B | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=0.00 memory_mib_peak=0.00'
rstream 13 0 100000 1M | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=100000.00 cpu_percent_peak=100000.00 memory_mib_avg=1.00 memory_mib_peak=1.00'

rstream | reject 'default parser rejects resources header'
stream | reject_resources 'resources parser rejects default header'
for pid in '' 0 01234 +1234 1234x 1.234e3 2147483648; do
    rstream | reject_resources "resources pid: $pid" "$pid"
done
for header in 'PID IDLEW' 'PID IDLEW %CPU' 'PID IDLEW %CPU MEM EXTRA' 'PID IDLEW CPU MEM' 'PID IDLEW %CPU MEMORY' 'PID IDLEW MEM %CPU' 'PID %CPU IDLEW MEM' 'FOO IDLEW %CPU MEM' 'pid idlew %cpu mem'; do
    rstream | sed "5s/.*/$header/" | reject_resources "resources header: $header"
done
for value in +0 -1 1+ 1- 1e3 1.0 0x10 -- '1 2' 1000000000001 999999999999999999999; do
    rstream 13 "$value" | reject_resources "resources IDLEW: $value"
done
for value in '?' '-' +1 -1 1e3 1. .5 1,2 0x10 NaN inf '1 2' 100000.1 100001; do
    rstream 13 1 "$value" 1M | reject_resources "resources CPU: $value"
done
for value in 123 123m -1M 1.2.3M 1M-- 1X M '1 2' 1e3M 1M++ 1000000001M '?' 1.5Gx; do
    rstream 13 1 0.5 "$value" | reject_resources "resources memory: $value"
done
rstream 13 0 0 8M- | expect_resources 'samples=12 idle_wakeups=0 peak_interval=0 cpu_percent_avg=0.00 cpu_percent_peak=0.00 memory_mib_avg=8.00 memory_mib_peak=8.00'
rstream | sed '6s/?/bogus/' | reject_resources 'resources baseline CPU'
rstream | sed '6s/10M/10X/' | reject_resources 'resources baseline memory'
rstream | sed '6s/999/999x/' | reject_resources 'resources baseline IDLEW'
rstream | sed '6s/1234/4321/' | reject_resources 'resources baseline PID'
rstream | sed '7s/.*/1234 1 0.5/' | reject_resources 'resources row missing field'
rstream | sed '7s/.*/1234 1 0.5 2M extra/' | reject_resources 'resources row extra field'
rstream | sed '7s/.*/4321 1 0.5 2M/' | reject_resources 'resources measured PID mismatch'
rstream | sed '12p' | reject_resources 'resources duplicate row'
rstream | sed '12d' | reject_resources 'resources missing row'
rstream 12 | reject_resources 'resources too few samples'
rstream 14 | reject_resources 'resources too many samples'
{ rstream 12; printf 'PID IDLEW %%CPU MEM\n'; } | reject_resources 'resources interrupted'
{ rstream; printf '1234 1 0.5 1M\n'; } | reject_resources 'resources extra row'
reject_resources 'resources empty' </dev/null
printf 'ok: idle wakeup parser tests passed\n'
