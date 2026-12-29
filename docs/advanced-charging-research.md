# Advanced charging research — Phase 15

**Status · 25 December 2026 · Desk research complete for all seven Phase 15 items; none is enabled in Clot.**

This note evaluates the seven Phase 15 items in [roadmap.md:176-204](roadmap.md#L176-L204): one-click full charge, limits below 80%, independent Sailing Mode thresholds, controlled discharge, automatic charging schedules, temperature-based protection, and calibration assistance.

**29 December follow-up:** A separate read-only probe returned zero for the
full-charge notification on battery and AC. No active override was tested.
The panel now treats an event, nonzero state or error as grounds to stop
a review. See [interrupted reviews](charge-management.md#interrupted-reviews).
The conclusions below describe the original investigation.

**Method.** Desk, code, documentation and public-source investigation only. **No live battery read, charge-limit read or write, PowerUI client, SMC request, root command, live diagnostic, app launch, build or test run was performed for this note.** No live hardware or OS state was changed. The only file added is this note. Existing Clot trials are cited as evidence and were not rerun. Clot-specific observations come from the one tested host accepted by the preview, Mac16,12 on macOS 27.3 (26C62) ([safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152)); nothing here generalizes them to other models or macOS builds. Public pages listed under [References](#references) were fetched directly by URL on 25 December 2026.

**Evidence labels used below**

| Label | Meaning |
| --- | --- |
| **Verified in Clot** | Observed on Mac16,12 / macOS 27.3 (26C62) in an earlier approved trial, or covered by existing offline tests. Not rerun for this note. |
| **Apple-documented** | Stated in Apple support, platform or developer documentation. Describes the platform, not a measurement on this host. |
| **Third-party report** | Maintainer documentation or source of another project. Not reproduced on this host or build; may rely on root, a helper, SMC or private preferences. |
| **Hypothesis / unverified** | Plausible but untested. Must not drive a button, a write, or a user-facing claim. |

## Summary of decisions

| # | Item | Current Clot behavior | Evidence / status | Decision | Code change now | Prerequisite / next approval gate |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | One-click full charge with macOS-managed expiration and unchanged saved limit | Guide sends the user to the macOS battery status menu → **Charge to Full Now**; no API call, no eligibility check. Selecting 100% changes the saved limit and is a different operation. | Apple documents the menu action; no public API. Private selectors exist but semantics, expiry and entitlement are unverified. Read-only getters disagreed (Phases 12.1–12.2). Chargectl reports testing a temporary override; automatic restoration remains unverified. | **Keep out of Clot; instructions only.** | None | Documented public API, or evidence that macOS owns expiry and the saved limit stays unchanged across quit, crash, sleep, unplug and later edits; then a separately approved supervised trial. |
| 2 | Charge limits below 80% | Offers only 80, 85, 90, 95, 100%; the read guard requires exactly those five choices. | Apple documents 80–100%; Clot observed 80–100% and verified setting 80–95% unplugged (100% simulated only). Third-party reports say the macOS 27 slider setter clamps below 80% and that batt uses root-owned preference writes; AlDente uses a helper and a toggle. No public API. | **Keep 80–100% only; research only.** | None | A documented public interface, or a future host whose unprivileged offered choices include lower values, verified first by a read-only inventory. Root/private preference writes stay outside Clot. |
| 3 | Sailing Mode with independent stop and restart thresholds | Sets one ceiling; macOS decides when charging resumes. Independent lower threshold exists only in the offline `policy/` simulation. | Apple documents resume after a drop of more than 5% while connected, not a settable second threshold. SDK/ActionKit/PowerUI review found no such setter with readback. Third-party apps implement ranges with helpers/SMC/adapter control. | **Stay simulated.** | None | An unprivileged interface that sets and reads back both thresholds and leaves macOS in control across sleep and process exit; then a supervised trial observing both sides of each threshold. |
| 4 | Controlled discharge with verified cancellation and protection across sleep/crash | No discharge command. A lower saved limit may lead macOS to use battery power; Clot says it cannot force or stop that. | No documented public discharge API; `DischargingToMCL` is only a string in the PowerUI image. Drain on AC is a third-party report, not observed on 26C62. Third-party discharge uses adapter switching or a helper with sleep caveats. | **No discharge command; keep out.** | None | A separately identifiable request with verified cancellation, a safe minimum and expiry enforced through crash and sleep. None exists in the unprivileged public surface. |
| 5 | Automatic charging schedules, missed times and independent limit changes | Ships only an opt-in daily reminder notification. It never reads or changes the limit; changes require fresh review and confirmation. | Reminder delivery while Clot was closed verified live on 25 December 2026. Actual writes need unplugged power, a fresh baseline and explicit confirmation. Third-party schedulers need a helper/root daemon and document missed-task and sleep caveats. | **Keep automatic limit changes out; the daily reminder is the only schedule shipped.** | None | A path that preserves fresh confirmation and baseline readback, never runs unattended, handles independent edits and defines a skip-not-catch-up missed-time policy. None exists. |
| 6 | Temperature-based charging protection once reliable readings exist | Displays IOPowerSources `Temperature` in °C or an em dash; temperature is not stored. Thermal policy is an offline simulation only. | No live temperature observation on Mac16,12 / 27.3; the documented key may be absent and registry layouts changed in macOS 27. No unprivileged verified actuator for charging. Apple's general device guidance says charging may pause temporarily in extreme temperature conditions and software may limit charging above 80% when recommended battery temperatures are exceeded; it is not a Mac-specific threshold. | **Research only; no temperature-based actuation; policy stays simulated.** | None | First the supervised, read-only temperature observation in [battery-temperature.md](battery-temperature.md); then, separately, a verified live source and a verified reversible actuator with OS-enforced safety. |
| 7 | Battery calibration assistance respecting macOS safeguards | Instructions only: guide explains macOS calibration and points to **Charge to Full Now**. No calibration sequence, discharge or forced full charge. | Apple says macOS occasionally charges to 100% to maintain accurate state-of-charge estimates. Third-party calibration modes need a root daemon or helper, deep discharge, sleep prevention and long unattended writes; their own docs flag sleep and heat caveats. | **Instructions only; keep out.** | None | No Clot automation planned. Revisit only for an OS-owned calibration state or request exposed by a documented public API, with instructions-only presentation. |

**No code change is proposed for any Phase 15 item by this note.**

## 1. One-click full charge with macOS-managed expiration and unchanged saved limit

### Current Clot behavior

- The charging guide tells the user to plug in, wait for the limit, and choose **Charge to Full Now** in the macOS battery status menu if available ([guide.blood:4-7](../menubar/popover/guide.blood#L4-L7), [menubar/README.md:466-478](../menubar/README.md#L466-L478)). A regression test pins that copy ([guide_tests.blood:47-52](../menubar/popover/guide_tests.blood#L47-L52)). The app does not check whether macOS offers the action.
- The 100% picker choice is a saved-limit change. Its guidance says “Confirming 100% can change your saved limit.” ([guide.blood:16](../menubar/popover/guide.blood#L16)) and the confirmation warns that macOS may report the limit as disabled ([dialog.blood:322-332](../menubar/experimental/panel/dialog.blood#L322-L332)).
- `ClotLimit` has only a read path and a single `setMCLLimit:error:` write path ([powerui.blood:82-105](../menubar/experimental/panel/powerui.blood#L82-L105), [powerui.blood:263-322](../menubar/experimental/panel/powerui.blood#L263-L322)). It does not call any temporary-override selector. The standard app and CLI remain read-only ([CONTRIBUTING.md:11-29](../CONTRIBUTING.md#L11-L29)).

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| **Charge to Full Now** is a separate action in the battery status menu when the Mac has reached its limit; it also appears for Optimized Battery Charging's “Charging On Hold”. | Apple Support 102338 and 102397. Apple does not document an API, duration, expiry trigger, sleep/reboot behavior, or whether the saved limit changes. | Apple-documented |
| macOS itself may override a limit: occasional charge to 100% for battery estimates, and resume after a drop of more than 5% while connected. | Apple Support 102338. | Apple-documented |
| The installed PowerUI image exposes `temporarilyOverrideMCLTargetSoC:error:`, `setMCLLimit:error:` (same type encoding `B28@0:8C16^@20`) and `temporarilyDisableMCL:`. | Static metadata review in [standalone-charge-control.md:9-22](standalone-charge-control.md#L9-L22). Names and signatures establish nothing about accepted values, permission, expiration or which operation the menu uses. | Verified static metadata; semantics unverified |
| Read-only PowerUI fields disagree on this host. Phase 12.1 (80% on AC, no active charging) exited 14; Phase 12.2 had limit fields at 100 but `chargingOverrideAllowed` flags 0 and 1. | [standalone-charge-control.md:24-65](standalone-charge-control.md#L24-L65); the revised reader stops and emits no snapshot on disagreement ([reader.m:100-132](../menubar/experimental/charge-status/reader.m#L100-L132)). Saved percentage, active target and override eligibility are undetermined. Neither flag can safely drive a button. | Verified in Clot (read-only diagnostics) |
| Clot's four-call read (`getMCLLimitWithError:` plus `isMCLCurrentlyEnabled:`) has not been compared with System Settings during a macOS-owned full-charge override. | Open question in [plugged-in-charge-limit.md:301-315](plugged-in-charge-limit.md#L301-L315); the two 100s in Phase 12.2 cannot recover the saved limit or prove an override. | Hypothesis / unverified |
| batt reports that macOS 27 writes `MCLFeatureState = 2` while a one-time full charge overrides the limit, and batt reads `com.apple.system.powersources.chargingtofulloverride` through `notify_get_state` to report Apple's full-charge override. | Third-party source at pinned commit: [batt `powerui.m`](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.m). This is an undocumented notification/preference state, not a documented API, and it was not observed on 26C62. | Third-party report |
| batt's native-mode `charge full` does **not** call `temporarilyOverrideMCLTargetSoC:error:` or `temporarilyDisableMCL:`. It temporarily disables the native limit, persists a one-time target, and restores its saved target when the battery reaches 100%. | [batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md) (“temporarily releases the native limit, then restores it at 100%”), [`loop.go`](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/daemon/loop.go) (`maintainManagedChargeOnce`), [`chargeonce.go`](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/daemon/chargeonce.go). This relies on a root daemon that survives app exit and persists its intent. | Third-party report |
| Two other approaches: Battune's bridge uses `setMCLLimit:` and `disableMCL:`; AlDente's Top Up raises the limit to 100% and returns to the prior limit on unplug. | [Battune `NativeCharge.m`](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/shared/NativeCharge/NativeCharge.m); [AlDente features — Top Up](https://apphousekitchen.com/aldente-overview/features/#top-up). | Third-party report |

### Temporary override follow-up · 28 December 2026

[Chargectl’s test on an M3 MacBook Air running macOS 27.2.1](https://github.com/tyldra/chargectl/pull/97)
reported that a temporary override returned the same readings as a disabled
limit: disabled and 100%. The author tested accepted targets and ending an
override by setting a limit. They did **not** verify automatic restoration
the next morning or a full Top Up through the installed helper. The
[implementation](https://github.com/tyldra/chargectl/blob/ffb9a9697a8f0c7f3626e18d1b5227e6ee0bfd91/Daemon/MacOSChargeLimit.swift)
checks a separate preference to distinguish those cases.

That report concerns a different Mac and OS build. Clot still requires an
enabled limit for a successful read. It cannot infer a saved 100%, a
temporary override or an expiry time from a failed check. The preview
offers [manual verification in Battery Settings](charge-management.md#when-clot-cant-read-the-limit).

### What Clot must not claim

- That Clot can trigger **Charge to Full Now**, or that choosing 100% in Clot is the same operation.
- That `temporarilyOverrideMCLTargetSoC:error:` or `temporarilyDisableMCL:` is the menu's implementation, is reversible, or expires on a known schedule.
- That the two 100 limit readings in Phase 12.2 are the saved limit or evidence of a temporary override, or that either `chargingOverrideAllowed` flag means “eligible”.
- That a one-time full charge can be offered without changing the saved limit. That is the open question, not a finding.

### Feasibility and boundaries

No public API for this action was found. The private selectors exist, but the only host evidence is conflicting read-only fields and a code-level signature comparison. Three routes are distinguishable, and only the first would satisfy the requirement:

1. **OS-owned temporary override that leaves the saved setting untouched.** Would require a callable, unprivileged, verified request plus a read-only way to confirm eligibility, active override and expiry. Not established.
2. **Change the saved limit to 100% and restore it later.** This is AlDente's Top Up pattern; batt's native `charge full` disables the limit instead (route 3) and reapplies its saved target at 100% ([AlDente features — Top Up](https://apphousekitchen.com/aldente-overview/features/#top-up); [batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md)). The approach is explicitly excluded by Clot's research criteria ([standalone-charge-control.md:78-84](standalone-charge-control.md#L78-L84)). macOS persists the setting. A quit, crash, sleep, battery death or unplug during the window can leave 100% saved; a timer restore can overwrite a later user edit; 100% has been reported to normalize to a disabled native limit on Mac16,12 / macOS 27.0.1 ([Battune hardware support](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md)), which the preview cannot restore without a readable enabled baseline. On this host, 100% has only been tested in simulation ([standalone-charge-control.md:184-186](standalone-charge-control.md#L184-L186)).
3. **Disable the limit and rely on an expiry.** Same problems as route 2, plus the saved value may be lost rather than restored.

Route 2/3 also need a persistent background controller to restore the value, which conflicts with the no-unattended-write and no-background-reapply rules ([roadmap.md:205-209](roadmap.md#L205-L209), [standalone-charge-control.md:452](standalone-charge-control.md#L452)).

**Privacy and privilege boundary:** none of this adds root, SMC, a helper or a new persisted field to Clot. Any future diagnostic stays a disposable, separately approved process outside every bundle and records only normalized fields, with no serial numbers, hardware identifiers, usernames or raw logs.

### Safety, consent, readback, expiry, crash and sleep

Any future one-click action would need all of the following before it could be considered: explicit per-use confirmation with Cancel as default; a fresh read of saved limit, active target and eligibility; a single request; an independent readback that distinguishes “saved limit still N%” from “temporary override active”; expiry owned by macOS rather than by a Clot timer; and evidence that expiry and restoration survive Clot quitting or crashing, sleep/wake, unplug/replug, relaunch, and independent edits in System Settings. If the state is uncertain, Clot must say so and direct the user to System Settings, never retry or “restore” by writing.

### Conditional research plan (not approved, not scheduled)

1. **Zero-write observation of a user-initiated action.** With separate written approval, during a **Charge to Full Now** the owner starts from the macOS menu (never from Clot), sample the existing read-only `reader.m` ([charge-status/README.md:18-40](../menubar/experimental/charge-status/README.md#L18-L40)) or the app-launched `ClotLimit --read` at the 80% hold, during the override, and after expiry/unplug/relaunch. Compare with System Settings → Battery → Charging and the battery status menu. Record only normalized fields. This can show whether Clot's four-call read stays coherent during a macOS-owned override; it cannot show how a request would behave.
2. **Separately approved read-only check of the override signal.** A disposable diagnostic outside every bundle could read the undocumented `com.apple.system.powersources.chargingtofulloverride` notify state and, if justified, the PowerUI getters, to see whether they distinguish override from saved limit on 26C62. This is a new live diagnostic and is not authorized by this note.
3. **Only if a documented public API appears**, or the private request's semantics, entitlement, expiry and unchanged saved setting are all demonstrated: design an isolated, supervised request with fresh readback and an explicit failure notice, then decide separately whether it belongs in a preview. Never a persistent 100% write with a Clot timer.

**Decision: keep out of Clot. Instructions only, pointing to macOS's own action. No code change.**

## 2. Configurable charge limits below 80%

### Current Clot behavior

- The picker's single canonical list is 80, 85, 90, 95 and 100 ([limits.blood:23-30](../menubar/experimental/panel/limits.blood#L23-L30)). The read guard accepts only support = 1, exactly that ordered option list, an enabled flag, and a limit in the list ([limits.blood:99-136](../menubar/experimental/panel/limits.blood#L99-L136)). Any other option list leaves the picker unavailable.
- The host is pinned to Mac16,12 / 26C62 ([safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152)). The guide tests treat values such as 79, 81 and 99 as invalid selections ([guide_tests.blood:22-36](../menubar/popover/guide_tests.blood#L22-L36)).
- Earlier Clot evidence: Phase 8.1 read choices 80, 85, 90, 95, 100 ([standalone-charge-control.md:396-412](standalone-charge-control.md#L396-L412)); Phases 8.4, 8.7 and 8.8 set and restored 85, 90 and 95 while unplugged ([standalone-charge-control.md:300-325](standalone-charge-control.md#L300-L325), [189-210](standalone-charge-control.md#L189-L210), [177-186](standalone-charge-control.md#L177-L186)); the only physical cutoff observed is at 80% on AC ([standalone-charge-control.md:263-297](standalone-charge-control.md#L263-L297)). The 100% choice remains simulated only.

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| Apple's Charge Limit setting offers 80% to 100% on Apple silicon Macs with macOS 26.4 or later. | [Apple Support 102338](https://support.apple.com/en-us/102338#chargelimit); also [102397](https://support.apple.com/en-us/102397). | Apple-documented |
| On Mac16,12 / 26C62 the unprivileged `availableChargeLimitsWithError:` returned exactly 80, 85, 90, 95, 100; writes of 85, 90 and 95 unplugged, each restored to 80, were read back by a fresh process and System Settings. | [standalone-charge-control.md:396-412](standalone-charge-control.md#L396-L412), [standalone-charge-control.md:300-325](standalone-charge-control.md#L300-L325), [189-210](standalone-charge-control.md#L189-L210), [177-186](standalone-charge-control.md#L177-L186). | Verified in Clot |
| The Apple Shortcuts editor also offered only 80, 85, 90, 95 and 100 on this host. | [independent-charge-control.md:37-55](independent-charge-control.md#L37-L55). | Verified in Clot (Shortcuts path) |
| On macOS 27 the PowerUI slider setter clamps targets below 80%. batt bypasses this by having its **root** daemon write the agent's root-owned preferences (`com.apple.smartcharging.topoffprotection`, `MCLFeatureState`, `mclLimitValue`) and posting `com.apple.smartcharging.defaultschanged`; its target range is 10–99 and 100 releases the limit. | [batt `powerui.h`](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.h) (“slider setter clamps targets below 80%”), [`powerui.m`](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.m) (`checkPreferenceAccess` requires `geteuid() == 0`), [compatibility notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md). | Third-party report |
| AlDente 1.39 says charge limits below 80% now require enabling a toggle in Charge Settings; its FAQ (as recorded in [standalone-charge-control.md:440](standalone-charge-control.md#L440)) says it sets the system limit from 1.39 and offers a separate lower-target option. AlDente 1.40 notes that its helper tool was updated and an administrator password may be requested once after updating. | [AlDente 1.39 release notes](https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.39); [AlDente 1.40 notes](https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.40); [AlDente features](https://apphousekitchen.com/aldente-overview/features/#charge-limiter); [FAQ](https://apphousekitchen.com/faq/). | Third-party report |
| SMC charge keys are not an alternative: Clot's unprivileged probe found `CHTE`/`CH0B`/`CH0C` not found and `bfD0`/`bfE0`/`bfF0` not privileged; batt reports the macOS 27 keys are gated even for root. | [smc/README.md:35-58](../smc/README.md#L35-L58); [batt compatibility](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md). | Verified in Clot (probe); third-party for macOS 27 gating |
| Whether sub-80 limits are accepted, registered, enforced or restored on 26C62 through any unprivileged path is untested. | The [separate administrator experiment](charge-management.md#supervised-75-experiment--30-december-2026) does not establish an unprivileged write. | Hypothesis / unverified |

### What Clot must not claim

- That macOS officially supports limits below 80%, or that Clot can offer them through its current unprivileged interface.
- That `availableChargeLimitsWithError:` returning five values proves no other percentage is possible on every macOS build; it proves what this host's service offered.
- That another app's sub-80 feature means Clot could add it without root, a helper or private preferences.

### Feasibility and boundaries

- **Public API:** none found for a Mac charge limit. Clot's write path is already a private, host-pinned PowerUI interface; its read guard deliberately rejects any option list other than the observed five.
- **Unprivileged PowerUI:** offers only 80–100 on this host, and third-party reports say the macOS 27 slider setter clamps below 80. A lower target would require either a different interface or bypassing the setter.
- **Root-owned preference writes:** In a separately approved one-shot experiment on this Mac, an administrator process saved 75%. Two registrations still showed 85% on battery before disappearing. Both showed 75% on reconnect. The undocumented preference schema, delayed registration and inconsistent Settings display are significant risks. No app build includes that writer.
- **SMC:** gated on macOS 27 and excluded from Clot; the diagnostics remain disabled ([smc/README.md:6-13](../smc/README.md#L6-L13)).
- **Enforcement remains separate:** macOS still charges occasionally to 100%, resumes after drops, and may use battery power when above a lower target ([Apple Support 102338](https://support.apple.com/en-us/102338); [plugged-in-charge-limit.md:142-147](plugged-in-charge-limit.md#L142-L147)). Sub-80 targets would increase the time spent at low charge and the number of edge cases, with no verified recovery path if the setting becomes disabled.
- **Privacy and privilege boundary:** Clot's existing read/write path stays unprivileged and host-pinned. Root preference writes, SMC, a helper, and any new persisted data are outside this design; supporting lower limits through them is not proposed.

### Safety, consent, readback, crash and sleep

A lower limit is not inherently unsafe, but it widens the gap between the saved target and the battery level. That makes battery draw on AC, calibration overrides, discharge on unplug, and misreading a full-charge override more likely. Any future support would need exact readback of the lower target, verified enabled/disabled semantics, handling of macOS overrides, a minimum-value policy, and evidence that the value survives quit and restart. None of that exists unprivileged on 26C62.

### Conditional research plan (not approved, not scheduled)

1. **Watch the public surface only.** A future macOS release or SDK could add a documented charge-limit API, or the unprivileged `availableChargeLimitsWithError:` could start offering values below 80. This cannot be learned by probing on 26C62; it requires a host where that is already reported or a documented API.
2. **If a future supported host offers lower values unprivileged:** first a separately approved read-only inventory (offered list, enabled flag, System Settings display); then a decision to revise the canonical option list, read guard and tests; then a supervised, reversible unplugged trial with independent readback and System Settings confirmation. Results would apply only to that host/build.
3. **Keep privilege separate.** The approved experiment was outside the app. Its result cannot authorize future changes. Any new trial requires its own consent, independently checked baseline, recovery procedure and explicit stop conditions.

**Decision: keep the picker at 80–100%. Show external values and registration only for reference.**

## 3. Sailing Mode with independently configurable stop and restart thresholds

### Current Clot behavior

- Clot sets one ceiling. The charging guide states that while plugged in, charging can resume after a drop of more than 5 percentage points, that macOS may charge to 100% for calibration, and that Clot cannot set a separate restart percentage ([guide.blood:6-7](../menubar/popover/guide.blood#L6-L7), [menubar/README.md:436-447](../menubar/README.md#L436-L447)). It does not predict a restart level.
- The independent lower threshold exists only in the isolated `policy/` package. It has no FFI, executable, hardware effect or production import ([policy/README.md:3](../policy/README.md#L3), [policy/README.md:69-74](../policy/README.md#L69-L74)).
- The sailing simulation shows two configurations reaching 80% and falling to 75%: the 70–80 policy keeps `Holding`, the 75–80 policy releases to `BelowLimit`; they still differ at 78% on the way back up ([policy/README.md:27-39](../policy/README.md#L27-L39), tested in [policy_tests.blood:26-40](../policy/policy_tests.blood#L26-L40)). Both would send the same 80% ceiling to macOS.

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| With Charge Limit, the Mac charges to within a few percentage points of the limit, stops, and resumes if the level drops more than 5% while connected to power. macOS may occasionally charge to 100%. | [Apple Support 102338](https://support.apple.com/en-us/102338#chargelimit). | Apple-documented |
| No documented public setting for a Mac battery restart threshold was found in 7,812 SDK headers/interfaces/stubs. ActionKit's `SetBatteryChargeLimitAction` has only `limit` and `setUntilTomorrow`. PowerUI's 77 `PowerUISmartChargeClient` method names include no separate resume-threshold setter with readback; strings such as `EngagedFloor`/`EngagedCeiling` and `lastUsedLeewayWithError:` establish no contract. | [standalone-charge-control.md:110-135](standalone-charge-control.md#L110-L135). Static review only. | Verified static review; runtime semantics unverified |
| Clot's earlier 100% limit readings cannot be treated as evidence of an active target or a temporary override; the PowerUI image has several internal limit fields. | [standalone-charge-control.md:128-135](standalone-charge-control.md#L128-L135). | Static analysis |
| batt's native macOS 27 mode uses a single upper target and ignores any lower-limit delta; lower thresholds exist only in its legacy, firmware-managed or adapter modes, which use SMC keys or wall-power switching under a root daemon. Adapter mode is enforced only while batt is awake and needs sleep handling. | [batt usage — Upper and lower charge limit](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md); [compatibility notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md). | Third-party report |
| AlDente Pro's Sailing Mode recharges when the battery falls to a configured interval below the charge limit; it is implemented by AlDente with its helper, not described as a macOS threshold. Its docs also say Sailing Mode is not intended to actively discharge and that the battery may barely move. | [AlDente features — Sailing Mode](https://apphousekitchen.com/aldente-overview/features/#sailing-mode). | Third-party report |
| Whether this host resumes at exactly 5 percentage points, or at a different point depending on state, is not measured. Clot's only AC cutoff observation was a single 80% stop. | [standalone-charge-control.md:287-292](standalone-charge-control.md#L287-L292). | Hypothesis / unverified |

### What Clot must not claim

- That Clot can set a lower restart threshold, or that macOS offers one.
- That an 80% setting restarts at exactly 75% or at exactly “limit minus 5”.
- That the `policy/` sailing simulation predicts macOS behavior, or that Clot's guide is a guarantee of the resume level.
- That a restart threshold inferred from PowerUI strings or method names exists.

### Feasibility and boundaries

There is no unprivileged interface to set and read back a second threshold. Emulating one by rewriting the ceiling on AC would (a) require writes while plugged in, which are not verified and are refused by policy, (b) bypass the unplugged, user-confirmed review, (c) fight macOS's own 5% resume rule, and (d) need a background loop that could overwrite a later edit or miss sleep/quit. That is outside Clot's boundaries and is why the independent threshold stays simulated. Third-party ranges rely on SMC/adapter control or helper daemons.

### Safety, consent, readback, crash and sleep

An independent lower threshold is a continuous control loop, not a one-time setting. It would need verified setter and readback for both thresholds, OS enforcement across sleep, wake, process exit and reboot, conflict handling for independent edits, thermal and low-battery floors, and a way to stop without leaving the Mac in an unintended state. None is available. The current simulation involves no hardware, privilege or persisted data; any future version would still have to stay unprivileged and avoid new data collection.

### Conditional research plan (not approved, not scheduled)

Revisit only if an unprivileged interface can set and read back both thresholds, leaves macOS in control across sleep and process exit, and respects independent edits. Then: align the pure `policy/` model with the verified semantics, test every boundary offline, and run a separately approved supervised trial that observes both sides of each threshold, unplug/replug, sleep/wake and calibration. Until then the simulation stays disconnected from production. No change to guide copy is proposed.

**Decision: stay simulated. No code change.**

## 4. Controlled discharge with verified cancellation and protection across sleep or crash

### Current Clot behavior

- Clot has no discharge command and never requests an adapter switch, `powerd` restart, sleep prevention or privileged helper ([standalone-charge-control.md:142-169](standalone-charge-control.md#L142-L169)).
- A lower saved limit can change what macOS does next, but Clot cannot control when battery draw starts or stops. The picker guidance and confirmation warn that macOS may use battery power even while plugged in ([guide.blood:17](../menubar/popover/guide.blood#L17), [dialog.blood:322-332](../menubar/experimental/panel/dialog.blood#L322-L332), [menubar/README.md:444-447](../menubar/README.md#L444-L447)).
- Clot's synthetic regression covers a drop from 84% through 80% to 74% on external power: negative current yields unavailable battery flow, no limit alert and no runtime estimate ([connected_tests.blood](../menubar/popover/connected_tests.blood), [standalone-charge-control.md:159-163](standalone-charge-control.md#L159-L163)). It does not observe hardware discharge.

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| No documented public discharge or adapter-switching API for a Mac battery was found. The SDK search surfaced only unrelated APIs; the PowerUI image contains the string `DischargingToMCL`. | [standalone-charge-control.md:149-158](standalone-charge-control.md#L149-L158). A state name supplies no request, cancellation or expiry guarantee. | Verified static review |
| Apple documents that charging stops near the limit and resumes after a drop of more than 5% while connected; it does not document a user-requested discharge. | [Apple Support 102338](https://support.apple.com/en-us/102338#chargelimit). | Apple-documented |
| PowerUI's extended read-only fields can disagree; a single limit read cannot establish the enforced target or an active discharge state. | [standalone-charge-control.md:24-65](standalone-charge-control.md#L24-L65), [plugged-in-charge-limit.md:141-146](plugged-in-charge-limit.md#L141-L146). | Verified in Clot (read-only) |
| On macOS 27, if the battery is above a lower native limit, macOS may drain it toward the target while plugged in; the MagSafe LED can stay green while this happens. | [batt compatibility notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md). Not observed on 26C62. | Third-party report |
| batt's Force Discharge cuts wall power through an adapter control with optional timed re-enable (`--for=…`) and a deadline persisted across daemon restart and reboot; in clamshell mode cutting power causes sleep unless a global sleep-disable option is set, which its docs warn can overheat or drain a Mac in a bag. Its experimental no-drain mode requires restarting `powerd` and checking other apps' sleep assertions. | [batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md); [compatibility notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md). Root daemon. | Third-party report |
| AlDente's Discharge “simulates unplugging” with its helper and deactivates at the limit; it disables sleep in clamshell mode, and its docs say sleep behavior is unpredictable and should not be relied on for schedules. | [AlDente features — Discharge](https://apphousekitchen.com/aldente-overview/features/#discharge); [Schedule](https://apphousekitchen.com/aldente-overview/features/#schedule). Helper-based. | Third-party report |

### What Clot must not claim

- That lowering the saved limit “starts discharge”, “stops charging” or guarantees battery draw.
- That a battery falling while plugged in is necessarily caused by the limit; “Not charging” and a percentage do not identify the cause ([CONTRIBUTING.md:24-25](../CONTRIBUTING.md#L24-L25)).
- That `DischargingToMCL` is a controllable state, or that Clot can cancel or time-limit a discharge.
- That a delayed app timer, sleep assertion or helper could provide crash-safe protection.

### Feasibility and boundaries

- **Public:** no documented discharge, cancellation or adapter-control API.
- **Private PowerUI:** a state string and limit fields only; no verified request, cancellation or expiry contract. Extra getters already disagree in read-only checks.
- **Adapter switching / `powerd` / SMC:** privileged or outside the app's boundary, with documented risks. batt's docs describe clamshell sleep when wall power is cut, a global sleep-disable option that can let a Mac overheat or drain in a bag, and the `powerd` restart and other apps' sleep-assertion checks its no-drain mode needs ([batt usage — Enable/disable power adapter and Prevent sleep when adapter is disabled](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md); [batt compatibility notes](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md)). Clot's Phase 12.5 note records the third-party report of adapter switching including sleep with the lid closed ([standalone-charge-control.md:153-158](standalone-charge-control.md#L153-L158)), and its comparison notes a helper whose death can leave charging off ([standalone-charge-control.md:433](standalone-charge-control.md#L433)). Clot does not switch the adapter, restart `powerd`, prevent sleep or use a helper.
- **Lowering the limit alone** is not a discharge command; it is a persistent setting change with no cancellation or floor.

### Safety, consent, readback, crash and sleep

Any future controlled discharge would need: a separately identifiable request; a verified active-discharge readback; verified cancellation; a configurable safe minimum level; a time limit enforced even if Clot crashes or the Mac sleeps; protection against clamshell sleep and thermal limits; respect for manual edits and disconnects; and a guaranteed safe state when the controller dies. A user-space timer cannot provide that. Nothing in the reviewed interfaces meets these requirements. Any future observation would record only public power state and normalized fields, with no identifiers; adapter switching, `powerd`, SMC and root remain outside Clot.

### Conditional research plan (not approved, not scheduled)

- **Only if a documented public API** exposes a distinct discharge request, active-state readback, cancellation and OS/firmware-enforced expiry or minimum-level protection across sleep and crash: model the state machine offline (including cancel, conflict, thermal stop, low-battery floor and sensor loss), then a supervised, bounded, lid-open trial with a safe minimum and explicit stop, then separate product approval.
- **Read-only observation (optional, separately approved):** with the user changing a limit in System Settings on AC (not through Clot), sample public power state over time to document whether battery draw occurs on 26C62. This would refine the guide's caution but would not test any discharge command. It is not scheduled.

**Decision: no discharge command; keep out of Clot. No code change.**

## 5. Automatic charging schedules, missed times and independent changes to the saved limit

### Current Clot behavior

- The only scheduled feature is the opt-in **Daily Limit Reminder** ([menubar/README.md:449-464](../menubar/README.md#L449-L464)). It stores one five-minute-grid local time plus an enabled flag in a single preference code ([reminder_model.blood:1-93](../menubar/popover/reminder_model.blood#L1-L93)) and submits one repeating `UNCalendarNotificationTrigger` with identifier `clot.daily` ([notifications.m:79-141](../menubar/popover/notifications.m#L79-L141), [charging-architecture.md:59-75](charging-architecture.md#L59-L75)).
- The reminder never reads or changes the limit and contains no battery reading or limit. Any change still requires opening Clot, a fresh read, unplugged power, review and confirmation ([reminder.blood:14-23](../menubar/popover/reminder.blood#L14-L23), [surface.blood:99-113](../menubar/popover/surface.blood#L99-L113), [main.blood:44-113](../menubar/experimental/panel/main.blood#L44-L113)).
- Live evidence: on 25 December 2026 a reminder set for 20:20 was accepted and delivered as a banner while Clot was closed, and persisted after relaunch ([phase-13-verification.md:201-203](phase-13-verification.md#L201-L203)). Replacing the time while enabled, pending-removal past a future slot, and a fresh permission prompt were not observed live ([phase-13-verification.md:396-408](phase-13-verification.md#L396-L408)).

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| Clot's reminder is a notification request handled by macOS; delivery timing depends on macOS, sleep and Focus. It cannot launch `ClotLimit` or change a limit. | [menubar/README.md:456-464](../menubar/README.md#L456-L464), [notifications.m:94-141](../menubar/popover/notifications.m#L94-L141). | Verified in code and partly live |
| Every actual limit write requires unplugged power, a fresh baseline, a one-minute deadline and an explicit “Set to N%”; the write is sent once and never retried or auto-restored. | [main.blood:44-113](../menubar/experimental/panel/main.blood#L44-L113), [powerui.blood:263-322](../menubar/experimental/panel/powerui.blood#L263-L322), [plugged-in-charge-limit.md:65-86](plugged-in-charge-limit.md#L65-L86). | Verified in code/tests |
| The saved limit persists after Clot quits and can be edited independently in System Settings, by Shortcuts or by another manager. A scheduled Clot write could not know who changed it unless it performed a fresh read. | [standalone-charge-control.md:300-325](standalone-charge-control.md#L300-L325), [independent-charge-control.md:57-63](independent-charge-control.md#L57-L63), [plugged-in-charge-limit.md:148-150](plugged-in-charge-limit.md#L148-L150). | Verified in Clot (persistence) |
| Apple's Shortcuts action metadata lists `Set Until Tomorrow` for a charge-limit change, but Clot does not invoke Shortcuts, and crash/reboot recovery for that path is unverified. | [independent-charge-control.md:15-21](independent-charge-control.md#L15-L21), [independent-charge-control.md:55-63](independent-charge-control.md#L55-L63). | Verified static metadata; recovery unverified |
| AlDente Pro's Schedule runs actions such as Set Charge Limit, Top Up, Calibration and Discharge. Its docs warn that tasks do not run while asleep or off, that sleep behavior is unpredictable, that an optional “Automatically Catch Up on Missed Tasks” can accumulate missed tasks, and that execution may be up to ten minutes late. | [AlDente features — Schedule](https://apphousekitchen.com/aldente-overview/features/#schedule). Helper-based. | Third-party report |
| batt's schedule triggers calibration, checks wall power before starting, posts a reminder and skips the run if power is still unavailable after about five minutes. | [batt usage — Scheduling automatic calibration](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md). Root daemon. | Third-party report |

### What Clot must not claim

- That Clot can schedule charge-limit changes, or that a scheduled change would be safe or confirmed.
- That a reminder is a schedule to change the limit, or that it reads or displays the limit.
- That a missed schedule would “catch up” safely; a late unattended write is not equivalent to a confirmed one.
- That macOS notification delivery is exact.

### Feasibility and boundaries

Clot has no background write path and deliberately no write on AC. A schedule firing while Clot is closed cannot obtain the required fresh confirmation, power check and baseline readback; if it did write, it would be an unattended write that bypasses the unplugged, user-confirmed review. A notification that opens Clot still needs a user to review and confirm while unplugged, so it is a reminder, not an automatic change. The existing reminder already covers the safe version of “notify me at a time to review my limit.” Multiple reminders or per-day reminder schedules would be a notification product feature, not charging control, and are not proposed here. The reminder stores only one local time and switch, contains no battery reading or saved limit, and needs no new privilege ([SECURITY.md:82-89](../SECURITY.md#L82-L89)); any future schedule work must likewise avoid background helpers and extra battery-data collection.

### Safety, consent, readback, crash and sleep

If actual scheduled changes were ever considered, the design would need: an explicit policy for missed times (skip, never silently catch up); a definition of what happens if Clot was closed, asleep, updated or crashed; a fresh power, host and baseline read before any write; conflict detection against independent changes; no catch-up storm after days offline; no automatic restore over a newer value; and clear user consent per change. No verified OS or unprivileged interface supplies this. The safest missed-time behavior for any future notification feature is still to do nothing but remind.

### Conditional research plan (not approved, not scheduled)

- **Automatic writes:** not pursued. Revisit only if macOS exposes an OS-owned scheduled limit action with a documented contract for readback, independent edits, missed times and expiry, and even then only as a separate product decision that preserves fresh confirmation.
- **Reminders:** no Phase 15 research is needed. If the owner later wants reminder improvements, they can be evaluated as pure notification features with no charge-limit launcher.

**Decision: keep automatic limit changes out; the daily reminder is the only schedule shipped. No code change.**

## 6. Temperature-based charging protection once reliable temperature readings exist

### Current Clot behavior

- Temperature is read only from IOPowerSources `Temperature`; it must be a non-floating `CFNumber` in −40…100 °C, otherwise `None` ([details.blood:147-172](../menubar/preview/details.blood#L147-L172)). It is displayed as an integer with `°C` or an em dash ([details_model.blood:14-26](../menubar/preview/details_model.blood#L14-L26), [details_model.blood:80-85](../menubar/preview/details_model.blood#L80-L85), [menubar/README.md:646-647](../menubar/README.md#L646-L647)). It is not stored in History and no code acts on it.
- The `policy/` package has a thermal guard that returns the advisory name `ThermalHold`, overriding ordinary advice and releasing only after valid Normal input, at or below the lower threshold and after dwell. It uses synthetic `ThermalState.Normal/Hot/Unknown` inputs, has no sensor integration and emits no command ([policy/README.md:60-74](../policy/README.md#L60-L74), [policy.blood:137-185](../policy/policy.blood#L137-L185)).
- The Phase 13 temperature investigation is desk-only and recommends keeping IOPowerSources plus the em dash until one supervised, unprivileged, read-only observation on the target Mac; a registry fallback is conditional on that observation ([battery-temperature.md:5-18](battery-temperature.md#L5-L18), [battery-temperature.md:225-288](battery-temperature.md#L225-L288)). No live temperature observation has been made on Mac16,12 / 27.3 (26C62).

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| `kIOPSTemperatureKey` (`"Temperature"`) in the IOPowerSources description is documented as a signed integer `CFNumber` in °C, but the API warns keys may be absent. | SDK `ps/IOPSKeys.h:474-484` and `ps/IOPowerSources.h:289-305`, reviewed in [battery-temperature.md:30-55](battery-temperature.md#L30-L55). | Apple-documented; presence on this host unverified |
| Registry temperatures exist, but type and unit are undocumented and the layout changed in macOS 27: root `Temperature` is deci-K, root `VirtualTemperature` is centi-°C, and macOS 27 reports point to `AppleSmartBatteryPack → BatteryData → Temperature` as centi-°C. A magnitude or range check cannot distinguish the units. | [battery-temperature.md:65-78](battery-temperature.md#L65-L78), [battery-temperature.md:146-165](battery-temperature.md#L146-L165), [battery-temperature.md:182-223](battery-temperature.md#L182-L223). | Apple open-source driver + third-party reports; not verified on this host |
| SMC temperature keys are reached through the same AppleSMC client that Clot excludes; macOS 27 gates charge keys even for root, and Clot's earlier unprivileged probe was denied or not found on six charge keys. | [battery-temperature.md:167-173](battery-temperature.md#L167-L173), [smc/README.md:35-58](../smc/README.md#L35-L58). | Verified in Clot (probe); third-party for macOS 27 gating |
| macOS already manages battery temperature: Apple's general device guidance says charging may pause temporarily in extreme temperature conditions, and software may limit charging above 80% when the recommended battery temperatures are exceeded. | [Apple — Maximizing Battery Life and Lifespan](https://www.apple.com/batteries/maximizing-performance/); [Apple Support 102338](https://support.apple.com/en-us/102338). General device guidance, not a Mac-specific threshold contract. | Apple-documented |
| Third-party AlDente Pro “Heat Protection” pauses charging above a configurable maximum battery temperature (it suggests 35 °C) with a five-minute hysteresis and disables protection during calibration. It uses a helper and reads temperature through its own source. | [AlDente features — Heat Protection](https://apphousekitchen.com/aldente-overview/features/#heat-protection). | Third-party report |
| Clot has no verified live temperature reading on this host, no documented update cadence or accuracy, and no verified unprivileged actuator that can pause and resume charging. | [battery-temperature.md:290-297](battery-temperature.md#L290-L297); actuator evidence in items 1–4. | Hypothesis / unverified |

### What Clot must not claim

- That Clot currently reads a reliable battery temperature, or that the value is cell temperature rather than a pack or board sensor.
- That `ProcessInfo.thermalState` is a battery temperature; it is system thermal pressure, not a reading ([battery-temperature.md:175-180](battery-temperature.md#L175-L180)).
- That the offline `ThermalHold` advice reflects or predicts this Mac's charging behavior.
- That Clot can pause or resume charging in response to temperature, or that any particular threshold is safe.
- That a temperature-based cutoff is needed because macOS does not protect the battery; Apple's general device guidance says charging may pause temporarily in extreme temperature conditions and software may limit charging above 80% when the recommended battery temperatures are exceeded (not a Mac-specific threshold).

### Feasibility and boundaries

There are two independent blockers:

1. **Sensor.** Clot's only shipping source is the documented IOPS key, which may be absent. A registry fallback would be undocumented, needs fixed per-source units, a supervised read-only observation first, and a new review ([battery-temperature.md:225-246](battery-temperature.md#L225-L246)). Even a positive observation gives a reading at Clot's refresh cadence, not a safety-rated continuous thermal sensor.
2. **Actuator.** No unprivileged, verified interface exists to pause and resume charging independently. `setMCLLimit:error:` changes a persistent saved limit and is unverified on AC; SMC is excluded; adapter switching is out of scope; no public API was found.

Because both are missing, temperature-based protection cannot be implemented or responsibly promised. The `policy/` thermal model remains an offline advisory demonstration only.

**Privacy and privilege boundary:** the proposed observation is unprivileged and read-only, prints only presence, type and raw values for the single selected internal battery, does not persist or commit data, and excludes SMC, root, service open, private frameworks and network access ([battery-temperature.md:248-252](battery-temperature.md#L248-L252)). Any future temperature protection must stay within the same boundaries; none of it may add telemetry or raw dumps.

### Safety prerequisites (all must hold before any actuation)

1. A documented or fully validated live battery temperature source with known unit, location, accuracy and refresh behavior; fail closed on missing, stale, wrong-type or inconsistent values.
2. A verified reversible actuator with readback that macOS or the firmware keeps safe if Clot quits, crashes, sleeps or is updated; Clot must never be the only thermal safety layer.
3. A conservative policy with hysteresis, minimum dwell, cooldown and sensor-loss behavior; never resume charging on stale or missing data; never override macOS thermal protection or calibration.
4. Explicit user consent, a visible active state, manual cancellation, and tested stop behavior.
5. Separate written approval for any live observation or trial, and a separate safety review before any code.

### Conditional research plan (not approved, not scheduled)

1. **Step 1 — temperature observation only.** Execute the supervised, owner-approved, unprivileged read-only observation specified in [battery-temperature.md:278-288](battery-temperature.md#L278-L288): which IOPS and registry keys exist on Mac16,12 / 26C62, their CF types and raw values, sampled more than once; apply the decision gate at [battery-temperature.md:229-238](battery-temperature.md#L229-L238). No SMC, root, service open or write. Outcome: keep IOPS + dash, or add the fixed-rule fallback under a separate code review.
2. **Step 2 — passive observation (only if a reliable reading exists).** With separate approval, observe temperature alongside public charging state during ordinary AC use and macOS thermal pauses. No control, no History storage unless separately reviewed. This could inform explanatory copy, not protection.
3. **Step 3 — actuation research only after a verified actuator exists.** Design the offline policy and tests first, then a supervised, bounded, reversible trial that never depends on Clot for safety. No such actuator is available today.

**Decision: research only; no temperature-based actuation; thermal policy stays simulated. No code change.**

## 7. Battery calibration assistance respecting macOS safeguards

### Current Clot behavior

- Clot provides instructions only. The guide's “Charge to full once” section points to **Charge to Full Now** in the macOS battery status menu, and “How limits work” says macOS may charge to 100% for calibration ([guide.blood:4-7](../menubar/popover/guide.blood#L4-L7), [menubar/README.md:436-447](../menubar/README.md#L436-L447), [menubar/README.md:466-478](../menubar/README.md#L466-L478)).
- Clot has no calibration sequence, no discharge command, no forced full charge, no sleep prevention and no verified hardware test of the 100% setting ([standalone-charge-control.md:184-186](standalone-charge-control.md#L184-L186), [CONTRIBUTING.md:60-65](../CONTRIBUTING.md#L60-L65)).

### What is known, reported and unverified

| Claim | Evidence | Label |
| --- | --- | --- |
| Whether using Optimized Battery Charging or Charge Limit, the Mac occasionally charges to 100% to maintain accurate battery state-of-charge estimates. | [Apple Support 102338](https://support.apple.com/en-us/102338). | Apple-documented |
| Apple describes built-in software and hardware that manage charging patterns and battery temperature, recommends avoiding ambient temperatures above 35 °C, and suggests around 50% charge for long-term storage. The reviewed Apple pages do not ask users to run a manual drain-to-zero calibration cycle on Apple silicon Macs. | [Apple — Maximizing Battery Life and Lifespan](https://www.apple.com/batteries/maximizing-performance/). | Apple-documented |
| Third-party apps confirm that macOS may start a 100% calibration charge on its own and that third-party tools cannot interrupt it: AlDente 1.40 says macOS sometimes charges to 100% and AlDente cannot interrupt it; batt says macOS may still charge to 100% for battery maintenance; Battune says it does not claim to override that behavior. | [AlDente features — Calibration Mode](https://apphousekitchen.com/aldente-overview/features/#calibration-mode); [AlDente 1.40 notes](https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.40); [batt usage](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md); [Battune hardware support](https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md). | Third-party report |
| Third-party calibration automation is elaborate: AlDente's Calibration Mode discharges to 10%, charges to full, restores the limit, pauses Heat Protection during calibration, and offers a choice after a macOS calibration. batt's Auto Calibration runs `DischargeToThreshold` (default 15%) → `ChargeToFull` → `HoldAfterFull` (default 120 minutes) → `DischargeAfterHold` → `RestoreAndFinish`, prevents idle sleep, and notes macOS can still force sleep when the lid closes. | [AlDente features — Calibration Mode](https://apphousekitchen.com/aldente-overview/features/#calibration-mode); [batt usage — Auto Calibration](https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md). Helper/root daemon. | Third-party report |
| Clot cannot run any phase of such a sequence: no discharge command, no verified 100% write, no background write path, no sleep prevention and no temperature-based control. | Items 1, 4 and 6 above; [powerui.blood:82-105](../menubar/experimental/panel/powerui.blood#L82-L105). | Verified in code/docs |

### What Clot must not claim

- That Clot can calibrate the battery, or that a Clot-guided deep discharge or forced full charge improves battery health or capacity.
- That macOS requires the user to run a manual calibration cycle, or that draining to 0% is advisable.
- That Clot can force, stop, shorten or detect a macOS calibration charge; a single limit read may not distinguish it from a 100% setting or an override.
- That third-party calibration results on other machines apply to this Mac.

### Feasibility and boundaries

Automating calibration would combine the riskiest parts of items 1, 4 and 6: deep discharge (possibly while plugged in), forced 100%, long unattended writes, sleep prevention, thermal exposure and crash-safe restoration of the prior limit. Clot has none of the required verified interfaces and excludes the helper/root/sleep-prevention mechanisms third-party tools rely on. The safe, respectful role for Clot is education: explain that macOS occasionally charges to 100% by design, that charging may resume after a drop of more than 5%, that **Charge to Full Now** is the macOS action for a one-time full charge when available, and that battery health or unexpected shutdowns should be checked in System Settings or with Apple. Clot should not instruct users to drain the battery to 0%.

### Safety, consent, readback, crash and sleep

If Clot ever presented calibration information, it must be clearly marked as an explanation of macOS behavior, not a procedure Clot performs. Any future OS-owned calibration state should be read-only and fail closed when unavailable. No automated sequence, scheduled calibration or “calibrate” button is proposed. Calibration information is static guide text: it adds no data collection, persistence, privilege or control path.

### Conditional research plan (not approved, not scheduled)

No Clot automation is planned. Revisit only if a documented public API exposes an OS-owned calibration state or request with OS-enforced safeguards; even then the first step would be read-only display and instructions, with any request requiring separate approval and OS-owned expiry. Any copy change to the guide is a separate docs/product decision, not part of this research note.

**Decision: instructions only; keep calibration automation out of Clot. No code change.**

## Cross-cutting guardrails

These apply to every item above and to any future Phase 15 work:

- **Read-only standard monitor and CLI.** They use public IOPowerSources APIs only and contain no charging controls, helper, SMC entry point, login item, sleep prevention or root requirement ([CONTRIBUTING.md:11-29](../CONTRIBUTING.md#L11-L29), [SECURITY.md:20-23](../SECURITY.md#L20-L23)).
- **Writes only in separately built previews, with explicit confirmation.** `ClotLimit` is installed only in the separately built previews (`--experimental`, `--preview`, `--popover`), which all set `EXPERIMENT=1` and stage and install the panel; the standard build does not ([build.sh:75-95](../menubar/build.sh#L75-L95), [build.sh:177-187](../menubar/build.sh#L177-L187), [build.sh:288-292](../menubar/build.sh#L288-L292)). A write needs a fresh read, unplugged power, Cancel as the default, a one-minute deadline, one setter call and independent readback ([main.blood:44-113](../menubar/experimental/panel/main.blood#L44-L113), [powerui.blood:263-322](../menubar/experimental/panel/powerui.blood#L263-L322), [plugged-in-charge-limit.md:65-86](plugged-in-charge-limit.md#L65-L86)).
- **Never retry an uncertain write or silently restore.** Uncertain outcomes say to check System Settings; Clot does not overwrite a newer value ([SECURITY.md:9-13](../SECURITY.md#L9-L13), [SECURITY.md:90-100](../SECURITY.md#L90-L100), [standalone-charge-control.md:350-354](standalone-charge-control.md#L350-L354), [standalone-charge-control.md:426](standalone-charge-control.md#L426)).
- **No unattended writes, new privileges, SMC, root or private frameworks outside separately approved research.** No background loop that reapplies a limit. SMC diagnostics stay disabled and never run as root ([roadmap.md:205-209](roadmap.md#L205-L209), [CONTRIBUTING.md:60-65](../CONTRIBUTING.md#L60-L65), [smc/README.md:6-13](../smc/README.md#L6-L13)).
- **No temperature-based actuation.** Temperature is display-only; thermal policy stays offline.
- **No schedule that bypasses fresh review.** Reminders may notify; they never write.
- **No overclaim from one machine or trial.** Simulated, physical and preview observations stay distinct; third-party reports stay labelled; static metadata and matching signatures are not runtime proof ([CONTRIBUTING.md:65-77](../CONTRIBUTING.md#L65-L77)).
- **Privacy.** No serial numbers, hardware identifiers, usernames, hostnames, personal paths, raw logs or unsanitized screenshots in reports, fixtures or commits; use synthetic values ([CONTRIBUTING.md:26-29](../CONTRIBUTING.md#L26-L29), [SECURITY.md:7-13](../SECURITY.md#L7-L13)). None of the items here adds network access, telemetry, accounts or persisted data.
- **Signing and notarization are not prerequisites for research.** Ad-hoc local previews are for supervised testing only; research diagnostics stay outside every bundle ([CONTRIBUTING.md:56](../CONTRIBUTING.md#L56), [charge-status/README.md:1-21](../menubar/experimental/charge-status/README.md#L1-L21)). A future shipping decision involving PowerUI would separately need to address Apple's distribution rules ([standalone-charge-control.md:444-448](standalone-charge-control.md#L444-L448)).

## Research roadmap

Nothing below is approved or scheduled. Priority reflects how much a step could change a decision, not user demand. Effort and risk are desk estimates.

| Item | What evidence would move it forward | Priority | Effort | Risk | Gate / status |
| --- | --- | --- | --- | --- | --- |
| 6 — temperature source (display only) | The supervised, unprivileged, read-only observation already specified in [battery-temperature.md:278-288](battery-temperature.md#L278-L288), followed by its decision table. | **Medium** — the most concrete next step, and it improves a display claim, not charging control. | Low–medium (one disposable read-only probe, two or three samples, separate pack-count step). | Low if strictly read-only and owner-supervised. | Owner's fresh written approval for the probe and pack-count step; no SMC/root/service open/write. |
| 1 — one-click full charge | Zero-write sampling with the existing reader while the **user** starts **Charge to Full Now** in macOS UI; evidence that macOS owns expiry and the saved limit stays N% across quit, crash, sleep, unplug and later edits; a documented public API would supersede all of it. | Low–medium (observation is useful; a Clot request is far off). | Medium for observation; high for any write validation. | Low for read-only observation; high for persistent 100% + timer restore, which is excluded. | Fresh approval for the read-only observation; a separate gate for any request; unchanged saved limit must be demonstrated, not assumed. |
| 2 — below 80% | A documented public API, or a supported host where the unprivileged offered choices include values below 80; first verified by read-only inventory. | Low (blocked). | High if it needs privileges; medium if a future public API appears. | High for root preference/helper routes; outside Clot's boundary. | No live work on 26C62; a new host/OS and a separate product decision. |
| 3 — Sailing Mode | An unprivileged interface that sets and reads back both thresholds and leaves macOS in control across sleep and exit; then observed behavior on both sides of each threshold. | Low (stay simulated). | High. | Medium–high (continuous background control). | No candidate interface; a separately approved supervised trial only after one exists. |
| 4 — controlled discharge | A documented public request with active-state readback, cancellation, safe minimum and expiry enforced through crash and sleep; optional read-only observation of normal drain on AC. | Lowest (highest risk). | Very high. | High (clamshell sleep, deep discharge, heat, adapter left off). | No candidate interface; keep out. |
| 5 — automatic schedules | A fresh-confirmation path that never runs unattended, handles independent edits and defines skip-not-catch-up missed-time behavior; or an OS-owned scheduled limit contract. Reminder improvements need no Phase 15 gate. | Low for writes; reminders already shipped. | High for writes; low for any reminder-only product work. | High for unattended writes; low for reminders. | No candidate interface; keep automatic limit changes out. |
| 7 — calibration assistance | Only an OS-owned calibration state/request exposed by a documented public API, presented as read-only information or instructions. | Low (instructions only). | Not estimated; no automation planned. | High if automated (deep discharge, heat, sleep, long unattended writes). | No gate; keep out. |

**What would not count as evidence:** a matching Objective-C selector; a string in a framework image; one stationary battery percentage or a success return; another app doing it with root, a helper, SMC or private preferences; a single trial on another model or build; or a third-party report without readback and expiry. Any future live step still needs a written procedure, fresh explicit approval and a stop/cleanup plan ([roadmap.md:309-319](roadmap.md#L309-L319), [plugged-in-charge-limit.md:223-299](plugged-in-charge-limit.md#L223-L299)).

## Open questions

1. On macOS 27.3 (26C62), what does Clot's four-call read return during and after a user-started **Charge to Full Now**, and does System Settings still show the original saved limit?
2. Does `com.apple.system.powersources.chargingtofulloverride` (reported by batt) exist and change state on 26C62, and is it distinguishable from a saved 100% limit?
3. Do `temporarilyOverrideMCLTargetSoC:error:` and `temporarilyDisableMCL:` ever get used by the macOS menu, and if so with what entitlement, accepted values, expiry and readback?
4. Is there any documented public interface, current or announced, for a temporary full charge, a below-80 limit, a restart threshold, discharge, schedules or calibration state?
5. Why does the PowerUI slider setter clamp below 80% while root-owned preferences accept lower targets (third-party report), and does any unprivileged route exist on a future macOS?
6. On 26C62, does a lowered limit actually cause battery draw on AC, at what level and for how long, and how does it interact with clamshell sleep?
7. Which temperature keys exist on Mac16,12 / 26C62, with what CF type and raw value, and do independent candidates agree within 1.00 °C? (Step 1 above.)
8. What update cadence, accuracy and location would a battery temperature reading have, and is it sufficient for anything beyond display?
9. Does macOS expose a supported way to observe an active calibration charge without private frameworks or root?
10. Should the guide mention battery health checks or Apple service for persistent sudden shutdowns or erratic percentages, without prescribing deep discharge?

## References

### Local files

**Roadmap and policy**

- [docs/roadmap.md:176-204](roadmap.md#L176-L204) — Phase 15 items and guardrails; [roadmap.md:309-319](roadmap.md#L309-L319) — verification and approvals.
- [policy/README.md](../policy/README.md) — simulated advisory model, sailing simulation, thermal guard, limits.
- [policy/policy.blood:114-224](../policy/policy.blood#L114-L224) — `policy_step`, including thermal precedence and cooldown.
- [policy/policy_tests.blood:26-40](../policy/policy_tests.blood#L26-L40) — same-ceiling, different-lower-threshold divergence.

**Charging evidence**

- [docs/standalone-charge-control.md](standalone-charge-control.md) — Phase 7.3, 8.1–8.8, 12.1, 12.2, 12.4, 12.5; in particular lines [9-22](standalone-charge-control.md#L9-L22) (Charge to Full Now and private selectors), [24-65](standalone-charge-control.md#L24-L65) (override checks), [67-84](standalone-charge-control.md#L67-L84) (conditions before an override), [94-140](standalone-charge-control.md#L94-L140) (Sailing Mode), [142-169](standalone-charge-control.md#L142-L169) (controlled discharge), [177-186](standalone-charge-control.md#L177-L186) (100% unverified), [263-297](standalone-charge-control.md#L263-L297) (80% AC stop), [396-412](standalone-charge-control.md#L396-L412) (observed choices), [444-456](standalone-charge-control.md#L444-L456) (support and next step).
- [docs/plugged-in-charge-limit.md](plugged-in-charge-limit.md) — evidence tables, decision, and conditional trial protocol.
- [docs/independent-charge-control.md](independent-charge-control.md) — Shortcuts metadata and supervised 80→85→80 trial; requirements for future experiments.
- [docs/phase-13-verification.md:396-408](phase-13-verification.md#L396-L408) — live verification status summary.

**Temperature**

- [docs/battery-temperature.md](battery-temperature.md) — source evaluation, unit pitfalls, fail-closed rules, conditional implementation plan and supervised observation plan.
- [smc/README.md](../smc/README.md) — disabled diagnostics and Phase 3B.3 result.

**Clot code**

- [menubar/experimental/panel/powerui.blood:82-105](../menubar/experimental/panel/powerui.blood#L82-L105) — checked signatures; [203-255](../menubar/experimental/panel/powerui.blood#L203-L255) — fresh read; [263-322](../menubar/experimental/panel/powerui.blood#L263-L322) — guarded single write and readback.
- [menubar/experimental/panel/limits.blood:23-30](../menubar/experimental/panel/limits.blood#L23-L30) — five choices; [99-136](../menubar/experimental/panel/limits.blood#L99-L136) — exact option list and read guard; [147-196](../menubar/experimental/panel/limits.blood#L147-L196) — plan, guard, verify.
- [menubar/experimental/panel/main.blood:17-19](../menubar/experimental/panel/main.blood#L17-L19), [44-113](../menubar/experimental/panel/main.blood#L44-L113) — consent checks and review flow.
- [menubar/experimental/panel/power.blood:14-31](../menubar/experimental/panel/power.blood#L14-L31) — unplugged provider check.
- [menubar/experimental/panel/safety.blood:141-152](../menubar/experimental/panel/safety.blood#L141-L152) — host pin.
- [menubar/experimental/panel/dialog.blood:275-305](../menubar/experimental/panel/dialog.blood#L275-L305) — Cancel default; [322-332](../menubar/experimental/panel/dialog.blood#L322-L332) — raise/lower/100% copy.
- [menubar/experimental/charge-status/README.md](../menubar/experimental/charge-status/README.md) and [reader.m:25-42](../menubar/experimental/charge-status/reader.m#L25-L42), [100-132](../menubar/experimental/charge-status/reader.m#L100-L132) — read-only comparison diagnostic.
- [menubar/popover/surface.blood:99-113](../menubar/popover/surface.blood#L99-L113) — ready/hint; [223-267](../menubar/popover/surface.blood#L223-L267) — read on open/refresh only; [306-338](../menubar/popover/surface.blood#L306-L338) — review launch.
- [menubar/popover/guide.blood:4-19](../menubar/popover/guide.blood#L4-L19) and [guide_tests.blood:22-52](../menubar/popover/guide_tests.blood#L22-L52) — guide copy and tests.
- [menubar/popover/reminder.blood:14-23](../menubar/popover/reminder.blood#L14-L23), [reminder_model.blood:1-93](../menubar/popover/reminder_model.blood#L1-L93), [notifications.m:79-141](../menubar/popover/notifications.m#L79-L141) — daily reminder.
- [menubar/popover/connected_tests.blood](../menubar/popover/connected_tests.blood) — synthetic external-power drop regression.
- [menubar/preview/details.blood:147-172](../menubar/preview/details.blood#L147-L172) and [details_model.blood:14-26](../menubar/preview/details_model.blood#L14-L26), [80-85](../menubar/preview/details_model.blood#L80-L85) — temperature read and display.
- [menubar/README.md](../menubar/README.md) — [how limits work](../menubar/README.md#L436-L447), [daily reminder](../menubar/README.md#L449-L464), [one-time full charge](../menubar/README.md#L466-L478), [power snapshot](../menubar/README.md#L577-L597).
- [menubar/build.sh:75-95](../menubar/build.sh#L75-L95), [177-187](../menubar/build.sh#L177-L187) — panel staging and packaging.
- [CONTRIBUTING.md](../CONTRIBUTING.md), [SECURITY.md](../SECURITY.md) — boundaries, privacy, review expectations.

### External sources (accessed 25 December 2026)

| Source | URL | Type | Used for |
| --- | --- | --- | --- |
| Apple Support 102338 — About Optimized Battery Charging and Charge Limit on Mac (published 6 April 2026) | <https://support.apple.com/en-us/102338> | Apple-documented | 80–100% limit; stop/resume after >5%; occasional 100%; Charge to Full Now |
| Apple Support 102397 — Charge your Mac laptop computer (published 7 October 2026) | <https://support.apple.com/en-us/102397> | Apple-documented | Charged to [%] Limit / Charging On Hold and Charge to Full Now |
| Apple — Maximizing Battery Life and Lifespan | <https://www.apple.com/batteries/maximizing-performance/> | Apple-documented | Thermal charging pauses/limits, ambient-temperature guidance, long-term storage guidance |
| batt usage guide, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/usage.md> | Third-party report | Native vs firmware/adapter modes; lower limit only outside native mode; one-time full charge; adapter discharge; auto calibration and schedule; root daemon |
| batt compatibility notes, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/docs/compatibility.md> | Third-party report | macOS 27 gated keys; native drain toward target; pending registration; adapter/no-drain caveats |
| batt `pkg/powerui/powerui.h`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.h> | Third-party source | Slider clamps below 80%; root-owned preference target; full-charge override read |
| batt `pkg/powerui/powerui.m`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.m> | Third-party source | Root-only preference access; `MCLFeatureState = 2`; `com.apple.system.powersources.chargingtofulloverride` notify read |
| batt `pkg/powerui/powerui.go`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/powerui/powerui.go> | Third-party source | Exact-target comments; registration checks; pending/override handling |
| batt `pkg/daemon/loop.go` and `pkg/daemon/chargeonce.go`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/daemon/loop.go> · <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/daemon/chargeonce.go> | Third-party source | Native one-time full charge disables and restores the limit; one-time target persistence |
| batt `pkg/daemon/scheduler.go`, commit `21182aae` | <https://github.com/charlie0129/batt/blob/21182aaea78608388db8b32da6c87b042396fdd3/pkg/daemon/scheduler.go> | Third-party source | Wake recalculation, precheck retries, next-run advance |
| AlDente features — Charge Limiter, Calibration Mode, Discharge, Heat Protection, Sailing Mode, Schedule, Top Up | <https://apphousekitchen.com/aldente-overview/features/> | Third-party report | Third-party feature behavior and caveats |
| AlDente 1.39 release notes | <https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.39> | Third-party report | Below-80% toggle; macOS 27 charge-control rebuild |
| AlDente 1.40 release notes | <https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/releases/tag/1.40> | Third-party report | macOS calibration cannot be interrupted; post-calibration options; schedules |
| AlDente FAQ | <https://apphousekitchen.com/faq/> | Third-party report | Helper/admin requirement and lower-target support |
| Battune hardware support, commit `6be344ef` | <https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/docs/HARDWARE_SUPPORT.md> | Third-party report | Mac16,12 / 27.0.1 read/write/restore; 100% normalized to disabled; calibration not overridden |
| Battune `NativeCharge.m`, commit `6be344ef` | <https://github.com/cykawatte/Battune/blob/6be344ef2a3b7027181fa396083d6b194d51a521/shared/NativeCharge/NativeCharge.m> | Third-party source | Uses `setMCLLimit:` and `disableMCL:`, not the temporary selectors |
| Apple open-source PowerManagement, commit `d415e455` | <https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/AppleSmartBatteryManager/AppleSmartBattery.cpp#L1523-L1536> | Apple open-source (not shipped binary) | Temperature units; referenced in [battery-temperature.md](battery-temperature.md) |
| MacSai PR #254; powerbar PR #2; Hammerspoon2 issue #611; Lastre issue #63; small-matter issue #11 | <https://github.com/iliyami/MacSai/pull/254> · <https://github.com/XDGFX/powerbar/pull/2> · <https://github.com/Hammerspoon/Hammerspoon2/issues/611> · <https://github.com/xleon/Lastre/issues/63> · <https://github.com/computeaholic/small-matter/issues/11> | Third-party reports | macOS 27 temperature layout evidence; detailed in [battery-temperature.md](battery-temperature.md) |
