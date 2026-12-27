# LC_ALL=C top -c d -l 13 -s 5 -pid <PID> -stats pid,idlew
# Print only after validating the complete stream, including the baseline.
function reject() {
    bad = 1
    exit 1
}

BEGIN {
    if (pid !~ /^[1-9][0-9]*$/ || pid + 0 > 2147483647) reject()
}

NF == 0 { next }

waiting {
    # String comparison rejects leading zeros, signs and exponents in the PID.
    if (NF != 2 || ("p" $1) != ("p" pid)) reject()
    # Cap each interval so even the largest accepted sum is exact in awk.
    if ($2 !~ /^[0-9]+$/ || $2 + 0 > 1000000000000) reject()
    if (rows++ > 0) {
        total += $2
        if ($2 + 0 > peak) peak = $2 + 0
    }
    waiting = 0
    next
}

$1 == "PID" {
    if (NF != 2 || $2 != "IDLEW" || rows >= 13) reject()
    waiting = 1
    next
}

# Ignore system summaries (including the date), never stray process rows.
$1 ~ /^[+-]?[0-9]+$/ || $1 == "IDLEW" || $2 == "IDLEW" { reject() }

END {
    if (bad || waiting || rows != 13) exit 1
    printf "samples=12 idle_wakeups=%.0f peak_interval=%.0f\n", total, peak
}
