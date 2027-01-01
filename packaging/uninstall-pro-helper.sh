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
HAS_DEST_ROOT=0

while [ $# -gt 0 ]; do
    case $1 in
        --remove-app)
            REMOVE_APP=1
            shift
            ;;
        --dest-root)
            [ $# -ge 2 ] || die "--dest-root requires a directory"
            HAS_DEST_ROOT=1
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

if [ "$HAS_DEST_ROOT" -eq 1 ]; then
    [ -n "$DEST_ROOT" ] || die "--dest-root cannot be empty"
    case $DEST_ROOT in
        *[!/]*)
            while [ "${DEST_ROOT%/}" != "$DEST_ROOT" ]; do
                DEST_ROOT=${DEST_ROOT%/}
            done
            ;;
        *)
            die "--dest-root must not be /; omit --dest-root to use the real root"
            ;;
    esac
fi

IS_REAL_ROOT=0
if [ "$HAS_DEST_ROOT" -eq 0 ]; then
    IS_REAL_ROOT=1
    APPS_DIR="/Applications"
    DAEMON_DIR="/Library/LaunchDaemons"
else
    APPS_DIR="$DEST_ROOT/Applications"
    DAEMON_DIR="$DEST_ROOT/Library/LaunchDaemons"
fi
DEST_APP="$APPS_DIR/ClotPro.app"
DAEMON_PLIST="$DAEMON_DIR/local.clot.pro.helper.plist"

command -v python3 >/dev/null 2>&1 || die "python3 is required to verify the app before removal"

if [ "$HAS_DEST_ROOT" -eq 1 ]; then
    if ! python3 - "$DEST_ROOT" <<'PY'
import os
import sys

dest_root = sys.argv[1]
if dest_root == "":
    raise SystemExit("--dest-root cannot be empty")
if not os.path.isabs(dest_root):
    raise SystemExit(f"--dest-root must be an absolute path: {dest_root!r}")

def canonical_system_prefix(path):
    for prefix, real in (("/tmp", "/private/tmp"), ("/var", "/private/var"), ("/etc", "/private/etc")):
        if path == prefix or path.startswith(prefix + "/"):
            return real + path[len(prefix):]
    return path

abspath = os.path.normpath(os.path.abspath(dest_root))
real = os.path.realpath(dest_root)
if real == "/":
    raise SystemExit(f"--dest-root must not resolve to /: {dest_root!r}")
if os.path.normpath(canonical_system_prefix(abspath)) != os.path.normpath(real):
    raise SystemExit(f"--dest-root must not contain symlinked path components: {dest_root!r}")
if os.path.lexists(dest_root):
    if os.path.islink(dest_root):
        raise SystemExit(f"--dest-root must not be a symlink: {dest_root!r}")
    if not os.path.isdir(dest_root):
        raise SystemExit(f"--dest-root must be a directory: {dest_root!r}")

real_root = real.rstrip("/")
rels = [
    "Applications",
    "Applications/ClotPro.app",
    "Library",
    "Library/LaunchDaemons",
    "Library/LaunchDaemons/local.clot.pro.helper.plist",
]
for rel in rels:
    cur = dest_root
    for comp in rel.split("/"):
        cur = os.path.join(cur, comp)
        if os.path.lexists(cur) and os.path.islink(cur):
            raise SystemExit(f"--dest-root contains a symlink at {cur!r}")
    resolved = os.path.realpath(os.path.join(dest_root, rel))
    if resolved != real_root and not resolved.startswith(real_root + "/"):
        raise SystemExit(f"path escapes --dest-root: {rel!r} -> {resolved!r}")
PY
    then
        die "refusing unsafe --dest-root: $DEST_ROOT"
    fi
fi

if [ "$HAS_DEST_ROOT" -eq 0 ]; then
    for p in /Applications /Library /Library/LaunchDaemons \
        /Applications/ClotPro.app /Library/LaunchDaemons/local.clot.pro.helper.plist; do
        if [ -L "$p" ]; then
            die "refusing symlinked path: $p"
        fi
    done
fi

if [ "$IS_REAL_ROOT" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    die "uninstalling the LaunchDaemon requires root: run with sudo $0"
fi

# Optional launchctl override is honored ONLY for offline staging roots.
# In real-root mode the system /bin/launchctl is always used.
LAUNCHCTL=""
if [ "$HAS_DEST_ROOT" -eq 0 ]; then
    LAUNCHCTL="/bin/launchctl"
elif [ -n "${CLOT_LAUNCHCTL_BIN:-}" ]; then
    case $CLOT_LAUNCHCTL_BIN in
        /*) ;;
        *) die "CLOT_LAUNCHCTL_BIN must be an absolute path: $CLOT_LAUNCHCTL_BIN" ;;
    esac
    if [ -L "$CLOT_LAUNCHCTL_BIN" ] || [ ! -f "$CLOT_LAUNCHCTL_BIN" ] || [ ! -x "$CLOT_LAUNCHCTL_BIN" ]; then
        die "CLOT_LAUNCHCTL_BIN must be an executable regular file: $CLOT_LAUNCHCTL_BIN"
    fi
    LAUNCHCTL=$CLOT_LAUNCHCTL_BIN
fi

WAS_LOADED=0

service_load_state() {
    # Returns 0 when loaded, 1 when explicitly absent, 2 on unexpected error.
    print_rc=0
    print_out=$("$LAUNCHCTL" print system/local.clot.pro.helper 2>&1) || print_rc=$?
    if [ "$print_rc" -eq 0 ]; then
        return 0
    fi
    case $print_out in
        *"Could not find service"*)
            return 1
            ;;
    esac
    if [ "$print_rc" -eq 113 ] || [ "$print_rc" -eq 3 ]; then
        return 1
    fi
    printf 'error: launchctl print failed unexpectedly for system/local.clot.pro.helper (exit %s): %s\n' \
        "$print_rc" "$print_out" >&2
    return 2
}

unload_helper_service() {
    WAS_LOADED=0
    [ -n "$LAUNCHCTL" ] || return 0
    state=0
    service_load_state || state=$?
    case $state in
        1)
            WAS_LOADED=0
            return 0
            ;;
        0)
            ;;
        *)
            printf 'error: cannot determine helper service state before unload; refusing to continue\n' >&2
            return 1
            ;;
    esac
    bootout_rc=0
    bootout_out=$("$LAUNCHCTL" bootout system/local.clot.pro.helper 2>&1) || bootout_rc=$?
    if [ "$bootout_rc" -ne 0 ]; then
        state=0
        service_load_state || state=$?
        if [ "$state" -ne 1 ]; then
            printf 'error: launchctl bootout failed for system/local.clot.pro.helper (exit %s): %s\n' \
                "$bootout_rc" "$bootout_out" >&2
            return 1
        fi
        WAS_LOADED=1
        return 0
    fi
    i=0
    while [ "$i" -lt 15 ]; do
        state=0
        service_load_state || state=$?
        case $state in
            1)
                WAS_LOADED=1
                return 0
                ;;
            2)
                printf 'error: cannot confirm helper service unloaded after bootout; refusing to continue\n' >&2
                return 1
                ;;
            0)
                ;;
            *)
                printf 'error: unexpected helper service state after bootout: %s\n' "$state" >&2
                return 1
                ;;
        esac
        sleep 0.2
        i=$((i + 1))
    done
    printf 'error: service system/local.clot.pro.helper is still loaded after bootout; refusing to continue\n' >&2
    return 1
}

verify_existing_bundle() {
    app=$1
    if [ -L "$app" ]; then
        die "refusing symlinked app bundle: $app"
    fi
    [ -e "$app" ] || return 0
    [ -d "$app" ] || die "refusing app path that is not a directory and not Clot Pro: $app"
    python3 - "$app" <<'PY' || die "refusing to remove app that is not Clot Pro (must be a real ClotPro.app bundle with valid Info.plist, Clot and ClotProHelper): $app"
import os
import plistlib
import stat
import sys

app = sys.argv[1]

def fail(msg):
    raise SystemExit(msg)

st = os.lstat(app)
if stat.S_ISLNK(st.st_mode):
    fail(f"app bundle is a symlink: {app}")
if not stat.S_ISDIR(st.st_mode):
    fail(f"app bundle is not a directory: {app}")

required = {
    "Contents": "dir",
    "Contents/MacOS": "dir",
    "Contents/Info.plist": "file",
    "Contents/MacOS/Clot": "file",
    "Contents/MacOS/ClotProHelper": "file",
}
for rel, kind in required.items():
    p = os.path.join(app, rel)
    try:
        st = os.lstat(p)
    except OSError as exc:
        fail(f"missing {rel}: {exc}")
    if stat.S_ISLNK(st.st_mode):
        fail(f"symlinked {rel}: {p}")
    if kind == "dir" and not stat.S_ISDIR(st.st_mode):
        fail(f"{rel} is not a directory: {p}")
    if kind == "file" and not stat.S_ISREG(st.st_mode):
        fail(f"{rel} is not a regular file: {p}")

try:
    with open(os.path.join(app, "Contents/Info.plist"), "rb") as handle:
        data = plistlib.load(handle)
except Exception as exc:
    fail(f"cannot read Info.plist: {exc}")

if type(data) is not dict:
    fail("Info.plist root must be a dictionary")
identifier = data.get("CFBundleIdentifier")
if type(identifier) is not str or identifier != "local.clot.menubar.pro":
    fail(f"unexpected CFBundleIdentifier: {identifier!r}")
executable = data.get("CFBundleExecutable")
if type(executable) is not str or executable != "Clot":
    fail(f"unexpected CFBundleExecutable: {executable!r}")
PY
}

verify_no_symlink_ancestors() {
    path=$1 label=$2
    python3 - "$path" <<'PY' || die "refusing $label with symlinked path components: $path"
import os
import sys

path = sys.argv[1]

def canonical_system_prefix(p):
    for prefix, real in (("/tmp", "/private/tmp"), ("/var", "/private/var"), ("/etc", "/private/etc")):
        if p == prefix or p.startswith(prefix + "/"):
            return real + p[len(prefix):]
    return p

abspath = os.path.normpath(os.path.abspath(path))
real = os.path.realpath(path)
if os.path.normpath(canonical_system_prefix(abspath)) != os.path.normpath(real):
    raise SystemExit(f"symlinked path component in {path!r}")
PY
}

validate_destination_paths() {
    if [ "$HAS_DEST_ROOT" -eq 1 ]; then
        if ! python3 - "$DEST_ROOT" <<'PY'
import os
import sys

dest_root = sys.argv[1]
if dest_root == "":
    raise SystemExit("--dest-root cannot be empty")
if not os.path.isabs(dest_root):
    raise SystemExit(f"--dest-root must be an absolute path: {dest_root!r}")

def canonical_system_prefix(path):
    for prefix, real in (("/tmp", "/private/tmp"), ("/var", "/private/var"), ("/etc", "/private/etc")):
        if path == prefix or path.startswith(prefix + "/"):
            return real + path[len(prefix):]
    return path

abspath = os.path.normpath(os.path.abspath(dest_root))
real = os.path.realpath(dest_root)
if real == "/":
    raise SystemExit(f"--dest-root must not resolve to /: {dest_root!r}")
if os.path.normpath(canonical_system_prefix(abspath)) != os.path.normpath(real):
    raise SystemExit(f"--dest-root must not contain symlinked path components: {dest_root!r}")
if os.path.lexists(dest_root):
    if os.path.islink(dest_root):
        raise SystemExit(f"--dest-root must not be a symlink: {dest_root!r}")
    if not os.path.isdir(dest_root):
        raise SystemExit(f"--dest-root must be a directory: {dest_root!r}")

real_root = real.rstrip("/")
rels = [
    "Applications",
    "Applications/ClotPro.app",
    "Library",
    "Library/LaunchDaemons",
    "Library/LaunchDaemons/local.clot.pro.helper.plist",
]
for rel in rels:
    cur = dest_root
    for comp in rel.split("/"):
        cur = os.path.join(cur, comp)
        if os.path.lexists(cur) and os.path.islink(cur):
            raise SystemExit(f"--dest-root contains a symlink at {cur!r}")
    resolved = os.path.realpath(os.path.join(dest_root, rel))
    if resolved != real_root and not resolved.startswith(real_root + "/"):
        raise SystemExit(f"path escapes --dest-root: {rel!r} -> {resolved!r}")
PY
        then
            die "refusing unsafe --dest-root: $DEST_ROOT"
        fi
    fi
    if [ "$HAS_DEST_ROOT" -eq 0 ]; then
        for p in /Applications /Library /Library/LaunchDaemons \
            /Applications/ClotPro.app /Library/LaunchDaemons/local.clot.pro.helper.plist; do
            if [ -L "$p" ]; then
                die "refusing symlinked path: $p"
            fi
        done
    fi
    if [ -L "$APPS_DIR" ]; then
        die "refusing symlinked Applications directory: $APPS_DIR"
    fi
    if [ -L "$DAEMON_DIR" ]; then
        die "refusing symlinked LaunchDaemons directory: $DAEMON_DIR"
    fi
    verify_no_symlink_ancestors "$APPS_DIR" "Applications"
    verify_no_symlink_ancestors "$DAEMON_DIR" "LaunchDaemons"
    if [ -L "$DAEMON_PLIST" ]; then
        die "refusing symlinked LaunchDaemon plist: $DAEMON_PLIST"
    fi
    if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
        die "refusing to remove non-regular LaunchDaemon plist: $DAEMON_PLIST"
    fi
    if [ -L "$DEST_APP" ]; then
        die "refusing symlinked app bundle: $DEST_APP"
    fi
}

# --- validate everything before mutating anything ---------------------------

validate_destination_paths
if [ -e "$DEST_APP" ]; then
    verify_existing_bundle "$DEST_APP"
fi

# --- unload and remove ------------------------------------------------------

if ! unload_helper_service; then
    die "refusing to remove files while the helper service cannot be unloaded"
fi

# Revalidate paths and the bundle immediately before mutation in case anything
# changed while unloading.
validate_destination_paths
if [ "$REMOVE_APP" -eq 1 ] && [ -e "$DEST_APP" ]; then
    verify_existing_bundle "$DEST_APP"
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
        verify_existing_bundle "$DEST_APP"
        [ ! -L "$DEST_APP" ] || die "refusing symlinked app bundle: $DEST_APP"
        rm -rf -- "$DEST_APP" || die "cannot remove app bundle: $DEST_APP"
        printf 'Removed %s\n' "$DEST_APP"
    else
        printf 'No app bundle found at %s\n' "$DEST_APP"
    fi
fi
