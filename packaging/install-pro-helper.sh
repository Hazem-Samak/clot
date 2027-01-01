#!/bin/sh
# Install a locally built ad-hoc ClotPro.app and its root LaunchDaemon helper.
# Strictly validates a private staged copy of the bundle before installing it.
# Use --dest-root for offline staging without root, chown or launchctl.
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
HAS_DEST_ROOT=0

while [ $# -gt 0 ]; do
    case $1 in
        --app)
            [ $# -ge 2 ] || die "--app requires a path"
            APP=$2
            shift 2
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

# Normalize the source app path and refuse trailing-slash trickery.
case $APP in
    *[!/]*) ;;
    *) die "invalid app path: $APP" ;;
esac
while [ "${APP%/}" != "$APP" ]; do
    APP=${APP%/}
done

# Normalize the staging root. An empty or all-slash root must never silently
# become the real filesystem root with the root check skipped.
if [ "$HAS_DEST_ROOT" -eq 1 ]; then
    [ -n "$DEST_ROOT" ] || die "--dest-root cannot be empty"
    case $DEST_ROOT in
        *[!/]*)
            while [ "${DEST_ROOT%/}" != "$DEST_ROOT" ]; do
                DEST_ROOT=${DEST_ROOT%/}
            done
            ;;
        *)
            die "--dest-root must not be /; omit --dest-root to install to the real root"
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

for tool in python3 plutil lipo file codesign; do
    command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done

# --- strict destination-root validation -------------------------------------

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
    # On macOS /tmp, /var and /etc are system symlinks to /private/...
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
    die "installing the LaunchDaemon requires root: run with sudo $0"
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

# --- quick source sanity checks (before any copy/install) -------------------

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

# --- validate an existing destination bundle before touching it -------------

verify_existing_bundle() {
    app=$1
    if [ -L "$app" ]; then
        die "refusing symlinked app bundle: $app"
    fi
    [ -e "$app" ] || return 0
    [ -d "$app" ] || die "refusing app path that is not a directory and not Clot Pro: $app"
    python3 - "$app" <<'PY' || die "refusing existing app that is not Clot Pro (must be a real ClotPro.app bundle with valid Info.plist, Clot and ClotProHelper): $app"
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
if [ -e "$DEST_APP" ]; then
    verify_existing_bundle "$DEST_APP"
fi
if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
    die "destination plist path exists and is not a regular file: $DAEMON_PLIST"
fi

# --- launchctl helpers ------------------------------------------------------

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
            WAS_LOADED=1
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
        return 0
    fi
    i=0
    while [ "$i" -lt 15 ]; do
        state=0
        service_load_state || state=$?
        case $state in
            1)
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

# --- staging and transactional install --------------------------------------

WORKDIR=""
TMP_PLIST=""
BACKUP_APP=""
BACKUP_PLIST=""
COMMITTED=0
DEST_APP_INSTALLED=0
DEST_PLIST_INSTALLED=0
WAS_LOADED=0

cleanup() {
    status=$?
    set +e
    rollback_failed=0
    plist_restore_ok=1
    if [ "${COMMITTED:-0}" -eq 0 ]; then
        if [ -n "${BACKUP_APP:-}" ] && { [ -e "$BACKUP_APP" ] || [ -L "$BACKUP_APP" ]; }; then
            if rm -rf -- "$DEST_APP" 2>/dev/null; then
                if ! mv "$BACKUP_APP" "$DEST_APP" 2>/dev/null; then
                    rollback_failed=1
                    printf 'warning: failed to restore previous app from %s to %s\n' "$BACKUP_APP" "$DEST_APP" >&2
                fi
            else
                rollback_failed=1
                printf 'warning: failed to remove partial app before restoring previous app: %s\n' "$DEST_APP" >&2
            fi
        elif [ "${DEST_APP_INSTALLED:-0}" -eq 1 ]; then
            rm -rf -- "$DEST_APP" 2>/dev/null || true
        fi
        if [ -n "${BACKUP_PLIST:-}" ] && { [ -e "$BACKUP_PLIST" ] || [ -L "$BACKUP_PLIST" ]; }; then
            if rm -f -- "$DAEMON_PLIST" 2>/dev/null; then
                if ! mv "$BACKUP_PLIST" "$DAEMON_PLIST" 2>/dev/null; then
                    rollback_failed=1
                    plist_restore_ok=0
                    printf 'warning: failed to restore previous LaunchDaemon plist from %s to %s\n' "$BACKUP_PLIST" "$DAEMON_PLIST" >&2
                fi
            else
                rollback_failed=1
                plist_restore_ok=0
                printf 'warning: failed to remove partial plist before restoring previous plist: %s\n' "$DAEMON_PLIST" >&2
            fi
        elif [ "${DEST_PLIST_INSTALLED:-0}" -eq 1 ]; then
            rm -f -- "$DAEMON_PLIST" 2>/dev/null || true
        fi
        if [ "${WAS_LOADED:-0}" -eq 1 ] && [ -n "${LAUNCHCTL:-}" ]; then
            if [ "$rollback_failed" -eq 0 ] && [ "$plist_restore_ok" -eq 1 ] \
                && [ -d "$DEST_APP" ] && [ ! -L "$DEST_APP" ] \
                && [ -f "$DAEMON_PLIST" ] && [ ! -L "$DAEMON_PLIST" ] \
                && ( validate_destination_paths && verify_existing_bundle "$DEST_APP" && plutil -lint "$DAEMON_PLIST" ) >/dev/null 2>&1; then
                rollback_bootstrap_rc=0
                rollback_bootstrap_out=$("$LAUNCHCTL" bootstrap system "$DAEMON_PLIST" 2>&1) || rollback_bootstrap_rc=$?
                if [ "$rollback_bootstrap_rc" -ne 0 ]; then
                    printf 'warning: rollback failed to restart previous helper service (exit %s): %s\n' \
                        "$rollback_bootstrap_rc" "$rollback_bootstrap_out" >&2
                fi
            else
                printf 'warning: rollback skipped restarting previous helper service because destination or restored bundle failed validation\n' >&2
            fi
        fi
    fi
    if [ -n "${TMP_PLIST:-}" ] && { [ -e "$TMP_PLIST" ] || [ -L "$TMP_PLIST" ]; }; then
        rm -f -- "$TMP_PLIST" 2>/dev/null || true
    fi
    if [ -n "${WORKDIR:-}" ] && [ -d "$WORKDIR" ]; then
        if [ "$rollback_failed" -eq 0 ]; then
            rm -rf -- "$WORKDIR" 2>/dev/null || true
        else
            printf 'warning: preserving staging directory for manual recovery: %s\n' "$WORKDIR" >&2
        fi
    fi
    exit "$status"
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

verify_install_dir() {
    path=$1 label=$2 require_root=$3
    if [ -L "$path" ] || [ ! -d "$path" ]; then
        die "refusing invalid $label directory: $path"
    fi
    verify_no_symlink_ancestors "$path" "$label"
    python3 - "$path" "$require_root" <<'PY' || die "refusing unsafe $label directory: $path"
import os
import stat
import sys

path = sys.argv[1]
require_root = sys.argv[2] == "1"
st = os.lstat(path)
if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
    raise SystemExit(f"not a real directory: {path!r}")
mode = stat.S_IMODE(st.st_mode)
if mode & 0o022:
    raise SystemExit(f"group/world writable: {path!r} ({oct(mode)})")
if require_root and st.st_uid != 0:
    raise SystemExit(f"not owned by root: {path!r} (uid={st.st_uid})")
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
    if [ -L "$APPS_DIR" ] || [ ! -d "$APPS_DIR" ]; then
        die "refusing invalid Applications directory: $APPS_DIR"
    fi
    if [ -L "$DAEMON_DIR" ]; then
        die "refusing symlinked LaunchDaemons directory: $DAEMON_DIR"
    fi
    verify_no_symlink_ancestors "$APPS_DIR" "Applications"
    verify_no_symlink_ancestors "$DAEMON_DIR" "LaunchDaemons"
    verify_install_dir "$DAEMON_DIR" "LaunchDaemons" "$IS_REAL_ROOT"
    if [ -L "$DEST_APP" ]; then
        die "refusing symlinked destination app: $DEST_APP"
    fi
    if [ -L "$DAEMON_PLIST" ]; then
        die "refusing symlinked destination plist: $DAEMON_PLIST"
    fi
    if [ -e "$DAEMON_PLIST" ] && [ ! -f "$DAEMON_PLIST" ]; then
        die "destination plist path exists and is not a regular file: $DAEMON_PLIST"
    fi
}

validate_destination_paths

WORKDIR=$(mktemp -d "$APPS_DIR/.ClotPro.app.install.XXXXXX") \
    || die "cannot create staging directory in $APPS_DIR"
chmod 0700 "$WORKDIR" || die "cannot restrict staging directory permissions: $WORKDIR"
STAGED_APP="$WORKDIR/ClotPro.app"
cp -RP "$APP" "$STAGED_APP" || die "cannot copy source app to staging directory"

# Reject symlinks and special files immediately after copy, before any
# recursive ownership/permission operation could follow them.
python3 - "$STAGED_APP" <<'PY' || die "staged app contains symlinks or special files: $STAGED_APP"
import os
import stat
import sys

root = sys.argv[1]

def _fail_walk(exc):
    raise exc

def check(path):
    st = os.lstat(path)
    mode = st.st_mode
    if stat.S_ISLNK(mode):
        raise SystemExit(f"staged app contains a symlink: {path}")
    if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        raise SystemExit(f"staged app contains a special file: {path}")

check(root)
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False, onerror=_fail_walk):
    for name in dirnames + filenames:
        check(os.path.join(dirpath, name))
PY

chmod -R -N "$STAGED_APP" || die "cannot strip ACLs from staged app: $STAGED_APP"
python3 - "$STAGED_APP" <<'PY' || die "staged app failed extended ACL verification: $STAGED_APP"
import ctypes
import errno
import os
import stat
import sys

root = sys.argv[1]
libsystem = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
libsystem.acl_get_link_np.argtypes = [ctypes.c_char_p, ctypes.c_int]
libsystem.acl_get_link_np.restype = ctypes.c_void_p
libsystem.acl_free.argtypes = [ctypes.c_void_p]
libsystem.acl_free.restype = ctypes.c_int
libsystem.acl_get_entry.argtypes = [
    ctypes.c_void_p,
    ctypes.c_int,
    ctypes.POINTER(ctypes.c_void_p),
]
libsystem.acl_get_entry.restype = ctypes.c_int

ACL_TYPE_EXTENDED = 0x00000100
ACL_FIRST_ENTRY = 0

def _fail_walk(exc):
    raise exc

def verify_no_acl(path):
    ctypes.set_errno(0)
    acl = libsystem.acl_get_link_np(os.fsencode(path), ACL_TYPE_EXTENDED)
    if not acl:
        err = ctypes.get_errno()
        if err not in (0, errno.ENOENT):
            raise SystemExit(
                f"acl_get_link_np failed on {path}: errno={err} ({os.strerror(err)})"
            )
        st = os.lstat(path)
        if stat.S_ISLNK(st.st_mode):
            raise SystemExit(f"staged app contains a symlink during ACL check: {path}")
        return
    try:
        entry = ctypes.c_void_p()
        has_entry = libsystem.acl_get_entry(acl, ACL_FIRST_ENTRY, ctypes.byref(entry)) == 0
    finally:
        libsystem.acl_free(acl)
    if has_entry:
        raise SystemExit(f"staged app entry has extended ACL entries: {path}")
    raise SystemExit(f"staged app entry has a non-NULL extended ACL: {path}")

verify_no_acl(root)
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False, onerror=_fail_walk):
    for name in dirnames + filenames:
        verify_no_acl(os.path.join(dirpath, name))
PY

if [ "$IS_REAL_ROOT" -eq 1 ]; then
    chown -R root:wheel "$STAGED_APP" \
        || die "cannot set root:wheel ownership on staged app"
fi
chmod -R a+rX,go-w,u-s,g-s "$STAGED_APP" \
    || die "cannot set safe read-only permissions on staged app"

# --- full validation of the final staged copy -------------------------------

python3 - "$STAGED_APP" "$IS_REAL_ROOT" <<'PY' || die "staged app failed permission/ownership audit: $STAGED_APP"
import os
import stat
import sys

root = sys.argv[1]
require_root_owned = sys.argv[2] == "1"

def _fail_walk(exc):
    raise exc

def check(path):
    st = os.lstat(path)
    mode = st.st_mode
    if stat.S_ISLNK(mode):
        raise SystemExit(f"staged app contains a symlink: {path}")
    if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        raise SystemExit(f"staged app contains a special file: {path}")
    if mode & 0o6000:
        raise SystemExit(f"staged app entry has setuid/setgid bits: {path}")
    if mode & 0o022:
        raise SystemExit(f"staged app entry is group/world writable: {path} ({oct(stat.S_IMODE(mode))})")
    if stat.S_ISDIR(mode) or (mode & 0o100):
        if (mode & 0o555) != 0o555:
            raise SystemExit(f"staged app dir/executable is not user-readable/executable: {path} ({oct(stat.S_IMODE(mode))})")
    else:
        if (mode & 0o444) != 0o444:
            raise SystemExit(f"staged app file is not user-readable: {path} ({oct(stat.S_IMODE(mode))})")
    if require_root_owned and (st.st_uid != 0 or st.st_gid != 0):
        raise SystemExit(f"staged app entry is not root:wheel: {path} (uid={st.st_uid}, gid={st.st_gid})")

check(root)
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False, onerror=_fail_walk):
    for name in dirnames + filenames:
        check(os.path.join(dirpath, name))
PY

STAGED_PLIST="$STAGED_APP/Contents/Info.plist"
python3 - "$STAGED_PLIST" <<'PY' || die "invalid staged Info.plist: CFBundleIdentifier must be exactly local.clot.menubar.pro and CFBundleExecutable must be Clot"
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

verify_binary "$STAGED_APP/Contents/MacOS/Clot" "Clot"
verify_binary "$STAGED_APP/Contents/MacOS/ClotProHelper" "ClotProHelper"

verify_identifier() {
    path=$1 want=$2 label=$3
    info=$(codesign -dv "$path" 2>&1) || die "cannot read $label signature identifier: $path"
    if ! printf '%s\n' "$info" | grep -Fqx "Identifier=$want"; then
        die "$label signature identifier must be $want: $path"
    fi
}

STAGED_HELPER="$STAGED_APP/Contents/MacOS/ClotProHelper"
codesign --verify --strict "$STAGED_HELPER" >/dev/null 2>&1 \
    || die "codesign verification failed for ClotProHelper: $STAGED_HELPER"
codesign --verify --deep --strict "$STAGED_APP" >/dev/null 2>&1 \
    || die "codesign verification failed for app bundle: $STAGED_APP"
verify_identifier "$STAGED_APP" "local.clot.menubar.pro" "app bundle"
verify_identifier "$STAGED_HELPER" "local.clot.pro.helper" "ClotProHelper"

# --- unload existing service, then swap bundle and plist transactionally -----

if ! unload_helper_service; then
    die "refusing to install while the helper service cannot be unloaded"
fi

# Revalidate the destination immediately before any mutation, in case it
# changed while staging or unloading.
validate_destination_paths
if [ -e "$DEST_APP" ]; then
    verify_existing_bundle "$DEST_APP"
fi

BACKUP_APP="$WORKDIR/backup-app"
BACKUP_PLIST="$WORKDIR/backup-plist"

if [ -e "$DEST_APP" ]; then
    mv "$DEST_APP" "$BACKUP_APP" || die "cannot move existing app aside: $DEST_APP"
fi
if [ -e "$DAEMON_PLIST" ]; then
    mv "$DAEMON_PLIST" "$BACKUP_PLIST" || die "cannot move existing LaunchDaemon plist aside: $DAEMON_PLIST"
fi

if [ -L "$DEST_APP" ]; then
    die "refusing symlinked destination app: $DEST_APP"
fi
mv "$STAGED_APP" "$DEST_APP" || die "cannot move staged app into place: $DEST_APP"
DEST_APP_INSTALLED=1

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
DEST_PLIST_INSTALLED=1
plutil -lint "$DAEMON_PLIST" >/dev/null \
    || die "installed LaunchDaemon plist failed plutil -lint"

if [ -n "$LAUNCHCTL" ]; then
    bootstrap_rc=0
    bootstrap_out=$("$LAUNCHCTL" bootstrap system "$DAEMON_PLIST" 2>&1) || bootstrap_rc=$?
    if [ "$bootstrap_rc" -ne 0 ]; then
        printf 'error: launchctl bootstrap failed for %s (exit %s): %s\n' \
            "$DAEMON_PLIST" "$bootstrap_rc" "$bootstrap_out" >&2
        die "launchctl bootstrap failed for $DAEMON_PLIST"
    fi
fi

COMMITTED=1

printf 'Installed ClotPro app: %s\n' "$DEST_APP"
printf 'Installed LaunchDaemon plist: %s\n' "$DAEMON_PLIST"
printf 'Launch /Applications/ClotPro.app (not build/ClotPro.app) so the helper verifies the matching app bundle.\n'
