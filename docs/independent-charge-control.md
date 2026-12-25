# Charge control feasibility — Phases 6 and 7

**Phase 7.3 update:** [Standalone control research](standalone-charge-control.md) prioritizes a native app without a user-created shortcut. The Shortcuts trial below remains a feasibility reference. Clot has no charging backend enabled.

**Decision, 24 December 2026: keep Clot read-only.** On the M4 MacBook Air running macOS 27.3 (26C62), the public interfaces reviewed below offered no documented way for a third-party app to set the internal battery charge limit independently and verify the configured value. This conclusion is limited to the sources reviewed. A future public interface could change it.

The [monitor](../menubar/README.md) reports observed battery state. Seeing 80% and “Not charging” cannot tell us whether a limit, optimized charging or another condition stopped charging. The [simulated policy](../policy/README.md) stays separate from both the app and the CLI.

## What Apple supports

- **User setting.** [Apple Support](https://support.apple.com/en-us/102338) documents Charge Limit on Apple silicon with macOS Tahoe 26.4 or later. In System Settings → Battery, the info button next to Charging offers 80%–100%. Charging stops within a few percentage points of the chosen limit. It resumes after a drop of more than 5% while connected. macOS may occasionally charge to 100% for calibration. This describes macOS behavior; Clot cannot promise an exact cutoff.
- **Power monitoring.** [IOPowerSources](https://developer.apple.com/documentation/iokit/iopowersources_h) provides snapshots and notifications. The 27.3 SDK headers list no configured-limit key or setter. The older `IOPMCopyBatteryInfo` also reads battery data. `kIOPSCommandSetCurrentLimitKey` concerns the current a UPS may draw, measured in milliamps. It does not specify a percentage for a Mac battery.
- **Device management.** Apple’s [Battery Settings declaration](https://github.com/apple/device-management/blob/4247d8083a5d86f9e10df303ba5f60d7e5f48f3c/declarative/declarations/configurations/battery.settings.yaml) exposes `ShipMode` on supervised iOS devices and lists macOS as unavailable. The [Energy Saver payload](https://github.com/apple/device-management/blob/4247d8083a5d86f9e10df303ba5f60d7e5f48f3c/mdm/profiles/com.apple.MCX%28EnergySaver%29.yaml) provides no Mac charge-limit field.

## Apple Shortcuts

The installed Apple action metadata declares **Set Battery Charge Limit** (`SetBatteryChargeLimitAction`) for macOS 26.4 and later. It lists `Charge Limit` and `Set Until Tomorrow`. The latter is described as returning to the previous value the following day. The metadata leaves the accepted percentages to a dynamic query. Apple’s localized **Get Battery Status** help mentions **Current Charge Limit** when a limit is enabled.

Phase 6 used static resources only. Phase 7.1 verified a read at one enabled limit, as described below. Phase 7.2 verified a supervised change and restoration through Apple Shortcuts. Clot does not link the private framework.

Apple documents [running an existing shortcut](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/mac). The installed `shortcuts(1)` manual points to the Shortcuts app for creation and editing. [App Intents](https://developer.apple.com/documentation/appintents/appintent) lets an app expose its own actions. The review found no documented in-process call to Apple's battery action. A user-approved Shortcuts integration would add a dependency and require a separate decision.

## Phase 7.1 · read-only verification, 24 December 2026

**Confirmed on this Mac at an enabled 80% limit.** Apple Shortcuts exposes **Get Battery Status → Charge Limit**. The editor shows the resulting action as **Get Charge Limit**. System Settings → Battery → Charging independently said “Your Mac will charge to 80% limit” before and after the check.

| Check | Result |
| --- | --- |
| First command-line attempt | Timed out after 25 seconds without output. Cause unconfirmed. |
| Shortcuts editor | Returned the number `80`. The only action was Get Charge Limit. |
| Command-line retry by shortcut identifier | macOS asked to output one number and previewed 80. After the user chose **Allow Once**, the command returned `80` in a file and exited with status 0. |

The charge level and the configured limit happened to coincide. The evidence for the limit is the selected **Charge Limit** property and the independent setting. The default **Battery Level** property was explicitly deselected. This verifies one enabled value on one machine. The disabled state and unattended readback remain unverified.

The temporary shortcut was removed. The active library returned to the same six identifiers, and the charge setting remained at 80%. No permanent permission was requested, and no charging action, private control, SMC operation or AlDente integration ran. Clot has no runtime dependency on this test.

## Phase 7.2 · supervised change and restoration, 24 December 2026

**Passed one unplugged trial on the M4 MacBook Air, macOS 27.3 (26C62).** Two temporary, single-action Apple shortcuts were run by identifier using `/usr/bin/shortcuts run`. Both used **Set Battery Charge Limit**, with **Set Until Tomorrow** off. The editor offered 80%, 85%, 90%, 95% and 100%. Only 85% and 80% were exercised.

[AppHouseKitchen](https://apphousekitchen.com/faq/) says AlDente 1.39 and later can set the same macOS limit. [Quit behavior](https://apphousekitchen.com/aldente-overview/features/#stop-charging-when-app-closed) depends on configuration. With user approval and external power disconnected, we requested a normal quit of AlDente. Its helper process also exited without intervention. System Settings showed an 80% limit before and after quitting. Process checks before both changes found neither process. These observations cannot exclude other writers or prevent a race.

| Time (EET) | Observation in System Settings → Battery → Charging |
| --- | --- |
| 21:26:50 | Starting limit 80%. |
| 21:26:57 | Limit 85% after the first shortcut. |
| 21:27:03 | Limit still 85% immediately before restoring. Battery level 80%. |
| 21:27:05 | Limit 80% after the restore shortcut. |
| 21:27:16 | Reopened the sheet and confirmed 80% again. |

Both commands exited with status 0 and produced no output. The independent evidence is the setting displayed after each operation. Neither shortcut required a new prompt in this trial. We removed both and verified that the six original shortcut names and identifiers matched the baseline. AlDente remained closed.

An isolated Blood rehearsal also passed 10 tests in development, release, ASan and UBSan builds. Independent tests initially exposed two errors: accepting a 50% target and accepting a changed baseline during restoration. The corrected rehearsal accepts only the fixed 80% → 85% → 80% sequence. It models consent, ownership, interruptions and edits as supplied inputs. It cannot detect them on a Mac.

**Scope.** This verifies a supervised settings change and restoration. It does not establish charge cutoff on AC, autonomous readback at 85%, disabled-state handling, or recovery after a crash, reboot or conflicting edit. No Shortcuts integration was added to Clot. The next safety review should cover these gaps before any unattended use. For manual recovery after an interrupted test, confirm the current owner and the user's intended value first. If still appropriate, use System Settings → Battery → Charging ⓘ, select the recorded prior limit, click Done, then reopen the sheet to verify it.

## Requirements for future charging experiments

1. Obtain separate consent for a specific, reversible test. Establish one controller and a way to stop immediately. Recheck for other controllers before every operation. A prior quit or a matching percentage alone cannot establish exclusive control.
2. Read the exact prior setting, including the disabled state. If ownership is uncertain or another controller is active, stop. A charge percentage or successful shortcut exit cannot substitute for reading the setting.
3. Verify each change with a fresh read. Respect later user changes, including after sleep, crash or reboot. Never restore over a newer setting or retry a disputed change.
4. Demonstrate recovery to the previous state on quit and after interruption. Verify the restored value. Provide manual recovery instructions when confirmation fails. A reset the next day leaves a gap in crash recovery.
5. Keep control disabled if the action is absent, prompts unexpectedly, fails or returns ambiguous data. No fallback through SMC, private frameworks, privileged helpers, UI scripting or undocumented preferences.

## Source locations for repeat review

- Installed `MacOSX27.3.sdk/System/Library/Frameworks/IOKit.framework/Headers/`: `ps/IOPowerSources.h`, `ps/IOPSKeys.h` (UPS current limit at lines 215–223), `ps/IOUPSPlugIn.h` and `pwr_mgt/IOPMLib.h` (lines 86–106).
- Installed `/System/Library/PrivateFrameworks/ActionKit.framework/Versions/A/Resources/`: `Metadata.appintents/extract.actionsdata`, `AppIntents.loctable` and `Localizable.loctable`. Static evidence only.
- Installed `shortcuts(1)` and `pmset(1)` manuals. The standby and UPS thresholds in `pmset` serve power management and emergency shutdown.