# Plugged-in charge-limit changes — Phase 13 investigation

> **29 December update:** The preview adds one [guarded AC review](charge-management.md#check-80--85-on-ac) for 80% → 85%. The trials below used separate builds. Other direct edits still require battery power.
>
> **28 December update:** The popover now offers **Open Battery Settings…**
> on AC after a successful limit read. Following an unconfirmed or abnormal
> review exit, it offers [manual verification](charge-management.md#if-a-change-is-unconfirmed)
> on either power source. The running process skips further limit reads and
> reviews. Only quitting clears the block. The Phase 13 descriptions of
> the UI and exit handling below refer to the earlier implementation.
>
> **27 December update:** [Phase 33](charge-management.md#checking-a-registration)
> confirmed that this host reports two manual registrations at 80% on AC.
> Direct changes from Clot still require battery power.

## Phase 41: one supervised raise on AC

On 28 December 2026 an isolated preview based on `b969565` completed one
user-confirmed change on the host described below. The **saved limit and
manual registrations changed**. The first trial ended before a rise was
observed. See the [follow-up](#phase-41-follow-up-charging-toward-85).

| Step | Observations |
| --- | --- |
| Before | On AC at 80%, charging stopped. Battery Settings, the saved-limit reader and two manual registrations agreed on 80%. |
| Raise | The owner confirmed 80% → 85% once and reported the success notice. A fresh `--saved-only` process returned 85% from two clients. Both manual registrations and Battery Settings showed 85%. |
| Observation | The battery still showed 80% on AC at the last sample. The five-minute window started at launch. Only a short interval remained after confirmation. |
| Recovery | With the trial closed and the Mac unplugged, the reader still showed 85%. The owner restored 80% in Battery Settings. The reader confirmed 80% before and after reconnection. |
| Reconnected | Both manual registrations and Battery Settings showed 80%. macOS initially reported charging at 80%, then reported AC power with charging stopped at 80%. |

The observation did not establish a rise toward 85%, an 85% cutoff or the
absence of a temporary override. It did not test lowering a limit on AC.
The standard monitor stays read-only. The regular preview still requires
battery power for direct changes. Any further trial requires fresh approval.

## Phase 41 follow-up: charging toward 85%

A separate supervised trial on 28 December used an isolated preview based
on `08ecb0a`. The Mac started on AC at 80% with charging stopped. Battery
Settings, two saved-limit reads and both manual registrations showed 80%.
After one user-confirmed raise, the owner reported the success notice.
Battery Settings, both reads from a new process and both registrations
agreed on 85%. The battery was already charging at 81% during that check.

The public power-source observer recorded 31 samples on AC, at most 16
seconds apart. It first saw charging at 80%, then every integer percentage
through 85%. The first charging sample and the first 85% sample were
6 minutes 16 seconds apart. That interval describes this run only.

The first 85% sample still reported **charging**. The trial app closed
at that point. A separate read-only observer saw charging at 85% through
51 seconds after that first sample, then **not charging** at 71 and 91
seconds. A final public check at 112 seconds also showed 85% on AC with
charging stopped. No higher percentage appeared in the samples. The saved
limit was left at 85%.

These observations show why a battery percentage alone cannot establish
a cutoff. The samples bracket the reported change in charging state.
They cannot establish the exact cutoff time or prove how macOS will act
on a different adapter, after sleep or under a temporary override. Direct
edits in the regular preview still require battery power.

## Power changes during confirmation

Stay unplugged until the review ends. If you connect power and then
disconnect it while the confirmation is open, the next snapshot may again
show battery power. The preview now also checks for a reported change to
the active power source during the review. If a change is reported, or
the helper cannot check, the review stops without sending the change.
A dialog may stay open until you respond. Cancel it if power changes.

The helper registers for Apple's `kIOPSNotifyPowerSource` before its first
battery check. It requires the initial indication from `notify_check`, then
a clear result at each consent check, including after the last saved-limit
read. It cancels the registration on return. The separate `--read` path
does not register. No background watcher runs.

This additional check can veto an otherwise valid request. macOS can group
events or report a false positive. A quiet token cannot establish continuous
battery power. A transition before registration or after the last check can
still go undetected. Clot retains the independent battery checks, the
original one-minute deadline and fresh saved-limit readback.

See the macOS SDK's `IOPowerSources.h` (`kIOPSNotifyPowerSource`) and
`notify.h` (`notify_register_check`, `notify_check`, `notify_cancel`).
The [offline fixture](../menubar/experimental/panel/fixtures/review/test.sh)
uses synthetic notifications and a local fake client. Physical delivery
during a real confirmation remains unverified.

## Original Phase 13 investigation

**Status · 25 December 2026.** This note covers the Phase 13 item "Investigate whether confirmed charge-limit changes can be made safely while plugged in. Keep the current unplugged requirement until verified." ([roadmap.md:48](roadmap.md#L48)). **Decision: not verified; keep the unplugged requirement.**

**Method.** Desk and code investigation only. **No live read, write, PowerUI client, SMC request, root command, app launch, build or test run was performed for this note.** This investigation added only this note; other docs now link to it from the roadmap, research notes and compatibility/security review. Evidence is the existing Clot source, tests and trial records, plus public documentation and third-party project reports. Third-party reports are labelled and are not verified on this Mac. The only host accepted by the preview is Mac16,12 on macOS 27.3 (26C62) ([safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152)).

## Summary and recommendation

- **Reads on AC already happen in normal use.** Opening or refreshing the popover launches `ClotLimit --read` regardless of power source, and the read path has no AC check ([surface.blood:251-267](../menubar/popover/surface.blood#L251-L267), [request.blood:52-62](../menubar/experimental/panel/request.blood#L52-L62)). A plugged-in popover reads and displays the saved limit; it only disables selection and review.
- **Writes on AC are refused at two layers.** The popover requires `external_power == .Disconnected` before Review ([surface.blood:129-133](../menubar/popover/surface.blood#L129-L133)); the child independently requires a single present, noncharging internal battery and matching `Battery Power` reports at entry and in every consent recheck, including immediately before the single setter call ([main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19), [main.blood:44-61](../menubar/experimental/panel/main.blood#L44-L61), [power.blood](../menubar/experimental/panel/power.blood), [powerui.blood:276-297](../menubar/experimental/panel/powerui.blood#L276-L297)). No production or preview code path deliberately allows a plugged-in write.
- **The refusal is Clot policy, not a demonstrated API limitation.** No Clot trial has attempted a write on AC. The private setter's behavior on AC is untested. The unplugged guard rests on supervision and on the scope of what has been verified, not on evidence that PowerUI rejects AC calls.
- **What makes a plugged-in write uncertain is separate from what is proven.** The proven facts are the private undocumented interface, macOS's documented charging pauses/resume/calibration-to-100% behavior, persistence after quit, and the read-only PowerUI field disagreements observed in Phases 12.1 and 12.2 (Phase 12.1 reports 80% on AC with no active charging). Battery draw above a lower target on AC and delayed target registration while charging are third-party reports and Clot cautions, not observations on this Mac. The 100% setting is simulated only.
- **Recommendation: No — do not enable plugged-in charge-limit changes now.** Keep the unplugged requirement. Mark the investigation complete with **not verified; unplugged guard remains**. The roadmap checkbox is not changed by this note; the owner or a separate docs change should apply that status.
- **If the owner ever wants live evidence**, Section 6 gives a conditional supervised trial protocol. It needs fresh explicit approval, an isolated trial build that relaxes only the AC gate, a bounded reversible case, readback, observation, unplugged restoration and stop conditions. Production code changes would be a separate later decision (Section 6.8).

## 1. Current guard and behavior

### 1.1 Normal read path on AC

On open or Refresh, `surface_open` dispatches `EV_MANUAL_REFRESH`, records `opened`, sets `current = 1` (loading) and `choice = 0`, and launches `ClotLimit` with `["--read"]` ([surface.blood:224-267](../menubar/popover/surface.blood#L224-L267), [surface.blood:294-304](../menubar/popover/surface.blood#L294-L304)). The popover waits for a normal exit carrying an offered percentage; otherwise `current` becomes 0 and the picker is unavailable ([surface.blood:197-221](../menubar/popover/surface.blood#L197-L221), [selection.blood:52-63](../menubar/popover/selection.blood#L52-L63)). The parent stops waiting after ten seconds; the child bounds private calls with an eight-second alarm ([surface.blood:201-210](../menubar/popover/surface.blood#L201-L210), [main.blood:11-15](../menubar/experimental/panel/main.blood#L11-L15)).

In the child, `request_mode` classifies `[--read]` as `.Read` and calls `run_read_snapshot` ([request.blood:64-107](../menubar/experimental/panel/request.blood#L64-L107), [request_model.blood:34-39](../menubar/experimental/panel/request_model.blood#L34-L39)). `run_read_snapshot` checks only `launch_parent()` and `host_supported()`, then returns `read_exit_code(bounded_read())` ([request.blood:52-62](../menubar/experimental/panel/request.blood#L52-L62)). There is no dialog, activation, session check, power-source check or write on this path. `--read` returns the verified offered limit as the exit status, or 2 ([request_model.blood:95-102](../menubar/experimental/panel/request_model.blood#L95-L102)).

`read_limit` loads `PowerUISmartChargeClient`, creates a fresh client, checks the signatures of the read selectors and the setter, and reads `isMCLSupported`. Only a result of exactly 1 permits the remaining queries: `availableChargeLimitsWithError:`, `isMCLCurrentlyEnabled:` and `getMCLLimitWithError:` ([powerui.blood:82-119](../menubar/experimental/panel/powerui.blood#L82-L119), [powerui.blood:203-255](../menubar/experimental/panel/powerui.blood#L203-L255)). It accepts only support == 1, the exact ordered options 80–100, enabled == 1 with no error, limit error == 0, and an offered limit ([limits.blood:120-136](../menubar/experimental/panel/limits.blood#L120-L136)).

**Therefore `ClotLimit --read` on AC is already normal preview behavior.** Nothing in the read path consults power source. A plugged-in popover reads the configured limit and shows it as **Saved**; it just cannot select or review. No trial log in the repository specifically records a `ClotLimit --read` run on AC, but the code path is unconditional. The separate Phase 12.1 and 12.2 diagnostics did make read-only PowerUI calls on this Mac; Phase 12.1 explicitly reports macOS at 80% on AC with no active charging ([standalone:24-33](standalone-charge-control.md#L24-L33)). Those used additional getters, not `ClotLimit --read`. A terminal-launched `ClotLimit --read` is different: it fails `launch_parent()` and exits 2 by design, because its parent is not the sibling `Clot` executable ([request.blood:56-59](../menubar/experimental/panel/request.blood#L56-L59), [safety.blood:75-87](../menubar/experimental/panel/safety.blood#L75-L87), [safety.blood:154-178](../menubar/experimental/panel/safety.blood#L154-L178)).

### 1.2 Popover UI gating on AC

`surface_ready` requires a fresh reading, `external_power == .Disconnected`, a present percentage and `!blocked` ([surface.blood:99-102](../menubar/popover/surface.blood#L99-L102)). `ExternalPower.Unknown` is not ready. `blocked` is set when a previous review child exited abnormally and is cleared by a later normal exit ([surface.blood:242-250](../menubar/popover/surface.blood#L242-L250)).

`surface_hint` chooses the first matching line ([surface.blood:104-113](../menubar/popover/surface.blood#L104-L113)):

| Condition (first match) | Hint shown |
| --- | --- |
| `blocked` | `Check charge limit in System Settings` |
| `current == 1` (loading) | (empty) |
| current value not offered | `Couldn’t read charge limit · Try Refresh` |
| session expired | `Refresh to review a new limit` |
| reading stale | `Refresh to check battery status` |
| external power `Connected` | `Unplug to change your limit` |
| not `surface_ready` (for example `Unknown` or missing percentage) | `Power source unavailable` |
| otherwise | (empty) |

`pop_content` treats any non-empty hint as disabling both the picker and Review; Review is enabled only when the picker is enabled, the selection is valid and it differs from the current value ([content.blood:210-224](../menubar/popover/content.blood#L210-L224), [content.blood:262](../menubar/popover/content.blood#L262), [content.blood:284-293](../menubar/popover/content.blood#L284-L293)). While loading, the hint is empty but the picker is still disabled because `current == 1` is not an offered value. `surface_review` re-checks `allow_review(current, choice, opened, now, surface_ready(p))`, which requires ready, offered values, distinct values and a session younger than 60 seconds ([surface.blood:347-382](../menubar/popover/surface.blood#L347-L382), [selection.blood:65-71](../menubar/popover/selection.blood#L65-L71)).

On AC with a valid read, the popover shows **Unplug to change your limit**, disables the picker and Review, and launches no `--review` child. With unknown, missing or stale power state it disables the same controls with the corresponding hint. It never shows an alert for AC in the popover; the hint is the whole explanation.

### 1.3 Child process gating on AC

The child accepts only three invocation shapes: no arguments (the earlier picker flow), `[--read]`, and `[--review, baseline, target, opened]`; every other shape exits 2 before any UI or power read ([request.blood:3-10](../menubar/experimental/panel/request.blood#L3-L10), [request_model.blood:34-39](../menubar/experimental/panel/request_model.blood#L34-L39)). A review request requires canonical offered values, distinct baseline and target, and a nonzero canonical timestamp that is kept as the single deadline ([request_model.blood:77-93](../menubar/experimental/panel/request_model.blood#L77-L93)).

`run_panel` runs these checks in order ([main.blood:44-79](../menubar/experimental/panel/main.blood#L44-L79)):

1. `launch_parent()`: the parent must be the sibling `Clot` executable in the same `.app` bundle, with matching non-root real and effective UIDs ([safety.blood:75-87](../menubar/experimental/panel/safety.blood#L75-L87), [safety.blood:174-178](../menubar/experimental/panel/safety.blood#L174-L178), [safety.blood:211-214](../menubar/experimental/panel/safety.blood#L211-L214)). Failure exits 2 with no notice from the child.
2. `start_dialog()`: activates the accessory application for the notice or panel.
3. `host_supported()`: exact `hw.model == Mac16,12` and `kern.osversion == 26C62`. Failure shows **Charge control unavailable** and tells the user to use System Settings.
4. `session_safe(parent)`: parent still valid and no competing process name. Failure shows **Check for other battery apps** and asks the user to quit other charge managers and extra copies of Clot.
5. `on_battery()`: failure shows **Check your power source** with detail "Clot could not verify battery-only power. Disconnect the charger and any powered dock. If this continues, use System Settings → Battery → Charging." and returns 0.

`on_battery()` checks one fresh public IOPowerSources snapshot. Both the system provider and the battery’s own `Power Source State` must say `Battery Power`. There must be exactly one listed source, with `Type` equal to `InternalBattery`, `Is Present` true and `Is Charging` false. Missing values, wrong CoreFoundation types, additional sources and disagreements block the change ([power.blood](../menubar/experimental/panel/power.blood)). These fields describe power use. A physically connected adapter might supply no power, so disconnect it and any powered dock before review.

A `--review` child that cannot verify battery-only power exits before any PowerUI read or picker with the **Check your power source** notice. The legacy no-argument panel does the same. The popover launches `--review` only from `surface_review` ([surface.blood:347-382](../menubar/popover/surface.blood#L347-L382)); the earlier menu launches the no-argument child ([launcher.blood:124-163](../menubar/experimental/launcher.blood#L124-L163)).

### 1.4 Checks before confirmation and around the write

`review_change` and `change_limit` perform the following sequence ([main.blood:82-113](../menubar/experimental/panel/main.blood#L82-L113), [powerui.blood:276-333](../menubar/experimental/panel/powerui.blood#L276-L333)):

| Order | Check | Where | If it fails |
| ---: | --- | --- | --- |
| 1 | Parent, host, session, battery power | `run_panel` ([main.blood:44-61](../menubar/experimental/panel/main.blood#L44-L61)) | Notice above; no picker or confirmation |
| 2 | Valid distinct transition | `review_change` ([main.blood:83](../menubar/experimental/panel/main.blood#L83), [limits.blood:147-151](../menubar/experimental/panel/limits.blood#L147-L151)) | Returns 0, no notice |
| 3 | Consent 1: `session_safe && host_supported && on_battery && fresh_consent` | [main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19), [main.blood:84-87](../menubar/experimental/panel/main.blood#L84-L87) | `expired_notice`; no write |
| 4 | Fresh eight-second read and baseline guard | [main.blood:88-100](../menubar/experimental/panel/main.blood#L88-L100), [limits.blood:162-175](../menubar/experimental/panel/limits.blood#L162-L175) | **The limit changed** or **Limit unavailable** notice |
| 5 | Consent 2 | [main.blood:101-104](../menubar/experimental/panel/main.blood#L101-L104) | `expired_notice`; no write |
| 6 | Confirmation dialog; Cancel is default; only the exact second-button response "Set to N%" returns true | [main.blood:105](../menubar/experimental/panel/main.blood#L105), [dialog.blood:275-305](../menubar/experimental/panel/dialog.blood#L275-L305), [dialog.blood:431-447](../menubar/experimental/panel/dialog.blood#L431-L447) | Returns 0, no notice |
| 7 | Consent 3 | [main.blood:106-109](../menubar/experimental/panel/main.blood#L106-L109) | `expired_notice`; no write |
| 8 | Eight-second alarm; plan; new PowerUI client; fresh read; baseline guard | [main.blood:21-25](../menubar/experimental/panel/main.blood#L21-L25), [main.blood:110-112](../menubar/experimental/panel/main.blood#L110-L112), [powerui.blood:265-280](../menubar/experimental/panel/powerui.blood#L265-L280) | **Limit unchanged**, **The limit changed** or **Limit unavailable** notice |
| 9 | Consent 4, immediately before the setter | [powerui.blood:293](../menubar/experimental/panel/powerui.blood#L293) | Blocked as `Unavailable`; **Limit unavailable** notice |
| 10 | One `setMCLLimit:error:` call with the target | [powerui.blood:294-296](../menubar/experimental/panel/powerui.blood#L294-L296) | Result carried to readback |
| 11 | First client released; new client; fresh readback; success only for setter return 1, nil error and enabled exact target | [powerui.blood:299-316](../menubar/experimental/panel/powerui.blood#L299-L316), [limits.blood:177-196](../menubar/experimental/panel/limits.blood#L177-L196) | **Check your charge limit** notice (`Unconfirmed`) |
| 12 | Report the result | [main.blood:27-38](../menubar/experimental/panel/main.blood#L27-L38) | — |

`consent_still_valid` is `session_safe(parent) && host_supported() && on_battery() && fresh_consent(opened, now)` ([main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19)). `fresh_consent` requires a nonzero start, a nondecreasing monotonic clock and elapsed time under 60 seconds; the monotonic clock includes sleep ([choice.blood:32-34](../menubar/experimental/panel/choice.blood#L32-L34), [main.blood:72-73](../menubar/experimental/panel/main.blood#L72-L73)). `session_safe` revalidates the parent and re-enumerates processes for competing names ([safety.blood:174-178](../menubar/experimental/panel/safety.blood#L174-L178), [safety.blood:180-225](../menubar/experimental/panel/safety.blood#L180-L225)). Name matching is compact and case-folded; it includes Clot, ClotLimit, AlDente, batt, Battune, BatteryPlus, Ampere, BatFi, Battery Toolkit and others ([safety.blood:89-123](../menubar/experimental/panel/safety.blood#L89-L123)). Processes whose short names cannot be read are skipped; a pid list that fills the buffer or an overlong name fails closed ([safety.blood:180-209](../menubar/experimental/panel/safety.blood#L180-L209)).

Every consent check calls `on_battery()` again through IOPowerSources. Each call checks both reports in a new snapshot. The guard is therefore layered: popover before launch, child at entry, before the baseline read, after the baseline read, after confirmation and after the final pre-write read.

### 1.5 What happens if the power source changes during the dialog

- **Plugged in before Review:** the popover disables the picker and Review and shows **Unplug to change your limit**. If a `--review` child starts anyway, `run_panel` shows **Check your power source** and exits. No confirmation appears.
- **Plugged in after the child's entry check but before confirmation appears** (during the earlier picker flow, or during the baseline read): consent 1 or 2 fails and `expired_notice` shows **Limit unchanged** with "The session expired or conditions changed. Check your power source and reopen Charge Limit." ([main.blood:40-42](../menubar/experimental/panel/main.blood#L40-L42)). No write.
- **Plugged in while the confirmation dialog is open:** the modal is not dismissed or updated. When the user chooses "Set to N%", consent 3 fails and the same **Limit unchanged** notice appears. Cancel returns silently with no write. `consent_still_valid` does not cancel an open dialog; it runs only after the dialog returns.
- **Plugged in after choosing Set but before the pre-write consent check:** `powerui_attempt_change` returns `.Blocked(Unavailable)` and `report_result` shows **Limit unavailable** with "Clot could not verify the current setting. No change was requested." No setter call is made ([powerui.blood:293](../menubar/experimental/panel/powerui.blood#L293), [main.blood:35](../menubar/experimental/panel/main.blood#L35)). This title differs from `expired_notice`, but no write occurs.
- **Plugged in after the final consent check returns true and before or during `msg_send4_byte`:** no further power check runs, so the setter can execute on AC. This is the same structural window as a concurrent edit between the final read and the write ([standalone:227-228](standalone-charge-control.md#L227-L228), [standalone:371-373](standalone-charge-control.md#L371-L373)). It is a residual race, not an observed event.
- **After the setter:** readback has no power-source check. It classifies only from the setter return and error plus the fresh enabled exact readback ([powerui.blood:299-316](../menubar/experimental/panel/powerui.blood#L299-L316)). A power change during readback matters only through what the reader returns.
- **Unplugging during an AC notice or expired notice:** there is no automatic retry. The user reopens Charge Limit, which starts a fresh read and session.

### 1.6 Notices

All notice titles and details come from `report_result`, `expired_notice` and the `run_panel` checks ([main.blood:27-42](../menubar/experimental/panel/main.blood#L27-L42), [main.blood:50-71](../menubar/experimental/panel/main.blood#L50-L71)):

| Result | Title | Detail |
| --- | --- | --- |
| `Changed` | `Charge limit set to N%` | `Clot verified the new limit. You can change it in System Settings → Battery → Charging.` |
| `Unchanged` | `Limit unchanged` | `The selected limit is already in effect.` |
| `Conflict` | `The limit changed` | `Clot left the newer setting alone. Reopen Charge Limit to review it.` |
| `Unavailable` | `Limit unavailable` | `Clot could not verify the current setting. No change was requested.` |
| `Unconfirmed` | `Check your charge limit` | `The change may have taken effect. Check System Settings → Battery → Charging before trying again.` |
| Expired or conditions changed | `Limit unchanged` | `The session expired or conditions changed. Check your power source and reopen Charge Limit.` |
| Battery-only power unverified at entry | `Check your power source` | `Clot could not verify battery-only power. Disconnect the charger and any powered dock. If this continues, use System Settings → Battery → Charging.` |
| Host not supported | `Charge control unavailable` | `This preview was tested on an M4 MacBook Air running macOS 27.3 (26C62). Use System Settings → Battery → Charging on this Mac.` |
| Competing app | `Check for other battery apps` | `Quit any other charge managers and extra copies of Clot before changing the limit.` |
| No readable enabled limit (no-argument picker flow) | `Charge limit unavailable` | `Clot needs an enabled limit and the five expected choices. Check System Settings → Battery → Charging.` |

### 1.7 Is any plugged-in write allowed today?

No production or preview path deliberately allows one. The popover requires `surface_ready` and `allow_review(..., ready)`; the child requires `on_battery` at entry and in all four consent checks. Only the preview and experimental builds install `ClotLimit` with the PowerUI setter; the standard app and CLI remain read-only ([build.sh:75-95](../menubar/build.sh#L75-L95), [build.sh:177-187](../menubar/build.sh#L177-L187), [build.sh:261-285](../menubar/build.sh#L261-L285), [charging-architecture.md:3-6](charging-architecture.md#L3-L6), [charging-architecture.md:468-473](charging-architecture.md#L468-L473)).

A setter could still run while a charger is attached only through: (a) the race window in Section 1.5; (b) the OS reporting `Battery Power` although a charger is physically attached, for example after another tool cuts adapter power, or through a misreport; or (c) a modified or trial build. The first two are fail-open edges of a policy guard, not verified behavior, and neither has been observed in a Clot trial.

The guard's own comment says "Only the supervised, unplugged configuration is supported in this build" ([power.blood:3](../menubar/experimental/panel/power.blood#L3)). The trial record says "The preview still requires battery power for setting changes" ([standalone:297](standalone-charge-control.md#L297)). Neither the code nor the docs claim that PowerUI refuses writes on AC. **The unplugged requirement is a Clot safety policy, not a demonstrated technical limitation of the private API.** Whether `setMCLLimit:error:` would accept, apply or defer a change on AC is untested.

### 1.8 What tests enforce

- [limits_tests.blood:106-154](../menubar/experimental/panel/limits_tests.blood#L106-L154), [limits_tests.blood:187-211](../menubar/experimental/panel/limits_tests.blood#L187-L211), [limits_tests.blood:256-315](../menubar/experimental/panel/limits_tests.blood#L256-L315), [limits_tests.blood:336-376](../menubar/experimental/panel/limits_tests.blood#L336-L376), [limits_tests.blood:378-402](../menubar/experimental/panel/limits_tests.blood#L378-L402) and [limits_tests.blood:435-472](../menubar/experimental/panel/limits_tests.blood#L435-L472) cover the pure read guard, change plan, baseline guard, invalid and offered pair classification, and readback verification across the full byte domains. 100% is confirmed only when enabled and exact. Setter failure, a disabled flag, errors, wrong options or flag drift produce `Unconfirmed`.
- [request_tests.blood:15-39](../menubar/experimental/panel/request_tests.blood#L15-L39), [request_tests.blood:41-111](../menubar/experimental/panel/request_tests.blood#L41-L111), [request_tests.blood:122-148](../menubar/experimental/panel/request_tests.blood#L122-L148), [request_tests.blood:180-192](../menubar/experimental/panel/request_tests.blood#L180-L192) and [request_tests.blood:209-228](../menubar/experimental/panel/request_tests.blood#L209-L228) cover request shapes, canonical arguments and choice parsing, all 20 review pairs, the single 60-second deadline and read exit codes.
- [safety_tests.blood:1-95](../menubar/experimental/panel/safety_tests.blood#L1-L95) covers UIDs, sibling paths, competing names and exact sysctl values. It does not test `on_battery`, `consent_still_valid`, `run_panel` or `review_change`; those depend on IOKit, AppKit and the clock.
- [selection_tests.blood:19-35](../menubar/popover/selection_tests.blood#L19-L35) covers `allow_review`, including rejection when the ready flag is false and the session boundary.
- [guide_tests.blood:60-78](../menubar/popover/guide_tests.blood#L60-L78) confirms the exact hint strings, including `Unplug to change your limit` and `Power source unavailable`, pass through unchanged. No test calls `surface_hint` or `surface_ready` directly. The architecture note records that `surface_hint` copy is compile-verified and reviewed, and that no offline harness stages it ([charging-architecture.md:388-389](charging-architecture.md#L388-L389)).
- Earlier verification is documented, not present as a repository test: Phase 8.6 used an isolated native bundle with a simulated power source and 18 scenarios including AC reconnection ([standalone:239-251](standalone-charge-control.md#L239-L251)); Phase 8.3 included simulated AC and controller scenarios ([standalone:362-369](standalone-charge-control.md#L362-L369)).

The [offline power fixture](../menubar/experimental/panel/fixtures/unplugged/test.sh) calls production `on_battery()` with local IOPS fakes and real CoreFoundation values. It covers 24 scenarios in both build modes, including conflicting reports, missing and mistyped values, and extra sources. It does not exercise physical adapter transitions or the `surface_ready` UI path.

## 2. What could make plugged-in changes unsafe or uncertain

### 2.1 Evidence: observed or documented

| Topic | Evidence | Why it matters for a plugged-in write | Status |
| --- | --- | --- | --- |
| Private, undocumented interface | `ClotLimit` loads `/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI`, uses `PowerUISmartChargeClient` and checks seven selectors before any client call: `alloc`, `initWithClientName:`, `isMCLSupported`, `availableChargeLimitsWithError:`, `getMCLLimitWithError:`, `isMCLCurrentlyEnabled:` and `setMCLLimit:error:` ([powerui.blood:82-119](../menubar/experimental/panel/powerui.blood#L82-L119)). Apple gives no public compatibility guarantee ([standalone:412](standalone-charge-control.md#L412), [standalone:446-448](standalone-charge-control.md#L446-L448)). | A matching signature does not guarantee the same behavior on another OS build. A future build could accept calls and apply them differently without any ABI change. Host and build are pinned to Mac16,12 / 26C62 ([safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152)). | Fact |
| Read-only PowerUI fields can disagree on this host | Phase 12.1: macOS reported 80% on AC and no active charging. The reader exited with code 14, used for either a UI/current-limit mismatch or an override-flag mismatch; the check did not record which. Extra getters returned individually valid fields ([standalone:24-46](standalone-charge-control.md#L24-L46)). Phase 12.2: the two limit fields agreed at 100, but the two `chargingOverrideAllowed` flags disagreed (0 and 1); the check stopped before the final configuration read and left the saved percentage, effective target and override eligibility undetermined ([standalone:48-65](standalone-charge-control.md#L48-L65)). The revised standalone reader returns 16, 17 or 18 on such disagreements and emits no snapshot ([reader.m:100-132](../menubar/experimental/charge-status/reader.m#L100-L132)). | These show that similarly named PowerUI values can disagree on this Mac. Clot reads only `getMCLLimitWithError:` and `isMCLCurrentlyEnabled:` (plus support and options). Whether that four-call read stays coherent on AC across hold, charging, override and calibration states is not established. A write's readback could differ from the enforced target or report 100 during an override. | Fact observed on this host; consequence for Clot's four-call read is unverified |
| PowerUI has several internal limit fields | Offline analysis of the PowerUI image: the manager method `currentChargeLimit` selects 80 or 100 from a flag; `mclTargetSoC` reads a different field, also used on one return path of `client:getMCLLimitWithHandler:`; `getUISoCChargeLimit` reads a third field and falls back to 100 outside 80–100. These are internal details and do not establish which paths ran in Phase 12.2 ([standalone:128-135](standalone-charge-control.md#L128-L135)). | Explains why one field cannot be assumed to equal the active target. The two 100s from Phase 12.2 cannot recover the saved percentage or prove a temporary override. | Fact about the image; runtime semantics unverified |
| Apple's documented behavior while connected | Apple says the Mac charges to within a few percentage points of the limit, stops and shows "Charged to [%] Limit"; charging resumes if the level drops more than 5% while connected; macOS occasionally charges to 100% to maintain accurate battery estimates; "Charge to Full Now" is a separate menu action ([Apple Support 102338](https://support.apple.com/en-us/102338), accessed 25 December 2026). | A write cannot guarantee that the battery stays at or below the target. Charging may pause, resume, calibrate to 100% or accept a one-time full charge independently of Clot. Raising a limit on AC may start charging; a lower target may be temporarily overridden. | Fact (Apple documentation) |
| Battery draw above a lower target on AC | Clot's Phase 12.5 decision says a lower saved limit can affect what macOS does next and gives Clot no verified control over when battery draw starts or stops ([standalone:142-169](standalone-charge-control.md#L142-L169)). The confirmation copy already warns "If your battery is above N%, macOS may use battery power even while plugged in" ([dialog.blood:323-332](../menubar/experimental/panel/dialog.blood#L323-L332)). The guide card explains resume and calibration ([guide.blood:6-7](../menubar/popover/guide.blood#L6-L7)), and the user guide adds that Clot cannot force or stop that discharge ([menubar/README.md:436-447](../menubar/README.md#L436-L447)). batt's macOS 27 notes report that macOS may drain the battery toward the target even while plugged in ([batt compatibility](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md), accessed 25 December 2026). | Lowering a limit below the current battery level on AC could make the battery fall while external power stays connected. Clot has no discharge command, cancellation or independent confirmation, and no physical observation of this on 26C62 ([standalone:153-158](standalone-charge-control.md#L153-L158)). | Apple documents resume; drain on AC is a third-party report and Clot caution, not observed here |
| Persistence and no automatic recovery | The dialog says macOS keeps the setting after quitting Clot ([dialog.blood:331](../menubar/experimental/panel/dialog.blood#L331)); persistence after quit was verified unplugged ([standalone:300-325](standalone-charge-control.md#L300-L325), [standalone:316](standalone-charge-control.md#L316), [standalone:189-210](standalone-charge-control.md#L189-L210), [standalone:177-186](standalone-charge-control.md#L177-L186)). The writer sends at most one request and never retries, restores or falls back ([powerui.blood:307-310](../menubar/experimental/panel/powerui.blood#L307-L310), [standalone:350-354](standalone-charge-control.md#L350-L354)). | An uncertain or interrupted AC change persists. Recovery is manual through System Settings. Clot will not undo it or retry it. | Fact |
| 100% is the least verified choice | The effect of 100% on the enabled flag has not been established on this Mac; it has only been tested in simulation ([standalone:184-186](standalone-charge-control.md#L184-L186), [standalone:230-235](standalone-charge-control.md#L230-L235), [CONTRIBUTING.md:65](../CONTRIBUTING.md#L65)). Success requires an enabled exact readback. If macOS reports disabled, zero or a different limit, the preview says to check System Settings and never retries ([standalone:230-235](standalone-charge-control.md#L230-L235), [menubar/README.md:681-684](../menubar/README.md#L681-L684)). If the reader returns no readable enabled limit, the preview cannot write at all, because both review paths require a readable baseline ([main.blood:65-71](../menubar/experimental/panel/main.blood#L65-L71), [main.blood:90-100](../menubar/experimental/panel/main.blood#L90-L100), [limits.blood:122-136](../menubar/experimental/panel/limits.blood#L122-L136)). Battune reports on Mac16,12 with macOS 27.0.1 that macOS normalizes 100% to a disabled native limit; batt's usage guide likewise says setting 100 releases the native limit ([Battune](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md), accessed 25 December 2026; [batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md), accessed 25 December 2026). | A 100% write on AC is the hardest case to interpret and recover: it may leave the limit disabled, make the preview unable to restore it, and require System Settings. A single limit read could not distinguish a 100% setting from a macOS full-charge override that makes PowerUI's configured-limit fields read 100%; the two extended limit fields read 100 in Phase 12.2, though that is not established for Clot's four-call read. Exclude 100% from early trials. | Fact for Clot; third-party for normalization; override effect on Clot's read is a hypothesis |
| Delayed target registration while charging | batt reports on macOS 27 native mode: while the battery is charging, macOS registers a new target only once the battery level changes or charging stops, usually within a few minutes; `batt limit` and `batt status` report a pending limit. On wall power, unless the battery is charging, the agent registers a reloaded target within milliseconds. After about five minutes on battery power macOS withdraws the limit and registers it again when power is connected. Either way the battery can take a minute or more to start or stop charging ([batt compatibility](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md), accessed 25 December 2026). batt's bridge comments say its limit check covers the target, feature switch and `powerd` registration, not physical charging current; it defines `ErrRegistrationPending` as "macOS has accepted the target but not applied it yet" ([batt powerui.go](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.go), accessed 25 December 2026). batt checks registrations by reading `/usr/bin/pmset -g battlimit` and parsing `chargeSocLimitSoc`, `chargeSocLimitReason` and `Terminated` fields ([batt registration.go](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/registration.go), accessed 25 December 2026). | Setter success plus an immediate readback may confirm a saved or loaded target while the enforced target changes later, or readback may lag. A `Changed` result on AC would not prove charging behavior changed. Clot has no pending state and does not recheck after reporting. | Third-party report, not verified on 26C62 |
| Competing controllers and concurrent edits | Process-name checks are best effort: the kernel truncates names, unreadable names are skipped, a same-named unrelated process is treated as competing, and an edit can still occur between the final check and the write ([safety.blood:3-9](../menubar/experimental/panel/safety.blood#L3-L9), [safety.blood:89-123](../menubar/experimental/panel/safety.blood#L89-L123), [safety.blood:180-209](../menubar/experimental/panel/safety.blood#L180-L209), [standalone:371-373](standalone-charge-control.md#L371-L373)). | Another manager, System Settings, a Shortcut or macOS calibration could change the limit or adapter state during or after an AC write. A competing manager that also switches wall power makes "plugged in" behavior non-stationary. | Fact for check limits; specific conflicts are hypotheses |
| Interrupted dialog or abnormal exit | Quitting the menu does not kill an in-flight request; a pending dialog can remain visible and checks its parent before acting. After an abnormal exit the next menu opening warns to check System Settings ([standalone:371-376](standalone-charge-control.md#L371-L376), [menubar/README.md:77-83](../menubar/README.md#L77-L83)). The popover blocks the picker with `Check charge limit in System Settings` after an abnormal review exit ([surface.blood:242-250](../menubar/popover/surface.blood#L242-L250)); the earlier menu shows a failure alert and requires dismissal before another attempt ([launcher.blood:141-145](../menubar/experimental/launcher.blood#L141-L145)). | A crash, timeout or interrupted dialog around an AC write could leave the setting changed and the preview blocked. There is no automatic retry or restore. | Fact |
| One model, one OS build | The child accepts only `Mac16,12` and `26C62` ([safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152)). All live Clot write trials were on that host and build. | Results would not transfer to other Macs or macOS builds. The roadmap keeps other models and OS versions open ([roadmap.md:248-286](roadmap.md#L248-L286)). | Fact |

### 2.2 Third-party reports and observations (unverified on this Mac and build)

- **batt** is a separate project with a root daemon; it uses root preference writes for exact sub-80 targets and, for its experimental no-drain option, a `powerd` restart, neither of which Clot uses. Its macOS 27 native-mode notes also say macOS may temporarily charge fully and that native mode keeps a single upper target during sleep; setting 100 releases the native limit ([batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md), accessed 25 December 2026). Its notes address macOS 27 generally and do not establish behavior on macOS 27.3 (26C62).
- **BatteryPlus spike 004** reports on an M3 Air with macOS 27.0 that a direct `setMCLLimit:error:` to 85 returned success, read back 85, and the battery level settled from 91% toward 86% under the new limit. The README does not state the power source for that set ([BatteryPlus spike](https://github.com/ThreeFreeTrees/BatteryPlus-mac/blob/31075892e9098eea36e4e2b97a0be5d07a77a32b/spikes/004-charge-limit/README.md), accessed 25 December 2026). It is not evidence that an AC write is safe; it is an unspecified-power-source report of the level moving toward a lower target.
- **Battune** reports on Mac16,12 with macOS 27.0.1 (26A434) that macOS normalizes 100% to a disabled native limit, and leaves the full AC charge cycle pending ([Battune hardware support](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md), accessed 25 December 2026).
- No public source reviewed here reports a controlled Clot-like write on AC on macOS 27.3 (26C62). Absence of such a report is not proof of safety or of unsafety.

### 2.3 Hypotheses and unverified assumptions

These are plausible but not established. They must not be treated as findings:

- "PowerUI rejects `setMCLLimit:error:` on AC." No source or trial establishes this.
- "The setter returns success immediately and applies immediately on AC." The setter's return is the only immediate evidence; batt's pending-registration report shows success can precede enforcement on macOS 27.
- "A matching readback proves the enforced target or charging behavior." It proves only that the same configured fields read back the target at that moment.
- "Raising the limit on AC starts charging immediately." Apple describes eventual charging up to the limit, not timing. batt reports a minute or more and pending registration while charging.
- "Lowering the limit on AC drains the battery." Third-party reports and Clot's caution support the possibility; there is no observation on 26C62, and behavior may depend on limit, battery level, charging state, calibration override and thermal state.
- "100% on AC behaves like 100% unplugged." The unplugged effect on the enabled flag is itself unverified on hardware.
- "A macOS full-charge override makes Clot's four-call read return 100%." The two extended limit fields read 100 in Phase 12.2, but Clot's `getMCLLimitWithError:` and `isMCLCurrentlyEnabled:` were not compared in that state. A single read could not distinguish an override from a 100% setting either way.
- "Unplugged trials transfer to AC." They differ in charging state, adapter path, macOS overrides and registration timing.
- "Thermal behavior is fine because macOS manages it." Plausible, but no temperature was measured in any charging trial; a lower target on AC could add battery draw and heat.
- "Sleep, lid closed or reboot behaves like an awake AC write." batt reports the native target is retained during sleep, but that is third-party and does not describe a write made just before sleep.
- "A background loop could reapply the limit." Clot deliberately does not run one ([standalone:452](standalone-charge-control.md#L452)); a loop would add unattended writes and conflicts, and is outside the approved research ([roadmap.md:205-209](roadmap.md#L205-L209)).

## 3. What is verified and what remains unverified

| Area | Status | Evidence |
| --- | --- | --- |
| Configured limit read via PowerUI on this host | Verified read-only at enabled 80–95% (100% not observed); the read is independent of battery charge level | [standalone:396-412](standalone-charge-control.md#L396-L412) |
| `ClotLimit --read` on AC | Production code path with no AC gate; no separate live trial of this exact child mode on AC is recorded in the repo | [surface.blood:251-267](../menubar/popover/surface.blood#L251-L267), [surface.blood:294-304](../menubar/popover/surface.blood#L294-L304), [request.blood:52-62](../menubar/experimental/panel/request.blood#L52-L62) |
| PowerUI reads with extra getters (read-only diagnostics) | Observed on this host: Phase 12.1 (reported 80% on AC and no active charging) exited with code 14; Phase 12.2 limits agreed at 100, override flags disagreed. Saved limit, active target and override eligibility undetermined | [standalone:24-65](standalone-charge-control.md#L24-L65) |
| Writes while unplugged | Verified: 80↔85 (menu and direct), 80↔90 and 80↔95 (picker); System Settings and fresh reader agreed; restored setting persisted after quit | [standalone:300-325](standalone-charge-control.md#L300-L325), [standalone:189-210](standalone-charge-control.md#L189-L210), [standalone:177-186](standalone-charge-control.md#L177-L186), [standalone:378-394](standalone-charge-control.md#L378-L394) |
| Writes while plugged in | Never attempted in any Clot trial. No live evidence for acceptance, timing, readback, charging response, battery draw, persistence after an AC write, or recovery | [standalone:24-65](standalone-charge-control.md#L24-L65), [standalone:94-169](standalone-charge-control.md#L94-L169), [standalone:297](standalone-charge-control.md#L297), [standalone:394](standalone-charge-control.md#L394) |
| AC charging cutoff behavior | Only 80% observed, with the preview closed and no settings changed: charged from 73% to 80% and stopped; 55 observations over 17 min 57 s; no reading above 80%. The run does not establish an exact cutoff every cycle, a restart threshold or behavior at 85% | [standalone:263-297](standalone-charge-control.md#L263-L297) |
| Physical cutoff at 85%, 90%, 95% | Unverified. These values were selected unplugged; the battery still showed 80% while the configured limit was 85% or 90% | [standalone:184-186](standalone-charge-control.md#L184-L186), [standalone:206-209](standalone-charge-control.md#L206-L209), [standalone:318-320](standalone-charge-control.md#L318-L320) |
| 100% behavior | Simulated only; effect on the enabled flag and recovery unverified on hardware | [standalone:184-186](standalone-charge-control.md#L184-L186), [standalone:230-235](standalone-charge-control.md#L230-L235) |
| AC gate in code | Enforced in popover and child; `on_battery` tested with the [offline power fixture](../menubar/experimental/panel/fixtures/unplugged/test.sh); no direct repository test of `surface_ready`; simulated AC scenarios documented in Phases 8.3 and 8.6 | [surface.blood:129-133](../menubar/popover/surface.blood#L129-L133), [main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19), [main.blood:58-61](../menubar/experimental/panel/main.blood#L58-L61), [power.blood](../menubar/experimental/panel/power.blood), [safety_tests.blood:1-95](../menubar/experimental/panel/safety_tests.blood#L1-L95), [selection_tests.blood:19-35](../menubar/popover/selection_tests.blood#L19-L35) |
| Temporary override and "Charge to Full Now" | Not used by Clot. Eligibility and expiration were not verified; the override flags conflicted in the read-only checks | [standalone:48-84](standalone-charge-control.md#L48-L84) |
| Other Mac models and macOS builds | Not verified; the child refuses any host other than Mac16,12 / 26C62 | [safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152), [roadmap.md:248-286](roadmap.md#L248-L286) |

## 4. Could read-only observations reduce uncertainty before any write?

None were run for this note. Because `ClotLimit --read` on AC is already normal preview behavior when launched by the app, further read-only observations could be low-risk. They cannot, however, establish that a plugged-in write is safe. Any live check beyond ordinary app use needs fresh explicit approval ([roadmap.md:205-209](roadmap.md#L205-L209), [standalone:65](standalone-charge-control.md#L65), [charge-status/README.md:18-21](../menubar/experimental/charge-status/README.md#L18-L21)). A terminal-launched `ClotLimit --read` is not a usable reader: `run_read_snapshot` calls `launch_parent()`, which requires the parent to be the sibling `Clot` executable in the same `.app` bundle, so a shell launch exits 2 by design ([request.blood:56-59](../menubar/experimental/panel/request.blood#L56-L59), [safety.blood:75-87](../menubar/experimental/panel/safety.blood#L75-L87), [safety.blood:154-178](../menubar/experimental/panel/safety.blood#L154-L178)).

Candidate observations, in order of usefulness:

1. **Repeated existing-reader sampling on AC across macOS-owned states, with no writes.** Use one of two concrete verification readers: (a) the standalone read-only `menubar/experimental/charge-status/reader.m` built with `-DCLOT_READ_POWERUI=1` and run once with `--read-once` under an external timeout in addition to its eight-second alarm, as required by [charge-status/README.md:18-21](../menubar/experimental/charge-status/README.md#L18-L21); it has no setter, checks the host, and exits 0 only on a complete raw snapshot, 16–18 on the known disagreements, and 10–15 on invalid or changed configuration ([reader.m:25-42](../menubar/experimental/charge-status/reader.m#L25-L42), [reader.m:100-152](../menubar/experimental/charge-status/reader.m#L100-L152), [charge-status/README.md:23-40](../menubar/experimental/charge-status/README.md#L23-L40)); or (b) the trial or regular preview's own app-launched `ClotLimit --read`, which passes `launch_parent()` because the app launches it ([surface.blood:251-267](../menubar/popover/surface.blood#L251-L267), [request.blood:52-62](../menubar/experimental/panel/request.blood#L52-L62)). A terminal-launched `ClotLimit --read` returns 2 by design. Sample at: a hold at 80% on AC with charging stopped ("Charged to 80% Limit" if the battery menu shows it); below the limit while charging; at the limit after charging stops; after a drop of more than 5 percentage points and resume; during and after a macOS-owned "Charge to Full Now" or calibration override started by the user in macOS UI, not by Clot; and after sleep/wake or replug. Record only the reader result and public power state (percentage, charging state, external power, provider) plus the System Settings → Battery → Charging display. This would show whether Clot's four-call fields stay coherent on AC and how they compare with System Settings while macOS changes its own state. It would not show how a write behaves.
2. **Compare `pmset -g battlimit` with the reader and System Settings.** batt reports that this read-only command lists powerd's battery-level registrations, including a manual limit target, pending or terminated entries ([batt registration.go](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/registration.go), accessed 25 December 2026; [batt compatibility](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md), accessed 25 December 2026). If it exists and is stable on 26C62, it could distinguish the saved target from the registered target without a write, and reveal pending registration during charging or an override. This is third-party documentation; Apple's documentation of the command was not reviewed and the command was not run here. Any use needs separate approval as a live diagnostic. It still would not show how the setter behaves on AC.
3. **A time series of public power state while plugged in, with no writes.** Use Clot's existing monitor or `pmset -g batt` to establish normal hold, drop-and-resume, charging, sleep/wake and calibration behavior on AC. This is the control against which any future write trial would be compared. It cannot identify the cause of "Not charging" ([CONTRIBUTING.md:24](../CONTRIBUTING.md#L24)).
4. **System Settings → Battery → Charging as an independent display.** Compare the user-visible configured value and enabled/disabled state with the reader. This helps detect 100%, disabled and override discrepancies, but it is not a programmatic contract and may show 100% during a macOS override.
5. **Controller inventory.** Check for other charge managers and extra Clot copies before any future trial. This is process inspection, not a PowerUI observation, and cannot exclude every concurrent writer.

What these observations could prove: whether the existing reader remains available and agrees with System Settings and any registration listing on AC across macOS-owned states; whether the saved target differs from the registered target; and what normal AC behavior looks like on this host. What they cannot prove: whether `setMCLLimit:error:` accepts a call on AC; whether it applies immediately, later or not at all; whether raising the limit starts charging; whether lowering it causes battery draw; what 100% does to the enabled flag; whether the setting persists after an AC write; or whether recovery works. No read-only observation can replace a supervised write trial.

Caution from Phase 12.1 and 12.2: the extra getters can disagree with each other and are sequential, non-atomic calls. Neither `chargingOverrideAllowed` flag can safely drive a button, and the two 100s cannot recover the saved percentage or prove a temporary override ([standalone:48-65](standalone-charge-control.md#L48-L65), [standalone:128-135](standalone-charge-control.md#L128-L135), [charge-status/README.md:35-40](../menubar/experimental/charge-status/README.md#L35-L40)). A single success return, a stationary percentage or one matching read cannot establish enforcement or expiry ([standalone:78-84](standalone-charge-control.md#L78-L84)).

## 5. Recommended decision

**No. A plugged-in charge-limit write is not verified as safe to enable now. Keep the current unplugged requirement.**

The reasons are cumulative:

- Every live write verified on this Mac was made while unplugged, with the setting restored and checked in System Settings and by a fresh reader. None was made on AC.
- In the two read-only checks on this host, PowerUI's own fields disagreed (Phase 12.1 was on AC). Clot's four-call readback has not been shown to reflect the enforced target across hold, charging, override and calibration states.
- macOS documents behavior that can override or complicate any AC write: occasional charging to 100%, resume after a greater than 5% drop, and a separate one-time full-charge action. A lower limit may lead to battery draw on AC according to batt and Clot's own caution; Clot cannot request, stop or confirm that behavior.
- The 100% choice remains simulated, and a disabled result would require manual recovery in System Settings because the preview cannot write without a readable enabled baseline.
- The interface is private and pinned to one model and OS build. The guard costs little: the user can unplug the charger and any powered dock, or use the supported System Settings control directly.

**Roadmap status.** The desk investigation is complete with the outcome **not verified; unplugged guard remains**. Treat the Phase 13 item ([roadmap.md:48](roadmap.md#L48) as investigated and closed with the unplugged requirement still in force. This note does not edit `roadmap.md`; that status change belongs in a separate docs change by the owner.

**Conditions to revisit:** a supervised trial passes for a defined transition on this host and build, with fresh reader and System Settings agreement and bounded observation of charging behavior; there is a reliable read-only way to distinguish the saved limit, the registered or enforced target and any pending or override state; the allowed transitions (raise only, lower only when the battery is at or below the target, active charging, 100%) are explicitly decided; and copy, tests and recovery steps are reviewed. Even then, enabling plugged-in writes would be a separate product and safety decision.

## 6. Conditional supervised live-trial protocol

**Status:** The [first trial](#phase-41-one-supervised-raise-on-ac) is closed. Its approval applied to one attempt only. Every live charging change and every PowerUI diagnostic needs fresh explicit approval ([roadmap.md:205-209](roadmap.md#L205-L209), [CONTRIBUTING.md:60-65](../CONTRIBUTING.md#L60-L65), [standalone:65](standalone-charge-control.md#L65), [standalone:454](standalone-charge-control.md#L454)). Nothing here is routine verification, and this note does not authorize execution.

### 6.1 Approval, scope and preconditions

- Record written approval for one trial: date, host (Mac16,12, macOS 27.3, 26C62), trial build identifier and hash, starting saved limit and battery level, the single target transition, maximum observation duration, maximum allowed battery rise, restore procedure, abort conditions, who is present, and privacy rules. Add separate approval for any diagnostic beyond the existing reader, including `pmset -g battlimit`.
- The owner is present and supervising. Use stable wall power, keep the lid open, and schedule no sleep, travel or dependent work during the trial. Ensure no thermal warning or macOS calibration or one-time full-charge override is active.
- Quit every other charge manager and every other copy of Clot. Use one preview at a time. Confirm System Settings is reachable and that the owner can restore the recorded limit there manually.
- Excluded from the first trial: the 100% target; lowering below the current battery level; starting while the battery is actively charging or below the limit; sleep or lid closed; unattended operation; repeated writes; automatic retry or automatic restore; other Mac models or OS builds. The trial-only child predicate must refuse the 100% target and any lowering-on-AC target even if a review request reaches it.

### 6.2 Isolated trial build: relax only the AC gate

- Build a separate trial bundle or disposable diagnostic in its own output directory, with its own bundle identifier, for example under `build/Phase-13-pluggedin/`. Never modify or ship the regular preview or standard build for the trial. Record the trial executable hash and signature and remove it afterward.
- In the isolated copy only, replace the battery-only power predicate with a trial-only predicate that permits AC only for the approved transition: for the first case, baseline 80% and target 85% at the documented hold state. The child enforces the approved baseline and target pair; the operator confirms the hold state before starting. The child must independently refuse AC for the 100% target and for any lowering target (target below the current limit or below the starting battery level), and the popover must not enable Review for those cases. Unknown or other providers stay refused. Keep every other guard unchanged: host, parent and session, competing processes, canonical arguments, fresh baseline read, single 60-second deadline, Cancel as default, explicit "Set to N%", one setter call, eight-second alarms, fresh-client readback, no retry, restore or fallback, all notices, and the abnormal-exit blocked state.
- The trial-only UI copy must clearly say that it is a plugged-in trial and that macOS may charge toward the target, or may use battery power if the battery is above a lower target. Cancel remains the default.
- Add trial-only simulated tests with a fake power source: AC allowed only for the approved 80→85 transition at the hold state; AC refused in the child for 100% and for lowering targets even with a syntactically valid `--review` request; the popover refusing Review for those cases; AC→battery and battery→AC during the dialog; unknown or other provider blocked; readback mismatch or disabled result producing `Unconfirmed`; 100% readback disabled. Run them offline in the trial build's development and release modes. Simulated tests do not establish live behavior.
- Use one trial scope: a trial popover build with the AC gate relaxed in both the popover and the child so the real launch, review, confirmation and readback path is exercised. Do not add a child-only, terminal-launched or separate diagnostic write path for the trial.

### 6.3 Trial cases and order

- **First and recommended case: raise by one step at a documented hold.** Saved limit 80%, battery at 80% with charging stopped, on AC. Target 85%. This has no lower-than-battery target, limits the battery rise, and tests whether the setter succeeds, whether readback agrees, and whether macOS starts charging toward 85%. Restore to 80% after unplugging, so the trial makes only one plugged-in write.
- **Separate later approval required for:**
  - Raising while the battery is actively charging. batt reports the new target may be pending until the level changes or charging stops.
  - Lowering from a higher saved limit while the battery is above the target, for example 90%→85% or 90%→80% with the battery at 90%. This is the possible battery-draw-on-AC case. It needs explicit acceptance that the battery may fall while plugged in, a minimum level, a bounded observation and a restore plan, and it should not be the first trial.
  - The 100% target on AC. Wait until the enabled/disabled mapping is established on this host and build, and plan for manual recovery in System Settings.
  - Sleep, lid closed, reboot, repeated cycles and calibration interactions.
- Clot's lowest offered value is 80% ([limits.blood:25](../menubar/experimental/panel/limits.blood#L25)), so Clot cannot lower a limit below 80%.

### 6.4 Step-by-step for the first case

**Readback update, 28 December 2026 (offline only).** For steps 1, 6 and 9,
use the standalone [saved-setting check](../menubar/experimental/charge-status/README.md#modes)
in a fresh process. The original extended comparison can stop on conflicting
override flags before it finishes the saved-setting check. Never run a second
mode to turn a failed observation into a pass. The new mode asks only about
the saved limit. It cannot rule out an override, establish active registration
or confirm a physical hold. Any known conflict, missing evidence or uncertain
ownership still stops the trial. The reader and registration check each need
prior approval. Neither runs in Clot or in the offline suite against real hardware.
Recovery and power changes require separate approval with the owner present.

1. **Pre-flight, read-only.** Quit all Clot copies and other charge managers; confirm none are running. Record the System Settings → Battery → Charging display. With separate approval, use the standalone `reader.m` with its real backend explicitly enabled and `--saved-only` under an external timeout in addition to its eight-second alarm. Require exit 0 and `configured=80`. Record battery percentage, charging state, external power and provider type from public IOPowerSources or `pmset -g batt`. Confirm the saved limit is 80% and enabled, the battery is at 80%, charging is stopped and the provider is AC Power. If any value is missing, stale, unavailable or inconsistent, stop without writing. Require a matching active registration from the separately approved registration check.
2. **Verify the build.** Confirm the trial bundle hash, the offline test result and the diff showing that only the AC gate changed. Confirm the regular preview is untouched.
3. **Launch the trial preview on AC.** Confirm it reads 80% and shows the trial copy. If the read fails, shows another value or differs from System Settings, stop.
4. **Review and confirm once.** Select 85% and choose Review. The confirmation must name 80% → 85%, show the trial copy and keep Cancel as default. Choose "Set to 85%" once. Record the time and the notice.
5. **Judge the write notice.** Only **Charge limit set to 85%** with the verified detail passes this step. Any other notice, unexpected prompt, timeout or error stops the trial; do not retry. If **Check your charge limit** appears, check System Settings immediately and do not write again.
6. **Independent immediate readback.** Use a new `--saved-only` process under the same bounds. Require exit 0 and `configured=85`. Check System Settings. Both must show 85% and enabled. The separately approved `pmset -g battlimit` must show a matching active manual registration; an unfamiliar, pending or absent listing is recorded and stops the trial. Record battery and charging state. If the reader and System Settings disagree, or the limit is disabled, 100%, unavailable or different, stop and go to recovery.
7. **Bounded observation, no writes.** For the approved duration, for example 5–10 minutes, sample at 15–30 second intervals: battery percentage, charging state, external power, provider, reader value and any approved registration listing. Record whether charging starts, the battery rises, the state stays not charging, or the battery falls while external power remains connected. Stop the observation and go to step 8 (manual unplugged restore) if the battery rises above the original limit by more than the approved margin, for example 82%, or reaches 85%, or if any abort condition occurs; do not restore on AC and do not auto-restore. Do not wait longer than approved and do not leave the Mac unattended.
8. **Restore unplugged.** Unplug the charger and any powered dock. Confirm external power is Disconnected and the provider is Battery Power. With separate approval and a fresh check that the saved value is still 85%, use the regular unplugged preview or System Settings to set 80%: fresh read baseline 85%, Review, "Set to 80%", readback and System Settings check. If observation stopped early at 82–84% and the limit is restored to 80% after unplugging, replugging leaves the battery above the restored 80% limit; macOS may then hold or use battery power as usual until the battery falls toward 80%. Do not lower to 80% on AC in the first trial, even if the battery rose above 80%. If the current limit is no longer 85% when restoration starts, stop and inspect System Settings rather than overwriting a newer value.
9. **Replug and final verification.** Quit the preview. Take a fresh reader snapshot in a new process with the same bounded saved-only reader from step 1; it must show 80% and enabled, and System Settings must agree. Observe normal behavior briefly: if the battery is below 80%, charging should resume toward 80%; if it is above 80% (for example after an early stop at 82–84% restored to 80%), macOS may hold or use battery power as usual until it falls toward 80%. Check System Settings → Battery → Charging after any uncertain result.
10. **Cleanup and record.** Quit the trial preview, remove the trial bundle or diagnostic, verify the regular builds are unchanged, and record results without identifiers. Update the docs in a separate change. If any step was uncertain, keep the unplugged guard.

### 6.5 Abort and stop conditions

Stop the trial without retrying. Do not restore automatically or on AC; go to step 8 for manual unplugged restore, or to Section 6.6 if the setting is uncertain or disabled. Stop if any of these occurs:

- Any notice other than the expected verified success, or any unexpected prompt, timeout, crash or ambiguous result.
- Setter return false, a non-nil error, readback mismatch, a disabled or zero flag, an unexpected 100%, or no readable limit.
- System Settings disagrees with the reader, or the System Settings value changes without the user's action.
- `pmset -g battlimit` is missing, errors, shows an unfamiliar format, or shows a pending or terminated registration when an active one was expected.
- The power source changes unexpectedly, or external power and provider disagree with the expected state.
- Charging starts or stops contrary to the approved expectation; the battery falls while external power remains Connected below the starting level without prior approval; or the battery rises above the approved margin or reaches the target early.
- A competing charge manager or extra Clot copy appears, the process check fails, a thermal warning or unusual heat occurs, sleep or lid close occurs, or the owner must leave.
- Any condition not listed in the approval.

### 6.6 Recovery if the result is uncertain or the limit is disabled

Check **System Settings → Battery → Charging ⓘ** first. If the setting is disabled, zero, unreadable or otherwise uncertain, select the recorded enabled limit (for example 80%), click Done, reopen the sheet and verify ([menubar/README.md:681-690](../menubar/README.md#L681-L690), [standalone:230-235](standalone-charge-control.md#L230-L235), [standalone:374-376](standalone-charge-control.md#L374-L376)). Do not use the preview again until an enabled limit reads back. If a different enabled value is present (neither the target nor the recorded prior limit, or changed without the user's action), do not overwrite it: stop and resolve ownership first, checking for a competing manager, a macOS override, a System Settings edit or an interrupted change, and confirm the intended value with the owner ([standalone:426](standalone-charge-control.md#L426), [standalone:454](standalone-charge-control.md#L454), [independent-charge-control.md:55](independent-charge-control.md#L55), [independent-charge-control.md:61](independent-charge-control.md#L61)). Only after ownership is settled should the owner restore the recorded prior limit manually. If the battery is above the prior limit and the owner wants to restore a lower limit without battery draw on AC, unplug first and restore on battery power; alternatively, accept and observe the draw only under separate explicit approval. Clot never retries or silently restores ([powerui.blood:307-310](../menubar/experimental/panel/powerui.blood#L307-L310), [standalone:350-354](standalone-charge-control.md#L350-L354), [SECURITY.md:9-13](../SECURITY.md#L9-L13), [SECURITY.md:90-100](../SECURITY.md#L90-L100)).

### 6.7 Recording and privacy

Record only the date and time, model and OS build, trial build hash, saved limit and target, battery percentage, charging state, external power and provider, reader result, System Settings display, notice text, observation timings and normalized registration-limit fields. Do not record serial numbers, battery identifiers, usernames, hostnames, personal paths, raw system logs or screenshots containing personal information. Use synthetic values in repository documents ([CONTRIBUTING.md:29](../CONTRIBUTING.md#L29), [SECURITY.md:7-13](../SECURITY.md#L7-L13)).

### 6.8 Code and documentation changes only if a future trial succeeds (not implemented)

Do not implement any of these from this note. A successful trial would establish only the tested transition on this host and build. Enabling plugged-in writes in a preview would need a separate review and explicit policy choices. If that happens, the likely touch points are:

- [surface.blood:129-133](../menubar/popover/surface.blood#L129-L133): `surface_ready` currently requires `external_power == .Disconnected`. It would need to accept the verified plugged-in state while still requiring a fresh reading, a present percentage and `!blocked`, and still failing closed for `Unknown` and unsupported providers. `surface_hint` would need a verified AC message or an empty hint for the allowed state, keeping `Unplug to change your limit` only if any transition remains unplugged-only.
- [surface.blood:347-382](../menubar/popover/surface.blood#L347-L382) and [selection.blood:69-71](../menubar/popover/selection.blood#L69-L71): `allow_review` and `surface_review` currently take `surface_ready(p)` as the ready flag. They would use the new verified power predicate. Session, offered-value and distinct-value rules would stay.
- [main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19), [main.blood:44-61](../menubar/experimental/panel/main.blood#L44-L61), [main.blood:82-113](../menubar/experimental/panel/main.blood#L82-L113) and [powerui.blood:276-297](../menubar/experimental/panel/powerui.blood#L276-L297): `run_panel` and `consent_still_valid` currently call `on_battery()`. They would call a verified power policy that distinguishes allowed plugged-in states from battery-only states. The policy would also enforce the verified transition-specific refusals in the child (at minimum the 100% target and lowering targets while on AC), not only in the popover. All four consent checks, the baseline guards, the single setter call and the fresh readback would stay. Notices and `expired_notice` would be updated so a power-source change names the actual condition.
- [power.blood](../menubar/experimental/panel/power.blood): keep `on_battery()` as the battery-only predicate and add a separate, fail-closed policy helper if a trial justifies one. It would use only public IOPowerSources values and would be covered by pure tests.
- [dialog.blood:307-332](../menubar/experimental/panel/dialog.blood#L307-L332): review picker and confirmation copy for a plugged-in change, including raise, lower and 100% wording and the risk that macOS may charge to 100% or use battery power above a lower target. The 100% caveat would stay. If the trial shows that lowering below the current battery level or active charging remains excluded on AC, the dialog and the child guard would both need to refuse those cases.
- [request_model.blood:34-39](../menubar/experimental/panel/request_model.blood#L34-L39) and [request.blood:52-107](../menubar/experimental/panel/request.blood#L52-L107): the `--read` and `--review` protocol would not need a new shape. `--read` would remain unchanged.
- Tests: pure tests for the new power policy and copy; additions to [selection_tests.blood](../menubar/popover/selection_tests.blood), [guide_tests.blood](../menubar/popover/guide_tests.blood) and the panel suites for allowed and refused power states, power changes around the dialog, pending or mismatched readback, disabled results and recovery. Simulated native scenarios would need a fake power source. Existing limits and request tests would stay.
- Docs: [menubar/README.md](../menubar/README.md) sections on the Phase 10 popover and Phase 8.6 preview, [charging-architecture.md](charging-architecture.md), [standalone-charge-control.md](standalone-charge-control.md), [roadmap.md](roadmap.md) and [CONTRIBUTING.md](../CONTRIBUTING.md) if the safety rules change. The standard app and CLI must stay read-only, previews must stay separately bundled, and no helper, root path or new privilege is justified by a successful trial.

If a trial shows that the setter succeeds but the active target can remain pending, or that the readback can disagree with System Settings, a readback-only change would not be enough. Distinguishing saved, registered and enforced targets would need a separately verified read-only interface, and Clot should keep the unplugged requirement until that exists.

## 7. Verification limits and open questions

- **No live work for this note.** No live battery read, charge-limit read, charge-limit write, PowerUI client, SMC request, root command, app launch, build or test run was performed for this note. Existing app-launched `--read` on AC is a code-path observation; none was run here. This investigation added or edited only this note; any links to it from other docs belong to a separate docs pass.
- **Evidence limits.** Apple's page was read on 25 December 2026. The batt, BatteryPlus and Battune material is third-party maintainer reporting on other tools, models or builds; it was not reproduced on Mac16,12 with macOS 27.3 (26C62). Some batt notes describe macOS 27 generally. Code references match the working tree at the time of writing. Existing tests are cited as written, not run for this note.
- **Open questions.**
  1. On macOS 27.3 (26C62), does `setMCLLimit:error:` return success on AC, and is the target applied immediately, registered later or left pending?
  2. Does Clot's four-call read stay coherent on AC across hold, charging, calibration override and "Charge to Full Now", or can it report 100%, no enabled limit or an error as the extended getters did in Phases 12.1 and 12.2?
  3. What does `pmset -g battlimit` report on this host and build, if anything, and does it agree with the reader and System Settings?
  4. When the battery is above a newly lowered limit on AC, does this host actually draw battery power, for how long, and when does charging resume?
  5. When the limit is raised at a hold point on AC, does charging start immediately, after a delay, or only after another condition?
  6. What does the 100% target do to the enabled flag on AC, and can the user recover an enabled limit through System Settings as expected?
  7. How do sleep, lid closed, reboot, Optimized Battery Charging, "Charge to Full Now" and calibration interact with a plugged-in write?
  8. Can the residual window between the final power check and the setter call be narrowed or made irrelevant, or must the policy accept it as it already accepts the final-read/write race?
  9. If verified, which transitions should be allowed while plugged in: raises only, lower limits only when the battery is at or below the target, exclusion of 100%, or exclusion of active charging?
  10. Could a future macOS provide a documented public interface for this setting, removing reliance on private PowerUI?

## Sources

Local references are linked in the text. Web sources were accessed on 25 December 2026:

| Source | URL | Used for |
| --- | --- | --- |
| Apple Support 102338, "About Optimized Battery Charging and Charge Limit on Mac" (published 6 April 2026) | <https://support.apple.com/en-us/102338> | Apple's documented Charge Limit behavior while connected: stop near the limit, resume after a drop of more than 5%, occasional charge to 100%, "Charge to Full Now" |
| batt compatibility notes, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md> | Third-party macOS 27 native-mode notes: pending registration while charging, drain toward a lower target while plugged in, withdrawal after time on battery, sleep retention |
| batt `pkg/powerui/powerui.go`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.go> | Third-party comments on registration timing, pending target, and that the limit check is not physical charging current |
| batt `pkg/powerui/registration.go`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/registration.go> | Third-party use of `pmset -g battlimit` and the fields it parses |
| batt usage guide, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md> | Third-party description of native mode, 100% releasing the limit, and separate adapter/no-drain options |
| BatteryPlus spike 004, commit `31075892` | <https://github.com/ThreeFreeTrees/BatteryPlus-mac/blob/31075892e9098eea36e4e2b97a0be5d07a77a32b/spikes/004-charge-limit/README.md> | Third-party report of a direct set on an M3 Air with macOS 27.0, with power source unstated |
| Battune hardware support, commit `6be344ef` | <https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md> | Third-party report on Mac16,12 / macOS 27.0.1 that 100% is normalized to a disabled native limit; full AC cycle pending |

