#!/bin/sh
# Uninstall the local ClotPro helper LaunchDaemon and optionally the app.
# Refuses to follow symlinks and verifies a Clot Pro bundle before deleting it.
set -eu
umask 022

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: uninstall-pro-helper.sh [--remove-app] [--dest-root <dir>] [--help]

Unload and remove the local ClotPro helper LaunchDaemon.

Options:
  --remove-app        Also remove /Applications/ClotPro.app after verifying it
  --dest-root <dir>   Offline staging root; skips root check and launchctl
  --help              Show this help and exit
EOF
}

REMOVE_APP=0
DEST_ROOT=""

while [ $# -gt 0 ]; do
    case $1 in
        --remove-app)
            REMOVE_APP=1
            shift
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

if [ -n "$DEST_ROOT" ]; then
    case $DEST_ROOT in
        *[!/]*) ;;
        *) die "--dest-root must not be /; omit --dest-root to use the real root" ;;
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
    die "uninstalling the LaunchDaemon requires root: run with sudo $0"
fi

# --- validate everything before mutating anything ---------------------------

if [ -L "$APPS_DIR" ]; then
    die "refusing symlinked Applications directory: $APPS_DIR"
fi
if [ -L "$DAEMON_DIR" ]; then
    die "refusing symlinked LaunchDaemons directory: $DAEMON_DIR"
fi
if [ -L "$DAEMON_PLIST" ]; then
    die "refusing symlinked LaunchDaemon plist: $DAEMON_PLIST"
fi
if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
    die "refusing to remove non-regular LaunchDaemon plist: $DAEMON_PLIST"
fi

verify_removable_pro_app() {
    if [ -L "$DEST_APP" ]; then
        die "refusing symlinked app bundle: $DEST_APP"
    fi
    [ -e "$DEST_APP" ] || return 0
    [ -d "$DEST_APP" ] || die "refusing to remove path that is not an app bundle: $DEST_APP"
    if [ -L "$DEST_APP/Contents" ]; then
        die "refusing app with symlinked Contents directory: $DEST_APP"
    fi
    [ -d "$DEST_APP/Contents" ] || die "refusing to remove app without Contents directory: $DEST_APP"
    info_plist="$DEST_APP/Contents/Info.plist"
    if [ -L "$info_plist" ] || [ ! -f "$info_plist" ]; then
        die "refusing to remove app without a regular Info.plist: $DEST_APP"
    fi
    command -v python3 >/dev/null 2>&1 \
        || die "python3 is required to verify the app before removal"
    python3 - "$info_plist" <<'PY' || die "refusing to remove app that is not Clot Pro (CFBundleIdentifier must be local.clot.menubar.pro): $DEST_APP"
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
PY
}

if [ "$REMOVE_APP" -eq 1 ]; then
    verify_removable_pro_app
fi

# --- unload and remove ------------------------------------------------------

if [ "$IS_REAL_ROOT" -eq 1 ]; then
    launchctl bootout system/local.clot.pro.helper 2>/dev/null || true
fi

if [ -L "$DAEMON_PLIST" ]; then
    die "refusing symlinked LaunchDaemon plist: $DAEMON_PLIST"
fi
if [ -e "$DAEMON_PLIST" ]; then
    [ -f "$DAEMON_PLIST" ] \
        || die "refusing to remove non-regular LaunchDaemon plist: $DAEMON_PLIST"
    rm -f -- "$DAEMON_PLIST" || die "cannot remove LaunchDaemon plist: $DAEMON_PLIST"
    printf 'Removed %s\n' "$DAEMON_PLIST"
else
    printf 'No LaunchDaemon plist found at %s\n' "$DAEMON_PLIST"
fi

if [ "$REMOVE_APP" -eq 1 ]; then
    if [ -L "$DEST_APP" ]; then
        die "refusing symlinked app bundle: $DEST_APP"
    fi
    if [ -e "$DEST_APP" ]; then
        verify_removable_pro_app
        [ ! -L "$DEST_APP" ] || die "refusing symlinked app bundle: $DEST_APP"
        rm -rf -- "$DEST_APP" || die "cannot remove app bundle: $DEST_APP"
        printf 'Removed %s\n' "$DEST_APP"
    else
        printf 'No app bundle found at %s\n' "$DEST_APP"
    fi
fi
