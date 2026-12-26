#!/bin/sh
# Offline tests for packaging/build-local.sh (no network, no app build/launch).
# Uses fake curl/tar/blood/codesign/lipo shims in a temporary directory; touches no user files.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
BUILD="$REPO/packaging/build-local.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/clot-build-local-test.XXXXXX")
cleanup() { rm -rf -- "$WORK" 2>/dev/null || true; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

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
[ -z "${CURL_LOG:-}" ] || printf '%s\n' "$@" > "$CURL_LOG"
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
cat > "$WORK/fakebin/lipo" <<'EOF'
#!/bin/sh
[ "$1" = -archs ] || exit 97
cat "$2.arch"
EOF
cat > "$WORK/fakebin/codesign" <<'EOF'
#!/bin/sh
case $1 in
    --verify) exit 0 ;;
    -dv)
        p=$3
        if [ -d "$p" ]; then p="$p/Contents/MacOS/Clot.sig"; else p="$p.sig"; fi
        cat "$p" 2>/dev/null || exit 96
        exit 0 ;;
esac
exit 97
EOF
chmod +x "$WORK/fakebin/curl" "$WORK/fakebin/tar" "$WORK/fakebin/blood" \
    "$WORK/fakebin/lipo" "$WORK/fakebin/codesign"

# No blood installed + --offline: must fail before any curl call.
mkdir -p "$WORK/noblood"
ln -s "$WORK/fakebin/curl" "$WORK/noblood/curl"
ln -s "$WORK/fakebin/tar" "$WORK/noblood/tar"
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/noblood:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    CURL_LOG="$WORK/forbidden.args" "$BUILD" --offline >"$WORK/offline.log" 2>&1; then
    fail "offline without Blood should fail"
fi
grep -q 'offline forbids' "$WORK/offline.log" || fail "offline error message missing"
pass "offline without Blood fails without downloading"

# Wrong installed version + --offline: must fail clearly.
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    CURL_LOG="$WORK/forbidden.args" "$BUILD" --offline >"$WORK/wrong.log" 2>&1; then
    fail "offline with wrong Blood version should fail"
fi
grep -q 'not 0.0.22' "$WORK/wrong.log" || fail "wrong-version error message missing"
[ ! -e "$WORK/forbidden.args" ] || fail "--offline invoked curl"
pass "offline rejects a different Blood version"

# Wrong installed version without --offline: download, digest failure, no extraction.
if env -i HOME="${HOME:-/tmp}" PATH="$WORK/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$WORK/tmp" \
    TAR_MARKER="$WORK/tar-marker" CURL_LOG="$WORK/curl.args" "$BUILD" >"$WORK/digest.log" 2>&1; then
    fail "wrong digest should fail"
fi
grep -q 'SHA-256 verification failed' "$WORK/digest.log" || fail "digest error message missing"
[ ! -e "$WORK/tar-marker" ] || fail "tar was invoked after a failed digest"
if find "$WORK/tmp" -maxdepth 1 -name 'clot-local.*' -print | grep -q .; then
    fail "temporary toolchain directory was not cleaned up"
fi
[ "$(sed -n '1p' "$WORK/curl.args")" = "-q" ] || fail "curl must disable config with -q first"
for flag in --proto --proto-redir; do
    value=$(awk -v f="$flag" '$0 == f { getline; print; exit }' "$WORK/curl.args")
    [ "$value" = '=https' ] || fail "curl $flag should allow only HTTPS"
done
for flag in --connect-timeout --max-time --retry --retry-max-time; do
    value=$(awk -v f="$flag" '$0 == f { getline; print; exit }' "$WORK/curl.args")
    case $value in ''|*[!0-9]*) fail "curl $flag value is not a positive integer" ;; esac
    [ "$value" -gt 0 ] || fail "curl $flag value is not positive"
done
pass "wrong SHA-256 fails before extraction, cleans up and bounds curl"

# Disposable repo with spaces, a relative PATH entry containing Blood and a
# decoy Blood inside the repo (a stale relative PATH would pick the decoy).
FIX="$WORK/rel root with spaces"
REPO2="$FIX/repo with spaces"
TOOLS="$FIX/tools with spaces"
mkdir -p "$REPO2/packaging" "$REPO2/menubar/fonts" "$REPO2/assets" "$TOOLS" "$REPO2/tools with spaces"
TOOLS_REAL=$(CDPATH= cd -- "$TOOLS" && pwd -P)
cp "$BUILD" "$REPO2/packaging/build-local.sh"
for f in LICENSE THIRD_PARTY_NOTICES.md menubar/fonts/OFL.txt menubar/fonts/OpenMono-Regular.ttf \
    menubar/fonts/OpenMono-SemiBold.ttf assets/Clot.icns; do
    printf 'fixture %s\n' "$f" > "$REPO2/$f"
done
printf '#!/bin/sh\nprintf "blood 0.0.22\\n"\n' > "$TOOLS/blood"
printf '#!/bin/sh\nprintf "blood 0.0.21 (decoy)\\n"\n' > "$REPO2/tools with spaces/blood"
chmod +x "$TOOLS/blood" "$REPO2/tools with spaces/blood" "$REPO2/packaging/build-local.sh"

cat > "$REPO2/menubar/build.sh" <<'EOF'
#!/bin/sh
[ "$(command -v blood)" = "$EXPECT_BLOOD" ] || { printf 'wrong blood on PATH: %s\n' "$(command -v blood)" >&2; exit 97; }
case " $* " in
    *" --popover "*) app=build/Phase-10/Clot.app id=local.clot.menubar.preview10 ver=0.12.1 bld=121 limit=1 icon=1 ;;
    *) app=build/Clot.app id=local.clot.menubar ver=0.4.0 bld=4 limit=0 icon=1 ;;
esac
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist" >/dev/null
plutil -insert CFBundleIdentifier -string "$id" "$plist" >/dev/null
plutil -insert CFBundleShortVersionString -string "$ver" "$plist" >/dev/null
plutil -insert CFBundleVersion -string "$bld" "$plist" >/dev/null
plutil -insert CFBundleExecutable -string Clot "$plist" >/dev/null
printf '#!/bin/sh\nexit 0\n' > "$app/Contents/MacOS/Clot"
chmod 755 "$app/Contents/MacOS/Clot"
printf '%s\n' "${FIXTURE_MAIN_ARCH-arm64}" > "$app/Contents/MacOS/Clot.arch"
{
    printf 'Identifier=%s\n' "${FIXTURE_MAIN_ID-$id}"
    printf '%s\n' "${FIXTURE_MAIN_SIG-Signature=adhoc}"
} > "$app/Contents/MacOS/Clot.sig"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp menubar/fonts/OFL.txt menubar/fonts/OpenMono-Regular.ttf menubar/fonts/OpenMono-SemiBold.ttf "$app/Contents/Resources/Fonts/"
if [ "$icon" = 1 ]; then
    cp assets/Clot.icns "$app/Contents/Resources/Clot.icns"
    plutil -insert CFBundleIconFile -string Clot.icns "$plist" >/dev/null
fi
if [ "$limit" = 1 ]; then
    lp="$app/Contents/MacOS/ClotLimit"
    printf '#!/bin/sh\nexit 0\n' > "$lp"
    chmod 755 "$lp"
    printf '%s\n' "${FIXTURE_LIMIT_ARCH-arm64}" > "$lp.arch"
    {
        printf 'Identifier=%s\n' "${FIXTURE_LIMIT_ID-${id}.limit}"
        printf '%s\n' "${FIXTURE_LIMIT_SIG-Signature=adhoc}"
    } > "$lp.sig"
fi
exit 0
EOF
chmod +x "$REPO2/menubar/build.sh"
mkdir -p "$WORK/verifybin"
ln -s "$WORK/fakebin/lipo" "$WORK/verifybin/lipo"
ln -s "$WORK/fakebin/codesign" "$WORK/verifybin/codesign"

fixture_env() {
    env -i HOME="${HOME:-/tmp}" PATH="$TOOLS_REAL:$WORK/verifybin:/usr/bin:/bin:/usr/sbin:/sbin" \
        TMPDIR="$WORK/tmp" EXPECT_BLOOD="$TOOLS_REAL/blood" "$@"
}
verify_fail() {
    label=$1 pattern=$2 variant=$3; shift 3
    if [ "$variant" = popover ]; then
        set -- "$@" "$REPO2/packaging/build-local.sh" --offline --popover
    else
        set -- "$@" "$REPO2/packaging/build-local.sh" --offline
    fi
    if fixture_env "$@" >"$WORK/verify.log" 2>&1; then
        fail "$label should fail verification"
    fi
    grep -q "$pattern" "$WORK/verify.log" || { cat "$WORK/verify.log" >&2; fail "$label: missing '$pattern'"; }
}

if ! (cd "$FIX" && env -i HOME="${HOME:-/tmp}" \
    PATH="tools with spaces:$WORK/verifybin:/usr/bin:/bin:/usr/sbin:/sbin" \
    TMPDIR="$WORK/tmp" EXPECT_BLOOD="$TOOLS_REAL/blood" \
    /bin/bash "$REPO2/packaging/build-local.sh" --offline >"$WORK/relative.log" 2>&1); then
    cat "$WORK/relative.log" >&2
    fail "relative PATH Blood containing spaces should resolve"
fi
grep -q 'verified local ad-hoc bundle' "$WORK/relative.log" || fail "relative PATH build did not verify"
pass "relative PATH Blood entry with spaces resolves before staging"

if ! fixture_env "$REPO2/packaging/build-local.sh" --offline --popover >"$WORK/popover.log" 2>&1; then
    cat "$WORK/popover.log" >&2
    fail "popover fixture should verify"
fi
grep -q 'local.clot.menubar.preview10 0.12.1/121, arm64, limit=1, icon=1' "$WORK/popover.log" \
    || fail "popover verification summary missing"
pass "popover bundle verifies exact arm64-only arch and identifiers"

verify_fail "main identifier suffix" "unexpected Clot signature identifier" standard \
    FIXTURE_MAIN_ID=local.clot.menubar.extra
verify_fail "ClotLimit identifier suffix" "unexpected ClotLimit signature identifier" popover \
    FIXTURE_LIMIT_ID=local.clot.menubar.preview10.limit.extra
verify_fail "universal main executable" "not arm64-only" standard FIXTURE_MAIN_ARCH="arm64 x86_64"
verify_fail "universal ClotLimit" "ClotLimit is not arm64-only" popover FIXTURE_LIMIT_ARCH="arm64 x86_64"
verify_fail "non-ad-hoc signature" "expected Clot to be ad-hoc signed" standard \
    FIXTURE_MAIN_SIG="Signature=adhoc-extra"
verify_fail "panel signature" "expected ClotLimit to be ad-hoc signed" popover \
    FIXTURE_LIMIT_SIG="Signature=adhoc-extra"
pass "exact identifiers, arm64-only architecture and ad-hoc signature enforced"

printf 'all build-local offline checks passed\n'
