> **Historical record.** This document describes earlier builds and trials. Use [current charging and recovery guidance](../../charge-management.md) and [current tests](../../testing.md) for development. Links below refer to the [preserved source](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/phase-13-verification.md).

# Phase 13 live verification — plan and execution record (0.11.9)

> **Historical record — executed on 0.11.9 (build 119), History format v1.** This session ran on 25 December 2026 against the 0.11.9 Phase 10 preview with a 1 MiB read cap and a 449,312-byte v1 History store. The current working tree is **0.12.0 (build 120)**: it writes History format v2 (capacity records, discharging flag, 656,672-byte maximum, 484,392-byte `HistoryData`), adds Battery Info/CSV export, History inspection, menu-bar display options and onboarding, and has **not** been live-tested. Statements about "current" behavior in sections 1–8 describe the pre-run 0.11.9 plan; the execution record in section 9 is accurate as the 0.11.9 session and is not evidence for 0.12.0. Where sizes differ, a bracketed current-tree note has been added without changing the recorded session facts. See [Compatibility and security](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/compatibility-security.md) and [Saved History](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#saved-history-0118).

**Executed with explicit owner approval on 25 December 2026, roughly 19:43–20:50 local.** Sections 1–8 were prepared before execution and are kept as the runbook reference; the redacted results are in [section 9](#9-execution-record). The session ran the Phase 10 preview (0.11.9 build 119, `local.clot.menubar.preview10`, ad-hoc signed) on Mac16,12 (Apple M4, macOS 27.3, 26C62) and covered interactive UI and History, the normal physical sleep/wake path, the daily reminder while Clot was closed, Launch at Login observation, short live resource samples, and a desk-only plugged-in cross-check. No charge-limit write, SMC access, root command, or PowerUI diagnostic was performed. Several items were not run or remain partial; see the results table.

Scope: `docs/roadmap.md` Phase 13, the 0.11.8 saved History and Clear History flow, and the 0.11.9 wake/retry recovery and hint copy, in the Phase 10 preview (`build/Phase-10/Clot.app`, 0.11.9 build 119, `local.clot.menubar.preview10`). The plugged-in charge-limit investigation is covered separately in [plugged-in-charge-limit.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/plugged-in-charge-limit.md); it is linked, not duplicated, here.

## 1. Purpose, scope and approval gates

**Plan prepared before execution; see [section 9](#9-execution-record) for what was actually run and observed.** At plan time, live evidence was still missing for:

- idle and active CPU, memory, and energy behavior of the running app;
- interactive UI, History persistence/Clear History, and 0.11.9 hint copy;
- real sleep/wake and History gaps;
- real notification permission, battery alerts, and daily reminder delivery while Clot is closed;
- real Launch at Login registration, startup, and removal;
- whether a plugged-in charge-limit change can be made safely (separate document; current code keeps the unplugged requirement).

[CONTRIBUTING.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/CONTRIBUTING.md) and [SECURITY.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/SECURITY.md) require separate, explicit owner approval before real permission prompts, login-item registration, physical sleep/wake experiments, live charging tests, or PowerUI diagnostics. Read both before running any gate. Running the app and opening the popover or Refresh triggers Clot's normal signed, read-only `ClotLimit --read` check; approving a gate that launches and uses the app covers that built-in read only, never a `--review`/write, standalone PowerUI diagnostic, or charge-limit change.

### Approval gates

Approvals are separate. Preparing this plan, reading code, running the offline suite, or approving one gate does not authorize another. Record the exact approval text, date, and time in the session record (section 9). Unapproved gates are **Not run**.

| Gate | Scope | State touched | Default end state |
| --- | --- | --- | --- |
| **A** | Interactive UI and History QA | Clot preferences and History (backed up first); normal read-only limit check | Backup restored |
| **B** | Physical sleep and wake | macOS sleep/wake; normal History samples | App quit; History backup restored |
| **C1** | Real notification permission, daily reminder, natural alerts | macOS notification authorization, Clot notification switches, Notification Center schedule/deliveries | Switches and reminder off; delivered test notifications cleared manually; authorization recorded, not script-reset |
| **C2** (optional) | Adapter plug/unplug for charging alerts | Physical power source / charging state | Adapter returned to its starting state; no charge-limit write |
| **D** | Launch at Login registration and removal | Service Management login item (`SMAppService.mainAppService`); optional logout/restart | Unregistered / off |
| **E** | Live CPU, memory, and History-write profiling | Clot popover/preferences and normal History (backed up first); read-only process sampling | Backup restored; settings restored |
| **F** | Desk-only cross-check of the plugged-in investigation | None | No live trial |

Safe without a live gate: reading code and docs, bundle inspection with `plutil`/`codesign`, `pgrep`/`ps`/`stat` inspection, and the offline suite `./menubar/build.sh --test` (synthetic values; no app launch or power-source access). The suite is the pre-check, not a substitute for the live checks. Counts before the run: **39** menu/state+presentation, **36** panel, **189** preview, **12** policy, in development and release, plus the native fake-notification, `history_file` bridge, and isolated charge-status checks.

### Clicking and observation

Where this plan says open, click, or read a window, use a computer-use helper only if it already has the Accessibility/Screen Recording access needed to drive native macOS apps. Otherwise the owner performs every click and reports the visible text/values at the checkpoints. Do not grant new TCC permissions to the automation harness as part of this plan, and do not let automation answer macOS permission or login-approval prompts for Clot; the owner answers those.

### Privacy and evidence rules

- Never record serial numbers, hardware UUIDs, battery identifiers, usernames, hostnames, Wi-Fi names, personal paths, raw defaults dumps/backups, or unfiltered logs. Use `$HOME`, `$REPO`, and role/initials.
- Model, macOS version/build, app version/build, aggregate counts, timings, and exact UI/status strings are allowed.
- Screenshots are optional. Prefer window-only crops of Clot; redact other menu-bar items, other notifications, desktop/file names, account names, and any personal content. Never screenshot Notification Center containing unrelated notifications.
- Avoid `log show` and other heavy logs. If `sample` is used, do not commit its raw output (it contains paths and symbols); extract counts/function names only.
- Backups and raw captures stay in a private scratch directory and are deleted after restoration. Only this document's redacted result record is kept.

## 2. Baseline and restore procedure

**Prerequisite for every live gate.** No live step runs until its section is approved. Run these steps only after that approval and before launching Clot. Do not rebuild `build/Phase-10/Clot.app` during the session; a rebuild replaces the bundle and can invalidate a registered login item.

- [x] **2.1 Offline pre-check.** Run `./menubar/build.sh --test` and record pass/fail and counts. Do not run unfiltered `blood test` at the repository root (it contains a live battery test). *Executed: passed 39 menu/state and presentation, 36 panel, 189 preview, 12 policy in development and release, plus the notification fake, History file bridge, and 38 charge-status cases.*
- [x] **2.2 Quit other copies.** Check `pgrep -fl '/Clot\.app/Contents/MacOS/Clot$'`. Quit any running copy normally (do not kill another copy without owner consent). Stop if more than one copy remains or a copy is mid-dialog. *Executed: an older Phase-10 process was running from the build path and was quit for the session with owner approval.*
- [x] **2.3 Verify the unchanged bundle.** `--popover` uses `build/Phase-10/Clot.app`, version `0.11.9`, build `119`, identifier `local.clot.menubar.preview10`, ad-hoc signed. `menubar/build.sh` supplies these values; `menubar/Info.plist` is the base plist and `menubar/popover/package.blood` declares 0.11.9. *Executed: verified 0.11.9 (119), `local.clot.menubar.preview10`, ad-hoc signed.*

```sh
BUNDLE="$PWD/build/Phase-10/Clot.app"
plutil -extract CFBundleIdentifier raw -o - "$BUNDLE/Contents/Info.plist"        # local.clot.menubar.preview10
plutil -extract CFBundleShortVersionString raw -o - "$BUNDLE/Contents/Info.plist" # 0.11.9
plutil -extract CFBundleVersion raw -o - "$BUNDLE/Contents/Info.plist"          # 119
codesign --verify --strict --verbose=2 "$BUNDLE"
```

- [x] **2.4 Create a private backup directory and back up the two Clot data stores.** Use `umask 077`. Do not follow a symlinked `history.bin`; stop if it is not a regular file. *Executed: baseline had no `preview10` Application Support directory or `history.bin`; the preferences domain was backed up in a private scratch directory and deleted after restoration.*

```sh
STATE_DIR="$HOME/Library/Application Support/local.clot.menubar.preview10"
umask 077
BACKUP="$(mktemp -d "${TMPDIR:-/tmp}/clot-phase13.XXXXXX")"

if [ -e "$STATE_DIR/history.bin" ] || [ -L "$STATE_DIR/history.bin" ]; then
  if [ -L "$STATE_DIR/history.bin" ] || [ ! -f "$STATE_DIR/history.bin" ]; then
    echo "STOP: unexpected history.bin; do not proceed"
  else
    cp -p "$STATE_DIR/history.bin" "$BACKUP/history.bin"
    stat -f 'baseline history: mode=%Sp bytes=%z mtime=%Sm' -t '%Y-%m-%d %H:%M:%S' "$STATE_DIR/history.bin"
  fi
else
  echo "baseline: no history.bin"
fi

if defaults read local.clot.menubar.preview10 >/dev/null 2>&1; then
  defaults export local.clot.menubar.preview10 "$BACKUP/preferences.plist"
else
  : > "$BACKUP/preferences.absent"
fi
```

The History file is `~/Library/Application Support/local.clot.menubar.preview10/history.bin` (file mode 0600, missing bundle directory created 0700; in 0.11.9 the largest valid v1 file was 449,312 bytes). *Current tree (0.12.0): format v2, largest valid store 656,672 bytes; the decoder reads v1 and upgrades it to v2 on the next save, and a v1-only build rejects v2 and starts empty.* The preferences domain is `local.clot.menubar.preview10` (standard `NSUserDefaults` of the app bundle).

- [x] **2.5 Record the baseline without copying raw dumps into the repository.** Record: app bundle metadata and signature; History presence/bytes/mode/mtime (or absent); all values below that differ from defaults; notification authorization/banner state, four alert switches, reminder switch/time (pending reminder requests are not inspectable without private APIs); Launch at Login switch/System Settings entry; current power source, charging state, battery level, and adapter state (needed for C2 and charge-limit hints); any Focus mode that may affect notifications; final-state policy (below). *Executed: History absent; alert switches on, appearance dark, Power refresh 2 s, battery details and percentage on, no reminder key; notification authorization already allowed; baseline restore chosen. System Settings/Focus details were not separately recorded.*

| Preference key | Stored form | Default when absent | Purpose |
| --- | --- | --- | --- |
| `ClotAppearance` | string `system`, `light`, or `dark` | `system` | App appearance; `system` follows macOS |
| `ClotShowPercentage` | Boolean | on | Show percentage in the menu bar |
| `ClotShowBatteryDetails` | Boolean | on | Health/cycles/temperature/estimate row |
| `ClotPowerRefreshSeconds` | string `1`, `2`, `5`, or `10` | `5` | System Load refresh interval while the popover is open |
| `ClotAlertLow` | Boolean | off | Low Battery alert |
| `ClotAlertLimit` | Boolean | off | Charge Limit Reached alert |
| `ClotAlertStart` | Boolean | off | Charging Started alert |
| `ClotAlertStop` | Boolean | off | Charging Stopped alert |
| `ClotAlertThreshold` | string `10`, `15`, `20`, `25`, or `30` | `20` | Low Battery threshold (percent) |
| `ClotDailyReminder` | canonical decimal string: `0`–`1435` = off at that minute; `1440` + minute = on; five-minute grid | `540` = off at 09:00 | Daily Limit Reminder (09:00 on = `1980`; latest 23:55 on = `2875`) |

Launch at Login is not stored in `NSUserDefaults`; it is a `SMAppService.mainAppService` registration held by macOS. Notification authorization is also held by macOS, not in this plist.

*Current tree (0.12.0): the preview adds `ClotMenuBarDisplay` (exact string `icon_percentage`, `icon_only` or `percentage_only`, with legacy `ClotShowPercentage` consulted only as a fallback for migration) and `ClotOnboardingSeen` (boolean), and Settings groups controls under **Appearance & power** and **Menu bar & startup**. The table above describes the recorded 0.11.9 session.*

### Restore and final-state policy

Choose before testing: **baseline restore** unless the owner explicitly prefers test-clean notifications.

- **History:** always restore the backup (or delete the test-created file if there was none). Never merge test samples into baseline History.
- **Defaults:** full backup import restores every preference key, including any notification switches/reminder that were on at baseline. If the owner chooses exact baseline restore and the baseline reminder was on, record that the reminder is restored and will be rescheduled on the next launch. If the owner chooses test-clean notifications and any switch was on at baseline, do not use the full-domain import below: restore History only, leave the switches off, and reapply the non-notification preferences the owner wants in the app (or with `defaults write` while Clot is quit). Launch at Login always ends off after gate D.
- **Authorization and delivered notifications:** cannot be restored by script. The owner changes them manually in System Settings / Notification Center if desired; record the final state.

With all gates complete:

1. Quit Clot normally; confirm no `Clot`/`ClotLimit` process remains. Turn off the reminder and all four alert switches first if they are on and test-clean cleanup was chosen.
2. Ensure Launch at Login is off/unregistered (section 6).
3. Restore with the app quit:

```sh
# Replace BACKUP with the directory created in 2.4; only run with Clot quit.
# The preferences import below is for baseline-restore policy; see the policy above
# if test-clean notification switches were chosen instead.
if [ -f "$BACKUP/history.bin" ]; then
  cp -p "$BACKUP/history.bin" "$STATE_DIR/history.bin"
else
  rm -f "$STATE_DIR/history.bin"
fi
if [ -f "$BACKUP/preferences.plist" ]; then
  defaults import local.clot.menubar.preview10 "$BACKUP/preferences.plist"
else
  defaults delete local.clot.menubar.preview10 2>/dev/null || true
fi
```

4. Verify History and the relevant defaults with the app still quit. Do **not** relaunch merely to verify restoration: launch records and saves a new reading, which would recreate or modify History again. If there was no baseline bundle directory and it is now empty, remove only that empty Clot directory; inspect for leftover `.history.bin.tmp.*` siblings and remove only test-created leftovers.
5. Update the result record's cleanup checklist, then delete `$BACKUP`.

## 3. A. Interactive UI and History QA

**Approval required (Gate A).** This section changes only Clot-local preferences and History, with backup. It does not request notification or login permissions, register a login item, sleep the Mac, change the adapter, or confirm a charge-limit change.

> “I approve Phase 13-A: interactive UI/History QA on `build/Phase-10/Clot.app` (0.11.9), including opening and quitting Clot, Clot’s normal read-only charge-limit check when the popover opens, changing Clot’s local settings during the test, running Clear History on backed-up test History, and restoring the backed-up History and defaults afterward.”

Complete section 2 first. Do not click **Launch at Login** or any notification switch during A. Use a computer-use helper or owner clicks per section 1.

- [x] **A1 Launch and status item.** Launch with `open "$BUNDLE"`. Confirm one Phase-10 process and version 0.11.9. Click the menu-bar status item and confirm the custom popover opens. A plain text menu is a failure fallback, not a normal view. *Executed: popover opened from the status item.*
- [x] **A2 Menu bar.** With Show Percentage on, the status item shows the fresh level beside a drop, or a bolt while charging. Hover/accessibility should match the current state. A stale/unavailable reading must show an outline drop and `—`, never the old percentage. *Executed: status item showed 80% beside the drop icon.*
- [x] **A3 Popover rows and actions.** Verify the current battery/charging/power lines, Updated time, health/cycles/temperature row (when details are on), System Load row, Charge Limit row (`Reading…` → `Saved N%` or `Unavailable`), 80%–100% picker, Review…, status/hint line, and footer actions History (⌘Y), Settings (⌘,), Refresh (⌘R), Quit (⌘Q). Refresh updates the reading and starts one fresh limit read; it must not open a change dialog. *Executed: rows, hint, disabled picker, and footer actions observed. The popover Refresh button was not separately recorded; History Refresh was exercised in A12.*
- [x] **A4 Charge-limit hint on AC.** On the supported host (the panel accepts Mac16,12 on macOS build 26C62), with an enabled macOS limit and external power connected, open the popover and wait for the read to settle. Expect **`Unplug to change your limit`**; the picker and Review… are disabled. On any other Mac, or with no enabled/readable limit, the read fails closed: expect **`Couldn’t read charge limit · Try Refresh`**, not the AC hint. Record the host and power state so the expected copy is unambiguous. *Executed: exact hint `Unplug to change your limit` observed; picker and Review… disabled.*
- [ ] **A5 Loading / unavailable / blocked copy.** `Reading…` on the limit row and `Checking the configured limit…` in the status line may be visible only briefly while a read is in flight; record what was actually seen. `Check charge limit in System Settings` applies only after an abnormal blocked review exit. Do not induce that state (do not kill `ClotLimit`, alter its bundle, or manufacture an abnormal exit); if it is not naturally observed, record “not observed live; code-reviewed copy only.” *Not observed live: loading/unavailable copy was not caught; the blocked abnormal-review copy was not observed live and remains code-reviewed only.*
- [ ] **A6 Retry and freshness hints.** Observe only if a real unavailable/retry state occurs naturally. Do not inject faults. Expected mapping from `presentation.blood`/`state.blood` (offline-verified): fresh automatic = no hint; fresh manual = `Manual refresh only`; unavailable automatic with retry armed = `Reading unavailable — retrying automatically`; unavailable automatic with no retry armed (including a fired retry read in flight) = `Reading unavailable — refresh to retry`; unavailable manual = `Manual refresh only — reading unavailable`. Otherwise mark “not observed live; offline-verified.” *Not observed live: retry and error hints were not naturally triggered; offline tests cover the mapping.*
- [x] **A7 History window and pickers.** Open History. Verify title `History`, range picker **6H / 24H / 7D / 30D**, metric picker **Battery / Power**, 72-bar chart, top stats (LOW/HIGH/LATEST OBSERVED or AVERAGE LOAD/PEAK LOAD/EST. RUNTIME), and axis captions (`6h ago`/`3h ago`, `24h ago`/`12h ago`, `7d ago`/`3d 12h ago`, `30d ago`/`15d ago`, ending `Now`). Exercise all four ranges in both metrics. A fresh launch starts at 6H/Battery; picker changes survive closing/reopening the window during the session but reset on relaunch. Missing intervals stay gaps; no invented bars. *Executed: all four ranges switched in both metrics; chart accessibility summaries, stats, and captions observed.*
- [x] **A8 Footer, legends, and tooltips.** First footer note reads **`History is kept for 30 days.`** Second note reads `Gaps show when no readings arrived.` (Battery) or `Runtime needs 10+ min and 3% drop.` / `Runtime uses recent battery drain.` (Power). Legends are Battery level/Charging or Average load/Peak load; the Power view shows an `N readings` count. Hover a bar: tooltips like `Battery level: 80%, 2 min ago`, `Charging: 80%, 2 min ago`, or `System load: … average, … peak. Last sample … ago.` Older tooltips such as `2d 3h ago` are observable live only if baseline/test History already spans days; otherwise record “not observed live; offline-verified.” Check that footer text and buttons do not truncate or overlap. *Executed: footnotes, legends, stats, tooltips and power snapshot observed with no truncation or overlap. Day-scale tooltips were not observed live (History spanned under an hour); offline-verified.*
- [ ] **A9 Settings, appearance, and Power refresh.** Settings shows `Version 0.11.9`. Change Appearance System/Light/Dark; popover, Settings, History, and dialogs update immediately, and System follows macOS again. Change Power refresh among 1s/2s/5s/10s (default 5s) and confirm the choice persists locally (restore baseline later). Toggle Show Percentage and Show Battery Details off/on and confirm the menu bar and detail row follow. Opening Settings or changing appearance must not register a login item or request notification permission. Only observe the Launch at Login row in A. *Partial: Settings opened showing Version 0.11.9 and all rows; Notifications opened from Settings. Appearance, Power refresh and Show toggles were not changed live (baseline preserved); Launch at Login was observed only.*
- [x] **A10 Clear History — Cancel.** With backup verified, click **Clear History…** left of Done. The confirmation title is **`Clear History?`** and the text is **`This removes saved battery and power history from this Mac. Your current reading and preferences are not affected.`** Buttons are `Cancel` (first/default) and `Clear History`. Click **Cancel**. The chart, in-memory data, and `history.bin` (compare size/mtime) are unchanged. *Executed: Escape and Return both left the 136-byte file and chart unchanged (Cancel is the first/default response); buttons were visibly stacked with Clear History above Cancel.*
- [x] **A11 Clear History — Confirm.** Repeat and click **Clear History**. Expect the chart to show `No readings yet` with empty stats and zero bars, the file to be removed (`stat` fails with no file), and the current reading, preferences, power snapshot, cycles, and alert state to remain. New readings start a new History. Do not test the “Could not clear History” error path by changing permissions, running another copy, or filling the disk. *Executed: file removed, directory empty, `No readings yet` / `Clot will plot new battery readings here.`, stats `—`; current reading and preferences remained.*
- [x] **A12 New History after clear.** Click Refresh in History (⌘R) or wait for an accepted battery reading. Confirm a new, smaller sparse `history.bin` appears and the chart shows `History has started` when only one bar exists, then normal bars as readings arrive. The History-range/metric selections and the popover's charge-limit state are unchanged by refresh. *Executed: History Refresh created a new 84-byte file and a one-bar chart (`Battery history for the last 6 hours: one bar, latest 80%`, Updated 19:58).*
- [x] **A13 Save and restart persistence.** With test History from at least two refresh readings (distinct samples can share one five-minute bar; the Power count should exceed 1), record bar(s), top stats, Power readings count/timestamps, and file size/mtime. Quit Clot completely and relaunch. Confirm the popover shows a fresh live reading with a new Updated time, never a restored History value; History restores the earlier bars and readings (the relaunch read may add one new sample). Power snapshot and cycles come from the fresh live reading, not History; runtime is not restored, and range/metric return to 6H/Battery. The pre-first-read stale instant is likely too short to observe; record “not observable” rather than treating its absence as failure. Saved bars must never appear as the current menu-bar/popover percentage. *Executed: the file survived quit and relaunch (84 → 136 bytes, one bucket → two buckets) and History showed two bars; the popover showed a fresh reading and Updated time after relaunch; restored samples never appeared as the live reading. Pre-first-read stale instant was not observable.*
- [ ] **A14 Failure paths are not induced.** Save failure (`History couldn’t be saved.`), Clear History failure alert, corrupt/oversized/symlink/unreadable `history.bin`, and abnormal review/retry failures must not be manufactured by filling disk, changing permissions on the real path, killing helpers, planting files, or editing the binary. Leave them “not run live; offline/static only” unless they occur naturally; if one occurs, stop and record it. The known wall-clock/30-day limitation is not tested by changing the system clock. *Not run live: failure paths were not induced; offline/static evidence only. The wall-clock/30-day limitation was not tested.*
- [x] **A15 Quit and report.** Quit Clot normally when A is finished. Do not restore yet if another approved gate follows; keep the backup and unmodified bundle until the last gate. Record all results in section 9 and perform cleanup when the session ends. *Executed at session end.*

## 4. B. Sleep and wake

**Approval required (Gate B).** Only the owner initiates sleep and wake. The tester cannot continue while the Mac is asleep and must not trigger sleep or synthesize wake notifications.

> “I approve Phase 13-B: a supervised physical sleep/wake test of Clot 0.11.9. I will initiate sleep and wake the Mac myself and record what is shown; the tester must not trigger sleep or power changes.”

- [x] **B1 Preconditions.** Complete section 2. Launch Clot, open the popover, and confirm a fresh reading (note percentage, charging/power state, Updated time). Open History and ensure at least one sample exists in the current five-minute bucket (use Refresh in History if needed); record the bar and `stat` of `history.bin`. Keep the popover or History window open if you want to see it on wake, or note that you will reopen them. *Executed: fresh 80% reading on AC; last occupied pre-sleep bucket 20:20 (sample 20:22:38), `history.bin` 240 bytes.*
- [x] **B2 Owner sleeps the Mac.** Sleep for at least 1–2 minutes. To make a History gap visible, sleep across at least one complete empty five-minute bucket—for example, start shortly after a five-minute boundary and stay asleep past the next boundary (allow roughly 6–10 minutes or longer); a 1–2 minute sleep inside one bucket may merge into the same bar, so no gap is expected and its absence is not a failure. Record sleep start and wake time. Do not use `pmset`, `caffeinate`, or a script to sleep the Mac. *Executed by the owner: sleep about 20:35–20:45 local; the system power log showed maintenance sleep intervals and a final `Wake DarkWake to FullWake` at 20:45:35 local on AC at 80%.*
- [x] **B3 Wake and observe.** Wake and sign in if required. Immediately check the status item and open the popover/History. If a stale or retrying state is visible, it must show an outline drop/`—`/unavailable and the appropriate hint, never the pre-sleep percentage as current. The transition is normally fast, so “stale state too brief to observe” is a valid observation; record exactly what was seen. End state must be a fresh reading with Updated time after wake. *Executed: the Clot process stayed alive; the popover after wake showed a fresh `Updated 20:48`, 80%, Not charging, external power. A stale/retrying state was too brief to observe.*
- [x] **B4 No stale current value.** Confirm no pre-sleep percentage, charging state, Updated timestamp, power snapshot, cycles, or runtime estimate is presented as current after wake. A partial reading may retain independently valid external power but not the old percentage. *Executed: no pre-sleep reading or timestamp was shown as current; the power snapshot and cycles were live.*
- [x] **B5 History gap and wake sample.** Reopen History if closed. Confirm pre-sleep bars remain, a new post-wake sample appears near `Now`, and the sleep interval remains an empty gap when it spans a full five-minute bucket (no interpolated bars). If the sleep was too short for a gap, record that. Check `history.bin` mtime/size after wake; an accepted wake reading should save a new snapshot. *Executed: buckets 20:25, 20:30, 20:35 and 20:40 were empty between the 20:20 and 20:45 buckets; the post-wake bucket held sample 20:45:35; `history.bin` was updated at 20:45:35 (240 → 292 bytes); no interpolated bars.*
- [ ] **B6 Runtime trend reset.** `Est. Runtime` must not survive sleep. If a valid runtime estimate was actually displayed before sleep, confirm it disappears/becomes `—` after wake until a new session earns 10 minutes and a 3% drop. If no estimate was displayed beforehand, record “not observable; offline-verified.” *Not observable: no runtime estimate existed before sleep; runtime reset remains offline-verified.*
- [x] **B7 Limits of this test.** This exercises the normal sleep → wake path only. The 0.11.9 awake-wake rule (wake received while already awake, missed sleep notification, armed-retry cancellation) cannot be synthesized through public APIs and a missed sleep notification cannot be forced; record those as offline-only unless they occur naturally. Cleanup: quit Clot normally; no persistent state beyond History/preferences (covered by section 2). *Recorded: normal sleep → wake path only. The awake-wake, missed-sleep-notification and armed-retry rules were not triggered and remain offline-only.*

## 5. C. Notifications

**Approval required (Gate C1).** Owner clicks every macOS permission prompt and makes System Settings changes. C1 does not include adapter plug/unplug, sleep/wake, login item, or charge-limit writes.

> “I approve Phase 13-C1: real notification permission prompts and manual System Settings changes for Clot, scheduling and observing a daily reminder while Clot is closed, and observing battery alerts that occur naturally. No adapter plug/unplug, sleep/wake, login-item or charge-limit change is included.”

**Separate approval required for Gate C2** (physical power change only for charging alerts):

> “I approve Phase 13-C2: plugging/unplugging the power adapter solely to observe Charging Started/Stopped alerts (and a naturally occurring low-battery crossing) while Clot 0.11.9 is running, with no charge-limit change or SMC/PowerUI access, and returning the adapter to its starting state.”

Some checks cannot be forced. The reminder picker only offers five-minute steps, so choose the next reachable slot (ideally 1–2 minutes ahead; if it is less than a minute away, use the following slot). Authorization may already be decided from a prior install, so a fresh prompt may not appear. Battery alerts require real crossings, and the first reading/launch/wake or a preference change only establishes a silent baseline; enabling an alert never replays the current state. Record exactly what occurred.

### C1 steps

- [ ] **C1.1 Baseline notification state.** Complete section 2. In System Settings → Notifications → Clot, record whether Clot is listed and the current Allow Notifications/banner/alert settings; record Focus state. In Clot's Notifications window, record the four alert switches, threshold, reminder switch/time. Before testing, turn off any switch that is on and record that baseline. Pending `clot.daily` requests are not inspectable from outside; do not use private APIs or Console. *Partial: the four alert switches (on at baseline), default threshold, and reminder off at 09:00 were recorded, and authorization was already allowed; the System Settings listing and Focus state were not separately recorded. The four switches were left at their baseline on during the reminder test.*
- [x] **C1.2 Open Notifications.** Settings → Notifications… opens a window titled `Clot` with heading `Notifications`. Status text is one of: `Turn on an alert to request permission.` (not determined), `Notifications allowed by macOS.` (authorized, alerts enabled), `Banners are off in System Settings.` (authorized, alerts disabled/provisional), `Blocked in System Settings.` (denied), `Checking macOS permission…`/`Waiting for macOS permission…`, or `Check notifications in System Settings.` / `Notification status unavailable.` for errors. All four switches and the reminder start off; low threshold defaults to 20%. *Executed: the Notifications window opened from Settings and showed `Notifications allowed by macOS.`; the four event alert switches were already on at baseline and the reminder was off.*
- [ ] **C1.3 Permission prompt — Allow path.** Toggle `Low Battery` on so macOS requests permission. The owner chooses **Allow** or **Don’t Allow** on the system prompt; automation must not answer it. On Allow, the app status should update to `Notifications allowed by macOS.` (or `Banners are off in System Settings.` if banner/alert style is disabled). If no prompt appears, the authorization was already decided; record that and proceed from the observed status. *Not run: authorization was already granted before the session; no fresh macOS prompt appeared and TCC was not reset.*
- [ ] **C1.4 Permission prompt — Deny, then allow manually.** If the owner chooses **Don’t Allow**, confirm `Blocked in System Settings.` Then open System Settings → Notifications → Clot, enable notifications manually, return to Clot (close and reopen Notifications if needed), and confirm the status becomes allowed (or banners-off). This verifies both blocked and recovered states. Do not script or reset TCC. *Not run (no prompt or deny path exercised).*
- [x] **C1.5 Schedule the daily reminder.** For the delivery test, status must be `Notifications allowed by macOS.` (if it says `Banners are off in System Settings.`, enable Clot's alerts/banners in System Settings first) and all four event alerts must be off. Choose the next reachable five-minute slot at least 1–2 minutes ahead. Toggle `Daily Limit Reminder` on. Expect the detail line to move from `Scheduling your reminder…` to **`Scheduled, even when Clot is closed.`** Record any other text (`Allow Clot in System Settings.`, `Turn off and on to request access.`, `Schedule failed. Turn off and on to retry.`). Confirm changing the time while enabled replaces the schedule and keeps the switch on. *Executed: set 20:20 on 25 December and toggled on; detail showed `Scheduled, even when Clot is closed.`; stored value 2660. The four event alert switches stayed on at baseline, and replacing the time while enabled was not tested.*
- [x] **C1.6 Deliver while Clot is closed.** Quit Clot completely (confirm no Clot process). Keep the Mac awake and display on; do not change Focus silently. At the scheduled local time, wait a few minutes and observe the banner and Notification Center. Expect title **`Review your charge limit`** and body **`Open Clot to check your saved limit and decide whether to change it.`**—no battery percentage or saved limit in the text. If Focus delays or withholds the banner, record that and check Notification Center; do not claim delivery from the schedule status alone. *Executed: Clot quit completely at about 20:16:19; at 20:20:00 the system log showed `clot.daily` accepted and presented as a banner with no Clot process running, and Notification Center showed the expected title and body with no percentage or limit.*
- [x] **C1.7 Relaunch and confirm persistence.** Relaunch Clot and reopen Notifications. Confirm the reminder switch is still on at the chosen time and reports `Scheduled, even when Clot is closed.` (or record a failure). *Executed: after relaunch the reminder was still on at 20:20 with `Scheduled, even when Clot is closed.`*
- [ ] **C1.8 Cancellation check (preferred, optional if time is short).** With Clot running, status `Notifications allowed by macOS.`, and delivery working, choose a second reachable slot at least 5 minutes ahead; keep the reminder on until it reports `Scheduled, even when Clot is closed.` Then turn the reminder off before that slot, confirm the detail returns to `A daily prompt to check your charge limit.`, quit Clot completely, and wait past the slot (plus a couple of minutes). No banner should arrive. If time does not allow this, record “pending removal not observed live; UI and offline cancellation only.” *Not waited live: turning the reminder off returned the detail to `A daily prompt to check your charge limit.` (stored value 1220, 20:20 disabled); pending removal was not observed past a future slot; UI and offline cancellation only.*
- [ ] **C1.9 Natural battery alerts only.** Do not force a crossing or falsify one. With the relevant switch on *before* the event: *Not run: the battery held at 80% on AC with the saved limit at 80% and reported Not charging; no low-battery crossing or coherent charging transition occurred, and no adapter plug/unplug was performed. Offline and simulated tests cover the trigger logic.*
  - **Low Battery:** threshold 10/15/20/25/30%; needs a downward crossing to or below the threshold on battery power after a baseline, once per descent (rearms at threshold + 2 or on AC). If the level naturally crosses and the switch is on, expect banner title `Low battery`, body `N% remaining. Connect your Mac to power.` If the crossing also stops charging, the body ends `Charging stopped.` instead, and only one banner is sent. Otherwise mark **Not run**.
  - **Charge Limit Reached:** requires an enabled supported limit read this session (open the popover after launch/limit change to let Clot read it) and an upward crossing to that limit while charging, with the switch on. Expect banner title `Charge limit reached`, body `Last checked limit: L%. Battery is at N%.` (or `Last checked limit: L%. Charging stopped.` if charging also stopped). The alert reports the observed level and last checked limit, not proof of cutoff. If the owner already has a limit enabled and naturally approaches it, observe; otherwise **Not run**. Do not change the limit in this plan.
  - Record the one-banner-per-reading rule; a single reading never yields two banners. Any forced test failure is out of scope.
- [ ] **C1.10 Cleanup after C1.** Turn off all four alert switches and the reminder; verify off in the window. Quit Clot. Manually remove test banners from Notification Center. Record the final notification authorization state; the owner may change it in System Settings (it cannot be programmatically returned to “not determined”). Follow section 2's chosen defaults final-state policy. *Partially executed under baseline restore: the reminder was switched off and Clot quit; the alert switches and other defaults were restored to the baseline policy (the switches were on at baseline). The delivered Clot notification was left in Notification Center for the owner to dismiss manually; authorization was already allowed and is unchanged.*

### C2 steps — adapter plug/unplug only

- [ ] **C2.1 Preconditions.** Obtain Gate C2 approval. Record starting adapter state and battery level; permission must be allowed and Clot running with a fresh baseline. Turn on `Charging Started` and/or `Charging Stopped` only; all other switches/reminder stay off. If the battery is full or macOS reports Full/Not charging, `Charging Started` may not occur; record conditions rather than claiming a failure. *Not run: no adapter plug/unplug experiment was performed.*
- [ ] **C2.2 One transition at a time.** Unplug or plug the adapter as approved, wait several seconds, and observe. `Charging stopped` (title) with body `Battery is at N%.` is expected once when coherent charging transitions to not charging (including unplugging, or a stop while still plugged in). `Charging started` with the same body format is expected once when coherent charging begins. Pause between transitions; do not flip the adapter repeatedly. If a transition also triggers Low Battery or Charge Limit Reached, the low/limit banner takes precedence and its body may say `Charging stopped.`; only one banner is sent for that observation. No charge-limit setting is changed. *Not run.*
- [ ] **C2.3 Return to starting state.** Restore the adapter to its original plugged/unplugged state and record the final power/charging state. Turn the alert switches off and clean up as in C1.10. *Not run; the adapter was never changed.*

## 6. D. Launch at Login

**Approval required (Gate D).** Registration creates a real login item in macOS Service Management. Choose whether the optional logout/restart startup check is included.

> “I approve Phase 13-D: registering and then unregistering Launch at Login for the unchanged `build/Phase-10/Clot.app`, observing System Settings, and restoring it to off. Logout/restart startup check: YES / NO.”

- [x] **D1 Preconditions.** Complete section 2. The app must stay at its stable absolute path `$REPO/build/Phase-10/Clot.app` (where `$REPO` is this checkout); it is ad-hoc signed (`local.clot.menubar.preview10`, 0.11.9/119). Do not rebuild, replace, or move the bundle while registered—the ad-hoc signature and registration identity can change. Quit other copies. Launch Phase-10. Open Settings and record the Launch at Login switch and any guidance; opening Settings only reads status. In System Settings → General → Login Items & Extensions (called Login Items on older macOS), record whether Clot is listed or needs approval. Do not run `sfltool dumpbtm` (private and heavy). *Observed: Settings showed Launch at Login disabled with `Clot isn’t listed in Login Items.` and guidance, both from the build path and from a temporary `/Applications/Clot Preview.app` copy; `SMAppService.mainAppService.status` returned NotFound (3) in both locations. The System Settings listing was not separately recorded.*
- [x] **D2 Start from off.** If Launch at Login was already on at baseline, use the same toggle to turn it off first and confirm off/removed; record the baseline change. Otherwise confirm it is off and no Clot entry is enabled. *Confirmed off/not listed (NotFound); no toggle was available or used.*
- [ ] **D3 Register.** Toggle Launch at Login on. A confirmed result normally shows the switch on with no alert. If macOS needs approval, Clot may show `Launch at Login needs approval` and the Settings window shows the switch unchecked/disabled with guidance `Approve Clot in Login Items to turn it on.` and an `Open Login Items…` button. Open Login Items from that button (or System Settings), enable/approve Clot manually, return to Clot Settings, and verify it becomes on (close/reopen Settings if the window did not refresh). If `Clot isn’t listed in Login Items.`, an unknown status, or an unconfirmed/failed alert appears, record the exact alert; do not retry blindly. No automatic retry is expected; do not use root or private APIs. *Not run (blocked): the switch was disabled with `Clot isn’t listed in Login Items.`; no registration or approval occurred.*
- [ ] **D4 Verify registration.** In System Settings → General → Login Items & Extensions (or Login Items), confirm an entry for Clot is present and enabled (record the exact label shown). Confirm Clot Settings shows the switch on and no approval/unknown guidance. Record whether the system required approval. *Not run.*
- [ ] **D5 Full startup (only if approved YES).** Quit Clot completely, save/close other work, then log out or restart and sign back in. Do not schedule or automate this. After login, confirm Clot appears in the menu bar without a manual launch, has a fresh reading, and there is only one copy. If the system still requires approval or Clot does not start, record the exact state; no workaround. If approval was NO, mark startup **Not run**; registration/removal alone is partial verification of the roadmap item. *Not run.*
- [ ] **D6 Removal.** In Clot Settings, toggle Launch at Login off (or remove it in System Settings, recording which path was used). Expect the switch off and no alert. Return to System Settings (Login Items & Extensions, or Login Items) and confirm the Clot login item is removed or disabled as appropriate; return to Clot Settings and confirm off/no guidance. If removal fails or is unconfirmed, stop and ask the owner to remove it manually in System Settings; verify and record. Do not leave the Mac with a registered test login item. *Not run: no login item was created and nothing needed unregistering. Blocker: the bundle is ad-hoc signed with no team identifier, and `security find-identity -v -p codesigning` reported 0 valid identities. The temporary `/Applications` copy was removed. This item needs a valid code-signing identity / Developer ID-signed build (Phase 18) or further investigation.*

## 7. E. Live resource profile

**Approval required (Gate E).** This launches the already-built app, opens/closes the popover, temporarily changes Power refresh, and samples the running process read-only. It authorizes no `sudo`, `powermetrics`, system sleep, permission prompt, login registration, adapter change, or charge-limit operation.

> “I approve Phase 13-E: live idle and active profiling of Clot 0.11.9 using read-only `ps`, `stat`, optional `top`, and optional `sample` (redacted), including opening/closing the popover, Clot’s normal read-only charge-limit check, and temporarily changing Power refresh. No `sudo`, `powermetrics`, system sleep, permission, login-item, or power-state changes.”

### Code-checked design facts

These set expectations; they do not replace measurement.

- **Monitor:** `state.blood`/`platform.blood` refresh on the public IOPS run-loop source, one read at launch, and one on wake. With a fresh reading and no power event, no monitor timer is scheduled while the popover is closed. A coalesced source event uses a one-shot dispatch timer; failed/unavailable completions arm at most two retries (5 s, then 30 s), stopped by success, sleep, or quit. `surface.blood` never polls the charge limit while idle.
- **Charge-limit read:** opening the popover or manual Refresh starts one bounded `ClotLimit --read` child (`surface.blood`, `experimental/panel/request.blood`, `main.blood`). Repeated requests share an in-flight read; the child bounds the private call at 8 s and the parent stops waiting after 10 s. No dialog or change runs on this path. It is not a periodic idle task.
- **Active System Load timer:** `live_power.blood` schedules one chained selector (`clotPowerTick:`) only while the popover is shown, at the configured 1/2/5/10 s interval (default 5 s). Closing the popover cancels it (`clotPowerStop:` on `NSPopoverWillCloseNotification`). A tick reads System Load, updates only that label, and never starts a child, changes History, or refreshes the review deadline.
- **History sampling:** `history.blood` records only accepted battery observations (valid 0–100% with nonzero wall time) and System Load at those events. The faster popover timer never adds samples. The History window's Refresh starts a normal manual reading; viewing the window alone does not create a timer.
- **Reminder:** `notifications.m` submits one repeating `UNCalendarNotificationTrigger` with identifier `clot.daily`; Notification Center owns delivery, including while Clot is closed. There is no app timer for it.
- **History memory:** `HistoryData` is one fixed-size heap allocation. In the recorded **0.11.9** session it was **346,144 bytes** (about 338 KiB / 346 KB), verified then from the field layout and `size_of`: battery `History` 207,368 bytes (8,640 × 24-byte buckets + 8-byte newest timestamp), load `LoadHistory` 138,248 bytes (8,640 × 16-byte buckets + 8 bytes), and embedded session `RuntimeSession` 528 bytes (32 × 16-byte runtime buckets + 16 bytes of latest state). *Current tree (0.12.0): `HistoryData` is **484,392 bytes** — the same 207,368 + 138,248 + 528 plus `CapacityHistory` 138,248 bytes (8,640 × 16-byte capacity buckets + 8-byte newest timestamp); the timestamps are inside those section totals.* It is allocated on first accepted reading or successful startup restore and never per sample. Restore reads through a temporary 1 MiB buffer and runs only once at startup when a saved file exists. Each accepted reading encodes and immediately saves the whole snapshot (no debounce); in 0.11.9 the transient encoded buffer was at most **449,312 bytes** (32-byte header + 8,640 × 28 + 8,640 × 24, format v1), while the real file is normally sparse because unoccupied buckets are omitted. *Current tree (0.12.0): format v2, transient encoded buffer at most **656,672 bytes** (32-byte header + 8,640 × 28 + 8,640 × 24 + 8,640 × 24).*

### Recorded offline codec evidence (not live profiling)

*Historical note: this benchmark covers the 0.11.9 **format v1** codec only. The current 0.12.0 tree writes format v2 (capacity records, 656,672-byte maximum) and has no recorded codec benchmark.*

On a synthetic full 30-day store (8,640 battery + 8,640 load buckets, 449,312 bytes) in an offline release benchmark on Apple silicon, 0.11.9 kept format version 1 and byte-identical output while medians improved as follows: encode about 2.7 ms → 0.16 ms (roughly 16–17×), decode about 2.7 ms → 0.25 ms (roughly 11×), and CRC-32 about 2.6 ms → 0.11 ms (roughly 24×). Encode and CRC used about 51 KB of stack; decode's pre-existing roughly 700 KB stack use under ASan is unchanged. At plan time no live CPU, memory, or energy profiling had been done; the 25 December 2026 session added short idle and active samples (metrics table below and [section 9](#9-execution-record)), which do not replace the offline codec evidence.

The temporary harness was not committed and is not a repository command. Reproduce it only in a private temp directory: stage copies of `battery.blood`, `history_model.blood`, `load_model.blood`, `runtime_model.blood`, `estimate_model.blood`, and `history_store.blood` with a tiny `package.blood`; build release with Blood 0.0.22 (no AppKit, IOKit, or file I/O); fill all 8,640 buckets in each ring synthetically; warm up 20 iterations; time 1,000 full encodes and 1,000 decodes with a monotonic timer while retaining outputs in a small rotating buffer so work is not elided; verify byte/data hashes match the old revision; repeat process runs and report medians. Treat the numbers as recorded offline evidence until re-run, not as proof of app-level CPU, memory, or energy use.

### Live measurement procedure

Executed in part on 25 December 2026: E1 idle and E2 active at the baseline 2 s interval were sampled read-only with `top` and `ps`; E3 (1 s) and E4 (post-close idle) were not run, and the baseline interval was left unchanged. The steps below are kept as the runbook.

Complete section 2 first. Do not run `caffeinate` or change Energy Saver; keep the Mac awake manually and discard/restart a run if it sleeps or the display turns off. Use the same adapter/power state throughout, and record any natural power-source change.

1. Launch the unchanged Phase-10 bundle and confirm exactly one process. Discover the PID (never by username or serial):

```sh
pgrep -fl 'Phase-10/Clot\.app/Contents/MacOS/Clot$'
PID="$(pgrep -f '/Phase-10/Clot\.app/Contents/MacOS/Clot$' | head -n 1)"
ps -o pid=,etime=,%cpu=,rss=,vsz=,thcount=,comm= -p "$PID"
```

2. Sampling loop (13 samples = 60 s; use 25 samples for 120 s). `rss`/`vsz` are KB and `thcount` is threads. `ps %cpu` is a decaying average, not an instantaneous counter; optional `top -l 2 -s 1 -pid "$PID"` gives a second view (read the second sample). `sleep` here only paces the loop.

```sh
for i in $(seq 1 13); do
  date '+%H:%M:%S'
  ps -o pid=,etime=,%cpu=,rss=,vsz=,thcount= -p "$PID"
  stat -f 'history bytes=%z mtime=%Sm' -t '%H:%M:%S' \
    "$HOME/Library/Application Support/local.clot.menubar.preview10/history.bin" 2>/dev/null \
    || echo 'history absent'
  sleep 5
done
```

3. **Idle (closed).** Close popover, Settings, Notifications, and History. Let launch settle (about 10 s), record the first History `stat`, then sample for 60–120 s. No clicks, manual refreshes, or power changes. If the percentage/power state changes naturally, note the time; such a change is a legitimate accepted-reading save. After settling, `pgrep -fl 'Phase-10/Clot\.app/Contents/MacOS/ClotLimit$'` should return nothing.
4. **Active, default 5 s.** Open the popover (owner click or a working computer-use helper), wait for the initial charge-limit read to settle, record the History `stat`, then sample for 60 s with the popover left open and no manual refresh. The owner signals when it is open and keeps it open. No `ClotLimit` child should remain after the initial read settles.
5. **Active, 1 s.** Open Settings → Power refresh → `1s`; Settings closes the popover. Reopen the popover, wait for the limit read to settle, record `stat`, and sample for 60 s. The 1 s timer updates System Load only; `history.bin` should not rewrite every second. At the end, close the popover and optionally sample 30–60 s to confirm return to idle. Restore the starting interval (default 5 s) through Settings/backup.
6. **Optional (redacted) call stacks.** If `sample` works without elevation, `sample "$PID" 5 -file "$BACKUP/sample-idle.txt"` is read-only output. If it asks for privileges or fails, record “unavailable” and do not use `sudo`. Do not commit the raw file. No `log show`.

### Metrics table (recorded)

The table was a template in the plan; filled results from the 25 December 2026 session are below. Raw samples stayed private; only ranges and counts are kept.

| Run | Setup | Duration / samples | CPU % (median; min–max) | Memory | Threads | History size/mtime observations | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| E1 idle, popover closed | settled, no interaction | `top -l 7 -s 4 -pid` (7 samples, 4 s apart); `ps` at elapsed 13:06 | 0.0% on all 7 samples | `top` MEM ~56M; `ps` RSS 100,608 KB | 6 (first transient sample 13) | `history.bin` mtime stable; no rewrites | No periodic CPU elevation observed |
| E2 active, 2 s | popover open, baseline Power refresh 2 s | `top -l 5 -s 3 -pid` (5 samples, 3 s apart) | 0.0% on all 5 samples | `top` MEM 54–56M; `ps` RSS 100,992 KB | 6 | `history.bin` mtime unchanged during active ticks after the initial open reading | System Load label changed (4.8 → 5.8 → 7.4 → 10.5 → 7.2 → 6.5 W), confirming the timer was active |
| E3 active, 1 s | — | Not run | — | — | — | — | Power refresh was not changed from the baseline 2 s |
| E4 post-close idle | — | Not run | — | — | — | — | No separate post-close idle run |

Energy was not quantitatively measured: no `sudo`, `powermetrics`, SMC or private diagnostics were used, and Activity Monitor's Energy tab was not read. These short samples do not prove leak freedom or long-term stability, and there is no pre-0.11.9 live baseline.

### What counts as pass or needs investigation

No numeric CPU/energy threshold is invented here; record actual values and compare runs.

- **Pass indicators:** idle `ps %cpu` samples are at or near `0.0` between power events; no periodic CPU elevation is visible in the samples while closed; RSS is stable with no monotonic growth across the sample after settling; thread count is steady; no unexplained History rewrites or lingering `ClotLimit` child while closed; the 1 s timer does not rewrite History each tick; closing the popover returns behavior toward idle. (Five-second `ps` samples can miss sub-second work; that limit is recorded, not hidden.)
- **Needs investigation:** repeatable non-zero idle CPU with no power event; regular `history.bin` mtime changes while closed with a stable reading; monotonic RSS growth or rising thread count across samples; History rewritten on System Load ticks; CPU remaining elevated after close. Re-run once before calling a regression; one short sample is not proof of a leak or a long-term stability result.
- **What this cannot establish:** no root/`powermetrics` and no SMC/private APIs are allowed, so package/CPU energy cannot be measured quantitatively. The owner may optionally read Activity Monitor's Energy tab manually and record a qualitative observation, but that is not a numeric energy measurement. There is no pre-0.11.9 live baseline, so E measures current behavior and does not prove a live before/after CPU/memory/energy reduction; that claim rests only on the offline codec benchmark. Short samples do not prove long-term leak freedom, and `ps` cannot count wakeups. Record these limits with the result; leave the roadmap energy item open or explicitly partial unless the owner accepts the available evidence.

## 8. F. Plugged-in charge-limit investigation

**Executed 25 December 2026 as a desk-only cross-check.** No live read, write, child-process trial, or charge-limit change was run. The investigation is [plugged-in-charge-limit.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/plugged-in-charge-limit.md); its decision is **not verified; keep the unplugged requirement.** The roadmap item is checked as investigation complete with that caveat.

**Plan text: no live work is performed here.** The separate investigation is [plugged-in-charge-limit.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/plugged-in-charge-limit.md); if that file is absent when executing this plan, stop and ask the owner—do not infer its conclusions. *Executed as a desk-only cross-check with no live plugged-in work; see [section 9](#9-execution-record).*

Current offline decision and code facts: the saved-limit panel remains gated on battery power (`experimental/panel/power.blood`), the popover shows `Unplug to change your limit` while on AC, and Phase 12.5 added no discharge command. The Phase 8.5 AC observation is evidence about a stop at 80%, not proof that changing a limit while plugged in is safe. This plan authorizes no plugged-in picker confirmation, no charging write, no SMC access, and no PowerUI diagnostic.

> “I approve Phase 13-F as a desk-only cross-check of `docs/plugged-in-charge-limit.md`; it authorizes no plugged-in trial, charging write, SMC or PowerUI diagnostic.”

Any future live plugged-in trial needs a new written procedure and fresh explicit approval; approval text for A–E cannot be reused. The current unplugged requirement stays until that separate investigation is verified and accepted.

## 9. Execution record

Executed with explicit owner approval on 25 December 2026, roughly 19:43–20:50 local. Only redacted facts are recorded; no raw logs, backups, defaults dumps, or identifying screenshots are included. The plan in sections 1–8 was prepared before execution and is kept as the runbook reference.

### Session

| Field | Value |
| --- | --- |
| Date / local time range | 25 December 2026, roughly 19:43–20:50 local |
| Tester (role or initials; no usernames) | Owner-assisted supervised session; owner performed clicks, sleep/wake and confirmations; the tester recorded observations |
| Bundle | `build/Phase-10/Clot.app` — 0.11.9 (119), `local.clot.menubar.preview10`, ad-hoc signed |
| Mac model / macOS version and build | Mac16,12, Apple M4, macOS 27.3 (26C62) |
| Approvals recorded | Owner explicitly approved the full supervised session on 25 December 2026 (scope: launch preview; interactive UI/History and clear; live profiling; real notification permission/reminder; Launch at Login on/off; owner-assisted sleep/wake and optional plug/unplug; no charge-limit writes; no SMC/root/private diagnostics; cleanup). Exact wording is not reproduced here. Gates exercised: A, B, C1, E and desk-only F. C2 and D registration were not run. |
| Final-state policy | Baseline restore |
| Offline pre-check | `./menubar/build.sh --test` passed: 39 menu/state and presentation, 36 panel, 189 preview, 12 policy in development and release; native notification fake, History file bridge, and 38 charge-status cases passed. |

Baseline before testing: no `preview10` Application Support directory or `history.bin`; the defaults domain had the four event alert switches on, appearance dark, Power refresh 2 s, battery details and percentage on, and no daily reminder key. An older Phase-10 process was running from the build path and was quit for the session with owner approval. Notification authorization was already granted before the session.

### Results

Use `Pass`, `Partial`, `Fail`, or `Not run`; cite check IDs (for example `A13`, `C1.6`, `D5`).

| Area | Result | Checks / evidence (redacted) | Residual or follow-up |
| --- | --- | --- | --- |
| A. Interactive UI and History QA | **Pass** (executed subset) | A1–A4, A7–A8, A10–A13, A15: popover, AC hint, History ranges/metrics, Clear History cancel/confirm, new file, persistence across relaunch | A5 (loading/unavailable/blocked copy), A6 (retry/error hints), A9 change steps and A14 failure paths not observed or not run live; offline/code review only |
| B. Sleep and wake | **Pass** (normal physical sleep → wake path) | B1–B5, B7: process stayed alive; `history.bin` updated at wake; empty buckets 20:25–20:40 between 20:20 and 20:45; fresh post-wake reading | B6 not observable (no pre-sleep runtime estimate); awake-wake, missed sleep notification and armed-retry cancellation remain offline-only |
| C1. Notification permission and reminder while closed | **Partial** | Authorization already allowed (`Notifications allowed by macOS.`), no fresh prompt; reminder set 20:20, `Scheduled, even when Clot is closed.`, delivered as a banner while Clot was closed; relaunch persisted; reminder switched off | C1.3–C1.4 not run (no prompt, TCC not reset); C1.8 pending removal not waited; C1.9 battery alerts not triggered live; delivered Clot notification left for the owner to dismiss manually |
| C2. Charging alerts (optional) | **Not run** | No adapter plug/unplug; battery held at 80% on AC with the saved limit at 80%, reported Not charging | Live battery-alert triggers remain unverified; offline/simulated tests cover trigger logic |
| D. Launch at Login (registration / startup / removal) | **Blocked / Not run** | Settings showed Launch at Login disabled with `Clot isn’t listed in Login Items.` from the build path and from a temporary `/Applications` copy; `SMAppService.mainAppService.status` returned NotFound (3); ad-hoc signature, no team identifier; `security find-identity` reported 0 valid identities | D3–D6 not run: no registration, approval, logout/restart startup or removal; needs a signed build (Phase 18) or further investigation; temporary copy removed |
| E. Live CPU, memory, energy limits | **Partial / Pass** (short samples) | E1 idle and E2 active at 2 s: CPU 0.0% on all `top` samples; `top` MEM ~56M / 54–56M; `ps` RSS 100,608 / 100,992 KB; 6 threads; no History rewrites while idle or during active ticks | E3 (1 s) and E4 not run; short samples do not prove leak freedom; energy not quantitatively measured; no pre-0.11.9 live baseline; offline codec gain remains separate synthetic evidence |
| F. Plugged-in investigation cross-check only | **Desk-only; complete; not verified** | [plugged-in-charge-limit.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/plugged-in-charge-limit.md): no live read, write, child trial, or charge-limit change; decision "not verified; keep the unplugged requirement" | Any live plugged-in trial needs a new written procedure and fresh explicit approval |

For every Fail or Partial, record check ID, expected copy/behavior, observed copy/behavior, local time, and whether cleanup completed. Attach only synthetic or redacted cropped screenshots if needed. No screenshots were committed for this session.

#### A — Interactive UI and History QA (executed subset: Pass)

- **A1–A3.** The popover opened from the status item; the status item showed 80% beside the drop icon. The popover showed 80%, Not charging, External power connected, Health ≈100%, Cycles 32, Temperature —, live System Load values (4.8 → 5.8 → 7.4 → 10.5 → 7.2 → 6.5 W), the local Updated time, Charge Limit **Saved 80%**, the disabled picker, the hint `Unplug to change your limit`, and footer actions Refresh, History, Settings and Quit. The popover Refresh button itself was not separately recorded; History Refresh was exercised in A12.
- **A4.** On this AC host with the enabled 80% limit, the exact hint `Unplug to change your limit` was observed and the picker and Review… were disabled.
- **A5–A6 (not observed live).** Loading/unavailable copy was not caught live; the blocked abnormal-review copy was not observed live and remains code-reviewed; retry and error hints were not naturally triggered. None of these is claimed as live-verified; offline tests cover the hint mapping.
- **A7–A8.** History opened, and all four ranges (6H/24H/7D/30D) switched in both Battery and Power. Observed accessibility chart summaries included `Battery history for the last 6 hours: 2 bars, latest 80%`, `Battery history for the last 7 days: one bar, latest 80%`, `Battery history for the last 30 days: one bar, latest 80%`, `System load over the last 30 days: 2 readings, average 4.8 W, peak 4.8 W`, and `System load over the last 6 hours: 2 readings…`. Tooltips included `Battery level: 80%, 2 min ago`/`9 min ago` and `System load: … average, … peak. Last sample … ago.`; footnotes read `History is kept for 30 days.`, `Gaps show when no readings arrived.` and `Runtime needs 10+ min and 3% drop.` (with the full tooltip wording); stats, legends and the power snapshot were present with no truncation or overlap observed. A day-scale tooltip such as `2d 3h ago` was not observed live because History spanned under an hour; offline tests cover it.
- **A9 (partial).** Settings opened showing Version 0.11.9, Appearance, Power refresh, Show Percentage, Show Battery Details, Launch at Login, Notifications…, Open Login Items…, and Done. Appearance, Power refresh and Show toggles were not changed live (baseline preserved). The Notifications window was opened from Settings. Launch at Login was observed only (see D).
- **A10.** **Clear History…** opened the native alert titled `Clear History?` with the text `This removes saved battery and power history from this Mac. Your current reading and preferences are not affected.` Buttons were visibly stacked with Clear History above Cancel. Escape closed the alert and left the file (136 bytes) and chart unchanged; reopening and pressing Return also left both unchanged (Cancel is the first/default response).
- **A11.** Confirming Clear History removed `history.bin` (directory empty), showed `No readings yet` / `Clot will plot new battery readings here.` with `—` stats, and left the current reading and preferences in place.
- **A12.** History Refresh after clear created a new 84-byte file and a one-bar chart (`Battery history for the last 6 hours: one bar, latest 80%`, Updated 19:58).
- **A13.** Quit and relaunch: the file survived (84 bytes, one bucket); relaunch recorded a new bucket (136 bytes) and History showed 2 bars (one about 10 minutes old, one 1 minute old). After relaunch the popover showed a fresh reading and Updated time; restored samples never appeared as the live reading. With the same 80% value, the distinction rests on Updated time/freshness and the live power snapshot and cycles. The pre-first-read stale instant was not observable.
- **A14 (not run live).** Save failure, Clear History failure alert, corrupt/oversized/symlinked/unreadable file, and abnormal review were not induced; offline/static evidence only. The wall-clock/30-day limitation was not tested.

#### B — Sleep and wake (normal physical path: Pass)

- **B1–B5.** The owner slept and woke the Mac with Clot running. The system power log showed maintenance sleep intervals around 20:35–20:45 and a final `Wake DarkWake to FullWake` at 20:45:35 local on AC at 80%. The Clot process remained alive. `history.bin` was updated at 20:45:35 (240 → 292 bytes). Decoded buckets: the last pre-sleep occupied bucket was 20:20 (sample 20:22:38), buckets 20:25, 20:30, 20:35 and 20:40 were empty, and the post-wake bucket 20:45 held sample 20:45:35 — a real gap with no invented or interpolated bars. After wake the popover showed a fresh `Updated 20:48`, 80%, Not charging and external power; no pre-sleep reading or timestamp was shown as current.
- **B6 (not observable).** No runtime estimate existed before sleep; runtime reset remains offline-verified.
- **B7.** The awake-wake rule (missed sleep notification, armed-retry cancellation) was not naturally triggered and remains offline-only.

#### C1 — Notifications (Partial)

- **C1.1–C1.2.** Authorization was already granted before the session (the Notifications window showed `Notifications allowed by macOS.`); no fresh macOS prompt appeared and TCC was not reset. The four event alert switches were on at baseline, the threshold was the default, and the reminder started off at 09:00. The System Settings listing and Focus state were not separately recorded.
- **C1.5–C1.7.** Through the UI, Daily Limit Reminder was set to 20:20 on 25 December and switched on; the detail changed to `Scheduled, even when Clot is closed.` and the stored value was 2660 (20:20 enabled). Clot was quit completely at about 20:16:19. At 20:20:00 the system log showed the `clot.daily` request for `local.clot.menubar.preview10` accepted and presented as a banner while no Clot process existed; Notification Center showed the title `Review your charge limit` and body `Open Clot to check your saved limit and decide whether to change it.`, with no battery percentage or saved limit in the text. After relaunch the Notifications window still showed the reminder on at 20:20 with `Scheduled, even when Clot is closed.`
- **Deviations from the plan.** The four event alert switches stayed on at baseline during the reminder test, and replacing the time while enabled was not tested.
- **C1.8 (not waited live).** Turning the reminder off returned the detail to `A daily prompt to check your charge limit.` (stored value 1220, 20:20 disabled). Pending removal was not observed past a future slot; UI and offline cancellation evidence only.
- **C1.9 / C2 (not run).** Battery alerts were not triggered live. The battery stayed at 80% on AC with the saved limit at 80% and reported Not charging; there was no low-battery crossing or coherent charging transition, and no adapter plug/unplug was performed. Offline and simulated tests cover the trigger logic; live battery-alert delivery remains unverified.

#### D — Launch at Login (Blocked / Not run)

- From the build path, Settings showed Launch at Login disabled with `Clot isn’t listed in Login Items.` and guidance. To rule out bundle location, a temporary copy was placed at `/Applications/Clot Preview.app`, its signature verified, LaunchServices refreshed, and launched; the same disabled status continued, so `SMAppService.mainAppService.status` returned NotFound (3) in both locations.
- `security find-identity -v -p codesigning` reported 0 valid identities, and the bundle showed an ad-hoc signature with no team identifier. No registration, toggle, approval, logout/restart startup test, or removal occurred; no login item was created and nothing needed unregistering. The temporary copy was removed. This item needs a valid code-signing identity / Developer ID-signed build (Phase 18) or further investigation; the ad-hoc preview cannot exercise it.

#### E — Live resource profile (Partial / Pass for short samples)

- **E1 idle (popover and History closed).** `top -l 7 -s 4 -pid` reported 0.0% CPU on all 7 samples, MEM about 56M, and 6 threads (first transient sample 13); `ps` reported RSS 100,608 KB at elapsed 13:06. No periodic CPU elevation or History rewrites were seen during the idle window.
- **E2 active (popover open, baseline Power refresh 2 s).** `top -l 5 -s 3 -pid` reported 0.0% CPU on all 5 samples, MEM 54–56M, and 6 threads; `ps` reported RSS 100,992 KB. The System Load label changed (4.8 → 5.8 → 7.4 → 10.5 → 7.2 → 6.5 W), confirming the timer was active, and `history.bin` did not change during active ticks after the initial open reading.
- **Not run or limited.** The 1 s interval test, a separate post-close idle run, Activity Monitor's Energy tab, and any privileged profiling (`sudo`, `powermetrics`, SMC or private diagnostics) were not used. The samples are short and do not prove leak freedom. Energy was not quantitatively measured, and there is no pre-0.11.9 live baseline. The offline codec gains (encode ~16–17×, decode ~11×, CRC ~24×) remain separate synthetic evidence.

#### F — Plugged-in charge-limit investigation (desk only)

- The desk-only investigation is [plugged-in-charge-limit.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/plugged-in-charge-limit.md). No live read, write, child-process trial, or charge-limit change was run. Decision: **not verified; keep the unplugged requirement.** The roadmap item is checked as investigation complete with that caveat.

### Roadmap mapping (Phase 13)

| Roadmap item | Live evidence needed here | Status after run |
| --- | --- | --- |
| Preserve History locally; document/clear it | A10–A13 interactive save, clear, restore | Verified live for the executed subset (A10–A13): Cancel left the file, confirm removed it, Refresh created a new file, and History survived quit/relaunch. Failure paths were not induced (A14). |
| 7-day and 30-day views | A7–A8 all ranges/metrics | Verified live (A7–A8): all four ranges in both metrics, footnotes, legends and stats. Day-scale tooltip not observed live; offline-verified. |
| Measure/reduce CPU, memory, energy | E1–E4; energy limits recorded honestly | Partial: E1/E2 short samples showed 0.0% CPU, `top` MEM ~54–56M and `ps` RSS ~100 MB; E3/E4 not run; energy not quantitatively measured; no pre-0.11.9 live baseline. Item remains open. |
| Sleep/wake recovery, stale readings, missed samples | B1–B7; awake-wake/missed sleep remain offline-only unless natural | Normal physical sleep → wake verified live (B1–B5): empty buckets 20:25–20:40 between 20:20 and 20:45, fresh post-wake reading, no stale value shown as current. Runtime reset and the awake-wake, missed-sleep-notification and armed-retry rules remain offline-only. |
| Real notification permissions, battery alerts, reminder while closed | C1.1–C1.9; C2 optional | Partial: authorization already allowed (no fresh prompt); daily reminder scheduled, delivered as a banner while Clot was closed, and persisted after relaunch (C1.5–C1.7). Battery alerts not triggered live (C1.9; C2 not run); pending removal not waited (C1.8). Item remains open. |
| Launch at Login registration, startup, removal | D1–D6; startup is partial if D5 not run | Blocked / Not run: `SMAppService` returned NotFound (3) in the build path and a temporary `/Applications` copy; ad-hoc signed with no signing identity. No registration, startup, or removal was exercised. Item remains open. |
| Error messages and recovery | A4–A6; A14 failure paths not induced | Partial: the AC hint `Unplug to change your limit` and disabled picker were verified live (A4). Loading/unavailable/blocked/retry hints and failure paths were not observed live; the charge-limit copy changes remain compile-verified and reviewed. |
| Battery temperature source | Desk investigation complete; no live test in this plan | Desk-only complete; unchanged behavior (IOPowerSources `Temperature` plus the em dash). |
| Plugged-in charge-limit safety | F only; remains unverified/open until separately approved and tested | Desk-only investigation complete: **not verified; the unplugged requirement remains.** |

### Cleanup checklist

- [x] Clot and `ClotLimit` are not running.
- [x] Launch at Login was never registered; no login item was created and nothing needed unregistering. The temporary `/Applications` copy was removed.
- [x] Reminder switched off; the four alert switches and other defaults were restored to baseline (the alert switches were on at baseline; there was no baseline reminder key, so no reminder is scheduled).
- [ ] Delivered test notification removed from Notification Center: **left for the owner to dismiss manually** (not programmatically deleted). Final authorization state recorded: already allowed before the session and unchanged; no System Settings change was made.
- [x] No baseline History existed; the test-created History directory and `history.bin` were removed, with no temporary siblings left.
- [x] Defaults restored exactly to baseline, including removing the added `ClotDailyReminder` key and keeping the original alert switches, appearance and Power refresh; Clot was not relaunched after restore.
- [x] Adapter unchanged (C2 not run; no plug/unplug).
- [x] Private backup directory with raw captures deleted; no raw logs, screenshots or backups committed; this record contains no serial numbers, usernames, hostnames, or raw paths.
- [x] Unexpected or blocking states are reported in the results above (Launch at Login blocker; C1 baseline deviations), not hidden.

## 10. Recovery and abort rules

Stop and ask the owner if anything unexpected happens: wrong bundle/version, multiple copies, a dialog you did not expect, a charge-limit confirmation, unexplained charging/power change, a crash/hang, unexpected History rewrite/save failure, an old percentage shown as current after wake, or any request for `sudo`/admin/private APIs.

1. **Do not confirm.** Cancel any Clot review/confirmation dialog; never click “Set to …”. If a native alert is open, Cancel it.
2. **Quit Clot normally.** Use Quit Clot; if it is stuck, the owner may use Activity Monitor/Force Quit. Ensure no `ClotLimit` child remains. Do not reach for `kill -9` first.
3. **Notifications.** Turn the reminder off (this asks Notification Center to remove `clot.daily`) and turn all alert switches off. If the app cannot run, tell the owner to disable Clot notifications manually in System Settings; record that a pending reminder may remain otherwise. Remove delivered test banners manually.
4. **Launch at Login.** Toggle it off in Clot Settings or remove it in System Settings → General → Login Items & Extensions (or Login Items). Verify it is gone. Do not edit Service Management databases, use `sfltool dumpbtm`, or use root.
5. **Power state.** Make no charging or charge-limit writes. If C2 was in progress, the owner may return the adapter to its starting state as approved. If charging behavior looks wrong, check System Settings → Battery → Charging before touching anything; do not repeat a write or invoke SMC/PowerUI diagnostics.
6. **Restore local data.** With Clot quit, restore History and preferences per section 2's chosen policy. If unsure whether a file is baseline or test-created, preserve it privately and ask; do not overwrite blindly.
7. **Notification authorization** cannot be reverted to “not determined” by script. Record its final state; the owner changes it in System Settings if desired.
8. **Close out.** Record partial/not-run results, delete the private backup only after successful restoration, and leave the roadmap item open or partial where evidence is missing. Never broaden a claim beyond what was actually observed.
