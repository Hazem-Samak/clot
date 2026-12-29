#!/bin/sh
# Offline synthetic tests only. Never calls pmset, reads live power state,
# changes settings, or contains a real owner identifier.
set -eu
export LC_ALL=C
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
parser=$here/charge-registration.awk

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

assert_redacted() {
    label=$1
    secret=$2
    [ -n "$secret" ] || return 0
    case $out in
        *"$secret"*) fail "$label: synthetic sensitive value appeared in output" ;;
    esac
}

assert_fixed_wording() {
    label=$1
    case $out in
        *owner*|*Owner*|*enforc*|*Enforc*|*safe*|*Safe*)
            fail "$label: output contains owner or enforcement/safety wording" ;;
    esac
}

run_parser() {
    rc=0
    out=$(/usr/bin/awk -v expected="$1" -f "$parser" 2>&1) || rc=$?
}

expect_match() {
    label=$1
    expected=$2
    want=$3
    secret=$4
    run_parser "$expected"
    [ "$rc" -eq 0 ] || fail "$label: exit $rc, expected 0"
    [ "$out" = "$want" ] || fail "$label: unexpected match output"
    assert_redacted "$label" "$secret"
    assert_fixed_wording "$label"
}

expect_mismatch() {
    label=$1
    expected=$2
    want=$3
    secret=$4
    run_parser "$expected"
    [ "$rc" -eq 1 ] || fail "$label: exit $rc, expected 1"
    [ "$out" = "$want" ] || fail "$label: unexpected mismatch output"
    assert_redacted "$label" "$secret"
    assert_fixed_wording "$label"
}

expect_invalid() {
    label=$1
    expected=$2
    run_parser "$expected"
    [ "$rc" -eq 2 ] || fail "$label: exit $rc, expected 2"
    [ -z "$out" ] || fail "$label: unknown/invalid result must be silent"
}

record() {
    r_owner=$1
    r_soc=$2
    r_terminated=$3
    r_drain=$4
    r_eoc=$5
    r_nofull=$6
    r_reason=$7
    r_comma=$8
    printf '        {\n'
    printf '        Terminated = %s;\n' "$r_terminated"
    printf '        chargeSocLimitDrain = %s;\n' "$r_drain"
    printf '        chargeSocLimitIsEOC = %s;\n' "$r_eoc"
    printf '        chargeSocLimitNoChargeToFull = %s;\n' "$r_nofull"
    printf '        chargeSocLimitOwner = %s;\n' "$r_owner"
    printf '        chargeSocLimitReason = %s;\n' "$r_reason"
    printf '        chargeSocLimitSoc = %s;\n' "$r_soc"
    printf '    }%s\n' "$r_comma"
}

stream_owners() {
    s_soc=$1
    shift
    s_total=$#
    printf 'Battery level limits:\n(\n'
    s_index=0
    for s_owner in "$@"; do
        s_index=$((s_index + 1))
        if [ "$s_index" -lt "$s_total" ]; then s_comma=','; else s_comma=''; fi
        record "$s_owner" "$s_soc" 0 1 1 0 manualChargeLimit "$s_comma"
    done
    printf ')\n'
}

stream_count() {
    c_count=$1
    c_soc=$2
    printf 'Battery level limits:\n(\n'
    c_index=1
    while [ "$c_index" -le "$c_count" ]; do
        if [ "$c_index" -lt "$c_count" ]; then c_comma=','; else c_comma=''; fi
        record "$c_index" "$c_soc" 0 1 1 0 manualChargeLimit "$c_comma"
        c_index=$((c_index + 1))
    done
    printf ')\n'
}

# Valid canonical registrations, including differing and zero owners.
stream_owners 80 731942 0 | expect_match 'two entries, positive then zero owner' 80 \
    'Registered manual limit: 80% (2 entries); matches expected 80%.' 731942
stream_owners 85 0 884422 | expect_match 'two entries, zero then positive owner' 85 \
    'Registered manual limit: 85% (2 entries); matches expected 85%.' 884422
stream_owners 80 424242 424242 | expect_match 'repeated identical owner is allowed' 80 \
    'Registered manual limit: 80% (2 entries); matches expected 80%.' 424242
for target in 80 85 90 95; do
    stream_owners "$target" 515151 | expect_match "single canonical entry $target" "$target" \
        "Registered manual limit: $target% (1 entry); matches expected $target%." 515151
done
stream_owners 90 0 112233 445566 | expect_match 'three entries with mixed owners' 90 \
    'Registered manual limit: 90% (3 entries); matches expected 90%.' 445566
stream_owners 95 999999999999999999 | expect_match 'maximum 18-digit owner' 95 \
    'Registered manual limit: 95% (1 entry); matches expected 95%.' 999999999999999999
stream_owners 80 0 | expect_match 'zero owner alone' 80 \
    'Registered manual limit: 80% (1 entry); matches expected 80%.' ''
stream_count 16 80 | expect_match 'maximum 16 entries accepted' 80 \
    'Registered manual limit: 80% (16 entries); matches expected 80%.' ''

# Reordered fields, arbitrary indentation and token spacing.
expect_match 'reordered fields and arbitrary indentation' 85 \
    'Registered manual limit: 85% (1 entry); matches expected 85%.' 8675309 <<'EOF'
   Battery level limits:
	(
  {
	 chargeSocLimitSoc=85;
  chargeSocLimitReason	=	manualChargeLimit ;
     chargeSocLimitOwner = 8675309;
        chargeSocLimitNoChargeToFull = 0;
    chargeSocLimitIsEOC = 1;
      chargeSocLimitDrain = 1;
 Terminated=0;
  }
 )
EOF

# Compare non-picker values from a separately observed preference. This is
# diagnostic coverage only; the preview still has exactly five choices.
for level in 1 8 10 65 75 79 81 99; do
    stream_owners "$level" 424242 | expect_match "observed preference $level" "$level" \
        "Registered manual limit: $level% (1 entry); matches expected $level%." 424242
done

# Canonical registrations that disagree with the expected target.
stream_owners 85 618273 0 | expect_mismatch 'canonical 85 does not match expected 80' 80 \
    'Registered manual limit: 85% (2 entries); does not match expected 80%.' 618273
stream_owners 80 424242 | expect_mismatch 'single canonical 80 does not match expected 95' 95 \
    'Registered manual limit: 80% (1 entry); does not match expected 95%.' 424242
stream_owners 79 424242 | expect_mismatch 'valid percentage 79 is a clear mismatch' 80 \
    'Registered manual limit: 79% (1 entry); does not match expected 80%.' 424242
stream_owners 100 424242 0 | expect_mismatch '100 percent is a clear mismatch' 95 \
    'Registered manual limit: 100% (2 entries); does not match expected 95%.' 424242
stream_owners 90 111111 0 222222 | expect_mismatch 'three entries mismatch' 80 \
    'Registered manual limit: 90% (3 entries); does not match expected 80%.' 222222

# Expected target must be a canonical 1–99 percentage.
for bad_expected in '' 0 00 08 80x 080 +80 95.0 100 ' 80' '80 '; do
    stream_owners 80 424242 | expect_invalid "invalid expected parameter [$bad_expected]" "$bad_expected"
done

# Empty, incomplete and structurally malformed input.
expect_invalid 'empty input' 80 </dev/null
printf ' \t\n\n' | expect_invalid 'whitespace-only input' 80
printf '\n' | expect_invalid 'single blank line' 80
printf 'Battery level limits:\n' | expect_invalid 'header only' 80
printf 'Battery level limits:\n(\n' | expect_invalid 'missing records and closing paren' 80
printf 'Battery level limits:\n(\n)\n' | expect_invalid 'zero records' 80
printf '(\n)\n' | expect_invalid 'missing header' 80
printf 'battery level limits:\n(\n)\n' | expect_invalid 'wrong header case' 80
printf 'Battery level limits:\n(\n        {\n        Terminated = 0;\n' | expect_invalid 'truncated mid-record' 80
stream_owners 80 424242 | sed '$d' | expect_invalid 'missing closing paren' 80
stream_owners 80 424242 | sed '11d' | expect_invalid 'missing closing brace' 80
stream_owners 80 424242 | sed '10d' | expect_invalid 'missing last field' 80
stream_owners 80 424242 | sed '3d' | expect_invalid 'missing record opening brace' 80
stream_owners 80 424242 | sed '2d' | expect_invalid 'missing list opening paren' 80
stream_owners 80 424242 | sed '1s/$/ extra/' | expect_invalid 'header trailing text' 80
stream_owners 80 424242 | sed '$s/$/;/' | expect_invalid 'closing paren trailing text' 80
stream_owners 80 424242 | sed '11s/}/},/' | expect_invalid 'trailing comma on final record' 80
stream_owners 80 424242 0 | sed '11s/},/}/' | expect_invalid 'missing comma between records' 80
{ stream_owners 80 424242; printf 'extra\n'; } | expect_invalid 'extra trailing line' 80
{ printf '\n'; stream_owners 80 424242; } | expect_invalid 'leading blank line' 80
{ stream_owners 80 424242; printf '\n'; } | expect_invalid 'trailing blank line' 80

# Missing, duplicate, unknown and malformed fields.
for field in Terminated chargeSocLimitDrain chargeSocLimitIsEOC chargeSocLimitNoChargeToFull chargeSocLimitOwner chargeSocLimitReason chargeSocLimitSoc; do
    stream_owners 80 424242 | sed "/$field/d" | expect_invalid "missing field $field" 80
    stream_owners 80 424242 | sed "/$field/p" | expect_invalid "duplicate field $field" 80
done
stream_owners 80 424242 0 | sed '18d' | expect_invalid 'missing reason field in second record' 80
stream_owners 80 424242 | sed '8a\
        SyntheticSecretField = SYNTHETIC_SECRET_VALUE;
' | expect_invalid 'extra field with synthetic secret is rejected and silent' 80
stream_owners 80 424242 | sed '4s/^        Terminated/        terminated/' | expect_invalid 'field name case mismatch' 80
for line in 4 5 6 7 8 9 10; do
    stream_owners 80 424242 | sed "$line"'s/;$//' | expect_invalid "missing semicolon on field line $line" 80
done
stream_owners 80 424242 | sed '4s/ = / /' | expect_invalid 'missing equals sign' 80
stream_owners 80 424242 | sed '4s/ = / == /' | expect_invalid 'double equals sign' 80
stream_owners 80 424242 | sed '4s/0;//' | expect_invalid 'missing field value' 80
stream_owners 80 424242 | sed '4s/;/;;/' | expect_invalid 'extra semicolon' 80
stream_owners 80 424242 | sed '4s/$/ chargeSocLimitDrain = 1;/' | expect_invalid 'two fields on one line' 80
stream_owners 80 424242 | sed '10s/$/ }/' | expect_invalid 'field and closing brace on one line' 80
stream_owners 80 424242 | sed '3s/$/ Terminated = 0;/' | expect_invalid 'record brace and field on one line' 80
stream_owners 80 424242 | sed '4s/$/ # synthetic comment/' | expect_invalid 'inline comment' 80

# Terminated, unknown reasons and non-canonical booleans.
for value in 1 2 -1 +0 00 000 01 true false 0.0 1.0; do
    stream_owners 80 424242 | sed "s/Terminated = 0;/Terminated = $value;/" | expect_invalid "Terminated=$value rejected" 80
done
for reason in optimizedCharging manualChargeLimit2 ManualChargeLimit manualchargelimit auto SYNTHETIC_SECRET_REASON; do
    stream_owners 80 424242 | sed "s/manualChargeLimit/$reason/" | expect_invalid 'unknown reason rejected and silent' 80
done
stream_owners 80 424242 | sed 's/manualChargeLimit//' | expect_invalid 'empty reason rejected' 80
for field in chargeSocLimitDrain chargeSocLimitIsEOC; do
    for value in 2 -1 00 01 +1 1.0 true false; do
        stream_owners 80 424242 | sed "s/$field = 1;/$field = $value;/" | expect_invalid "non-canonical boolean rejected" 80
    done
done
for value in 2 -1 00 01 +0 0.0 true false; do
    stream_owners 80 424242 | sed "s/chargeSocLimitNoChargeToFull = 0;/chargeSocLimitNoChargeToFull = $value;/" | expect_invalid "non-canonical boolean rejected" 80
done
stream_owners 80 424242 | sed 's/chargeSocLimitDrain = 1;/chargeSocLimitDrain = 0;/' | expect_invalid 'non-observed drain flag is unknown/invalid' 80
stream_owners 80 424242 | sed 's/chargeSocLimitIsEOC = 1;/chargeSocLimitIsEOC = 0;/' | expect_invalid 'non-observed EOC flag is unknown/invalid' 80
stream_owners 80 424242 | sed 's/chargeSocLimitNoChargeToFull = 0;/chargeSocLimitNoChargeToFull = 1;/' | expect_invalid 'non-observed no-full flag is unknown/invalid' 80

# Owners: canonical nonnegative integers only, never compared or displayed.
for owner in -1 +1 01 00 000 1.0 1e3 0x10 123abc '1 2' abc 1000000000000000000 918273645918273645918273645; do
    stream_owners 80 424242 | sed "s/424242/$owner/" | expect_invalid 'invalid owner rejected and silent' 80
done
stream_owners 80 424242 | sed 's/424242//' | expect_invalid 'missing owner value rejected' 80

# SOC must be a canonical percentage; non-canonical values are unknown/invalid.
for soc in 0 00 000 101 999 -1 +80 080 80.0 8e1 80% abc '80 85'; do
    stream_owners 80 424242 | sed "s/chargeSocLimitSoc = 80;/chargeSocLimitSoc = $soc;/" | expect_invalid 'invalid SOC rejected' 80
done
stream_owners 80 424242 | sed 's/chargeSocLimitSoc = 80;//' | expect_invalid 'missing SOC value rejected' 80

# Conflicting records are unknown/invalid even when one matches expected.
stream_owners 80 515151 0 | sed '19s/80/85/' | expect_invalid 'conflicting SOC values with different owners rejected' 80
stream_count 3 80 | sed '28s/80/85/' | expect_invalid 'third record conflicting SOC rejected' 80
stream_owners 80 111111 0 | sed '15s/chargeSocLimitIsEOC = 1;/chargeSocLimitIsEOC = 0;/' | expect_invalid 'conflicting boolean state rejected' 80
stream_owners 80 111111 0 | sed '18s/manualChargeLimit/optimizedCharging/' | expect_invalid 'unknown reason in second record rejected' 80
stream_owners 80 111111 0 | sed '13s/Terminated = 0;/Terminated = 1;/' | expect_invalid 'terminated second record rejected' 80

# Overlong fields, lines, total input and record count.
stream_count 17 80 | expect_invalid '17 entries exceeds the record cap' 80
pad520=$(printf '%520s' '')
stream_owners 80 424242 | sed "4s/^/$pad520/" | expect_invalid 'overlong field line rejected' 80
pad300=$(printf '%300s' '')
stream_count 16 80 | sed "s/^/$pad300/" | expect_invalid 'overlong total input rejected' 80

printf 'ok: charge registration parser tests passed\n'
