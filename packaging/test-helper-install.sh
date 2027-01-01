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
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Library/LaunchDaemons" \
        "$app/Contents/Resources"
    printf 'hidden fixture\n' > "$app/Contents/Resources/.hidden"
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

def _fail_walk(exc):
    raise exc

for dirpath, dirnames, filenames in os.walk(sys.argv[1], onerror=_fail_walk):
    for name in [dirpath] + [os.path.join(dirpath, n) for n in dirnames + filenames]:
        st = os.lstat(name)
        mode = st.st_mode
        if stat.S_ISLNK(mode):
            raise SystemExit(f"unexpected symlink in installed app: {name}")
        if not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
            raise SystemExit(f"unexpected special file in installed app: {name}")
        if mode & 0o6000:
            raise SystemExit(f"setuid/setgid bit in installed app: {name} ({oct(stat.S_IMODE(mode))})")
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

# 6. Reject nested symlinks and special files inside the source app.
NESTED_SYMLINK_APP="$WORK/fixtures/ClotProNestedSymlink.app"
cp -R "$VALID_APP" "$NESTED_SYMLINK_APP"
mkdir -p "$NESTED_SYMLINK_APP/Contents/Resources"
ln -s ../../MacOS/Clot "$NESTED_SYMLINK_APP/Contents/Resources/evil-link"
expect_install_fail "rejects nested symlink inside source app" "symlink" \
    --app "$NESTED_SYMLINK_APP" --dest-root "$WORK/root-nested-symlink"
[ ! -e "$WORK/root-nested-symlink/Applications/ClotPro.app" ] \
    || fail "nested symlink app should not be installed"

FIFO_APP="$WORK/fixtures/ClotProFifo.app"
cp -R "$VALID_APP" "$FIFO_APP"
mkdir -p "$FIFO_APP/Contents/Resources"
mkfifo "$FIFO_APP/Contents/Resources/evil-fifo"
expect_install_fail "rejects FIFO special file inside source app" "special file" \
    --app "$FIFO_APP" --dest-root "$WORK/root-fifo"
[ ! -e "$WORK/root-fifo/Applications/ClotPro.app" ] \
    || fail "FIFO app should not be installed"

# 7. Reject symlinked destination app or symlinked destination plist.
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

# 8. Strict --dest-root validation in both scripts.
expect_dest_root_rejected() {
    desc=$1 value=$2
    if "$INSTALL" --app "$VALID_APP" --dest-root "$value" >"$WORK/install-dest-root.log" 2>&1; then
        fail "install accepted $desc"
    fi
    if ! grep -q 'dest-root' "$WORK/install-dest-root.log"; then
        cat "$WORK/install-dest-root.log" >&2
        fail "install rejection for $desc did not mention dest-root"
    fi
    if "$UNINSTALL" --dest-root "$value" >"$WORK/uninstall-dest-root.log" 2>&1; then
        fail "uninstall accepted $desc"
    fi
    if ! grep -q 'dest-root' "$WORK/uninstall-dest-root.log"; then
        cat "$WORK/uninstall-dest-root.log" >&2
        fail "uninstall rejection for $desc did not mention dest-root"
    fi
    pass "both scripts reject $desc"
}

expect_dest_root_rejected "empty --dest-root" ""
expect_dest_root_rejected "--dest-root /" "/"
expect_dest_root_rejected "--dest-root /." "/."
expect_dest_root_rejected "--dest-root /tmp/.." "/tmp/.."
mkdir -p "$WORK/dest-root-real"
ln -s "$WORK/dest-root-real" "$WORK/dest-root-link"
expect_dest_root_rejected "symlinked --dest-root ancestor" "$WORK/dest-root-link/root"
[ -z "$(ls -A "$WORK/dest-root-real")" ] \
    || fail "rejected symlinked dest-root modified its target"

# 9. Existing unrelated app directories and fake ClotPro bundles are refused
# and preserved by both install and uninstall --remove-app.
UNRELATED_ROOT="$WORK/root-unrelated-app"
mkdir -p "$UNRELATED_ROOT/Applications/ClotPro.app" "$UNRELATED_ROOT/Library/LaunchDaemons"
printf 'unrelated sentinel\n' > "$UNRELATED_ROOT/Applications/ClotPro.app/sentinel.txt"
printf 'plist sentinel\n' > "$UNRELATED_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
if "$INSTALL" --app "$VALID_APP" --dest-root "$UNRELATED_ROOT" >"$WORK/install-unrelated.log" 2>&1; then
    fail "install should refuse an unrelated existing ClotPro.app directory"
fi
grep -q 'not Clot Pro' "$WORK/install-unrelated.log" \
    || fail "install unrelated-app refusal message missing"
grep -qx 'unrelated sentinel' "$UNRELATED_ROOT/Applications/ClotPro.app/sentinel.txt" \
    || fail "install modified unrelated existing app directory"
[ ! -e "$UNRELATED_ROOT/Applications/ClotPro.app/Contents" ] \
    || fail "install added contents to unrelated existing app directory"
grep -qx 'plist sentinel' "$UNRELATED_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist" \
    || fail "install modified existing plist when refusing unrelated app"
if "$UNINSTALL" --remove-app --dest-root "$UNRELATED_ROOT" >"$WORK/uninstall-unrelated.log" 2>&1; then
    fail "uninstall --remove-app should refuse an unrelated existing ClotPro.app directory"
fi
grep -q 'not Clot Pro' "$WORK/uninstall-unrelated.log" \
    || fail "uninstall unrelated-app refusal message missing"
grep -qx 'unrelated sentinel' "$UNRELATED_ROOT/Applications/ClotPro.app/sentinel.txt" \
    || fail "uninstall modified unrelated existing app directory"
grep -qx 'plist sentinel' "$UNRELATED_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist" \
    || fail "uninstall removed existing plist when refusing unrelated app"
pass "unrelated existing ClotPro.app directory is refused and preserved by both scripts"

FAKE_APP_ROOT="$WORK/root-fake-app"
mkdir -p "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents" "$FAKE_APP_ROOT/Library/LaunchDaemons"
write_info_plist "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents/Info.plist" local.clot.menubar.pro Clot
cp "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents/Info.plist" "$WORK/fake-app-info.plist"
printf 'plist sentinel\n' > "$FAKE_APP_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
if "$INSTALL" --app "$VALID_APP" --dest-root "$FAKE_APP_ROOT" >"$WORK/install-fake-app.log" 2>&1; then
    fail "install should refuse a fake ClotPro.app missing binaries"
fi
grep -q 'not Clot Pro' "$WORK/install-fake-app.log" \
    || fail "install fake-app refusal message missing"
cmp -s "$WORK/fake-app-info.plist" "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents/Info.plist" \
    || fail "install modified fake app Info.plist"
[ ! -e "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents/MacOS" ] \
    || fail "install added binaries to fake app bundle"
grep -qx 'plist sentinel' "$FAKE_APP_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist" \
    || fail "install modified existing plist when refusing fake app"
if "$UNINSTALL" --remove-app --dest-root "$FAKE_APP_ROOT" >"$WORK/uninstall-fake-app.log" 2>&1; then
    fail "uninstall --remove-app should refuse a fake ClotPro.app missing binaries"
fi
grep -q 'not Clot Pro' "$WORK/uninstall-fake-app.log" \
    || fail "uninstall fake-app refusal message missing"
cmp -s "$WORK/fake-app-info.plist" "$FAKE_APP_ROOT/Applications/ClotPro.app/Contents/Info.plist" \
    || fail "uninstall modified fake app Info.plist"
grep -qx 'plist sentinel' "$FAKE_APP_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist" \
    || fail "uninstall removed existing plist when refusing fake app"
pass "fake ClotPro.app missing binaries is refused and preserved by both scripts"

# 10. Uninstall behavior.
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

# 11. Install rolls back the previous app and plist when launchctl bootstrap
# fails.
ROLLBACK_ROOT="$WORK/root-rollback"
mkdir -p "$ROLLBACK_ROOT"
"$INSTALL" --app "$VALID_APP" --dest-root "$ROLLBACK_ROOT" >/dev/null 2>&1 \
    || fail "rollback fixture install failed"
ROLLBACK_APP="$ROLLBACK_ROOT/Applications/ClotPro.app"
ROLLBACK_PLIST="$ROLLBACK_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
printf 'previous app marker\n' > "$ROLLBACK_APP/previous-marker"
cp -R "$ROLLBACK_APP" "$WORK/expected-rollback-app"
cp "$ROLLBACK_PLIST" "$WORK/expected-rollback-plist"
ROLLBACK_STATE="$WORK/rollback-launchctl.state"
FAKE_LC_ROLLBACK="$WORK/fake-launchctl-bootstrap-fail.sh"
cat > "$FAKE_LC_ROLLBACK" <<EOF
#!/bin/sh
state='$ROLLBACK_STATE'
case "\$1" in
  print)
    if [ -f "\$state" ]; then exit 113; else exit 0; fi
    ;;
  bootout)
    : > "\$state"
    exit 0
    ;;
  bootstrap)
    echo "fake bootstrap failure" >&2
    exit 1
    ;;
  *)
    echo "unexpected launchctl invocation: \$*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_ROLLBACK"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_ROLLBACK" "$INSTALL" --app "$VALID_APP" --dest-root "$ROLLBACK_ROOT" >"$WORK/rollback-install.log" 2>&1; then
    fail "install should fail when launchctl bootstrap fails"
fi
grep -q 'bootstrap' "$WORK/rollback-install.log" \
    || fail "bootstrap failure message missing"
grep -q 'rollback failed to restart previous helper service' "$WORK/rollback-install.log" \
    || fail "rollback bootstrap failure warning missing"
diff -r "$WORK/expected-rollback-app" "$ROLLBACK_APP" >/dev/null 2>&1 \
    || fail "rollback did not restore previous app bundle"
cmp -s "$WORK/expected-rollback-plist" "$ROLLBACK_PLIST" \
    || fail "rollback did not restore previous LaunchDaemon plist"
for leftover in "$ROLLBACK_ROOT/Applications"/.ClotPro.app.* \
    "$ROLLBACK_ROOT/Library/LaunchDaemons"/.local.clot.pro.helper.plist.*; do
    if [ -e "$leftover" ] || [ -L "$leftover" ]; then
        fail "rollback left a staging file behind: $leftover"
    fi
done
pass "install rolls back previous app and plist when launchctl bootstrap fails"

# 12. Uninstall launchctl behavior with a deterministic fake launchctl.
install_fixture_root() {
    root=$1
    mkdir -p "$root"
    "$INSTALL" --app "$VALID_APP" --dest-root "$root" >/dev/null 2>&1 \
        || fail "fixture install failed for $root"
}

UNLOAD_ROOT_A="$WORK/root-uninstall-not-loaded"
install_fixture_root "$UNLOAD_ROOT_A"
FAKE_LC_A="$WORK/fake-launchctl-not-loaded.sh"
cat > "$FAKE_LC_A" <<'EOF'
#!/bin/sh
case "$1" in
  print) exit 113 ;;
  *)
    echo "unexpected launchctl invocation: $*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_A"
CLOT_LAUNCHCTL_BIN="$FAKE_LC_A" "$UNINSTALL" --remove-app --dest-root "$UNLOAD_ROOT_A" \
    >"$WORK/uninstall-not-loaded.log" 2>&1 \
    || { cat "$WORK/uninstall-not-loaded.log" >&2; fail "uninstall should succeed when service is not loaded"; }
[ ! -e "$UNLOAD_ROOT_A/Library/LaunchDaemons/local.clot.pro.helper.plist" ] \
    || fail "uninstall not-loaded did not remove plist"
[ ! -e "$UNLOAD_ROOT_A/Applications/ClotPro.app" ] \
    || fail "uninstall not-loaded did not remove app"
pass "uninstall succeeds when fake launchctl reports the service is not loaded"

UNLOAD_ROOT_B="$WORK/root-uninstall-bootout-ok"
install_fixture_root "$UNLOAD_ROOT_B"
STATE_B="$WORK/unload-b.state"
FAKE_LC_B="$WORK/fake-launchctl-bootout-ok.sh"
cat > "$FAKE_LC_B" <<EOF
#!/bin/sh
state='$STATE_B'
case "\$1" in
  print)
    if [ -f "\$state" ]; then exit 113; else exit 0; fi
    ;;
  bootout)
    : > "\$state"
    exit 0
    ;;
  *)
    echo "unexpected launchctl invocation: \$*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_B"
CLOT_LAUNCHCTL_BIN="$FAKE_LC_B" "$UNINSTALL" --remove-app --dest-root "$UNLOAD_ROOT_B" \
    >"$WORK/uninstall-bootout-ok.log" 2>&1 \
    || { cat "$WORK/uninstall-bootout-ok.log" >&2; fail "uninstall should succeed when bootout unloads the service"; }
[ -f "$STATE_B" ] || fail "fake launchctl bootout was not invoked"
[ ! -e "$UNLOAD_ROOT_B/Library/LaunchDaemons/local.clot.pro.helper.plist" ] \
    || fail "uninstall bootout-ok did not remove plist"
[ ! -e "$UNLOAD_ROOT_B/Applications/ClotPro.app" ] \
    || fail "uninstall bootout-ok did not remove app"
pass "uninstall succeeds when bootout unloads the service and print reports it gone"

UNLOAD_ROOT_C="$WORK/root-uninstall-bootout-fail"
install_fixture_root "$UNLOAD_ROOT_C"
UNLOAD_APP_C="$UNLOAD_ROOT_C/Applications/ClotPro.app"
UNLOAD_PLIST_C="$UNLOAD_ROOT_C/Library/LaunchDaemons/local.clot.pro.helper.plist"
cp -R "$UNLOAD_APP_C" "$WORK/expected-unload-c-app"
cp "$UNLOAD_PLIST_C" "$WORK/expected-unload-c-plist"
FAKE_LC_C="$WORK/fake-launchctl-bootout-fail.sh"
cat > "$FAKE_LC_C" <<'EOF'
#!/bin/sh
case "$1" in
  print) exit 0 ;;
  bootout)
    echo "fake bootout failure" >&2
    exit 1
    ;;
  *)
    echo "unexpected launchctl invocation: $*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_C"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_C" "$UNINSTALL" --remove-app --dest-root "$UNLOAD_ROOT_C" \
    >"$WORK/uninstall-bootout-fail.log" 2>&1; then
    fail "uninstall should fail closed when bootout fails"
fi
grep -q 'bootout' "$WORK/uninstall-bootout-fail.log" \
    || fail "bootout failure message missing"
[ -f "$UNLOAD_PLIST_C" ] || fail "uninstall removed plist despite bootout failure"
diff -r "$WORK/expected-unload-c-app" "$UNLOAD_APP_C" >/dev/null 2>&1 \
    || fail "uninstall modified app despite bootout failure"
cmp -s "$WORK/expected-unload-c-plist" "$UNLOAD_PLIST_C" \
    || fail "uninstall modified plist despite bootout failure"
pass "uninstall fails closed and preserves plist and app when bootout fails"

UNLOAD_ROOT_D="$WORK/root-uninstall-bootout-stuck"
install_fixture_root "$UNLOAD_ROOT_D"
UNLOAD_APP_D="$UNLOAD_ROOT_D/Applications/ClotPro.app"
UNLOAD_PLIST_D="$UNLOAD_ROOT_D/Library/LaunchDaemons/local.clot.pro.helper.plist"
cp -R "$UNLOAD_APP_D" "$WORK/expected-unload-d-app"
cp "$UNLOAD_PLIST_D" "$WORK/expected-unload-d-plist"
FAKE_LC_D="$WORK/fake-launchctl-bootout-stuck.sh"
cat > "$FAKE_LC_D" <<'EOF'
#!/bin/sh
case "$1" in
  print) exit 0 ;;
  bootout) exit 0 ;;
  *)
    echo "unexpected launchctl invocation: $*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_D"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_D" "$UNINSTALL" --remove-app --dest-root "$UNLOAD_ROOT_D" \
    >"$WORK/uninstall-bootout-stuck.log" 2>&1; then
    fail "uninstall should fail closed when the service stays loaded after bootout"
fi
grep -q 'still loaded' "$WORK/uninstall-bootout-stuck.log" \
    || fail "stuck-service failure message missing"
[ -f "$UNLOAD_PLIST_D" ] || fail "uninstall removed plist despite stuck service"
diff -r "$WORK/expected-unload-d-app" "$UNLOAD_APP_D" >/dev/null 2>&1 \
    || fail "uninstall modified app despite stuck service"
cmp -s "$WORK/expected-unload-d-plist" "$UNLOAD_PLIST_D" \
    || fail "uninstall modified plist despite stuck service"
pass "uninstall fails closed and preserves plist and app when service stays loaded"

# 13. Unexpected launchctl print errors fail closed in both scripts and
# preserve the existing app and plist.
PRINT_ERR_ROOT="$WORK/root-launchctl-print-error"
install_fixture_root "$PRINT_ERR_ROOT"
PRINT_ERR_APP="$PRINT_ERR_ROOT/Applications/ClotPro.app"
PRINT_ERR_PLIST="$PRINT_ERR_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
cp -R "$PRINT_ERR_APP" "$WORK/expected-print-err-app"
cp "$PRINT_ERR_PLIST" "$WORK/expected-print-err-plist"
FAKE_LC_PRINT_ERR="$WORK/fake-launchctl-print-error.sh"
cat > "$FAKE_LC_PRINT_ERR" <<'EOF'
#!/bin/sh
case "$1" in
  print)
    echo "Operation not permitted" >&2
    exit 1
    ;;
  *)
    echo "unexpected launchctl invocation: $*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_PRINT_ERR"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_PRINT_ERR" "$INSTALL" --app "$VALID_APP" --dest-root "$PRINT_ERR_ROOT" \
    >"$WORK/print-error-install.log" 2>&1; then
    fail "install should fail closed when launchctl print returns an unexpected error"
fi
grep -q 'launchctl print failed unexpectedly' "$WORK/print-error-install.log" \
    || fail "install print-error failure message missing"
diff -r "$WORK/expected-print-err-app" "$PRINT_ERR_APP" >/dev/null 2>&1 \
    || fail "install modified app despite launchctl print error"
cmp -s "$WORK/expected-print-err-plist" "$PRINT_ERR_PLIST" \
    || fail "install modified plist despite launchctl print error"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_PRINT_ERR" "$UNINSTALL" --remove-app --dest-root "$PRINT_ERR_ROOT" \
    >"$WORK/print-error-uninstall.log" 2>&1; then
    fail "uninstall should fail closed when launchctl print returns an unexpected error"
fi
grep -q 'launchctl print failed unexpectedly' "$WORK/print-error-uninstall.log" \
    || fail "uninstall print-error failure message missing"
diff -r "$WORK/expected-print-err-app" "$PRINT_ERR_APP" >/dev/null 2>&1 \
    || fail "uninstall modified app despite launchctl print error"
cmp -s "$WORK/expected-print-err-plist" "$PRINT_ERR_PLIST" \
    || fail "uninstall modified plist despite launchctl print error"
pass "unexpected launchctl print errors fail closed and preserve app and plist in both scripts"

# 14. Failed bootout followed by a launchctl print error fails closed in both
# scripts and preserves the existing app and plist.
BOOTOUT_ERR_ROOT="$WORK/root-bootout-print-error"
install_fixture_root "$BOOTOUT_ERR_ROOT"
BOOTOUT_ERR_APP="$BOOTOUT_ERR_ROOT/Applications/ClotPro.app"
BOOTOUT_ERR_PLIST="$BOOTOUT_ERR_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
cp -R "$BOOTOUT_ERR_APP" "$WORK/expected-bootout-err-app"
cp "$BOOTOUT_ERR_PLIST" "$WORK/expected-bootout-err-plist"
BOOTOUT_ERR_STATE="$WORK/bootout-print-error.state"
FAKE_LC_BOOTOUT_ERR="$WORK/fake-launchctl-bootout-print-error.sh"
cat > "$FAKE_LC_BOOTOUT_ERR" <<EOF
#!/bin/sh
state='$BOOTOUT_ERR_STATE'
case "\$1" in
  print)
    if [ -f "\$state" ]; then
      echo "Operation not permitted" >&2
      exit 1
    fi
    exit 0
    ;;
  bootout)
    : > "\$state"
    echo "fake bootout failure" >&2
    exit 1
    ;;
  *)
    echo "unexpected launchctl invocation: \$*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_BOOTOUT_ERR"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_BOOTOUT_ERR" "$INSTALL" --app "$VALID_APP" --dest-root "$BOOTOUT_ERR_ROOT" \
    >"$WORK/bootout-print-error-install.log" 2>&1; then
    fail "install should fail closed when bootout fails and print errors"
fi
grep -q 'Operation not permitted' "$WORK/bootout-print-error-install.log" \
    || fail "install bootout/print-error message missing"
grep -q 'bootout failed' "$WORK/bootout-print-error-install.log" \
    || fail "install bootout failure message missing"
diff -r "$WORK/expected-bootout-err-app" "$BOOTOUT_ERR_APP" >/dev/null 2>&1 \
    || fail "install modified app despite bootout/print error"
cmp -s "$WORK/expected-bootout-err-plist" "$BOOTOUT_ERR_PLIST" \
    || fail "install modified plist despite bootout/print error"
rm -f "$BOOTOUT_ERR_STATE"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_BOOTOUT_ERR" "$UNINSTALL" --remove-app --dest-root "$BOOTOUT_ERR_ROOT" \
    >"$WORK/bootout-print-error-uninstall.log" 2>&1; then
    fail "uninstall should fail closed when bootout fails and print errors"
fi
grep -q 'Operation not permitted' "$WORK/bootout-print-error-uninstall.log" \
    || fail "uninstall bootout/print-error message missing"
grep -q 'bootout failed' "$WORK/bootout-print-error-uninstall.log" \
    || fail "uninstall bootout failure message missing"
diff -r "$WORK/expected-bootout-err-app" "$BOOTOUT_ERR_APP" >/dev/null 2>&1 \
    || fail "uninstall modified app despite bootout/print error"
cmp -s "$WORK/expected-bootout-err-plist" "$BOOTOUT_ERR_PLIST" \
    || fail "uninstall modified plist despite bootout/print error"
pass "failed bootout followed by launchctl print error fails closed and preserves app and plist"

# 15. Complete rollback restores previous app and plist and restarts the
# previously loaded helper service when the initial bootstrap fails.
RESTART_ROOT="$WORK/root-rollback-restart"
install_fixture_root "$RESTART_ROOT"
RESTART_APP="$RESTART_ROOT/Applications/ClotPro.app"
RESTART_PLIST="$RESTART_ROOT/Library/LaunchDaemons/local.clot.pro.helper.plist"
printf 'previous app marker\n' > "$RESTART_APP/previous-marker"
cp -R "$RESTART_APP" "$WORK/expected-restart-app"
cp "$RESTART_PLIST" "$WORK/expected-restart-plist"
RESTART_LC_LOG="$WORK/rollback-restart-launchctl.log"
RESTART_LC_STATE="$WORK/rollback-restart.state"
RESTART_LC_COUNT="$WORK/rollback-restart.count"
FAKE_LC_RESTART="$WORK/fake-launchctl-rollback-restart.sh"
cat > "$FAKE_LC_RESTART" <<EOF
#!/bin/sh
log='$RESTART_LC_LOG'
state='$RESTART_LC_STATE'
count_file='$RESTART_LC_COUNT'
case "\$1" in
  print)
    echo "print \$*" >> "\$log"
    if [ -f "\$state" ]; then
      echo "Could not find service" >&2
      exit 113
    fi
    exit 0
    ;;
  bootout)
    echo "bootout \$*" >> "\$log"
    : > "\$state"
    exit 0
    ;;
  bootstrap)
    echo "bootstrap \$*" >> "\$log"
    count=0
    if [ -f "\$count_file" ]; then
      count=\$(cat "\$count_file")
    fi
    count=\$((count + 1))
    printf '%s\n' "\$count" > "\$count_file"
    if [ "\$count" -eq 1 ]; then
      echo "fake initial bootstrap failure" >&2
      exit 1
    fi
    exit 0
    ;;
  *)
    echo "unexpected launchctl invocation: \$*" >&2
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_LC_RESTART"
if CLOT_LAUNCHCTL_BIN="$FAKE_LC_RESTART" "$INSTALL" --app "$VALID_APP" --dest-root "$RESTART_ROOT" \
    >"$WORK/rollback-restart-install.log" 2>&1; then
    fail "install should fail when the initial launchctl bootstrap fails"
fi
[ -f "$RESTART_LC_LOG" ] || fail "fake launchctl did not log invocations"
[ "$(cat "$RESTART_LC_COUNT" 2>/dev/null || printf '0')" = "2" ] \
    || fail "rollback did not invoke bootstrap exactly twice (count: $(cat "$RESTART_LC_COUNT" 2>/dev/null || printf 'missing'))"
[ "$(grep -cF "bootstrap system $RESTART_PLIST" "$RESTART_LC_LOG")" -eq 2 ] \
    || fail "rollback bootstrap invocations did not target the previous plist"
if grep -q 'rollback failed to restart previous helper service' "$WORK/rollback-restart-install.log"; then
    cat "$WORK/rollback-restart-install.log" >&2
    fail "rollback reported a failed helper service restart despite success"
fi
diff -r "$WORK/expected-restart-app" "$RESTART_APP" >/dev/null 2>&1 \
    || fail "rollback restart did not restore previous app bundle"
cmp -s "$WORK/expected-restart-plist" "$RESTART_PLIST" \
    || fail "rollback restart did not restore previous LaunchDaemon plist"
for leftover in "$RESTART_ROOT/Applications"/.ClotPro.app.* \
    "$RESTART_ROOT/Library/LaunchDaemons"/.local.clot.pro.helper.plist.*; do
    if [ -e "$leftover" ] || [ -L "$leftover" ]; then
        fail "rollback restart left a staging file behind: $leftover"
    fi
done
pass "rollback restores previous app and plist and restarts the previous helper service"

# 16. ACLs on the app root and hidden entries are stripped and verified.
ACL_APP="$WORK/fixtures/ClotProWithACL.app"
cp -R "$VALID_APP" "$ACL_APP"
chmod +a "everyone allow read" "$ACL_APP" \
    || fail "could not attach ACL to fixture app root"
chmod +a "everyone allow read" "$ACL_APP/Contents/Resources/.hidden" \
    || fail "could not attach ACL to hidden fixture file"
acl_root_listing=$(ls -led "$ACL_APP")
printf '%s\n' "$acl_root_listing" | grep -Eq '^[[:space:]]+[0-9]+: ' \
    || fail "fixture app root ACL was not attached"
acl_hidden_listing=$(ls -led "$ACL_APP/Contents/Resources/.hidden")
printf '%s\n' "$acl_hidden_listing" | grep -Eq '^[[:space:]]+[0-9]+: ' \
    || fail "hidden fixture file ACL was not attached"
ACL_ROOT="$WORK/root-acl-strip"
"$INSTALL" --app "$ACL_APP" --dest-root "$ACL_ROOT" >"$WORK/acl-install.log" 2>&1 \
    || { cat "$WORK/acl-install.log" >&2; fail "install should strip ACLs and succeed"; }
ACL_INSTALLED="$ACL_ROOT/Applications/ClotPro.app"
[ -f "$ACL_INSTALLED/Contents/Resources/.hidden" ] \
    || fail "installed app lost hidden file"
grep -qx 'hidden fixture' "$ACL_INSTALLED/Contents/Resources/.hidden" \
    || fail "installed hidden file content changed"
python3 - "$ACL_INSTALLED" <<'PY' || fail "installed app failed extended ACL verification"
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

def _fail_walk(exc):
    raise exc

def check(path):
    ctypes.set_errno(0)
    acl = libsystem.acl_get_link_np(os.fsencode(path), 0x00000100)
    if not acl:
        err = ctypes.get_errno()
        if err not in (0, errno.ENOENT):
            raise SystemExit(f"acl_get_link_np failed on {path}: errno={err} ({os.strerror(err)})")
        st = os.lstat(path)
        if stat.S_ISLNK(st.st_mode):
            raise SystemExit(f"unexpected symlink during ACL check: {path}")
        return
    libsystem.acl_free(acl)
    raise SystemExit(f"unexpected extended ACL: {path}")

check(root)
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False, onerror=_fail_walk):
    for name in dirnames + filenames:
        check(os.path.join(dirpath, name))

# Negative checks: ENOTDIR and missing entries must not be treated as ACL-free.
for bad_path in (
    os.path.join(root, "Contents", "Info.plist", "not-a-dir"),
    os.path.join(root, "Contents", "does-not-exist"),
):
    rejected = False
    try:
        check(bad_path)
    except (SystemExit, OSError):
        rejected = True
    if not rejected:
        raise SystemExit(f"ACL check failed to reject invalid path: {bad_path}")
PY
pass "ACLs on app root and hidden entries are stripped and verified clean"

# 17. Hidden symlinks and unreadable hidden entries fail closed.
HIDDEN_LINK_APP="$WORK/fixtures/ClotProHiddenSymlink.app"
cp -R "$VALID_APP" "$HIDDEN_LINK_APP"
ln -s ../../MacOS/Clot "$HIDDEN_LINK_APP/Contents/Resources/.hidden-link"
expect_install_fail "rejects hidden symlink inside source app" "symlink" \
    --app "$HIDDEN_LINK_APP" --dest-root "$WORK/root-hidden-symlink"
[ ! -e "$WORK/root-hidden-symlink/Applications/ClotPro.app" ] \
    || fail "hidden symlink app should not be installed"

UNREADABLE_APP="$WORK/fixtures/ClotProUnreadable.app"
cp -R "$VALID_APP" "$UNREADABLE_APP"
mkdir -p "$UNREADABLE_APP/Contents/Resources/.locked"
chmod 000 "$UNREADABLE_APP/Contents/Resources/.locked"
expect_install_fail "fails closed on unreadable hidden entry" "" \
    --app "$UNREADABLE_APP" --dest-root "$WORK/root-unreadable"
chmod 700 "$UNREADABLE_APP/Contents/Resources/.locked"
[ ! -e "$WORK/root-unreadable/Applications/ClotPro.app" ] \
    || fail "unreadable hidden entry app should not be installed"
pass "hidden symlink and unreadable hidden entry fail closed"

# 18. Rollback refuses to restart the helper if destination validation fails after unload.
UNSAFE_RB_ROOT="$WORK/root-unsafe-rollback"
mkdir -p "$UNSAFE_RB_ROOT"
"$INSTALL" --app "$VALID_APP" --dest-root "$UNSAFE_RB_ROOT" >"$WORK/unsafe-rb-seed.log" 2>&1 \
    || { cat "$WORK/unsafe-rb-seed.log" >&2; fail "seeding unsafe-rollback root failed"; }
UNSAFE_RB_LOG="$WORK/unsafe-rb-launchctl.log"
UNSAFE_RB_STATE="$WORK/unsafe-rb-state"
printf 'loaded\n' >"$UNSAFE_RB_STATE"
UNSAFE_RB_CTL="$WORK/fake-launchctl-unsafe-rb.sh"
cat >"$UNSAFE_RB_CTL" <<EOF
#!/bin/sh
set -eu
printf '%s\n' "\$*" >>"$UNSAFE_RB_LOG"
cmd=\${1:-}
case \$cmd in
    print)
        if [ "\$(cat "$UNSAFE_RB_STATE")" = "loaded" ]; then
            exit 0
        fi
        printf 'Could not find service "local.clot.pro.helper" in domain for system\n' >&2
        exit 113
        ;;
    bootout)
        printf 'unloaded\n' >"$UNSAFE_RB_STATE"
        # Simulate destination app tampering during unload so post-unload validation rejects it.
        rm -rf "$UNSAFE_RB_ROOT/Applications/ClotPro.app"
        mkdir -p "$UNSAFE_RB_ROOT/Applications/ClotPro.app"
        printf 'tampered\n' >"$UNSAFE_RB_ROOT/Applications/ClotPro.app/marker.txt"
        exit 0
        ;;
    bootstrap)
        exit 0
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$UNSAFE_RB_CTL"
if CLOT_LAUNCHCTL_BIN="$UNSAFE_RB_CTL" "$INSTALL" --app "$VALID_APP" --dest-root "$UNSAFE_RB_ROOT" >"$WORK/unsafe-rb-run.log" 2>&1; then
    fail "install unexpectedly succeeded after destination tampering during unload"
fi
grep -q 'rollback skipped restarting previous helper service' "$WORK/unsafe-rb-run.log" \
    || { cat "$WORK/unsafe-rb-run.log" >&2; fail "unsafe rollback did not warn about skipping restart"; }
if grep -q '^bootstrap ' "$UNSAFE_RB_LOG"; then
    cat "$UNSAFE_RB_LOG" >&2
    fail "rollback unexpectedly called bootstrap on a rejected destination"
fi
[ -f "$UNSAFE_RB_ROOT/Applications/ClotPro.app/marker.txt" ] \
    || fail "tampered destination directory was unexpectedly modified"
pass "rollback refuses to restart helper when destination fails validation"

pass "all helper install/uninstall checks passed"
