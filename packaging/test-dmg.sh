#!/bin/sh
# Offline regression tests for packaging/build-dmg.sh.
# Uses only an isolated temporary ad-hoc Clot.app bundle and temporary disk
# images. It never signs with a real identity, launches the app, installs,
# deploys, probes hardware or touches existing project outputs.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
BUILD="$SCRIPT_DIR/build-dmg.sh"
[ -f "$BUILD" ] || { printf 'missing %s\n' "$BUILD" >&2; exit 1; }

for tool in hdiutil ditto shasum codesign plutil readlink stat; do
    command -v "$tool" >/dev/null 2>&1 || { printf 'missing tool: %s\n' "$tool" >&2; exit 1; }
done

TMP=$(mktemp -d "${TMPDIR:-/tmp}/clot-dmg-test.XXXXXX")
cleanup() {
    s=$?
    trap - EXIT HUP INT TERM
    [ -z "${TMP:-}" ] || rm -rf "$TMP"
    exit "$s"
}
trap cleanup EXIT HUP INT TERM

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok %d - %s\n' "$PASS" "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'not ok - %s\n' "$1" >&2; }
fail() { bad "$1"; printf '  %s\n' "$2" >&2; }

VERSION=0.0.1
DMG="Clot-$VERSION.dmg"
SUM="$DMG.sha256"

# Build a tiny ad-hoc fixture bundle in the temporary directory only.
APP="$TMP/Clot.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Clot</string>
    <key>CFBundleIdentifier</key><string>local.clot.menubar.preview10</string>
    <key>CFBundleShortVersionString</key><string>0.0.1</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
PLIST
cp /usr/bin/true "$APP/Contents/MacOS/Clot"
cp /usr/bin/true "$APP/Contents/MacOS/ClotRegistration"
chmod 755 "$APP/Contents/MacOS/Clot" "$APP/Contents/MacOS/ClotRegistration"
printf 'test license\n' > "$APP/Contents/Resources/LICENSE"
printf 'test notices\n' > "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
printf 'test font license\n' > "$APP/Contents/Resources/Fonts/OFL.txt"
codesign --force --sign - "$APP/Contents/MacOS/ClotRegistration" >/dev/null 2>&1 \
    || { printf 'cannot ad-hoc sign fixture ClotRegistration\n' >&2; exit 1; }
codesign --force --sign - "$APP" >/dev/null 2>&1 || { printf 'cannot ad-hoc sign fixture\n' >&2; exit 1; }
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 || { printf 'fixture signature does not verify\n' >&2; exit 1; }

snapshot() {
    (
        cd "$1" || exit 1
        find . -print | LC_ALL=C sort
        find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort
    )
}
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

expect_ok() {
    label=$1; shift
    log="$TMP/ok.log"
    if sh "$BUILD" "$@" >"$log" 2>&1; then
        ok "$label"
    else
        fail "$label" "$(cat "$log")"
    fi
}
expect_fail() {
    label=$1; needle=$2; shift 2
    log="$TMP/fail.log"
    if sh "$BUILD" "$@" >"$log" 2>&1; then
        bad "$label (command succeeded)"
    elif [ -n "$needle" ] && ! grep -F "$needle" "$log" >/dev/null 2>&1; then
        fail "$label (unexpected error)" "$(cat "$log")"
    else
        ok "$label"
    fi
}

# --- --output must never resolve to the app or a directory inside it --------
before_app=$(snapshot "$APP")
expect_fail "reject output equal to app bundle" "inside the app bundle" \
    --app "$APP" --output "$APP" --version "$VERSION"
expect_fail "reject existing subdir inside app bundle" "inside the app bundle" \
    --app "$APP" --output "$APP/Contents" --version "$VERSION"
expect_fail "reject new subdir inside app bundle" "inside the app bundle" \
    --app "$APP" --output "$APP/new-output" --version "$VERSION"
[ ! -e "$APP/new-output" ] && ok "rejected new output did not create a directory in app" \
    || bad "rejected new output created a directory in app"

ln -s "$APP" "$TMP/app-link"
expect_fail "reject output through symlink parent into app" "inside the app bundle" \
    --app "$APP" --output "$TMP/app-link/Contents" --version "$VERSION"
expect_fail "reject new output through symlink parent into app" "inside the app bundle" \
    --app "$APP" --output "$TMP/app-link/new-output" --version "$VERSION"
expect_fail "reject output via symlink parent and .." "inside the app bundle" \
    --app "$APP" --output "$TMP/app-link/../Clot.app" --version "$VERSION"

mkdir "$TMP/links"
ln -s "$APP" "$TMP/links/app"
expect_fail "reject output via physical symlink parent plus .." "inside the app bundle" \
    --app "$APP" --output "$TMP/links/app/../Clot.app" --version "$VERSION"
expect_fail "reject subdir via physical symlink parent plus .." "inside the app bundle" \
    --app "$APP" --output "$TMP/links/app/../Clot.app/Contents" --version "$VERSION"
[ ! -e "$TMP/links/Clot.app" ] && ok "physical symlink rejection created nothing" \
    || bad "physical symlink rejection created output in wrong directory"

CASE_APP="$(dirname "$APP")/clot.app"
if [ -e "$CASE_APP" ] && [ ! -L "$CASE_APP" ]; then
    expect_fail "reject case-insensitive app alias output" "inside the app bundle" \
        --app "$APP" --output "$CASE_APP" --version "$VERSION"
    expect_fail "reject case-insensitive subdir output" "inside the app bundle" \
        --app "$APP" --output "$CASE_APP/Contents" --version "$VERSION"
else
    ok "case-insensitive alias test skipped (filesystem is case-sensitive)"
fi
after_app=$(snapshot "$APP")
[ "$before_app" = "$after_app" ] && ok "app bundle unchanged after output rejections" \
    || bad "app bundle changed after output rejections"

# --- valid build and replacement --------------------------------------------
OUT="$TMP/out"
expect_ok "build initial ad-hoc DMG into new output directory" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ -f "$OUT/$DMG" ] && [ -f "$OUT/$SUM" ] && ok "initial DMG and checksum created" \
    || bad "initial DMG and checksum missing"
( cd "$OUT" && shasum -a 256 -c "$SUM" >/dev/null 2>&1 ) \
    && ok "initial checksum verifies" || bad "initial checksum does not verify"

GOOD_DMG="$TMP/good.dmg"
GOOD_SUM="$TMP/good.sha256"
cp "$OUT/$DMG" "$GOOD_DMG"
cp "$OUT/$SUM" "$GOOD_SUM"
restore_good() { cp "$GOOD_DMG" "$OUT/$DMG"; cp "$GOOD_SUM" "$OUT/$SUM"; }
write_sum() {
    printf '%s  %s\n' "$(sha "$OUT/$DMG")" "$DMG" > "$OUT/$SUM"
}

RENAMED="$TMP/Renamed.app"
ditto "$APP" "$RENAMED"
RENAMED_OUT="$TMP/renamed-out"
expect_ok "build DMG from renamed app bundle" \
    --app "$RENAMED" --output "$RENAMED_OUT" --version "$VERSION"
[ -f "$RENAMED_OUT/$DMG" ] && [ -f "$RENAMED_OUT/$SUM" ] \
    && ( cd "$RENAMED_OUT" && shasum -a 256 -c "$SUM" >/dev/null 2>&1 ) \
    && ok "renamed-app DMG and checksum verify" \
    || bad "renamed-app DMG or checksum missing/invalid"
expect_ok "replace image built from renamed app bundle" \
    --app "$RENAMED" --output "$RENAMED_OUT" --version "$VERSION"

printf 'keep me\n' > "$OUT/user-file.txt"
keep_before=$(sha "$OUT/user-file.txt")
expect_ok "replace valid Clot DMG and matching checksum" \
    --app "$APP" --output "$OUT" --version "$VERSION"
( cd "$OUT" && shasum -a 256 -c "$SUM" >/dev/null 2>&1 ) \
    && ok "replacement checksum verifies" || bad "replacement checksum does not verify"
[ -f "$OUT/user-file.txt" ] && [ "$(sha "$OUT/user-file.txt")" = "$keep_before" ] \
    && ok "unrelated user file in output directory preserved" \
    || bad "unrelated user file in output directory changed"

# --- checksum must be one exact literal record matching the existing image --
restore_good
good_hash=$(sha "$GOOD_DMG")
printf '%s  %s\n%s  Clot-9.9.9.dmg\n' "$good_hash" "$DMG" "$good_hash" > "$OUT/$SUM"
sum_before=$(sha "$OUT/$SUM"); dmg_before=$(sha "$OUT/$DMG")
expect_fail "reject checksum with extra Clot record" "exact checksum record" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$SUM")" = "$sum_before" ] && [ "$(sha "$OUT/$DMG")" = "$dmg_before" ] \
    && ok "multi-record checksum and DMG preserved" || bad "multi-record checksum changed output"

restore_good
printf '%s  Clot-0.0.1X.dmg\n' "$good_hash" > "$OUT/$SUM"
sum_before=$(sha "$OUT/$SUM"); dmg_before=$(sha "$OUT/$DMG")
expect_fail "reject checksum with wrong literal filename" "exact checksum record" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$SUM")" = "$sum_before" ] && [ "$(sha "$OUT/$DMG")" = "$dmg_before" ] \
    && ok "wrong-filename checksum and DMG preserved" || bad "wrong-filename checksum changed output"

restore_good
printf '%s  %s\n# note\n' "$good_hash" "$DMG" > "$OUT/$SUM"
expect_fail "reject checksum with extra comment line" "exact checksum record" \
    --app "$APP" --output "$OUT" --version "$VERSION"

restore_good
printf '%s %s\n' "$good_hash" "$DMG" > "$OUT/$SUM"
expect_fail "reject checksum with wrong spacing" "exact checksum record" \
    --app "$APP" --output "$OUT" --version "$VERSION"

restore_good
zeros=0000000000000000000000000000000000000000000000000000000000000000
printf '%s  %s\n' "$zeros" "$DMG" > "$OUT/$SUM"
sum_before=$(sha "$OUT/$SUM"); dmg_before=$(sha "$OUT/$DMG")
expect_fail "reject exact checksum that does not match existing DMG" "does not match" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$SUM")" = "$sum_before" ] && [ "$(sha "$OUT/$DMG")" = "$dmg_before" ] \
    && ok "mismatched checksum and DMG preserved" || bad "mismatched checksum changed output"

# --- existing images with extra user files or wrong layout must be refused --
make_image() {
    stage=$1; dest=$2
    hdiutil create -volname Clot -srcfolder "$stage" -ov -format UDZO "$dest" >/dev/null 2>&1
}
install_image() {
    img=$1
    cp "$img" "$OUT/$DMG"
    write_sum
}
new_stage() {
    stage="$TMP/stage-$1"
    mkdir "$stage"
    ditto "$APP" "$stage/Clot.app"
    printf '%s' "$stage"
}

stage=$(new_stage extra)
ln -s /Applications "$stage/Applications"
printf 'user notes\n' > "$stage/notes.txt"
make_image "$stage" "$TMP/extra.dmg"
install_image "$TMP/extra.dmg"
dmg_before=$(sha "$OUT/$DMG")
expect_fail "refuse existing image containing user files" "not a Clot image" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$DMG")" = "$dmg_before" ] && ok "image with user files preserved" \
    || bad "image with user files changed"

stage=$(new_stage wrong-target)
ln -s /tmp "$stage/Applications"
make_image "$stage" "$TMP/wrong-target.dmg"
install_image "$TMP/wrong-target.dmg"
dmg_before=$(sha "$OUT/$DMG")
expect_fail "refuse existing image with wrong Applications target" "not a Clot image" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$DMG")" = "$dmg_before" ] && ok "wrong-target image preserved" \
    || bad "wrong-target image changed"

stage="$TMP/stage-fake-app"
mkdir "$stage"
mkdir "$stage/Clot.app"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/fake-app.dmg"
install_image "$TMP/fake-app.dmg"
dmg_before=$(sha "$OUT/$DMG")
expect_fail "refuse existing image with non-Clot Clot.app" "not a Clot image" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$DMG")" = "$dmg_before" ] && ok "fake-app image preserved" \
    || bad "fake-app image changed"

restore_good
printf 'not a disk image\n' > "$OUT/$DMG"
dmg_before=$(sha "$OUT/$DMG")
expect_fail "refuse non-image file at output path" "not a disk image" \
    --app "$APP" --output "$OUT" --version "$VERSION"
[ "$(sha "$OUT/$DMG")" = "$dmg_before" ] && ok "foreign output file preserved" \
    || bad "foreign output file changed"

# --- mock notarization nested ClotRegistration identity checks ---------------
# No real Developer ID signature, notary service or disk image is used here.
# Fake codesign/xcrun let nested ClotRegistration checks run and fail closed
# before any staging, hdiutil create or notary submission.
MOCKBIN="$TMP/notary-mock-bin"
NOTARY_APP="$TMP/notary-mock-app/Clot.app"
NOTARY_OUT="$TMP/notary-mock-out"
mkdir -p "$MOCKBIN" "$TMP/notary-mock-app"
ditto "$APP" "$NOTARY_APP"
cat > "$MOCKBIN/codesign" <<'EOF'
#!/bin/sh
case $1 in
    --verify) exit 0 ;;
    -dv)
        p=$3
        [ -z "${MOCK_CODESIGN_LOG:-}" ] || printf '%s\n' "$p" >> "$MOCK_CODESIGN_LOG"
        case $p in
            */ClotRegistration)
                case ${MOCK_REGISTRATION_MODE-valid} in
                    adhoc) printf 'Signature=adhoc\n' ;;
                    authority)
                        printf 'Authority=Apple Development: Test (TEAMID)\n'
                        printf '(runtime)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n' ;;
                    runtime)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n' ;;
                    timestamp)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf '(runtime)\n' ;;
                    *)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf '(runtime)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n' ;;
                esac ;;
            *)
                printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                printf '(runtime)\n'
                printf 'Timestamp=2026-12-30 00:00:00\n' ;;
        esac
        exit 0 ;;
esac
exit 97
EOF
cat > "$MOCKBIN/xcrun" <<'EOF'
#!/bin/sh
[ "$1" = --find ] || exit 96
exit 1
EOF
chmod +x "$MOCKBIN/codesign" "$MOCKBIN/xcrun"

notary_mock() {
    label=$1; needle=$2; mode=$3; shift 3
    log="$TMP/notary-mock.log"
    if PATH="$MOCKBIN:$PATH" MOCK_REGISTRATION_MODE="$mode" MOCK_CODESIGN_LOG="$TMP/mock-codesign.log" \
        sh "$BUILD" --app "$NOTARY_APP" --output "$NOTARY_OUT" --version "$VERSION" \
        --sign "Developer ID Application: Test (TEAMID)" --notarize "$@" >"$log" 2>&1; then
        bad "$label (command succeeded)"
    elif [ -n "$needle" ] && ! grep -F "$needle" "$log" >/dev/null 2>&1; then
        fail "$label (unexpected error)" "$(cat "$log")"
    else
        ok "$label"
    fi
}

notary_mock "notarization refuses ad-hoc ClotRegistration" \
    "ClotRegistration is ad-hoc signed" adhoc
notary_mock "notarization refuses ClotRegistration without Developer ID authority" \
    "ClotRegistration is not signed with a Developer ID Application certificate" authority
notary_mock "notarization refuses ClotRegistration without hardened runtime" \
    "ClotRegistration is missing hardened runtime" runtime
notary_mock "notarization refuses ClotRegistration without secure timestamp" \
    "ClotRegistration is missing a secure timestamp" timestamp

rm -f "$TMP/mock-codesign.log"
notary_mock "notarization accepts valid nested ClotRegistration through identity checks" \
    "xcrun notarytool not found" valid
grep -Fqx "$NOTARY_APP/Contents/MacOS/ClotRegistration" "$TMP/mock-codesign.log" 2>/dev/null \
    && ok "notarization checked nested ClotRegistration identity" \
    || bad "notarization did not inspect nested ClotRegistration"

SYMLINK_APP="$TMP/notary-symlink-app/Clot.app"
mkdir -p "$TMP/notary-symlink-app"
ditto "$APP" "$SYMLINK_APP"
rm "$SYMLINK_APP/Contents/MacOS/ClotRegistration"
ln -s Clot "$SYMLINK_APP/Contents/MacOS/ClotRegistration"
if PATH="$MOCKBIN:$PATH" MOCK_REGISTRATION_MODE=valid \
    sh "$BUILD" --app "$SYMLINK_APP" --output "$NOTARY_OUT" --version "$VERSION" \
    --sign "Developer ID Application: Test (TEAMID)" --notarize >"$TMP/notary-symlink.log" 2>&1; then
    bad "notarization with symlinked ClotRegistration succeeded"
elif grep -F "ClotRegistration is not a regular executable file" "$TMP/notary-symlink.log" >/dev/null 2>&1; then
    ok "notarization refuses symlinked ClotRegistration"
else
    fail "notarization with symlinked ClotRegistration failed unexpectedly" "$(cat "$TMP/notary-symlink.log")"
fi
[ ! -e "$NOTARY_OUT" ] && ok "mock notarization refusals created no output directory" \
    || bad "mock notarization refusal created output directory"
if [ "$FAIL" -ne 0 ]; then
    printf '%d passed, %d failed\n' "$PASS" "$FAIL" >&2
    exit 1
fi
printf '%d passed, 0 failed\n' "$PASS"
