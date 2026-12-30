# Clot for the menu bar

Clot shows the battery percentage beside a drop in the Mac menu bar. Click the
drop for charging status, external power and the time of the last successful
reading. **Refresh** requests another sample.
**Quit Clot** ends this session. The keyboard shortcuts are ⌘R and ⌘Q while the
menu is open.

| Display | Meaning |
| --- | --- |
| Filled drop and percentage | Valid battery level from macOS. |
| Outline drop and dash | Clot cannot show a current percentage. Try Refresh. |
| Not charging | macOS reports that the Mac has external power and the battery is neither charging nor full. This does not identify a charge limit or its cause. |
| Discharging | The Mac is running from its battery. This is shown in the ordinary case where macOS reports both charging and charged as false, or in the narrower case where the battery and provider both report Battery Power, the battery is present, Is Charging is false, and Is Charged is genuinely missing. Malformed, missing or conflicting flags remain unknown. |
| Manual refresh only | Automatic power updates are unavailable. Use Refresh or relaunch Clot. |

The standard build is read-only. It uses the public IOPowerSources API. The app has no charging
controls, privileged helper, login item, sleep prevention or SMC diagnostic
entry point. It can run alongside a separate charging manager.

## Build and launch

On an Apple silicon Mac with Command Line Tools, run this from the checkout:

```sh
./packaging/build-local.sh
```

This creates `build/Clot.app`. To build the experimental 0.12.1 preview
instead, use `./packaging/build-local.sh --popover`. The [wrapper](../packaging/README.md)
uses Blood 0.0.22 from your path or verifies a temporary download against
the pinned SHA-256 before extraction. Add `--offline` to require an installed
compiler. No Apple account is needed.

See the [setup guide](../docs/getting-started.md) for the offline `--doctor`
check, troubleshooting, backup and removal. Quit any existing instance before
replacing it. Open the locally built app in Finder. The script never
installs, starts or registers Clot. Its ad-hoc
signature is for local use only. For automatic startup, add a stable copy
under **System Settings → General → Login Items**.

Developers with Blood installed can use `./menubar/build.sh --test` for
isolated checks or `./menubar/build.sh` for the standard build. Temporary
packages share `battery.blood` and `power_sources.blood` with the CLI but
exclude its entry point and tests. Avoid unfiltered root tests: use the scoped
offline suite instead.
## Typography

All menu-bar builds include [Anomaly’s OpenMono](fonts/README.md) Regular and
SemiBold. AppKit loads both fonts from the bundle. Clot uses them for its
status text, menus, battery overview and dialogs. SF Symbols and system-owned
surfaces such as tooltips follow macOS. If a font or alert field is unavailable,
Clot keeps the native styling.

## Phase 10 popover

Build `./menubar/build.sh --popover` for `build/Phase-10/Clot.app` (0.12.1,
build 121, `local.clot.menubar.preview10`). The standard monitor and the
previous previews remain separate targets. Later previews keep the Phase 10
path and bundle identity to preserve your preferences.

Click the menu-bar battery to open the popover. **Refresh** (⌘R) updates the
battery and, outside recovery, requests a fresh configured limit. **Settings** (⌘,) opens the
native settings window. **Quit** (⌘Q) stops the monitor.
The battery icon uses a bolt during charging and a drop during discharge.

- **Saved** is the last successful limit read for this session; it is independent
  of the gauge. Clot does not poll for edits made in System Settings. Refresh
  after changing a setting elsewhere.
- **Reported limit** means macOS returned a percentage outside the picker
  choices. The picker stays empty. The status line compares the reported value
  with the limit registered by macOS. Battery Settings can show 0% for a value
  outside its slider range. See [view-only limits and interrupted reviews](../docs/charge-management.md#when-a-limit-is-view-only).
- **Compare with macOS** checks whether macOS has registered the saved
  limit. On AC at a saved 80%, 85%, 90% or 95%, open the charging guide
  (⌘I) and choose this button. The read-only result replaces the picker
  selection and pauses limit alerts until **Refresh** (⌘R) or reopening
  the popover. A mismatch can reflect a delay. Avoid repeating a change.
- A selection is provisional. **Review…** opens a separate confirmation where
  **Cancel** is the default. Only **Set to …** can request a change.
  If the popover refreshes while you click, Clot ignores clicks from replaced
  controls. Check the selected percentage before choosing **Review…** again.
- When charging has stopped at a saved 80% limit on AC, **Check 80% → 85%…**
  can start a [ten-second check](../docs/charge-management.md#check-80--85-on-ac).
  The panel then asks for confirmation. The change persists after quitting.
- Otherwise, while plugged in, after a successful read, **Open Battery Settings…**
  takes the place of Review. Select **Charging** in macOS to inspect or edit
  the limit. The button sends no percentage or charging command. Clot clears
  the cached limit and selection; reopen the popover for a fresh check.
  If the shortcut fails, open **System Settings → Battery** manually.
- On AC, the status line compares the battery level with the last checked
  limit. At 73% with an 80% limit you might see **Charging · 7 points below
  80%**. Reaching or passing the limit doesn't tell Clot why charging
  continued or stopped. If macOS still reports charging at a saved 80–95%
  limit, open the charging guide (⌘I). Check the charging state again with
  **Refresh**. The percentage can stay the same as charging stops.
- The preview can display [battery pack temperature](../docs/charge-management.md)
  on Mac16,12 / 26C62 when macOS omits the usual reading. It never controls
  charging based on temperature.
- The popover runs a read-only host/OS/arm64 preflight and the child enforces
  the same exact host/build/architecture rule. On any other Mac, macOS build or
  architecture the charge-limit preview is not offered: selection and Review
  stay disabled with non-retry copy saying “Limits unavailable on this Mac or OS” while monitoring continues. Host support is rechecked
  immediately before a confirmed write.
- Outside recovery, opening or refreshing starts a single one-minute window. When it expires,
  refresh and select again. The picker is disabled while plugged in, while a
  reading is missing or stale, when the host/build/architecture is unsupported,
  and after an unconfirmed or abnormal review exit.
- If Clot cannot read the limit, use **Refresh** (⌘R) or choose **Open Battery
  Settings…** to check it under **Charging**. This works on battery and AC.
- If Clot cannot confirm a change, the change may still have taken effect.
  Choose **Open Battery Settings…** even if you're on battery, then check
  **Charging**. Press ⌘I in the popover for instructions. The picker stays
  blank and disabled. **Refresh** still updates battery readings, but Clot
  stops checking the limit and blocks further reviews across restarts.
  After checking the setting, choose **I Checked the Limit…** and confirm.
  This clears the warning without changing the limit. Open the popover
  again for a fresh reading. An empty `review.pending` file beside History
  preserves the warning. **Clear History** leaves this file alone.

The [Phase 8.6 safety constraints](#charge-limit-preview-phase-86) still apply.
Phase 10's control flow has been exercised with simulated power and a fake
charge backend. The preview has no new physical write or cutoff validation.
If native view construction fails and the classic fallback menu is used, the
Phase 10 popover keeps the legacy charge-limit action out of that fallback;
Phase 8.6 and Phase 9 retain it.

### Wake recovery and retry status (0.11.9)

A wake notification now also recovers when Clot is already awake: if the sleep
notification was missed or a bounded retry is armed, wake starts one fresh read
with the retry budget reset and cancels the pending retry timer. A fresh
reading refreshes silently and stays visible; a stale or retrying reading
repaints immediately. Duplicate wake notifications while a read or follow-up
is already in flight add no work. A stale reading clears only when a read
returns a valid percentage. An invalid result starts the 5-second and then
30-second retry again. Recovery depends on macOS delivering a wake
notification; Clot cannot guarantee that every missed sample is recovered.

When a power update arrives after a failed manual refresh, Clot cancels the
retry timer even if it can reuse an earlier queued refresh. A delayed retry
callback cannot start an extra read while that refresh is pending.

The menu-bar hint, tooltip and accessibility label report the current state
rather than promising recovery:

| State | Hint |
| --- | --- |
| Fresh, automatic updates available | (none) |
| Fresh, manual updates only | Manual refresh only |
| Unavailable, automatic, retry timer armed | Reading unavailable — retrying automatically |
| Unavailable, automatic, no retry armed | Reading unavailable — refresh to retry |
| Unavailable, manual updates only | Manual refresh only — reading unavailable |

Once a retry timer fires, the read is in flight and the hint changes to
**Reading unavailable — refresh to retry** until that read completes. The
standard dropdown shows the hint as a row; the popover and status item include
it in the tooltip and accessibility label.

If an ordinary read fails, **Couldn’t read charge limit · Try Refresh**
invites another read. An interrupted review instead offers
[manual verification](../docs/charge-management.md#if-a-change-is-unconfirmed).

Normal physical sleep/wake was exercised live on 25 December 2026 (see
[Phase 13 live verification](../docs/phase-13-verification.md)); the awake-wake
rule, missed sleep notifications and armed-retry cancellation were not
triggered and remain covered by offline reducer and presentation tests only.

### What 0.12.1 adds

Reopen **Welcome…** from Settings, step through recorded History columns
with **⌘[** and **⌘]**, and see when coverage is below 1%. Clot pauses saves
if another process changes the History file. This preview has been verified
offline; the last supervised session used 0.12.0.

### What 0.12.0 adds

The 0.12.0 preview (build 120) keeps the Phase 10 bundle identity and adds:

- **Battery Info** (Phase 14): a 30-day health and usage window opened from
  **Settings → Battery Info…**, with health trend, design/full capacity and
  loss, approximate charging sessions, daily energy, high-charge time, a
  freshness-gated 24-hour runtime estimate and an explicit **Export CSV…**
  action. See [Battery Info and CSV export](#battery-info-and-csv-export-0120).
- **History format v2** with aggregate battery-capacity records and a
  discharging flag. Existing v1 files upgrade on the next save; v1-only
  builds reject v2 and start empty. See [Saved History](#saved-history-0118).
- **History chart inspection**: click or select a bar to show that column's
  reading and age in the footer, with keyboard access and a selected capsule.
  See [History chart inspection](#history-chart-inspection-0120).
- **Menu-bar display options** (**Icon + %**, **Icon only**, **% only**),
  grouped Settings under **Appearance & power** and **Menu bar & startup**,
  refreshed dropdown styling, focused accessibility labels and a Reduce
  Motion audit. See [Menu-bar display and Settings (0.12.0)](#menu-bar-display-and-settings-0120).
- **First-launch onboarding**: five pages shown once, with
  **Continue** / **Get Started**, **Back** and **Skip**. See
  [First-launch onboarding](#first-launch-onboarding-0120).

The 0.12.0 windows and chart interactions are covered by the offline model
tests and static/build checks listed under [Verification scope](#verification-scope).
The [Phase 20 session](../docs/phase-20-verification.md) exercised onboarding,
Settings, the popover, Battery Info, CSV export and History on one Mac.
A follow-up [Phase 20 check](../docs/phase-20-verification.md#follow-up-damaged-and-unsupported-history) covered damaged and unknown-format History files live.
[Phase 25](../docs/phase-25-verification.md) exercised a replacement file conflict,
five relaunches, chart navigation and Welcome replay in 0.12.1.
The [passive baseline](../docs/phase-25-verification.md#12-hour-passive-baseline)
covers four one-minute samples through hour 12 on `1460073`. The planned
24-hour run ended without further valid samples.

### Saved History (0.11.8)

The Phase 10 preview saves History locally, so the Battery and Power charts
survive quitting and relaunching Clot. The History window has a range picker
(**6H**, **24H**, **7D**, **30D**) and a metric picker (**Battery**, **Power**);
both selections last only for the session and are not saved. Charts use 72
bars of 5, 20, 140 or 600 minutes (1, 4, 28 or 120 five-minute buckets). Axis
captions are `6h`/`3h`, `24h`/`12h`, `7d`/`3d 12h` and `30d`/`15d`. Tooltips
for older readings show days, such as `2d 3h ago`. The first footer note reads
**History is kept for 30 days.**; the second keeps its existing meaning (gaps,
or what the runtime estimate needs).

**What is stored.** One file (format version 2 since 0.12.0) keeps aggregates
for each occupied five-minute bucket within the last 30 days:

- Battery: the last level in the bucket, the lowest and highest level seen in
  it, the latest reading's charging flag, a discharging flag (true only when
  the latest reading was reported as Discharging on battery power), and the
  earliest and latest sample timestamps.
- Power: the number of System Load samples, their sum and peak (in tenths of
  a watt), and the latest sample timestamp.
- Capacity (new in v2): aggregate battery capacity for the bucket — design
  capacity, current full-charge capacity in mAh, and the latest capacity
  reading's timestamp. Capacity samples come from a read-only
  `AppleSmartBattery` `BatteryData` registry read that fails closed when
  missing, mistyped or out of range.

The file contains no serial numbers, hardware identifiers, usernames,
hostnames, paths, app usage or screen content. It is not a live reading: the
current battery level, freshness, alerts, the power snapshot, the cycle
baseline and the session runtime estimate are not restored from it. Runtime
stays session-only and uses the monotonic clock. The capacity records are
aggregate numbers only, not identifiers.

**Where it is kept.** `~/Library/Application Support/local.clot.menubar.preview10/history.bin`
(bundle identifier from `Info.plist`). The file is created with mode 0600 in a
bundle directory created with mode 0700; existing directories are left
unchanged. Saves open the app directory without following a symlink at that
component, write a uniquely named sibling temporary file relative to it,
flush it, and rename it over the destination, so a failed save keeps the
previous file. Reads refuse symlinks and non-regular files, reject files
larger than the 656,672-byte maximum rather than truncating them, and
distinguish missing, unreadable, symlink, oversize, malformed and
unknown-version input. After a valid v1
restore, the first v2 save also preserves the exact original v1 bytes in the
sibling backup `history.v1.bin` in the same app directory, created with mode
0600 by an atomic no-clobber publish. A pre-existing identical backup is
accepted only when it is a private 0600 regular file with one hard link owned
by the same user as the original file and app folder; any other entry fails
safely. The History file and any v1 backup can be included in local or cloud
backups; if you want to avoid that exposure, exclude this Application Support
folder from backups and delete files when they are no longer needed. The v1
backup is created only for an actual v1→v2 upgrade and stays until **Clear
History…** or manual deletion; it can outlast the rolling 30-day History data
because it is a fixed copy from upgrade time, so delete `history.v1.bin`
manually when it is no longer needed. Delete both files to remove saved
History manually.

**Format version 2 (0.12.0).** Little-endian `CLOTHIST` file:

| Part | Layout |
| --- | --- |
| Header (32 bytes) | `0..8` magic `CLOTHIST`; `8..10` version (`u16`, encoder writes 2, decoder accepts 1 and 2); `10..12` capacity record count (`u16`; reserved zero in v1); `12..16` battery count (`u32`); `16..20` load count (`u32`); `20..28` payload length (`u64`); `28..32` CRC-32 over header bytes `[0..28]` plus the payload |
| Battery (28 bytes) | `bucket u64`, `level u8`, `low u8`, `high u8`, `flags u8`, `first_ns u64`, `last_ns u64`; flags bit 0 = charging, bit 1 = discharging, value 3 invalid |
| Load (24 bytes) | `bucket u64`, `sum u32`, `count u16`, `peak u16`, `last_ns u64` |
| Capacity (24 bytes, v2 only) | `bucket u64`, `design_mah u32`, `full_mah u32`, `last_ns u64` |

Each section holds at most 8,640 records; the largest valid payload is
8,640 × (28 + 24 + 24) = 656,640 bytes, so the **largest valid store is
656,672 bytes** (32-byte header included), below the 1 MiB read cap. The
decoder rejects unknown versions, duplicate or out-of-range buckets, bad
counts/lengths and CRC failures, and drops records outside the 30-day window.
A v1 file has no capacity records: decoding restores empty capacity and
`discharging = false`, and the next accepted reading rewrites the file as v2.

**Upgrade and downgrade.** Upgrading 0.11.9 → 0.12.0 reads the old v1 file at
launch, keeps its battery and power History, and re-encodes it as v2 on the
next save; capacity History starts accumulating only from the upgrade (unless
older capacity records are supplied in a v2 file). Before that first v2 save,
Clot automatically preserves the exact original v1 bytes in the sibling
backup `history.v1.bin` (mode 0600, same app directory, atomic no-clobber
publish). If the backup cannot be secured — an existing different file,
symlink, directory, non-private or multiply-linked file at the backup path,
an unwritable folder, a missing parent folder or vanished original, or an
original that changed (including a different well-formed v1 file) or is no
longer valid v1 — the save fails safely without creating a folder or
replacement file, and leaves both the original `history.bin` and the existing
backup entry untouched; Clot shows **History couldn’t be saved.** and keeps
new readings in memory. The upgrade requires the original v1 file to still
exist with the same stored header CRC seen at restore. An existing private,
single-link backup with identical bytes is accepted without rewriting it, and
a backup created by a failed v2 save attempt is removed. The backup is retained
as the rollback copy of the original v1 until **Clear History…** (which
removes both files) or manual deletion; it is not created on a fresh install,
for v2 files, or before an actual save. To recover the original v1 file, quit
Clot and copy `history.v1.bin` over `history.bin` (or move the current v2 file
aside first); delete `history.v1.bin` yourself if you no longer need the
rollback copy, and note that this fixed rollback copy can outlast the rolling
30-day History data. Going back to a v1-only build (0.11.8 or 0.11.9) makes
that build reject the v2 file and start with empty History, then write a fresh
v1 file on its next save. **Rolling back to v1 always loses newer v2-only
data** — capacity records and discharging flags from v2, plus readings
recorded after the v1 backup was made — unless you first copy the current v2
`history.bin` somewhere safe while Clot is quit. This is fail-closed, not
corruption, and there is no automated downgrade. The historical 31 store tests cover legacy v1
decode/retention/full-window and v1→v2 re-encode; the current snapshot adds a
modeled v1-only downgrade fixture (a test-side model of the documented v1
header/framing/flags, **not** the original older binary) and records it in
[History v2](../docs/history-v2.md).

**Performance.** The 0.11.9 codec changes (table-driven CRC-32 with
slicing-by-16 for inputs of at least 1,024 bytes, range-based bucket
validation without divisions, and a single-allocation chronological encode)
are kept in v2. The historical recorded offline release benchmark for 0.11.9
covers only the synthetic full 30-day **v1** store (8,640 battery + 8,640 load
buckets, 449,312 bytes): encode about 2.7 ms → 0.16 ms (roughly 16–17×), decode
about 2.7 ms → 0.25 ms (roughly 11×), CRC-32 about 2.6 ms → 0.11 ms (roughly
24×); encode and CRC used about 51 KB of stack. A synthetic benchmark for the
current **v2** codec (full 656,672-byte store with capacity records) is
recorded in [History v2](../docs/history-v2.md). Live CPU, memory and energy
use were not measured for the new code.

**Retention and limits.** On save and on load, records older than 30 days
(relative to the current UTC wall-clock time) are dropped, and each section
keeps at most 8,640 buckets. A save anchors the retention window at the later
of the triggering reading's wall time and the newest stored sample: in normal
forward time this is the current reading's wall time; if the wall clock steps
backward, newer saved records are not dropped from the file, and a rejected
out-of-window sample cannot overwrite a good file with an empty store.
Because timestamps are UTC wall-clock time, moving the system clock forward by
more than 30 days and saving can still drop older records; correcting the
clock back can leave new readings ignored until the clock is within 30 days
of the newest stored sample or Clot is relaunched, and restoring while the
clock is behind filters records that then look future-dated. This is a known
limitation, not a feature. Missing intervals stay gaps and are never
interpolated.

**Restore and save behavior.** Clot restores the file once at startup into
in-memory History only. A missing file starts empty normally; a valid v1 file
is accepted (as above) and upgraded to v2 on the next save. Failed restores
are distinct: unreadable, malformed/damaged, unknown format version, oversize,
symbolic link, and restore failure. On any failed restore the original file is
left untouched, new readings continue in memory only, and no save is attempted
for the session so the original cannot be overwritten. The History window
replaces the first footer note with the reason (for example **Saved History is
damaged.** or **History file is a symbolic link.**) and the second with
**Relaunch to retry, or Clear History…**. Tooltips and accessibility text
explain that the original was left untouched, new readings stay in memory,
and Clear History removes both named saved entries only when the app folder is
a real directory: a symlinked app folder is refused, while a link at
`history.bin` itself is removed without changing its target. Battery Info
shows a matching `History unavailable: …` scope subtitle and says readings
are in memory only. Relaunching retries restoration; **Clear History…** removes
`history.bin`, any `history.v1.bin` backup (including a conflicting file at
either name when removable) and resets the in-memory History for this session.
The file is never shown as saved or restored data in the meantime.

**Changes on disk.** If the file appears, disappears or its metadata changes
while Clot is running, ordinary saves pause. To keep unsaved readings, use
**Battery Info → Export CSV…** before quitting. Close other copies and
relaunch to reload the file. **Clear History…** also deletes external changes.
See [detection limits](../docs/history-v2.md#changes-to-history-while-clot-is-open-0121).

**Recording.** Each accepted reading (battery level 0–100%
with a valid wall-clock time) is recorded immediately and the whole snapshot
is saved right away when saving is enabled. A capacity sample is recorded
only for that same accepted reading, and only when the registry reading is
valid. Sleep and stale passes record nothing, keep existing History and reset
the runtime trend; invalid readings record and save nothing and also reset
runtime. If an ordinary save or the v1 upgrade backup fails, in-memory History
continues for the session and the first footer note changes to **History
couldn’t be saved.** until a later save succeeds; the Battery Info window also
shows the unsaved state instead of presenting the data as saved. An upgrade
backup failure leaves the original v1 file and any existing backup entry
untouched.

**Clearing History.** Choose **Clear History…** (left of **Done**) in the
History window. A confirmation titled **Clear History?** explains that this
permanently removes both saved History entries in Clot’s app folder —
`history.bin` and `history.v1.bin` (including any conflicting file at either
name) — and clears in-memory History from this Mac, leaves exported CSV files,
the current reading and preferences unaffected, and — when restore failed —
names the saved entry it couldn’t restore. It also states that a symlink at
`history.bin` is removed without changing its target while a symlinked app
folder is refused. **Cancel** is the default; only **Clear History** removes
`history.v1.bin` first and then `history.bin`, clears in-memory History
(levels, loads, capacity and runtime), resets the restore state to missing,
and lets later readings start a new saved History. The current reading,
preferences, power snapshot, cycles and alert state are unaffected. If the
backup entry cannot be removed (for example a directory or permission error),
Clot stops before touching `history.bin`, reports an error, and leaves
in-memory History and the restore state unchanged so a later save cannot
resurrect data. If `history.bin` cannot be removed after the backup is gone,
an error alert also appears and in-memory History and the restore state stay
unchanged; remove the obstruction and retry. A symlinked app folder is
refused. You can also clear History manually by quitting Clot
and deleting
`~/Library/Application Support/local.clot.menubar.preview10/history.bin` and
`~/Library/Application Support/local.clot.menubar.preview10/history.v1.bin` if
present. Clearing History does not delete CSV files previously exported to
`~/Downloads`; delete those yourself. They can also be included in backups,
so exclude or delete them if that matters.

### Battery Info and CSV export (0.12.0)

Open **Settings → Battery Info…** (footer, left of **Done**) for a
non-modal window summarizing up to 30 days of local History. The window
uses the in-memory snapshot, including readings that could not be saved.
Check the subtitle and footer for any save warning. Nothing is sent over
the network. The window refreshes on new readings and appearance changes.
Overview schedules a one-time refresh when a displayed runtime estimate
expires. Neither page polls the battery.

Choose **Trends** at the top right to see the energy calendar, comparisons
and capacity changes. **Overview** returns to the original summary. Both
pages offer **Export CSV…** and **Done**.

**Keyboard shortcuts** apply to the active window. In Settings, press
**⌘E** for Power Flow, **⌘B** for Battery Info, **⌘N** for Notifications or **⇧⌘H** for Welcome.
In Battery Info, press **⌘T** to switch between Overview and Trends.
Return closes Battery Info. Export CSV requires an explicit button action.

In Trends, choose a date to inspect its estimated energy and interval
coverage. **⌘[** and **⌘]** move one calendar day at a time, including
days without readings. The underline starts on today. Click an earlier
date again to return to today. The selected date stays in view across
refreshes and page switches while it’s still in the calendar. Reopening
Battery Info from Settings or clearing History returns to today.

- **Battery Health**: estimated health (full-charge capacity ÷ design
  capacity, capped at 100%) for the latest recorded capacity reading, its age
  (`just now`, `N min ago`, `Nh Nm ago`, `Nd Nh ago`), a 30-day health trend
  chart, design capacity, current full-charge capacity, and **loss from
  peak** (largest full-charge capacity in the window versus the latest).
  Missing capacity records show dashes and an explanatory empty state. The
  chart is accessibility-labeled with the bar count and latest value/age.
- **Charging Sessions**: approximate sessions inferred from recorded
  charging buckets; each gap of up to two missing five-minute buckets may
  be bridged, while any occupied non-charging bucket ends it. Because
  only the latest sample's charging state is stored, a session starts at the
  latest sample timestamp of its first charging bucket (the confirmed charging
  representative) and ends at the latest sample timestamp of its last charging
  bucket; earlier or unobserved minutes are not claimed. Each row shows level
  start → end, net change, duration and how long ago it started; only the most
  recent sessions are listed, with an “older sessions” note. A rate in **pp/h**
  means net percentage points gained per hour. For example, 45% to 55%
  over ten minutes averages 60 pp/h. The rate requires ten minutes, at
  least three points gained, no missing intervals and no recorded drops.
  Charging can slow down as the battery fills.
- **Daily Energy**: estimated watt-hours for the last **7 local days** from
  stored System Load samples, with observed-interval coverage and a separate
  “Today … (partial day)” line. Bucket fractions are accumulated at high
  precision and the completed day is rounded half up once, so per-bucket
  rounding error does not accumulate. Days use the **current UTC offset**, so
  a clock or timezone change can shift a day boundary by an hour (the window
  says so). If local time is unavailable, it falls back to 7 UTC days and
  labels the card **UTC**.
- **High charge**: estimated time at or above **80%**, as a share of recorded
  battery intervals over the window (at most five minutes per occupied
  bucket, never a continuous measurement).
- **Runtime (24h)**: a History-derived estimate from recorded Discharging +
  Disconnected buckets, rounded to five minutes and bounded to 24 hours. It
  is **not** the live session estimate. It appears only when the trend is
  unbroken, at least 10 minutes and 3 percentage points of loss are recorded,
  and the newest recorded battery sample in the window is **no more than
  30 minutes old**; otherwise the card says “Not enough recent on-battery
  data”. This freshness gate keeps a restored or stale trend from being shown
  as current. Hover over the estimate for the elapsed time, percentage
  points lost and coverage. **Well supported** requires 60 minutes, five
  points and 80% of five-minute intervals; **moderate evidence** requires
  30 minutes, three points and 60% coverage. Other eligible estimates
  show **limited evidence**. These labels describe the observations. Future
  runtime still depends on what you do next.
- **Trends** shows estimated System Load energy in Wh for the current
  Monday–Sunday week and the previous three weeks. A ring marks today
  (partial). A dash means no readings. Hover for dates and coverage.
  The colors scale to the largest visible estimate. These figures include
  use on external power. Missing intervals can make a day look quieter.
- **Comparisons** show the change in recorded Wh from the day before
  yesterday to yesterday, and from the preceding seven days to the last
  seven days ending yesterday. Both periods need at least 50% coverage
  and their coverage must be within 15 percentage points. Even then, gaps
  can affect the comparison. The current UTC offset applies throughout;
  if local time is unavailable, the calendar uses UTC.
- **Full Capacity Trend** compares the earliest and latest readings in
  the most recent stretch with the same design capacity. They must be
  at least three days apart. Changes below 2% show as no clear change.
  Calibration and temperature can affect reported capacity.
- **Battery Care** uses five-minute battery level intervals in the last
  30 days. Once 288 intervals are recorded, Clot suggests considering
  Optimized Battery Charging if at least 15% were at or above 80%.
  This suggestion leaves your settings unchanged.
- **Export CSV…** (crimson button) writes the trailing 30-day History to
  `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv` only when clicked (no key
  equivalent, never on open, a timer or in the background), then reports
  success, collision or failure in an alert. The file has 13 columns:
  `bucket_start_utc`, `bucket_start_epoch_s`, `level`, `low`, `high`,
  `charging`, `discharging`, `load_average_w`, `load_peak_w`,
  `load_samples`, `design_capacity_mah`, `full_charge_capacity_mah`,
  `health_percent`. Timestamps are UTC (`YYYY-MM-DD HH:MM:SSZ`); missing
  sections stay empty; the file contains only numbers, booleans and UTC
  timestamps — no serial numbers, usernames, hostnames, paths or credentials.
  Export uses a separate atomic **no-clobber** path: a `0600` temp sibling in
  the existing Downloads folder is published with an exclusive rename. If the
  destination already exists (file, symlink or directory), the existing entry
  is left untouched and the alert reports the collision; Clot never overwrites
  an existing export and never creates or changes the Downloads directory.
  Clear History does not delete exported CSV files; delete exports yourself,
  and exclude them from backups if you want to avoid that exposure.

The estimate caveats are shown in the window itself: sessions, high-charge
time and daily energy are estimates from recorded five-minute buckets, not
continuous measurements, and gaps are never interpolated. If History could
not be saved, the window visibly shows the unsaved state. If saved History
couldn’t be restored, the subtitle names `History unavailable` with the
reason (unreadable, damaged file, unknown format, file too large, symbolic
link or restore failed), the footer says readings are in memory only with
**Relaunch to retry, or use Clear History…**, and tooltips explain that the
original file was left untouched. The Battery Info window and CSV export
(fields/contents) were exercised in the short [Phase 20 live
session](../docs/phase-20-verification.md); visual/layout verification,
collision/failure alerts remain offline-tested only; the follow-up
[Phase 20 check](../docs/phase-20-verification.md#follow-up-damaged-and-unsupported-history) covered damaged and
unknown-format files in History and Battery Info, while other recovery faults
remain offline-only or unverified.

The standard, Phase 9 and Phase 8.6 builds do not save History.

### History chart inspection (0.12.0)

In 0.12.1, **Previous** (⌘[) and **Next** (⌘]) skip empty intervals.
With no selection, either starts at the most recent recorded column.
The controls stop at the first and last recorded columns.

Click any bar in the Battery or Power chart (or select it with the keyboard or
VoiceOver and activate it) to inspect that column. A 6 pt capsule marks the
selected column, and the footer's second note is replaced by a caption in
primary text:

- Battery: the newest reading in the column and its age, such as
  `80% · Charging · 2h ago` or `68% · 2h ago`.
- Power: the column average and peak, such as `4.8/5.2W avg/peak · 2h ago`.
- An empty column says `No reading in that interval.` instead of inventing a
  value.

Activating the same column again clears the selection and restores the usual
gap/runtime footnote. Switching **Battery/Power** or the range resets the
selection (re-selecting the active metric or range keeps it), and **Clear
History** resets it too. Closing and reopening the History window during the
same session keeps the selected column. The chart, each bar and the selected
state carry VoiceOver labels and help text (for example “Column N of 72,
oldest to newest…” plus “Selected. Activate again to clear the inspection.”).
The caption formatter (`history_inspect_text`) and its six tests live in
`history_model.blood` / `history_tests.blood`.

### Menu-bar display and Settings (0.12.0)

Settings has two captioned cards: **Appearance & power** (Appearance, Power
refresh) and **Menu bar & startup** (Menu bar display, Show Battery Details,
Launch at Login). The footer holds **Notifications…**, **Battery Info…** and
**Done**.

With [Power Flow](#power-flow) set to **Standard**, **Menu bar** uses the three-segment picker: **Icon + %** (default), **Icon only**
or **% only**. It is stored as the exact string `icon_percentage`,
`icon_only` or `percentage_only` under `ClotMenuBarDisplay` in the app's own
defaults domain. The legacy **Show Percentage** boolean
(`ClotShowPercentage`) is still honoured as a migration fallback when no valid
display string exists: off becomes Icon only; on, missing or wrong-typed keeps
Icon + %. Any missing, wrong-typed or unknown display value falls back the
same way and never guesses. Choosing a mode persists the exact string, mirrors
the legacy boolean, and verifies both by reading them back. The classic
native menu (Phase 9, Phase 8.6 and the standard fallback path) keeps its
**Show Percentage** checkmark but reflects the **effective** mode: a valid
`ClotMenuBarDisplay` wins, and toggling it updates the effective mode rather
than only the legacy boolean. In **% only** mode the menu-bar item shows only
the percentage text; its accessibility label and tooltip still describe the
reading, and the popover itself is unchanged.

The 0.12.0 dropdown polish keeps the Clot palette and OpenMono type, draws
the charge-limit hint text in the primary color, gives **Review**, the metric
and range pickers and the popover root fuller accessibility labels/help, and
clears the modifier mask on the Return key equivalent so Return reliably
activates the default button. The Reduce Motion audit covers the popover,
Settings, History, Notifications, Battery Info and onboarding windows; no new
unconditional animation was added.

### First-launch onboarding (0.12.0)

On first launch of the preview, a five-page window welcomes you:
Welcome → Private by Design → History Stays Local → Charge Limit Preview →
You’re Ready. Each page has a title, short body copy, a “Step N of 5”
indicator and page dots. The primary button reads **Continue** (Return) on the
first four pages and **Get Started** (Return) on the last. **Back** appears
after the first page; **Skip** (Escape) is available on every page.

Finishing with Get Started or choosing Skip writes `ClotOnboardingSeen = true`
in the preview's defaults domain, so it stays closed at startup. From 0.12.1,
**Settings → Welcome…** reopens the tour or brings the current page forward.
Replaying preserves the completion flag. Missing,
wrong-typed or false values show it on the next launch. Onboarding explains
that monitoring is read-only, there are no accounts, telemetry or network
access, History is local and clearable, the charge-limit preview is
experimental and require confirmation, and notifications and Launch at Login are
optional. It never requests notification permission or registers a login item
by itself. The five-page onboarding window was exercised in the short
[Phase 20 live session](../docs/phase-20-verification.md), including one
quit/relaunch that skipped onboarding after completion. The page order, copy,
button logic, seen-flag semantics, failure handling and layout contract remain
covered by 10 offline model tests in `preview/onboarding_model_tests.blood` and
build/staging checks.

### Time to your saved limit

While charging, open the popover with **Show Battery Details** enabled.
For example, if the battery rose from 55% to 65% over ten minutes and
your saved limit is 80%, you may see **Charging · ≈15 min to 80% at this
rate**. This replaces the usual comparison and hides the macOS time to
full while the estimate is visible. Changing the picker selection has
no effect on the estimate.

Clot uses recent charging readings from this session. It needs at least
ten minutes, three percentage points of gain and a rise in the last
five minutes. Sleep, an interrupted charge, a failed reading or a gap
longer than five minutes breaks the trend. The battery reading and
saved limit must each be less than a minute old when displayed.
Refresh (⌘R) to check again.

Estimates use the recent average, rounded to five minutes. Charging can
slow down or stop early, so the actual time can differ. Clot hides
estimates that round to zero, exceed six hours or lack a verified
80–95% setting above the current level. This adds no polling. The
trend stays in memory and clears with History or on quit.

### How limits work (0.11.7)

Click **ⓘ** beside **Charge Limit** or press **⌘I**. The guide explains
when charging can resume and how to request a single full charge.
On AC, when charging has stopped at the saved limit, it points to the
macOS battery menu. Above the limit it explains possible causes and how
to check the saved setting without draining the battery. Clot cannot
detect calibration or confirm an active override.

The guide needs both the battery sample and the limit session to be less
than a minute old for this guidance. An expired battery sample also blocks
Review, even if the picker was opened more recently. Use **Refresh** (⌘R)
to check again.

If **Check your power source** appears, disconnect the charger and any
powered dock. Clot needs one present internal battery, charging stopped,
and matching battery-power reports from macOS and the battery. Extra
power sources, missing details or disagreement can block a change even
when the menu shows battery power. You can still use **System Settings →
Battery → Charging**.

While plugged in, charging can resume after a drop of more than five
percentage points. macOS can also charge to 100% occasionally to keep
battery estimates accurate. Clot cannot set a separate restart percentage.

If you choose a limit below the current battery level, macOS may use
battery power even while plugged in. Clot cannot force or stop that
discharge. See the [evidence and limitations](../docs/standalone-charge-control.md#phase-125-controlled-discharge).

### Charging Sessions

Open **Settings → Charging Sessions** (⌘G in Settings). Choose a mode,
set its thresholds and select **Start**. Follow the status in the window or
popover. Choose **Enable alerts** to request notification access if needed.
Without access, keep the window visible to see cues. **Done** closes the
window and leaves the session running. **Stop** ends it. Sleep, quitting or
losing a reliable reading ends the session. The next launch starts idle.

| Mode | What to do |
| --- | --- |
| Sailing | Choose two levels at least five points apart. Connect at the lower one and unplug at the upper one. macOS may stop charging before your upper threshold. |
| Top Up | Connect power. Use **Charge to Full Now** in the macOS battery menu if available. At 100% on AC, check the saved limit in Battery Settings. |
| Discharge | Unplug and use the Mac normally. Reconnect at the chosen reserve (minimum 20%). |
| Calibration | For an occasional supervised check, charge to 100%, unplug to the reserve, then recharge to 100% and verify the original limit. This guide cannot recalibrate the battery electronics. Avoid unnecessary cycles. |
| Heat Monitor | Watch charging temperature on supported hardware. The alert rearms after cooling by 2 °C. A missing temperature cannot establish that the battery has cooled. |

While a guide is running, open the popover to check its next threshold:

- **Sailing 85% · Reported limit 75%** means the upper goal exceeds the
  limit Clot just read on AC. Charging may stop short. Check the goal
  and the reported setting. Clot leaves both alone.
- **Sailing · ≈15 min to 75%** projects the recent rate to your next
  threshold. On AC, this requires a fresh saved limit of 80–95% that
  covers your goal. A reported value outside the picker never feeds the
  estimate. On battery, Sailing and Discharge use the lower threshold.
  For example, **Discharge · ≈40 min to 30%** estimates time to reconnect.

Estimates require **Show Battery Details**, a current reading, and at least
ten minutes and three percentage points of change during this session.
Clot rounds to five minutes. A power change, pause, or gap over five
minutes resets the trend. Estimates disappear when progress stalls or
the projected time reaches the session timeout. Check the actual level
before acting. Session cues take priority, and no timer or notification
is scheduled from an estimate.

These are manual guides. They never change a setting, run a charger command
or keep the Mac awake. A session listens to battery events and refreshes once
per minute while active. It may miss a crossing. Stay present and check the
battery before acting on any delayed notification. An unplug cue on AC
requires an open lid reading. The temperature selector uses 30–45 °C in
1 °C steps. A high reading ends other guides. Heat Monitor and Sailing
time out after 24 hours, Top Up after two, Discharge after six and
Calibration after 72. Stop a guide before reviewing a saved limit.

### Scheduled Sessions

In **Settings → Charging Sessions → Schedule…**, choose one of three
profiles. You can also open **Schedule…** from **Settings → Schedules**.
Each profile starts off. Pick a guide, repeat day, local start time and
duration, then turn on **Enabled**. Clot saves each edit on this Mac.
The status line shows the next start or the current end time.

For example, choose **Top Up**, **Weekdays**, **06:00** and **2 hr** for
a morning guide. Clot starts watching for the goal at 06:00. You still
decide whether to use **Charge to Full Now** in macOS. The guide ends
at 08:00 or sooner if it reaches its goal. It cannot end a macOS override,
change the saved limit or switch power. Check the limit yourself afterward.

- Choose Daily, Weekdays, Weekends or one day of the week. Starts are in
  five-minute steps. Sailing and Heat Monitor allow up to 12 hours,
  Discharge six hours and Top Up two hours. Calibration stays manual.
- Windows can cross midnight. Overlapping profiles are rejected. Two
  guides can meet at the same time. A manual session takes priority.
- Clot must be running and the Mac awake. Missed starts are skipped.
  So are starts during an unresolved limit review, while readings are
  stale or when Heat Monitor is unsupported. A backward clock change
  pauses starts until local time catches up. A forward jump can skip a
  start or end a guide early.
- **Stop** in Charging Sessions ends just this occurrence. Editing or
  disabling the running profile ends it too. Sleep and quitting end a run.
  The next scheduled start still applies if the profile stays enabled.
- Enable notifications in Charging Sessions for action cues. Closing
  the editor leaves the schedule enabled. While any profile is enabled,
  Clot checks local time once per minute. Only active guides request
  battery refreshes. No schedule wakes your Mac.

### Schedules

**Settings → Schedules** (⌘J in Settings) supports three independent local
reminders. Choose a weekday or Daily, an action and a time for each event.
Turn on its switch to schedule it. Turn it off to cancel future deliveries.
The choices are Connect, Disconnect, Top Up in macOS and Check goal.
Check the status on each event; macOS can delay delivery or hide banners.
A scheduled reminder only prompts you to act. Disable these events and
any grouped Charge Reminder before going back to an older preview, since
older builds cannot cancel the new notification IDs.

### Power Flow

Choose **Power** in the popover (⌘E) or **Power Flow…** in Settings.
The window samples every five seconds. It compares the adapter's rated
watts with estimated System Load and net battery power. The adapter number
is its rating. Clot cannot measure wall power or tell you how much power
the charger is delivering. The battery can supply power even on AC.
An em dash means a reading is missing or inconsistent.

The two charts cover the last five minutes in 60 five-second columns.
Average and peak use the latest valid load values in displayed columns.
Battery energy in and out are estimates in milliwatt-hours. Clot uses
pairs of valid readings at most eight seconds apart and counts the net
direction of each interval. A break in observations leaves a gap.
Closing the window, sleep or a stale monitor reading clears this timeline. These samples never update
saved History, alerts, charging guides or a pending charge-limit check.

**Menu bar** in Power Flow lets you replace the standard text with:

- **Battery watts**: `+12.5W` into the battery, `−2.3W` out, `0.0W` idle.
- **System load**: estimated watts used by the Mac.
- **Temperature**: battery temperature in degrees Celsius.
- **Hardware %**: an approximate raw-capacity level, marked `≈`.
- **% + watts**: the macOS percentage and signed battery power.

Choosing a metric opts into five-second refreshes even with the window
closed. It overrides the standard title, including Icon only, and keeps
the icon visibility you chose in Settings. Choose **Standard** to restore
your normal display and stop these extra reads when the window closes.
The selection is stored locally as `ClotPowerFlowMetric`. The popover's
**Power refresh** setting still controls just its own rows. Timers can be
delayed, and the underlying sensors may update less often.

### Reading the power display

**Adapter** shows rated watts when available. Use **System Load** and the
battery flow row for consumption and net battery power. **Battery Info**
shows the current macOS percentage beside a rounded raw-capacity estimate
when supported. The two can differ. An em dash means the value is stale,
missing or inconsistent. Raw percentages and adapter ratings stay out of
History, CSV and charging decisions.

When the charge picker is enabled, ⌘1 through ⌘5 select 80%, 85%, 90%,
95% and 100% respectively. Selection alone cannot start a review or write.
The existing restrictions on 100% and AC changes still apply.

### Charge Reminder

In **Settings → Notifications**, choose **Daily**, **Weekdays**, **Weekends** or a day of the week,
then **Review** or a planned limit of 80%, 85%, 90% or 95%. Set the local
time (24-hour clock, five-minute steps) and turn on **Charge Reminder**.
For example, choose **Mon · 85% · 08:30** to review your plan every Monday
morning. The notification shows your planned percentage. **Review** leaves
the percentage out.

The switch starts off, with Daily, Review and 09:00 selected. Existing
daily reminders keep their time and switch setting. Editing a menu never
requests permission. Charge Reminder has one schedule, separate from the three planner events. Changing a
selection replaces that schedule; turning it off cancels future reminders
and remembers your choices. Turn it off before moving to an older preview
that cannot read a weekly schedule or planned percentage.

macOS can deliver the reminder while Clot is closed. Delivery timing depends
on sleep, Focus and notification settings. If you block notifications in
System Settings, also turn off the switch to prevent rescheduling when
access returns.

The reminder never reads or changes your charge limit. With **Show Battery
Details** on, opening the popover compares the next accepted reminder with
your current level and saved limit. If you’re charging and the reminder is at or below the saved limit,
Clot compares its [time estimate](#time-to-your-saved-limit) with the time
left. **On pace** allows at least ten minutes to spare. **Tight** means
less than ten minutes to spare. **Likely short** means the estimate runs
past the reminder. Charging speed can change.

Use **Refresh** to check again. Clot omits the comparison when the limit,
battery reading or next occurrence is uncertain. A new picker selection
doesn't change the estimate. You decide whether to change the limit.

### One-time full charge (0.11.5)

For a single full charge, plug in and wait for the battery to reach its limit.
Open the **macOS battery menu** and choose **Charge to Full Now** if available.
Clot cannot verify when macOS will offer that action. Afterward, check
**System Settings → Battery → Charging** to confirm the saved limit.
[Status Trio reported](https://github.com/lingyired/status-trio/blob/477973fb3688cb023f8ce3be7541a321c4967ea2/docs/charge-to-full-now-poc.md#L13-L18)
that a test on macOS 27.2 left the setting at 100% after reconnecting.
Clot hasn't verified this behavior on macOS 27.3.

**Check the saved limit.** Open the popover before charging to full, then
reopen it or press **⌘R** afterward. If the saved limit differs, Clot shows
both readings, for example **Saved limit: 85% → 100%**. An unchanged check
clears the comparison, except at 100%, where Clot keeps a reminder to check
the setting. A first reading of 100% asks whether you intended it.

The comparison uses fresh, visible checks during this launch. Results arriving
ten seconds or more after the read started are discarded. The notice expires
with the battery reading or limit review, each valid for under a minute.
Clot cannot tell who changed a setting or whether it will revert. It never
restores a previous value automatically.

Click the info button beside **Charge Limit** or press **⌘I** to show or
hide these instructions, even while plugged in. Selecting a new **100%**
limit also shows the guide. Confirming that selection requests a change
to the saved setting, which can persist after quitting Clot. Opening the
guide preserves your selection and the original review deadline.

<img src="../docs/guide-light.png" width="325" alt="Light mode: one-time charging instructions below a simulated 100% selection"> <img src="../docs/guide-dark.png" width="325" alt="Dark mode: the saved limit is still 80% while 100% awaits review">

### Power history and runtime (0.11.4)

Open **History → Power** to see estimated Mac power use over **6 Hours**,
**24 Hours**, **7 Days** or **30 Days**. Switch back to **Battery** to compare
the same time range. Clot remembers both selections until you quit; they are
not saved. [Saved History](#saved-history-0118) covers what Power History
keeps across restarts.

*Screenshots of the 0.12.0 Power view have not been regenerated. Older simulated Power renders were removed from this guide because their footer said “History clears when you quit Clot.”, which is obsolete: since 0.11.8 History is saved locally for up to 30 days and is removed only by **Clear History…**.*

Clot samples System Load when it accepts a battery reading, even with
History closed. The dropdown’s faster refresh timer never adds samples.
Each crimson bar shows average load. The grey extension reaches the
highest individual reading. Hover over a bar for both values and when the
latest sample was taken.

Each five-minute interval with data gets equal weight in the average.
A bar groups 1, 4, 28 or 120 such intervals for the 6-hour, 24-hour, 7-day or
30-day view. Missing intervals stay out of the calculation. The reading
count helps you judge how much data Clot collected. Brief peaks between
readings can go undetected.

**Est. Runtime** projects time to empty at your recent discharge rate. It is
session-only, uses the monotonic clock and is never restored from saved
History. It needs at least 10 minutes and a drop of 3 percentage points within
the last 30 minutes on battery. It rounds to five minutes and hides estimates
outside the supported range. Plugging in, sleep, an increase in battery
level, an invalid reading or a gap over 10 minutes breaks the trend.
The dropdown uses macOS’s own estimate, so the two can differ.

### Battery notifications (0.11.3)

Open **Settings → Notifications**. All seven switches start off. Enabling the
first alert requests macOS notification permission. You can change the low
battery threshold, range and temperature without granting permission. If macOS blocks notifications,
open **System Settings → Notifications** and find Clot. Focus and banner
settings can also affect delivery.

<img src="../docs/notifications-light.png" width="325" alt="Battery notifications with default settings"> <img src="../docs/notifications-dark.png" width="325" alt="Battery notifications with a 25–85% charge range and a Monday reminder for 85% in Dark mode">

- **Low battery** follows a downward crossing on battery power. Choose 10%,
  15%, 20% (default), 25% or 30%.
- **Charge limit** follows an upward crossing of the last enabled limit Clot
  read this session. Open the menu after launch or a limit change to check
  it. The alert reports an observed level. It cannot confirm that macOS
  enforced a cutoff.
- **Charging started** and **Charging stopped** follow changes reported by
  macOS. Charging can stop while your Mac is still plugged in.
- **Charge Range** sends a **Plug in** reminder when the battery crosses
  down to the lower percentage on battery power. **Unplug** follows a
  crossing up to the higher percentage while connected, with charging
  observed on the previous reading. The defaults are 30% and 80%. Choose
  any two distinct values from 10% through 100% in five-point steps.
  These alerts never change a limit, pause charging or initiate discharge.
  For example, a Mac holding at 80% may never reach an 85% reminder.
- **Battery Temperature** checks for active charging on AC on the tested
  Mac16,12 / 26C62 / arm64 configuration. Choose 35–45 °C in 1 °C steps.
  The default is 35 °C, off. The first reading is silent. A later reading
  at or above your threshold sends an alert, even if the first was already
  warm. Within a charging session, another alert requires a drop of at
  least 2 °C below the threshold first. Stopping charge, missing readings,
  sleep or a threshold edit resets the baseline. This does not pause charging.
  The threshold is a personal reminder, not a hardware safety rating.
  The popover shows a warning from the first qualifying sample, even if
  macOS displays no banner or **Show Battery Details** is off. The warning
  shows your threshold. It clears on a cooler or missing reading, when
  charging stops, or when the sample is a minute old.

**Quiet hours** and **Cooldown** apply only to **Charging Started** and
**Charging Stopped**. Both default to Off. Changing either setting leaves
notification permission, Low Battery, Charge Range, Charge Limit Reached and Charge
Reminder alone.

- Quiet hours mute transitions from 22:00 to 07:00 or 23:00 to 08:00
  local time. Alerts resume at the end time. Muted events are discarded.
- Cooldown spaces repeat alerts of the same kind by 5 or 15 minutes.
  A start can still be followed immediately by a stop. Each alert has
  its own timestamp, checked only when readings arrive.
  Changing the delay, losing readings or restarting resets the cooldown.
- Each filter lets alerts through when its clock is unavailable.

Battery alerts run on battery events and refreshes. Enabling the
temperature alert adds a read-only check on charging updates, even if
battery details are hidden. No polling timer is added. Changes between
readings can be missed. Launch, wake and recovery
from missing readings establish a baseline silently. A wake clears old
readings for alerts even if Clot missed the sleep notification. A single reading can
produce at most one notification. Preferences stay in local defaults. The
notification window uses a small Objective-C bridge to the macOS
UserNotifications framework for asynchronous permission checks and delivery.
Delivered alerts (including a battery percentage or temperature threshold) may be retained in
Notification Center and shown on the lock screen; to avoid that exposure,
leave battery alerts and reminders off, or turn them off and clear delivered
notifications.

### Live system load and battery power

**System Load** shows estimated Mac power use in watts, including when
**Show Battery Details** is off. Clot reads it when you open the popover
and then every **1, 2, 5 or 10 seconds** while the popover stays open.
Choose **Settings → Power refresh** to change the interval. Clot remembers
your choice locally and defaults to 5 seconds. macOS may return the same
sample across several refreshes.

**Battery in** shows estimated power going into the battery. **Battery out**
shows power drawn from it. On AC this requires two negative current fields
that agree to a tenth of a watt while macOS reports no charging. This reading
cannot identify what caused the draw. **Battery idle** means the measured current is
zero while plugged in and macOS reports no charging. These readings come
from battery voltage and current. They do not measure the charger’s output.
A dash means the data is missing, inconsistent, or the battery reading is
at least a minute old. Use **Refresh** for a new battery reading.

Only the power fields update on this schedule. The **Updated** time refers
to the battery reading. A power refresh leaves History, the charge-limit
selection and the one-minute review window alone. Closing the popover
cancels the scheduled refresh.

### Battery history and time estimates (0.11.0)

Click **History** (⌘Y in the popover) and choose **6 Hours**, **24 Hours**,
**7 Days** or **30 Days**. The chart uses 72 bars. Each bar shows the last
reading in one five-minute interval (6 Hours), four intervals (24 Hours), 28
(7 Days) or 120 (30 Days). Clot records existing power updates and manual
refreshes without adding a polling timer. Green marks readings that macOS
reported as charging. Red includes plugged-in readings when charging has
stopped. Gaps mean Clot had no readings for that interval. Low and high include
readings between the plotted values, and missing intervals are never
interpolated.

On a fresh History, Clot starts with the first valid reading after launch.
Closing the window preserves History, and the Phase 10 preview keeps it across
restarts for up to 30 days; see [Saved History](#saved-history-0118). Older
tooltips show days, such as `2d 3h ago`.

*Screenshots of the 0.12.0 History view (including the new column-inspection capsule and footer caption) have not been regenerated. Older simulated History renders were removed because their footer said “History clears when you quit Clot.”, which contradicts saved History since 0.11.8; the picker offers 6 Hours, 24 Hours, 7 Days and 30 Days.*

With **Show Battery Details** enabled, the popover can show the macOS
estimate for time remaining on battery or time to full while charging.
Clot hides missing, inconsistent and out-of-range estimates. A charge limit
may stop charging earlier; the estimate is for a full battery.

### Power snapshot (0.11.1)

Open **History** to see the latest readings below the graph. **Refresh** (⌘R
in this window) updates the battery reading and power snapshot without
starting a charge-limit check. The snapshot also updates when a new reading
arrives while History is visible. Changing the graph range leaves it alone.

- **Charging** or **Battery Draw** shows the magnitude of battery power in
  watts, calculated from voltage and instantaneous current. A plugged-in Mac
  can show **Battery Power: 0.0 W** while using power from its adapter.
- **System Load** estimates the Mac’s power use from `SystemLoad` in the
  `AppleSmartBattery` registry. Power at the wall can differ.
- **Cycles** shows the battery cycle count. A value like `33 (+1)` means the
  count increased by one since the first valid reading this session. A lower
  count resets the baseline.

These registry fields can vary by hardware and macOS version. Clot shows a
dash for unavailable or inconsistent values. The snapshot is live and
session-only; restored History samples do not populate it or the cycle
baseline. Power history is saved with Battery history and adds no polling
timer.

### Appearance and settings (0.10.1)

<img src="../docs/settings-light.png" width="325" alt="Pre-0.12.0 simulated settings in Light mode showing Version 0.11.7 and the older menu-bar, detail and login switches"> <img src="../docs/settings-dark.png" width="325" alt="Pre-0.12.0 simulated settings in Dark mode showing Version 0.11.7 and the older layout">

*Simulated pre-0.12.0 Settings render (Version 0.11.7 and older layout), kept for historical reference only. In 0.12.0 Settings has grouped cards (**Appearance & power**, **Menu bar & startup**), a three-way **Menu bar** picker replacing Show Percentage, and **Battery Info…** in the footer; no 0.12.0 Settings screenshot has been rendered.*

Open **Settings** in the popover. Changes take effect immediately; **Done**
closes the window. **System** follows macOS and is the default. **Light** and
**Dark** override the appearance for Clot, including its confirmation dialogs.
The menu bar keeps the system's template icon color for contrast. Clot honors
Reduce Motion when showing the popover and Settings.

**Menu bar** (the 0.12.0 three-way display picker; previously the **Show
Percentage** switch, which is still used as a legacy fallback) controls the
menu bar only. **Show Battery Details** controls the health, cycles and
temperature row. **Launch at Login** reads the current macOS registration;
changing the appearance or opening Settings never registers the app. If
approval is needed, open Login Items from Settings and return to Clot to see
the updated status. On ad-hoc/local builds `SMAppService` Launch at Login is
unavailable (status NotFound) and the in-app switch stays disabled; no login
registration tests are planned in the source-only plan. To start Clot at login,
copy the locally built app to a stable location yourself (for example
`/Applications`) and add it manually with **+**/**–** in **System Settings →
General → Login Items & Extensions** (Login Items on macOS 13). The build
script never installs, copies or registers the app, and rebuilding or replacing
an ad-hoc bundle may require re-adding it. Since 0.12.0 the controls are
grouped under **Appearance & power** and **Menu bar & startup**; see
[Menu-bar display and Settings](#menu-bar-display-and-settings-0120).

## Phase 9 preview

Build with `./menubar/build.sh --preview`. Open `build/Phase-9/Clot.app` after
quitting any other copy. This local preview (0.9.1, `local.clot.menubar.preview9`)
includes **Charge Limit…**. The [five choices and confirmation steps](#charge-limit-preview-phase-86)
are the same as in Phase 8.6. Opening the menu reads battery data. Only the
separate panel can change a limit.

The [Clot palette](../docs/design-palette.md) guides the native overview.
The gauge represents **current charge**. Clot doesn't infer a configured limit
or a “Holding” state from the percentage. The monochrome status icon becomes
a bolt while charging and an outline drop while discharging. The overview
still shows the percentage if you hide it in the menu bar.

- **Health** shows the system's condition when available. `≈` marks a capacity
  estimate: full-charge capacity divided by design capacity, rounded to the
  nearest percent and capped at 100%. The value can differ from Apple's
  Maximum Capacity and can fluctuate.
- **Cycles** shows the reported cycle count. **Temperature** uses °C. A dash
  means the reading is unavailable. Stale data clears the gauge and details.
- **Settings → Show Percentage** and **Show Battery Details** default to on.
  The preview remembers them independently. Hiding the details also skips
  the queries for that display. Enabled temperature alerts work independently.
- **Settings → Launch at Login** uses macOS Service Management. Keep the app
  at a stable path before enabling it. If macOS requires approval, follow the
  link to Login Items in System Settings. Clot checks the resulting status
  once and reports any uncertainty. Quitting Clot leaves the setting in place.
  To disable it, uncheck the item or use System Settings. On ad-hoc/local
  builds `SMAppService` returns NotFound and cannot register; use the manual
  **System Settings → General → Login Items & Extensions** (+/–) alternative
  with a stable app copy instead, and note that no registration tests are
  planned.


## Charge Limit preview (Phase 8.6)

Run `./menubar/build.sh --experimental` to build `build/Phase-8.6/Clot.app`.
It contains a real charging control and has a separate bundle ID. The regular app stays read-only, and this build
leaves the earlier Phase 8.3 preview in place. Use one copy at a time.

[Phase 8.6 verification](../docs/standalone-charge-control.md#phase-86-five-limit-preview)
used simulated charging. The [live picker trial](../docs/standalone-charge-control.md#phase-87-live-90-picker-test)
verified 80% → 90% → 80% while unplugged. A [second trial](../docs/standalone-charge-control.md#phase-88-live-95-picker-test)
verified 80% → 95% → 80%. The 100% choice has only been tested in simulation. Use the preview only for supervised testing.

1. On the tested Mac (Mac16,12, macOS build 26C62), unplug the charger and
   any powered dock. Quit other charging managers.
2. Open **Charge Limit…** above **Refresh**. The current macOS setting is
   preselected. Choose **80%, 85%, 90%, 95% or 100%** and select **Review**.
3. Check the current and proposed limits. Only **Set to …** requests a change.
   Reviewing the current limit closes the panel without a change.
   Cancel is the default. The two steps share a one-minute deadline.

Stay unplugged until the panel closes. If you reconnect power, cancel the
review. The helper checks for [power-source changes during confirmation](../docs/plugged-in-charge-limit.md#power-changes-during-confirmation),
even if you are back on battery by the time you respond. A reported change
or a failed check stops the request. A change can still happen after the
last check.

**100% is a percentage choice.** Clot cannot infer whether limit enforcement
is disabled from that number. If macOS reports a disabled limit or returns
a different value, verify the setting in **System Settings → Battery → Charging ⓘ**.
Clot makes no automatic retry.

**The limit persists after you quit.** If the panel closes unexpectedly or
the result is uncertain, check **System Settings → Battery → Charging ⓘ**
before trying again. To restore an earlier limit, first confirm it is still
the intended choice. Select it in Settings, click Done and reopen to verify.
If you quit Clot while the dialog is visible, dismiss it with Cancel.

The earlier [live menu test](../docs/standalone-charge-control.md#phase-84-live-menu-test)
verified 80% → 85% → 80% while unplugged and confirmed 80% after quit. A [separate AC observation](../docs/standalone-charge-control.md#phase-85-charging-stopped-at-80-on-ac)
recorded charging from 73% through 80%, then four readings at 80% with
charging stopped. The preview was closed throughout.

## Updates and recovery

Clot reads once on launch and after wake. It listens for changes on the main
run loop, combining a burst of notifications into one refresh. While a menu
is tracking the pointer, automatic refresh work waits for the default run-loop
mode. Reopen the menu for a fresh snapshot. The button, tooltip and accessibility
label update without opening the menu.

Sleep clears the previous sample. An unavailable percentage hides the last
update time. A new partial reading can still show the power source. The shared
reader cannot distinguish a missing internal battery from some temporary
failures. Either case can cause two more reads, after 5 seconds and then 30
seconds. After that, the battery reader waits for a change, a user refresh,
or wake. The popover refreshes the power fields independently while open.

Since 0.11.9, a wake notification received while Clot is already awake also
recovers a missed sleep notification or an armed retry: when no read or
follow-up is already in flight, wake cancels the retry timer, resets the retry
budget and starts one fresh read. A fresh reading refreshes silently; a stale
or retrying reading repaints at once. Duplicate wake notifications add no
work, stale data clears only when a read returns a valid percentage, and an
invalid result starts the 5-second and then 30-second retries again. See
[Wake recovery and retry status](#wake-recovery-and-retry-status-0119).

The hint reports the current state: **Reading unavailable — retrying
automatically** only while a retry timer is armed, **Reading unavailable —
refresh to retry** when no retry is armed (including while a retry read is in
flight), and **Manual refresh only — reading unavailable** when automatic
updates are unavailable. The standard dropdown shows the hint as a row; the
popover and status item include it in the tooltip and accessibility label.

If Clot cannot schedule a retry, the retry hint clears. If a source update
cannot be queued, Clot hides the previous reading and switches to manual
refresh. A read started before that failure cannot restore the old value.
Use **Refresh** or wake the Mac to read again. Relaunch Clot to retry
automatic updates.

## Source layout

- `main.blood` starts the monitor and connects the existing read-only adapter.
- `state.blood` controls the refresh lifecycle; `presentation.blood` formats
  the menu, tooltip and status item. Both can be tested without AppKit.
- `platform.blood` owns AppKit, the run-loop source, one-shot timers, and the
  notification observers. Quit cancels local timers and detaches callbacks before
  freeing their shared context. macOS retains an enabled recurring reminder.
- `package.blood` declares the native calls used by the menu-bar process.
  The build script checks the five public IOPowerSources imports before signing.
- `preview/` contains the shared palette, drawing helpers, Phase 9 overview, extra reads, settings, models and
  separate native manifest. `settings_model.blood` owns `MenuBarDisplay` and
  the legacy `ClotShowPercentage` migration; `onboarding_model.blood` owns the
  five onboarding pages and `ClotOnboardingSeen` logic. `classic.blood` keeps
  those bindings out of both the standard and Phase 8.6 builds.
- `popover/` contains the popover, shared controls, Settings, History and
  Battery Info windows, onboarding, theme preferences, icons and selection
  tests. `history_model.blood` and `load_model.blood` are the pure 30-day
  battery and System Load ring models; `health_model.blood` is the parallel
  capacity ring; `insights_model.blood` computes charging sessions, high-charge
  time, daily energy, the freshness-gated runtime estimate and the CSV
  output. The pure History text helpers (`history_ago_text`,
  `history_scope_label`, `history_axis_labels` and the column-inspection
  caption `history_inspect_text`) live in `history_model.blood`.
  `history_store.blood` is the pure format-v2 codec (encoder writes v2;
  decoder accepts v1 and v2; table-driven CRC-32 and a single-allocation
  encode). `history_protection.blood` holds the pure restore-state
  classification, save/backup gating and truthful recovery/clear copy.
  `history_io.blood` and `history_file.m` are the popover-only
  persistence path; `insights.blood` reads the aggregate History snapshot and
  exports CSV through `clot_history_export_path` / `clot_history_export`
  (`~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv`, only on an explicit click),
  and `capacity_reader.blood` performs the fail-closed `BatteryData` capacity
  read. `StoreSys` is popover-only: classic builds stage `plain.blood`, whose
  `StoreSys` stub reuses `objc_release`. The standard, Phase 9 and Phase 8.6
  builds contain no History symbols or History filesystem imports. See the
  [architecture notes](../docs/charging-architecture.md) for the v2 layout and
  data flow.

## Verification scope

`./menubar/build.sh --test` runs **44 menu/state and presentation, 23 isolated
CLI policy, 48 panel, 454 preview, 128 isolated
[policy](../policy/README.md) and 20 diagnostic/recovery** tests in development and release modes. The CLI
stage copies only `battery.blood`, `report.blood` and `battery_tests.blood`,
with no `power_sources.blood`, `PowerSourcesSys` or FFI manifest. They use
synthetic values and do not open a power source or touch the network. The
0.12.1 run passed 44/23/48/454/128/20 in development
and release with zero skips, plus both bridges, 99 charge-status cases, 12 preference snapshots, 68
power scenarios, 219 confirmation scenarios and 112 fake PowerUI cases. The presentation and History I/O fixtures passed
in both modes. The optional [layout check](popover/fixtures/layout/README.md)
also passed all 70 cases. **Recorded overnight run (26 December 2026,
[overnight review](../docs/overnight-review.md)): exit 0** — 39/39/283/12 in
development and release; notification and History file bridges passed; 38
charge-status cases passed (including separate AddressSanitizer and
UndefinedBehaviorSanitizer runs); 62 fake PowerUI cases passed with fake
Objective-C classes (no private-framework load or setter); preview lint
reported only 5 pre-existing `large_copy_struct` advices (`CapacityHistory`,
`History`, `HistoryData`, `LoadHistory`, `RuntimeSession`). All four menu-bar
variants (`--popover`, `--preview`, `--experimental`, default standard) built,
passed `blood check`, `check_imports`, ad-hoc signing and
`codesign --verify --deep --strict`; the built Phase-10 bundle reads back as
`local.clot.menubar.preview10` 0.12.0 / 120 (arm64), and the other three as
0.9.1/91, 0.8.6/86 and 0.4.0/4. The Phase 19 run had 290 preview tests: 40
battery History, 10 flow, 20 System Load, **33** History store codec (including
the modeled v1-only downgrade fixture and v1 upgrade cases), **7** history
protection (restore-state classification, recovery/clear copy and v1 backup
gating), 12 Health/capacity, **40** Insights, **27** settings-model, 8
onboarding-model, **5** selection, and the remaining pre-existing preview
tests (10 details-model, 14 estimate, 11 appearance, 7 cycles, 4 power, 14
alerts, 12 runtime, 9 reminder, 6 guide and 1 connected). **Original recorded run (26
December 2026, early morning EET, original code):** historical 39/36/273/12;
preview included 31 store, 37 Insights, 25 settings-model and 2 selection
tests (273 total). The 39 menu/state and presentation tests include
the 0.11.9 wake and retry cases (fresh silent wake, duplicate coalescing, retry
budget reset after wake, wake after exhausted retries, stale clearing only on
a good read, a queued dispatch with no pending work) and the retry hint and
tooltip mapping.

The historical 31 History store codec tests in the recorded 26 December 2026
early-morning run cover v2 round trips, header/flags/records, the 30-day
retention boundary, malformed v1 and v2 headers, invalid records, CRC
corruption, duplicate buckets, full 8,640-bucket windows, CRC table parity,
ring-wrap ordering, legacy v1 decode and re-encode as v2, legacy retention and
full legacy windows. The historical recorded offline release microbenchmark
covers only the v1 codec and synthetic data; it verified the 0.11.9 speedup and
byte-identical v1 output. **Current final snapshot** adds a modeled
v1-only downgrade fixture (a test-side model of documented v1 framing/version
checks, not the original older binary), corrected session/daily-energy tests,
visible unsaved state, no-clobber CSV export bridge tests, and a synthetic v2
codec benchmark recorded in [History v2](../docs/history-v2.md). The final
offline run is recorded in [docs/overnight-review.md](../docs/overnight-review.md)
(39/39/283/12 in development and release; 38 charge-status cases; 62 fake
PowerUI cases; both bridges; 33 store, 40 Insights, 27 settings-model and 5
selection in the 283 preview tests). The historical 31-store/37-Insights/
25-settings counts above remain historical for the original run. The 0.12.0 UI (Battery Info, CSV
export, onboarding, MenuBarDisplay picker, History inspection, dropdown/a11y
polish) is built into the ad-hoc 0.12.0 Phase-10 bundle. The
[Phase 20 session](../docs/phase-20-verification.md) used a disposable bundle
ID on Mac16,12 with macOS 27.3. It verified a byte-identical private backup
of synthetic v1 History, live v2 readings, export, one restart and Clear.
Other hardware, extended stability, VoiceOver and a full layout review
remain open.
(`clotHistoryInspect:`, `clotOnboardingNext:` and `clotBatteryInfo:` are
present only in the Phase-10 binary and absent from standard, Phase 9 and
Phase 8.6.) Short live idle and active samples on
25 December 2026 recorded CPU and memory on the 0.11.9 bundle (see below);
the Phase 20 session collected short CPU/RSS samples only, and energy was not
quantitatively measured. See the [read-only follow-up](../docs/charge-management.md)
to the [temperature](../docs/battery-temperature.md) and
[plugged-in charge limit](../docs/plugged-in-charge-limit.md) investigations.
Only the popover offers the guarded 80% → 85% change on AC. The seven Phase 15
investigations are summarized in
[advanced charging research](../docs/advanced-charging-research.md); none adds
code or enables an unsafe control.
It also checks permission handling and local notification requests against
an in-memory replacement for the macOS notification center, and runs the
[38 isolated charge status tests](experimental/charge-status/README.md) with a fake client.
The reminder model tests cover every five-minute time in both switch states.
The simulated center checks replacement, cancellation during submission, errors
and inaccessible notifications. Real permission prompts remain untested
(authorization was already allowed in the live session); real daily-reminder
delivery while Clot was closed was observed there, while live battery-alert
banners were not triggered.
The History file bridge (`history_file.m` with `history_file_test.m`) is
compiled with `-Wall -Wextra -Werror` and run offline in temporary
directories. It checks 0600/0700 creation, atomic replacement, symlink and
non-regular-file refusal, oversized-file rejection, detailed read states,
private no-clobber v1-upgrade backup creation/collisions/change detection,
failure cleanup, clear ordering with the backup sibling, and the shape of the
Downloads export path (without creating files);
the real Application Support path is inspected only as a string. Other native
checks run the notification bridge against an in-memory replacement and the
38 isolated charge-status cases with a fake client; the isolated CLI stage runs
the 23 offline policy tests from root `battery_tests.blood` in development and
release.
History persistence, the interactive UI and recovery were also exercised in a
supervised live session on 25 December 2026 using the **0.11.9** bundle
(Mac16,12, macOS 27.3; see
[Phase 13 live verification](../docs/phase-13-verification.md)). That record
describes 0.11.9/119 and History format v1. The Phase 13 session passed:
popover and History ranges, Clear History cancel and confirm, a new History
file, persistence across quit and relaunch, the normal sleep → wake gap with a
fresh post-wake reading, and daily reminder delivery while Clot was closed.
Short idle and active samples showed 0.0% CPU, `top` MEM about 54–56M and `ps`
RSS about 100 MB. Not verified live in that historical session:
loading/unavailable/blocked/retry hints,
History failure paths, live battery-alert delivery (no plug/unplug), Launch at
Login (blocked by the ad-hoc signature: `SMAppService` returned NotFound and no
signing identity was available; the source-only alternative is the manual
System Settings login-item path and no registration tests are planned),
quantitative energy use, the 1 s refresh interval, and charge-limit writes
(none were attempted). Layout was reviewed
interactively with no truncation or overlap observed; screenshots were not
regenerated.
The regression cases cover the narrow omitted-`Is Charged` battery rule,
wrong-type, lookup-failed, missing and contradictory flags,
fallback/disagreeing sources, and the fresh Discharging menu text.

The root `battery_tests.blood` has the 23 offline CLI policy tests now run in
the isolated `--test` stage. The live hardware read is disabled in root
`battery_live_tests.blood.in`, outside Blood discovery and not part of routine
offline verification. Only after separate approval, copy it (as
`battery_live_tests.blood`) with the root CLI sources and `package.blood` into a
disposable directory outside the repo and run
`blood test battery_live_tests.blood --tag live` there. The offline tests cover
the pure battery policy and the three-line CLI report.

In a separate native test on macOS 27.3 (Apple M4), a temporary build
replaced all five power-source calls with test functions. AppKit and the main
run loop were real. The test checked menu actions, accessibility labels, a
64-event burst, delayed retries, sleep/wake notifications, registration and
timer failures, and both menu and system termination. This verified the
bridge with simulated data. The original Phase 4.1 physical capture was a
read-only plug/unplug observation before the fix; it showed Battery Power with
Is Charging false and Is Charged omitted. After-fix verification included the
32 menu tests, the separate 23 CLI policy tests, and an AppKit replay of the
recorded values using synthetic input. The corrected temporary observer also
physically passed on 24 December 2026 on macOS 27.3 (Apple M4) at 80% across AC
Not charging → battery Discharging → AC Not charging; independent extra 3 s
and 10 s snapshots from the temporary observer agreed. In Phase 4.3 one
physical sleep/wake cycle on AC was verified with the temporary observer:
sleep cleared the reading, wake performed one read, and the app exited cleanly
via Quit Clot. A 15-minute stability sample was also collected; it is not
long-term proof. The macOS 13 deployment target was checked in the binary;
compatibility on older systems still needs testing.

The [architecture and acceptance cases](../docs/charging-architecture.md)
explain how battery state, events and presentation fit together.
