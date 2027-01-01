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

## Data on this Mac

The CLI and **Clot Basic** use public power APIs without a helper or
administrator access. Neither edition sends telemetry. The build wrapper can
download a pinned compiler; use `--offline` to require an installed copy.

Both editions store display, alert and schedule preferences locally in their
defaults domain (`local.clot.menubar.basic` or `local.clot.menubar.pro`).
Telemetry refreshes adaptively (five seconds while the popover is open or the
menu bar shows live watts or temperature, once per minute otherwise). Custom
live readings and charts stay in memory; the rolling 24-hour log is persisted
locally. Notification content may appear on a lock screen.

Under `~/Library/Application Support/local.clot.menubar.basic/` or
`~/Library/Application Support/local.clot.menubar.pro/`:

| File | Lifetime |
| --- | --- |
| `history.bin` | Up to 24 hours of five-minute summaries; maximum 9,240 bytes. |
| `recovery.pending` | Zero-byte marker for a potentially interrupted charge write or mismatch. Survives relaunch and Clear History until recovery is acknowledged. |
| `recovery.discharge.pending` | Clot Pro zero-byte marker for an unresolved SMC discharge-release obligation. Survives relaunch and Clear History until a verified helper release clears it. |
| `.storage.lock` | Private 0600 advisory `flock` file serializing cooperating Clot writers. Contains no telemetry and remains between runs. |
| `.control.lock` | Private 0600 kernel-backed advisory `flock` transaction lock held for the lifetime of a live write transaction and released automatically by the kernel if the process crashes. Prevents another process from clearing live recovery markers. Contains no telemetry and remains between runs. |
| `.discharge.lock` | Private 0600 kernel-backed advisory `flock` process-lifetime discharge-ownership lock held while a live Clot Pro process owns an active SMC discharge obligation and released automatically by the kernel if the process crashes. Prevents a second process from mistaking a live discharge for a crashed one; crash recovery atomically adopts exclusive ownership after re-checking the marker under lock. Contains no telemetry and remains between runs. |

History uses a private directory and files (0700/0600) with checked atomic
saves. The decoder rejects unsupported or damaged inputs. An unsafe path,
failed restore or conflicting save can pause persistence. **Clear History**
removes `history.bin` and resumes saving; it leaves exports and the recovery
markers alone. Export unsaved readings before quitting. CSV exports are
separate files: review them before sharing. See
[History format v2](docs/archive/history-v2.md#upgrade-and-downgrade-release-warning).
File checks cannot protect against every same-user edit or a compromised Mac.

## Charging and permissions

**Clot Basic** bundles no privileged helper, SMC access or administrator
service. It uses the unprivileged PowerUI backend on supported macOS
versions. A confirmed setting can persist after quit; reopen Clot and check
**System Settings → Battery → Charging** to verify the saved value.

**Clot Pro** adds an opt-in `ClotProHelper` LaunchDaemon
(`local.clot.pro.helper`) installed only by explicit user action. The helper
verifies the connecting peer's audit token and signing identifier, allows 11
SMC keys and restores saved SMC bytes on peer invalidation or termination.
An uncertain reply can mean that a change took effect. A persisted
`recovery.pending` marker suspends writes across relaunch until you check
Battery Settings and acknowledge recovery in Clot. A leftover Pro
`recovery.discharge.pending` obligation keeps conflicting writes blocked until
the helper verifies discharge release and clears it. On Pro, acknowledgment
first atomically adopts any abandoned discharge obligation (staying suspended
in memory without touching `.control.lock` if a live owner still holds
`.discharge.lock` or adoption fails), and then clears `recovery.pending` only
if the marker still matches the observed recovery identity, failing closed
(while preserving any newly adopted discharge ownership) if clearing fails or
a newer uncertain write replaced the marker. Avoid retrying an ambiguous
request or deleting the marker by hand. Follow the
[recovery guide](docs/charge-management.md#if-a-change-is-unconfirmed).

Treat unexpected prompts, elevation, changes without confirmation, identifier
leaks, cross-target imports and loss of user data as security issues. Clot
Basic never installs an administrator service; Clot Pro installs its helper
only after explicit user registration. See
[support and open risks](docs/compatibility-security.md).
