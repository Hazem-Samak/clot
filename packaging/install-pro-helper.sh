#!/bin/sh
# Install a locally built ad-hoc ClotPro.app and its root LaunchDaemon helper.
# Strictly validates the source bundle before copying anything. Use --dest-root
# for offline staging without root, chown or launchctl.
set -eu
umask 022

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: install-pro-helper.sh [--app <path>] [--dest-root <dir>] [--help]

Install a locally built ad-hoc ClotPro.app and its root LaunchDaemon helper.

Options:
  --app <path>        Path to source ClotPro.app (default: <repo>/build/ClotPro.app)
  --dest-root <dir>   Offline staging root; skips root check, chown and launchctl
  --help              Show this help and exit

The source app must be a valid signed ad-hoc Clot Pro bundle with an arm64
Clot executable and arm64 ClotProHelper executable.
EOF
}

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd -P)
APP="$REPO_ROOT/build/ClotPro.app"
DEST_ROOT=""

while [ $# -gt 0 ]; do
    case $1 in
        --app)
            [ $# -ge 2 ] || die "--app requires a path"
            APP=$2
            shift 2
            ;;
        --dest-root)
            [ $# -ge 2 ] || die "--dest-root requires a directory"
            DEST_ROOT=$2
            shift 2
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        --)
            shift
            [ $# -eq 0 ] || die "unexpected argument: $1"
            ;;
        *)
            die "unknown argument: $1 (use --help)"
            ;;
    esac
done

# Normalize the source app path and refuse trailing-slash trickery.
case $APP in
    *[!/]*) ;;
    *) die "invalid app path: $APP" ;;
esac
while [ "${APP%/}" != "$APP" ]; do
    APP=${APP%/}
done

# Normalize the staging root. An all-slash root must never silently become the
# real filesystem root with the root check skipped.
if [ -n "$DEST_ROOT" ]; then
    case $DEST_ROOT in
        *[!/]*) ;;
        *) die "--dest-root must not be /; omit --dest-root to install to the real root" ;;
    esac
    while [ "${DEST_ROOT%/}" != "$DEST_ROOT" ]; do
        DEST_ROOT=${DEST_ROOT%/}
    done
fi

IS_REAL_ROOT=0
if [ -z "$DEST_ROOT" ]; then
    IS_REAL_ROOT=1
    APPS_DIR="/Applications"
    DAEMON_DIR="/Library/LaunchDaemons"
else
    APPS_DIR="$DEST_ROOT/Applications"
    DAEMON_DIR="$DEST_ROOT/Library/LaunchDaemons"
fi
DEST_APP="$APPS_DIR/ClotPro.app"
DAEMON_PLIST="$DAEMON_DIR/local.clot.pro.helper.plist"

if [ "$IS_REAL_ROOT" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    die "installing the LaunchDaemon requires root: run with sudo $0"
fi

for tool in python3 plutil lipo file codesign; do
    command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done

# --- strict source validation (before any copy/install) --------------------

if [ -L "$APP" ]; then
    die "source app must not be a symlink: $APP"
fi
[ -d "$APP" ] || die "source app does not exist or is not a directory: $APP"

for rel in Contents Contents/MacOS Contents/Library Contents/Library/LaunchDaemons \
    Contents/MacOS/Clot Contents/MacOS/ClotProHelper Contents/Info.plist; do
    if [ -L "$APP/$rel" ]; then
        die "source app contains a symlink at $rel: $APP"
    fi
done

[ -d "$APP/Contents" ] || die "source app is missing Contents directory: $APP"
[ -d "$APP/Contents/MacOS" ] || die "source app is missing Contents/MacOS directory: $APP"
for rel in Contents/Library Contents/Library/LaunchDaemons; do
    if [ -e "$APP/$rel" ] && [ ! -d "$APP/$rel" ]; then
        die "source app path is not a directory: $rel"
    fi
done

INFO_PLIST="$APP/Contents/Info.plist"
[ -f "$INFO_PLIST" ] || die "source app is missing Info.plist: $APP"

python3 - "$INFO_PLIST" <<'PY' || die "invalid Info.plist: CFBundleIdentifier must be exactly local.clot.menubar.pro and CFBundleExecutable must be Clot"
import plistlib
import sys

try:
    with open(sys.argv[1], "rb") as handle:
        data = plistlib.load(handle)
except Exception as exc:
    raise SystemExit(f"cannot read Info.plist: {exc}")

if type(data) is not dict:
    raise SystemExit("Info.plist root must be a dictionary")
identifier = data.get("CFBundleIdentifier")
if type(identifier) is not str or identifier != "local.clot.menubar.pro":
    raise SystemExit(f"unexpected CFBundleIdentifier: {identifier!r}")
executable = data.get("CFBundleExecutable")
if type(executable) is not str or executable != "Clot":
    raise SystemExit(f"unexpected CFBundleExecutable: {executable!r}")
PY

verify_binary() {
    bin=$1 label=$2
    if [ ! -f "$bin" ] || [ ! -x "$bin" ]; then
        die "missing executable $label: $bin"
    fi
    archs=$(lipo -archs "$bin" 2>/dev/null) || die "cannot read $label architecture: $bin"
    case " $archs " in
        *" arm64 "*) ;;
        *) die "$label is not an arm64 binary (archs: $archs): $bin" ;;
    esac
    kind=$(file "$bin" 2>/dev/null) || die "cannot inspect $label binary type: $bin"
    case $kind in
        *Mach-O*) ;;
        *) die "$label is not a Mach-O binary: $bin" ;;
    esac
}

verify_binary "$APP/Contents/MacOS/Clot" "Clot"
verify_binary "$APP/Contents/MacOS/ClotProHelper" "ClotProHelper"

verify_identifier() {
    path=$1 want=$2 label=$3
    info=$(codesign -dv "$path" 2>&1) || die "cannot read $label signature identifier: $path"
    if ! printf '%s\n' "$info" | grep -Fqx "Identifier=$want"; then
        die "$label signature identifier must be $want: $path"
    fi
}

HELPER="$APP/Contents/MacOS/ClotProHelper"
codesign --verify --strict "$HELPER" >/dev/null 2>&1 \
    || die "codesign verification failed for ClotProHelper: $HELPER"
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 \
    || die "codesign verification failed for app bundle: $APP"
verify_identifier "$APP" "local.clot.menubar.pro" "app bundle"
verify_identifier "$HELPER" "local.clot.pro.helper" "ClotProHelper"

# --- destination validation -------------------------------------------------

if [ -n "$DEST_ROOT" ] && [ -e "$DEST_ROOT" ] && [ ! -d "$DEST_ROOT" ]; then
    die "--dest-root is not a directory: $DEST_ROOT"
fi
if [ -L "$APPS_DIR" ]; then
    die "refusing symlinked Applications directory: $APPS_DIR"
fi
if [ -L "$DAEMON_DIR" ]; then
    die "refusing symlinked LaunchDaemons directory: $DAEMON_DIR"
fi
if [ -L "$DEST_APP" ]; then
    die "refusing symlinked destination app: $DEST_APP"
fi
if [ -L "$DAEMON_PLIST" ]; then
    die "refusing symlinked destination plist: $DAEMON_PLIST"
fi
if [ -e "$DEST_APP" ] && [ ! -d "$DEST_APP" ]; then
    die "destination app path exists and is not a directory: $DEST_APP"
fi
if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
    die "destination plist path exists and is not a regular file: $DAEMON_PLIST"
fi

WORKDIR=""
TMP_PLIST=""
cleanup() {
    if [ -n "${TMP_PLIST:-}" ] && { [ -e "$TMP_PLIST" ] || [ -L "$TMP_PLIST" ]; }; then
        rm -f -- "$TMP_PLIST" 2>/dev/null || true
    fi
    if [ -n "${WORKDIR:-}" ] && [ -d "$WORKDIR" ]; then
        rm -rf -- "$WORKDIR" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$APPS_DIR" "$DAEMON_DIR" || die "cannot create installation directories"
if [ -L "$APPS_DIR" ]; then
    die "refusing symlinked Applications directory: $APPS_DIR"
fi
if [ -L "$DAEMON_DIR" ]; then
    die "refusing symlinked LaunchDaemons directory: $DAEMON_DIR"
fi

# --- stage and atomically swap the app bundle -------------------------------

WORKDIR=$(mktemp -d "$APPS_DIR/.ClotPro.app.install.XXXXXX") \
    || die "cannot create staging directory in $APPS_DIR"
cp -R "$APP" "$WORKDIR/ClotPro.app" || die "cannot copy source app to staging directory"
if [ "$IS_REAL_ROOT" -eq 1 ]; then
    chown -R root:wheel "$WORKDIR/ClotPro.app" \
        || die "cannot set root:wheel ownership on staged app"
fi
chmod -R a+rX,go-w "$WORKDIR/ClotPro.app" \
    || die "cannot set safe read-only permissions on staged app"

if [ -L "$DEST_APP" ]; then
    die "refusing symlinked destination app: $DEST_APP"
fi
if [ -e "$DEST_APP" ]; then
    mv "$DEST_APP" "$WORKDIR/previous" || die "cannot move existing app aside: $DEST_APP"
fi
if ! mv "$WORKDIR/ClotPro.app" "$DEST_APP"; then
    if [ -e "$WORKDIR/previous" ]; then
        mv "$WORKDIR/previous" "$DEST_APP" \
            || { WORKDIR=""; die "cannot restore previous app after failed install: $DEST_APP"; }
    fi
    die "cannot move staged app into place: $DEST_APP"
fi
rm -rf -- "$WORKDIR" || die "cannot remove staging directory: $WORKDIR"
WORKDIR=""

# --- write the LaunchDaemon plist -------------------------------------------

TMP_PLIST=$(mktemp "$DAEMON_DIR/.local.clot.pro.helper.plist.XXXXXX") \
    || die "cannot create temporary plist in $DAEMON_DIR"
cat > "$TMP_PLIST" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>local.clot.pro.helper</string>
	<key>ProgramArguments</key>
	<array>
		<string>/Applications/ClotPro.app/Contents/MacOS/ClotProHelper</string>
	</array>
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
EOF
plutil -lint "$TMP_PLIST" >/dev/null \
    || die "generated LaunchDaemon plist failed plutil -lint"
chmod 0644 "$TMP_PLIST" || die "cannot set plist permissions"
if [ "$IS_REAL_ROOT" -eq 1 ]; then
    chown root:wheel "$TMP_PLIST" || die "cannot set plist ownership"
fi
if [ -L "$DAEMON_PLIST" ]; then
    die "refusing symlinked destination plist: $DAEMON_PLIST"
fi
if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
    die "destination plist path exists and is not a regular file: $DAEMON_PLIST"
fi
mv -f "$TMP_PLIST" "$DAEMON_PLIST" || die "cannot install LaunchDaemon plist: $DAEMON_PLIST"
TMP_PLIST=""
plutil -lint "$DAEMON_PLIST" >/dev/null \
    || die "installed LaunchDaemon plist failed plutil -lint"

# --- load the LaunchDaemon when installing to the real root -----------------

if [ "$IS_REAL_ROOT" -eq 1 ]; then
    launchctl bootout system/local.clot.pro.helper 2>/dev/null || true
    launchctl bootstrap system "$DAEMON_PLIST" \
        || die "launchctl bootstrap failed for $DAEMON_PLIST"
fi

printf 'Installed ClotPro app: %s\n' "$DEST_APP"
printf 'Installed LaunchDaemon plist: %s\n' "$DAEMON_PLIST"
printf 'Launch /Applications/ClotPro.app (not build/ClotPro.app) so the helper verifies the matching app bundle.\n'
