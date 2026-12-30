# LC_ALL=C top -c d -l 13 -s 5 -pid <PID> -stats pid,idlew
# LC_ALL=C top -c d -l 13 -s 5 -pid <PID> -stats pid,idlew,cpu,mem (resources=1)
# Print only after validating the complete stream, including the baseline.
function reject() {
    bad = 1
    exit 1
}

function cpu_value(s) {
    if (s !~ /^[0-9]+(\.[0-9]+)?$/ || s + 0 > 100000) return -1
    return s + 0
}

function mem_mib(s,   u, n, v) {
    if (s !~ /^[0-9]+(\.[0-9]+)?[BKMGT][+-]?$/) return -1
    if (s ~ /[+-]$/) s = substr(s, 1, length(s) - 1)
    u = substr(s, length(s), 1)
    n = substr(s, 1, length(s) - 1)
    v = n + 0
    if (v > 1000000000) return -1
    if (u == "B") v /= 1048576
    else if (u == "K") v /= 1024
    else if (u == "G") v *= 1024
    else if (u == "T") v *= 1048576
    if (v > 1000000000000) return -1
    return v
}

BEGIN {
    if (pid !~ /^[1-9][0-9]*$/ || pid + 0 > 2147483647) reject()
}

NF == 0 { next }

waiting {
    # String comparison rejects leading zeros, signs and exponents in the PID.
    if (NF != (resources ? 4 : 2) || ("p" $1) != ("p" pid)) reject()
    # Cap each interval so even the largest accepted sum is exact in awk.
    if ($2 !~ /^[0-9]+$/ || $2 + 0 > 1000000000000) reject()
    if (resources) {
        mem = mem_mib($4)
        cpu = cpu_value($3)
        # top has no previous sample for its first CPU delta.
        if (mem < 0 || (cpu < 0 && (rows || $3 != "?"))) reject()
    }
    if (rows++ > 0) {
        total += $2
        if ($2 + 0 > peak) peak = $2 + 0
        if (resources) {
            cpu_sum += cpu
            if (cpu > cpu_peak) cpu_peak = cpu
            mem_sum += mem
            if (mem > mem_peak) mem_peak = mem
        }
    }
    waiting = 0
    next
}

$1 == "PID" {
    if (resources) {
        if (NF != 4 || $2 != "IDLEW" || $3 != "%CPU" || $4 != "MEM" || rows >= 13) reject()
    } else {
        if (NF != 2 || $2 != "IDLEW" || rows >= 13) reject()
    }
    waiting = 1
    next
}

# Ignore system summaries (including the date), never stray process rows.
$1 ~ /^[+-]?[0-9]+$/ || $1 == "IDLEW" || $2 == "IDLEW" { reject() }
{
    if (resources) {
        for (i = 1; i <= NF; i++)
            if ($i == "IDLEW" || $i == "%CPU" || $i == "MEM") reject()
    }
}

END {
    if (bad || waiting || rows != 13) exit 1
    if (resources) {
        printf "samples=12 idle_wakeups=%.0f peak_interval=%.0f cpu_percent_avg=%.2f cpu_percent_peak=%.2f memory_mib_avg=%.2f memory_mib_peak=%.2f\n", total, peak, cpu_sum / 12, cpu_peak, mem_sum / 12, mem_peak
    } else {
        printf "samples=12 idle_wakeups=%.0f peak_interval=%.0f\n", total, peak
    }
}
