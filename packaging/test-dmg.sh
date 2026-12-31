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

for tool in hdiutil ditto shasum codesign plutil readlink stat python3; do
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
write_sum_to() {
    dir=$1; name=$2
    printf '%s  %s\n' "$(sha "$dir/$name")" "$name" > "$dir/$name.sha256"
}
expect_image_refusal() {
    label=$1; dmg_path=$2; sum_path=$3; shift 3
    dmg_before=$(sha "$dmg_path")
    sum_before=$(sha "$sum_path")
    log="$TMP/image-refusal.log"
    if sh "$BUILD" "$@" >"$log" 2>&1; then
        bad "$label (command succeeded)"
    elif ! grep -F "not a Clot image" "$log" >/dev/null 2>&1; then
        fail "$label (unexpected error)" "$(cat "$log")"
    else
        ok "$label"
    fi
    [ "$(sha "$dmg_path")" = "$dmg_before" ] && [ "$(sha "$sum_path")" = "$sum_before" ] \
        && ok "$label preserved existing DMG and checksum" \
        || bad "$label changed existing DMG or checksum"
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
                        printf 'Timestamp=2026-12-30 00:00:00\n'
                        printf 'TeamIdentifier=TESTTEAM12\n' ;;
                esac ;;
            */ClotProHelper)
                case ${MOCK_HELPER_MODE-valid} in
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
                    team-mismatch)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf '(runtime)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n'
                        printf 'TeamIdentifier=OTHERTEAM9\n' ;;
                    team-missing)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf '(runtime)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n'
                        printf 'TeamIdentifier=not set\n' ;;
                    *)
                        printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                        printf '(runtime)\n'
                        printf 'Timestamp=2026-12-30 00:00:00\n'
                        printf 'TeamIdentifier=TESTTEAM12\n' ;;
                esac ;;
            *)
                printf 'Authority=Developer ID Application: Test (TEAMID)\n'
                printf '(runtime)\n'
                printf 'Timestamp=2026-12-30 00:00:00\n'
                printf 'TeamIdentifier=TESTTEAM12\n' ;;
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

# --- dual-edition bundles: ClotBasic.app and ClotPro.app --------------------
write_helper_plist() {
    mkdir -p "$(dirname "$1")"
    cat > "$1" <<'PLIST'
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
}

make_edition_app() {
    app=$1; bundle_id=$2; label=$3
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Clot</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleDisplayName</key><string>$label</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
PLIST
    cp /usr/bin/true "$app/Contents/MacOS/Clot"
    chmod 755 "$app/Contents/MacOS/Clot"
    printf 'test license\n' > "$app/Contents/Resources/LICENSE"
    printf 'test notices\n' > "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
    printf 'test font license\n' > "$app/Contents/Resources/Fonts/OFL.txt"
}

check_dmg_contents() {
    label=$1; img=$2; app_name=$3
    mnt=$(mktemp -d "$TMP/mnt.XXXXXX") || { bad "$label (mktemp failed)"; return 0; }
    if ! hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$img" >/dev/null 2>&1; then
        rmdir "$mnt" 2>/dev/null || true
        bad "$label (attach failed)"
        return 0
    fi
    good=1
    [ -d "$mnt/$app_name" ] && [ ! -L "$mnt/$app_name" ] || good=0
    [ -d "$mnt/$app_name/Contents" ] && [ ! -L "$mnt/$app_name/Contents" ] || good=0
    [ -f "$mnt/$app_name/Contents/Info.plist" ] && [ ! -L "$mnt/$app_name/Contents/Info.plist" ] || good=0
    [ -x "$mnt/$app_name/Contents/MacOS/Clot" ] && [ ! -L "$mnt/$app_name/Contents/MacOS/Clot" ] || good=0
    [ -L "$mnt/Applications" ] && [ "$(readlink "$mnt/Applications")" = /Applications ] || good=0
    count=0
    for entry in "$mnt"/* "$mnt"/.[!.]* "$mnt"/..?*; do
        [ -e "$entry" ] || [ -L "$entry" ] || continue
        count=$((count + 1))
        entry_name=${entry##*/}
        if [ "$entry_name" != "$app_name" ] && [ "$entry_name" != Applications ]; then
            good=0
        fi
    done
    [ "$count" -eq 2 ] || good=0
    hdiutil detach "$mnt" >/dev/null 2>&1 || hdiutil detach -force "$mnt" >/dev/null 2>&1 || true
    rmdir "$mnt" 2>/dev/null || true
    if [ "$good" = 1 ]; then ok "$label"; else bad "$label"; fi
}

write_malformed_identifier_plist() {
    plist=$1; value=$2; mode=$3
    python3 - "$plist" "$value" "$mode" <<'PY'
import plistlib, sys

path, value, mode = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "rb") as fh:
    data = plistlib.load(fh)
if mode == "dict":
    data["CFBundleIdentifier"] = {value: ""}
elif mode == "newline":
    data["CFBundleIdentifier"] = value + "\n"
else:
    sys.exit(2)
with open(path, "wb") as fh:
    plistlib.dump(data, fh)
PY
}

write_contract_plist_variant() {
    plist=$1; mode=$2
    python3 - "$plist" "$mode" <<'PY'
import plistlib, sys

path, mode = sys.argv[1], sys.argv[2]
with open(path, "rb") as fh:
    data = plistlib.load(fh)
if mode == "mach-string-true":
    data["MachServices"]["local.clot.pro.helper"] = "true"
elif mode == "mach-integer-1":
    data["MachServices"]["local.clot.pro.helper"] = 1
elif mode == "assoc-dict":
    data["AssociatedBundleIdentifiers"] = {"local.clot.menubar.pro": ""}
elif mode == "assoc-string":
    data["AssociatedBundleIdentifiers"] = "local.clot.menubar.pro"
elif mode == "assoc-wrong":
    data["AssociatedBundleIdentifiers"] = ["local.clot.menubar.basic"]
elif mode == "label-dict":
    data["Label"] = {"local.clot.pro.helper": ""}
elif mode == "label-array":
    data["Label"] = ["local.clot.pro.helper"]
elif mode == "program-newline":
    data["BundleProgram"] = "Contents/MacOS/ClotProHelper\n"
else:
    sys.exit(2)
with open(path, "wb") as fh:
    plistlib.dump(data, fh)
PY
}

# Clot Basic: no helper, unprivileged only.
BASIC_APP="$TMP/ClotBasic.app"
make_edition_app "$BASIC_APP" local.clot.menubar.basic "Clot Basic"
codesign --force --sign - "$BASIC_APP" >/dev/null 2>&1 \
    || { printf 'cannot ad-hoc sign fixture ClotBasic\n' >&2; exit 1; }
codesign --verify --deep --strict "$BASIC_APP" >/dev/null 2>&1 \
    || { printf 'fixture ClotBasic signature does not verify\n' >&2; exit 1; }

BASIC_OUT="$TMP/basic-out"
BASIC_DMG="$BASIC_OUT/ClotBasic-$VERSION.dmg"
BASIC_SUM="$BASIC_DMG.sha256"
expect_ok "build ClotBasic DMG into new output directory" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"
[ -f "$BASIC_DMG" ] && [ -f "$BASIC_SUM" ] \
    && [ ! -e "$BASIC_OUT/Clot-$VERSION.dmg" ] && [ ! -e "$BASIC_OUT/ClotPro-$VERSION.dmg" ] \
    && ok "ClotBasic DMG and checksum use edition-specific names" \
    || bad "ClotBasic DMG or checksum missing or misnamed"
( cd "$BASIC_OUT" && shasum -a 256 -c "ClotBasic-$VERSION.dmg.sha256" >/dev/null 2>&1 ) \
    && ok "ClotBasic checksum verifies" || bad "ClotBasic checksum does not verify"
check_dmg_contents "ClotBasic DMG contains ClotBasic.app and Applications only" "$BASIC_DMG" ClotBasic.app
expect_ok "replace existing ClotBasic DMG and matching checksum" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"
BASIC_GOOD="$TMP/basic-good.dmg"
BASIC_GOOD_SUM="$TMP/basic-good.sha256"
cp "$BASIC_DMG" "$BASIC_GOOD"
cp "$BASIC_SUM" "$BASIC_GOOD_SUM"

cp "$GOOD_DMG" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
printf '%s  %s\n' "$(sha "$BASIC_OUT/ClotBasic-$VERSION.dmg")" "ClotBasic-$VERSION.dmg" \
    > "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256"
basic_before=$(sha "$BASIC_OUT/ClotBasic-$VERSION.dmg")
expect_fail "refuse standard Clot image at ClotBasic output path" "not a Clot image" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"
[ "$(sha "$BASIC_OUT/ClotBasic-$VERSION.dmg")" = "$basic_before" ] \
    && ok "mismatched-edition ClotBasic image preserved" \
    || bad "mismatched-edition ClotBasic image changed"

cp "$BASIC_GOOD" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
cp "$BASIC_GOOD_SUM" "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256"
expect_ok "replace valid ClotBasic DMG after mismatch test" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"

BASIC_HELPER_APP="$TMP/ClotBasicHelper.app"
ditto "$BASIC_APP" "$BASIC_HELPER_APP"
cp /usr/bin/true "$BASIC_HELPER_APP/Contents/MacOS/ClotProHelper"
chmod 755 "$BASIC_HELPER_APP/Contents/MacOS/ClotProHelper"
expect_fail "ClotBasic refuses bundled ClotProHelper" "must not contain ClotProHelper" \
    --app "$BASIC_HELPER_APP" --output "$TMP/basic-helper-out" --version "$VERSION"
[ ! -e "$TMP/basic-helper-out" ] && ok "ClotBasic helper rejection created no output" \
    || bad "ClotBasic helper rejection created output"

BASIC_PLIST_APP="$TMP/ClotBasicPlist.app"
ditto "$BASIC_APP" "$BASIC_PLIST_APP"
write_helper_plist "$BASIC_PLIST_APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
expect_fail "ClotBasic refuses bundled helper plist" "must not contain local.clot.pro.helper.plist" \
    --app "$BASIC_PLIST_APP" --output "$TMP/basic-plist-out" --version "$VERSION"

# Clot Pro: requires ClotProHelper and a valid launchd plist.
PRO_APP="$TMP/ClotPro.app"
make_edition_app "$PRO_APP" local.clot.menubar.pro "Clot Pro"
cp /usr/bin/true "$PRO_APP/Contents/MacOS/ClotProHelper"
chmod 755 "$PRO_APP/Contents/MacOS/ClotProHelper"
write_helper_plist "$PRO_APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
codesign --force --sign - "$PRO_APP/Contents/MacOS/ClotProHelper" >/dev/null 2>&1 \
    || { printf 'cannot ad-hoc sign fixture ClotProHelper\n' >&2; exit 1; }
codesign --force --sign - "$PRO_APP" >/dev/null 2>&1 \
    || { printf 'cannot ad-hoc sign fixture ClotPro\n' >&2; exit 1; }
codesign --verify --deep --strict "$PRO_APP" >/dev/null 2>&1 \
    || { printf 'fixture ClotPro signature does not verify\n' >&2; exit 1; }

PRO_OUT="$TMP/pro-out"
PRO_DMG="$PRO_OUT/ClotPro-$VERSION.dmg"
PRO_SUM="$PRO_DMG.sha256"
expect_ok "build ClotPro DMG into new output directory" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"
[ -f "$PRO_DMG" ] && [ -f "$PRO_SUM" ] \
    && [ ! -e "$PRO_OUT/Clot-$VERSION.dmg" ] && [ ! -e "$PRO_OUT/ClotBasic-$VERSION.dmg" ] \
    && ok "ClotPro DMG and checksum use edition-specific names" \
    || bad "ClotPro DMG or checksum missing or misnamed"
( cd "$PRO_OUT" && shasum -a 256 -c "ClotPro-$VERSION.dmg.sha256" >/dev/null 2>&1 ) \
    && ok "ClotPro checksum verifies" || bad "ClotPro checksum does not verify"
check_dmg_contents "ClotPro DMG contains ClotPro.app and Applications only" "$PRO_DMG" ClotPro.app
expect_ok "replace existing ClotPro DMG and matching checksum" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"

PRO_NOH_APP="$TMP/ClotProNoHelper.app"
ditto "$PRO_APP" "$PRO_NOH_APP"
rm "$PRO_NOH_APP/Contents/MacOS/ClotProHelper"
expect_fail "ClotPro refuses missing ClotProHelper" "missing executable ClotProHelper" \
    --app "$PRO_NOH_APP" --output "$TMP/pro-noh-out" --version "$VERSION"

PRO_SYM_APP="$TMP/ClotProSymlinkHelper.app"
ditto "$PRO_APP" "$PRO_SYM_APP"
rm "$PRO_SYM_APP/Contents/MacOS/ClotProHelper"
ln -s Clot "$PRO_SYM_APP/Contents/MacOS/ClotProHelper"
expect_fail "ClotPro refuses symlinked ClotProHelper" "missing executable ClotProHelper" \
    --app "$PRO_SYM_APP" --output "$TMP/pro-sym-out" --version "$VERSION"

PRO_NOEXEC_APP="$TMP/ClotProNonExecHelper.app"
ditto "$PRO_APP" "$PRO_NOEXEC_APP"
chmod 644 "$PRO_NOEXEC_APP/Contents/MacOS/ClotProHelper"
expect_fail "ClotPro refuses non-executable ClotProHelper" "missing executable ClotProHelper" \
    --app "$PRO_NOEXEC_APP" --output "$TMP/pro-noexec-out" --version "$VERSION"

PRO_NOPLIST_APP="$TMP/ClotProNoPlist.app"
ditto "$PRO_APP" "$PRO_NOPLIST_APP"
rm "$PRO_NOPLIST_APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
expect_fail "ClotPro refuses missing helper plist" "local.clot.pro.helper.plist" \
    --app "$PRO_NOPLIST_APP" --output "$TMP/pro-noplist-out" --version "$VERSION"

PRO_BADPLIST_APP="$TMP/ClotProBadPlist.app"
ditto "$PRO_APP" "$PRO_BADPLIST_APP"
printf 'not a plist\n' > "$PRO_BADPLIST_APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
expect_fail "ClotPro refuses invalid helper plist" "invalid local.clot.pro.helper.plist" \
    --app "$PRO_BADPLIST_APP" --output "$TMP/pro-badplist-out" --version "$VERSION"

[ ! -e "$TMP/pro-noh-out" ] && [ ! -e "$TMP/pro-sym-out" ] && [ ! -e "$TMP/pro-noexec-out" ] \
    && [ ! -e "$TMP/pro-noplist-out" ] && [ ! -e "$TMP/pro-badplist-out" ] \
    && ok "ClotPro helper rejections created no output directories" \
    || bad "ClotPro helper rejection created output directory"

# --- strict input edition identity (B4) -------------------------------------
WRONG_PRO_ID_APP="$TMP/wrong-id-pro/ClotPro.app"
mkdir -p "$TMP/wrong-id-pro"
ditto "$BASIC_APP" "$WRONG_PRO_ID_APP"
plutil -replace CFBundleIdentifier -string local.clot.menubar.preview10 \
    "$WRONG_PRO_ID_APP/Contents/Info.plist"
expect_fail "ClotPro.app with a non-Pro CFBundleIdentifier is refused" \
    "conflicting edition markers" \
    --app "$WRONG_PRO_ID_APP" --output "$TMP/wrong-pro-id-out" --version "$VERSION"
[ ! -e "$TMP/wrong-pro-id-out" ] && ok "wrong-id ClotPro rejection created no output" \
    || bad "wrong-id ClotPro rejection created output"

WRONG_BASIC_ID_APP="$TMP/wrong-id-basic/ClotBasic.app"
mkdir -p "$TMP/wrong-id-basic"
ditto "$BASIC_APP" "$WRONG_BASIC_ID_APP"
plutil -replace CFBundleIdentifier -string com.example.other \
    "$WRONG_BASIC_ID_APP/Contents/Info.plist"
expect_fail "ClotBasic.app with a foreign CFBundleIdentifier is refused" \
    "conflicting edition markers" \
    --app "$WRONG_BASIC_ID_APP" --output "$TMP/wrong-basic-id-out" --version "$VERSION"
[ ! -e "$TMP/wrong-basic-id-out" ] && ok "wrong-id ClotBasic rejection created no output" \
    || bad "wrong-id ClotBasic rejection created output"

# --- typed plist identity checks (B4) ---------------------------------------
BAD_ID_DICT_APP="$TMP/malformed-id-dict/ClotPro.app"
mkdir -p "$TMP/malformed-id-dict"
ditto "$PRO_APP" "$BAD_ID_DICT_APP"
write_malformed_identifier_plist "$BAD_ID_DICT_APP/Contents/Info.plist" \
    local.clot.menubar.pro dict
expect_fail "ClotPro.app with dict-valued CFBundleIdentifier is refused" \
    "CFBundleIdentifier" \
    --app "$BAD_ID_DICT_APP" --output "$TMP/bad-id-dict-out" --version "$VERSION"

BAD_ID_NEWLINE_APP="$TMP/malformed-id-newline/ClotPro.app"
mkdir -p "$TMP/malformed-id-newline"
ditto "$PRO_APP" "$BAD_ID_NEWLINE_APP"
write_malformed_identifier_plist "$BAD_ID_NEWLINE_APP/Contents/Info.plist" \
    local.clot.menubar.pro newline
expect_fail "ClotPro.app with trailing-newline CFBundleIdentifier is refused" \
    "CFBundleIdentifier" \
    --app "$BAD_ID_NEWLINE_APP" --output "$TMP/bad-id-newline-out" --version "$VERSION"
[ ! -e "$TMP/bad-id-dict-out" ] && [ ! -e "$TMP/bad-id-newline-out" ] \
    && ok "malformed CFBundleIdentifier rejections created no outputs" \
    || bad "malformed CFBundleIdentifier rejection created output"

# --- symlinked intermediate bundle directories (B5) -------------------------
SYM_MACOS_APP="$TMP/symlink-macos/Clot.app"
mkdir -p "$TMP/symlink-macos"
ditto "$APP" "$SYM_MACOS_APP"
mv "$SYM_MACOS_APP/Contents/MacOS" "$SYM_MACOS_APP/Contents/RealMacOS"
ln -s RealMacOS "$SYM_MACOS_APP/Contents/MacOS"
expect_fail "input bundle with symlinked Contents/MacOS is refused" \
    "invalid Contents/MacOS directory" \
    --app "$SYM_MACOS_APP" --output "$TMP/sym-macos-out" --version "$VERSION"

SYM_LIB_APP="$TMP/symlink-library/ClotBasic.app"
mkdir -p "$TMP/symlink-library"
ditto "$BASIC_APP" "$SYM_LIB_APP"
mkdir -p "$SYM_LIB_APP/Contents/LibraryReal"
ln -s LibraryReal "$SYM_LIB_APP/Contents/Library"
expect_fail "input bundle with symlinked Contents/Library is refused" \
    "invalid Contents/Library directory" \
    --app "$SYM_LIB_APP" --output "$TMP/sym-lib-out" --version "$VERSION"

SYM_LD_APP="$TMP/symlink-launchdaemons/ClotPro.app"
mkdir -p "$TMP/symlink-launchdaemons"
ditto "$PRO_APP" "$SYM_LD_APP"
mv "$SYM_LD_APP/Contents/Library/LaunchDaemons" "$SYM_LD_APP/Contents/Library/RealLaunchDaemons"
ln -s RealLaunchDaemons "$SYM_LD_APP/Contents/Library/LaunchDaemons"
expect_fail "input bundle with symlinked Contents/Library/LaunchDaemons is refused" \
    "invalid Contents/Library/LaunchDaemons directory" \
    --app "$SYM_LD_APP" --output "$TMP/sym-ld-out" --version "$VERSION"
[ ! -e "$TMP/sym-macos-out" ] && [ ! -e "$TMP/sym-lib-out" ] && [ ! -e "$TMP/sym-ld-out" ] \
    && ok "symlinked intermediate directory rejections created no outputs" \
    || bad "symlinked intermediate directory rejection created output"

# --- Pro LaunchDaemon plist contract (B5) -----------------------------------
CONTRACT_DIR="$TMP/contract-pro"
mkdir -p "$CONTRACT_DIR"
HELPER_PLIST_REL="Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"

CONTRACT_APP="$CONTRACT_DIR/ClotProWrongLabel.app"
ditto "$PRO_APP" "$CONTRACT_APP"
plutil -replace Label -string local.clot.pro.other \
    "$CONTRACT_APP/$HELPER_PLIST_REL"
expect_fail "ClotPro refuses helper plist with wrong Label" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProWrongBundleProgram.app"
ditto "$PRO_APP" "$CONTRACT_APP"
plutil -replace BundleProgram -string Contents/MacOS/Clot \
    "$CONTRACT_APP/$HELPER_PLIST_REL"
expect_fail "ClotPro refuses helper plist with wrong BundleProgram" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProMachFalse.app"
ditto "$PRO_APP" "$CONTRACT_APP"
plutil -replace 'MachServices.local\.clot\.pro\.helper' -bool NO \
    "$CONTRACT_APP/$HELPER_PLIST_REL"
expect_fail "ClotPro refuses helper plist with MachServices false" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProWrongMachKey.app"
ditto "$PRO_APP" "$CONTRACT_APP"
cat > "$CONTRACT_APP/$HELPER_PLIST_REL" <<'PLIST'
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
        <key>local.clot.pro.other</key>
        <true/>
    </dict>
    <key>AssociatedBundleIdentifiers</key>
    <array>
        <string>local.clot.menubar.pro</string>
    </array>
</dict>
</plist>
PLIST
expect_fail "ClotPro refuses helper plist with wrong MachServices key" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProWrongAssociated.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" assoc-wrong
expect_fail "ClotPro refuses helper plist with wrong AssociatedBundleIdentifiers" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProMachStringTrue.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" mach-string-true
expect_fail "ClotPro refuses helper plist with MachServices string true" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProMachIntegerOne.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" mach-integer-1
expect_fail "ClotPro refuses helper plist with MachServices integer 1" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProAssocDict.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" assoc-dict
expect_fail "ClotPro refuses helper plist with AssociatedBundleIdentifiers dict" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProAssocString.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" assoc-string
expect_fail "ClotPro refuses helper plist with AssociatedBundleIdentifiers string" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProLabelDict.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" label-dict
expect_fail "ClotPro refuses helper plist with dict-valued Label" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProLabelArray.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" label-array
expect_fail "ClotPro refuses helper plist with array-valued Label" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"

CONTRACT_APP="$CONTRACT_DIR/ClotProProgramNewline.app"
ditto "$PRO_APP" "$CONTRACT_APP"
write_contract_plist_variant "$CONTRACT_APP/$HELPER_PLIST_REL" program-newline
expect_fail "ClotPro refuses helper plist with trailing-newline BundleProgram" \
    "does not match the canonical helper contract" \
    --app "$CONTRACT_APP" --output "$TMP/contract-out" --version "$VERSION"
[ ! -e "$TMP/contract-out" ] && ok "helper contract rejections created no output directory" \
    || bad "helper contract rejection created output directory"

# --- mounted replacement identity and symlink checks (B4/B5) ----------------
stage="$TMP/stage-foreign-id"
mkdir "$stage"
ditto "$APP" "$stage/Clot.app"
plutil -replace CFBundleIdentifier -string com.example.other \
    "$stage/Clot.app/Contents/Info.plist"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/foreign-id.dmg"
cp "$TMP/foreign-id.dmg" "$OUT/$DMG"
write_sum
expect_image_refusal "refuse existing image with foreign CFBundleIdentifier" \
    "$OUT/$DMG" "$OUT/$SUM" --app "$APP" --output "$OUT" --version "$VERSION"

stage="$TMP/stage-basic-renamed-standard"
mkdir "$stage"
ditto "$APP" "$stage/ClotBasic.app"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/basic-renamed-standard.dmg"
cp "$TMP/basic-renamed-standard.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
write_sum_to "$BASIC_OUT" "ClotBasic-$VERSION.dmg"
expect_image_refusal "refuse ClotBasic image containing standard app" \
    "$BASIC_OUT/ClotBasic-$VERSION.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"

stage="$TMP/stage-pro-renamed-basic"
mkdir "$stage"
ditto "$BASIC_APP" "$stage/ClotPro.app"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/pro-renamed-basic.dmg"
cp "$TMP/pro-renamed-basic.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg"
write_sum_to "$PRO_OUT" "ClotPro-$VERSION.dmg"
expect_image_refusal "refuse ClotPro image containing Basic app" \
    "$PRO_OUT/ClotPro-$VERSION.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg.sha256" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"

stage="$TMP/stage-pro-no-helper"
mkdir "$stage"
ditto "$PRO_APP" "$stage/ClotPro.app"
rm "$stage/ClotPro.app/Contents/MacOS/ClotProHelper"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/pro-no-helper.dmg"
cp "$TMP/pro-no-helper.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg"
write_sum_to "$PRO_OUT" "ClotPro-$VERSION.dmg"
expect_image_refusal "refuse existing Pro image missing ClotProHelper" \
    "$PRO_OUT/ClotPro-$VERSION.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg.sha256" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"

stage="$TMP/stage-basic-with-helper"
mkdir "$stage"
ditto "$BASIC_APP" "$stage/ClotBasic.app"
cp /usr/bin/true "$stage/ClotBasic.app/Contents/MacOS/ClotProHelper"
chmod 755 "$stage/ClotBasic.app/Contents/MacOS/ClotProHelper"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/basic-with-helper.dmg"
cp "$TMP/basic-with-helper.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
write_sum_to "$BASIC_OUT" "ClotBasic-$VERSION.dmg"
expect_image_refusal "refuse existing Basic image containing ClotProHelper" \
    "$BASIC_OUT/ClotBasic-$VERSION.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"

stage="$TMP/stage-mounted-sym-macos"
mkdir "$stage"
ditto "$APP" "$stage/Clot.app"
mv "$stage/Clot.app/Contents/MacOS" "$stage/Clot.app/Contents/RealMacOS"
ln -s RealMacOS "$stage/Clot.app/Contents/MacOS"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/mounted-sym-macos.dmg"
cp "$TMP/mounted-sym-macos.dmg" "$OUT/$DMG"
write_sum
expect_image_refusal "refuse existing image with symlinked Contents/MacOS" \
    "$OUT/$DMG" "$OUT/$SUM" --app "$APP" --output "$OUT" --version "$VERSION"

stage="$TMP/stage-mounted-sym-macos-library"
mkdir "$stage"
ditto "$PRO_APP" "$stage/ClotPro.app"
mv "$stage/ClotPro.app/Contents/Library" "$stage/ClotPro.app/Contents/RealLibrary"
ln -s RealLibrary "$stage/ClotPro.app/Contents/Library"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/mounted-sym-library.dmg"
cp "$TMP/mounted-sym-library.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg"
write_sum_to "$PRO_OUT" "ClotPro-$VERSION.dmg"
expect_image_refusal "refuse existing image with symlinked Contents/Library" \
    "$PRO_OUT/ClotPro-$VERSION.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg.sha256" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"

stage="$TMP/stage-mounted-sym-launchdaemons"
mkdir "$stage"
ditto "$PRO_APP" "$stage/ClotPro.app"
mv "$stage/ClotPro.app/Contents/Library/LaunchDaemons" \
    "$stage/ClotPro.app/Contents/Library/RealLaunchDaemons"
ln -s RealLaunchDaemons "$stage/ClotPro.app/Contents/Library/LaunchDaemons"
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/mounted-sym-launchdaemons.dmg"
cp "$TMP/mounted-sym-launchdaemons.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg"
write_sum_to "$PRO_OUT" "ClotPro-$VERSION.dmg"
expect_image_refusal "refuse existing image with symlinked LaunchDaemons" \
    "$PRO_OUT/ClotPro-$VERSION.dmg" "$PRO_OUT/ClotPro-$VERSION.dmg.sha256" \
    --app "$PRO_APP" --output "$PRO_OUT" --version "$VERSION"

stage="$TMP/stage-mounted-id-dict"
mkdir "$stage"
ditto "$BASIC_APP" "$stage/ClotBasic.app"
write_malformed_identifier_plist "$stage/ClotBasic.app/Contents/Info.plist" \
    local.clot.menubar.basic dict
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/mounted-id-dict.dmg"
cp "$TMP/mounted-id-dict.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
write_sum_to "$BASIC_OUT" "ClotBasic-$VERSION.dmg"
expect_image_refusal "refuse existing image with dict-valued CFBundleIdentifier" \
    "$BASIC_OUT/ClotBasic-$VERSION.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"

stage="$TMP/stage-mounted-id-newline"
mkdir "$stage"
ditto "$BASIC_APP" "$stage/ClotBasic.app"
write_malformed_identifier_plist "$stage/ClotBasic.app/Contents/Info.plist" \
    local.clot.menubar.basic newline
ln -s /Applications "$stage/Applications"
make_image "$stage" "$TMP/mounted-id-newline.dmg"
cp "$TMP/mounted-id-newline.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg"
write_sum_to "$BASIC_OUT" "ClotBasic-$VERSION.dmg"
expect_image_refusal "refuse existing image with trailing-newline CFBundleIdentifier" \
    "$BASIC_OUT/ClotBasic-$VERSION.dmg" "$BASIC_OUT/ClotBasic-$VERSION.dmg.sha256" \
    --app "$BASIC_APP" --output "$BASIC_OUT" --version "$VERSION"

# Mock notarization must also check ClotProHelper for Developer ID identity.
NOTARY_PRO_APP="$TMP/notary-mock-pro/ClotPro.app"
NOTARY_PRO_OUT="$TMP/notary-mock-pro-out"
mkdir -p "$TMP/notary-mock-pro"
ditto "$PRO_APP" "$NOTARY_PRO_APP"
notary_pro_mock() {
    label=$1; needle=$2; mode=$3; shift 3
    log="$TMP/notary-pro-mock.log"
    if PATH="$MOCKBIN:$PATH" MOCK_HELPER_MODE="$mode" MOCK_CODESIGN_LOG="$TMP/mock-pro-codesign.log" \
        sh "$BUILD" --app "$NOTARY_PRO_APP" --output "$NOTARY_PRO_OUT" --version "$VERSION" \
        --sign "Developer ID Application: Test (TEAMID)" --notarize "$@" >"$log" 2>&1; then
        bad "$label (command succeeded)"
    elif [ -n "$needle" ] && ! grep -F "$needle" "$log" >/dev/null 2>&1; then
        fail "$label (unexpected error)" "$(cat "$log")"
    else
        ok "$label"
    fi
}

notary_pro_mock "notarization refuses ad-hoc ClotProHelper" \
    "ClotProHelper is ad-hoc signed" adhoc
notary_pro_mock "notarization refuses ClotProHelper without Developer ID authority" \
    "ClotProHelper is not signed with a Developer ID Application certificate" authority
notary_pro_mock "notarization refuses ClotProHelper without hardened runtime" \
    "ClotProHelper is missing hardened runtime" runtime
notary_pro_mock "notarization refuses ClotProHelper without secure timestamp" \
    "ClotProHelper is missing a secure timestamp" timestamp

rm -f "$TMP/mock-pro-codesign.log"
notary_pro_mock "notarization accepts valid ClotProHelper through identity checks" \
    "xcrun notarytool not found" valid
grep -Fqx "$NOTARY_PRO_APP/Contents/MacOS/ClotProHelper" "$TMP/mock-pro-codesign.log" 2>/dev/null \
    && ok "notarization checked ClotProHelper identity" \
    || bad "notarization did not inspect ClotProHelper"
notary_pro_mock "notarization refuses ClotProHelper with mismatched TeamIdentifier" \
    "does not match app bundle TeamIdentifier" team-mismatch
notary_pro_mock "notarization refuses ClotProHelper with missing TeamIdentifier" \
    "ClotProHelper is missing a signing TeamIdentifier" team-missing
[ ! -e "$NOTARY_PRO_OUT" ] && ok "mock ClotPro notarization refusals created no output directory" \
    || bad "mock ClotPro notarization refusal created output directory"

if [ "$FAIL" -ne 0 ]; then
    printf '%d passed, %d failed\n' "$PASS" "$FAIL" >&2
    exit 1
fi
printf '%d passed, 0 failed\n' "$PASS"
