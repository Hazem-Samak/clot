# Clot Phase 3C.4 — Monitoring architecture and acceptance tests

**26 December 2026.** The standard [menu-bar app](../menubar/README.md) and
one-shot CLI read battery state through public APIs. [Policy](../policy/README.md)
is simulation-only. There is [no verified public charging API](independent-charge-control.md);
Clot does not invoke Shortcuts or enable SMC diagnostics.

The [last supervised session](phase-13-verification.md) covered 0.11.9 and
History v1. The [0.12.0 review](overnight-review.md) covers synthetic checks,
native views and builds. Read the [v2 migration notes](history-v2.md) before
changing versions. Live preview behavior, additional hardware, energy impact
and external security review remain open; see [compatibility and security](compatibility-security.md).
## Phase 10 popover boundary

The [popover target](../menubar/README.md#phase-10-popover) replaces the menu
with a transient `NSPopover` anchored to the status button. `platform.blood`
keeps lifecycle ownership. `popover/surface.blood` coordinates the child tasks
on the main thread and `popover/content.blood` constructs the AppKit views.
Classic targets use `plain.blood`. The existing menu is a fallback if native
view construction fails; the Phase 10 popover fallback keeps the legacy
charge-limit action out, while Phase 8.6 and Phase 9 retain it.

The popover first runs a read-only host/OS/arm64 preflight (`hw.model` =
Mac16,12, `kern.osversion` = 26C62, `hw.machine` = arm64); any sysctl failure
or malformed value fails closed as unsupported without spawning a child. The
child enforces the same exact host/OS/arm64 rule at entry and returns a distinct
non-offered status for an unsupported host; the popover shows non-retry
unsupported copy (“Limits unavailable on this Mac or OS”) and keeps selection/Review disabled rather than
inviting a retry. Other failures still leave the picker unavailable. Opening
or refreshing starts one `ClotLimit --read` child; repeated requests share an
in-flight read. The child validates its launch context and host, then reads an
enabled setting and the expected choices. No dialog or change runs on this
path. Only a normal exit carrying one of the five percentages is accepted. The
child bounds the private call at eight seconds. The parent stops waiting after
ten seconds. A late callback must match the tracked task and a live observer.

The selection stays local until Review. The child accepts only the canonical
baseline, different target and original monotonic timestamp. Both UI paths
share `review_change`: check the session and baseline, confirm with Cancel
as default, then check again—including the same host/OS/arm64 support rule
immediately before the setter—before a single guarded request. Only an
ambiguous `Unconfirmed` result (or an abnormal exit) returns a nonzero review
status; the popover treats that as sticky `blocked` for the rest of the running
process, disables Review and tells the user to check System Settings until
Clot is quit and reopened. Clot never retries or silently restores an
uncertain write. An enabled matching readback is required for success. Open,
Refresh, selecting a segment, power notifications, wake and timer expiry have
no write path.

The info button and ⌘I toggle a local guide. Selecting a new 100% target
expands the same guide. Neither action starts a child or renews the session.
The guide explains macOS charging behavior without predicting a restart
level. The [sailing simulation](standalone-charge-control.md#phase-124-sailing-mode)
runs in a separate offline test package. No app target consumes its advice.
Lowering the saved limit never requests an adapter switch or a discharge.
The [temporary charging research](standalone-charge-control.md#phase-122-conflicting-override-flags)
uses a separate diagnostic that is excluded from every app bundle.

### Daily limit reminder

The popover stores one canonical decimal string under `ClotDailyReminder`.
The value is minutes since midnight on a five-minute grid, plus 1440 when
enabled. Missing or malformed values display as off at 09:00. An explicit
switch action can request permission; opening the window or changing the
time cannot. The setting is independent of the four event-driven alerts.

After authorization, `notifications.m` submits one repeating
`UNCalendarNotificationTrigger` with local hour and minute and identifier
`clot.daily`. A stable identifier lets macOS replace the previous request.
The bridge serializes submissions on the main queue and keeps the latest
edit. Cancellation removes only that identifier and handles late callbacks.
The UI reports submission failures separately from authorization. An enabled
preference is reconciled on launch and when notification access is rechecked.
The OS owns delivery, including while Clot is closed. The reminder uses
no app timer, battery observation or charge-control task.

### Settings window and appearance

The popover owns a reusable, nonmodal settings window. Display controls and
appearance are local preferences. System clears the application override;
Light and Dark set a process-local AppKit appearance. The child reads the same
preference only when creating a dialog. No appearance arguments are added to
the charge protocol. The application status item remains a system template.

Switches pass their final state to the login policy. The older menu passes its
previous checkmark. Both map to an explicit intent, then recheck macOS before
making at most one registration request. Reopening Settings or returning from
System Settings refreshes the display without registering anything.

## Phase 13 persistent History boundary

The Phase 10 preview (0.11.8; format v2 and capacity records in 0.12.0) is the
only target that saves History. It keeps battery levels, System Load and
aggregate battery capacity for the trailing 30 days in
`~/Library/Application Support/local.clot.menubar.preview10/history.bin`.
Standard, Phase 9 and Phase 8.6 builds remain read-only and non-persisting:
they stage `plain.blood`, whose `StoreSys` stub reuses `objc_release`, and do
not include `history_io.blood`, `insights.blood` or `history_file.m`. Their
binaries contain no `clot_history_*` symbols and no new filesystem imports.
For non-popover builds, `check_imports` in `menubar/build.sh` rejects
History-bridge filesystem imports (`open`, `openat`, `rename`, `renameat`,
`unlink`, `unlinkat`, `fsync`, `fchmod`, `mkdir`, `stat`, `lstat`, `fstat`,
`fstatat`, `read`, `pread`, `close`, `chmod`); `write` remains allowed as a
pre-existing runtime import.

**Data flow.** `history_model.blood`, `load_model.blood` and
`health_model.blood` are pure ring models keyed by UTC wall-clock bucket (five
minutes; 8,640 buckets; 72 columns for the 6-hour, 24-hour, 7-day and 30-day
views at 1, 4, 28 or 120 buckets per column). `history_model.blood` also holds
the pure History text helpers (`history_ago_text`, `history_scope_label`,
`history_axis_labels`, and the column-inspection caption
`history_inspect_text`). `health_model.blood` holds the parallel capacity ring
(design and full-charge capacity in mAh plus the latest reading timestamp per
bucket; readings are validated as 1–1,000,000 mAh, health is capped at 100%,
and the loss is measured from the peak full-charge capacity in the window). A
wall-clock regression merges earlier samples into their bucket or keeps newer
data; it never clears History. Samples older than 30 days relative to the
newest accepted sample are ignored. Missing buckets stay gaps.

**Format version 2 (0.12.0).** `history_store.blood` is the pure version-2
codec. Header (32 bytes): magic `CLOTHIST` `0..8`; version `u16` `8..10`
(encoder writes 2, decoder accepts 1 and 2); capacity record count `u16`
`10..12` (reserved zero in v1); battery count `u32` `12..16`; load count `u32`
`16..20`; payload length `u64` `20..28`; CRC-32 `u32` `28..32` over header
bytes `[0..28]` plus the payload. Payload records (little-endian): battery
28 bytes (`bucket u64`, `level u8`, `low u8`, `high u8`, `flags u8`,
`first_ns u64`, `last_ns u64`; flags bit 0 = charging, bit 1 = discharging,
value 3 invalid; v1 only knows charging 0/1 and restores
`discharging = false`); load 24 bytes (`bucket u64`, `sum u32`, `count u16`,
`peak u16`, `last_ns u64`); capacity 24 bytes (`bucket u64`, `design_mah u32`,
`full_mah u32`, `last_ns u64`). Each section holds at most 8,640 records; the
largest valid payload is 8,640 × (28 + 24 + 24) = 656,640 bytes and the
**largest valid store is 656,672 bytes** (32-byte header included), below the
1 MiB read cap. Encoding drops records outside the trailing window relative to
the later of the save wall time and the newest stored sample. Decoding fails
closed on any malformed, corrupt, oversized, duplicate, unknown-version or
out-of-range input, drops valid records outside the window relative to the
load time, and always returns an empty runtime estimate. A valid v1 file has
no capacity records; it decodes with empty capacity and `discharging = false`.
Before the next accepted reading re-encodes it as v2, the upgrade requires the
original v1 file still present and passing v1 header, framing and CRC
validation (including its stored header CRC) and a private fixed
`history.v1.bin` backup (0600, published atomically without overwriting an
existing entry); a changed/missing/invalid original or conflicting backup
blocks migration and leaves both entries untouched. The backup holds original
v1 bytes only, cannot restore newer v2-only readings (copy the v2 file aside
before downgrading), and may outlast rolling 30-day History until Clear History
or manual removal. A failed restore leaves the original file untouched and
blocks saves for the session while monitoring continues in memory until
relaunch retry or Clear History: Clear removes any Clot-made backup first and
stops if it cannot be removed, then attempts `history.bin`; a failed main
removal may leave only `history.bin`, and exports remain. A v1-only build
(0.11.8/0.11.9) rejects a v2 file, starts with empty History and
writes a fresh v1 file on its next save, losing v2 History and capacity
records unless the exact v2 file was kept. There is no automatic downgrade. The current snapshot adds a modeled v1-only
downgrade fixture (a test-side gate mirroring the documented v1 header,
framing and flag constraints—not the original older binary) and a synthetic
v2 codec benchmark, both recorded in [History v2](history-v2.md); the
historical 31 store tests remain as recorded.

The 0.11.9 codec optimization is retained in v2: CRC-32 is table-driven with
slicing-by-16 for inputs of at least 1,024 bytes, bucket validation is
range-based without divisions, and encode walks the ring chronologically in a
single allocation with offset arrays. The historical recorded offline release
benchmark for the 0.11.9 codec covers only the synthetic full 30-day **v1**
store (449,312 bytes): encode fell from about 2.7 ms to 0.16 ms (roughly
16–17×), decode from about 2.7 ms to 0.25 ms (roughly 11×), and CRC-32 from
about 2.6 ms to 0.11 ms (roughly 24×). Encode and CRC use about 51 KB of stack;
decode's pre-existing ~700 KB stack use under ASan is unchanged and remains a
residual. The current snapshot records a separate synthetic benchmark for the
**v2** encoder/decoder (full 30-day v2 store with capacity records) in
[History v2](history-v2.md); no live CPU, memory or energy measurement was
made, and no timer or polling was added.

**In-memory size.** `HistoryData` is one fixed-size value copied into the
surface: battery `History` 207,368 bytes (8,640 × 24-byte buckets + 8-byte
newest timestamp), `LoadHistory` 138,248 bytes (8,640 × 16-byte buckets + 8),
`CapacityHistory` 138,248 bytes (8,640 × 16-byte buckets + 8), and the embedded
session-only `RuntimeSession` 528 bytes — **484,392 bytes** in total. The
transient encoded buffer is at most 656,672 bytes for a full v2 store.

**File bridge.** `history_io.blood` wraps the Objective-C `StoreSys` service
(`clot_history_path`, `clot_history_read`, `clot_history_save`,
`clot_history_clear` in `history_file.m`). The bridge derives the path from
Application Support plus the bundle identifier, with a safe fallback to the
Phase 10 identifier. Reads and saves open the parent directory with
`O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW` (refusing a symlink at the
app-directory component while normal system ancestor links resolve), then open
the leaf relative to that descriptor. Reads use
`O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK`, reject non-regular files and
symlinks, reject files over 1 MiB rather than truncating, read at most the
initial size and require the size to be unchanged. Saves create missing parent
directories with mode 0700 without touching existing ones. Each save writes a
unique sibling temporary file relative to the parent descriptor, opened with
`O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW` and mode 0600, applies
`fchmod`, writes all bytes, `fsync`s, checks `close`, publishes with
`renameat` over the destination (replacing a symlink entry, never following
it), and fsyncs the parent best-effort. Any failure unlinks the temporary file
and leaves an existing destination intact. Phase 19 adds detailed read
classification and `clot_history_upgrade_save`. An upgrade save requires the
original entry still present and valid v1 (magic, version, reserved field,
exact framing and a CRC matching the expected header CRC carried from restore)
plus a private fixed `history.v1.bin` backup (0600, same owner, single link,
atomic no-clobber publish; an identical existing backup is accepted without
rewriting). Missing, changed or invalid originals and conflicting backup
entries fail safely with both entries untouched. Clear uses `unlinkat`
relative to the parent descriptor: it removes any Clot-made `history.v1.bin`
backup first and stops with an error if that removal fails (other than ENOENT),
preserving `history.bin`; only after backup removal succeeds or is absent does
it attempt `history.bin`. A failed main removal is reported and may leave only
`history.bin`. Missing entries or a missing parent succeed; symlinks are
unlinked as entries; directories fail. The bridge does not defend against
another process that can write to the same directory or a parent directory.

For **CSV export** (0.12.0, current snapshot), `history_file.m` also exposes
`clot_history_export_path`, which returns
`~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv` with a validated 15-character
UTC timestamp and creates no file, and a separate `clot_history_export`
bridge used only for export. `insights.blood` calls
`clot_history_export_path` and passes the absolute Downloads path to
`clot_history_export`, which writes a `0600` sibling temp file in the
already-existing parent directory and publishes it with
`renameatx_np(..., RENAME_EXCL)`. If the destination already exists (regular
file, symlink, directory or other entry), the export fails with a distinct
collision code and leaves the existing entry untouched; it never creates or
changes the Downloads directory and never follows or replaces a destination
symlink. On failure the temp file is removed. The low-level
`clot_history_save` remains the History-store replacement entry point (and
still accepts any absolute path), but the CSV path no longer uses it. Export
runs only from the explicit `clotInsightsExport:` button click and never on
open, a timer or in the background; the UI reports success, collision (which
existing file was left untouched) or failure. Clear History never removes
previously exported CSV files.

**Lifecycle.** `start_surface` calls `restore_history` once before the first
reading. Restored data fills only the in-memory History rings (levels, loads,
capacity); it is never a live reading and does not affect freshness, alerts,
the power snapshot, the cycle baseline or runtime. A missing file starts empty
normally. A valid v1 file is decoded with empty capacity and
`discharging = false`; the first v2 replacement requires the original still
present and passing v1 header, framing and CRC validation (matching the
restored header CRC) plus a private fixed `history.v1.bin` backup (mode 0600,
atomic no-clobber; changed original or conflicting backup blocks migration)
before re-encoding as v2. Any failed restore (unreadable, corrupt,
oversized, symlinked, unknown version or restore failure) leaves the original
untouched, clears the in-memory rings, and blocks saves for the session while
monitoring continues in memory until relaunch retry or Clear History. Each
accepted recordable reading (percentage 0–100 and nonzero wall time) updates
History immediately; a valid capacity sample from the same reading updates the
capacity ring; then the whole snapshot is saved at once, with no timer or
debounce. The save anchors the retention window at the later of the triggering
reading's wall time and the newest stored sample (`levels.newest_ns`,
`loads.newest_ns` or `capacity.newest_ns`): in normal forward time that is the
current reading's wall time; if the wall clock steps backward, retention stays
anchored at the newest stored sample, so newer saved records are not dropped
from the file and a rejected out-of-window sample cannot overwrite a good file
with an empty store. Sleep and stale passes supply zero timestamps, so nothing
is recorded, existing History is preserved and runtime resets. Invalid
readings record and save nothing and reset runtime. A failed save keeps
in-memory History for the session and visibly shows the unsaved state—the
first History footer changes to `History couldn’t be saved.` until a later
save succeeds, and Battery Info also reflects the unsaved state rather than
presenting the data as saved. Runtime remains session-only and monotonic and
is never restored.

**Clear flow.** `Clear History…` opens a native confirmation (`Clear History?`;
Cancel first and default, Clear History second). Only confirmation calls
`clot_history_clear`, which removes any Clot-made `history.v1.bin` backup
first and stops if it cannot be removed (preserving `history.bin` and
reporting failure); after the backup is gone or absent it attempts
`history.bin`, and a failed main removal may leave only `history.bin`.
Success (both entries removed or absent) resets the restore state to missing,
empties in-memory levels, loads, capacity and runtime and repaints; the current
reading, preferences, power snapshot, cycles and alert state are untouched.
Failure shows an error alert and leaves in-memory History and restore state
unchanged. The History range, metric and selected-column inspection are
session-only and are not stored in the file. Previously exported CSV files in
Downloads are not removed by Clear History.

**Known limitation.** Retention uses UTC wall-clock timestamps. Moving the
system clock forward by more than 30 days and saving can still drop older
records; correcting the clock back can leave new readings ignored until the
clock is within 30 days of the newest stored sample or Clot is relaunched.
Restoring while the clock is behind also filters records that then look
future-dated. This is a limitation, not a feature.

**Verification scope.** The historical recorded run of the frozen
original code has **273 preview tests**, including 40 battery History,
10 flow, 20 System Load, 31 History store codec tests (v2 round trips,
header/flags/records, legacy v1 decode and re-encode as v2, malformed
headers/records, CRC, duplicates, full windows, wrap ordering), 12
Health/capacity, 37 Insights tests (sessions, high charge, daily energy, runtime
with the 30-minute freshness gate, CSV), 25 settings-model and 8
onboarding-model tests. **Historical final recorded run (26 December 2026,
early morning EET, frozen code):** `./menubar/build.sh --test` exited 0 with 39
menu/state, 36 panel, 273 preview and 12 policy tests in development and
release; the offline notification bridge, offline History file bridge and 38
charge-status cases passed; preview lint reported only 5 pre-existing
`large_copy_struct` advices. All four menu-bar variants built ad-hoc, passed
`blood check`, `check_imports` and strict `codesign` verification, and read
back as `preview10` 0.12.0/120, `preview9` 0.9.1/91, `preview86` 0.8.6/86 and
`local.clot.menubar` 0.4.0/4 (arm64); the new selectors were present only in
the Phase-10 binary. `history_file_test.m` ran the bridge with `-Werror` in
temporary directories, including the export path shape without creating files.
Those historical results are synthetic/offline only and are preserved
separately. **Final offline run for the current snapshot (26 December 2026,
[overnight-review.md](overnight-review.md)):** **39 menu/state, 39 panel, 283
preview and 12 policy** tests in development and release; 38 charge-status
cases; **62 fake PowerUI cases**; notification and History file bridges passed.
The 283-preview composition includes **33 store**, **40 Insights**, **27
settings-model** and **5 selection** tests, a modeled v1-only downgrade fixture
and synthetic v2 codec benchmark in [History v2](history-v2.md) (the fixture is
a test-side model, not the original 0.11.9 binary), corrected
session/daily-energy tests, visible unsaved state, no-clobber export bridge
tests, and the host preflight/final-recheck/unsupported/unconfirmed guard tests
described in [Compatibility and security](compatibility-security.md). The
current Phase 19 branch passes 403 tests per mode — 39 menu/state, 23 CLI
policy, 39 panel, 290 preview (including 7 History recovery/protection tests)
and 12 policy — plus both bridges, 38 charge-status cases and 62 PowerUI
guards, with no live tests; five `large_copy_struct` advisories remain
unsuppressed. The supervised live
session on 25 December 2026
(Mac16,12, macOS 27.3 build 26C62, **0.11.9 build 119**, History format v1;
see [Phase 13 live verification](phase-13-verification.md)) verified the
interactive History ranges and metrics, Clear History cancel and confirm, a
new History file, persistence across quit and relaunch, layout without
truncation or overlap, and short idle and active CPU/memory samples. Still not
verified live: loading/unavailable/blocked/retry hints, History failure paths
(save failure, clear failure, corrupt/oversized/symlinked/unreadable file),
real disk-full or permission failures, quantitative energy use, live
battery-alert delivery, live plugged-in charge-limit writes (none were
attempted), and every 0.12.0 addition — v2 encode/decode in a running app,
capacity persistence, the v1→v2 upgrade, Battery Info/CSV export, History
inspection, MenuBarDisplay and onboarding.

## Phase 14 Battery intelligence and Phase 16 interface

**Pure computations.** `insights_model.blood` computes everything from the
saved History snapshot and a caller-supplied wall clock; it touches no
hardware, files, network or timers. Charging sessions are inferred from
per-bucket charging flags, may bridge up to two missing five-minute buckets
(ten minutes) inside a session, and end at any occupied non-charging bucket.
Because only the latest sample's charging state is stored, a session's start
is the **latest** sample timestamp of its first charging bucket (the only
confirmed charging representative) and its end is the latest sample timestamp
of its last charging bucket; earlier or unobserved minutes in those buckets are
not claimed. High-charge time counts occupied buckets whose latest level is at
or above the threshold (80% in Battery Info) at five estimated minutes each.
Daily energy assigns each occupied System Load bucket to the local day of its
UTC start using the current UTC offset (accepted −14 h…+14 h), with 288
expected buckets per day and today partial; each bucket's fractional
watt-hours are carried at fixed-point precision and the completed day is
rounded half up to hundredths exactly once, so per-bucket rounding error does
not accumulate. When Foundation cannot supply a local timezone the view labels
the card as UTC and says so. The History runtime estimate requires an unbroken
Discharging + Disconnected record, at least 10 minutes and 3 percentage points
of loss, no gap over 30 minutes, and no increase in level;
`history_runtime_minutes_recent` adds a **freshness gate** — the newest
recorded battery sample in the same window must be at most `max_age_ns` old
(Battery Info uses 30 minutes, matching the estimator's gap bound, inclusive
boundary) — so a restored or stale trend is never presented as current. CSV
output has 13 aggregate columns and UTC timestamps; cells are numbers, booleans
and UTC dates only.

**Battery Info controller.** `insights.blood` owns the non-modal window opened
from Settings → **Battery Info…** (`clotBatteryInfo:`). It reads only the
in-memory History snapshot, the wall clock and `NSTimeZone.localTimeZone`;
computes the view in `insights_view.blood` (including the visible unsaved
state when a History save has failed); repaints on an appearance change while
open; and has no polling timer. `clotInsightsExport:` computes the CSV and
writes it via `clot_history_export_path` / `clot_history_export` (atomic
no-clobber publish; an existing file/symlink/directory is left untouched and
reported as a distinct collision), then shows a result alert;
`clotInsightsDone:` closes the window. Export runs only on that explicit
click and Clear History never deletes exported CSV files.

**History chart inspection.** The History view keeps a session-only selected
column index (0–71, −1 = none). The caption is recomputed on each repaint from
the current data, range, metric and clock by `history_inspect_text`:
Battery shows the newest reading and age (plus `· Charging` when the latest
reading was charging); Power shows average/peak watts and age; an empty
column says `No reading in that interval.` Activating the same column again
clears it; changing metric or range or clearing History resets it; closing and
reopening the History window in the same session keeps it. A capsule behind
the bar marks the selection and bars carry column accessibility labels and
help text.

**Menu-bar display, Settings and onboarding.** `preview/settings_model.blood`
defines `MenuBarDisplay` (`icon_percentage`, `icon_only`, `percentage_only`
stored under `ClotMenuBarDisplay`). A valid stored string is authoritative;
otherwise a legacy `ClotShowPercentage = false` maps to Icon only and on,
missing or wrong-typed maps to Icon + %. Writing a mode persists the string,
mirrors the legacy boolean and reads both back. The classic native menu
checkmark reflects the effective mode. `preview/onboarding_model.blood` defines
five ordered pages, their copy and primary button titles; `ClotOnboardingSeen`
is read at first launch (missing/false/wrong-typed shows onboarding, only an
explicit true hides it) and written true on Get Started or Skip;
`onboarding.blood` / `onboarding_view.blood` own the window, Return/Escape key
equivalents and repaint. The Reduce Motion check (`motion_enabled`) gates the
popover show animation and utility-window animation for Settings, History,
Notifications, Battery Info and onboarding.

## Phase 13.1 wake recovery and retry messaging

`MenuState.retrying` is the single public field that records whether a bounded
5 s or 30 s retry timer is armed; it replaces the private armed flag so state
and hint cannot drift. A wake event received while not sleeping (a missed
sleep notification or an armed retry) starts one fresh read when neither a
read nor a pending follow-up is in flight (`in_flight || pending` coalesces,
while a queued dispatch with no pending work does not swallow wake). That read
resets the retry budget and cancels an armed retry timer. A fresh reading is
refreshed silently without clearing or hiding it; a stale or retrying state
repaints immediately (`RENDER`). Duplicate wake while in flight returns no
extra work, stale clears only on a completion with a valid percentage, and an
invalid completion rearms retries from 5 s. The existing sleep → wake path is
unchanged: sleep invalidates the sample and increments the generation, and
wake starts one follow-up read.

`menu_hint_text` maps the state to: empty for fresh automatic; `Manual refresh only`
for fresh manual; `Reading unavailable — retrying automatically` for stale
automatic with `retrying`; `Reading unavailable — refresh to retry` for stale
automatic without `retrying` (including while a fired retry read is in
flight); and `Manual refresh only — reading unavailable` for stale manual. The
tooltip appends the hint. In the popover, an unreadable limit offers Refresh.
An unconfirmed or abnormal review exit instead puts the popover into
[recovery](charge-management.md#if-a-change-is-unconfirmed). The running process
discards the choice and deadline, skips further limit reads and offers the
Battery pane on either power source. Monitoring continues.

Offline state and presentation tests (39 combined: 17 state and 22
presentation) cover fresh silent wake, duplicate coalescing, the
30 s → wake → failure → 5 s reset, wake after exhausted retries, stale
clearing only on a good read, a queued dispatch with no pending work, and the
retry hint, tooltip and tracking. In the supervised live session on
25 December 2026 ([Phase 13 live verification](phase-13-verification.md)), the
normal physical sleep → wake path passed (process alive, `history.bin` updated
at wake, empty buckets 20:25–20:40 between 20:20 and 20:45, fresh post-wake
reading with no pre-sleep value shown as current) and the AC hint `Unplug to
change your limit` was observed with the picker and Review… disabled. The
awake-wake rule, missed sleep notifications, armed-retry cancellation, the
retry hint states, the other hint copy changes, live battery-alert delivery and
Launch at Login were not verified live: battery alerts were not triggered (the
battery held at 80% on AC at the saved 80% limit, Not charging; no plug/unplug
was performed) and Launch at Login was blocked by the ad-hoc signature
(`SMAppService` returned NotFound; no signing identity was available).

## Battery temperature investigation

The Phase 13 temperature investigation is recorded in
[battery temperature sources](battery-temperature.md). It is desk research
using the local SDK, Apple's open-source PowerManagement code and public
reports; no live hardware, registry, SMC or root observation was run. The
recommendation is to keep the documented IOPowerSources `Temperature` key and
the em dash for missing or invalid values. A registry fallback is not added
from desk research alone: the registry keys' type and unit are undocumented
and changed layout in macOS 27, so a conditional fallback would need one
supervised, owner-approved, unprivileged read-only observation on the target
Mac first, with fixed per-source units and fail-closed checks. SMC, root,
privileged helpers and private frameworks remain excluded. Clot's behavior is
unchanged: IOPowerSources temperature only, with an em dash when unavailable.

## Phase 9 preview boundary

The [Phase 9 preview](../menubar/README.md#phase-9-preview) builds separately.
The status item uses the same reducer as the standard monitor. The overview
uses native AppKit views and renders a snapshot on menu construction. A missing
or stale percentage suppresses extra queries, the previous level and its
timestamp. If the view cannot be built, the menu keeps its plain text rows.

With details visible, the preview looks for a single present internal battery.
It reads health, cycles and temperature from IOPowerSources. If health or
cycles are absent, it checks `BatteryInstalled` on `AppleSmartBattery` and
reads only the required `CycleCount` or `BatteryData` property. It uses the
integer `FullChargeCapacity` and `DesignCapacity` fields to calculate the
approximation marked `≈`. It never treats normalized `MaxCapacity` as health.
The registry layout may vary between hardware and OS versions.

Display preferences use the preview's `NSUserDefaults` domain. The login item
is the main app itself. The menu checks `SMAppService` status and the explicit
action checks it again against the original checkmark. A stale selection cannot
reverse a newer choice. Only a definite transition starts a registration or
removal, followed by one status check. On ad-hoc/local builds `SMAppService`
is unavailable (NotFound), so the in-app switch stays disabled and no login
registration tests are planned; the source-only alternative is for the user to
keep a copy at a stable path and add/remove it manually with **+**/**–** in
**System Settings → General → Login Items & Extensions** (Login Items on
macOS 13). The separate `ClotLimit` panel retains
the [Phase 8.6 safeguards](standalone-charge-control.md#phase-86-five-limit-preview).

## Existing CLI
- Keep `battery.blood` as the pure core: `select_internal_battery` excludes UPS/external sources; `BatteryReading.from_sample` validates capacities and derives `ChargeState`/`ExternalPower`; `BatterySample.unavailable()` represents missing data.
- Keep `power_sources.blood` as the read-only adapter: `PowerSourcesSys` uses public IOKit/CoreFoundation calls and `read_sample` preserves external power via `unavailable_with_external_power` when battery fields are missing.
- Keep `main.blood` -> `read_sample` -> `from_sample` -> `render_report` unchanged: one sample, the same three-line `Battery`/`Charging`/`External power` output, and no extra behavior.
- **Omitted charged key (Phase 4.1).** Ordinary discharging is unchanged: explicit `Is Charging` false and `Is Charged` false with Battery Power still reports `Discharging`. Separately, when the direct "Power Source State" is Battery Power, the providing source agrees it is Battery Power, the battery is present, `Is Charging` is explicitly false and `Is Charged` is genuinely omitted, `BatteryReading.from_sample` also reports `Discharging`. The raw `is_charged` remains `None`; `BatterySample` provenance distinguishes a Boolean key, a genuinely omitted key, a wrong-type value, a failed key lookup, direct/provider agreement, disagreement and provider fallback. Missing, malformed, contradictory, absent-battery, AC, UPS, fallback and disagreeing-source readings keep their previous classification, and the percentage is not an input.
- Invalid, absent, or contradictory inputs remain `None`/`Unknown`; never substitute a UPS or invent a percentage. Default runtime performs no SMC access and no writes.

## Menu-bar design
- **Boundaries.** A pure monitor-state module owns freshness, coalescing, and stale/recovery transitions. An event/IO adapter owns run-loop resources and calls the existing read path. A standalone menu-bar executable owns presentation and imports the shared pure modules plus its adapter, never `clot.main` or CLI-only code.
- **CLI isolation.** The CLI import graph stays free of event, menu-bar, settings, and policy modules; presentation renders `BatteryReading` plus freshness rather than calling `render_report`. `render_report` remains the CLI contract.
- **Event source.** The menu-bar adapter schedules public `IOPSNotificationCreateRunLoopSource` on its main run loop as the change trigger, using no private notifications. The callback only marks a refresh pending; it does not read or draw inline.
- **Ownership.** The adapter owns the create-rule source: schedule once, remove from the run loop before `CFRelease`, and keep the callback context alive until the source can no longer invoke it. Teardown is serialized on the run-loop owner and idempotent; no callback outlives its owner. Source-creation failure degrades to manual refresh with event updates marked unavailable, never a crash.
- **Refresh.** Read immediately on startup. Coalesce IOPS bursts; a manual refresh consumes any pending request. Record a monotonic observation time alongside the local time shown in the menu. Atomically replace state with either a newly validated reading or an unavailable/partial reading.
- **Recovery.** A failed, malformed, or missing read displays `unavailable`/`unknown` and marks data stale; never present the previous percentage as current. Retry on the next IOPS event, manual refresh, or wake; on a transient read failure, allow at most two delayed retries (5 s, 30 s), cancelled on success, sleep or teardown. Once exhausted, wait for an event or user action. The shared reader combines absent batteries and unavailable samples; both get the same bounded retry budget.
- **Sleep/wake.** The menu-bar shell pauses refresh timers before sleep and forces an immediate refresh on public wake notification. Pre-sleep data is stale across the transition and is not shown as live until that refresh succeeds; duplicate wake events coalesce.
- **Offline policy.** The isolated [`policy/`](../policy/README.md) package implements the pure simulated hysteresis/thermal advisory model using only synthetic samples and simulated time: upper/lower thresholds, minimum dwell, and a thermal guard, failing closed on missing/stale/unknown input while preserving observed Hot protection. It produces advisory names only, preserves user autonomy, and has no actuator, hardware or effects.

## Platform boundary
- Apple documents a native manual 80–100% charge limit via System Settings on M4 Macs, but no supported programmatic setter has been established here. Clot assumes none.
- For standalone control, [Phase 7.3](standalone-charge-control.md) found reports of helper-free access to Apple's private PowerUI framework on the same Mac model under macOS 27.0.1. [Phase 8.1](standalone-charge-control.md) verified the enabled flag, configured 80% limit and available limits in two separate read-only processes on macOS 27.3. [Phase 8.2](standalone-charge-control.md) verified a direct 80% → 85% → 80% change in an isolated, unplugged trial. Recovery after interruption is unverified. [Phase 8.3](standalone-charge-control.md#phase-83-charge-limit-preview) adds an opt-in test build with a separate confirmation panel. [Phase 8.4](standalone-charge-control.md#phase-84-live-menu-test) verified both menu actions on the unplugged Mac. The restored 80% setting persisted after quit. [Phase 8.5](standalone-charge-control.md#phase-85-charging-stopped-at-80-on-ac) observed a full charging sequence from 73% to a sustained stop at 80% with the preview closed. The regular build omits the panel, and the CLI remains independent.
- [Phase 8.6](standalone-charge-control.md#phase-86-five-limit-preview) adds a native five-choice picker in the separate preview. The picker and confirmation share a one-minute deadline. Review and write each require a fresh baseline; success requires an enabled readback matching the chosen value. [Phase 8.7](standalone-charge-control.md#phase-87-live-90-picker-test) verified 80% → 90% → 80% in the new picker on battery power and confirmed 80% enabled after quitting. [Phase 8.8](standalone-charge-control.md#phase-88-live-95-picker-test) verified 80% → 95% → 80%. Physical cutoff above 80% and the 100% setting remain unverified.
- The default monitor needs no SMC, helper or write access. If the user wants the native setting, show instructions for System Settings → Battery → Charging. Do not display an assumed limit.

## Acceptance tests (proposed)
1. **CLI compatibility.** Run only the 23 offline monitor tests in routine verification; the isolated CLI stage excludes `power_sources.blood` and has no live capability. The live hardware test is a disabled root template, `battery_live_tests.blood.in`, outside Blood discovery and excluded unless separately approved and copied to a disposable staged package. With a fake reader, verify that `clot` still emits exactly the three `render_report` lines for the same sample with no extra output or side effects. The default CLI path has no event source, SMC symbol, or write call.
2. **Validation.** Rounding, non-100 max capacity, absent battery, UPS exclusion, invalid/overflow capacities, contradictory flags, external-power preservation and the narrow omitted-`Is Charged` battery rule (with provenance and menu/report regressions) stay covered by `battery_tests.blood`, `menubar/presentation_tests.blood` and `menubar/state_tests.blood`.
3. **Isolation.** Static import review proves the CLI does not reach menu-bar/event/policy modules, the menu-bar package builds its own entry without the CLI’s `main.blood` or `report.blood`, and the shared core imports no UI or CLI code.
4. **Event lifecycle.** With a fake run loop and source (no live API), verify create/schedule once, a burst produces one coalesced refresh, removal precedes release, teardown is idempotent, and no callback runs after teardown.
5. **Freshness and recovery.** With injected clock and reader, a failed read yields unavailable/unknown and stale status, never the old percentage; event, manual refresh, or wake recovers; bounded backoff runs only while stale and stops on success.
6. **Wake.** A fresh pre-sleep reading becomes stale across sleep/wake; wake refreshes before data is presented as live; duplicate wake events do not duplicate refreshes.
7. **Offline policy.** Synthetic sequences prove threshold hysteresis, minimum dwell, thermal-guard override, and no affirmative output on missing/stale/unknown data. No test touches hardware, SMC, a helper, or any charging path.
8. **Claim guard.** UI text describes observed state. Any policy result remains advisory. No synthetic output can emit an actuation command.

## Implementation order and decision

1. Start with the event reducer in Blood and a fake clock, fake source and fake reader. It should be possible to test every transition without AppKit. Retain `BatteryReading` as the value type; store freshness and observation time separately.
2. Prove callback lifetime, main-thread dispatch and run-loop removal with a local synthetic source before connecting a live event adapter. Verify Blood 0.0.22's FFI behavior here. If the bridge cannot be proven safe, ship manual refresh first.
3. Add the menu-bar entry as a separate build. Verify its import list and the CLI's import list independently. Show percentage, charging state, external power, freshness and a manual refresh action. No privileged installer, background daemon or automatic launch requirement.
4. Keep limit and heat policy experiments in synthetic tests. A live control proposal requires a separately reviewed interface, explicit consent, a single owner, reliable state readback, conflict handling, and a tested way to restore user control after a crash or OS change.

### State transitions to test first

| Sequence | Required behavior |
|---|---|
| Launch → valid sample → ten notifications in one run-loop turn | One initial read, one coalesced follow-up. An event during an in-flight read schedules at most one later read. |
| AC connected, 80%, both charging flags false | Show “Not charging.” No claim about which controller, limit or cause is responsible. |
| Good sample → invalid capacity, AC known | Show unavailable percentage, retain independently valid AC status, never reuse the previous percentage as current. |
| Sleep during refresh → wake → old completion arrives late | Discard the pre-sleep completion using a generation counter. Refresh after wake before showing live data. |
| Source creation fails | Explicitly show that automatic updates are unavailable. Refresh on request or wake. No continuous polling. |
| Event burst during teardown | Stop accepting work, cancel pending timers, remove and release once. Discard late completions. |
| Simulated lower 75, upper 80, values 79 → 80 → 79 → 76 → 75 | With valid external power and dwell satisfied, enter hold at 80 and retain it through 76. Clear hold at 75. Test missing values, invalid limits and thermal override separately. No controller consumes this output. |

## References

- [Apple: power-source notifications, ownership and callback](https://developer.apple.com/documentation/iokit/1523868-iopsnotificationcreaterunloopsou)
- [Apple: menu-bar status item](https://developer.apple.com/documentation/appkit/nsstatusitem) and [wake notification](https://developer.apple.com/documentation/appkit/nsworkspace/didwakenotification)
- [Apple: Charge Limit and automatic calibration](https://support.apple.com/en-us/102338)
- [AppHouseKitchen: macOS charge limit integration](https://apphousekitchen.com/faq/)
