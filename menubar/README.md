# Clot for the menu bar

[Build and open Clot](../docs/getting-started.md) on Apple silicon.
Both apps are named `Clot.app`. Quit one before opening the other.

| Build | Open | Features |
| --- | --- | --- |
| **Clot Monitor** | `build/Clot.app` | Battery level, charging, external power and last update. Read-only. |
| **Clot Preview** | `build/Phase-10/Clot.app` | Adds local History, Battery Info, Power Flow, alerts, guides and experimental limits. |

Click the drop or battery near the clock. **Refresh** requests a fresh
reading. A dash indicates an unavailable value. Wake triggers a new read;
after a failed sample Clot retries after five and thirty seconds. The last
successful update helps identify stale information.

## Preview

Open **Settings → Welcome…** to replay setup. Choose the system appearance,
Light or Dark, menu display and battery details. Use System Settings for
[manual startup](../docs/getting-started.md#find-the-app) with local builds.

### Keep Awake until Limit

Turn on **Keep Awake until Limit** in **Settings** (off by default). While the
battery is charging on AC, Clot holds a public idle-sleep power assertion so
idle system sleep does not pause a charge that is heading to your saved limit.
It releases when charging stops at the limit, power is unplugged, the reading
goes stale, the switch is turned off or Clot quits. This prevents idle system
sleep only. It never changes the saved limit or charging, and manual sleep or
lid-close sleep behavior is unchanged.

### Battery Info and History

**Settings → Battery Info…** shows capacity, charging sessions, daily energy,
time at high charge and runtime estimates. **Trends** lets you inspect a day
and compare periods. Estimates depend on sample coverage. Gaps stay empty.

Open **History** (⌘Y) to inspect battery and load. Select a column or use
**Previous** and **Next** (⌘[ and ⌘]) to move between recorded intervals.
Export CSV from Battery Info to keep a readable copy.

### Saved History

Preview keeps up to 30 days of five-minute summaries locally. A v1 rollback
copy can outlive the rolling window. Back up both files before switching
versions. See [storage and downgrade](../docs/history-v2.md#upgrade-and-downgrade-release-warning).

If another copy changes the file or restore fails, saving pauses. Export
unsaved data before quitting, check the files, then relaunch one copy.
**Clear History** deletes saved data, including another copy's changes and
the upgrade backup. It leaves exports and charge-review warnings alone.

### Charge limits

Use ⌘I for the charging guide. On the supported Mac, select a value on
battery with the picker or ⌘1–⌘5. A selection still needs review and
confirmation. After saving, [stay on battery and reopen the popover](../docs/charge-management.md#change-a-limit-on-battery)
to verify the saved value before reconnecting power.

On AC, a checked 85% setting can offer [one automatic Sailing cycle](../docs/charge-management.md#automatic-sailing-on-ac)
between 80% and 85%. It may drain the battery while plugged in. Stop leaves
the last limit saved. In a [supervised trial](../docs/charge-management.md#supervised-sailing-results)
charging resumed at 80%, but Clot missed the confirmation. Check the saved
value before responding to a warning.

Preview also offers a guarded 80% → 85% review
after charging has stopped at 80%. After saving 85% on AC, stay plugged
in and reopen Clot to finish checking the registration. Keep the popover
open until the result appears. The 100% choice is simulation-tested
only. For a one-time full charge look for **Charge to Full Now** in macOS.

On AC, open or refresh the popover to compare 75% or an 80–95% setting with
macOS registration. **Saved 85% · macOS 85%** means both readings agree.
If they differ or registration is missing, the picker clears and the
limit estimate, limit alert and AC review stay off. Use ⌘I for details.
At 80–95%, **Compare with macOS** repeats a matching check in view-only mode.
Refresh after changing power sources to rearm limit alerts.

**Saved 75% · macOS 75%** enables [75% monitoring](../docs/charge-management.md#monitoring-75)
on AC, including estimates and the optional limit alert. The picker stays
disabled. Other values outside the picker remain view-only. A saved target
can outlive Clot. Neither reading establishes where charging will stop.

If a change is unconfirmed, check **System Settings → Battery → Charging**
and follow the [recovery steps](../docs/charge-management.md#if-a-change-is-unconfirmed).
The warning survives restart. On AC, use **⌘I → Check saved limit** to
[compare readings](../docs/charge-management.md#compare-readings-during-recovery)
without dismissing it. **I Checked the Limit…** acknowledges your own
check in Battery Settings. Avoid repeating an uncertain change.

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
75% or 80–95% setting above the current level. This adds no polling. The
trend stays in memory and clears with History or on quit.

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

In **Sailing**, choose **Use 70–75%** to fill in both thresholds. Choose
**Start** to get a plug-in cue at 70% and an unplug cue at 75%. You control
the cable. The preset leaves your saved limit and schedules unchanged.

While a guide is running, open the popover to check its next threshold:

- **Sailing 85% · Reported limit 75%** means the upper goal exceeds the
  limit Clot just read on AC. Charging may stop short. Check the goal
  and the reported setting. Clot leaves both alone.
- **Sailing · ≈15 min to 75%** projects the recent rate to your next
  threshold. On AC, this requires a checked limit of 75% or 80–95% that
  covers your goal. A view-only value never feeds the estimate. On battery,
  Sailing and Discharge use the lower threshold.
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

### Notifications

Open **Settings → Notifications** to configure charging and low-battery alerts,
Charge Range reminders and temperature warnings. Allow notifications for
banners. Focus, sleep or delivery delays can hide a crossing. Quiet hours
and repeat delays apply to charging started and stopped. Temperature alerts
warn while charging; they cannot pause the charger. See [temperature
support](../docs/charge-management.md#battery-temperature).

For troubleshooting, see [setup and removal](../docs/getting-started.md).
For developers: [architecture](../docs/architecture.md) · [tests](../docs/testing.md).
