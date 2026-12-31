#!/bin/sh
# Offline tests for packaging/build-local.sh (no network, no app build/launch).
# Uses fake curl/tar/blood/codesign/lipo/otool shims in a temporary directory; touches no user files.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
BUILD="$REPO/packaging/build-local.sh"
. "$SCRIPT_DIR/toolchain.conf"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/clot-build-local-test.XXXXXX")
cleanup() { rm -rf -- "$WORK" 2>/dev/null || true; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok: %s\n' "$*"; }

[ -x "$BUILD" ] || fail "build-local.sh is not executable"
sh -n "$BUILD" || fail "build-local.sh syntax"
pass "syntax and executable bit"

"$BUILD" --help >"$WORK/help.log" 2>&1 || fail "--help should exit 0"
grep -q -- '--doctor' "$WORK/help.log" || fail "--help should document --doctor"
grep -q -- '--basic' "$WORK/help.log" || fail "--help should document --basic"
grep -q -- '--pro' "$WORK/help.log" || fail "--help should document --pro"
if "$BUILD" --bogus >/dev/null 2>&1; then fail "unknown argument should fail"; fi
for pair in '--ci --popover' '--ci --basic' '--ci --pro' '--popover --basic' '--popover --pro' '--basic --pro'; do
    if "$BUILD" $pair >/dev/null 2>&1; then fail "$pair should fail"; fi
done
if "$BUILD" --ci --doctor >"$WORK/ci-doctor.log" 2>&1; then fail "--ci --doctor should fail"; fi
grep -q 'cannot be combined' "$WORK/ci-doctor.log" || fail "--ci --doctor error message missing"
if "$BUILD" --doctor --ci >/dev/null 2>&1; then fail "--doctor --ci should fail"; fi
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
cat > "$WORK/fakebin/otool" <<'EOF'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = -l ] || exit 97
case ${2##*/} in
    Clot) file=${FIXTURE_MAIN_OTOOL_FILE:-}; rc=${FIXTURE_MAIN_OTOOL_EXIT:-0} ;;
    ClotLimit) file=${FIXTURE_LIMIT_OTOOL_FILE:-}; rc=${FIXTURE_LIMIT_OTOOL_EXIT:-0} ;;
    ClotRegistration) file=${FIXTURE_REGISTRATION_OTOOL_FILE:-}; rc=${FIXTURE_REGISTRATION_OTOOL_EXIT:-0} ;;
    ClotProHelper) file=${FIXTURE_HELPER_OTOOL_FILE:-}; rc=${FIXTURE_HELPER_OTOOL_EXIT:-0} ;;
    *) exit 96 ;;
esac
cat "${file:-${0%/*}/valid}" || exit 96
exit "$rc"
EOF
chmod +x "$WORK/fakebin/curl" "$WORK/fakebin/tar" "$WORK/fakebin/blood" \
    "$WORK/fakebin/lipo" "$WORK/fakebin/codesign" "$WORK/fakebin/otool"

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
grep -Fq "not $BLOOD_VERSION" "$WORK/wrong.log" || fail "wrong-version error message missing"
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
grep -Fxq "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-macos-arm64.tar.gz" "$WORK/curl.args" || fail "incorrect toolchain URL"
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
cp "$BUILD" "$SCRIPT_DIR/toolchain.conf" "$REPO2/packaging/"
for f in LICENSE THIRD_PARTY_NOTICES.md menubar/fonts/OFL.txt menubar/fonts/OpenMono-Regular.ttf \
    menubar/fonts/OpenMono-SemiBold.ttf assets/Clot.icns; do
    printf 'fixture %s\n' "$f" > "$REPO2/$f"
done
printf '#!/bin/sh\nprintf "blood %s\\n"\n' "$BLOOD_VERSION" > "$TOOLS/blood"
printf '#!/bin/sh\nprintf "blood 0.0.21 (decoy)\\n"\n' > "$REPO2/tools with spaces/blood"
chmod +x "$TOOLS/blood" "$REPO2/tools with spaces/blood" "$REPO2/packaging/build-local.sh"

cat > "$REPO2/menubar/build.sh" <<'EOF'
#!/bin/sh
[ "$(command -v blood)" = "$EXPECT_BLOOD" ] || { printf 'wrong blood on PATH: %s\n' "$(command -v blood)" >&2; exit 97; }
registration=0 helper=0 daemon=0
case " $* " in
    *" --test "*) exit 0 ;;
    *" --popover "*)
        app=build/Phase-10/Clot.app id=local.clot.menubar.preview10 ver=0.14.0 bld=175 limit=1 icon=1 registration=1 ;;
    *" --basic "*)
        app=build/ClotBasic.app id=local.clot.menubar.basic ver=1.0.0 bld=1 limit=0 icon=1 ;;
    *" --pro "*)
        app=build/ClotPro.app id=local.clot.menubar.pro ver=1.0.0 bld=1 limit=0 icon=1 helper=1 daemon=1 ;;
    *)
        app=build/Clot.app id=local.clot.menubar ver=0.4.0 bld=4 limit=0 icon=1 ;;
esac
case " $* " in
    *" --popover "*) ;;
    *) [ "${FIXTURE_REGISTRATION_OUTSIDE-}" = 1 ] && registration=1 ;;
esac
[ "${FIXTURE_LIMIT_OUTSIDE-}" = 1 ] && limit=1
[ "${FIXTURE_HELPER_OUTSIDE-}" = 1 ] && helper=1
[ "${FIXTURE_DAEMON_OUTSIDE-}" = 1 ] && daemon=1
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist" >/dev/null
plutil -insert CFBundleIdentifier -string "$id" "$plist" >/dev/null
plutil -insert CFBundleShortVersionString -string "$ver" "$plist" >/dev/null
plutil -insert CFBundleVersion -string "$bld" "$plist" >/dev/null
plutil -insert CFBundleExecutable -string Clot "$plist" >/dev/null
case "${FIXTURE_MIN_OS_TYPE-string}" in
    missing) ;;
    float) plutil -insert LSMinimumSystemVersion -float "${FIXTURE_MIN_OS-14.4}" "$plist" >/dev/null ;;
    *) plutil -insert LSMinimumSystemVersion -string "${FIXTURE_MIN_OS-14.4}" "$plist" >/dev/null ;;
esac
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
if [ "$registration" = 1 ]; then
    rp="$app/Contents/MacOS/ClotRegistration"
    if [ "${FIXTURE_REGISTRATION_MISSING-}" != 1 ]; then
        case "${FIXTURE_REGISTRATION_KIND-regular}" in
            symlink) ln -s Clot "$rp" ;;
            directory) mkdir "$rp" ;;
            non-exec)
                printf '#!/bin/sh\nexit 0\n' > "$rp"
                chmod 644 "$rp" ;;
            *)
                printf '#!/bin/sh\nexit 0\n' > "$rp"
                chmod 755 "$rp" ;;
        esac
        printf '%s\n' "${FIXTURE_REGISTRATION_ARCH-arm64}" > "$rp.arch"
        {
            printf 'Identifier=%s\n' "${FIXTURE_REGISTRATION_ID-${id}.registration}"
            printf '%s\n' "${FIXTURE_REGISTRATION_SIG-Signature=adhoc}"
        } > "$rp.sig"
    fi
fi
if [ "$helper" = 1 ]; then
    hp="$app/Contents/MacOS/ClotProHelper"
    if [ "${FIXTURE_HELPER_MISSING-}" != 1 ]; then
        case "${FIXTURE_HELPER_KIND-regular}" in
            symlink) ln -s Clot "$hp" ;;
            directory) mkdir "$hp" ;;
            non-exec)
                printf '#!/bin/sh\nexit 0\n' > "$hp"
                chmod 644 "$hp" ;;
            *)
                printf '#!/bin/sh\nexit 0\n' > "$hp"
                chmod 755 "$hp" ;;
        esac
        printf '%s\n' "${FIXTURE_HELPER_ARCH-arm64}" > "$hp.arch"
        {
            printf 'Identifier=%s\n' "${FIXTURE_HELPER_ID-local.clot.pro.helper}"
            printf '%s\n' "${FIXTURE_HELPER_SIG-Signature=adhoc}"
        } > "$hp.sig"
    fi
fi
if [ "$daemon" = 1 ]; then
    dp="$app/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
    if [ "${FIXTURE_DAEMON_MISSING-}" != 1 ]; then
        mkdir -p "$app/Contents/Library/LaunchDaemons"
        if [ "${FIXTURE_DAEMON_INVALID-}" = 1 ]; then
            printf 'not a property list\n' > "$dp"
        else
            cat > "$dp" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>local.clot.pro.helper</string>
	<key>BundleProgram</key>
	<string>Contents/MacOS/ClotProHelper</string>
	<key>MachServices</key>
	<dict>
		<key>local.clot.pro.helper</key>
		<true/>
	</dict>
	<key>AssociatedBundleIdentifiers</key>
	<array>
		<string>local.clot.menubar.pro</string>
	</array>
</dict>
</plist>
PLIST
        fi
    fi
fi
exit 0
EOF
chmod +x "$REPO2/menubar/build.sh"
mkdir -p "$WORK/verifybin"
ln -s "$WORK/fakebin/lipo" "$WORK/verifybin/lipo"
ln -s "$WORK/fakebin/codesign" "$WORK/verifybin/codesign"
ln -s "$WORK/fakebin/otool" "$WORK/verifybin/otool"

cat > "$WORK/verifybin/valid" <<'EOF'
Load command 0
      cmd LC_BUILD_VERSION
  cmdsize 32
 platform 1
    minos 14.4
      sdk 27.3
   ntools 1
     tool 3
  version 1161.4
EOF

fixture_env() {
    env -i HOME="${HOME:-/tmp}" PATH="$TOOLS_REAL:$WORK/verifybin:/usr/bin:/bin:/usr/sbin:/sbin" \
        TMPDIR="$WORK/tmp" EXPECT_BLOOD="$TOOLS_REAL/blood" "$@"
}
verify_fail() {
    label=$1 pattern=$2 variant=$3; shift 3
    case $variant in
        popover) set -- "$@" "$REPO2/packaging/build-local.sh" --offline --popover ;;
        basic) set -- "$@" "$REPO2/packaging/build-local.sh" --offline --basic ;;
        pro) set -- "$@" "$REPO2/packaging/build-local.sh" --offline --pro ;;
        *) set -- "$@" "$REPO2/packaging/build-local.sh" --offline ;;
    esac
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
grep -q 'local.clot.menubar.preview10 0.14.0/175, arm64, limit=1, registration=1, icon=1' "$WORK/popover.log" \
    || fail "popover verification summary missing"
pass "popover bundle verifies exact arm64-only arch, identifiers and registration helper"

if ! fixture_env "$REPO2/packaging/build-local.sh" --offline --basic >"$WORK/basic.log" 2>&1; then
    cat "$WORK/basic.log" >&2
    fail "basic fixture should verify"
fi
grep -q 'local.clot.menubar.basic 1.0.0/1, arm64, limit=0, registration=0, icon=1, helper=0' "$WORK/basic.log" \
    || fail "basic verification summary missing"
pass "basic bundle verifies identifier, version and absence of Pro helpers"

if ! fixture_env "$REPO2/packaging/build-local.sh" --offline --pro >"$WORK/pro.log" 2>&1; then
    cat "$WORK/pro.log" >&2
    fail "pro fixture should verify"
fi
grep -q 'local.clot.menubar.pro 1.0.0/1, arm64, limit=0, registration=0, icon=1, helper=1' "$WORK/pro.log" \
    || fail "pro verification summary missing"
pass "pro bundle verifies identifier, version, helper binary and LaunchDaemon plist"

verify_fail "main identifier suffix" "unexpected Clot signature identifier" standard \
    FIXTURE_MAIN_ID=local.clot.menubar.extra
verify_fail "ClotLimit identifier suffix" "unexpected ClotLimit signature identifier" popover \
    FIXTURE_LIMIT_ID=local.clot.menubar.preview10.limit.extra
verify_fail "universal main executable" "not arm64-only" standard FIXTURE_MAIN_ARCH="arm64 x86_64"
verify_fail "universal ClotLimit" "ClotLimit is not arm64-only" popover FIXTURE_LIMIT_ARCH="arm64 x86_64"
verify_fail "non-ad-hoc signature" "expected Clot to be ad-hoc signed" standard \
    FIXTURE_MAIN_SIG="Signature=adhoc-extra"
verify_fail "ClotRegistration identifier suffix" "unexpected ClotRegistration signature identifier" popover \
    FIXTURE_REGISTRATION_ID=local.clot.menubar.preview10.registration.extra
verify_fail "universal ClotRegistration" "ClotRegistration is not arm64-only" popover \
    FIXTURE_REGISTRATION_ARCH="arm64 x86_64"
verify_fail "registration signature" "expected ClotRegistration to be ad-hoc signed" popover \
    FIXTURE_REGISTRATION_SIG="Signature=adhoc-extra"
verify_fail "panel signature" "expected ClotLimit to be ad-hoc signed" popover \
    FIXTURE_LIMIT_SIG="Signature=adhoc-extra"
verify_fail "helper identifier" "unexpected ClotProHelper signature identifier" pro \
    FIXTURE_HELPER_ID=local.clot.pro.helper.extra
verify_fail "helper signature" "expected ClotProHelper to be ad-hoc signed" pro \
    FIXTURE_HELPER_SIG="Signature=adhoc-extra"
verify_fail "universal helper" "ClotProHelper is not arm64-only" pro \
    FIXTURE_HELPER_ARCH="arm64 x86_64"
pass "exact identifiers, arm64-only architecture and ad-hoc signature enforced for all helpers"

# ClotRegistration is mandatory in --popover and forbidden in every other variant.
verify_fail "missing popover ClotRegistration" "missing executable ClotRegistration" popover \
    FIXTURE_REGISTRATION_MISSING=1
for kind in symlink directory non-exec; do
    verify_fail "popover ClotRegistration $kind" "missing executable ClotRegistration" popover \
        FIXTURE_REGISTRATION_KIND="$kind"
done
verify_fail "standard bundle with ClotRegistration" "must not contain ClotRegistration" standard \
    FIXTURE_REGISTRATION_OUTSIDE=1
verify_fail "basic bundle with ClotRegistration" "must not contain ClotRegistration" basic \
    FIXTURE_REGISTRATION_OUTSIDE=1
verify_fail "pro bundle with ClotRegistration" "must not contain ClotRegistration" pro \
    FIXTURE_REGISTRATION_OUTSIDE=1
verify_fail "basic bundle with ClotLimit" "must not contain ClotLimit" basic \
    FIXTURE_LIMIT_OUTSIDE=1
verify_fail "pro bundle with ClotLimit" "must not contain ClotLimit" pro \
    FIXTURE_LIMIT_OUTSIDE=1
verify_fail "standard bundle with ClotProHelper" "must not contain ClotProHelper" standard \
    FIXTURE_HELPER_OUTSIDE=1
verify_fail "basic bundle with ClotProHelper" "must not contain ClotProHelper" basic \
    FIXTURE_HELPER_OUTSIDE=1
verify_fail "basic bundle with helper plist" "must not contain local.clot.pro.helper.plist" basic \
    FIXTURE_DAEMON_OUTSIDE=1
verify_fail "missing pro ClotProHelper" "missing executable ClotProHelper" pro \
    FIXTURE_HELPER_MISSING=1
for kind in symlink directory non-exec; do
    verify_fail "pro ClotProHelper $kind" "missing executable ClotProHelper" pro \
        FIXTURE_HELPER_KIND="$kind"
done
verify_fail "missing pro helper plist" "missing LaunchDaemons/local.clot.pro.helper.plist" pro \
    FIXTURE_DAEMON_MISSING=1
verify_fail "invalid pro helper plist" "invalid local.clot.pro.helper.plist" pro \
    FIXTURE_DAEMON_INVALID=1
if ! fixture_env "$REPO2/packaging/build-local.sh" --offline --ci >"$WORK/ci-positive.log" 2>&1; then
    cat "$WORK/ci-positive.log" >&2
    fail "--ci should verify all four variants without stray ClotRegistration"
fi
[ "$(grep -c '^verified local ad-hoc bundle:' "$WORK/ci-positive.log")" = 4 ] || fail "expected exactly four bundles"
for summary in \
    'local.clot.menubar 0.4.0/4, arm64, limit=0, registration=0, icon=1' \
    'local.clot.menubar.preview10 0.14.0/175, arm64, limit=1, registration=1, icon=1' \
    'local.clot.menubar.basic 1.0.0/1, arm64, limit=0, registration=0, icon=1, helper=0' \
    'local.clot.menubar.pro 1.0.0/1, arm64, limit=0, registration=0, icon=1, helper=1'; do
    grep -Fq "$summary" "$WORK/ci-positive.log" || { cat "$WORK/ci-positive.log" >&2; fail "--ci summary missing: $summary"; }
done
pass "ClotRegistration mandatory only in popover and forbidden in standard, basic and pro"

# Use the same complete command as the numeric positive fixture; vary one
# property at a time, including output from a tool that exits unsuccessfully.
cases="$WORK/otool-cases"
mkdir "$cases"
cp "$WORK/verifybin/valid" "$cases/valid"
sed -e 's/platform 1/platform MACOS/' -e 's/sdk 27.3/sdk 15.2/' "$cases/valid" > "$cases/main"
sed -e 's/platform 1/platform macos/' -e 's/sdk 27.3/sdk 14.0/' "$cases/valid" > "$cases/limit"
sed -e 's/platform 1/platform macos/' -e 's/sdk 27.3/sdk 16.1/' "$cases/valid" > "$cases/registration"
if ! fixture_env FIXTURE_MAIN_OTOOL_FILE="$cases/main" FIXTURE_LIMIT_OTOOL_FILE="$cases/limit" \
    FIXTURE_REGISTRATION_OTOOL_FILE="$cases/registration" \
    "$REPO2/packaging/build-local.sh" --offline --popover >"$WORK/symbolic.log" 2>&1; then
    cat "$WORK/symbolic.log" >&2
    fail "symbolic macOS platforms should verify"
fi
pass "numeric and symbolic macOS platforms with differing SDKs accepted"

verify_fail "plist minimum" "LSMinimumSystemVersion is '12.0'" standard FIXTURE_MIN_OS=12.0
verify_fail "missing plist minimum" "missing or non-string LSMinimumSystemVersion" standard FIXTURE_MIN_OS_TYPE=missing
verify_fail "numeric plist minimum" "missing or non-string LSMinimumSystemVersion" standard FIXTURE_MIN_OS_TYPE=float
pass "LSMinimumSystemVersion must be the string 14.4"

: > "$cases/empty"
sed 's/LC_BUILD_VERSION/LC_VERSION_MIN_MACOSX/' "$cases/valid" > "$cases/missing"
cat "$cases/valid" "$cases/valid" > "$cases/duplicate"
sed '/platform/d' "$cases/valid" > "$cases/no-platform"
sed '/platform/p' "$cases/valid" > "$cases/two-platforms"
sed 's/platform 1/platform 2/' "$cases/valid" > "$cases/ios"
sed 's/platform 1/platform IOS/' "$cases/valid" > "$cases/named-ios"
sed '/minos/d' "$cases/valid" > "$cases/no-minos"
sed '/minos/p' "$cases/valid" > "$cases/two-minos"
sed 's/minos 14.4/minos 14.40/' "$cases/valid" > "$cases/noncanonical"
sed 's/minos 14.4/minos 15.0/' "$cases/valid" > "$cases/newer"
sed 's/minos 14.4/minos 14.4 extra/' "$cases/valid" > "$cases/malformed"
sed 's/cmd LC_BUILD_VERSION/cmd LC_BUILD_VERSION extra/' "$cases/valid" > "$cases/bad-cmd"
cp "$cases/no-minos" "$cases/split"
printf 'Load command 1\n  cmd LC_SEGMENT_64\n  minos 14.4\n' >> "$cases/split"

for name in empty missing duplicate no-platform two-platforms ios named-ios \
    no-minos two-minos noncanonical newer malformed bad-cmd split; do
    verify_fail "Clot $name" "Clot requires one macOS LC_BUILD_VERSION" standard \
        FIXTURE_MAIN_OTOOL_FILE="$cases/$name"
done
for name in missing duplicate ios newer split; do
    verify_fail "ClotLimit $name" "ClotLimit requires one macOS LC_BUILD_VERSION" popover \
        FIXTURE_LIMIT_OTOOL_FILE="$cases/$name"
    verify_fail "ClotRegistration $name" "ClotRegistration requires one macOS LC_BUILD_VERSION" popover \
        FIXTURE_REGISTRATION_OTOOL_FILE="$cases/$name"
    verify_fail "ClotProHelper $name" "ClotProHelper requires one macOS LC_BUILD_VERSION" pro \
        FIXTURE_HELPER_OTOOL_FILE="$cases/$name"
done
verify_fail "invalid Clot with valid ClotLimit" "Clot requires one macOS LC_BUILD_VERSION" popover \
    FIXTURE_MAIN_OTOOL_FILE="$cases/newer"
verify_fail "invalid ClotRegistration with valid Clot and ClotLimit" "ClotRegistration requires one macOS LC_BUILD_VERSION" popover \
    FIXTURE_REGISTRATION_OTOOL_FILE="$cases/newer"
verify_fail "Clot otool exit" "otool -l failed for Clot" standard FIXTURE_MAIN_OTOOL_EXIT=7
verify_fail "ClotLimit otool exit" "otool -l failed for ClotLimit" popover FIXTURE_LIMIT_OTOOL_EXIT=9
verify_fail "ClotRegistration otool exit" "otool -l failed for ClotRegistration" popover FIXTURE_REGISTRATION_OTOOL_EXIT=11
verify_fail "ClotProHelper otool exit" "otool -l failed for ClotProHelper" pro FIXTURE_HELPER_OTOOL_EXIT=13
pass "Clot, ClotLimit, ClotRegistration and ClotProHelper require independent macOS 14.4 deployment targets"

# Private PATH: only the selected tools can be called, and every attempted
# build, download or staging command leaves a marker even if it fails.
root="$WORK/PRIVATESECRET with spaces"
bin="$root/bin"
mkdir -p "$bin" "$root/tmp" "$root/packaging"
cp "$BUILD" "$SCRIPT_DIR/toolchain.conf" "$root/packaging/"
ln -s /usr/bin/dirname "$bin/dirname"
cat > "$bin/stub" <<'EOF'
#!/bin/sh
printf 'PRIVATESECRET diagnostic\n' >&2
case ${0##*/} in
    uname)
        case $1 in
            -s) echo "${SYSTEM-Darwin}" ;;
            -m) echo "${ARCH-arm64}" ;;
        esac ;;
    sw_vers)
        [ "$*" = -productVersion ] || exit 97
        echo "${OS-15.0}"
        exit "${OS_RC-0}" ;;
    xcode-select)
        [ "$*" = -p ] || exit 97
        echo "${DEVELOPER_PATH-$HOME}"
        exit "${CLT_RC-0}" ;;
    xcrun)
        [ "$*" = "--find clang" ] && [ "${CLT_RC-0}" = 0 ] && [ -z "${DEVELOPER_PATH+x}" ] || echo "$0" >> "$HOME/forbidden"
        echo "${CLANG_PATH-$HOME/bin/stub}"
        exit "${CLANG_RC-0}" ;;
    blood)
        [ "$*" = --version ] && [ "$BLOOD_OFFLINE" = 1 ] && [ "$BLOOD_TOOLCHAIN_AUTO" = 0 ] || exit 97
        echo "${VERSION-blood $PIN}"
        exit "${BLOOD_RC-0}" ;;
    *) echo "$0" >> "$HOME/forbidden"; exit 99 ;;
esac
EOF
chmod +x "$bin/stub"
tools="codesign plutil nm lipo otool shasum tar mktemp cmp"
for t in uname sw_vers xcode-select xcrun blood curl $tools iconutil sips; do
    ln -s stub "$bin/$t"
done

doctor_case() {
    want=$1 match=$2; shift 2
    rc=0
    # Extra environment settings come before the script; the remaining
    # arguments after the script name are the actual flags under test.
    env -i HOME="$root" TMPDIR="$root/tmp" USER=PRIVATESECRET PIN="$BLOOD_VERSION" PATH="$bin" "$@" \
        </dev/null >"$WORK/doctor.log" 2>&1 || rc=$?
    [ ! -e "$root/forbidden" ] || fail "doctor called a forbidden command"
    [ ! -e "$root/build" ] && [ -z "$(ls -A "$root/tmp")" ] || fail "doctor wrote files"
    if grep -q PRIVATESECRET "$WORK/doctor.log"; then fail "doctor leaked private output"; fi
    if [ "$rc" != "$want" ] || ! grep -Fq -- "$match" "$WORK/doctor.log"; then
        cat "$WORK/doctor.log" >&2
        fail "doctor expected status $want and $match"
    fi
    if [ "$want" = 0 ]; then
        grep -qx 'doctor: ready' "$WORK/doctor.log" || fail "missing ready status"
    elif grep -q '^next:' "$WORK/doctor.log"; then
        fail "blocked doctor suggested a build"
    fi
}
doc="$root/packaging/build-local.sh"
doctor_case 0 'next: ./packaging/build-local.sh' "$doc" --doctor
doctor_case 0 'next: ./packaging/build-local.sh --popover --offline' OS=27.3.1 "$doc" --popover --doctor --offline
doctor_case 0 'next: ./packaging/build-local.sh --basic --offline' OS=27.3.1 "$doc" --basic --doctor --offline
doctor_case 0 'next: ./packaging/build-local.sh --pro --offline' OS=27.3.1 "$doc" --pro --doctor --offline
doctor_case 1 'macOS required' SYSTEM=PRIVATESECRET "$doc" --doctor
doctor_case 1 'Apple silicon required' ARCH=x86_64 "$doc" --doctor
doctor_case 1 '15 or later required' OS=14.4 "$doc" --doctor
doctor_case 1 'Cannot read' OS_RC=1 "$doc" --doctor
for v in '' 13. 13..2 13.1.2.3 PRIVATESECRET; do
    doctor_case 1 'Cannot read' OS="$v" "$doc" --doctor
done
doctor_case 1 'xcode-select --install' CLT_RC=1 "$doc" --doctor
doctor_case 1 'xcode-select --install' DEVELOPER_PATH="$root/missing" "$doc" --doctor
doctor_case 1 'clang unavailable' CLANG_PATH="$root/missing" "$doc" --doctor
doctor_case 1 'clang unavailable' CLANG_RC=1 "$doc" --doctor
for t in $tools iconutil sips; do
    rm "$bin/$t"
    doctor_case 1 "Missing build tools: $t" "$doc" --doctor --popover
    case $t in iconutil|sips) doctor_case 0 'doctor: ready' "$doc" --doctor ;; esac
    ln -s stub "$bin/$t"
done
doctor_case 0 'doctor: ready' "$doc" --doctor --basic
doctor_case 0 'doctor: ready' "$doc" --doctor --pro
pass "doctor checks platform, macOS target, Command Line Tools and variant tools"

doctor_case 0 'verify its SHA-256' VERSION='blood 0.0.21 PRIVATESECRET' "$doc" --doctor
doctor_case 1 "Install Blood $BLOOD_VERSION" VERSION="blood ${BLOOD_VERSION}0" "$doc" --doctor --offline
doctor_case 1 "Install Blood $BLOOD_VERSION" BLOOD_RC=1 "$doc" --doctor --offline
rm "$bin/curl"
doctor_case 0 'no download needed' "$doc" --doctor
rm "$bin/blood"
doctor_case 1 'Install curl' "$doc" --doctor
doctor_case 1 "Install Blood $BLOOD_VERSION" "$doc" --doctor --offline
ln -s stub "$bin/curl"
doctor_case 0 'temporary copy' "$doc" --doctor
pass "doctor reports compiler requirements without downloads, file creation or private output"

printf 'all build-local offline checks passed\n'
