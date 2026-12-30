# Get started with Clot

Build Clot for free on an Apple silicon MacBook running macOS 15 or later.
The apps target macOS 14.4 and later. [Hardware testing](../README.md#tested-on-one-mac) so far covers
one Mac and one macOS build. There’s no Intel build or installer.
You don’t need an Apple Developer account.

**Already using Clot?** [Back up the preview before updating](#update-clot).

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

   **Standard monitor** — battery level and power status. Read-only, no
   charging helper, no saved readings.

   ```sh
   ./packaging/build-local.sh --doctor
   ./packaging/build-local.sh
   ```

   **Experimental preview** — adds History, Trends and optional alerts.
   Monitoring works without enabling alerts or changing a charge limit.
   [Charge controls](charge-management.md) are restricted to
   Mac16,12 on macOS 27.3 (26C62).

   ```sh
   ./packaging/build-local.sh --doctor --popover
   ./packaging/build-local.sh --popover
   ```

   The check never downloads a compiler. The build reuses Blood 0.0.28
   from your command path or downloads a temporary copy and checks its
   SHA-256 before use. Add `--offline` to **both** commands to require
   the installed compiler. No `sudo` is needed.

4. After a successful build, run `open build` for the monitor or
   `open build/Phase-10` for the preview. This opens the folder in Finder.
   Both apps are named `Clot.app`. Quit any running copy, then double-click
   the one you built. The script signs and verifies it locally and leaves
   opening it to you.

## Find the app

Look in the menu bar near the clock. Click the drop and percentage
(standard) or battery icon (preview). Choose **Refresh** for a new reading.
There’s no main window to look for in the Dock.

In the preview, **Settings → Welcome…** replays the tour.
**Settings → Battery Info… → Trends** shows a calendar. Give it time:
History starts on this Mac and gaps stay empty. You can leave notifications
off. A dash in place of the percentage means a reading is unavailable.

**Optional startup:** Quit Clot, copy the app to a stable folder such as
Applications, then open that copy once. Use **System Settings → General →
Login Items** (or **Login Items & Extensions**) and **+** under Open at
Login. Locally signed copies use this manual step. Use **–** to remove it.

## If setup fails

| What you see | What to do |
| --- | --- |
| `git` or `clang` unavailable | Finish installing Apple’s Command Line Tools. If already installed, check the selected tools with `xcode-select -p` and rerun `--doctor`. |
| Folder already exists | If it’s your existing Clot checkout, follow [Update Clot](#update-clot). Otherwise clone in a different folder. |
| Script missing | In Terminal, `cd` into the downloaded `clot` folder. Check that it contains `packaging/build-local.sh`. |
| Architecture check fails | Use an Apple silicon Mac and a native Terminal session. Running under Rosetta can report `x86_64`. |
| Blood missing or wrong version | Use the normal build for the verified temporary download, or put Blood 0.0.28 on your command path for `--offline`. |
| Download, checksum or signature verification fails | Stop. Check the [pinned source and build requirements](../packaging/README.md#build-requirements). Don’t bypass verification, disable Gatekeeper or open a failed build. |
| No History or Settings | Check which `Clot.app` you opened. Only `build/Phase-10/Clot.app` has these features. |
| Limit unconfirmed | [Check the saved limit](charge-management.md#if-a-change-is-unconfirmed) in Battery Settings. For a second reading, open Preview on AC and choose **⌘I → Check saved limit**. Leave the warning in place if you’re unsure. |
| History saving paused | Export any unsaved readings from Battery Info before quitting. Back up the files, then reopen one copy to retry. **Clear History** deletes saved data, including another copy’s changes. |

For a [public bug report](https://github.com/Hazem-Samak/clot/issues/new/choose),
give the build option and the failed check’s label. Omit personal paths,
identifiers, terminal logs, screenshots of private data and History files.
[Report security problems privately](../SECURITY.md).

## Update Clot

Finish any charge review before switching builds. If you see an unresolved
warning, follow the [recovery steps](charge-management.md#if-a-change-is-unconfirmed).
Keep `review.pending` in place. Older versions can ignore the warning.

1. If you want a readable copy of preview data, choose **Battery Info… →
   Export CSV…** before quitting. A CSV can’t restore History. Quit all copies.
2. For the preview, press ⇧⌘G in Finder and enter
   `~/Library/Application Support/local.clot.menubar.preview10/`.
   Copy `history.bin` and `history.v1.bin`, if present, to a separate
   private folder. An automatic v1 backup contains only older readings.
   Read the [upgrade and downgrade warning](history-v2.md#upgrade-and-downgrade-release-warning)
   before switching versions.
3. In your original, unmodified `main` checkout, run `git pull --ff-only`.
   If it fails or you have edits, preserve your work and use a fresh clone.
   Review the changes, then repeat the setup check and build for your
   chosen option. Rebuilding can replace the app inside `build/`.
4. Replace a copy in Applications only after verification succeeds.
   Open one copy, check your readings and review any manual login item.
   You may need to add it again after replacing the app.

## Remove Clot

- Turn off scheduled sessions and reminders before removal. Resolve any [pending charge review](charge-management.md#if-a-change-is-unconfirmed). If you enabled **Charge Reminder** (formerly **Daily Limit Reminder**), turn it off in **Settings →
  Notifications…** before quitting. macOS can deliver it while Clot is
  closed. A saved charge limit can also persist. Check **System Settings →
  Battery → Charging** if you previously changed it.
- Remove your manual login item, quit Clot and move the app copies you
  created to Trash. Keep the source folder if you want to build again.
- Removing the app leaves preview preferences and History on this Mac.
  To erase saved History, use **Clear History** before quitting or, with
  Clot closed, remove just the two History files listed above. This also
  removes the automatic backup. Review any separate backups, CSV exports
  in Downloads and delivered notifications separately.
