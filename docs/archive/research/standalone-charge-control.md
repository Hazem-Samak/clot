> **Historical record.** This document describes earlier builds and trials. Use [current charging and recovery guidance](../../charge-management.md) and [current tests](../../testing.md) for development. Links below refer to the [preserved source](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/standalone-charge-control.md).

# Standalone charge control

## Advanced charging feasibility · 25 December 2026

**Scope:** documentation, source, Objective-C method metadata and two
separately approved read-only checks on Mac16,12, macOS 27.3 (26C62).
These findings add no charging actions to Clot.

### Charge to Full Now

[Apple describes a separate Charge to Full Now action](https://support.apple.com/en-us/102338#chargelimit)
in the macOS battery menu when the Mac has reached its limit. For a single
full charge, use that menu when the action is available. Clot’s 100% picker
choice requests a change to the configured limit and may persist.

The installed private framework exposes `temporarilyOverrideMCLTargetSoC:error:`
and `setMCLLimit:error:` as distinct methods with the same Objective-C type
encoding (`B28@0:8C16^@20`). It also exposes `temporarilyDisableMCL:`.
These names and signatures cannot establish which operation the macOS menu
uses, accepted values, permission requirements, expiration or reversibility.
Treat disabling the limit, changing the limit and requesting a temporary
override as separate operations.

### Phase 12.1: read-only status comparison

**Inconclusive.** Before the check, macOS reported 80% on AC and no active
charging. The isolated reader ran once as the logged-in user and exited
after 236 ms with code 14. It printed no snapshot. It made no change request
and stopped before the final configuration recheck. The executable was removed.

The client passed the method signature checks. PowerUI reported support, the
expected five choices, an enabled setting and an offered configured value.
The three additional getters returned individually valid fields:

| Getter | Fields compared |
| --- | --- |
| `currentChargeLimit:` | Current limit |
| `smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:` | Numeric state, UI limit and override flag |
| `isOBCEngaged:isMaxChargeLimited:chargingOverrideAllowed:withError:` | Optimized charging, maximum charge limitation and override flag |

The first diagnostic used code 14 for **either** a mismatch between the UI
and current limits **or** a mismatch between the two override flags, including
both together. It did not record which. The comparison assumed that similarly
named fields should agree; those fields may have different meanings or change
between reads. This result establishes neither the active target nor eligibility.
The displayed 80% cannot fill in the missing configuration value.

### Phase 12.2: conflicting override flags

The revised [standalone reader](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/experimental/charge-status/reader.m)
ran once with separate approval. It exited after 287 ms with code 16.
The two limit fields agreed; the flags disagreed:

| Getter | Limit field | `chargingOverrideAllowed` |
| --- | ---: | ---: |
| `currentChargeLimit:` | 100 | — |
| `smartChargingUIState:…` | 100 | 0 |
| `isOBCEngaged:isMaxChargeLimited:…` | — | 1 |

These were sequential calls. The check stopped on disagreement, before the
second configuration read. It emitted only the four comparison fields. The
saved percentage, effective charging target and availability of a temporary
override remain undetermined by this check. Neither flag can safely drive a
button. The reader made no change request, and its executable was removed.
Any further live check requires fresh approval.

Clot 0.11.5 retains the existing configured-limit reader. The [charging
guide](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#one-time-full-charge-0115) points to the macOS
menu without checking eligibility. A simulated regression case reproduces
the four comparison fields and verifies rejection in this direction too.

Before considering an override in Clot:

1. Establish a read-only way to distinguish the saved limit, active target
   and override eligibility. Candidate selectors include `currentChargeLimit:`
   and `smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:`.
   Check their meanings against System Settings and the macOS battery menu.
2. With separate approval, observe the native action through a full charge
   and disconnect. Check expiration, sleep, relaunch and independent edits.
   A stationary percentage or a success return alone cannot establish expiry.
3. Only consider an isolated Clot request if the OS owns expiration and the
   saved setting can be verified unchanged. A persistent 100% change followed
   by a timed restore risks losing the previous limit on quit or overwriting
   someone’s later edit. Keep that approach out of Clot.

### Other controls

| Feature | What the current design can support |
| --- | --- |
| Scheduled limits | The [daily or weekly reminder](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#charge-reminder) invites the user to review a limit. Neither delivery nor a missed reminder launches `ClotLimit`. Scheduled changes would lack the required fresh confirmation and could run on AC. |
| [Sailing mode](#phase-124-sailing-mode) | macOS manages when charging resumes. Clot can set a ceiling on the verified host. Independent lower thresholds remain simulated. |
| [Controlled discharge](#phase-125-controlled-discharge) | macOS may use battery power above a lower target. Clot has no verified way to request, stop or independently confirm that behavior. |

### Phase 12.4: Sailing Mode

**Decision: keep the independent lower threshold in simulation.**
[Apple’s Charge Limit guidance](https://support.apple.com/en-us/102338#chargelimit)
describes charging resuming after a drop of more than five percentage
points while still connected. The Mac can stop near the chosen limit and
occasionally charge to full to maintain accurate battery estimates. An 80%
setting therefore cannot promise a restart at exactly 75%.

**Why the distinction matters.** In the [simulated policy](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/policy/README.md#sailing-simulation),
two configurations reach 80% and fall to 75% after the minimum hold time.
The 70–80 policy keeps holding; the 75–80 policy releases. They still differ
at 78% on the way back up. Both configurations would send the same 80%
ceiling to macOS. Rewriting that ceiling on AC would bypass Clot’s
unplugged, user-confirmed review and could overwrite a later edit.

**Offline evidence, Mac16,12 / 26C62.** This review inspected files only.
It opened no PowerUI client and made no new observation of battery state.

- A targeted search of 7,812 public framework headers, Swift interfaces
  and library stubs in the macOS 27.3 SDK found no documented setting for a
  Mac battery restart threshold. The HID inhibit-charge usage describes a
  device control. `kIOPSCommandSetCurrentLimitKey` specifies UPS current
  in milliamps. Neither describes a configurable Mac battery percentage.
- The installed ActionKit metadata for `SetBatteryChargeLimitAction`
  lists `limit` and `setUntilTomorrow`. Neither parameter sets a second
  threshold. Clot does not invoke this action.
- The PowerUI image in the shared cache (UUID
  `51696A3D-7B26-3275-968C-1CA68D653E0B`) has 77 distinct method names
  for `PowerUISmartChargeClient` in `dyld_info -function_starts`.
  None identifies a separate resume threshold with a setter and readback.
  Strings such as `EngagedFloor` and `EngagedCeiling` and a getter named
  `lastUsedLeewayWithError:` establish no such contract.

**Interpreting the earlier 100%.** In this image, the manager method
`currentChargeLimit` selects 80 or 100 from a flag. `mclTargetSoC` reads
a different field, also used on one return path of `client:getMCLLimitWithHandler:`.
`getUISoCChargeLimit` reads a third field and falls back to 100 outside
80–100. These are internal implementation details. They do not establish
which paths ran in Phase 12.2. The two 100s cannot recover the saved
percentage, resolve the conflicting flags or prove a temporary override.
Clot continues to display only the enabled manual setting as **Saved**.

Revisit independent thresholds if an unprivileged interface can set and
read back both thresholds, respect independent edits and leave macOS in
control across sleep and process exit. Physical validation would require
separate approval and observations on both sides of each threshold.

### Phase 12.5: Controlled discharge

**Decision: no discharge command.** A lower saved limit can affect what
macOS does next. It gives Clot no verified control over when battery draw
starts or stops. The 0.11.7 picker and confirmation explain that battery
power may be used even while plugged in.

- The same SDK search for discharge commands and adapter switching found
  unrelated APIs for Matter vehicle charging, game controllers and memory
  allocation. The PowerUI image contains the string `DischargingToMCL`.
  A state name supplies no client request, cancellation or expiry guarantee.
- [batt’s macOS 27 notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md#L51-L68)
  report that macOS may draw battery power above a native limit. They
  describe adapter switching separately, including sleep with the lid closed.
  This is a third-party report. Clot has no physical observation of this
  behavior on 26C62. Clot does not switch the adapter, restart `powerd`,
  prevent sleep or use a privileged helper.
- A [synthetic regression](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/popover/connected_tests.blood)
  drops from 84% through 80% to 74% on external power. Negative current
  during that sequence yields unavailable battery flow. The drop causes
  no limit alert or runtime estimate. The first coherent unplugged sample
  can show battery draw and starts a new runtime baseline.

Any future control would need a separately identifiable request, verified
cancellation, a safe minimum level and a time limit enforced even if Clot
crashes or the Mac sleeps. It must respect thermal protection, disconnects
and manual changes. A delayed app timer cannot provide that recovery.
SMC diagnostics remain disabled.

## Phase 9: overview and preferences

The [new preview](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#phase-9-preview) has a separate bundle identifier and build directory. Its menu displays the observed battery level. The charge limit appears only in the panel, where Clot can ask macOS for a fresh setting. A stationary battery percentage does not establish that a limit is active.

The panel source is unchanged from Phase 8.6. After removing the different ad-hoc signatures from temporary copies, the Phase 9 and Phase 8.6 panel binaries matched byte for byte. The menu has no PowerUI client or setter. It adds read-only battery details, per-app display preferences and an explicit Service Management action. The real login registration and charging actions were excluded from Phase 9 verification. The last supervised charge change remains the [Phase 8.8 trial](#phase-88-live-95-picker-test).

## Phase 8.8: live 95% picker test

**Passed on 25 December 2026.** With the Mac unplugged, the user confirmed
80% → 95% → 80% in the Phase 8.6 preview. System Settings and a fresh
read-only PowerUI process agreed at each step. The limit was enabled
throughout the observations. The preview was closed after restoration.

The 80%, 85%, 90% and 95% settings have now been selected on this Mac.
Only 80% has a [physical cutoff observation](#phase-85-charging-stopped-at-80-on-ac).
The behavior of 100% remains unverified on hardware.


## Phase 8.7: live 90% picker test

**Passed on 25 December 2026.** On Mac16,12 running macOS 27.3 (26C62),
the user confirmed **80% → 90% → 80%** in the unchanged Phase 8.6 preview
while unplugged. The user reported both success messages. System Settings
and a separately built, hash-verified Phase 8.1 reader confirmed the values.

| Check | Battery → Charging | Fresh reader |
| --- | --- | --- |
| Before launching the preview | 80% | 80%, enabled |
| Preview open | 80% | 80%, enabled |
| After selecting 90% | 90% | 90%, enabled |
| Before restoring 80% | 90% | 90%, enabled |
| After restoring 80% | 80% | 80%, enabled |
| Final check with preview open | 80% | 80%, enabled |
| After quitting the preview | — | 80%, enabled |

The battery itself displayed 80% while the configured limit was 90%.
This trial verifies setting and restoring the limit. It leaves the physical
cutoff at 90% untested. Phase 8.8 subsequently covered the 95% choice. The earlier
[AC observation](#phase-85-charging-stopped-at-80-on-ac) covered 80% only.
Further live changes require separate approval.


## Phase 8.6: five-limit preview

**Verified with simulated charging on 25 December 2026.** The
[opt-in preview](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#charge-limit-preview-phase-86) now offers
**80%, 85%, 90%, 95% and 100%**. The regular app and CLI remain read-only.
The new bundle is `build/Phase-8.6/Clot.app` (`local.clot.menubar.preview86`).
It is ad-hoc signed for local use and contains a real PowerUI setter.

The panel checks for an enabled limit in the exact ordered list above and
preselects the current value. Choosing **Review** with a different value
triggers a fresh read. If the baseline still matches, the confirmation names
both values. **Cancel** is the default at both steps. Both share a one-minute
deadline. The panel checks the limit again before writing and rechecks the
parent, power, deadline and known competing processes. It sends at most one
request and uses a new client to verify the result. As in Phase 8.3, checks
cannot prevent a concurrent edit between the final read and the write.

**100% needs particular care.** It appears in the observed choices. Its
effect on the enabled flag has not been established on this Mac. The preview
reports success only for an enabled, exact readback with no errors. If macOS
reports disabled, zero or a different limit, check the setting in System
Settings → Battery → Charging. Clot never retries. If the limit is disabled,
use Settings to restore an enabled limit before using the preview again.

### Verification

- 23 CLI, 32 menu and 28 panel tests passed in dev, release, AddressSanitizer
  and UndefinedBehaviorSanitizer builds. Three extra review tests checked
  readback bytes, stale baselines and changes to individual offered values.
- An isolated native test bundle used a simulated power source and in-memory
  Objective-C class. It checked the menu launch, the five segment labels,
  layout, accessibility label, preselection, default button and exact
  confirmation title. All 20 distinct changes and five unchanged choices
  passed. Each distinct change made one simulated request; unchanged choices
  made none.
- Eighteen more scenarios checked cancellation, stale settings, expiry,
  invalid signatures and choices, conflicting processes, AC reconnection
  and failed or uncertain results. A separate duplicate-selection check
  launched one panel. The test driver selected segments programmatically.
- A first run exposed a non-nullable binding for AppKit's optional target.
  Declaring it optional and passing `None` resolved the trap. A sandbox
  warning appeared for the temporary test bundle; a repeat with the same
  binaries in the project build folder completed without that warning.
- Two independent builds produced identical bundle contents. Signatures,
  standard imports and earlier binaries were verified.

Phase 8.6 itself used simulated data only. Phase 8.7 subsequently tested
the packaged picker on hardware, including a return from 90% to 80%.


## Phase 8.5: charging stopped at 80% on AC

**Observed on 25 December 2026.** With Clot Preview closed, the M4 MacBook
Air (Mac16,12, macOS 27.3 build 26C62) charged from 73% and stopped at
a displayed 80% while still plugged in. The separate Phase 8.1 reader
reported an enabled 80% limit before and after. No settings changed.

| Local time (EET) | Battery | Power | Reported state |
| --- | --- | --- | --- |
| 09:35:55 | 74% | Battery | Discharging |
| 09:37:02 | 73% | AC | Not charging |
| 09:38:13 | 73% | AC | Charging |
| 09:51:17 | 79% | AC | Charging |
| 09:52:58 | 80% | AC | Charging |
| 09:53:58 | 80% | AC | Not charging |
| 09:54:59 | 80% | AC | Not charging |

Across 55 observations over 17 minutes 57 seconds, the corrected Phase 4.1
CLI agreed with `pmset -g batt` immediately before and after each sample.
The longest gap was 21 seconds. Three readings at 80% still showed charging.
The next four showed no charging over 61 seconds. No reading exceeded 80%.
An earlier, separate check showed six non-charging readings at 80% on AC
over 63 seconds.

**Interpretation.** The observed stop is consistent with macOS enforcing the
previously selected limit while Clot was closed. The two tools report macOS
power state; they do not measure current or identify the sole cause of the
stop. A displayed percentage alone cannot establish that charging stopped.
The timestamps are sampling times. This single run does not establish an
exact cutoff on every cycle, a restart threshold, or behavior at 85%.

The offline classifier rejected the trace ending with “charging” at 80%
and accepted the full trace. All 23 checks passed in development, release,
AddressSanitizer and UndefinedBehaviorSanitizer modes. The classifier stays
outside the app. The preview still requires battery power for setting changes.


## Phase 8.4: live menu test

**Passed on 25 December 2026.** With the Mac unplugged, the user selected
**Charge Limit…** in Clot Preview and confirmed 80% → 85%, then 85% → 80%.
The signed Phase 8.3 bundle was unchanged. The user reported both success
messages. System Settings and an independent copy of the Phase 8.1 reader
verified the results on Mac16,12 running macOS 27.3 (26C62).

| Observation | System Settings | Fresh reader |
| --- | --- | --- |
| Before launch | 80% | 80%, enabled |
| Preview open | 80% | 80%, enabled |
| After raising the limit | 85% | 85%, enabled |
| Before restoration | 85% | 85%, enabled |
| After restoration | 80% | 80%, enabled |
| Final check with preview open | 80% | 80%, enabled |
| After quitting the preview | — | 80%, enabled |

Each reading came from a separate process. The battery itself still showed
80% while the configured limit was 85%. No Shortcut, privileged helper, SMC
request or administrator access was needed.

This verifies the two menu actions and persistence of the restored setting
after quit. Phase 8.5 covers one subsequent charge cycle. Other limits,
disabled settings, interruption recovery and future macOS builds remain open.
Any further live change requires fresh approval.


## Phase 8.3: Charge Limit preview

**Built and tested with simulated charging on 24 December 2026.** The separate
Phase 8.3 preview build adds
**Charge Limit…** above Refresh. The regular app and command-line tool remain
read-only. Phase 8.3 exercised the integrated preview with a simulated service.
The earlier Phase 8.2 hardware test used separate diagnostics.

### What happens after a click

1. The menu launches one unprivileged `ClotLimit` process inside the app.
   Startup, menu opening, Refresh and battery events do not launch it. The
   monitor stays responsive during the panel's private API calls.
2. The panel checks the parent and sibling executable paths, non-root user,
   Mac16,12, build 26C62, battery power and known competing process names.
   It requires exact Objective-C signatures, support for manual limits,
   the five previously observed choices, and an enabled 80% or 85% limit.
3. The panel shows both values and makes **Cancel** the default. Only the
   button naming the new limit authorizes a change. After confirmation the
   panel checks the session again, reads the current limit with a new client
   and refuses a stale choice. It rechecks the parent, power, competing apps
   and one-minute deadline before the single write.
4. Clot reports success only after a positive response, no error and matching
   readback from another client. There is no retry, automatic restoration or
   fallback. The read and change operations each have an eight-second alarm.
   After an abnormal exit, the next menu opening warns the user to check
   System Settings. A write may already have taken effect.

### Verification and limits

The 23 CLI, 32 menu and 21 panel tests passed in development, release,
AddressSanitizer and UndefinedBehaviorSanitizer builds. Both app variants
passed signing checks. Only the preview's child contains the PowerUI client.

An instrumented copy ran the native menu, process launch and AppKit alerts
with a simulated power source and an in-memory Objective-C test class.
Fifteen scenarios covered both directions, cancellation, duplicate clicks,
AC, controller and host checks, stale settings, expiry, unexpected signatures
and options, disabled limits, setter failures and mismatched readback.
A separate abnormal-exit test verified the warning and dismissal without
relaunch. The test invoked buttons programmatically and omitted foreground
activation. It did not exercise physical keyboard input or charging.

Process names can be inaccessible or truncated. A competing edit can still
occur between the last check and the write. Quitting the menu does not kill
an in-flight request; a pending dialog can remain visible and will check its
parent before acting. A deliberate limit persists in macOS. For an uncertain
outcome, inspect **System Settings → Battery → Charging ⓘ** before making any
further change. Each further live test needs fresh consent.

## Phase 8.2: direct change and restoration

**Passed on 24 December 2026.** Two disposable Blood programs used Apple's private PowerUI service on the M4 MacBook Air (Mac16,12, macOS 27.3 build 26C62). With the Mac unplugged and the user supervising, the first changed the configured limit from 80% to 85%. The second restored 80%. Neither required Shortcuts, administrator access, an installed helper or an SMC call. The standard Clot app and CLI remain read-only.

| Check | Fresh Phase 8.1 reader | System Settings → Battery → Charging |
| --- | --- | --- |
| Before trial | 80%, enabled | 80% |
| After first process exited | 85%, enabled | 85% |
| Before restoration | 85%, enabled | 85% |
| After restore process exited | 80%, enabled | 80% |
| Final recheck | 80%, enabled | 80% |

The battery itself was at 80% and discharging during both changes. The two 85% observations distinguish the configured limit from the battery level. All five reads used separate processes and the same verified reader binary. Both writers exited successfully and the temporary executables were removed.

The default diagnostic refused to run. Each one-use build allowed just one direction, checked the starting limit, enabled state, available levels and method signatures, and issued at most one request. The external test required battery power and checked for other known controllers. A process list cannot exclude every competing change. Twenty offline tests passed in each of four builds (development, release, ASan, UBSan), including all 65,536 pairs of step and starting byte.

**Limits of the result:** This verifies a setting change and a supervised restoration. It leaves charging behavior on AC, other limits, the disabled state, concurrent edits, crash recovery and future OS versions untested. No production release decision follows from this trial.

## Phase 8.1: direct read on the M4 Air

**Passed on 24 December 2026.** A separate Blood 0.0.22 diagnostic read the configured charging limit directly from Apple's private PowerUI framework on Mac16,12, macOS 27.3 (26C62). It ran as the logged-in user. There was no administrator prompt, helper installation, SMC request, Shortcut or change to the limit. The standard menu app and CLI remained unchanged during this test.

| Observation | First launch | Fresh process |
| --- | --- | --- |
| Manual limits supported | Yes | Yes |
| Enabled flag | True | True |
| Configured limit | 80% | 80% |
| Choices returned | 80, 85, 90, 95, 100% | 80, 85, 90, 95, 100% |
| Exit status | 0 | 0 |

The two processes returned identical output. System Settings → Battery → Charging said “Your Mac will charge to 80% limit” before, between and after the launches. The choices matched the Shortcuts editor list recorded in Phase 7.2. The diagnostic read the setting and enabled flag independently of the battery's current charge.

The disposable reader checked Objective-C method signatures before issuing requests. It contained no setter. The review tightened error handling so an invalid result stops the check, then verified the compiled calls, imported symbols and signing status. Nine offline tests passed in development, release, AddressSanitizer and UndefinedBehaviorSanitizer builds. Both live processes exited within the eight-second limit.

Phase 8.1 covered read access only. Apple provides no public compatibility guarantee for this interface. The previous [80% → 85% → 80% experiment](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/independent-charge-control.md) used Shortcuts. Its results apply only to that path.

## Phase 7.3: source review

**24 December 2026 · Decision: evaluate a standard charge limit without Shortcuts. Keep the shipping code read-only.** Two projects report that a regular user process can talk to Apple's private PowerUI service. The strongest evidence comes from the same M4 Air model on an earlier OS build. A public SDK interface for this task remains unconfirmed.

Phase 7.3 used static evidence only. We checked the local model identifier, OS version, SDK and existing test records. No private framework was loaded, no third-party code ran, and no charging or permission changes were made.

## Evidence for a native limit

The local model identifier is `Mac16,12`, Apple's [13-inch M4 MacBook Air](https://support.apple.com/en-us/102869). [Battune's hardware log](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md#L44-L65) records a logged-in user reading 80, 85, 90, 95 and 100%, changing the setting and restoring it on that model. Its test used **macOS 27.0.1 (26A434)**. This Mac runs on **27.3 (26C62)**. The maintainers explicitly leave full-cycle AC enforcement and sleep behavior open.

The [native bridge](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/shared/NativeCharge/NativeCharge.m#L5-L43) loads Apple's private PowerUI framework and checks the expected method signatures. Its [read path](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/shared/NativeCharge/NativeCharge.m#L60-L83) asks for available choices, the limit and the enabled flag separately. [BatteryPlus's M3 Air measurements](https://github.com/ThreeFreeTrees/BatteryPlus-mac/blob/31075892e9098eea36e4e2b97a0be5d07a77a32b/spikes/004-charge-limit/README.md#L113-L132) also describe an ordinary process changing the limit and reading it back. These results are maintainer reports. The earlier [Clot trial](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/independent-charge-control.md) only exercised Apple's Shortcuts actions.

**Recovery caveat.** Battune [saves the original state before a change](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/app/Battune/Services/NativeChargeClient.swift#L75-L123). On reset it checks the current value against its expected value, but its error path can restore without that check. Consider a user choosing 90% after a request for 85% times out. A blind rollback to 80% could erase that edit. Clot should suspend further changes until a fresh read and user review resolve any uncertainty. Even an exact percentage match cannot establish who last edited it. Treat disabled and 100% separately until the mapping is verified on this OS build.

## How other apps handle wider control

| Project | Control method | What matters for Clot |
| --- | --- | --- |
| [batt](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/README.md#L189-L195) | A daemon selects an available control method. Its [macOS 27 mode](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md#L47-L64) uses private Apple services, with separate options for switching adapter power. | A [pending registration](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.go#L18-L32) can differ from the requested setting. [Graceful shutdown and a crash](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/faq.md#L163-L165) can leave different results. |
| [Battery v2 beta 2](https://github.com/actuallymentor/battery/blob/80b169f4451eaeb9316f934b3cc6840d7cb43111/README.md#L41-L57) | An administrator-approved helper chooses among [SMC controls](https://github.com/actuallymentor/battery/blob/80b169f4451eaeb9316f934b3cc6840d7cb43111/macos/Sources/BatteryCore/SMCPlan.swift#L21-L50) based on hardware capabilities. | [Maintainer notes](https://github.com/actuallymentor/battery/blob/80b169f4451eaeb9316f934b3cc6840d7cb43111/PROGRESS.md#L8-L36) put testing on macOS 26.1, explicitly exclude the native macOS 27 backend and report that charging can stay off if the helper dies. |
| [Ampere](https://github.com/az-code-lab/ampere/blob/8a9c542a9a2bc079e990d40b56f6978bb4714eeb/README.md#L57-L64) | A privileged helper changes undocumented preferences. It [saves the prior settings](https://github.com/az-code-lab/ampere/blob/8a9c542a9a2bc079e990d40b56f6978bb4714eeb/Sources/SMCWriter/main.swift#L374-L384) and uses a private client when releasing the limit. | The authors observed that clearing one preference could leave the limit active. They maintain separate [crash recovery](https://github.com/az-code-lab/ampere/blob/8a9c542a9a2bc079e990d40b56f6978bb4714eeb/README.md#L415-L421). |

The [earlier Clot diagnostic](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/smc/README.md) found no usable metadata for six candidate keys on this Mac. Those results neither establish the behavior of every key nor justify escalation. Adapter switching interrupts wall power and can draw from the battery even while plugged in. It is outside Clot's current scope.

## What the commercial comparison establishes

[AlDente's FAQ](https://apphousekitchen.com/faq/) says it sets the system limit on Apple silicon with macOS 26.4 and later, starting in AlDente 1.39. It offers a separate option for lower targets. The [1.40 release notes](https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.40) acknowledge macOS calibration can continue to full. These sources describe behavior without identifying the API AlDente uses. A helper's presence cannot settle that question.

One project explicitly names our OS build, [Pizza 0.9.38](https://github.com/brewbrown/Pizza-macOS/blob/7dd3563518a8e65fb670a91b83c4a6bc7c8cfbb1/README.md#L39-L46). Its [warning](https://github.com/brewbrown/Pizza-macOS/blob/7dd3563518a8e65fb670a91b83c4a6bc7c8cfbb1/README.md#L14-L19) says hardware control and recovery remain unverified. A build number in a compatibility check alone is weak evidence.

## Support and distribution

On this machine the PowerUI bundle is under `/System/Library/PrivateFrameworks`. A targeted search of 10,536 headers, Swift interfaces and library stubs in the macOS 27.3 SDK found no documented client for this setting. Generic HID identifiers and IOKit shipping-charge symbols provide no documented contract for a Mac's user-selected limit. [IOPowerSources](https://developer.apple.com/documentation/iokit/iopowersources_h) remains Clot's monitor. [Registering a helper](https://developer.apple.com/documentation/servicemanagement/smappservice) changes how a process launches; it supplies no battery control API.

A build that calls PowerUI would conflict with [App Review Guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements). Apple describes [direct distribution](https://developer.apple.com/macos/distribution/) separately. [Notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) checks software for security and signing issues. It cannot guarantee future PowerUI availability. Review the [applicable developer terms](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) before deciding how to ship.

## Next step

Start with a **user-selected macOS charge limit**. The person chooses an offered value once; macOS enforces it. This avoids a background loop continually reapplying settings. [Apple documents](https://support.apple.com/en-us/102338) a tolerance around the target and occasional calibration to full charge. Keep the simulated 75/80 policy disconnected: a system ceiling offers no independent lower threshold, immediate hold, forced discharge or custom thermal cutoff.

Any further direct write test requires separate approval. It should first confirm a single controller, the prior setting, a way to recover manually and a fresh independent read after each change. An unexpected prompt, timeout, conflicting edit or ambiguous result must stop the test. Never overwrite a newer choice or silently switch to a different control method.

The [menu app](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md) handles callbacks on the main thread. Isolate any compatibility check in a disposable, unprivileged process with a time limit. If the service is unavailable, the monitor must continue to work. Keep any future persistent user choice separate from a temporary test: automatically reverting a deliberate setting on quit would defeat the user's intent.
