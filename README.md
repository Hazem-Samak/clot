<p align="center">
  <img src="assets/clot-icon-1024.png" width="112" alt="Clot app icon: a glass battery with crimson liquid and a held blood drop">
</p>

<h1 align="center">Clot</h1>

<p align="center">
  Your Mac’s battery, told straight.<br>
  A native macOS menu-bar monitor written in <a href="https://github.com/anomalyco/blood">Blood</a>. The optional preview adds local
  history, Battery Info and an experimental charge limit.<br>
  Read-only by default. No account, telemetry or network access.
</p>

<p align="center">
  <a href="https://hazem-samak.github.io/clot/"><strong>Website</strong></a>
  &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a>
  &nbsp;·&nbsp;
  <a href="menubar/README.md">User guide</a> &nbsp;·&nbsp; <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="site/assets/popover-light.png" width="340" alt="Simulated light-mode Clot popover: 67% discharging, health about 97%, 132 cycles, System Load 8.1 W, and a saved 80% charge limit.">
  &nbsp;&nbsp;
  <img src="site/assets/popover-dark.png" width="340" alt="Simulated dark-mode Clot popover: 67% discharging, System Load 8.1 W, a saved 80% charge limit, and 90% selected for review.">
</p>

<p align="center">
  <sub><em>Clot 0.12.0 preview with synthetic readings, rendered in AppKit.</em></sub>
</p>

## Build from source

[First build, troubleshooting, upgrades and removal](docs/getting-started.md)

**Apple silicon · macOS 15+ to build · macOS 14.4+ app target · Command Line Tools.** No Apple account or paid membership is needed. Clot is distributed as source. If needed, install the tools with `xcode-select --install`.

```sh
git clone https://github.com/Hazem-Samak/clot.git
cd clot
./packaging/build-local.sh --doctor && ./packaging/build-local.sh
```

The offline setup check (`--doctor`) runs first. Once the build succeeds, open `build/Clot.app` in Finder and click the drop in the menu bar.

For the **experimental preview**, add `--popover` to both commands on the last line. Open `build/Phase-10/Clot.app` and click the menu-bar battery. [Back up existing preview History](docs/getting-started.md#update-clot) before changing versions.

For the open-source **Clot Basic** or **Clot Pro** editions, pass `--basic` or `--pro` instead. Basic builds `build/ClotBasic.app` without any privileged helper; Pro builds `build/ClotPro.app` with the opt-in `ClotProHelper` daemon. Add `--offline` to require an installed Blood 0.0.28 compiler.

The [build script](packaging/README.md) reuses Blood 0.0.28 or downloads a temporary copy and verifies its SHA-256 before extraction. Add `--offline` to require an installed compiler. The script signs locally and verifies the app. It leaves installation and launch to you.

**Start at login:** Move your local build to Applications, open it once, then add it in **System Settings → General → Login Items**. The preview’s built-in switch can’t register a locally signed copy. Clot Basic and Clot Pro use the standard `SMAppService.mainAppService` Launch at Login switch; a locally signed copy may still need approval in **System Settings → General → Login Items**. Both editions package into edition-specific drag-to-Install disk images with `packaging/build-dmg.sh` (`ClotBasic-1.0.0.dmg`, `ClotPro-1.0.0.dmg`).

## Battery Info

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/battery-info-dark.png">
    <img src="site/assets/battery-info-light.png" width="350" alt="Battery Info Overview with estimated health, charging sessions, daily energy, high charge and runtime.">
  </picture>
  &nbsp;&nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/trends-dark.png">
    <img src="site/assets/trends-light.png" width="350" alt="Trends with a daily energy calendar, day and week comparisons, capacity trend and battery care.">
  </picture>
</p>

<p align="center">
  <sub><em>Overview and Trends (0.12.1 preview). Each AppKit view uses a separate set of synthetic readings.</em></sub>
</p>

[**Power Flow**](menubar/README.md#power-flow) (⌘E) charts five minutes of system load and battery power. Choose a live menu-bar reading: signed battery watts, system watts, temperature, approximate hardware percentage, or macOS percentage with watts. Custom readings refresh every five seconds while Clot is running and awake.

**Settings → Battery Info…** shows capacity, charging sessions, estimated energy use and time at or above 80%. A runtime estimate appears when recent on-battery readings support it. Open **Trends** to compare days and weeks, see gaps in the energy calendar and check how reported full-charge capacity has changed. **Export CSV…** writes 13 aggregate columns to Downloads only on click.

In **Settings → Notifications → Charge Range**, choose when to get a plug-in or unplug reminder (default 30% and 80%, off until enabled). These are manual reminders. Quiet hours and repeat delays apply only to charging started and stopped.

Open the preview to see changes to your saved limit since the last check in this session. At 100%, Clot reminds you to verify the setting. Enable **Battery Temperature** in Notifications to see a warning while charging at or above your chosen threshold.

Open [**Settings → Charging Sessions**](menubar/README.md#charging-sessions) for guided Sailing, Top Up, Discharge, Calibration or Heat Monitor. The popover estimates time to a Sailing or Discharge threshold and flags a lower saved limit during Sailing. You control the charger. **[Schedule…](menubar/README.md#scheduled-sessions)** can start and end up to three recurring guides while your Mac is awake and Clot is running. **Settings → Schedules** also offers three independent local reminders. Battery Info compares the macOS and approximate hardware levels, and the popover shows the adapter rating when available.

Use **Charge Reminder** to review a planned limit daily, on weekdays, on weekends or once a week. For example, set a Monday 08:30 reminder for 85%. macOS can deliver it while Clot is closed. With battery details on, open Clot to compare your current charge with the next reminder. You decide whether to change the limit.

**Settings → Keep Awake until Limit** (off by default) prevents idle system sleep while charging on AC until charging stops, power is unplugged or the reading goes stale. It never changes charging and does not block manual or lid-close sleep.

On the tested M4 Air, **Settings → Notifications → Battery Temperature** can warn you while charging at a threshold you choose (35–45 °C, off by default). This alert can miss changes between readings and never pauses charging.

While charging, the preview can show [time to your saved limit](menubar/README.md#time-to-your-saved-limit), such as **≈15 min to 80% at this rate**. It uses recent readings from this session. A reminder below your saved limit gets its own estimate. Charging may slow down or stop early.

**Preview 0.14.0** can [monitor a saved 75% limit](docs/charge-management.md#monitoring-75) on AC when macOS registration agrees. Clot cannot set 75%. For manual reminders with your existing limit, choose **Charging Sessions → Sailing → Use 70–75% → Start**.

Preview checks 75% and the 80–95% picker values against macOS registration whenever you open or refresh the popover on AC. A mismatch, empty registration or failed comparison keeps the reading view-only and disables the limit estimate, limit alert and plugged-in review. Refresh after connecting or disconnecting power.

After [saving a limit on battery](docs/charge-management.md#change-a-limit-on-battery), stay unplugged and reopen the popover to verify the setting before reconnecting power.

If both checks agree and charging has stopped at a saved 80% limit on AC, the preview can offer **Check 80% → 85%…**. Allow ten seconds for the checks, then confirm or cancel. After saving 85%, stay plugged in and reopen Clot to finish verification. This changes the saved limit and still needs a live trial in this build. For other plugged-in edits, open **System Settings → Battery → Charging**. See [charging features and verification](docs/charge-management.md).

With a checked 85% limit and the battery at 80–85% on AC, Preview can offer [one automatic Sailing cycle](docs/charge-management.md#automatic-sailing-on-ac). Starting it authorizes up to two saved-limit changes. It may drain the battery while plugged in. Stop leaves the last limit saved. In a [supervised trial](docs/charge-management.md#supervised-sailing-results), build 175 confirmed both limit changes, charging resumption at 80% and the **Sailing cycle complete** notice.

## Clot Basic & Clot Pro (Open Source)

Clot also ships two open-source editions built from the same Blood core:

- **Clot Basic** — no privileged helper and no administrator password. An unprivileged runtime PowerUI driver supports 80–100% limits on AC and battery on any supported macOS ≥ 26 Apple silicon Mac, continuous 80–100% Sailing, Top Up with automatic restore, automatic 80–100% Schedules and Keep Awake until Limit. A custom CoreGraphics battery ring, live Power Flow and rolling in-memory History charts (up to 24 hours in 5-minute buckets, per session) with CSV export, five menu-bar styles, Launch at Login via the standard unprivileged `SMAppService.mainAppService`, and opt-in edge-triggered macOS notifications are shared with Clot Pro.
- **Clot Pro** — an open-source charging manager with AlDente Pro–class controls (not a drop-in replacement; live helper writes remain a supervised hardware step) and an opt-in `ClotProHelper` daemon (`local.clot.pro.helper`). It adds a unified 7-state `StateManager` (`Charging`, `Pause`, `Sailing`, `Discharging`, `Topup`, `HeatProtect`, `Calibration`), an ordered 4-backend `BackendResolver` (`PowerUI → GoldenGate SMC → Tahoe SMC → Preferences`), 20–100% limits, arbitrary Sailing ranges, Top Up, active Discharge, real Heat Protection pause and cooldown, automated Calibration, automatic Schedules, MagSafe LED (`ACLC`), Stop Charging When Sleeping and transparent active-backend status badges. Tahoe SMC supports classic `CH0I`+`CHIE` hardware and M4 (`CHIE`-only) discharge keys.

Both editions are verified offline with pure Blood engine tests, helper mocks, bridge mocks, AppKit UI tests and signed local bundles. Live hardware verification of `ClotProHelper` remains a supervised step for the Mac owner; see [testing](docs/testing.md#physical-tests) and [charge management](docs/charge-management.md#clot-basic-and-clot-pro-backend-resolution). Restart-surviving charge-limit review warnings apply to Clot Preview; Clot Basic and Clot Pro initialize recovery state in memory on launch and do not persist a review marker across relaunch.

## Choose your build

| | Clot Monitor | Clot Basic (`--basic`) | Clot Pro (`--pro`) | Clot Preview (`--popover`) |
| --- | --- | --- | --- | --- |
| **Build** | `./packaging/build-local.sh` → `build/Clot.app` | `./packaging/build-local.sh --basic` → `build/ClotBasic.app` | `./packaging/build-local.sh --pro` → `build/ClotPro.app` | `./packaging/build-local.sh --popover` → 0.14.0, `build/Phase-10/Clot.app` |
| **Shows** | Level, charging, power source, last update | Plus CoreGraphics battery ring, Power Flow, in-memory History charts (up to 24h in 5-minute buckets), five menu-bar styles, Sailing, Top Up, Schedules and Keep Awake state | Plus state, active backend badge, helper status, Heat Protection, Calibration, Discharge controls, preferences and in-memory History (up to 24h in 5-minute buckets) | Plus health, cycles, temperature, Power Flow, live menu readings, History, Battery Info, alerts |
| **Changes** | Nothing: read-only, no helper, login item or admin | 80–100% limits on AC and battery via unprivileged runtime PowerUI; Sailing, Top Up and Schedules; Launch at Login (`SMAppService.mainAppService`) and opt-in notifications; no helper or admin password | AlDente Pro–class controls (offline-verified; live helper writes need supervised validation): 20–100% limits, arbitrary Sailing, Top Up, active Discharge, Heat Protection, Calibration, MagSafe LED and sleep control via opt-in `ClotProHelper`; Launch at Login, five menu-bar styles and opt-in notifications | Optional charge limit (80–100%) via private PowerUI and an unprivileged helper on Mac16,12 / macOS 27.3 only |
| **Saves** | Nothing | Local settings and schedules; rolling in-memory History (up to 24 hours in 5-minute buckets, per session) with CSV export on click | Local settings and schedules; rolling in-memory History (up to 24 hours in 5-minute buckets, per session) with CSV export on click | Local settings and up to 30 days of History (max 656,672 bytes), plus one older-version backup until cleared; CSV only on click |

## Tested on one Mac

Preview **0.12.1** added **Welcome…** in Settings, **Previous** and **Next** for recorded History columns, and warnings if another copy changes saved History. In a [live test on 27 December](docs/archive/verification/phase-25-verification.md), Clot preserved a replacement History file across two refreshes and resumed saving after relaunch. That session predates the new Trends page and charging alert options.

On 26 December 2026, we [tested the 0.12.0 preview](docs/archive/verification/phase-20-verification.md) on Mac16,12 with macOS 27.3 (26C62). After fixing a first-launch crash, we verified onboarding, display settings, Battery Info, History upgrade and backup, CSV export, relaunch and Clear History using disposable data. A [follow-up test](docs/archive/verification/phase-20-verification.md#follow-up-damaged-and-unsupported-history) confirmed that Clot left damaged and unsupported History files intact while monitoring continued. The [earlier 0.11.9 session](docs/archive/verification/phase-13-verification.md) also covered sleep/wake and a daily reminder. Other models and older macOS versions remain unverified. There is no Intel build.

- **[12-hour passive baseline](docs/archive/verification/phase-25-verification.md#12-hour-passive-baseline):** Four one-minute samples at 1, 4, 8 and 12 hours on `1460073` showed 0.0% rounded CPU. The last sample showed 53,072–57,184 KiB resident memory. After a reported lid closure, later checks yielded no data. The cause is unknown.
- **[Offline tests](CONTRIBUTING.md#development-and-verification):** The suite checks both development and release builds. The 24-hour stability and energy assessment and external review remain open.
- **[Charge limits](docs/charge-management.md):** Charge changes require that exact model and build. Unplugged trials confirmed settings from 80–95%. Charging stopped at [80% and 85% in separate observations](docs/charge-management.md). The 100% option has only been tested in simulation. A saved limit can persist after quitting; verify uncertain changes in System Settings → Battery → Charging.

## Privacy and where data lives

The standard app saves no readings. Clot Basic and Clot Pro keep their rolling History only in memory for the current session (up to 24 hours, one sample per five-minute bucket) and never persist it across launches. The preview keeps preferences locally and stores up to 30 days of five-minute battery, load and capacity summaries in `~/Library/Application Support/local.clot.menubar.preview10/history.bin` (max 656,672 bytes). **Clear History** removes saved History and any backup Clot made (if removal fails, Clot reports an error); exported CSVs in Downloads are left alone. You can also quit Clot and delete both files when present.

Before a charge-limit review, Clot Preview saves an empty `review.pending` file beside History; Clot Basic and Clot Pro instead initialize recovery state in memory on launch. If a review is interrupted, [check Battery Settings and acknowledge the warning](docs/charge-management.md#if-a-change-is-unconfirmed). The warning survives relaunch and **Clear History**. On AC, use **⌘I → Check saved limit** to [compare readings during recovery](docs/charge-management.md#compare-readings-during-recovery) without dismissing the warning.

When upgrading from an older version, Clot first saves one backup of the original History as `history.v1.bin` in the same folder. That backup may stay after the 30-day History has rolled over, until you clear History or delete both files; it only holds older history and cannot restore newer readings, so keep a copy of the current file before downgrading. If the original file has changed or Clot cannot save the backup, the upgrade stops without changing either file.

The preview pauses saving if it cannot restore History or detects that the file changed while Clot was open. New readings stay in memory. **Export CSV…** from Battery Info before quitting to keep a copy, then relaunch to retry. **Clear History** also deletes changes made by another copy of Clot. macOS can retain notifications and show them on the lock screen. See [security and privacy](SECURITY.md), the [version guide](docs/history-v2.md#upgrade-and-downgrade-release-warning), or [report a vulnerability privately](https://github.com/Hazem-Samak/clot/security/advisories/new).

## License

Clot’s code, docs and artwork are [GPL-3.0-only](LICENSE), without warranty. OpenMono is under the [SIL Open Font License 1.1](menubar/fonts/OFL.txt); other credits are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Contribute via [CONTRIBUTING.md](CONTRIBUTING.md).
