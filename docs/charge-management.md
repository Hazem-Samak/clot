# Charge management on the M4 MacBook Air

Clot's goal is a free, local alternative to AlDente Pro. The standard monitor
remains read-only. The [popover preview](../menubar/README.md#preview)
adds optional controls. These results apply to Mac16,12, arm64, macOS 27.3
(26C62). A different OS build needs its own checks.

| Goal | What works today | What needs verification |
| --- | --- | --- |
| Hold a limit after quitting | macOS retains the native setting. Separate trials observed charging stopped at 75%, 80% and 85%. | Repeatability, prolonged holds, restart and other settings. |
| Change a limit | Review an edit on battery, or check 80% → 85% on AC when offered. Reopen on the same power source to verify. | Live verification of both review paths and other AC transitions. |
| Sail between two thresholds | [Experimental 80–85% Sailing](#automatic-sailing-on-ac) changed both limits and charging resumed on AC in a supervised trial. [Guided Sailing](../menubar/README.md#charging-sessions) supports other ranges manually. | In-app confirmation of a full cycle, mid-cycle Stop and recovery from interruption. |
| Charge to full once | Use the macOS battery menu's **Charge to Full Now** when offered. | An in-app override with verified expiration. Choosing 100% in the picker changes the saved target and has only been simulated. |
| Watch heat | Temperature display, optional charging alerts and a warning in the open popover. | Reliable pause and recovery under thermal pressure. |
| Estimate time to the limit | The preview projects the recent charging rate to a checked 75% or 80–95% setting. See [time to your saved limit](../menubar/README.md#time-to-your-saved-limit). | Accuracy across adapters, changing loads and charging slowdowns. |
| Plan charging | Three recurring [guided sessions](../menubar/README.md#scheduled-sessions), three [scheduled reminders](../menubar/README.md#schedules) and a separate [Charge Reminder](../menubar/README.md#charge-reminder) with an optional goal. | Live guide timing and scheduled changes to physical charging. |
| Discharge while plugged in | The manual Discharge guide estimates time to the reserve on battery. Lowering a saved limit can affect battery use on AC. | A separately owned session with a safe floor, expiry and confirmed stop. |
| Explain charging above the limit | The preview guide (⌘I) explains possible causes and how to check the saved setting. | Clot cannot identify a calibration cycle or initiate one. |

### Change a limit on battery

Disconnect the charger and any powered dock. Open Preview and choose
80%, 85%, 90% or 95%, then **Review…**. Check the proposed change before
confirming. The 100% choice changes the persistent setting and has only
been tested in simulation. Clot cannot select 75%.

**After saving, stay on battery and reopen the popover.** Keep it open
until the reading appears. The panel checks the saved value twice after
the request. On reopen, a new reader checks it twice again. The result
must match your selection before Clot removes the pending review marker.
If you connect power, quit or close the popover during verification,
[check Battery Settings](#if-a-change-is-unconfirmed) before another edit.

This checks the saved setting. macOS can withdraw its registration on
battery. To compare an 80–95% setting with registration, connect power
after verification and refresh (⌘R). Check charging behavior separately.

### Check 80% → 85% on AC

When the saved limit, registration and battery level all read 80% and charging has
stopped on AC, the preview may offer **Check 80% → 85%…**. Keep the
adapter connected and allow ten seconds for the checks. **Cancel** is
the default in the confirmation. **Set to 85%** requests a persistent
change. To inspect or edit a different value, use **System Settings →
Battery → Charging**. A changed setting does not guarantee charging.

The popover can start a check. Only the sibling panel can request the
change. It acquires a nonblocking advisory lock on its own executable,
registers for source changes, consumes the initial notification and takes
its own readings. It requires a single present internal battery, both
sources reporting AC, no charging, 80 of 100 capacity and the expected
PowerUI setting. It checks again after ten seconds, around confirmation
and immediately before the single setter call. The check expires within
30 seconds of the first observation and never extends the original
one-minute deadline. A second clock checks for time asleep. After asking
macOS to save the limit, the panel checks the response and reads the
setting with two new PowerUI clients. It never repeats the request.

**After setting 85% on AC, stay plugged in and reopen Clot.** Leave the
popover open while it checks the saved value, macOS registration and
the saved value again. All three must agree at 85% before Clot retires
the review marker. A delayed registration can leave a warning even if
the change worked. If the check fails or you quit before finishing,
[check the setting independently](#if-a-change-is-unconfirmed).

The lock covers one executable. The process scan is best effort across
copies and other managers. Neither can prevent an outside edit between
the last check and the call. Notifications can be missed. Quit other
charge managers before review. A failed check never falls back to a
battery-only edit or a different target.

On 29 December a read-only probe on the test Mac observed two consistent
85% saved and stopped AC readings ten seconds apart with a clear source
watch. A separate registration check found two matching manual entries.
The administrator diagnostic also read an enabled 85% preference in the
root context. The three observations were separate. Lock contention and
reacquisition were checked separately. These checks did not exercise a
power transition, confirmation or write. The two earlier supervised
raises used different builds. The new route still needs a live trial.

### Automatic Sailing on AC

**Experimental.** Lowering the saved limit can drain the battery while the
Mac is plugged in. A cycle may end with the limit still at 80%. To change
it, use **System Settings → Battery → Charging**.

1. Keep the adapter connected. Close other charge managers and stop any
   guide. Open Preview with the battery between 80% and 85% and wait for
   **Saved 85% · macOS 85%**.
2. Choose **Sail 80–85%…** and review the consequences. Cancel is the
   default. Starting authorizes one cycle lasting at most two hours.
3. At the first reading of 85% or higher, Clot requests a saved 80% limit.
   It checks the saved value and waits for macOS to report charging stopped.
   At 80% or below, while stopped, it requests 85%. It checks the saved
   value again and waits to see charging resume before reporting completion.
   Each change allows up to 90 seconds for macOS to report the expected
   charging state. Waiting never repeats the change or extends the cycle.
4. Choose **Stop** to end the cycle early. Click the menu bar icon to
   bring the Sailing window forward. A request already in progress
   can finish. **Stopping leaves the last saved limit in place**, which
   may be 80%. Quitting, sleeping or disconnecting power won't restore 85%.
   Clot never restarts the cycle on its own.
5. Reopen Preview on AC to verify the last saved value and registration.
   If interrupted or uncertain, [check Battery Settings](#if-a-change-is-unconfirmed).
   Change the limit there yourself if needed.

An outside edit, an unreadable source or an unconfirmed change ends
automation. If the Sailing window closes unexpectedly after a change,
check the saved limit before dismissing the recovery warning.
Clot checks the expected limit immediately before each request.
PowerUI cannot make the check and change atomic. An edit between them
or a change away and back between samples may go undetected.

#### Supervised Sailing results

Both trials began on AC with the battery already idle at 85%.

- **Build 172 (`049a501`):** Cancel left 85% unchanged. After Start, the
  saved limit and both macOS registrations changed to 80%. The battery
  began discharging. Sailing stopped unexpectedly before reaching 80%.
  The owner restored 85% in Settings. Independent checks confirmed both
  registrations, the saved value and zero current.
- **Build 173 (`61b2b24`):** Clot saved 80% and the battery fell from 85%
  to 80% in about 38 minutes. Clot then saved 85% automatically. Both
  macOS registrations matched at each change. The next battery update
  showed charging at 80% (+1,765 mA), confirmed by another update
  (+1,666 mA). Clot timed out before it collected that first positive
  reading, so it kept the warning. With the panel closed, the battery
  rose to 85% on AC. Two updates a minute apart showed charging stopped
  at 85% with zero current. The saved limit and both registrations still
  read 85%. The warning cleared after the owner acknowledged the limit.
- **Build 175 (`17d6a55`):** Started on AC at 85% with 85% saved and
  registered. Within four seconds Clot saved 80% and both registrations
  matched. The battery fell from 85% to 80% in about 21 minutes. At 80%
  Clot saved 85% and both registrations matched. Charging resumed about
  60 seconds later (+1,286 mA; a later update showed +1,499 mA at 80%).
  Clot displayed **Sailing cycle complete** and reported that it saved 85%
  and observed charging resume on AC. Reopening Clot on AC cleared the
  pending-review marker and showed **Saved 85% · macOS 85%**; the
  registration script independently matched 85%. On this run the Sailing
  status window opened mostly off-screen (about 359 pt past the left
  edge); its labels updated while the cycle was active. The window
  placement bug was fixed afterward.

The two battery updates on either side of the build 173 restart were a
minute apart. An offline replay reproduced the timeout and passed with the
longer observation window; build 175 confirmed that window in this
supervised cycle. Cancellation, interrupted requests and outside edits
still need separate supervised verification.

### How Preview checks a limit

On AC, Preview checks 75%, 80%, 85%, 90% and 95% automatically when you open
the popover or refresh (⌘R). **Saved 85% · macOS 85%** means the saved
value was stable across the registration check and both sources agree.
Clot uses this result for limit estimates and reminders. A checked 80%
setting can lead to the one-time AC review and a checked 85% setting
can offer the separate Sailing confirmation.
It hides the macOS time to full while displaying a checked lower limit.
The ordinary battery picker uses the saved value because registration
can disappear on battery. Refresh after a source change, stale observation
or wake to reestablish the limit alert. The alert uses the last successful
check on that source; outside edits can go unnoticed until the next check.

After a review ends normally, reopen the popover. **Review goal 85% ·
Read back 80%** compares the goal with the first fresh saved value.
This also applies after cancellation. It cannot tell whether a request
was sent or who changed a setting. The comparison lasts for that reading
only, stays in memory and never clears a recovery warning.

### Monitoring 75%

If 75% is already saved, connect the adapter and open Preview or press ⌘R.
**Saved 75% · macOS 75%** means two saved readings agreed across a matching
registration check. Preview can estimate charging time, flag a higher
reminder goal and send the optional limit alert on an upward crossing.
The gauge can reach 75% while charging continues. Check the charging
status separately. A fresh check is needed after reconnecting or waking.

Clot cannot set 75%. The picker stays empty and disabled. For manual cues
with any saved limit, use **Charging Sessions → Sailing → Use 70–75%**,
then **Start**. Clot reminds you when to plug in or unplug.

To return to a standard value such as 85%, use **System Settings → Battery
→ Charging**. The slider can show 80% and the caption 0% while 75% is
saved. Only confirm a new value if both clearly show the value you intend.
On AC, reopen Preview and look for **Saved 85% · macOS 85%**. A change
from the last checked limit can also appear during the same launch.
If the readings disagree, check again later without repeating the change.
A match cannot dismiss an interrupted-review warning.

### When a limit is view only

On open or refresh, the preview asks two new PowerUI clients for the
configured percentage. Both must agree, with the same five expected
options and an enabled manual limit. Outside the picker, unless 75% passes
the AC check above, Clot shows **Reported limit** and leaves the picker
empty and disabled. The second line shows a separate check:

- **macOS registered 75%** — the readings agree, but the Mac is on battery.
- **macOS registered 85% instead** — the registered value differs from
  the reported 75%. A change might still be taking effect.
- **No limit registered** — macOS explicitly returned an empty list twice.
- **Registration unknown** — Clot could not verify the registration.

For example, after choosing 85% in Battery Settings, you might see
**Saved 85%** and **macOS registered 75% instead**. A different, empty or
unavailable registration leaves that AC setting view-only. Clot can show
the observed battery level relative to the saved value. The setting and
registration can update at different times. Check again later without
repeating the change. An empty or unknown registration cannot confirm recovery.

After a match at 80–95% on AC, choose **Compare with macOS** in the guide
(⌘I) for a fresh ten-second check. Both new limit reads must
match the value you saw before clicking. The result hides the selection
and cannot start an AC review, supply a limit alert or project charging
time. **Refresh** (⌘R) returns to the ordinary controls. The registration
reader accepts values from 1% through 99%, so the check is unavailable
at 100%. On battery macOS can withdraw the registration.

A temporary, unprivileged `ClotRegistration` process runs the fixed
`/usr/bin/pmset -g battlimit` query twice. It accepts only two matching
manual entries with the expected flags in each response, or two explicit
empty responses. It discards owner fields. Clot checks the reported
limit again after this comparison. If the two PowerUI results differ,
Clot discards both values and asks you to refresh. A failed read alone
cannot establish a conflict. The read deadline stays at ten
seconds. The check never runs on an idle timer.

These are snapshots. They cannot tell you where charging will stop.
Opening **Battery Settings → Charging** may show a different number or
even 0% for a value outside the slider range. Avoid reapplying a change
to diagnose a mismatch. Refresh Clot after changing power sources. A
view-only value cannot become an alert target, estimate or edit baseline.

#### Supervised 75% experiment · 30–31 December 2026

A separate, explicitly authorized administrator experiment outside the
app changed the saved limit from 85% to 75% on battery. The immediate
check was inconclusive. An independent administrator read confirmed
the saved preference at 75%, and four fresh PowerUI clients read 75%.
Both registrations initially stayed at 85%, then disappeared on battery.
Battery Settings displayed the slider at 80% and the caption at 0%.

After reconnecting, ten observations over two minutes found both
registrations at 75%. PowerUI agreed in four checks. The battery was
at 85%, with charging off and a fresh reading of −231 mA on AC.

A further 44 minutes and 13 seconds on AC yielded 89 samples spanning
49 distinct battery updates. PowerUI and both registrations agreed at
75% throughout the sampled interval. The displayed level fell from
85% to 75%. Both current readings were −1,649 mA on the first 75%
sample, then −24 mA, then 0 mA on three distinct updates one minute
apart. No sample showed charging or a level below 75%. Pack temperature
ranged from 22.09 °C to 25.50 °C.

In a separate trial, the Mac discharged to 70% on battery. After reconnecting,
all 76 polls over 15 minutes and 12 seconds agreed on AC, saved 75% and both
registrations at 75%. Of 18 distinct battery updates, 13 showed positive
charging current below 75%. The first update at 75% still showed +1,744 mA.
Three subsequent updates spanning two minutes showed 75%, charging off
and both currents at zero. No sampled level exceeded 75%.

The lid was closed for 9 minutes and 44 seconds on AC. Sleep and wake events
that recorded a level showed 75%. After wake the saved setting and both
registrations were 75%, with charging off and both currents zero.
These event samples cannot establish continuous behavior during sleep.

After a supervised change to 85% in Battery Settings, both saved readings
and both registrations returned to 85%. A fresh update at 75% showed
+1,584 mA. Later, two distinct updates one minute apart showed 85% on AC,
charging off and both currents zero. The approach to 85% was not logged
continuously. These observations cover one Mac and one recovery via Settings.
They do not establish repeatability, long holds, ownership or recovery
after a crash. The experimental writer is absent from all app builds.

### Interrupted reviews

On both AC and battery, Clot compares elapsed time with time awake and
monitors source changes and an undocumented full-charge signal. A change,
clock discrepancy of 50 ms or more, nonzero signal or failed check stops
the review. If this happens after a request, the result is unconfirmed
even if the setting matches. Open Battery Settings to verify it.

On 29 December 2026, a separate read-only Blood observer detected a real
unplug at 85% and confirmed battery power twice. An administrator check
then saw an enabled 85% preference and two battery-only readings. Its
process scan reported no known competing manager. After reconnection,
the Mac was on AC at 85% with charging stopped. PowerUI and two manual
registrations still showed 85%. No setting was changed.

The full-charge signal read zero on battery and on AC. Zero may be the
default for an unpublished key. The signal can block a review; it cannot
establish override eligibility, completion or expiry. Sleep and full-charge
interruptions during a real edit still need hardware validation.

### Check the limit after charging to full

Open the preview before and after **Charge to Full Now** during the same
launch. If the saved limit changed, the popover shows both values. At 100%,
it keeps a reminder to verify the setting on each fresh check. Confirm your
preferred value in **System Settings → Battery → Charging**. The comparison
is kept in memory and cannot determine whether a change is temporary.

### When Clot can’t read the limit

Choose **Open Battery Settings… → Charging** to check the setting on battery
or AC. The picker remains disabled and no percentage is selected. You can
also try **Refresh** (⌘R). A failed read alone does not tell Clot whether
a temporary override is active or the limit is off.

### Guided charging and reminders

[Charging Sessions and Schedules](../menubar/README.md#charging-sessions)
offer manual steps and local alerts. A guide never requests power changes.
While it runs, the popover blocks direct limit review. Automatic charge
control, controlled discharge and automatic restoration remain unverified.

### If a change is unconfirmed

The saved limit may have changed. Choose **Open Battery Settings… → Charging**
on battery or AC. If the pane doesn't open, choose **System Settings → Battery**
directly. Check that the limit is what you want. Close any other Clot windows
reviewing a change. In the popover choose **I Checked the Limit…**, then
confirm. Cancel keeps the warning. Open the popover again for a fresh reading.

#### Compare readings during recovery

On the supported Mac, connect power, open the charging guide (⌘I) and
choose **Check saved limit**. Keep the popover open during the check.
This compares the saved value with the macOS registration, then reads
the saved value again. The guide can show a difference, a missing
registration or an unavailable result. If the values disagree, allow
time for macOS to update. Avoid repeating the change.

The result is for comparison only. Even a match cannot tell you who
changed the setting or where charging will stop. It cannot clear the
warning, supply an alert or estimate, or enable an edit. If another
copy still holds the review file, finish that review first.

The picker stays empty during recovery. Refresh still updates battery
readings and never starts a recovery comparison. Neither relaunch nor
**Clear History** clears the warning. Clot relies on your confirmation
and cannot tell what you checked in macOS. Acknowledging never writes,
retries or restores a limit.

Before launching a review, Clot exclusively creates and syncs an empty
`review.pending` file beside `history.bin`. Cancelling before a change
normally removes it. After a change, reopen Preview on the same power
source. Clot keeps the file until it verifies the saved limit and, on AC,
the macOS registration. A crash or missing result can leave a warning
even if nothing changed. If another copy holds
the file or the panel is still running, finish that review first. If Clot
can't verify its local files, use Battery Settings and check access to
the preview's Application Support folder. Older builds ignore this marker.

## Clot Basic and Clot Pro backend resolution

The open-source editions replace the Preview panel writer with one unified
engine and an ordered backend resolver. Clot Basic uses only unprivileged
PowerUI; Clot Pro may use the opt-in `ClotProHelper` daemon. This describes
the implemented offline behavior. Live hardware verification of
`ClotProHelper` remains a supervised step for the Mac owner.

`BackendResolver` evaluates intents in this fixed registration order:

Both editions start in observation-only mode: Clot reads and displays the
current macOS limit (and its own status) without writing anything until the
user clicks **Enable Charge Control** or makes an explicit control change
such as setting a limit or starting Top Up, Discharge or Calibration.
Backend badges reflect setting readback rather than physical-current proof.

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
peer's audit token and signing identifier before accepting a message, allows
only 11 SMC keys, and saves each key's original bytes before its first
write. On peer invalidation or `SIGTERM`/`SIGINT` it restores those saved SMC
bytes, releases IOPM sleep assertions and resets transient state. Transient
controls are never persisted, and termination restores the saved charge
limit. Crash recovery and live helper writes still require supervised
hardware verification.

## Clot Basic and Clot Pro surface features

Both editions share a native AppKit surface with a custom CoreGraphics Battery
Ring, live Power Flow and rolling in-memory History charts (up to 24 hours in
5-minute buckets, kept per session), UTF-8 CSV export through the system save
panel, five menu-bar styles (Icon + %, Icon only, % only, Icon + % + Watts and
Icon + % + Temp) and staged `ClotDrop`/`ClotBolt`/`ClotIdle` template icons
with SF Symbol fallback. Launch at Login uses only the standard unprivileged
`SMAppService.mainAppService`; Clot never requests notification permission or
changes login-item state at startup. Notifications are opt-in and
edge-triggered from real state transitions (heat protection entry and
verified cooling, calibration completion or abort, discharge target,
uncertain write recovery and mismatch storms). Clot Basic heat alerts are
alert-only and never claim charging paused. Presentation, history and service
actions never reconcile or alter charging intent, while control and refresh
actions always take a fresh observation. History is kept in memory for the
session; exported CSVs are written only when the user chooses Export.
Restart-surviving charge-limit review warnings belong to Clot Preview; Clot
Basic and Clot Pro initialize recovery state in memory on launch.

## Readiness for automatic control

Clot does not yet cover all AlDente Pro charging features. The
[offline models](../policy/README.md#simulated-control-sessions) exercise
temporary charging, pause and resume, temperature, discharge and departure
windows using supplied values. The [coordinator](../policy/README.md#one-controller-at-a-time)
checks for competing requests and requires separate ownership evidence.
No app consumes these proposals. For example,
a simulation can distinguish a 70/80 plan from 75/80, while a native 80%
limit leaves the restart threshold to macOS.

A real control needs an independent way to identify the owner, observe the
effect and cancel just that request. Verify what remains after unplugging,
sleep, quitting and an outside edit. A successful settings read alone cannot
answer those questions. Keep each trial separate and supervised. The
[compatibility review](compatibility-security.md) and
[stability record](archive/verification/phase-25-verification.md#12-hour-passive-baseline)
also leave release checks open.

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
with different owner fields. This observation did not identify the owners
or compare with a simultaneous System Settings or PowerUI read. Registration
alone cannot establish enforcement, freshness, or what will happen after
changing a setting. If the readings disagree, stop and check the system
setting and any other charge managers before proceeding.

## Battery temperature

Three unprivileged observations several minutes apart found one installed
battery and one `AppleSmartBatteryPack`. IOPS omitted `Temperature`. Both
root keys on `AppleSmartBattery` were absent. The direct pack dictionary
`BatteryData.Temperature` contained integers 2239, 2279 and 2329. The
corresponding pack `VirtualTemperature` values agreed but may share a sensor.
Clot reads only `Temperature` from the pack. Under the [fixed units for this
path](archive/research/battery-temperature.md#fixed-per-source-rules-for-the-conditional-fallback),
those are 22.39, 22.79 and 23.29 °C. An isolated build of the Blood reader
returned 23 °C on the third sample. No deliberate heating or charging change
was involved. There was no independently calibrated thermometer.

The preview uses the documented IOPS reading first. Only a genuine omission
on a single present internal battery permits the fallback. The popover checks
the host and build, verifies `BatteryInstalled`, requires an integer in
−4000…10000 hundredths of a degree and rounds to the nearest degree. A stale
reading, missing service, wrong type or invalid value leaves a dash.

For both the display and the charging alert, the fallback requires exactly
one registered `AppleSmartBattery` and one `AppleSmartBatteryPack`. Clot
checks for a second match in each lookup and verifies that the iterator
is still valid at the end. A duplicate, lookup failure or invalid iterator
suppresses the fallback. These checks cannot establish sensor accuracy or
prove that the registry stayed unchanged between lookups. Clot does not
add temperature samples to History or export them.

### Charging temperature alerts

On the tested Mac, enable **Battery Temperature** in Notifications to choose
a reminder threshold from 35 to 45 °C. The alert starts off. Each fresh,
actively charging update triggers a read-only check for a single present
internal battery. Both power sources (the provider and the battery’s state)
must indicate AC, and the level and charging state must still match. The
alert compares hundredths of a degree before rounding for display: 34.99 °C
can display as 35 °C without triggering a 35 °C reminder.

The first valid sample establishes a baseline. A later sample at or above
the threshold can warn once, then the reading must fall at least 2 °C below
the threshold to rearm. A missing sample or interrupted charge starts a
new baseline. On wake, Clot clears the previous temperature and starts
again silently, even if macOS didn't send a sleep notification. An alert can include a simultaneous limit or unplug
reminder. Notification Center may retain the chosen threshold and level.
The open popover can show the warning on the very first qualifying sample.
It reuses the alert reading and schedules a redraw when the reading expires
after one minute. No background temperature polling is added. Events can
miss temperature changes, and delivery depends on macOS. This feature
cannot suspend or resume charging.

## Before enabling more control

In the [first supervised raise](archive/research/plugged-in-charge-limit.md#phase-41-one-supervised-raise-on-ac),
an isolated build changed the saved limit from 80% to 85% on AC. The owner
restored 80% while unplugged. In a [second trial](archive/research/plugged-in-charge-limit.md#phase-41-follow-up-charging-toward-85),
the battery rose to 85%. macOS still reported charging at the first 85%
sample, then reported charging stopped with the Mac plugged in and Clot
closed. Only that upward transition is offered on AC in the new preview.

Lowering a target below the present level can make macOS use battery power
on AC. It needs a separate test. Neither case enables a background writer.

For [advanced features](archive/research/advanced-charging-research.md), first establish a
supported way to request and cancel each action. The
[assertion review](archive/research/reversible-charging.md) covers the limits of the available
evidence. A separate [administrator diagnostic](../controller/README.md)
reads two preference keys. Elevated access alone
cannot establish that hardware controls are available, reversible, or safe
when the process dies. Keep the simulated policy isolated until those
questions are answered.
