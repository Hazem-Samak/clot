#!/bin/sh
# Offline tests for packaging/build-local.sh (no network, no app build/launch).
# Uses fake curl/tar/blood shims in a temporary directory; touches no user files.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
BUILD="$REPO/packaging/build-local.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/clot-build-local-test.XXXXXX")
cleanup() { rm -rf -- "$WORK" 2>/dev/null || true; }
trap cleanup EXIT HUP INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok: %s\n' "$*"; }

[ -x "$BUILD" ] || fail "build-local.sh is not executable"
sh -n "$BUILD" || fail "build-local.sh syntax"
pass "syntax and executable bit"

"$BUILD" --help >/dev/null 2>&1 || fail "--help should exit 0"
if "$BUILD" --bogus >/dev/null 2>&1; then fail "unknown argument should fail"; fi
if "$BUILD" --ci --popover >/dev/null 2>&1; then fail "--ci --popover should fail"; fi
pass "argument validation"

mkdir -p "$WORK/fakebin" "$WORK/tmp"
cat > "$WORK/fakebin/curl" <<'EOF'
#!/bin/sh
out=
while [ $# -gt 0 ]; do
    case $1 in
        -o) out=$2; shift 2 ;;
        *) shift ;;
    esac
done
[ -n "$out" ] || exit 97
printf 'fake archive bytes, not the official Blood archive\n' > "$out"
EOF
cat > "$WORK/fakebin/tar" <<'EOF'
#!/bin/sh
printf 'called\n' >> "$TAR_MARKER"
exit 98
EOF
cat > "$WORK/fakebin/blood" <<'EOF'
#!/bin/sh
printf 'blood 0.0.21 (wrong version)\n'
EOF
chmod +x "$WORK/fakebin/curl" "$WORK/fakebin/tar" "$WORK/fakebin/blood"

# No blood installed + --offline: must fail before any curl call.
mkdir -p "$WORK/noblood"
ln -s "$WORK/fakebin/curl" "$WORK/noblood/curl"
ln -s "$WORK/fakebin/tar" "$WORK/noblood/tar"
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/noblood:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    "$BUILD" --offline >"$WORK/offline.log" 2>&1; then
    fail "offline without Blood should fail"
fi
grep -q 'offline forbids' "$WORK/offline.log" || fail "offline error message missing"
pass "offline without Blood fails without downloading"

# Wrong installed version + --offline: must fail clearly.
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    "$BUILD" --offline >"$WORK/wrong.log" 2>&1; then
    fail "offline with wrong Blood version should fail"
fi
grep -q 'not 0.0.22' "$WORK/wrong.log" || fail "wrong-version error message missing"
pass "offline rejects a different Blood version"

# Wrong installed version without --offline: download, digest failure, no extraction.
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    TAR_MARKER="$WORK/tar-marker" "$BUILD" >"$WORK/digest.log" 2>&1; then
    fail "wrong digest should fail"
fi
grep -q 'SHA-256 verification failed' "$WORK/digest.log" || fail "digest error message missing"
[ ! -e "$WORK/tar-marker" ] || fail "tar was invoked after a failed digest"
if find "$WORK/tmp" -maxdepth 1 -name 'clot-local.*' -print | grep -q .; then
    fail "temporary toolchain directory was not cleaned up"
fi
pass "wrong SHA-256 fails before extraction and cleans up"

printf 'all build-local offline checks passed\n'
