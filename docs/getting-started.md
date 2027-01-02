# Get started with Clot

Build Clot for free on an Apple silicon MacBook running macOS 15 or later.
Both editions target macOS 14.4 and later. There’s no Intel build or
installer. You don’t need an Apple Developer account.

Clot offers two editions from the same source: **Clot Basic** (default; no
privileged helper) and **Clot Pro** (adds the opt-in `ClotProHelper`
daemon). Start with Basic unless you need Pro’s hardware backends, active
Discharge, Heat Protection pause, Calibration or MagSafe LED control.

## Build your first copy

1. Open **Terminal** (⌘Space, type “Terminal”, press Return). If you don’t
   have Apple’s Command Line Tools, run `xcode-select --install` and finish
   the macOS installer first. If macOS says the tools are installed, continue.
2. Get [Clot’s source](https://github.com/Hazem-Samak/clot). Run these
   commands one at a time. Stop if a command fails.

   ```sh
   git clone https://github.com/Hazem-Samak/clot.git
   cd clot
   ```

3. Review the [build script](../packaging/build-local.sh). Choose **one**
   option below. The first command checks your setup locally. Run the
   second only if the check succeeds.

   **Clot Basic** — zero-helper charging controls and local telemetry.

   ```sh
   ./packaging/build-local.sh --doctor
   ./packaging/build-local.sh
   ```

   **Clot Pro** — adds the opt-in `ClotProHelper` daemon and hardware
   backends. Monitoring and History work without installing the helper.

   ```sh
   ./packaging/build-local.sh --doctor --pro
   ./packaging/build-local.sh --pro
   ```

   The check never downloads a compiler. The build reuses Blood 0.0.28
   from your command path or downloads a temporary copy and checks its
   SHA-256 before use. Add `--offline` to **both** commands to require
   the installed compiler. No `sudo` is needed for the build itself.

4. After a successful build, run `open build` and double-click
   `ClotBasic.app` or `ClotPro.app`. Quit any running Clot copy first. The
   script signs and verifies the bundle locally and leaves opening it to
   you.

## Find the app

Look in the menu bar near the clock. Click the drop or battery and choose
**Refresh** (⌘R) for a new reading. **Settings** (⌘,) opens the tabbed
window; **Quit** (⌘Q) exits. There’s no Dock icon.

Give History a few minutes to collect samples; gaps stay empty. You can
leave notifications off. A dash in place of a value means a reading is
unavailable.

**Optional startup:** Quit Clot, copy the app to a stable folder such as
Applications, then open that copy once. Use **System Settings → General →
Login Items** (or **Login Items & Extensions**) and **+** under Open at
Login. You can also enable **Launch at Login** in **Settings → General**;
locally signed copies may still need approval there.

## If setup fails

| What you see | What to do |
| --- | --- |
| `git` or `clang` unavailable | Finish installing Apple’s Command Line Tools. If already installed, check the selected tools with `xcode-select -p` and rerun `--doctor`. |
| Folder already exists | If it’s your existing Clot checkout, follow [Update Clot](#update-clot). Otherwise clone in a different folder. |
| Script missing | In Terminal, `cd` into the downloaded `clot` folder. Check that it contains `packaging/build-local.sh`. |
| Architecture check fails | Use an Apple silicon Mac and a native Terminal session. Running under Rosetta can report `x86_64`. |
| Blood missing or wrong version | Use the normal build for the verified temporary download, or put Blood 0.0.28 on your command path for `--offline`. |
| Download, checksum or signature verification fails | Stop. Check the [pinned source and build requirements](../packaging/README.md#build-requirements). Don’t bypass verification, disable Gatekeeper or open a failed build. |
| `--popover` rejected | Clot Monitor and Clot Preview were retired. Build Clot Basic (default or `--basic`) or Clot Pro (`--pro`). |
| Limit unconfirmed or writes paused | [Check the saved limit](charge-management.md#if-a-change-is-unconfirmed) in Battery Settings. Review the warning, then choose **Resume Control** in Clot only after you have checked the setting. Leave the warning in place if unsure. |
| History save paused | **Clear History** resumes local saving after a disk conflict and deletes the old file. Export any readings you need first. |

For a [public bug report](https://github.com/Hazem-Samak/clot/issues/new/choose),
give the edition option and the failed check’s label. Omit personal paths,
identifiers, terminal logs, screenshots of private data and History files.
[Report security problems privately](../SECURITY.md).

## Update Clot

Finish any charge review before switching builds. If you see an unresolved
warning or `recovery.pending` exists, follow the
[recovery steps](charge-management.md#if-a-change-is-unconfirmed).

1. If you want a readable copy of data, choose **Settings → History →
   Export CSV…** before quitting. A CSV can’t restore History. Quit all copies.
2. If needed, back up `history.bin`, `recovery.pending` and (Clot Pro)
   `recovery.discharge.pending` from
   `~/Library/Application Support/local.clot.menubar.basic/` or
   `~/Library/Application Support/local.clot.menubar.pro/`. Clot Basic and
   Clot Pro keep their separate bundle identifiers and settings while
   updating in place. The archived
   [Preview v2 migration guide](archive/history-v2.md#upgrade-and-downgrade-release-warning)
   applies only when migrating from retired legacy Preview builds, not to
   current Basic/Pro upgrades.
3. In your original, unmodified `main` checkout, run `git pull --ff-only`.
   If it fails or you have edits, preserve your work and use a fresh clone.
   Review the changes, then repeat the setup check (`--doctor`) and build for
   the edition you use: `./packaging/build-local.sh` for Basic or
   `./packaging/build-local.sh --pro` for Pro. Rebuilding can replace the app
   inside `build/`.

   **Clot Pro helper upgrades:** choose the path that matches how the helper
   was registered:
   - **Bundled `SMAppService` registration:** replacing the app bundle
     preserves settings and history. After relaunch, verify helper status in
     **Settings → Hardware**.
   - **Local LaunchDaemon installer (`./packaging/install-pro-helper.sh`):**
     do not simply drag-replace `/Applications/ClotPro.app` over a running
     local LaunchDaemon. Rerun
     `sudo ./packaging/install-pro-helper.sh --app build/ClotPro.app` with the
     newly built bundle so it unloads the running daemon, replaces
     `/Applications/ClotPro.app` with hardened root ownership and permissions,
     and updates the LaunchDaemon plist cleanly.
4. Manual copy/replace applies **only** to Clot Basic, or to Clot Pro users
   who did **not** run `./packaging/install-pro-helper.sh`. Replace a copy in
   Applications only after verification succeeds. Open one copy, check your
   readings, settings and (Pro) helper status, and review any manual login
   item. You may need to add it again after replacing the app. If you ran the
   local LaunchDaemon installer in Step 3, it already replaced
   `/Applications/ClotPro.app`; open that bundle directly instead of copying
   it again.

## Remove Clot

- Turn off enabled schedules and notifications before removal. Resolve any
  [pending charge review](charge-management.md#if-a-change-is-unconfirmed).
  If you installed `ClotProHelper`, unregister it from **Settings →
  Hardware** or run `packaging/uninstall-pro-helper.sh`. A saved charge
  limit can also persist. Check **System Settings → Battery → Charging** if
  you previously changed it.
- Remove your manual login item, quit Clot and move the app copies you
  created to Trash. Keep the source folder if you want to build again.
- Removing the app leaves preferences, `history.bin` and any
  `recovery.pending` marker on this Mac. Erase them only after resolving any
  charge warning: use **Clear History** before quitting or remove the files
  under `~/Library/Application Support/local.clot.menubar.basic/` or
  `~/Library/Application Support/local.clot.menubar.pro/`. Review separate
  CSV exports and delivered notifications separately.
