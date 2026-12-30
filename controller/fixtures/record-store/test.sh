#!/bin/sh
set -eu
cd "$(dirname "$0")"

# Private library and mutation-surface guards on the production source. The
# fixture binary itself links standard library/runtime symbols, so source
# symbol declarations, not nm alone, pin the storage call surface.
if grep -Eq '^[[:space:]]*pub[[:space:]]' ../../record_store.blood.in; then
    echo 'record_store.blood must remain private (no pub item or entry point)' >&2
    exit 1
fi
if grep -Eq '= *"(unlink|unlinkat|rename|renameat|truncate|ftruncate|remove|chmod|fchmod|chown|fchown|open)"' ../../record_store.blood.in; then
    echo 'record_store.blood declares a forbidden path or mutation symbol' >&2
    exit 1
fi
for needed in '"openat"' '"close"' '"read"' '"write"' '"fstat"' '"fstatat"' '"fsync"' '"fcntl"'; do
    if ! grep -Fq "= $needed" ../../record_store.blood.in; then
        echo "record_store.blood is missing expected symbol $needed" >&2
        exit 1
    fi
done

work=$(mktemp -d "${TMPDIR:-/tmp}/clot-journal.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/pkg"
cp ../../recovery.blood "$work/pkg/recovery.blood"
cp main.blood.in "$work/pkg/main.blood"
cp pure_tests.blood "$work/pkg/fixture_tests.blood"
cp fake.c "$work/pkg/fake.c"
cp package.blood "$work/pkg/package.blood"
sed \
    -e 's/"openat"/"fixture_openat"/' \
    -e 's/"close"/"fixture_close"/' \
    -e 's/"read"/"fixture_read"/' \
    -e 's/"write"/"fixture_write"/' \
    -e 's/"fstatat"/"fixture_fstatat"/' \
    -e 's/"fstat"/"fixture_fstat"/' \
    -e 's/"fsync"/"fixture_fsync"/' \
    -e 's/"fcntl"/"fixture_fcntl"/' \
    ../../record_store.blood.in > "$work/pkg/record_store.blood"

expected_hex=434c54520101505507000000000000002a00000000000000c800000000000000886a7a8e

fail() { echo "FAIL: $*" >&2; exit 1; }
assert_hex() {
    got=$(od -An -tx1 "$1" | tr -d ' \n')
    [ "$got" = "$2" ] || fail "hex mismatch for $1: got $got"
}
assert_size() {
    got=$(stat -f '%z' "$1")
    [ "$got" = "$2" ] || fail "size mismatch for $1: got $got want $2"
}
assert_mode() {
    got=$(stat -f '%Lp' "$1")
    [ "$got" = "$2" ] || fail "mode mismatch for $1: got $got want $2"
}
assert_absent() {
    if [ -e "$1" ] || [ -L "$1" ]; then
        fail "expected no leaf at $1"
    fi
}
assert_unchanged() {
    cmp -s "$1" "$2" || fail "file changed: $2"
}
make_valid() {
    cp "$2" "$1/recovery.journal"
    chmod 600 "$1/recovery.journal"
}
make_zero_record() {
    dd if=/dev/zero of="$1/recovery.journal" bs=1 count=36 2>/dev/null
    chmod 600 "$1/recovery.journal"
}
case_dir() {
    d="$suite/$1"
    mkdir "$d"
    chmod 700 "$d"
}
run_case() {
    n=$1
    dir=$2
    label=$3
    (cd "$dir" && "$bin" "$n") || fail "$label (case $n)"
    count=$((count + 1))
    echo "  ok: $label"
}

run_suite() {
    bin=$1
    suite=$2
    mode=$3
    count=0
    golden="$suite/golden.bin"
    mkdir "$suite"

    case_dir fresh
    run_case 0 "$d" "fresh create, strict read, create-once refuses overwrite"
    cp "$d/recovery.journal" "$golden"
    chmod 600 "$golden"
    assert_size "$d/recovery.journal" 36
    assert_mode "$d/recovery.journal" 600
    assert_hex "$golden" "$expected_hex"

    case_dir missing
    run_case 1 "$d" "missing leaf classifies Missing"
    assert_absent "$d/recovery.journal"

    case_dir corrupt
    make_zero_record "$d"
    cp "$d/recovery.journal" "$suite/corrupt.before"
    run_case 2 "$d" "invalid checksum stays Invalid(Codec) and is not overwritten"
    assert_unchanged "$suite/corrupt.before" "$d/recovery.journal"

    case_dir trailing
    make_valid "$d" "$golden"
    printf '\000' >> "$d/recovery.journal"
    cp "$d/recovery.journal" "$suite/trailing.before"
    run_case 3 "$d" "trailing byte is Invalid(Size) and is not overwritten"
    assert_unchanged "$suite/trailing.before" "$d/recovery.journal"

    case_dir short
    dd if="$golden" of="$d/recovery.journal" bs=1 count=35 2>/dev/null
    chmod 600 "$d/recovery.journal"
    cp "$d/recovery.journal" "$suite/short.before"
    run_case 4 "$d" "short record is Invalid(Size) and is not overwritten"
    assert_unchanged "$suite/short.before" "$d/recovery.journal"

    case_dir mode
    make_valid "$d" "$golden"
    chmod 644 "$d/recovery.journal"
    cp "$d/recovery.journal" "$suite/mode.before"
    run_case 5 "$d" "0644 leaf is Invalid(Mode), not overwritten or chmodded"
    assert_unchanged "$suite/mode.before" "$d/recovery.journal"
    assert_mode "$d/recovery.journal" 644

    case_dir hardlink
    make_valid "$d" "$golden"
    ln "$d/recovery.journal" "$d/second-link"
    cp "$d/recovery.journal" "$suite/hardlink.before"
    run_case 6 "$d" "hard-linked leaf (nlink 2) is Invalid(Links)"
    assert_unchanged "$suite/hardlink.before" "$d/recovery.journal"

    case_dir symlink
    cp "$golden" "$d/valid-target"
    chmod 600 "$d/valid-target"
    cp "$d/valid-target" "$suite/symlink.target"
    ln -s valid-target "$d/recovery.journal"
    run_case 7 "$d" "symlink leaf is Invalid(Symlink), target untouched"
    [ -L "$d/recovery.journal" ] || fail "symlink was replaced"
    [ "$(readlink "$d/recovery.journal")" = "valid-target" ] || fail "symlink changed"
    assert_unchanged "$suite/symlink.target" "$d/valid-target"

    case_dir fifo
    mkfifo "$d/recovery.journal"
    chmod 600 "$d/recovery.journal"
    run_case 8 "$d" "FIFO leaf is Invalid(Type) without blocking or overwrite"
    [ -p "$d/recovery.journal" ] || fail "FIFO was replaced"

    case_dir directory
    mkdir "$d/recovery.journal"
    chmod 700 "$d/recovery.journal"
    run_case 9 "$d" "directory leaf is Invalid(Type) and is not replaced"
    [ -d "$d/recovery.journal" ] || fail "directory leaf was replaced"

    case_dir file_uid
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/file_uid.before"
    run_case 10 "$d" "non-root leaf is Invalid(Owner) and unchanged"
    assert_unchanged "$suite/file_uid.before" "$d/recovery.journal"

    case_dir dir_uid
    run_case 11 "$d" "non-root directory FD is refused before create"
    assert_absent "$d/recovery.journal"

    case_dir dir_mode
    chmod 755 "$d"
    run_case 12 "$d" "0755 directory FD is refused before create"
    assert_absent "$d/recovery.journal"

    case_dir plain_dirfd
    : > "$d/not-a-dir"
    chmod 600 "$d/not-a-dir"
    run_case 13 "$d" "regular-file FD is refused as an untrusted directory"
    assert_absent "$d/recovery.journal"

    case_dir identity
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/identity.before"
    run_case 14 "$d" "fstat/fstatat identity mismatch is Invalid(Identity)"
    assert_unchanged "$suite/identity.before" "$d/recovery.journal"

    case_dir invalid_op
    run_case 15 "$d" "invalid operation fails encoding before openat"
    assert_absent "$d/recovery.journal"

    case_dir write_short
    run_case 16 "$d" "short writes are completed to the exact 36-byte record"
    assert_size "$d/recovery.journal" 36
    assert_mode "$d/recovery.journal" 600
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir write_partial
    run_case 17 "$d" "mid-write EIO leaves the 10-byte marker and reports Ambiguous(Write)"
    assert_size "$d/recovery.journal" 10
    assert_mode "$d/recovery.journal" 600
    dd if="$golden" of="$suite/prefix10" bs=1 count=10 2>/dev/null
    dd if="$d/recovery.journal" of="$suite/partial10" bs=1 count=10 2>/dev/null
    assert_unchanged "$suite/prefix10" "$suite/partial10"

    case_dir write_zero
    run_case 18 "$d" "zero-length write leaves an empty marker and reports Ambiguous(Write)"
    assert_size "$d/recovery.journal" 0
    assert_mode "$d/recovery.journal" 600

    case_dir write_intr
    run_case 19 "$d" "EINTR is retried and the complete record is written"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir file_sync_fail
    run_case 20 "$d" "F_FULLFSYNC failure leaves full marker and reports Ambiguous(FileSync)"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir dir_sync_fail
    run_case 21 "$d" "directory fsync failure leaves marker and reports Ambiguous(DirectorySync)"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir close_fail
    run_case 22 "$d" "close failure leaves marker and reports Ambiguous(Close)"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir readback_corrupt
    run_case 23 "$d" "altered readback reports Ambiguous(Readback) while disk stays intact"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir readback_fail
    run_case 24 "$d" "readback EIO reports Ambiguous(Readback) and leaves the marker"
    assert_size "$d/recovery.journal" 36
    assert_hex "$d/recovery.journal" "$expected_hex"

    case_dir open_fail
    run_case 25 "$d" "failed exclusive open reports Ambiguous(Open), never creates"
    assert_absent "$d/recovery.journal"

    case_dir extra_read
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/extra_read.before"
    run_case 26 "$d" "a byte past the 36-byte record is Invalid(Size)"
    assert_unchanged "$suite/extra_read.before" "$d/recovery.journal"

    case_dir read_eio
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/read_eio.before"
    run_case 27 "$d" "read error is Invalid(Io) and leaves the leaf unchanged"
    assert_unchanged "$suite/read_eio.before" "$d/recovery.journal"

    case_dir existing_trusted
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/existing_trusted.before"
    run_case 28 "$d" "existing trusted record is returned AlreadyExists and unchanged"
    assert_unchanged "$suite/existing_trusted.before" "$d/recovery.journal"

    case_dir existing_invalid
    make_zero_record "$d"
    cp "$d/recovery.journal" "$suite/existing_invalid.before"
    run_case 29 "$d" "existing invalid record is returned AlreadyExists(Invalid) and unchanged"
    assert_unchanged "$suite/existing_invalid.before" "$d/recovery.journal"

    case_dir fresh_file_uid
    run_case 30 "$d" "non-root created leaf reports Ambiguous(Metadata(Owner)) and leaves empty marker"
    assert_size "$d/recovery.journal" 0
    assert_mode "$d/recovery.journal" 600

    case_dir fresh_identity
    run_case 31 "$d" "post-create identity mismatch reports Ambiguous(Metadata(Identity)) and leaves marker"
    assert_size "$d/recovery.journal" 0
    assert_mode "$d/recovery.journal" 600

    case_dir read_close_fail
    make_valid "$d" "$golden"
    cp "$d/recovery.journal" "$suite/read_close_fail.before"
    run_case 32 "$d" "read close failure fails closed as Invalid(Io)"
    assert_unchanged "$suite/read_close_fail.before" "$d/recovery.journal"

    # A restrictive umask strips owner bits from a real exclusive create. The
    # mode check must fail closed, leave an empty marker, and never chmod it.
    case_dir umask_private
    if (cd "$d" && umask 0777 && "$bin" 0); then
        fail "umask 0777 unexpectedly produced a trusted record"
    fi
    assert_size "$d/recovery.journal" 0
    assert_mode "$d/recovery.journal" 0
    count=$((count + 1))
    echo "  ok: umask 0777 strips 0600, fails strict mode check, leaves empty marker"

    echo "Offline record store ($mode): $count scenarios passed"
}

expected=$(awk -f ../../../menubar/test-count.awk ./*.blood)
cd "$work/pkg"
export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1
for mode in dev release; do
    blood test "--$mode" --engine native > "$work/tests-$mode" || { cat "$work/tests-$mode"; exit 1; }
    cat "$work/tests-$mode"
    grep -Fq "executed=$expected passed=$expected failed=0 skipped=0 refused=0" "$work/tests-$mode" || fail "wrong test count"
    blood build "--$mode" -o "$work/check-$mode"
    run_suite "$work/check-$mode" "$work/suite-$mode" "$mode"
done
