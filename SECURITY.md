# Security and privacy

Clot is in development. The source repository ([Hazem-Samak/clot](https://github.com/Hazem-Samak/clot))
and website are public; no signed binary release has been published.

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
  Phase 10 preview's `ClotOnboardingSeen` flag. Login registration requires a
  deliberate selection. An unexpected settings change is a bug.
- The Phase 10 popover preview (0.12.0) also saves local History in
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
  0600 in a directory
  created with mode 0700; reads refuse symlinks and non-regular files, and
  saves replace the file atomically. This adds no network access or
  privileges. The file bridge protects against accidental symlink following,
  truncation and partial replacement, not against another process that can
  write to the same directory or a parent directory. Clear it with **Clear
  History…** in the History window, or quit Clot and delete the file. A build
  older than v2 (for example 0.11.8/0.11.9) rejects a v2 file, starts with
  empty History and later writes a fresh v1 file; that loses v2 History,
  including capacity records. Other builds do not create it.
- **Battery Info and CSV export (Phase 10 preview).** The Battery Info window
  computes health trend, charging sessions, daily energy, high-charge time and
  a freshness-gated runtime estimate locally from the History file; it reads
  no new data. **Export CSV…** runs only on an explicit click and writes 13
  aggregate columns with UTC timestamps to
  `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv` through the same `0600`,
  no-follow, temp-sibling and atomic-replacement save path. The CSV contains
  only bucket times, battery levels/flags, System Load numbers and capacity
  values: no serial numbers, usernames, hostnames, paths or credentials.
  Exported files remain in Downloads until you delete them, and backups of
  Application Support or Downloads can include them.
- The popover preview stores four alert choices, a low-battery threshold
  and an optional daily reminder time and switch locally. Only enabling a
  notification may request permission. macOS can deliver a scheduled reminder
  after Clot quits. Its text contains no battery reading or saved limit.
  macOS may retain delivered alerts, including the battery percentage,
  in Notification Center and show them on the lock screen.
- The charge-control previews use a short-lived sibling executable and a private
  macOS interface. A change requires explicit confirmation, fresh checks and exact
  readback. Report any silent retry, stale confirmation, or ambiguous result presented
  as success.
- Report unexpected network access, untrusted build inputs, callbacks after teardown,
  and incorrect ownership of native objects.

Use the [offline checks](CONTRIBUTING.md) when investigating. Leave real charging,
login items and disabled SMC diagnostics alone.
