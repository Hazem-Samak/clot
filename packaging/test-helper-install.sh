#!/bin/sh
# Offline tests for install-pro-helper.sh and uninstall-pro-helper.sh.
# Uses only temporary staging roots and signed ad-hoc fixture bundles; never
# touches /Applications, /Library, sudo or the network.
set -eu
umask 022

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
REPO=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd -P)
INSTALL="$REPO/packaging/install-pro-helper.sh"
UNINSTALL="$REPO/packaging/uninstall-pro-helper.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/clot-helper-install-test.XXXXXX")
cleanup() { rm -rf -- "$WORK" 2>/dev/null || true; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok: %s\n' "$*"; }

for tool in cc codesign plutil python3 lipo file; do
    command -v "$tool" >/dev/null 2>&1 || fail "required tool not found: $tool"
done

[ -x "$INSTALL" ] || fail "install-pro-helper.sh is not executable"
[ -x "$UNINSTALL" ] || fail "uninstall-pro-helper.sh is not executable"
sh -n "$INSTALL" || fail "install-pro-helper.sh syntax"
sh -n "$UNINSTALL" || fail "uninstall-pro-helper.sh syntax"
"$INSTALL" --help >"$WORK/install-help.log" 2>&1 || fail "install --help should exit 0"
"$UNINSTALL" --help >"$WORK/uninstall-help.log" 2>&1 || fail "uninstall --help should exit 0"
grep -q -- '--app' "$WORK/install-help.log" || fail "install --help should document --app"
grep -q -- '--dest-root' "$WORK/install-help.log" || fail "install --help should document --dest-root"
grep -q -- '--remove-app' "$WORK/uninstall-help.log" || fail "uninstall --help should document --remove-app"
grep -q -- '--dest-root' "$WORK/uninstall-help.log" || fail "uninstall --help should document --dest-root"
pass "scripts are executable, syntactically valid and document flags"

mkdir -p "$WORK/build" "$WORK/fixtures"
cat > "$WORK/build/stub.c" <<'EOF'
int main(void) { return 0; }
EOF
cc -arch arm64 -o "$WORK/build/Clot" "$WORK/build/stub.c"
cc -arch arm64 -o "$WORK/build/ClotProHelper" "$WORK/build/stub.c"
[ -x "$WORK/build/Clot" ] && [ -x "$WORK/build/ClotProHelper" ] \
    || fail "could not build arm64 fixture stubs"

write_info_plist() {
    plist=$1 identifier=$2 executable=$3
    cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>$identifier</string>
	<key>CFBundleExecutable</key>
	<string>$executable</string>
</dict>
</plist>
EOF
}

make_signed_app() {
    app=$1 identifier=$2 include_helper=$3
    rm -rf -- "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Library/LaunchDaemons"
    cp "$WORK/build/Clot" "$app/Contents/MacOS/Clot"
    if [ "$include_helper" = 1 ]; then
        cp "$WORK/build/ClotProHelper" "$app/Contents/MacOS/ClotProHelper"
        codesign --force --sign - -i local.clot.pro.helper \
            "$app/Contents/MacOS/ClotProHelper" >/dev/null 2>&1 \
            || fail "fixture helper signing failed"
    fi
    write_info_plist "$app/Contents/Info.plist" "$identifier" Clot
    codesign --force --sign - -i "$identifier" "$app" >/dev/null 2>&1 \
        || fail "fixture app signing failed for $identifier"
}

VALID_APP="$WORK/fixtures/ClotPro.app"
make_signed_app "$VALID_APP" local.clot.menubar.pro 1
BASIC_APP="$WORK/fixtures/ClotBasic.app"
make_signed_app "$BASIC_APP" local.clot.menubar.basic 1
MISSING_HELPER_APP="$WORK/fixtures/ClotProMissingHelper.app"
make_signed_app "$MISSING_HELPER_APP" local.clot.menubar.pro 0

expect_install_fail() {
    desc=$1 pattern=$2
    shift 2
    log="$WORK/install-fail.log"
    if "$INSTALL" "$@" >"$log" 2>&1; then
        fail "$desc: install unexpectedly succeeded"
    fi
    if [ -n "$pattern" ] && ! grep -q -- "$pattern" "$log"; then
        cat "$log" >&2
        fail "$desc: error did not mention '$pattern'"
    fi
    pass "$desc"
}

# 1. Valid ad-hoc ClotPro.app installs cleanly into a staged root (even when
# the source bundle directory has restrictive 0700 permissions like mktemp -d).
chmod 0700 "$VALID_APP"
ROOT="$WORK/root-valid"
mkdir -p "$ROOT"
"$INSTALL" --app "$VALID_APP" --dest-root "$ROOT" >"$WORK/install.log" 2>&1 \
    || { cat "$WORK/install.log" >&2; fail "valid ad-hoc ClotPro.app install failed"; }
grep -q 'Launch /Applications/ClotPro.app (not build/ClotPro.app) so the helper verifies the matching app bundle.' "$WORK/install.log" \
    || fail "install did not print the canonical launch next step"
INSTALLED="$ROOT/Applications/ClotPro.app"
[ -d "$INSTALLED" ] && [ ! -L "$INSTALLED" ] || fail "installed app missing or symlinked"
[ -x "$INSTALLED/Contents/MacOS/Clot" ] || fail "installed Clot executable missing"
[ -x "$INSTALLED/Contents/MacOS/ClotProHelper" ] || fail "installed ClotProHelper missing"
cmp -s "$VALID_APP/Contents/MacOS/Clot" "$INSTALLED/Contents/MacOS/Clot" \
    || fail "installed Clot executable differs from source"
cmp -s "$VALID_APP/Contents/MacOS/ClotProHelper" "$INSTALLED/Contents/MacOS/ClotProHelper" \
    || fail "installed ClotProHelper differs from source"
python3 - "$INSTALLED" <<'PY' || fail "installed app permissions are unsafe or unreadable by users"
import os
import stat
import sys

for dirpath, dirnames, filenames in os.walk(sys.argv[1]):
    for name in [dirpath] + [os.path.join(dirpath, n) for n in dirnames + filenames]:
        mode = os.lstat(name).st_mode
        if stat.S_ISLNK(mode):
            continue
        if mode & 0o022:
            raise SystemExit(f"group/world writable: {name} ({oct(stat.S_IMODE(mode))})")
        if stat.S_ISDIR(mode) or (mode & 0o100):
            if (mode & 0o555) != 0o555:
                raise SystemExit(f"dir/exec not user-readable/executable: {name} ({oct(stat.S_IMODE(mode))})")
        elif (mode & 0o444) != 0o444:
            raise SystemExit(f"file not user-readable: {name} ({oct(stat.S_IMODE(mode))})")
PY
for leftover in "$ROOT/Applications"/.ClotPro.app.*; do
    if [ -e "$leftover" ] || [ -L "$leftover" ]; then
        fail "staging leftover was not cleaned up: $leftover"
    fi
done
PLIST="$ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
[ -f "$PLIST" ] && [ ! -L "$PLIST" ] || fail "LaunchDaemon plist missing or symlinked"
plutil -lint "$PLIST" >/dev/null 2>&1 || fail "installed plist failed plutil -lint"
python3 - "$PLIST" <<'PY' || fail "installed plist contents or permissions invalid"
import os
import plistlib
import stat
import sys

path = sys.argv[1]
mode = stat.S_IMODE(os.lstat(path).st_mode)
if mode != 0o644:
    raise SystemExit(f"plist mode is {oct(mode)}, want 0644")
with open(path, "rb") as handle:
    data = plistlib.load(handle)
expected_keys = {
    "Label",
    "ProgramArguments",
    "MachServices",
    "AssociatedBundleIdentifiers",
}
if type(data) is not dict or set(data.keys()) != expected_keys:
    raise SystemExit(f"unexpected plist keys: {sorted(data.keys()) if isinstance(data, dict) else data!r}")
if type(data["Label"]) is not str or data["Label"] != "local.clot.pro.helper":
    raise SystemExit(f"unexpected Label: {data['Label']!r}")
program = data["ProgramArguments"]
if type(program) is not list or program != ["/Applications/ClotPro.app/Contents/MacOS/ClotProHelper"]:
    raise SystemExit(f"unexpected ProgramArguments: {program!r}")
services = data["MachServices"]
if type(services) is not dict or list(services.keys()) != ["local.clot.pro.helper"]:
    raise SystemExit(f"unexpected MachServices: {services!r}")
if services["local.clot.pro.helper"] is not True:
    raise SystemExit(f"MachServices value must be true: {services!r}")
associated = data["AssociatedBundleIdentifiers"]
if type(associated) is not list or associated != ["local.clot.menubar.pro"]:
    raise SystemExit(f"unexpected AssociatedBundleIdentifiers: {associated!r}")
PY
pass "valid ad-hoc ClotPro.app installs into staged root with safe app and plist"

# 2. Reject ClotBasic.app (wrong bundle identifier).
expect_install_fail "rejects ClotBasic.app" "CFBundleIdentifier" \
    --app "$BASIC_APP" --dest-root "$WORK/root-basic"
[ ! -e "$WORK/root-basic" ] || fail "rejected ClotBasic.app should not create destination directories"

# 3. Reject missing ClotProHelper.
expect_install_fail "rejects missing ClotProHelper" "ClotProHelper" \
    --app "$MISSING_HELPER_APP" --dest-root "$WORK/root-missing"
[ ! -e "$WORK/root-missing" ] || fail "rejected missing helper should not create destination directories"

# 4. Reject symlinked source app or symlinked Contents/MacOS.
SYMLINK_APP="$WORK/fixtures/ClotProLink.app"
ln -s "$VALID_APP" "$SYMLINK_APP"
expect_install_fail "rejects symlinked source app" "symlink" \
    --app "$SYMLINK_APP" --dest-root "$WORK/root-symlink-source"

SYMLINK_MACOS_APP="$WORK/fixtures/ClotProSymlinkMacOS.app"
cp -R "$VALID_APP" "$SYMLINK_MACOS_APP"
mv "$SYMLINK_MACOS_APP/Contents/MacOS" "$SYMLINK_MACOS_APP/Contents/MacOS.real"
ln -s MacOS.real "$SYMLINK_MACOS_APP/Contents/MacOS"
expect_install_fail "rejects symlinked Contents/MacOS" "symlink" \
    --app "$SYMLINK_MACOS_APP" --dest-root "$WORK/root-symlink-macos"

# 5. Reject tampered or unsigned ClotProHelper.
TAMPERED_APP="$WORK/fixtures/ClotProTampered.app"
cp -R "$VALID_APP" "$TAMPERED_APP"
printf 'tampered\n' >> "$TAMPERED_APP/Contents/MacOS/ClotProHelper"
expect_install_fail "rejects tampered ClotProHelper" "ClotProHelper" \
    --app "$TAMPERED_APP" --dest-root "$WORK/root-tampered"

UNSIGNED_APP="$WORK/fixtures/ClotProUnsignedHelper.app"
cp -R "$VALID_APP" "$UNSIGNED_APP"
codesign --remove-signature "$UNSIGNED_APP/Contents/MacOS/ClotProHelper" >/dev/null 2>&1 \
    || fail "could not remove fixture helper signature"
expect_install_fail "rejects unsigned ClotProHelper" "ClotProHelper" \
    --app "$UNSIGNED_APP" --dest-root "$WORK/root-unsigned"

# 6. Reject symlinked destination app or symlinked destination plist.
SYMLINK_DEST_APP_ROOT="$WORK/root-symlink-dest-app"
mkdir -p "$SYMLINK_DEST_APP_ROOT/Applications" "$WORK/symlink-app-target"
ln -s "$WORK/symlink-app-target" "$SYMLINK_DEST_APP_ROOT/Applications/ClotPro.app"
expect_install_fail "rejects symlinked destination app" "symlink" \
    --app "$VALID_APP" --dest-root "$SYMLINK_DEST_APP_ROOT"
[ -L "$SYMLINK_DEST_APP_ROOT/Applications/ClotPro.app" ] \
    || fail "symlinked destination app was replaced"
[ -z "$(ls -A "$WORK/symlink-app-target")" ] \
    || fail "symlinked destination app target was modified"
[ ! -e "$SYMLINK_DEST_APP_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist" ] \
    || fail "plist should not be written when destination app is a symlink"

SYMLINK_DEST_PLIST_ROOT="$WORK/root-symlink-dest-plist"
mkdir -p "$SYMLINK_DEST_PLIST_ROOT/Applications" "$SYMLINK_DEST_PLIST_ROOT/Library/LaunchDaemons"
printf 'sentinel\n' > "$WORK/plist-target"
ln -s "$WORK/plist-target" "$SYMLINK_DEST_PLIST_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
expect_install_fail "rejects symlinked destination plist" "symlink" \
    --app "$VALID_APP" --dest-root "$SYMLINK_DEST_PLIST_ROOT"
grep -qx 'sentinel' "$WORK/plist-target" \
    || fail "symlinked destination plist target was modified"
[ ! -e "$SYMLINK_DEST_PLIST_ROOT/Applications/ClotPro.app" ] \
    || fail "app should not be installed when destination plist is a symlink"

# 7. Uninstall behavior.
"$UNINSTALL" --dest-root "$ROOT" >"$WORK/uninstall.log" 2>&1 \
    || { cat "$WORK/uninstall.log" >&2; fail "uninstall without --remove-app failed"; }
[ ! -e "$PLIST" ] && [ ! -L "$PLIST" ] || fail "uninstall did not remove plist"
[ -d "$INSTALLED" ] && [ ! -L "$INSTALLED" ] || fail "uninstall without --remove-app did not preserve app"
pass "uninstall removes plist and preserves app"

"$INSTALL" --app "$VALID_APP" --dest-root "$ROOT" >/dev/null 2>&1 \
    || fail "reinstall before --remove-app failed"
[ -f "$PLIST" ] || fail "reinstall did not restore plist"
"$UNINSTALL" --remove-app --dest-root "$ROOT" >"$WORK/uninstall-app.log" 2>&1 \
    || { cat "$WORK/uninstall-app.log" >&2; fail "uninstall --remove-app failed"; }
[ ! -e "$PLIST" ] && [ ! -L "$PLIST" ] || fail "uninstall --remove-app did not remove plist"
[ ! -e "$INSTALLED" ] && [ ! -L "$INSTALLED" ] || fail "uninstall --remove-app did not remove app"
pass "uninstall --remove-app removes plist and app"

NON_PRO_ROOT="$WORK/root-uninstall-non-pro"
mkdir -p "$NON_PRO_ROOT/Applications"
cp -R "$BASIC_APP" "$NON_PRO_ROOT/Applications/ClotPro.app"
if "$UNINSTALL" --remove-app --dest-root "$NON_PRO_ROOT" >"$WORK/uninstall-non-pro.log" 2>&1; then
    fail "uninstall --remove-app should refuse a non-ClotPro app"
fi
grep -q 'not Clot Pro' "$WORK/uninstall-non-pro.log" \
    || fail "non-ClotPro uninstall refusal message missing"
NON_PRO_APP="$NON_PRO_ROOT/Applications/ClotPro.app"
[ -d "$NON_PRO_APP" ] && [ ! -L "$NON_PRO_APP" ] \
    || fail "uninstall --remove-app deleted a non-ClotPro app"
got_id=$(plutil -extract CFBundleIdentifier raw -o - "$NON_PRO_APP/Contents/Info.plist" 2>/dev/null) \
    || fail "preserved non-ClotPro app Info.plist unreadable"
[ "$got_id" = "local.clot.menubar.basic" ] \
    || fail "preserved non-ClotPro app identifier changed: $got_id"
pass "uninstall --remove-app refuses a non-ClotPro app and preserves it"

pass "all helper install/uninstall checks passed"
