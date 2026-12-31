#!/bin/sh
# Clot reviewed-source local build (macOS arm64).
#
#   packaging/build-local.sh [--popover|--basic|--pro] [--offline]
#   packaging/build-local.sh --doctor [--popover|--basic|--pro] [--offline]
#   packaging/build-local.sh --ci [--offline]
#
# Builds Clot from this checkout with the same menubar/build.sh used by the
# project. The default is the Clot Monitor; --popover, --basic and --pro are
# explicit opt-ins for Clot Preview, Clot Basic and Clot Pro. The result is a
# local ad-hoc bundle: it is verified, but never installed, launched,
# registered at login or published.
#
# Toolchain network access is confined to this script: if the pinned Blood compiler is not
# already installed, the official release archive is downloaded into a
# disposable temporary directory, its pinned SHA-256 is verified before
# extraction, and the directory is removed on exit. --offline forbids that
# download. The Clot app, CLI and previews themselves contain no network code.
# --doctor is a read-only setup check: it never builds, downloads, signs,
# launches, prompts or creates temporary files.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)

. "$SCRIPT_DIR/toolchain.conf"
BLOOD=$BLOOD_VERSION
BLOOD_ARCHIVE="blood-$BLOOD-macos-arm64.tar.gz"
BLOOD_URL="https://github.com/anomalyco/blood/releases/download/v$BLOOD/$BLOOD_ARCHIVE"

POPOVER=0 BASIC=0 PRO=0 OFFLINE=0 CI=0 DOCTOR=0
WORK= BLOOD_DIR=

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has_line() { printf '%s\n' "$1" | grep -Fx -- "$2" >/dev/null 2>&1; }
usage() {
    cat >&2 <<EOF
usage: $0 [--popover|--basic|--pro] [--offline]
       $0 --doctor [--popover|--basic|--pro] [--offline]
       $0 --ci [--offline]
  (default)     build the standard read-only app -> build/Clot.app
  --popover     build Clot Preview (explicit opt-in) -> build/Phase-10/Clot.app
  --basic       build Clot Basic (explicit opt-in) -> build/ClotBasic.app
  --pro         build Clot Pro (explicit opt-in) -> build/ClotPro.app
  --offline     never download Blood; require an installed Blood $BLOOD
  --doctor      read-only setup check; no build, download, install or temp files
  --ci          run the offline suite and all four local builds with one toolchain
  --help        show this help
EOF
    exit "${1:-2}"
}
signals() { trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM; }
cleanup() {
    s=$?; trap - EXIT HUP INT TERM
    [ -z "$WORK" ] || rm -rf -- "$WORK" 2>/dev/null || true
    exit "$s"
}

# --- Blood check and read-only --doctor ----------------------------
blood_ok() {
    [ -x "$1" ] || return 1
    v=$(BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 "$1" --version 2>/dev/null) || return 1
    case $v in
        "blood $BLOOD"|"blood $BLOOD "*) return 0 ;;
    esac
    return 1
}

# Bash can return a relative path here. Keep the compiler we checked first
# on PATH even after the build changes to its temporary staging directory.
find_installed_blood() {
    installed=$(command -v blood 2>/dev/null || true)
    case $installed in
        /*|'') ;;
        *) installed="$(pwd -P)/$installed" ;;
    esac
}

# Only print fixed labels. Tool output can include personal paths.
doc_ok() { printf 'ok: %s\n' "$*"; }
doc_fail() { FAILED=1; printf 'FAIL: %s\n' "$*"; }
doctor() {
    FAILED=0
    kernel=$(uname -s 2>/dev/null) || kernel=
    arch=$(uname -m 2>/dev/null) || arch=
    if [ "$kernel" = Darwin ]; then
        doc_ok "macOS"
    else
        doc_fail "macOS required - run on a Mac"
    fi
    if [ "$arch" = arm64 ]; then
        doc_ok "Apple silicon (arm64)"
    else
        doc_fail "Apple silicon required - use a native Terminal session without Rosetta"
    fi

    # sw_vers may report major, major.minor or major.minor.patch.
    ver=$(sw_vers -productVersion 2>/dev/null) || ver=
    case $ver in
        ''|.*|*.|*..*|*.*.*.*|*[!0-9.]*)
            doc_fail "Cannot read macOS version - check sw_vers" ;;
        *)
            if [ "${ver%%.*}" -ge "$MACOS_BUILD" ] 2>/dev/null; then
                doc_ok "macOS $MACOS_BUILD or later (app target $MACOS_TARGET)"
            else
                doc_fail "macOS $MACOS_BUILD or later required"
            fi ;;
    esac

    # Do not run a developer tool shim before checking the selected tools.
    if ! developer=$(xcode-select -p 2>/dev/null) || [ ! -d "$developer" ]; then
        doc_fail "Apple Command Line Tools missing - run: xcode-select --install"
    elif ! clang=$(xcrun --find clang 2>/dev/null) || [ ! -f "$clang" ] || [ ! -x "$clang" ]; then
        doc_fail "clang unavailable - check the selected Apple Command Line Tools"
    else
        doc_ok "Apple Command Line Tools and clang"
    fi
    missing=
    for tool in $BUILD_TOOLS; do
        command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
    done
    if [ -n "$missing" ]; then
        doc_fail "Missing build tools:$missing - check Command Line Tools and PATH"
    else
        doc_ok "Build tools"
    fi

    find_installed_blood
    if [ -n "$installed" ] && blood_ok "$installed"; then
        doc_ok "Blood $BLOOD installed (no download needed)"
    elif [ "$OFFLINE" = 1 ]; then
        doc_fail "Install Blood $BLOOD or rerun without --offline"
    elif command -v curl >/dev/null 2>&1; then
        printf 'note: The build will download a temporary copy of Blood %s and verify its SHA-256.\n' "$BLOOD"
    else
        doc_fail "Install curl for the temporary download or install Blood $BLOOD"
    fi

    if [ "$FAILED" = 1 ]; then
        printf 'doctor: blocked - fix the FAIL items above and retry.\n'
        exit 1
    fi
    next="./packaging/build-local.sh"
    [ "$POPOVER" = 0 ] || next="$next --popover"
    [ "$BASIC" = 0 ] || next="$next --basic"
    [ "$PRO" = 0 ] || next="$next --pro"
    [ "$OFFLINE" = 0 ] || next="$next --offline"
    printf 'doctor: ready\nnext: %s\n' "$next"
    exit 0
}

while [ $# -gt 0 ]; do
    case $1 in
        --popover) POPOVER=1; shift ;;
        --basic) BASIC=1; shift ;;
        --pro) PRO=1; shift ;;
        --offline) OFFLINE=1; shift ;;
        --doctor) DOCTOR=1; shift ;;
        --ci) CI=1; shift ;;
        -h|--help) usage 0 ;;
        *) printf 'error: unknown argument: %s\n' "$1" >&2; usage ;;
    esac
done
[ "$CI" = 0 ] || [ "$DOCTOR" = 0 ] || die "--ci and --doctor cannot be combined"
[ "$CI" = 0 ] || [ "$POPOVER" = 0 ] || die "--ci and --popover cannot be combined"
[ "$CI" = 0 ] || [ "$BASIC" = 0 ] || die "--ci and --basic cannot be combined"
[ "$CI" = 0 ] || [ "$PRO" = 0 ] || die "--ci and --pro cannot be combined"
[ "$POPOVER" = 0 ] || [ "$BASIC" = 0 ] || die "--popover and --basic cannot be combined"
[ "$POPOVER" = 0 ] || [ "$PRO" = 0 ] || die "--popover and --pro cannot be combined"
[ "$BASIC" = 0 ] || [ "$PRO" = 0 ] || die "--basic and --pro cannot be combined"
BUILD_TOOLS="codesign plutil nm lipo otool shasum tar mktemp cmp"
if [ "$CI" = 1 ] || [ "$POPOVER" = 1 ]; then
    BUILD_TOOLS="$BUILD_TOOLS iconutil sips"
fi
[ "$DOCTOR" = 0 ] || doctor
trap cleanup EXIT; signals

# --- platform and Command Line Tools ---------------------------------------
[ "$(uname -s)" = Darwin ] || die "macOS is required"
[ "$(uname -m)" = arm64 ] || die "Apple silicon (arm64) is required; current builds are arm64-only"
host=$(sw_vers -productVersion) || die "cannot read macOS version"
[ "${host%%.*}" -ge "$MACOS_BUILD" ] || die "macOS $MACOS_BUILD or later required to build Clot"
xcode-select -p >/dev/null 2>&1 || die "Apple Command Line Tools required (run: xcode-select --install)"
command -v xcrun >/dev/null 2>&1 && xcrun --find clang >/dev/null 2>&1 || die "Apple Command Line Tools (clang via xcrun) required"
for tool in $BUILD_TOOLS; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found (run on macOS with Command Line Tools)"
done

# Disposable working directory: holds any downloaded toolchain and receives the
# build script's temporary staging (via TMPDIR), so everything is removed on exit.
t=${TMPDIR:-/tmp}
case $t in /*) t=${t%/} ;; *) t=/tmp ;; esac
[ -d "$t" ] || t=/tmp
WORK=$(mktemp -d "$t/clot-local.XXXXXX") || die "mktemp failed under $t"
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$WORK/blood-cache}"

# --- Blood: reuse exact install, otherwise verified temp download ---
find_installed_blood
if [ -n "$installed" ] && blood_ok "$installed"; then
    BLOOD_EXE=$installed
    printf 'using installed Blood %s: %s\n' "$BLOOD" "$BLOOD_EXE"
else
    if [ "$OFFLINE" = 1 ]; then
        if [ -n "$installed" ]; then
            die "installed blood is not $BLOOD ($installed); --offline forbids downloading the pinned toolchain"
        fi
        die "Blood $BLOOD is not installed and --offline forbids downloading it"
    fi
    command -v curl >/dev/null 2>&1 || die "curl not found (needed once to download Blood $BLOOD)"
    printf 'downloading official Blood %s toolchain (build tooling only; Clot itself has no network code):\n  %s\n' "$BLOOD" "$BLOOD_URL" >&2
    curl -q -fsSL --connect-timeout 15 --max-time 300 --retry 2 --retry-delay 2 --retry-max-time 300 \
        --proto '=https' --proto-redir '=https' -o "$WORK/$BLOOD_ARCHIVE" "$BLOOD_URL" \
        || die "failed to download Blood $BLOOD"
    printf '%s  %s\n' "$BLOOD_SHA" "$BLOOD_ARCHIVE" | (cd "$WORK" && shasum -a 256 -c - >/dev/null) \
        || die "SHA-256 verification failed for $BLOOD_ARCHIVE; refusing to extract or use it"
    mkdir "$WORK/toolchain" || die "cannot create temporary toolchain directory"
    tar -xzf "$WORK/$BLOOD_ARCHIVE" -C "$WORK/toolchain" || die "cannot extract $BLOOD_ARCHIVE"
    exe=$(find "$WORK/toolchain" -type f -name blood -print -quit)
    [ -n "$exe" ] && [ -x "$exe" ] || die "downloaded Blood archive did not contain an executable blood"
    blood_ok "$exe" || die "downloaded blood is not version $BLOOD"
    BLOOD_EXE=$exe
fi
BLOOD_DIR=$(dirname -- "$BLOOD_EXE")
case $BLOOD_DIR in /*) ;; *) die "cannot resolve Blood directory: $BLOOD_DIR" ;; esac

# --- build and verify local ad-hoc bundles ---------------------------------
verify_signature() {
    info=$(codesign -dv --verbose=4 "$1" 2>&1) || die "$label: cannot read $2 signature"
    has_line "$info" "Signature=adhoc" || die "$label: expected $2 to be ad-hoc signed"
    case $info in *"Authority=Developer ID Application:"*) die "$label: unexpected Developer ID authority on $2" ;; esac
    has_line "$info" "Identifier=$3" || die "$label: unexpected $2 signature identifier"
}

# Check the linked deployment target independently of the plist. Scope the
# fields to one load command. SDK and linker versions vary by toolchain.
verify_build_version() {
    otool -l "$1" > "$WORK/load-commands" || die "$label: otool -l failed for $2"
    if ! LC_ALL=C awk -v target="$MACOS_TARGET" '
        $1 == "Load" && $2 == "command" { active = 0; next }
        $1 == "cmd" {
            active = ($2 == "LC_BUILD_VERSION")
            if (active) {
                commands++
                if (NF != 2) bad = 1
            }
            next
        }
        active && $1 == "platform" {
            platforms++
            if (NF != 2 || $2 !~ /^(1|MACOS|macos)$/) bad = 1
        }
        active && $1 == "minos" {
            minimums++
            # Force a string comparison, even for numeric-looking versions.
            if (NF != 2 || ("v" $2) != ("v" target)) bad = 1
        }
        END { exit (bad || commands != 1 || platforms != 1 || minimums != 1) }
    ' "$WORK/load-commands"; then
        die "$label: $2 requires one macOS LC_BUILD_VERSION with minos $MACOS_TARGET"
    fi
}

verify_bundle() {
    app=$1 label=$2 want_id=$3 want_version=$4 want_build=$5 expect_limit=$6 expect_registration=$7 expect_icon=$8 expect_helper=$9
    [ -d "$app" ] && [ ! -L "$app" ] || die "$label: bundle missing or symlinked: $app"
    plist="$app/Contents/Info.plist"
    exe="$app/Contents/MacOS/Clot"
    [ -f "$plist" ] && [ ! -L "$plist" ] || die "$label: missing Info.plist"
    [ -f "$exe" ] && [ ! -L "$exe" ] && [ -x "$exe" ] || die "$label: missing executable Clot"
    got_id=$(plutil -extract CFBundleIdentifier raw -o - "$plist" 2>/dev/null) || die "$label: missing CFBundleIdentifier"
    got_version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist" 2>/dev/null) || die "$label: missing CFBundleShortVersionString"
    got_build=$(plutil -extract CFBundleVersion raw -o - "$plist" 2>/dev/null) || die "$label: missing CFBundleVersion"
    got_exec=$(plutil -extract CFBundleExecutable raw -o - "$plist" 2>/dev/null) || die "$label: missing CFBundleExecutable"
    got_min=$(plutil -extract LSMinimumSystemVersion raw -expect string -o - "$plist" 2>/dev/null) \
        || die "$label: missing or non-string LSMinimumSystemVersion"
    [ "$got_exec" = Clot ] || die "$label: unexpected CFBundleExecutable: $got_exec"
    [ "$got_id" = "$want_id" ] || die "$label: bundle id is '$got_id' (want '$want_id')"
    [ "$got_version" = "$want_version" ] || die "$label: version is '$got_version' (want '$want_version')"
    [ "$got_build" = "$want_build" ] || die "$label: build is '$got_build' (want '$want_build')"
    [ "$got_min" = "$MACOS_TARGET" ] || die "$label: LSMinimumSystemVersion is '$got_min' (want string '$MACOS_TARGET')"
    archs=$(lipo -archs "$exe" 2>/dev/null) || die "$label: cannot read executable architecture"
    [ "$archs" = arm64 ] || die "$label: executable is not arm64-only ($archs)"
    verify_build_version "$exe" Clot
    codesign --verify --deep --strict "$app" >/dev/null 2>&1 || die "$label: strict codesign verification failed"
    verify_signature "$app" Clot "$want_id"

    limit="$app/Contents/MacOS/ClotLimit"
    if [ "$expect_limit" = 1 ]; then
        [ -f "$limit" ] && [ ! -L "$limit" ] && [ -x "$limit" ] || die "$label: missing executable ClotLimit"
        limit_archs=$(lipo -archs "$limit" 2>/dev/null) || die "$label: cannot read ClotLimit architecture"
        [ "$limit_archs" = arm64 ] || die "$label: ClotLimit is not arm64-only ($limit_archs)"
        verify_build_version "$limit" ClotLimit
        codesign --verify --strict "$limit" >/dev/null 2>&1 || die "$label: strict codesign verification failed for ClotLimit"
        verify_signature "$limit" ClotLimit "$want_id.limit"
    else
        [ ! -e "$limit" ] && [ ! -L "$limit" ] || die "$label: standard read-only bundle must not contain ClotLimit"
    fi

    registration="$app/Contents/MacOS/ClotRegistration"
    if [ "$expect_registration" = 1 ]; then
        [ -f "$registration" ] && [ ! -L "$registration" ] && [ -x "$registration" ] || die "$label: missing executable ClotRegistration"
        registration_archs=$(lipo -archs "$registration" 2>/dev/null) || die "$label: cannot read ClotRegistration architecture"
        [ "$registration_archs" = arm64 ] || die "$label: ClotRegistration is not arm64-only ($registration_archs)"
        verify_build_version "$registration" ClotRegistration
        codesign --verify --strict "$registration" >/dev/null 2>&1 || die "$label: strict codesign verification failed for ClotRegistration"
        verify_signature "$registration" ClotRegistration "$want_id.registration"
    else
        [ ! -e "$registration" ] && [ ! -L "$registration" ] || die "$label: bundle outside the popover preview must not contain ClotRegistration"
    fi

    helper="$app/Contents/MacOS/ClotProHelper"
    daemon="$app/Contents/Library/LaunchDaemons/local.clot.pro.helper.plist"
    if [ "$expect_helper" = 1 ]; then
        [ -f "$helper" ] && [ ! -L "$helper" ] && [ -x "$helper" ] || die "$label: missing executable ClotProHelper"
        helper_archs=$(lipo -archs "$helper" 2>/dev/null) || die "$label: cannot read ClotProHelper architecture"
        [ "$helper_archs" = arm64 ] || die "$label: ClotProHelper is not arm64-only ($helper_archs)"
        verify_build_version "$helper" ClotProHelper
        codesign --verify --strict "$helper" >/dev/null 2>&1 || die "$label: strict codesign verification failed for ClotProHelper"
        verify_signature "$helper" ClotProHelper local.clot.pro.helper
        [ -f "$daemon" ] && [ ! -L "$daemon" ] || die "$label: missing LaunchDaemons/local.clot.pro.helper.plist"
        plutil -lint "$daemon" >/dev/null 2>&1 || die "$label: invalid local.clot.pro.helper.plist"
    else
        [ ! -e "$helper" ] && [ ! -L "$helper" ] || die "$label: bundle must not contain ClotProHelper"
        [ ! -e "$daemon" ] && [ ! -L "$daemon" ] || die "$label: bundle must not contain local.clot.pro.helper.plist"
    fi

    if [ "$expect_icon" = 1 ]; then
        icon="$app/Contents/Resources/Clot.icns"
        [ -f "$icon" ] && [ ! -L "$icon" ] || die "$label: missing bundled Clot.icns"
        cmp -s "$REPO/assets/Clot.icns" "$icon" || die "$label: bundled Clot.icns differs from source"
        got_icon=$(plutil -extract CFBundleIconFile raw -o - "$plist" 2>/dev/null) || die "$label: missing CFBundleIconFile"
        [ "$got_icon" = Clot.icns ] || die "$label: CFBundleIconFile is '$got_icon' (want 'Clot.icns')"
    else
        icon="$app/Contents/Resources/Clot.icns"
        [ ! -e "$icon" ] && [ ! -L "$icon" ] || die "$label: unexpected bundled Clot.icns"
        if plutil -extract CFBundleIconFile raw -o - "$plist" >/dev/null 2>&1; then
            die "$label: unexpected CFBundleIconFile"
        fi
    fi

    for rel in LICENSE THIRD_PARTY_NOTICES.md Fonts/OFL.txt Fonts/OpenMono-Regular.ttf Fonts/OpenMono-SemiBold.ttf; do
        dest="$app/Contents/Resources/$rel"
        case $rel in
            LICENSE) src="$REPO/LICENSE" ;;
            THIRD_PARTY_NOTICES.md) src="$REPO/THIRD_PARTY_NOTICES.md" ;;
            Fonts/OFL.txt) src="$REPO/menubar/fonts/OFL.txt" ;;
            Fonts/OpenMono-Regular.ttf) src="$REPO/menubar/fonts/OpenMono-Regular.ttf" ;;
            Fonts/OpenMono-SemiBold.ttf) src="$REPO/menubar/fonts/OpenMono-SemiBold.ttf" ;;
        esac
        [ -f "$dest" ] && [ ! -L "$dest" ] || die "$label: missing bundled resource $rel"
        [ -f "$src" ] && [ ! -L "$src" ] || die "$label: missing source resource $rel"
        cmp -s "$src" "$dest" || die "$label: bundled resource differs from source: $rel"
    done
    printf 'verified local ad-hoc bundle: %s (%s %s/%s, arm64, limit=%s, registration=%s, icon=%s, helper=%s)\n' \
        "$app" "$got_id" "$got_version" "$got_build" "$expect_limit" "$expect_registration" "$expect_icon" "$expect_helper"
}

build_variant() {
    case $1 in
        standard)
            label="standard read-only app"; want_id=local.clot.menubar; want_version=0.4.0; want_build=4
            app="$REPO/build/Clot.app"; expect_limit=0; expect_registration=0; expect_icon=1; expect_helper=0 ;;
        popover)
            label="Clot Preview"; want_id=local.clot.menubar.preview10; want_version=0.14.0; want_build=175
            app="$REPO/build/Phase-10/Clot.app"; expect_limit=1; expect_registration=1; expect_icon=1; expect_helper=0 ;;
        basic)
            label="Clot Basic"; want_id=local.clot.menubar.basic; want_version=1.0.0; want_build=1
            app="$REPO/build/ClotBasic.app"; expect_limit=0; expect_registration=0; expect_icon=1; expect_helper=0 ;;
        pro)
            label="Clot Pro"; want_id=local.clot.menubar.pro; want_version=1.0.0; want_build=1
            app="$REPO/build/ClotPro.app"; expect_limit=0; expect_registration=0; expect_icon=1; expect_helper=1 ;;
        *) die "unknown build variant: $1" ;;
    esac
    shift
    printf '==> building %s\n' "$label"
    (cd "$REPO" && PATH="$BLOOD_DIR:$PATH" TMPDIR="$WORK" ./menubar/build.sh "$@") || die "$label build failed"
    verify_bundle "$app" "$label" "$want_id" "$want_version" "$want_build" "$expect_limit" "$expect_registration" "$expect_icon" "$expect_helper"
}

if [ "$CI" = 1 ]; then
    printf '==> running offline test suite\n'
    (cd "$REPO" && PATH="$BLOOD_DIR:$PATH" TMPDIR="$WORK" ./menubar/build.sh --test) || die "offline test suite failed"
    build_variant standard
    build_variant popover --popover
    build_variant basic --basic
    build_variant pro --pro
elif [ "$POPOVER" = 1 ]; then
    build_variant popover --popover
elif [ "$BASIC" = 1 ]; then
    build_variant basic --basic
elif [ "$PRO" = 1 ]; then
    build_variant pro --pro
else
    build_variant standard
fi

printf 'local ad-hoc build complete. It was not installed, launched, registered at login or published.\n'
