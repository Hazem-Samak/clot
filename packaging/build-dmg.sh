#!/bin/sh
# Clot DMG packaging (macOS).
#
#   packaging/build-dmg.sh [--app PATH/Clot.app] [--output DIR] [--version VERSION]
#                          [--sign "Developer ID Application: NAME (TEAMID)"]
#                          [--notarize [--keychain-profile NAME]]
#
# Packages an already-built, already-signed Clot.app, ClotBasic.app or
# ClotPro.app into a drag-to-Install disk image named <edition>-<version>.dmg,
# verifies the image, computes SHA-256 and writes <edition>-<version>.dmg.sha256
# next to it. The app bundle is copied into a temporary staging directory and
# never modified, rebuilt or launched.
#
# The edition is detected from the bundle basename and CFBundleIdentifier
# under strict canonical agreement: ClotBasic.app must carry
# local.clot.menubar.basic, ClotPro.app must carry local.clot.menubar.pro, and
# any bundle carrying one of those identifiers takes that edition. Other names
# (including Clot.app) accept the standard identifiers. Clot Pro must carry an
# executable ClotProHelper and a launchd plist matching the canonical service
# contract; all other editions must not. A Clot Pro --notarize build also
# checks ClotProHelper for Developer ID, hardened runtime, a secure timestamp
# and the same signing TeamIdentifier as the app bundle, and rejects
# symlinked intermediate bundle directories.
#
# Without --sign/--notarize the script makes a local test image only: the
# ad-hoc preview app is not notarized and Gatekeeper blocks it on other Macs.
# --notarize requires the app (and its nested ClotLimit and ClotRegistration, if
# present) to be signed with a Developer ID Application identity, hardened
# runtime and a secure timestamp. See docs/release.md for the signing and
# notarization runbook.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)

APP= OUT= VERSION= SIGN_ID= NOTARIZE=0 PROFILE=clot-notary
WORK= NEW= SUM_NEW= STAGE= TMP_DMG= OUT_DMG= SUM_FILE=

# Print one string value from a plist only when the top-level object is a
# dict, the key maps to a genuine string (not a dict, list, bool, integer,
# real, bytes or date), and the value contains no control characters
# (including trailing newlines). Fails closed on any parse/type error.
plist_read_string() {
    _prs_plist=$1; _prs_key=$2
    python3 - "$_prs_plist" "$_prs_key" <<'PY'
import plistlib, sys

path, key = sys.argv[1], sys.argv[2]
try:
    with open(path, "rb") as fh:
        data = plistlib.load(fh)
except Exception:
    sys.exit(1)
if type(data) is not dict or key not in data:
    sys.exit(1)
val = data[key]
if type(val) is not str:
    sys.exit(1)
if any(ord(ch) < 0x20 or ord(ch) == 0x7f for ch in val):
    sys.exit(1)
sys.stdout.write(val)
PY
}

# Succeed only when the key exists as a genuine string exactly equal to the
# expected value.
plist_exact_string() {
    _pes_plist=$1; _pes_key=$2; _pes_want=$3
    _pes_val=$(plist_read_string "$_pes_plist" "$_pes_key") || return 1
    [ "$_pes_val" = "$_pes_want" ]
}

# Validate the canonical Clot Pro LaunchDaemon plist contract for one app
# bundle identifier. Returns 0 only for a regular plist whose top-level
# object and every container/scalar type match strictly.
validate_pro_helper_plist() {
    _vph_plist=$1; _vph_want=$2
    [ -f "$_vph_plist" ] && [ ! -L "$_vph_plist" ] || return 1
    plutil -lint "$_vph_plist" >/dev/null 2>&1 || return 1
    python3 - "$_vph_plist" "$_vph_want" <<'PY'
import plistlib, sys

path, want_id = sys.argv[1], sys.argv[2]
try:
    with open(path, "rb") as fh:
        data = plistlib.load(fh)
except Exception:
    sys.exit(1)
if type(data) is not dict:
    sys.exit(1)
label = data.get("Label")
if type(label) is not str or label != "local.clot.pro.helper":
    sys.exit(1)
program = data.get("BundleProgram")
if type(program) is not str or program != "Contents/MacOS/ClotProHelper":
    sys.exit(1)
services = data.get("MachServices")
if type(services) is not dict or list(services.keys()) != ["local.clot.pro.helper"]:
    sys.exit(1)
service = services["local.clot.pro.helper"]
if type(service) is not bool or service is not True:
    sys.exit(1)
assoc = data.get("AssociatedBundleIdentifiers")
if type(assoc) is not list or len(assoc) < 1:
    sys.exit(1)
for item in assoc:
    if type(item) is not str:
        sys.exit(1)
    if any(ord(ch) < 0x20 or ord(ch) == 0x7f for ch in item):
        sys.exit(1)
if want_id not in assoc:
    sys.exit(1)
PY
}

# Intermediate app-bundle directories must be real directories, not symlinks.
bundle_dirs_valid() {
    app=$1
    [ -d "$app" ] && [ ! -L "$app" ] || return 1
    [ -d "$app/Contents" ] && [ ! -L "$app/Contents" ] || return 1
    [ -d "$app/Contents/MacOS" ] && [ ! -L "$app/Contents/MacOS" ] || return 1
    if [ -e "$app/Contents/Library" ] || [ -L "$app/Contents/Library" ]; then
        [ -d "$app/Contents/Library" ] && [ ! -L "$app/Contents/Library" ] || return 1
    fi
    if [ -e "$app/Contents/Library/LaunchDaemons" ] || [ -L "$app/Contents/Library/LaunchDaemons" ]; then
        [ -d "$app/Contents/Library/LaunchDaemons" ] \
            && [ ! -L "$app/Contents/Library/LaunchDaemons" ] || return 1
    fi
    return 0
}

# Validate edition-specific contents already laid out inside an app bundle.
bundle_edition_contents_valid() {
    app=$1; edition=$2; want_id=$3
    helper="$app/Contents/MacOS/ClotProHelper"
    daemon="$app/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
    case $edition in
        pro)
            [ -d "$app/Contents/Library" ] && [ ! -L "$app/Contents/Library" ] || return 1
            [ -d "$app/Contents/Library/LaunchDaemons" ] \
                && [ ! -L "$app/Contents/Library/LaunchDaemons" ] || return 1
            [ -f "$helper" ] && [ ! -L "$helper" ] && [ -x "$helper" ] || return 1
            validate_pro_helper_plist "$daemon" "$want_id" || return 1
            ;;
        *)
            [ ! -e "$helper" ] && [ ! -L "$helper" ] || return 1
            [ ! -e "$daemon" ] && [ ! -L "$daemon" ] || return 1
            ;;
    esac
    return 0
}

team_identifier() {
    codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -n 1
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
warn() { printf 'warning: %s\n' "$*" >&2; }
usage() {
    cat >&2 <<EOF
usage: $0 [options]
  --app PATH             app bundle to package: Clot.app, ClotBasic.app or
                         ClotPro.app (default: build/Phase-10/Clot.app)
  --output DIR           output directory (default: dist)
  --version VERSION      version label for the file name (default: CFBundleShortVersionString)
  --sign IDENTITY        sign the DMG with a Developer ID Application identity
  --notarize             submit, staple and assess the DMG (requires --sign with a
                         Developer ID Application identity, a hardened-runtime +
                         timestamped app, and notary credentials)
  --keychain-profile N   notarytool keychain profile (default: clot-notary)
  --help                 show this help
EOF
    exit "${1:-2}"
}
signals() { trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM; }
cleanup() {
    s=$?; trap - EXIT HUP INT TERM
    [ -z "$NEW" ] || rm -f "$NEW" 2>/dev/null || true
    [ -z "$SUM_NEW" ] || rm -f "$SUM_NEW" 2>/dev/null || true
    [ -z "$WORK" ] || rm -rf "$WORK" 2>/dev/null || true
    exit "$s"
}
trap cleanup EXIT; signals

# A notarizable Mach-O must carry a Developer ID Application authority, the
# hardened runtime flag and a secure timestamp. Works for bundles and binaries.
require_developer_id() {
    label=$1; path=$2
    info=$(codesign -dv --verbose=4 "$path" 2>&1 || true)
    case $info in *"Signature=adhoc"*) die "$label is ad-hoc signed: $path" ;; esac
    case $info in *"Authority=Developer ID Application:"*) ;; *)
        die "$label is not signed with a Developer ID Application certificate: $path" ;;
    esac
    case $info in *"(runtime)"*) ;; *)
        die "$label is missing hardened runtime (sign with --options runtime): $path" ;;
    esac
    case $info in *"Timestamp="*) ;; *)
        die "$label is missing a secure timestamp (sign with --timestamp): $path" ;;
    esac
}

# An existing output may only be replaced if it is a Clot disk image for the
# target edition: attach it read-only without browsing and require the target
# app bundle (Clot.app, ClotBasic.app or ClotPro.app) with matching
# CFBundleIdentifier and edition contents, Applications -> /Applications, no
# symlinked intermediate directories, and no other entries (so user files are
# never discarded).
is_clot_image() {
    img=$1; want_app=$2; want_id=$3; want_edition=$4; mnt=
    mnt=$(mktemp -d "$WORK/existing.XXXXXX") || return 1
    if hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$img" >/dev/null 2>&1; then
        img_ok=1
        img_app="$mnt/$want_app"
        [ -d "$img_app" ] && [ ! -L "$img_app" ] || img_ok=0
        [ -d "$img_app/Contents" ] && [ ! -L "$img_app/Contents" ] || img_ok=0
        [ -d "$img_app/Contents/MacOS" ] && [ ! -L "$img_app/Contents/MacOS" ] || img_ok=0
        if [ "$img_ok" = 1 ]; then
            bundle_dirs_valid "$img_app" || img_ok=0
        fi
        if [ "$img_ok" = 1 ]; then
            [ -f "$img_app/Contents/Info.plist" ] && [ ! -L "$img_app/Contents/Info.plist" ] || img_ok=0
        fi
        if [ "$img_ok" = 1 ]; then
            [ -f "$img_app/Contents/MacOS/Clot" ] && [ ! -L "$img_app/Contents/MacOS/Clot" ] \
                && [ -x "$img_app/Contents/MacOS/Clot" ] || img_ok=0
        fi
        if [ "$img_ok" = 1 ]; then
            plist_exact_string "$img_app/Contents/Info.plist" CFBundleExecutable Clot || img_ok=0
            plist_exact_string "$img_app/Contents/Info.plist" CFBundleIdentifier "$want_id" || img_ok=0
            img_ver=$(plist_read_string "$img_app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null) || img_ok=0
            [ -n "${img_ver:-}" ] || img_ok=0
        fi
        if [ "$img_ok" = 1 ]; then
            bundle_edition_contents_valid "$img_app" "$want_edition" "$want_id" || img_ok=0
        fi
        [ -L "$mnt/Applications" ] && [ "$(readlink "$mnt/Applications")" = /Applications ] || img_ok=0
        img_count=0
        if [ "$img_ok" = 1 ]; then
            for img_entry in "$mnt"/* "$mnt"/.[!.]* "$mnt"/..?*; do
                [ -e "$img_entry" ] || [ -L "$img_entry" ] || continue
                img_name=${img_entry##*/}
                if [ "$img_name" = "$want_app" ] || [ "$img_name" = Applications ]; then
                    img_count=$((img_count + 1))
                else
                    img_ok=0
                fi
            done
            [ "$img_count" -eq 2 ] || img_ok=0
        fi
        hdiutil detach "$mnt" >/dev/null 2>&1 || hdiutil detach -force "$mnt" >/dev/null 2>&1 || true
        rmdir "$mnt" 2>/dev/null || true
        [ "$img_ok" = 1 ] && return 0
        return 1
    fi
    rmdir "$mnt" 2>/dev/null || true
    return 1
}

while [ $# -gt 0 ]; do
    case $1 in
        --app) [ $# -ge 2 ] && [ -n "$2" ] || usage; APP=$2; shift 2 ;;
        --output) [ $# -ge 2 ] && [ -n "$2" ] || usage; OUT=$2; shift 2 ;;
        --version) [ $# -ge 2 ] && [ -n "$2" ] || usage; VERSION=$2; shift 2 ;;
        --sign) [ $# -ge 2 ] && [ -n "$2" ] || usage; SIGN_ID=$2; shift 2 ;;
        --notarize) NOTARIZE=1; shift ;;
        --keychain-profile) [ $# -ge 2 ] && [ -n "$2" ] || usage; PROFILE=$2; shift 2 ;;
        -h|--help) usage 0 ;;
        *) printf 'error: unknown argument: %s\n' "$1" >&2; usage ;;
    esac
done

[ -n "$APP" ] || APP="$REPO/build/Phase-10/Clot.app"
[ -n "$OUT" ] || OUT="$REPO/dist"
case $OUT in /*) ;; *) OUT="$PWD/$OUT" ;; esac

for tool in hdiutil ditto shasum codesign plutil readlink stat python3; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found (run on macOS with Command Line Tools)"
done

t=${TMPDIR:-/tmp}
case $t in /*) t=${t%/} ;; *) t=/tmp ;; esac
[ -d "$t" ] || t=/tmp
WORK=$(mktemp -d "$t/clot-dmg.XXXXXX") || die "mktemp failed under $t"

# --- app bundle checks ------------------------------------------------------
case $APP in /*) ;; *) APP="$PWD/$APP" ;; esac
while [ "${APP%/}" != "$APP" ]; do APP=${APP%/}; done
case ${APP##*/} in *.app) ;; *) die "app path must name a .app bundle: $APP" ;; esac
[ -e "$APP" ] || die "app bundle not found: $APP (build it first, e.g. ./menubar/build.sh --popover)"
[ ! -L "$APP" ] || die "refusing symlink app bundle: $APP"
[ -d "$APP" ] || die "app bundle is not a directory: $APP"
[ ! -L "$APP/Contents" ] && [ -d "$APP/Contents" ] || die "not an app bundle: $APP"
[ ! -L "$APP/Contents/MacOS" ] && [ -d "$APP/Contents/MacOS" ] \
    || die "invalid Contents/MacOS directory (must be a real directory, not a symlink): $APP"
if [ -L "$APP/Contents/Library" ] || [ -e "$APP/Contents/Library" ]; then
    [ ! -L "$APP/Contents/Library" ] && [ -d "$APP/Contents/Library" ] \
        || die "invalid Contents/Library directory (must be a real directory, not a symlink): $APP"
fi
if [ -L "$APP/Contents/Library/LaunchDaemons" ] || [ -e "$APP/Contents/Library/LaunchDaemons" ]; then
    [ ! -L "$APP/Contents/Library/LaunchDaemons" ] && [ -d "$APP/Contents/Library/LaunchDaemons" ] \
        || die "invalid Contents/Library/LaunchDaemons directory (must be a real directory, not a symlink): $APP"
fi

PLIST="$APP/Contents/Info.plist"
[ -f "$PLIST" ] && [ ! -L "$PLIST" ] || die "missing Info.plist: $APP"
plutil -lint "$PLIST" >/dev/null 2>&1 || die "invalid Info.plist: $PLIST"
plist_exact_string "$PLIST" CFBundleExecutable Clot \
    || die "not a Clot bundle (CFBundleExecutable must be the string 'Clot'): $APP"
bundle_id=$(plist_read_string "$PLIST" CFBundleIdentifier) \
    || die "Info.plist has a missing or non-string CFBundleIdentifier: $APP"
case $bundle_id in ''|*[!A-Za-z0-9.-]*) die "unexpected CFBundleIdentifier: $bundle_id" ;; esac
[ -f "$APP/Contents/MacOS/Clot" ] && [ ! -L "$APP/Contents/MacOS/Clot" ] && [ -x "$APP/Contents/MacOS/Clot" ] \
    || die "missing or non-executable Contents/MacOS/Clot: $APP"

# --- edition detection ------------------------------------------------------
# The basename and CFBundleIdentifier must agree canonically. A named edition
# bundle with any other identifier fails closed; anything carrying a Basic or
# Pro identifier takes that edition regardless of its basename.
case ${APP##*/} in
    ClotBasic.app)
        [ "$bundle_id" = local.clot.menubar.basic ] \
            || die "conflicting edition markers: ClotBasic.app must have CFBundleIdentifier local.clot.menubar.basic, found '$bundle_id'"
        EDITION=basic
        ;;
    ClotPro.app)
        [ "$bundle_id" = local.clot.menubar.pro ] \
            || die "conflicting edition markers: ClotPro.app must have CFBundleIdentifier local.clot.menubar.pro, found '$bundle_id'"
        EDITION=pro
        ;;
    *)
        case $bundle_id in
            local.clot.menubar.basic) EDITION=basic ;;
            local.clot.menubar.pro) EDITION=pro ;;
            local.clot.menubar|local.clot.menubar.preview10) EDITION=standard ;;
            *) EDITION=standard ;;
        esac
        ;;
esac
case $EDITION in
    basic) APP_NAME=ClotBasic.app; DMG_BASE=ClotBasic; VOL_LABEL="Clot Basic" ;;
    pro) APP_NAME=ClotPro.app; DMG_BASE=ClotPro; VOL_LABEL="Clot Pro" ;;
    *) EDITION=standard; APP_NAME=Clot.app; DMG_BASE=Clot; VOL_LABEL=Clot ;;
esac

# Distribution papers must travel inside the bundle (GPL-3.0-only + OFL notice).
for f in LICENSE THIRD_PARTY_NOTICES.md Fonts/OFL.txt; do
    [ -f "$APP/Contents/Resources/$f" ] && [ ! -L "$APP/Contents/Resources/$f" ] \
        || die "bundle is missing Contents/Resources/$f; not ready to distribute: $APP"
done

plist_version=$(plist_read_string "$PLIST" CFBundleShortVersionString) \
    || die "Info.plist has a missing or non-string CFBundleShortVersionString: $APP"
[ -n "$plist_version" ] || die "Info.plist has an empty CFBundleShortVersionString: $APP"
if [ -z "$VERSION" ]; then
    VERSION=$plist_version
fi
case $VERSION in ''|*[!0-9A-Za-z._+-]*) die "version is not safe for a file name: $VERSION" ;; esac
bundle_build=$(plist_read_string "$PLIST" CFBundleVersion 2>/dev/null) || bundle_build='?'
DMG_NAME="$DMG_BASE-$VERSION.dmg"
VOL_NAME="$VOL_LABEL $VERSION"

# --- edition-specific bundle contents --------------------------------------
case $EDITION in
    pro)
        [ ! -L "$APP/Contents/Library" ] && [ -d "$APP/Contents/Library" ] \
            || die "Clot Pro bundle is missing Contents/Library directory: $APP"
        [ ! -L "$APP/Contents/Library/LaunchDaemons" ] && [ -d "$APP/Contents/Library/LaunchDaemons" ] \
            || die "Clot Pro bundle is missing Contents/Library/LaunchDaemons directory: $APP"
        helper="$APP/Contents/MacOS/ClotProHelper"
        [ -f "$helper" ] && [ ! -L "$helper" ] && [ -x "$helper" ] \
            || die "Clot Pro bundle is missing executable ClotProHelper: $APP"
        daemon="$APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
        [ -f "$daemon" ] && [ ! -L "$daemon" ] \
            || die "Clot Pro bundle is missing Contents/Library/LaunchDaemons/local.clot.pro.helper.plist: $APP"
        plutil -lint "$daemon" >/dev/null 2>&1 \
            || die "invalid local.clot.pro.helper.plist: $daemon"
        validate_pro_helper_plist "$daemon" "$bundle_id" \
            || die "local.clot.pro.helper.plist does not match the canonical helper contract: $daemon"
        ;;
    *)
        [ ! -e "$APP/Contents/MacOS/ClotProHelper" ] && [ ! -L "$APP/Contents/MacOS/ClotProHelper" ] \
            || die "bundle must not contain ClotProHelper: $APP"
        [ ! -e "$APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist" ] \
            && [ ! -L "$APP/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist" ] \
            || die "bundle must not contain local.clot.pro.helper.plist: $APP"
        ;;
esac

# --- signature state --------------------------------------------------------
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 \
    || die "app signature does not verify: $APP (rebuild or re-sign it first)"
sig_info=$(codesign -dv --verbose=4 "$APP" 2>&1 || true)
case $sig_info in
    *"Signature=adhoc"*)
        ADHOC=1
        authority="ad-hoc"
        ;;
    *)
        ADHOC=0
        authority=$(printf '%s\n' "$sig_info" | sed -n 's/^Authority=//p' | head -n 1)
        [ -n "$authority" ] || die "cannot determine the app signing authority: $APP"
        ;;
esac
case $bundle_id in
    local.clot.*) ;;
    *) warn "bundle identifier '$bundle_id' is not one of the local preview identifiers" ;;
esac

if [ -n "$SIGN_ID" ] && [ "$ADHOC" = 1 ]; then
    warn "the app is ad-hoc signed; signing the DMG does not make the app distributable"
fi
if [ "$NOTARIZE" = 1 ]; then
    [ -n "$SIGN_ID" ] || die "--notarize requires --sign <Developer ID Application identity>"
    case $SIGN_ID in
        "Developer ID Application:"*) ;;
        *) die "--notarize requires --sign \"Developer ID Application: <Name> (<TEAMID>)\"" ;;
    esac
    [ "$ADHOC" = 0 ] || die "--notarize requires a Developer ID signed app, not an ad-hoc build: $APP"
    require_developer_id "app bundle" "$APP"
    app_team=$(team_identifier "$APP")
    case $app_team in
        ''|'not set') die "app bundle is missing a signing TeamIdentifier: $APP" ;;
    esac
    if [ "$EDITION" = pro ]; then
        require_developer_id "ClotProHelper" "$APP/Contents/MacOS/ClotProHelper"
        helper_team=$(team_identifier "$APP/Contents/MacOS/ClotProHelper")
        case $helper_team in
            ''|'not set') die "ClotProHelper is missing a signing TeamIdentifier: $APP/Contents/MacOS/ClotProHelper" ;;
        esac
        [ "$app_team" = "$helper_team" ] \
            || die "ClotProHelper TeamIdentifier '$helper_team' does not match app bundle TeamIdentifier '$app_team': $APP/Contents/MacOS/ClotProHelper"
    fi
    if [ -e "$APP/Contents/MacOS/ClotLimit" ] || [ -L "$APP/Contents/MacOS/ClotLimit" ]; then
        [ -f "$APP/Contents/MacOS/ClotLimit" ] && [ ! -L "$APP/Contents/MacOS/ClotLimit" ] \
            || die "ClotLimit is not a regular executable file: $APP/Contents/MacOS/ClotLimit"
        require_developer_id "ClotLimit" "$APP/Contents/MacOS/ClotLimit"
    fi
    if [ -e "$APP/Contents/MacOS/ClotRegistration" ] || [ -L "$APP/Contents/MacOS/ClotRegistration" ]; then
        [ -f "$APP/Contents/MacOS/ClotRegistration" ] && [ ! -L "$APP/Contents/MacOS/ClotRegistration" ] \
            || die "ClotRegistration is not a regular executable file: $APP/Contents/MacOS/ClotRegistration"
        require_developer_id "ClotRegistration" "$APP/Contents/MacOS/ClotRegistration"
    fi
    xcrun --find notarytool >/dev/null 2>&1 || die "xcrun notarytool not found"
    xcrun --find stapler >/dev/null 2>&1 || die "xcrun stapler not found"
    command -v spctl >/dev/null 2>&1 || die "spctl not found"
fi

# --- output checks ----------------------------------------------------------
# Refuse an output directory that is the app bundle or inside it, comparing
# device:inode identities so symlinked parents and case-insensitive aliases are
# caught before anything is created.
app_id=$(stat -f '%d:%i' "$APP" 2>/dev/null) || die "cannot stat app bundle: $APP"
check_output_not_in_app() {
    p=$1
    [ -e "$p" ] || p=$(dirname -- "$p")
    while :; do
        p_id=$(stat -f '%d:%i' "$p" 2>/dev/null) && [ -n "$p_id" ] \
            || die "cannot stat output path '$p'; refusing output: $OUT"
        [ "$p_id" != "$app_id" ] \
            || die "refusing output directory inside the app bundle: $OUT"
        [ "$p" = / ] && break
        next=$(dirname -- "$p")
        [ "$next" = "$p" ] && break
        p=$next
    done
}

while [ "${OUT%/}" != "$OUT" ]; do OUT=${OUT%/}; done
[ -n "$OUT" ] || die "empty output directory"
[ ! -L "$OUT" ] || die "refusing symlink output directory: $OUT"
if [ -e "$OUT" ]; then
    [ -d "$OUT" ] || die "output path is not a directory: $OUT"
fi
out_parent=$(dirname "$OUT")
[ -d "$out_parent" ] || die "output parent directory does not exist: $out_parent"
out_parent=$(CDPATH= cd -P -- "$out_parent" && pwd -P) || die "cannot resolve output parent: $out_parent"
if [ -e "$OUT" ]; then
    OUT=$(CDPATH= cd -P -- "$OUT" && pwd -P) || die "cannot resolve output directory: $OUT"
else
    OUT="$out_parent/${OUT##*/}"
fi
check_output_not_in_app "$OUT"
mkdir -p "$OUT" || die "cannot create output directory: $OUT"
OUT=$(CDPATH= cd -P -- "$OUT" && pwd -P) || die "cannot resolve output directory"
[ ! -L "$OUT" ] || die "refusing symlink output directory: $OUT"
check_output_not_in_app "$OUT"
case $OUT in
    "$REPO"|"$REPO"/*)
        warn "output directory is inside the repository ($OUT); keep DMG artifacts out of commits (dist/ is git-ignored; never publish ad-hoc images)" ;;
esac

OUT_DMG="$OUT/$DMG_NAME"
SUM_FILE="$OUT_DMG.sha256"
[ ! -L "$OUT_DMG" ] || die "refusing symlink output: $OUT_DMG"
[ ! -L "$SUM_FILE" ] || die "refusing symlink checksum: $SUM_FILE"
if [ -e "$OUT_DMG" ]; then
    [ -f "$OUT_DMG" ] || die "refusing foreign output path: $OUT_DMG"
    hdiutil imageinfo "$OUT_DMG" >/dev/null 2>&1 || die "refusing existing file that is not a disk image: $OUT_DMG"
    is_clot_image "$OUT_DMG" "$APP_NAME" "$bundle_id" "$EDITION" \
        || die "refusing existing disk image that is not a Clot image for edition '$EDITION' (needs $APP_NAME, CFBundleIdentifier $bundle_id and Applications -> /Applications): $OUT_DMG"
fi
if [ -e "$SUM_FILE" ]; then
    [ -f "$SUM_FILE" ] || die "refusing foreign checksum path: $SUM_FILE"
    awk -v name="$DMG_NAME" '
        { lines++ }
        lines == 1 && $0 == $1 "  " name && length($1) == 64 && $1 ~ /^[0-9a-f]+$/ { ok = 1 }
        END { exit !(ok && lines == 1) }
    ' "$SUM_FILE" \
        || die "refusing existing file that is not the exact checksum record for $DMG_NAME: $SUM_FILE"
    if [ -e "$OUT_DMG" ]; then
        ( cd "$OUT" && shasum -a 256 -c "$DMG_NAME.sha256" >/dev/null 2>&1 ) \
            || die "refusing existing checksum that does not match $OUT_DMG: $SUM_FILE"
    fi
fi

# --- stage and build the image ---------------------------------------------
STAGE="$WORK/stage"
mkdir "$STAGE" || die "cannot create staging directory"
ditto "$APP" "$STAGE/$APP_NAME" || die "cannot copy app bundle into staging"
ln -s /Applications "$STAGE/Applications" || die "cannot create Applications symlink"
TMP_DMG="$WORK/$DMG_NAME"

hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE" -ov -format UDZO "$TMP_DMG" >/dev/null \
    || die "hdiutil create failed"
[ -f "$TMP_DMG" ] || die "hdiutil did not produce a disk image"
hdiutil verify "$TMP_DMG" >/dev/null 2>&1 || die "created disk image failed verification"

# --- optional DMG signing / notarization ------------------------------------
if [ -n "$SIGN_ID" ]; then
    codesign --force --sign "$SIGN_ID" --timestamp "$TMP_DMG" || die "DMG signing failed"
    codesign --verify --verbose=2 "$TMP_DMG" >/dev/null 2>&1 || die "DMG signature verification failed"
fi
if [ "$NOTARIZE" = 1 ]; then
    printf 'submitting %s to the Apple notary service (this can take a few minutes)...\n' "$DMG_NAME" >&2
    xcrun notarytool submit "$TMP_DMG" --keychain-profile "$PROFILE" --wait \
        || die "notarization failed; inspect the log with: xcrun notarytool log <submission-id> --keychain-profile $PROFILE"
    xcrun stapler staple "$TMP_DMG" || die "stapler staple failed"
    xcrun stapler validate "$TMP_DMG" || die "stapler validate failed"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$TMP_DMG" \
        || die "Gatekeeper assessment of the notarized DMG failed"
fi

# --- checksum and install into the output directory -------------------------
hash=$(shasum -a 256 "$TMP_DMG" | awk '{print $1}')
case $hash in ''|*[!0-9a-f]*) die "unexpected SHA-256 output" ;; esac
[ "${#hash}" -eq 64 ] || die "unexpected SHA-256 output"

NEW=$(mktemp "$OUT/.clot-dmg.XXXXXX") || die "mktemp failed in $OUT"
cp "$TMP_DMG" "$NEW" || die "cannot copy disk image into $OUT"
chmod 644 "$NEW"
SUM_NEW=$(mktemp "$OUT/.clot-sha.XXXXXX") || die "mktemp failed in $OUT"
printf '%s  %s\n' "$hash" "$DMG_NAME" > "$SUM_NEW" || die "cannot write checksum"
chmod 644 "$SUM_NEW"

mv -f "$NEW" "$OUT_DMG" || die "cannot install $OUT_DMG"
NEW=
mv -f "$SUM_NEW" "$SUM_FILE" || die "cannot install $SUM_FILE"
SUM_NEW=
( cd "$OUT" && shasum -a 256 -c "$DMG_NAME.sha256" >/dev/null 2>&1 ) \
    || die "checksum verification failed after copy: $OUT_DMG"

shquote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
bytes=$(wc -c < "$OUT_DMG" | tr -d ' ')
human=$(du -h "$OUT_DMG" | awk '{print $1}')
printf 'built: %s\n' "$OUT_DMG"
printf 'sha256: %s\n' "$hash"
printf 'size: %s bytes (%s)\n' "$bytes" "$human"
printf 'checksum: %s\n' "$SUM_FILE"
printf 'verify: (cd %s && shasum -a 256 -c %s)\n' "$(shquote "$OUT")" "$(shquote "$DMG_NAME.sha256")"
printf 'app: %s (%s, build %s, %s, %s)\n' "${APP##*/}" "$VERSION" "$bundle_build" "$bundle_id" "$authority"
printf 'edition: %s (%s)\n' "$EDITION" "$APP_NAME"

if [ "$ADHOC" = 1 ] || [ "$NOTARIZE" = 0 ]; then
    warn "local test image only: not notarized; Gatekeeper blocks ad-hoc or un-notarized apps on other Macs"
    warn "see docs/release.md for Developer ID signing, notarization and release steps"
fi
