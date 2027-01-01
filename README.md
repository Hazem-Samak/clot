<p align="center">
  <img src="assets/clot-icon-1024.png" width="112" alt="Clot app icon: a glass battery with crimson liquid and a held blood drop">
</p>

<h1 align="center">Clot</h1>

<p align="center">
  Your Mac’s battery, told straight.<br>
  A free, private, native macOS menu-bar battery manager written in <a href="https://github.com/anomalyco/blood">Blood</a>.<br>
  Two open-source editions: <strong>Clot Basic</strong> with no privileged helper and
  <strong>Clot Pro</strong> with an opt-in helper daemon.<br>
  Read-only until you enable controls. No account, telemetry or network access.
</p>

<p align="center">
  <a href="https://hazem-samak.github.io/clot/"><strong>Website</strong></a>
  &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a>
  &nbsp;·&nbsp;
  <a href="menubar/README.md">User guide</a> &nbsp;·&nbsp; <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="site/assets/popover-light.png" width="340" alt="Simulated light-mode Clot battery interface: battery level, health, temperature, cycles, live History chart and charge controls.">
  &nbsp;&nbsp;
  <img src="site/assets/popover-dark.png" width="340" alt="Simulated dark-mode Clot battery interface with the same synthetic readings and charge controls.">
</p>

<p align="center">
  <sub><em>Clot interface with synthetic readings, rendered offline in AppKit.</em></sub>
</p>

## Build from source

[First build, troubleshooting, upgrades and removal](docs/getting-started.md)

**Apple silicon · macOS 15+ to build · macOS 14.4+ app target · Command Line Tools.** No Apple account or paid membership is needed. Clot is distributed as source. If needed, install the tools with `xcode-select --install`.

```sh
git clone https://github.com/Hazem-Samak/clot.git
cd clot
./packaging/build-local.sh --doctor && ./packaging/build-local.sh
```

The offline setup check (`--doctor`) runs first. Omitting the edition builds **Clot Basic** at `build/ClotBasic.app`; open it in Finder and click the drop or battery in the menu bar.

For **Clot Pro**, pass `--pro` to both commands. It builds `build/ClotPro.app` and bundles the opt-in `ClotProHelper` LaunchDaemon, which is installed only through an explicit user action. Add `--offline` to require an installed Blood 0.0.28 compiler.

The [build script](packaging/README.md) reuses Blood 0.0.28 or downloads a temporary copy and verifies its SHA-256 before extraction. The script signs locally and verifies the app. It leaves installation and launch to you.

**Start at login:** Move your local build to Applications, open it once, then add it in **System Settings → General → Login Items**. Both editions use the standard unprivileged `SMAppService.mainAppService` Launch at Login switch; a locally signed copy may still need approval in **System Settings → General → Login Items**. Both editions package into edition-specific drag-to-Install disk images with `packaging/build-dmg.sh` (`ClotBasic-1.0.0.dmg`, `ClotPro-1.0.0.dmg`).

## Battery, power and telemetry

Both editions share one native AppKit menu-bar surface:

- **At a glance:** battery level, charging and power source in the menu bar, plus a CoreGraphics battery ring, Temperature, Health and Cycles metrics, and an Adapter / MacBook / Battery power card.
- **Rated adapter and capacity details:** when macOS reports the external adapter's rated watts, the power card and tooltip show it alongside live adapter power. The Health tooltip shows full-charge and design capacity in mAh; the power line shows an approximate hardware percentage marked **HW ≈**.
- **Adaptive refresh:** telemetry refreshes every five seconds while the popover is open or the menu-bar style shows live watts or temperature, and once per minute otherwise. Presentation-only refreshes do not probe hardware or issue charging writes.
- **Five menu-bar styles:** Icon + %, Icon only, % only, Icon + % + Watts and Icon + % + Temp.
- **Appearance:** **Settings → General → Appearance** overrides the system appearance with System, Light or Dark, and redraws the custom views immediately.
- **Keyboard shortcuts:** **⌘,** opens Settings, **⌘R** refreshes and **⌘Q** quits.
- **Keep Awake until Limit** (off by default) prevents idle system sleep while charging on AC until charging stops, power is unplugged or the reading goes stale. It never changes charging and does not block manual or lid-close sleep.
- **Sailing, Top Up and Schedules:** configure these in the app; Schedules support up to eight weekly slots in local time.

### Persistent local History

**Settings → History** (also charted in the popover as **Live History**) keeps a rolling telemetry log of up to 24 hours in fixed five-minute buckets (288 samples). Both editions persist it locally in `history.bin` under the edition's private Application Support folder:

- `~/Library/Application Support/local.clot.menubar.basic/history.bin`
- `~/Library/Application Support/local.clot.menubar.pro/history.bin`

The pure binary codec, UTC wall-clock pruning, chart downsampling and CSV export live in `menubar/pro/pro_history_model.blood`; hardened POSIX persistence lives in `menubar/pro/pro_storage.m`. The store is pruned to the last 24 hours on load. **Export CSV…** writes chronological rows through the system save panel with the columns `timestamp_s,soc_pct,battery_mw,system_mw,temp_c,mode,external_power`. Unknown telemetry is left empty rather than written as a sentinel.

If the file changes on disk, auto-save pauses and the app reports **History save paused**; **Clear History** deletes `history.bin`, clears the in-memory log and resumes saving. Exports stay where you saved them. History contains no serials, usernames, hostnames or screen content.

A zero-byte `recovery.pending` marker beside `history.bin` survives relaunch and **Clear History**. If a write was interrupted or readings disagree, charging writes stay suspended until you acknowledge recovery in the app; fail-closed acknowledgment on Clot Pro first atomically adopts any abandoned discharge obligation and then clears recovery.pending only if it still matches the observed recovery identity. See [charge management](docs/charge-management.md#if-a-change-is-unconfirmed).

## Notifications

Open **Settings → Notifications** to opt into local macOS banners. Notification permission is never requested at launch, and disabling the switch cancels future alerts.

- **Everyday alerts** work in both editions: **Low Battery** (threshold 10–40% in 5% steps, default 20%), **Limit Reached** and **High Temperature** (threshold 30–45 °C, default 38 °C, with a 2 °C rearm hysteresis; Basic alerts only).
- **Clot Pro** adds **Heat Protection**, **Calibration**, **Discharge Reached** and **Safety & Recovery** alerts.
- Stale readings suspend everyday alerts without clearing their arming state. Delivery timing depends on macOS, sleep, Focus and notification settings.

The raw telemetry map in `menubar/pro/` is deliberately read-only for history; History samples store charge, power, temperature, mode and external-power state.

## Clot Basic & Clot Pro

Both editions are built from the same Blood 0.0.28 core and split at compile time:

- **Clot Basic** — no privileged helper, no root, no SMC access and no administrator password. An unprivileged runtime PowerUI driver supports 80–100% limits on AC and battery on supported macOS versions, plus Sailing, Top Up, schedules, Keep Awake, persistent local History, telemetry, appearance override, keyboard shortcuts and opt-in notifications. The build verifies that helper, SMC and root symbols and strings are absent.
- **Clot Pro** — adds an opt-in `ClotProHelper` daemon (`local.clot.pro.helper`) and a unified 7-state `StateManager` (`Charging`, `Pause`, `Sailing`, `Discharging`, `Topup`, `HeatProtect`, `Calibration`) with an ordered 4-backend `BackendResolver` (`PowerUI → GoldenGate SMC → Tahoe SMC → Preferences`). It supports 20–100% limits, arbitrary Sailing ranges, Top Up, active Discharge and Auto-Discharge, real Heat Protection pause and cooldown, automated Calibration, automatic Schedules, MagSafe LED (`ACLC`) and Stop Charging When Sleeping. The helper verifies the connecting peer's audit token, enforces an 11-key SMC allowlist and restores saved SMC bytes on peer invalidation or termination.

Both editions start in observation-only mode: the runtime performs no write until you click **Enable Charge Control** or make an explicit control change. Live hardware verification of `ClotProHelper` remains a supervised step for the Mac owner; see [testing](docs/testing.md#supervised-clot-pro-helper-checklist) and [charge management](docs/charge-management.md#clot-basic-and-clot-pro-backend-resolution).

## Choose your build

| | Clot Basic (`--basic`, default) | Clot Pro (`--pro`) |
| --- | --- | --- |
| **Build** | `./packaging/build-local.sh` → `build/ClotBasic.app` | `./packaging/build-local.sh --pro` → `build/ClotPro.app` |
| **Shows** | Menu-bar level, charging and power source; battery ring; Temperature, Health and Cycles; Adapter / MacBook / Battery power; live and saved History charts; five menu-bar styles; mode and backend status | Everything in Clot Basic plus helper status, hardware capabilities, active backend badge, Heat Protection, Calibration, Discharge controls, MagSafe LED and sleep control |
| **Changes** | 80–100% limits on AC and battery via unprivileged PowerUI; Sailing, Top Up and eight-slot Schedules; no helper, root, SMC or admin password | 20–100% limits, arbitrary Sailing, Top Up, active Discharge and Auto-Discharge, Heat Protection, Calibration, MagSafe LED and sleep control via the opt-in `ClotProHelper` daemon |
| **Helper** | None — no root, daemon or SMC | Opt-in `ClotProHelper` LaunchDaemon (`local.clot.pro.helper`), registered from Clot Pro only |
| **Saves** | Local settings and schedules in `local.clot.menubar.basic`; `history.bin` and `recovery.pending` in its private Application Support folder | Local settings and schedules in `local.clot.menubar.pro`; `history.bin` and `recovery.pending` in its private Application Support folder; helper restores saved SMC bytes on exit |

## Verification and limits

Both editions are verified offline with pure Blood engine tests, helper mocks, bridge mocks, AppKit UI tests, storage and notification tests, and signed local bundles. Run `./menubar/build.sh --test` with Blood 0.0.28 installed. The Basic build is checked to exclude helper, SMC and root symbols; Pro packages `ClotProHelper` and its LaunchDaemon plist.

Live `ClotProHelper` registration, helper-backed SMC writes, readback and crash or termination recovery remain unverified on hardware and require a supervised checklist. Hardware charging controls and private PowerUI behavior depend on the Mac model and macOS build. Earlier archived trials on Mac16,12 recorded charging stops at 75%, 80% and 85% and documented recovery through **System Settings → Battery → Charging**; those sessions predate the current Basic and Pro editions. The 24-hour energy assessment, live notification delivery across sleep/Focus, and an independent security audit remain open.

- **[Compatibility and security evidence](docs/compatibility-security.md)** describes what has been verified and what remains open.
- **[Charge management](docs/charge-management.md)** covers backend resolution, recovery and safety.
- **[Testing](docs/testing.md)** lists offline, synthetic and supervised verification commands.

## Privacy and where data lives

Both editions keep data local: no accounts, telemetry, analytics or network access. Clot Basic has no administrator access, privileged helper or SMC access. Clot Pro adds an opt-in `ClotProHelper` LaunchDaemon (`local.clot.pro.helper`) only when you explicitly register it from the app; it verifies the connecting peer's audit token, allows 11 SMC keys and restores saved SMC bytes on peer invalidation or termination.

Each edition stores preferences in its own defaults domain (`local.clot.menubar.basic` or `local.clot.menubar.pro`) and keeps `history.bin` (up to 24 hours of five-minute summaries, max 9,240 bytes) plus the zero-byte `recovery.pending` marker under `~/Library/Application Support/<bundle identifier>/`. **Clear History** removes `history.bin` and leaves exports and the recovery marker alone; acknowledging recovery removes the marker only after it clears successfully. macOS can retain notifications and show them on the lock screen. See [security and privacy](SECURITY.md), [History format v2](docs/archive/history-v2.md#upgrade-and-downgrade-release-warning), or [report a vulnerability privately](https://github.com/Hazem-Samak/clot/security/advisories/new).

## License

Clot’s code, docs and artwork are [GPL-3.0-only](LICENSE), without warranty. OpenMono is under the [SIL Open Font License 1.1](menubar/fonts/OFL.txt); other credits are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Contribute via [CONTRIBUTING.md](CONTRIBUTING.md).
