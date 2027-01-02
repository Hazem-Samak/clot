# Clot for the menu bar

[Build and open Clot](../docs/getting-started.md) on Apple silicon. The two
editions have separate bundle identifiers and output paths. Quit one before
opening the other.

| Edition | Open | Bundle identifier | Features |
| --- | --- | --- | --- |
| **Clot Basic** | `build/ClotBasic.app` | `local.clot.menubar.basic` | Menu-bar battery status, battery ring, telemetry, persistent local History, Sailing, Top Up, schedules, Keep Awake, notifications, Launch at Login. No helper, root or SMC access. |
| **Clot Pro** | `build/ClotPro.app` | `local.clot.menubar.pro` | Everything in Clot Basic plus the opt-in `ClotProHelper` daemon, 20–100% limits, four-backend resolution, active Discharge, Heat Protection pause, Calibration, MagSafe LED and sleep control. |

## Menu bar and popover

Click the drop or battery near the clock. **Refresh** requests a fresh
reading, **Settings** opens the tabbed settings window and **Quit** exits.
A dash indicates an unavailable value. Wake triggers a new read.

The popover shows a CoreGraphics battery ring, charging and power state,
Temperature, Health and Cycles metrics, an Adapter / MacBook / Battery
power card and a **Live History** chart. The chart can display Charge %,
Power W or Temp °C from the rolling History log. The status item follows
the five menu-bar styles in **Settings → General → Menubar**.

Telemetry uses an adaptive cadence: five seconds while the popover is open
or the menu-bar style shows live watts or temperature, and once per minute
otherwise. The fast cadence updates presentation and telemetry only; it
never steps the charging engine or issues backend writes.

**Settings → General → Appearance** overrides the system appearance with
System, Light or Dark and redraws the custom views. **⌘,** opens Settings,
**⌘R** refreshes and **⌘Q** quits.

### Telemetry details

- **Adapter:** when macOS reports the external adapter's rated watts, the
  Adapter card shows live adapter power against the rating or the rating
  alone on AC. On battery it shows **On Battery**.
- **Health and capacity:** Health uses reported full-charge and design
  capacity when both are valid. Its tooltip shows **Full / Design** in mAh.
- **Hardware percentage:** when reported capacity permits it, the power line
  appends an approximate raw-capacity level marked **HW ≈**; it is read-only
  and is not written to History.

## Saved History

Both editions keep a rolling telemetry log of up to 24 hours in fixed
five-minute buckets (288 samples). Samples are stored locally under the
edition's private Application Support folder:

- `~/Library/Application Support/local.clot.menubar.basic/history.bin`
- `~/Library/Application Support/local.clot.menubar.pro/history.bin`

The binary store is pruned to the last 24 hours when loaded. The **History**
tab in Settings shows sample count, minimum/average/maximum charge, peak
temperature, average system load, time at or above 80% and any available
ETA. **Export CSV…** saves chronological rows through the system save panel
with `timestamp_s,soc_pct,battery_mw,system_mw,temp_c,mode,external_power`.
Unknown values are emitted as empty fields.

If another process changes `history.bin`, auto-save pauses and the status
reports **History save paused**; new readings stay in memory. **Clear
History** deletes `history.bin`, clears the in-memory log and resumes
saving. Exports and the recovery marker are left alone.

A zero-byte `recovery.pending` marker beside `history.bin` survives relaunch
and **Clear History**. If a write was interrupted or readback enters a
mismatch storm, charging writes stay suspended. Review the saved setting in
**System Settings → Battery → Charging**, then choose **Resume Control** in
the popover to acknowledge recovery. On Clot Pro, acknowledgment first
atomically adopts any abandoned discharge obligation (staying suspended in
memory without touching .control.lock if a live owner holds .discharge.lock
or adoption fails) and then clears recovery.pending only if it still matches
the observed recovery identity; clearing must succeed before suspension is
released.

See [History format v2](../docs/archive/history-v2.md#upgrade-and-downgrade-release-warning)
for codec and downgrade notes.

## Charge limits

Both editions start in **observation-only** mode: Clot reads and displays
the current macOS limit without writing anything until you choose **Enable
Charge Control** or make an explicit control change. Backend badges
describe setting readback rather than proving physical current flow.

- **Clot Basic** uses only the unprivileged runtime PowerUI driver. It
  supports 80–100% limits on AC and battery on supported macOS versions and
  clamps lower requests to 80%.
- **Clot Pro** resolves intents across PowerUI, GoldenGate SMC, Tahoe SMC
  and the Preferences software fallback when `ClotProHelper` is connected.
  It supports 20–100% limits once **Allow limits below 80%** is enabled,
  arbitrary Sailing ranges and active Discharge.

Use the limit slider or preset buttons in the popover. After a change,
check **System Settings → Battery → Charging** to confirm the saved value.
An interrupted or uncertain write leaves a recovery warning and suspends
further writes until you acknowledge it. See
[charge management](../docs/charge-management.md#if-a-change-is-unconfirmed)
and [backend resolution](../docs/charge-management.md#clot-basic-and-clot-pro-backend-resolution).

### Keep Awake until Limit

Turn on **Keep Awake until Limit** in **Settings → General** (off by
default). While the battery is charging on AC, Clot holds a public idle-sleep
power assertion so idle system sleep does not pause a charge that is heading
to the saved limit. It releases when charging stops at the limit, power is
unplugged, the reading goes stale, the switch is turned off or Clot quits.
This prevents idle system sleep only. It never changes the saved limit or
charging, and manual sleep or lid-close sleep behavior is unchanged.

### Sailing and Top Up

**Sailing** alternates between a saved upper limit and a lower resume
threshold. Configure it in **Settings → Protection** or start a manual
sailing window from the schedule/action menu. Clot Basic clamps limits to
80–100%; Clot Pro supports arbitrary ranges and allow-below-80. The
**Sailing Delta** slider sets the resume offset; when enabled, **Resume at**
shows the lower threshold.

**Top Up** charges to 100% once and then restores the saved limit. Use the
**Top Up** button in the popover or a Top Up schedule entry. While active,
the button changes to **Stop Top Up**. Stopping leaves the current saved
limit in place.

### Heat Protection

**Settings → Protection → Heat Protection** sets the temperature limit and
hysteresis in Clot Pro. Clot Pro pauses charging when the battery exceeds
the threshold and resumes only after the reading cools below the hysteresis
target. Clot Basic does not pause charging; its heat notification is
alert-only.

### Calibration and Discharge

**Clot Pro** adds the **Calibration** tab, which guides charge to 100%,
discharge to the configured reserve, charge to 100% again and hold. It also
adds active **Discharge** and **Automatic Discharge (Pro)**, with a
configurable discharge floor in **Settings → Protection**. These controls
are offline-verified; live hardware trials remain supervised.

### Schedules

**Settings → Schedules** provides up to eight weekly slots in local time.
Each enabled slot can set a limit, Top Up to 100%, Discharge to a target,
start Sailing with two thresholds, disable the limit or restore it. Missed
starts are skipped while Clot is not running or the Mac is asleep. Clot
checks local time once per minute; only active control work requests
battery refreshes.

## Notifications

Open **Settings → Notifications** to opt into local macOS banners. Allow
notifications in System Settings for banners; Focus, sleep or delivery
delays can hide a crossing. Clot never asks for notification permission at
launch.

Shared everyday alerts:

- **Low Battery** fires at or below the selected threshold (10–40% in 5%
  steps, default 20%) and rearms when charging starts or the level rises
  above the threshold.
- **Limit Reached** fires on a fresh observation at the saved limit.
- **High Temperature** fires at or above the selected threshold (30–45 °C,
  default 38 °C) and rearms after cooling by 2 °C. Missing readings cannot
  arm a temperature alert.

**Clot Pro** also offers **Heat Protection**, **Calibration**, **Discharge
Reached** and **Safety & Recovery** alerts. Turning the master switch off
cancels future scheduled notifications. Stale readings suspend everyday
alerts without clearing their arming state. Notification identifiers can
persist in Notification Center; review them before downgrading.

## Hardware and ClotProHelper

**Clot Basic** installs no helper and has no administrator access. The
build verifies that helper, SMC and root symbols and strings are absent.

**Clot Pro** bundles `ClotProHelper` and its LaunchDaemon plist
(`local.clot.pro.helper`). The helper is an on-demand Mach service that
verifies the connecting peer's audit token and signing identifier, allows
11 SMC keys, saves each key's original bytes before writing and restores
them on peer invalidation or `SIGTERM`/`SIGINT`. Install, reconnect or
uninstall it from **Settings → Hardware**; installing a local helper may
require running `packaging/install-pro-helper.sh`. The app never installs
it silently. **Stop Charging When Sleeping** and **MagSafe LED** live in
the Pro hardware settings.

For troubleshooting, see [setup and removal](../docs/getting-started.md).
For developers: [architecture](../docs/architecture.md) ·
[tests](../docs/testing.md).
