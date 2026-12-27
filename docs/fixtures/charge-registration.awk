# Read /usr/bin/pmset -g battlimit output from stdin and classify one
# registered manual charge limit. Exit 0 for a matching canonical registration,
# 1 for a canonical registration with a different limit, and 2 for anything
# unknown or invalid. Invalid input is silent; raw input is never printed, and
# owner values are never retained, compared or printed.

function reject() {
    bad = 1
    exit 2
}

# Only the flag combination seen on the verified build is understood.
# Different owners may register the same limit. Validate then discard them.
function field(name, value) {
    if (seen[name]++) reject()
    field_count++
    if (name == "chargeSocLimitOwner") {
        if (length(value) > 18 || value !~ /^(0|[1-9][0-9]*)$/) reject()
    } else if (name == "chargeSocLimitSoc") {
        if (value !~ /^([1-9][0-9]?|100)$/) reject()
        if (records && value != first_soc) reject()
        first_soc = value
    } else if (name == "chargeSocLimitReason") {
        if (value != "manualChargeLimit") reject()
    } else if (name == "Terminated" || name == "chargeSocLimitNoChargeToFull") {
        if (value !~ /^0$/) reject()
    } else if (name == "chargeSocLimitDrain" || name == "chargeSocLimitIsEOC") {
        if (value !~ /^1$/) reject()
    } else reject()
}

BEGIN {
    if (expected !~ /^(80|85|90|95)$/) reject()
    state = "start"
}

{
    bytes += length($0) + 1
    if (bytes > 32768 || length($0) > 512) reject()

    line = $0
    sub(/^[ \t\r]+/, "", line)
    sub(/[ \t\r]+$/, "", line)
    if (line == "") reject()

    if (state == "start") {
        if (line != "Battery level limits:") reject()
        state = "open"
        next
    }
    if (state == "open") {
        if (line != "(") reject()
        state = "record"
        next
    }
    if (state == "record") {
        if (line != "{") reject()
        if (records >= 16) reject()
        for (key in seen) delete seen[key]
        field_count = 0
        state = "fields"
        next
    }
    if (state == "fields") {
        if (line == "}" || line == "},") {
            if (field_count != 7) reject()
            records++
            if (line == "},") state = "record"
            else state = "close"
            next
        }
        if (line !~ /^[A-Za-z][A-Za-z0-9]*[ \t]*=[ \t]*[^ \t;]+[ \t]*;$/) reject()
        eq = index(line, "=")
        name = substr(line, 1, eq - 1)
        sub(/[ \t]+$/, "", name)
        value = substr(line, eq + 1)
        sub(/;$/, "", value)
        sub(/^[ \t]+/, "", value)
        sub(/[ \t]+$/, "", value)

        field(name, value)
        next
    }
    if (state == "close") {
        if (line != ")") reject()
        state = "done"
        next
    }
    reject()
}

END {
    if (bad) exit 2
    if (state != "done" || records < 1) exit 2
    if (records == 1) entries = "entry"
    else entries = "entries"
    if (first_soc == expected) {
        printf "Registered manual limit: %s%% (%d %s); matches expected %s%%.\n", first_soc, records, entries, expected
        exit 0
    }
    printf "Registered manual limit: %s%% (%d %s); does not match expected %s%%.\n", first_soc, records, entries, expected
    exit 1
}
