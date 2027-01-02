# Charge management on the M4 MacBook Air

Clot’s goal is a free, local alternative to AlDente Pro, split into two
open-source editions: **Clot Basic** (unprivileged PowerUI only, no helper)
and **Clot Pro** (adds the opt-in `ClotProHelper` daemon and hardware
backends). Both start in observation-only mode and never write charging
state until you explicitly enable control or request a change.

Historical observations in this guide come from Mac16,12, arm64, macOS 27.3
(26C62) on earlier builds. A different model or OS build needs its own
checks. Offline implementation and packaging are verified; live
`ClotProHelper` writes and current-edition charging behavior remain subject
to supervised verification.

| Goal | What works today | What needs verification |
| --- | --- | --- |
| Hold a limit after quitting | macOS retains its native setting. Archived trials observed charging stopped at 75%, 80% and 85%. | Repeatability, prolonged holds, restart and other settings on current editions. |
| Change a limit | Popover slider and presets. Basic clamps 80–100% through PowerUI; Pro resolves 20–100% across four backends. | Live helper-backed writes, readback and recovery under interruption. |
| Sail between two thresholds | Basic supports 80–100%; Pro supports arbitrary ranges and allow-below-80. Stop leaves the last saved limit in place. | Supervised cycle verification on the current engine and every backend. |
| Charge to full once | **Top Up** charges to 100% once and restores the saved limit. macOS also offers **Charge to Full Now**. | Crash and interruption recovery for Top Up. |
| Watch heat | Temperature display and everyday high-temperature alerts in both editions. Pro can pause charging and resume after cooldown; Basic is alert-only. | Live thermal pause and cooldown on Pro hardware. |
| Discharge while plugged in | Clot Pro offers active **Discharge** and Automatic Discharge with a floor; Clot Basic has no helper-backed discharge backend. | Supervised discharge with safe floor, expiry and confirmed stop. |
| Plan charging | Both editions support up to eight weekly schedule slots with set-limit, Top Up, Sailing, disable and restore actions; Pro adds Discharge. | Live schedule timing across sleep and missed starts. |
| Recover an uncertain change | `recovery.pending` is written before any charging write and survives relaunch, suspending writes until you acknowledge recovery; Pro also persists `recovery.discharge.pending` for an unresolved SMC discharge release. | Supervised interruption and restart recovery on current editions. |

Both editions keep the **History** tab, persistent local History, telemetry,
appearance override, keyboard shortcuts and opt-in everyday notifications
described in the [user guide](../menubar/README.md).

## Change a limit

Use the slider or preset buttons in the popover. Both editions begin in
**Observing macOS Limit** mode; choose **Enable Charge Control** to
authorize control, or make an explicit control change. Backend badges
describe setting readback, not physical current flow.

- **Clot Basic** uses the unprivileged PowerUI backend on supported macOS
  versions. Its slider covers 80–100% and lower requests are clamped to 80%.
- **Clot Pro** can enable **Allow limits below 80%** for 20–100%, and can
  use `ClotProHelper` backends when the helper is connected.

A confirmed setting can persist after quit. After saving, check **System
Settings → Battery → Charging** to verify the value before relying on it.
An uncertain reply can mean a change took effect. Do not repeat an ambiguous
request; follow [recovery](#if-a-change-is-unconfirmed).

## Sailing and Top Up

**Sailing** alternates between a saved upper limit and a lower resume
threshold. Enable it in **Settings → Protection**, choose the delta and
start from the popover or a schedule. Clot Basic stays within 80–100%; Clot
Pro supports arbitrary ranges. Outside edits, stale readings or an
unconfirmed change end automation. **Stop** leaves the last saved limit in
place and does not restore the original value. A change already in flight
may still complete.

**Top Up** charges to 100% once and then restores the saved limit. Use the
popover **Top Up** button or a schedule action; while active the button
reads **Stop Top Up**. Stopping leaves the current saved limit in place.

Charging hardware may react slowly, and a check followed by a write is not
atomic. Verify the final saved limit independently in Battery Settings.

## Discharge and Calibration

**Clot Pro** adds active **Discharge**, **Automatic Discharge (Pro)** with a
configurable floor and the **Calibration** tab. Calibration guides four
steps: charge to 100%, discharge to the configured reserve, charge to 100%
again and hold for the configured duration. **MagSafe LED** and **Stop
Charging When Sleeping** also require Clot Pro and its helper.

These paths are exercised offline with mocks. Live hardware verification
remains a supervised step; see the
[supervised checklist](testing.md#supervised-clot-pro-helper-checklist).

## Heat Protection

Both editions display battery temperature and offer a **High Temperature**
notification with a configurable threshold (30–45 °C) and 2 °C hysteresis.
Clot Basic is alert-only: it never claims charging paused.

Clot Pro adds **Heat Protection**, which pauses charging when the battery
exceeds the configured temperature and resumes only after a fresh reading
cools below the hysteresis target and other limits allow it. A missing
temperature cannot trigger a resume. See
[temperature support](#battery-temperature).

## Schedules

**Settings → Schedules** provides up to eight weekly slots in local time.
Available actions are set a limit, Top Up to 100%, Discharge to a target
(Pro only), start Sailing with two thresholds, disable the limit and
restore the limit. Disabled slots do nothing. Clot checks local time once
per minute; missed starts are skipped while Clot is not running or the Mac
is asleep. Only active control work requests battery refreshes.

## If a change is unconfirmed

Before any charging write Clot writes and verifies the durable
`recovery.pending` marker in the edition’s Application Support folder. On
Clot Pro, SMC discharge writes and discharge releases also write the companion
`recovery.discharge.pending` obligation marker first. A partial or ambiguous
write, readback mismatch storm, failed discharge release or startup with a
leftover marker suspends automatic writes. The markers survive relaunch and
**Clear History**; they are cleared only by explicit acknowledgment or a
verified discharge release.

1. Open **System Settings → Battery → Charging** and check the saved limit.
   If the pane is unavailable, open **System Settings → Battery** directly.
2. Close any other copy or charge manager reviewing a change. Recovery
   markers and transaction locks are scoped per edition bundle identifier
   (`local.clot.menubar.basic` vs `local.clot.menubar.pro`), so Clot Basic
   and Clot Pro should not be run concurrently for charge control.
3. In Clot choose **Resume Control** only after you have checked the setting.
   Acknowledgment clears the persisted `recovery.pending` marker and applies
   only when that succeeds; if clearing fails, writes stay suspended. On Clot
   Pro, acknowledgment first atomically adopts any abandoned discharge
   obligation (staying suspended in memory without touching `.control.lock` if
   a live owner still holds `.discharge.lock` or adoption fails), and then
   clears `recovery.pending` only if the marker still matches the observed
   recovery identity, failing closed (while preserving any newly adopted
   discharge ownership) if clearing fails or a newer uncertain write replaced
   the marker. When acknowledgment is refused (for example because a newer
   charging event replaced the marker or another live process still owns a
   discharge), Clot stays suspended and shows a banner telling you to recheck
   Battery Settings before resuming. If a restored marker could not verify its
   file or parent-directory durability sync, Clot retries only that durability
   sync without republishing or replacing the marker. If a failed
   acknowledgment unlinks the marker and both the directory fsync and rollback
   recreation fail, Clot remains suspended and re-arms marker publication on
   the next sync pass so restart protection is restored before another
   acknowledgment. Acknowledging returns
   Clot to observation-only mode and never writes, retries or restores a limit;
   a later explicit control action is
   required to resume writes. A pending Pro discharge-release obligation stays
   latched until a verified helper release clears `recovery.discharge.pending`.

Clot relies on your confirmation and cannot tell what you checked in macOS.
Avoid deleting the markers by hand or repeating an uncertain request.
**Clear History** removes only `history.bin`, not the recovery markers.

## Clot Basic and Clot Pro backend resolution

Both editions share one unified engine and ordered backend resolver. Clot
Basic considers only unprivileged PowerUI; Clot Pro may use the opt-in
`ClotProHelper` daemon. This describes the implemented offline behavior.
Live hardware verification of `ClotProHelper` remains a supervised step for
the Mac owner.

`BackendResolver` evaluates intents in this fixed registration order:

Both editions start in observation-only mode: Clot reads and displays the
current macOS limit without writing anything until the user clicks **Enable
Charge Control** or makes an explicit control change such as setting a
limit or starting Top Up, Discharge or Calibration. Backend badges reflect
setting readback rather than physical-current proof.

1. **PowerUI** — the unprivileged runtime driver used by both editions. It
   probes macOS ≥ 26 and verifies the private Objective-C method signatures
   at runtime. It supports 80–100% limits on AC and battery and is labelled
   **PowerUI (macOS setting)** because its readback proves the macOS setting,
   not physical current flow. Clot Basic clamps lower requests to 80% and
   skips every helper-backed backend even if capability flags are set.
2. **GoldenGate SMC** — Pro with `ClotProHelper` connected. Supports
   20–100% limits and is reported as **backend-readback** (setting readback,
   not physical-current proof).
3. **Tahoe SMC** — Pro with `ClotProHelper` connected. On macOS ≥ 27 only
   discharge is eligible; charge, hold and off intents are refused with a
   discharge-only reason and resolution continues to the next backend. Classic
   Macs expose `CH0I`+`CHIE`; the tested M4 (Mac16,12) exposes only `CHIE`,
   which Clot detects read-only and writes without touching absent keys. On
   earlier supported systems it supports the full 20–100% range.
4. **Preferences** — Pro with `ClotProHelper` connected. Writes the
   domain-locked `com.apple.smartcharging.topoffprotection` preference and
   verifies the write with up to three readback attempts. Because a
   preference write does not prove hardware enforcement, it is reported as
   **preference-unverified** and shown with the software-fallback honesty
   badge.

A backend that refuses an intent before mutating anything is traced as
unsupported, and an eligible backend whose runtime apply fails before
mutating anything is traced as failed; only after such a confirmed
pre-mutation refusal or pre-mutation failure does resolution continue to
the next candidate. A partial or ambiguous mutation (including helper
`-20`/`-21`/`-22` results and client timeouts on mutating operations) never
falls back: automatic writes halt and the engine enters recovery
suspension until the user acknowledges recovery. Only when no backend is
eligible or all eligible backends fail cleanly does the engine report no
resolution.

`ClotProHelper` is an on-demand Mach service. It verifies the connecting
peer’s audit token and signing identifier before accepting a message, allows
only 11 SMC keys, and saves each key’s original bytes before its first
write. On peer invalidation or `SIGTERM`/`SIGINT` it restores those saved SMC
bytes, releases IOPM sleep assertions and resets transient state. Transient
controls are never persisted, and termination restores the saved charge
limit. Crash recovery and live helper writes still require supervised
hardware verification.

## Clot Basic and Clot Pro surface features

Both editions share the native AppKit surface: CoreGraphics battery ring,
Temperature/Health/Cycles metrics, Adapter / MacBook / Battery power,
live and persisted History charts (up to 24 hours in five-minute buckets
saved locally as `history.bin`), chronological CSV export through the save
panel, five menu-bar styles, appearance override (System/Light/Dark),
keyboard shortcuts (⌘, Settings, ⌘R Refresh, ⌘Q Quit), adaptive five-second
and sixty-second refresh, and opt-in notifications including everyday Low
Battery, Limit Reached and High Temperature alerts. Launch at Login uses
only the standard unprivileged `SMAppService.mainAppService`.

Presentation-only actions such as menu-bar style, appearance,
notifications, Launch at Login, CSV export, Clear History and popover
visibility skip charging reconciliation; control and refresh actions always
take a fresh observation first. `history.bin` uses a private 0700 folder and
0600 file with checked atomic saves, advisory `flock` serialization between
cooperating Clot writers and external-change detection. A missing file starts
clean with auto-save enabled; an unreadable, damaged or unsupported file is
preserved byte-for-byte and pauses auto-save with a persistent History
warning until **Clear History** deletes `history.bin` and resumes saving. The
recovery markers remain until recovery is acknowledged or released.

## Checking a registration

For a supervised observation, inspect the saved limit in **System Settings →
Battery → Charging**. If it is 80%, run this from the repository root:

```sh
./docs/fixtures/check-charge-registration.sh 80
```

Pass an independently observed manual target (1–99). The comparison also
accepts percentages outside the picker to investigate unexpected registrations.
This does not add choices or imply support. The script calls
`/usr/bin/pmset -g battlimit` once. It prints only the manual percentage,
entry count and comparison, or a generic error. Exit codes: `0` match,
`1` mismatch, `2` unknown. The parser rejects missing, conflicting or
unrecognized entries. Owners can differ and are omitted from the report.
The app never runs this script. CI checks synthetic inputs only.

On 27 December 2026, `pmset -g batt` reported AC attached at 80% with
charging stopped. The registration check found two manual entries at 80%
with different owner fields. Registration alone cannot establish style,
freshness, or what will happen after changing a setting. If readings
disagree, stop and check the system setting and any other charge managers.

## Battery temperature

Clot reads battery temperature read-only from the single internal battery in
`menubar/pro/pro_surface.blood`:

1. The documented IOPS `Temperature` integer in degrees Celsius from the
   IOPowerSources `IOPSGetPowerSourceDescription` dictionary when the
   IOPowerSources list contains one internal battery.
2. When IOPS omits or invalidates that key, a matching
   `AppleSmartBatteryPack` service's `BatteryData.Temperature` integer in
   hundredths of a degree Celsius within −4000…10000.
3. When both are absent, the `AppleSmartBattery` root `Temperature` integer in
   SmartBattery deci-Kelvin (0.1 K) within 2332…3731, converted with
   `raw * 10 − 27315` to hundredths of a degree Celsius (−3995…9995); the
   service must report `BatteryInstalled = true`.

Missing, non-integer, wrong-type or out-of-range values leave a dash, and a
stale reading also leaves a dash. Earlier unprivileged observations on
Mac16,12 (macOS 27.3) found IOPS omitted `Temperature` while the direct
`AppleSmartBatteryPack` `BatteryData.Temperature` dictionary held 2239, 2279
and 2329, which are 22.39, 22.79 and 23.29 °C under these fixed units. There
was no independently calibrated thermometer.

Both Clot Basic and Clot Pro record battery temperature in the rolling
History log and include the `temp_c` column in CSV export; unknown samples
use an empty CSV field. Temperature history and alerts work without the Pro
helper or any privileged access.

### Charging temperature alerts

Enable **High Temperature** in Notifications to choose a threshold from 30 to
45 °C. The alert compares hundredths of a degree before rounding for display:
34.99 °C can display as 35 °C without triggering a 35 °C alert. The first
valid sample establishes a baseline; a later sample at or above the threshold
warns once, then the reading must fall at least 2 °C below the threshold to
rearm. A missing sample or interrupted charge starts a new baseline. Stale
readings suspend alerts without clearing arming state.

Clot Pro’s **Heat Protection** additionally pauses charging and waits for a
verified cool reading before resuming. Clot Basic’s heat handling is
alert-only. Notification Center may retain the chosen threshold and level.
No background temperature polling is added; events can miss temperature
changes and delivery depends on macOS.

## Supervised history

Archived trials on Mac16,12 observed charging behavior across earlier builds.
They predate the current Basic and Pro editions and are not evidence of live
`ClotProHelper` behavior.

- Unplugged trials confirmed saved settings from 80–95%; charging stopped at
  75%, 80% and 85% in separate observations. A separate administrator
  experiment outside Clot changed the saved limit to 75% and returned it to
  85% through Battery Settings.
- An earlier Sailing trial (build 175) recorded both saved-limit changes,
  charging resumption at 80% and cutoff at 85%; cancellation, interrupted
  requests and outside edits still needed separate supervised verification.
- Later research and verification notes are in
  [archived trials](archive/README.md) and the
  [compatibility matrix](compatibility-security.md).

## Readiness for automatic control

Clot does not yet cover all AlDente Pro charging features live. The
[offline models](../policy/README.md#simulated-control-sessions) exercise
temporary charging, pause and resume, temperature, discharge and departure
windows using supplied values. No app consumes these proposals. A real
control needs an independent way to identify the owner, observe the effect
and cancel just that request. Verify what remains after unplugging, sleep,
quitting and an outside edit. Keep each live trial separate and supervised.
