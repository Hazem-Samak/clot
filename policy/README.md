# Charging policy simulations

This directory is a separate, isolated Blood package (`name: "policy"`, Blood 0.0.28). It has no entry point, no FFI, no dependencies and no executable. It does not call the reader, CLI, monitor, IOKit, CoreFoundation, SMC or any helper, and it has no hardware or command effects. The CLI and menu-bar apps exclude it. `./menubar/build.sh --test` runs the policy tests in a separate temporary package.

```sh
cd policy
BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood check
BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood test --dev --engine native
BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood test --release --engine native
```

## Controller verification

`driver.blood` accepts typed requests and per-operation grants. One step can
ask the injected service to execute once or read back a pending operation.
Only a fresh matching generation, target and owner can confirm a controller
state. The confirmation says nothing about measured current or enforcement.
`supervised_step` also checks an independent registration, heartbeat, lid,
source continuity and a separate expiry guarantee. Discharge carries its
target, floor and duration. A conflict or timeout requires review and cannot
trigger an automatic rewrite. A real actuator would still have to stop itself
safely through crashes, sleep, disconnects and missed heartbeats.

The only service implementation is the in-memory test layer. No live grant
issuer, timer or administrator transport exists in this package.

## Weekly departures and calibration

`weekly.blood` filters supplied occurrences by weekday and passes enabled
ones to the existing scheduler. A user skip closes that occurrence. The
caller supplies calendar resolution, weekday and stable occurrence IDs.
There is no clock, calendar service or persistent schedule here.

`calibration.blood` models a consented sequence to full, reserve, full
again and the original goal. Each full or settled milestone needs later
independent evidence. Timeouts are failures. The short simulated phase
budgets are for tests; they are unsuitable for physical cycling. Cancellation,
heat, conflicts, stale evidence and interruptions stop the sequence.

## Percentage model

All inputs are explicit synthetic values. The model is deterministic and returns a new state plus an advisory enum name. Advice names are descriptions only; none is a command, actuator request or write path.

```blood
let state = PolicyState.initial()
let decision = policy_step(state, PolicyConfig { lower: 75u64, upper: 80u64, min_dwell_s: 30u64 }, PolicyInput {
    now_s: 10u64, level: .Some(80u64), freshness: Freshness.Fresh,
    power: PowerState.Connected, thermal: ThermalState.Normal,
})
// decision.advice is an advisory name; decision.state is the next pure state
```

Example `lower = 75`, `upper = 80`, `min_dwell_s = 30` is illustrative only and is not a recommended policy or a claim about Apple charging limits.

### Sailing simulation

These two policies see the same connected, fresh readings at normal temperature:

| Simulated seconds | Level | Lower 70 / upper 80 | Lower 75 / upper 80 |
| ---: | ---: | --- | --- |
| 0 | 80% | `Holding` | `Holding` |
| 40 | 75% | `Holding` | `BelowLimit` |
| 50 | 78% | `Holding` | `BelowLimit` |

Starting at 78% without either history gives `Unavailable`. A low reading
while disconnected cannot release the hold. The [tests](policy_tests.blood)
repeat the comparison at five ceilings. See [what macOS can control](../docs/archive/research/standalone-charge-control.md#phase-124-sailing-mode).

### Config

`PolicyConfig { lower, upper, min_dwell_s }` is fixed for a run and uses simulated seconds. Valid config requires `0 <= lower < upper <= 100`; `min_dwell_s` may be 0. Invalid thresholds return `Unavailable` without changing state.

### Input

`PolicyInput` contains explicit simulated `now_s` (u64 seconds), optional `level` (valid when Some in 0..=100), `freshness` (`Fresh`/`Stale`/`Unknown`), `power` (`Connected`/`Disconnected`/`Unknown`), `thermal` (`Normal`/`Hot`/`Unknown`), and explicit `opted_out` (default false).

### Advice

| Advice | Meaning |
| --- | --- |
| `BelowLimit` | Valid ordinary policy region at/below lower, after a hold has cleared or with below-lower evidence. |
| `Holding` | Valid ordinary hold at/above upper, or through the band while the hold condition remains. |
| `ThermalHold` | Valid input while Hot or while cooling; overrides ordinary recommendations. |
| `Unavailable` | Fail-closed advisory for startup in-band with no history, invalid config, time regression, stale/absent/invalid level, or unknown power/freshness/thermal. |
| `Inactive` | External power explicitly disconnected; state is unchanged. |
| `Disabled` | Explicit user opt-out; state is unchanged. |

## Transitions and fail-closed choices

- **Precedence.** Explicit opt-out returns `Disabled`, then explicit disconnect returns `Inactive`; both return the state unchanged and have no effects. Then invalid config, time regression, and unusable input return `Unavailable`.
- **Startup.** `PolicyState.initial()` has no valid history. A fresh valid in-band startup (strictly between lower and upper) is `Unavailable`. At/below lower enters `BelowLimit`; at/above upper enters `Holding` immediately at the simulated time of that reading.
- **Ordinary hysteresis.** Once `BelowLimit`, the band stays `BelowLimit` until `level >= upper`. Entering `Holding` records the simulated entry time. Repeated reports at/above upper never extend that dwell. `Holding` stays through the band and releases to `BelowLimit` only when `level <= lower` and `now_s - entered_hold_s >= min_dwell_s` (boundary inclusive).
- **Thermal guard.** Freshness applies to the percentage level alone; the thermal observation is independent. With otherwise valid input, `Hot` immediately returns `ThermalHold` (even above upper or in the startup band). A `Hot` observation with valid config and non-regressing time records or renews thermal protection and `last_hot_s` even when the level is absent/stale/invalid or power is `Unknown`; that unusable step still returns `Unavailable`, and the next valid sample must wait for dwell since the most recent observed Hot (including partial samples). Explicit opt-out, explicit disconnect, invalid config and time regression return before recording Hot and leave state unchanged. While cooling (`ThermalHold` with Normal input), release to `BelowLimit` requires valid connected fresh Normal input at/below lower and `now_s - last_hot_s >= min_dwell_s` (inclusive); otherwise it stays `ThermalHold`. Cooling does not extend the timer.
- **Uncertainty and history.** Stale/unknown freshness, absent or >100 level, unknown power, and unknown thermal return `Unavailable`. They advance `last_time_s` when time is non-regressing and preserve ordinary hold mode, hold-entry time and existing thermal protection. The exception is an observed Hot with valid config/time, which records or renews thermal protection even on an otherwise unusable sample; explicit opt-out, explicit disconnect, invalid config and time regression change nothing. Thus temporary bad data cannot erase a hold or release a guard/dwell early.
- **Time safety.** Time is simulated `u64` seconds. A decrease versus `last_time_s` returns `Unavailable` and preserves the stored state without rewinding. Dwell subtraction checks `now >= since` before subtracting, preventing unsigned wrap even near `std.u64.MAX`.

## Limits of the percentage model

- Advisory simulation only: no executable, UI, persistence, scheduling, actuator, setter, battery hardware, SMC, helper or privilege path.
- Not imported by the CLI or menu-bar packages. Nothing in production consumes `PolicyAdvice`; it never emits a command or write.
- Discrete integer simulated seconds and fixed per-run configuration; no sensor/provider integration or claim about real charging controllers, charge limits, battery health or Apple firmware.
- `ThermalHold` uses the same `min_dwell_s` as the thermal cooldown for simplicity; `policy_step` has no sensor input or separate temperature margin.

## Simulated control sessions

Each scenario starts with a new state and passes the previous result to the
next step. All time values, readings, tokens and capabilities come from the
test. A request is a description that a test can inspect. There is no code
to deliver it. Creating another initial state discards all evidence, including
whether the previous session ended. The caller supplies conflict and ownership evidence. The
individual policies can run alone or submit proposals to the coordinator
in the same simulated step.

### One controller at a time

The [coordinator](coordinator.blood) compares simultaneous proposals with a
separate observation of who controls charging. For example, at a simulated
80% hold, Top Up might propose charging to full while a Sailing plan asks for
a pause. Neither proposal wins. The caller must resolve the conflict.

A number alone cannot identify the owner. A Top Up token, discharge owner
and session, and pause session and request belong to different operations.
Only the matching operation can propose cancellation, stop or resume. A
fresh observation must confirm the result before a new session can start.
A departure plan supplies timing advice only.

The coordinator binds its deadline on the first step. A pause reserves the
next request ID for resume. It keeps up to 64 IDs, then requires review
instead of discarding old IDs. The first matching ownership observation may
carry a thermal stop or Top Up cancellation. Resume needs a previously
confirmed pause. A stop takes priority over one competing start. Even after
a stop, a fresh clear observation and a separate step must precede new work.

Each policy remains responsible for its own consent, plan, sensor inputs and
deadlines. A caller must pass interruptions and conflicts through, including
a policy entering review. An absent owner alone requires review. To end a
Top Up naturally, `top_up_end_proof` must establish an explicit OS event,
fresh settings and the original limit for the active token. Pass that proof
to `coordinator_complete_top_up` on the same tick, with independent evidence
of no remaining owner. Both policies must agree on the previous active
time, baseline and expiry. A second fresh clear observation must follow.
A reappearing owner or another stop request triggers review.

Review blocks further requests. It cannot cancel an operation. The
[integration tests](coordination_tests.blood) and [Top Up completion
tests](completion_tests.blood) exercise these boundaries.

These checks are local to one simulation. Nothing here identifies a real
macOS session, proves that a request took effect or recovers control after a
crash. See the [macOS assertion review](../docs/archive/research/reversible-charging.md).

### Temporary Top Up

`top_up_start` assumes macOS can expire and cancel a one-time charge.
Neither capability is verified on hardware. A proposal needs explicit consent,
a confirmed AC hold at an enabled 80/85/90/95% limit, and agreement between
the saved value, registration and settings. Only fresh OS evidence for the
same token can establish that the session became active. A competing
override is a separate input.

A user request or unsafe reading can produce one cancellation for the owned
token. An inactive readback and unchanged saved limit must follow before the
deadline. Normal return, disconnect and expiry require a matching OS event.
The simulated deadlines (five seconds for acknowledgment, ten seconds for
cancellation, at most one day for expiry) are test bounds. There is no
persistent 100% setting, timed restore or retry.

### Sailing and temperature

`engine_step` combines the existing percentage policy with a temperature
guard and a simulated pause/resume exchange. For example, with zero
percentage dwell, a confirmed pause at 80% stays in effect at 75% for a
70/80 plan; a 75/80 plan can propose resuming at that point. The battery
percentage alone cannot establish who paused charging.

Both the session ID and request ID must match an independent observation.
The session keeps its original configuration. Pending requests time out
at the deadline, even if a matching response arrives at that instant.
An interruption during a pending request, a clock reversal or a gap over
five simulated minutes locks the session. A confirmed pause must be
verified again on AC after waking, disconnecting or losing power information.
Only a later sample can propose resuming. Unknown power interrupts pending
requests. Fresh evidence of another owner locks the session even during
sleep or while disconnected. A later matching token cannot clear the lock.
A lock blocks further requests. It cannot undo an action.

Use hundredths of a degree for the temperature input. With a trip at 3500
and margin 200, 3499 is below the trip, 3500 trips, and cooling to 3301
does not release the hold. With a 60-second dwell, the first fresh reading
at or below 3300 starts the clock. A reading at 3300 after 60 more seconds
can release the hold. A single cool reading after an hour without evidence
cannot do so. Zero dwell permits release on the first later cool sample.

The temperature guard restarts that clock after invalid or missing readings,
a warmer sample, a gap longer than the dwell or five minutes, or a break
in connected, awake observation. A duplicate timestamp cannot advance
cooling. A fresh hot reading can still trip protection while disconnected.
These rules describe the simulated engine. The separate percentage example
above has no temperature sensor.
The sensor range is a data validation bound. It says nothing about a
safe operating temperature.

### Controlled discharge

`discharge_start` requires explicit consent, an assumed verified capability
bound to a nonzero owner and session, an unoccupied controller, and a
level above the target. `discharge_step` requires independent ownership
evidence. For a simulated run with a 70% target, the first confirmed sample
at or below 70% requests a stop for that session. Only a later authoritative
observation can confirm it stopped. Unknown ownership, missed observations,
conflicts and ambiguous results require review. A review state cannot stop
a physical battery. A real system would need to enforce the floor and
expiry even if Clot were gone. The fixture bounds are synthetic.

### Departure schedule

`schedule_step` accepts a single immutable plan with an increasing occurrence
ID and a pre-resolved local departure minute. Estimate the lead by rounding
the percentage deficit divided by the supplied rate up to whole minutes and
adding the buffer. For example, 50% to 90% at 60 percentage points per hour
with a ten-minute buffer gives 50 minutes. For a 09:00 departure the only
possible proposal is at 08:10. It expires at 08:11. A late event cannot
replay it. This linear estimate cannot predict charge taper or thermal holds.

If the existing ceiling already covers the target, there is no proposal.
A changed plan needs a new occurrence ID. Supply minutes on a continuous
local timeline across days. A new ID cannot move time back, even after a
plan closes. A changed saved limit, concurrent
override, stale or unsafe reading, lost power, sleep, clock jump, ambiguous
or missing local minute, or changed zone cancels the occurrence. The test
supplies resolution and clock-change evidence. There is no calendar service,
persistent replay protection or connection to the preview’s Charge Reminder.
