# Security and privacy

Clot is distributed as [source](https://github.com/Hazem-Samak/clot) for Apple silicon.

## Reporting a problem

Report vulnerabilities privately through GitHub: open the repository's
[Security → Report a vulnerability](https://github.com/Hazem-Samak/clot/security/advisories/new)
(private vulnerability reporting is enabled for this repository). If the
advisory form is unavailable, open a minimal public issue asking the maintainers
for a private contact before sending sensitive details.
Keep exploit details, serial numbers, battery identifiers, personal
paths and raw logs out of public issues.

Please include the build variant, macOS version, hardware model, a minimal reproduction
with synthetic input, and what changed unexpectedly. For an uncertain charge-limit
change, check **System Settings → Battery → Charging** before taking further action.
Please don't repeat a real write to reproduce a bug.

## Boundaries worth checking

- The standard monitor and CLI only read power data. They require no helper,
  administrator privileges, login item, network connection or private framework.
- The previews store local preferences in their own `NSUserDefaults` domain,
  including display options (`ClotMenuBarDisplay`, with legacy
  `ClotShowPercentage` as a fallback), alert and reminder settings, and the
  Phase 10 preview's `ClotOnboardingSeen` flag. An unexpected settings change is
  a bug. The in-app **Launch at Login** switch uses `SMAppService`, which is
  unavailable on ad-hoc/local builds (it returns NotFound and does not
  register); no login registration tests are planned. If you want Clot to start
  at login, copy the locally built app to a stable location yourself (for
  example `/Applications`) and add it manually with **+**/**–** in **System
  Settings → General → Login Items & Extensions** (Login Items on macOS 13).
  The build script never installs, copies or registers the app; rebuilding or
  replacing an ad-hoc bundle may require re-adding it.
- **Power Flow** in the popover preview samples every five seconds while
  open. A custom menu reading (`ClotPowerFlowMetric` in local defaults)
  opts into sampling while closed. **Standard** turns off that background
  refresh. The five-minute chart remains in memory and clears on close.
  These samples have no charging authority and never feed persisted History.
- The Phase 10 popover preview (since 0.12.0) also saves local History in
  `~/Library/Application Support/local.clot.menubar.preview10/history.bin`,
  using format v2 (`CLOTHIST`, version 2; decoder also reads v1; maximum valid
  file 656,672 bytes). It retains, for each occupied five-minute bucket in the
  trailing 30 days: battery level, low/high, charging and discharging flags
  and sample bounds; System Load sample count, sum, peak and latest sample
  time; and **aggregate battery capacity** — design capacity, full-charge
  capacity in mAh and the latest reading timestamp. Restored data is
  observation history only and is never presented as a live reading. History
  stores no serial numbers, hardware identifiers, usernames, hostnames or
  paths, and no app usage or screen content. The file is created with mode
  0600 in a directory created with mode 0700; reads refuse symlinks and
  non-regular files and distinguish missing, unreadable, symbolic-link,
  oversized, malformed and unknown-version input, and saves replace the file
  atomically. A failed restore leaves the original file untouched; new
  observations continue in memory only with no save attempted, and the History
  and Battery Info windows show the reason and safe recovery actions (quit and
  relaunch to retry first, or use **Clear History…** when the app folder is a
  real directory; a symlinked app folder is refused and a leaf link at
  `history.bin` is removed without changing its target) rather than claiming
  the data is saved. Before the first v2 save after restoring a valid v1 file,
  Clot preserves the exact original v1 bytes in a private sibling
  `history.v1.bin` (mode 0600, same app folder) using an atomic no-clobber
  publish. The original v1 entry and its app folder must still exist unchanged
  (same stored v1 header CRC) or the upgrade fails closed without creating a
  folder or replacement file. An existing backup is accepted only when it is a
  private 0600 regular file with one hard link owned by the same user as the
  original file and app folder with identical bytes; a different file,
  symlink, directory, unsafe permissions/links/owner, changed or vanished
  original, or unwritable folder makes the upgrade save fail safely without
  replacing the original v1 file or existing backup. The backup exists only
  for that upgrade rollback, is removed by **Clear History…** together with
  `history.bin` (and Clear stops before touching `history.bin` if the backup
  cannot be removed), and can be deleted manually when no longer needed. That
  fixed rollback copy can outlast the rolling 30-day History data. Clear
  History removes both named entries `history.bin` and `history.v1.bin`
  (including a conflicting file at either name when removable) and clears
  in-memory History; it does not remove exported CSV files. This adds no
  network access or privileges. Starting with 0.12.1, ordinary saves check for
  [changes to the file on disk](docs/history-v2.md#changes-to-history-while-clot-is-open-0121).
  If a file appears, vanishes or its recorded metadata changes, Clot pauses
  saves. Export unsaved readings before quitting. Metadata checks can miss a
  same-size edit with a preserved timestamp, and Clear still removes changed
  files after confirmation. The file bridge protects against accidental
  symlink following, truncation and partial replacement, not against another
  process that can write to the same directory or a parent directory. Clear it
  with **Clear History…** in the History window, or quit Clot and delete both
  files. A build older than v2 (for example 0.11.8/0.11.9) rejects a v2 file,
  starts with empty History and later writes a fresh v1 file. Rolling back to
  v1 always loses newer v2-only data — capacity records and discharging flags
  from v2 plus readings recorded after the v1 backup was made — unless the user
  separately copies the current v2 `history.bin` somewhere safe while Clot is
  quit; the preserved `history.v1.bin` is only the original pre-upgrade
  snapshot. A modeled v1-only fixture covers that downgrade path offline (it is
  not the original older binary; see [docs/history-v2.md](docs/history-v2.md)).
  Other builds do not create it. History and any v1 backup can be included in
  local or cloud backups; to avoid that exposure, exclude the app's Application
  Support folder from backups and delete files you no longer need. If a save or
  upgrade backup fails, the History window and Battery Info show that History
  is not saved rather than presenting unsaved data as saved.
- **Battery Info and CSV export (Phase 10 preview).** The Battery Info window
  computes health trend, charging sessions, daily energy, high-charge time and
  a freshness-gated runtime estimate locally from the History file; it reads
  no new data. Sessions and daily energy are estimates from recorded
  five-minute History (a session starts and ends at confirmed latest reading
  timestamps in its charging buckets; daily energy rounds once per day), and
  gaps are never interpolated. **Export CSV…** runs only on an explicit click
  and writes 13 aggregate columns with UTC timestamps to
  `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv` through a separate atomic
  no-clobber path (`clot_history_export`: `0600` temp sibling in the existing
  Downloads directory, `O_EXCL`/`O_NOFOLLOW`, `fsync`, checked close, and an
  exclusive rename publish). An existing file, symlink or directory at that
  path is left untouched and the export reports the collision instead of
  overwriting it; it never creates or changes the Downloads directory. The CSV
  contains only bucket times, battery levels/flags, System Load numbers and
  capacity values: no serial numbers, usernames, hostnames, paths or
  credentials. Exported files remain in Downloads until you delete them; Clear
  History does not remove exported CSV files, and backups of Application
  Support or Downloads can include them. To avoid backup exposure, exclude
  these locations from backups and delete exports you no longer need.
- The popover preview stores alert choices, thresholds, pacing settings
  and an optional recurring schedule with a planned percentage locally.
  The separate three-event planner stores times, actions and repeat days
  under `ClotChargePlanner`. Session settings stay in memory. While a guide
  is active, Clot refreshes once a minute and may read charging temperature
  and lid state. The visible preview also reads adapter wattage and Battery
  Info can read raw capacities. These values stay out of History and CSV.
  Only enabling notifications or choosing **Enable alerts** may request permission. macOS can deliver a scheduled reminder
  after Clot quits. It can show your planned percentage. It does not read
  the saved limit. macOS may retain delivered alerts, including temperature
  thresholds, planned percentages and actual battery levels,
  in Notification Center and show them on the lock screen. Leave battery alerts
  and reminders off, or turn them off and clear delivered notifications in
  Notification Center/System Settings, if you want to avoid that exposure.
- The charge-control previews use a short-lived sibling executable and a private
  macOS interface. A change requires explicit confirmation, fresh checks and exact
  readback. The popover and child require Mac16,12, build 26C62 and arm64.
  Other hosts see “Limits unavailable on this Mac or OS”. The child checks
  again immediately before a confirmed write. It also checks the power source,
  elapsed and awake clocks, and a private full-charge signal through readback.
  A reported value outside the five picker choices must never enable a review.
  The open popover can start a separate, unprivileged sibling,
  `ClotRegistration`, for a non-picker value or an explicit **Compare with
  macOS** check at a saved 80%, 85%, 90% or 95% on AC. The latter checks
  that both new reads match the displayed setting. Its result stays
  separate from the editable limit. The sibling compares two snapshots from
  `/usr/bin/pmset -g battlimit`, with fixed arguments and environment.
  It never passes owner identifiers or raw command output to the app. Its
  exit status supplies display information only. No registration outcome
  can populate the picker, authorize an edit or trigger a retry.
  Each query runs in a separate session. Its 1.5-second deadline allows
  another 250 ms for cleanup on failure. The reader signals only the
  isolated query group and its own unreaped child. It does not enumerate
  processes. A descendant that creates its own session falls outside this
  cleanup mechanism. The preview discards late results and never waits
  synchronously for a child on the main thread.
  The popover creates an empty `review.pending` file (0600) beside History
  before launching a review. It contains no readings or identifiers. File
  metadata can reveal when a review started. An interrupted or ambiguous
  review blocks new reviews across restarts. Only an observed clean exit
  or [explicit acknowledgment](docs/charge-management.md#if-a-change-is-unconfirmed)
  normally removes the file. Clear History leaves it alone. Acknowledgment
  requires a lock on the sibling panel executable and on the marker. It
  never retries or silently restores an uncertain write. These advisory
  locks and final inode checks cannot exclude a different bundle, same-user
  tampering, or a replacement between the last check and unlink. A missing
  marker cannot establish that a change succeeded. The Phase 10 fallback
  menu keeps the legacy charge-limit action out; Phase 8.6 and Phase 9 retain it.
  Report any silent retry, stale confirmation, or ambiguous result presented
  as success.
- Report unexpected network access, untrusted build inputs, callbacks after teardown,
  and incorrect ownership of native objects.

Use the [offline checks](CONTRIBUTING.md) when investigating. Leave real charging,
login items and disabled SMC diagnostics alone.
