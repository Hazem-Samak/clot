# Clot roadmap

**Updated 30 December 2026.** Clot is a free, native macOS battery monitor.
Distribute GPL-3.0-only source for Apple silicon. Keep the standard app
read-only, local and usable without an account. The [0.12.1 preview](../menubar/README.md#phase-10-popover)
is an explicit opt-in.

- **Verified live:** [Phase 25](phase-25-verification.md) covered 0.12.1
  History navigation, an external file replacement, five relaunches and
  Welcome replay on one Mac. [Phase 20](phase-20-verification.md) covered startup,
  display settings, History, Battery Info and CSV export in the 0.12.0 preview
  on one Mac. A [follow-up](phase-20-verification.md#follow-up-damaged-and-unsupported-history) covered damaged and
  unknown-format History files. [Phase 13](phase-13-verification.md) covered
  sleep/wake and a daily reminder on 0.11.9.
- **Verified offline:** 0.12.1 (121) has 866 tests per mode (44 menu/state,
  23 CLI policy, 48 panel, 10 registration, 569 preview, 147 policy,
  20 diagnostic/recovery and 5 storage), 12 preference snapshots, both bridges, 99
  charge-status cases, 68 power cases, 219 confirmation cases,
  112 PowerUI guards and the presentation and History
  I/O fixtures. All four ad-hoc builds passed. The compiler reports `large_copy_struct` advisories, including
  `Routine`, `Routines` and Power Flow chart values. The [overnight review](overnight-review.md)
  records the earlier 0.12.0 results.
  See the [History v2 report](history-v2.md) before trying a different version.
- **Next:** prioritize [standalone charging controls](charge-management.md)
  while continuing stability measurements, compatibility and security review.
  See the [80% → 85% AC review](charge-management.md#check-80--85-on-ac)
  and the separate [administrator diagnostic](../controller/README.md).
  Older phase notes below describe the controls available at that time.

The checklists track planned work. For features available in the 0.12.1
preview, see the [menu-bar guide](../menubar/README.md). Check off an item
when its behavior has been verified and documented; for investigations,
record the findings and any remaining limitations. Items below that are
checked as implemented or investigated are explicitly marked offline-only
where live verification is still pending. Under the source-only release plan,
binary packaging/signing/publication items are parked and conditional, not
required work; Launch at Login uses the manual System Settings login-item
workaround because `SMAppService` is unavailable on ad-hoc builds, and no
login registration tests are planned.

## Phase 13 — Daily-driver reliability

History now covers 6 hours, 24 hours, 7 days and 30 days, is saved locally
across restarts for up to 30 days, and encodes and decodes faster in 0.11.9.
Gaps stay gaps, and restored samples never appear as fresh battery readings.
A supervised live session on 25 December 2026 exercised the normal sleep/wake
path, History clear and restore, reminder delivery while closed and short
resource samples; the awake-wake rule and retry-hint states were not triggered
and remain offline-verified. The temperature and plugged-in charge-limit
investigations are complete as desk research; the plugged-in decision is not
verified and keeps the unplugged requirement.

- [x] Preserve battery and power History locally across restarts. Document what is stored, how long it is kept and how to clear it.
- [x] Add 7-day and 30-day History views.
- [ ] Measure and reduce CPU use, memory use and energy consumption during idle monitoring and active use.
- [x] Improve sleep and wake recovery, including stale readings and missed samples.
- [ ] Verify real notification permissions, battery alerts and daily reminder delivery while Clot is closed.
- [ ] Verify Launch at Login registration, startup and removal on macOS. *Built-in `SMAppService` registration is not planned/tested under the source-only plan; manual System Settings → General → Login Items (+/–, stable app copy) is documented instead. A signed-build registration test is conditional only.*
- [x] Improve error messages and recovery when readings or charge-limit checks fail.
- [x] Investigate a reliable, read-only battery temperature source.
- [x] Investigate whether confirmed charge-limit changes can be made safely while plugged in. Keep the current unplugged requirement until verified.

**Status of the checked items.** The History items were verified offline in
0.11.8 and interactively on 25 December 2026 (History ranges and metrics,
Clear History cancel/confirm, a new History file, and persistence across quit
and relaunch). The 0.11.9 additions:

- *Sleep and wake recovery* is improved by the awake-wake rule, retry-budget
  reset, duplicate-wake coalescing and stale-only-clears-on-good behavior.
  Offline reducer and presentation tests cover those rules, and the normal
  physical sleep → wake path passed live on 25 December 2026: the app stayed
  alive, `history.bin` updated at wake, buckets 20:25–20:40 stayed empty
  between the 20:20 and 20:45 buckets, and the popover showed a fresh reading
  with no pre-sleep value presented as current. The awake-wake rule, missed
  sleep notifications and runtime reset were not observed live and remain
  offline-verified.
- *Error messages and recovery* are improved incrementally by the truthful
  retry-status hint and two clearer charge-limit hints. The hint mapping is
  covered by offline presentation tests. Live, the AC hint `Unplug to change
  your limit` and the disabled picker were observed; loading, unavailable,
  blocked abnormal-review, retry and failure-path copy were not observed live
  (offline tests or code review only).
- *Battery temperature source* is a completed desk investigation: see
  [battery temperature sources](battery-temperature.md). No live hardware or
  registry observation was run. The recommendation is to keep the documented
  IOPowerSources `Temperature` key and the em dash; a conditional registry
  fallback needs one supervised, owner-approved, unprivileged read-only
  observation on the target Mac first.
- *Plugged-in charge-limit changes* are a completed desk investigation: see
  [plugged-in charge-limit changes](plugged-in-charge-limit.md). No live read,
  write, child-process trial, or charge-limit change was run. Decision: **not
  verified; keep the unplugged requirement.** Any future live trial needs a new
  written procedure and fresh explicit approval.

**CPU, memory and energy (still open).** The 0.11.9 codec optimization speeds
up the History hot path in offline synthetic benchmarks (full 30-day store:
encode about 16–17× faster, decode about 11× faster, CRC about 24× faster) and
encode and CRC stack use was measured at about 51 KB. Live short samples on
25 December 2026 (Apple M4, macOS 27.3, 0.11.9) showed 0.0% CPU on all `top`
samples while idle and with the popover open at the 2 s refresh interval,
`top` MEM of about 54–56M, `ps` RSS of about 100 MB, 6 threads, and no History
rewrites while idle or during active ticks. These are short samples: they do
not prove leak freedom, energy was not quantitatively measured without
privileged tools, there is no pre-0.11.9 live baseline, and the 1 s interval
and post-close idle runs were not tested. Live energy and wakeup profiling
remain pending.

**Notifications (still open).** Live on 25 December 2026, notification
authorization was already allowed (no fresh prompt), and a daily reminder
scheduled for 20:20 was delivered as a banner while Clot was closed and
persisted after relaunch. Live battery-alert delivery was not observed: the
battery stayed at 80% on AC with the saved limit at 80% and reported Not
charging, and no adapter plug/unplug was performed. Pending reminder removal
past a future slot was not waited; offline and simulated tests cover the
trigger logic and cancellation. To avoid lock-screen/Notification Center
exposure, leave battery alerts and reminders off (or turn them off and clear
delivered notifications); History and CSV exports can also appear in backups,
so exclude or delete them if that matters.

**Launch at Login (still open; manual alternative for source-only builds).**
The 25 December 2026 session was blocked before registration: Settings showed
Launch at Login disabled with `Clot isn’t listed in Login Items.` and
`SMAppService.mainAppService.status` returned NotFound (3) both from the build
path and from a temporary `/Applications` copy. The bundle is ad-hoc signed
with no team identifier, and no valid code-signing identity was available. The
in-app `SMAppService` path remains unavailable on ad-hoc/local builds, and no
login registration tests are planned under the source-only release plan. The
documented alternative is for the user to copy a locally built app to a stable
location (for example `/Applications`) and add/remove it manually with **+**/**–**
in **System Settings → General → Login Items & Extensions** (Login Items on
macOS 13); the build script never installs or registers the app, and replacing
an ad-hoc bundle may require re-adding it. A signed-build Launch at Login test
is conditional only if a signed binary release is ever chosen.

The redacted session record, per-check results and cleanup checklist are in
[Phase 13 live verification](phase-13-verification.md). Interactive failure
paths and the remaining unexecuted checks above stay part of the reliability
work.

## Phase 14 — Battery intelligence

Use recorded observations to explain how battery health and usage change
over time. Label estimates and show when the available data is incomplete.

- [x] Chart battery health trends.
- [x] Show design capacity and current full-charge capacity when available.
- [x] Summarize individual charging sessions.
- [x] Track battery capacity loss over time.
- [x] Estimate daily energy consumption in watt-hours.
- [x] Show time spent at high charge levels.
- [x] Improve runtime estimates using observed usage patterns.
- [x] Show battery power in watts and direction alongside System Load
  while the popover is open. Reuse its refresh interval.
- [x] Add [Power Flow](../menubar/README.md#power-flow) with a five-minute
  chart, estimated battery energy in and out, and five optional menu-bar
  metrics. Keep the samples separate from History and charging decisions.
- [ ] Measure Power Flow refresh costs, check timer delivery and compare
  the readings with independent observations during an approved live test.
- [x] Let users export their history to a local CSV file.

**Status (0.12.0; offline-verified and exercised in the short [Phase 20 live session](phase-20-verification.md)).** All eight items are
implemented in the **Battery Info** window (Settings → **Battery Info…**),
computed locally from saved History by `insights_model.blood` and drawn by
`insights_view.blood`/`insights.blood`; see the
[menu-bar guide](../menubar/README.md#battery-info-and-csv-export-0120) and
[architecture notes](charging-architecture.md#phase-14-battery-intelligence-and-phase-16-interface).
Health trend (30 days with latest-reading age), design/full capacity and loss
from the 30-day peak come from the v2 capacity ring; charging sessions are
approximate groupings of recorded charging intervals (bridging up to 10
minutes); daily energy covers the last 7 local days (current UTC offset, or a
labelled UTC fallback); high-charge time is estimated at ≥80% from occupied
five-minute buckets; the runtime (24h) estimate is History-derived (not the
live session estimate) and is shown only when the newest recorded sample is at
most 30 minutes old; CSV export runs only on an explicit click and writes 13
aggregate columns with UTC timestamps to `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv`.
Historical offline coverage in the recorded 26 December 2026 early-morning
run: 12 Health, 37 Insights, 31 store-v2, 40 History and 10 flow tests passed
with the full preview suite in development and release (39/36/273/12 across
suites), and the 0.12.0 Phase-10 bundle built ad-hoc (readback 0.12.0 / 120).
The current snapshot corrects the estimates (charging sessions use the
confirmed latest reading timestamp of their first and last charging buckets;
daily energy accumulates fractional watt-hours and rounds once per day), shows
unsaved state when a History save fails, writes CSV through a separate atomic
no-clobber path that never overwrites an existing file (Clear History does not
delete exports), and records a synthetic v2 codec benchmark plus a modeled
v1-only downgrade fixture in [History v2](history-v2.md) (the fixture models
the documented v1 reader; it is not the original older binary). The
final offline run for the current snapshot passed 39 menu/state, 39 panel,
283 preview and 12 policy tests in development and release, with 38
charge-status cases, 62 fake PowerUI cases, and both notification and History
file bridges; preview includes 33 store, 40 Insights, 27 settings-model and 5
selection tests ([overnight-review.md](overnight-review.md)); the 273-preview
totals above remain historical for the original code. The short Phase 20 live
session exercised Battery Info and CSV export/contents
([phase-20-verification.md](phase-20-verification.md)); a
[follow-up](phase-20-verification.md#follow-up-damaged-and-unsupported-history) covered damaged and unknown-format files,
while export collision/failure alerts, visible unsaved state and other recovery
faults remain offline-only or unverified.

## Phase 15 — Advanced charging research

Each item depends on a safe, verifiable macOS interface. The current
preview offers a saved ceiling, a guide to Apple’s **Charge to Full Now**
action and a daily reminder. macOS decides when charging resumes.

- [x] Investigate a one-click full charge with automatic expiration managed by macOS and an unchanged saved limit.
- [x] Investigate configurable charge limits below 80%.
- [x] Investigate Sailing Mode with independently configurable stop and restart thresholds.
- [x] Investigate controlled discharge with verified cancellation and protection across sleep or a crash.
- [x] Evaluate automatic charging schedules, including missed times and independent changes to the saved limit.
- [x] Investigate temperature-based charging protection once reliable temperature readings are available.
- [x] Evaluate battery calibration assistance that respects macOS safeguards.

**Status: desk research complete; no code added.** All seven investigations are
recorded in [advanced charging research](advanced-charging-research.md)
(desk/code/public-source research only; no live reads, writes, diagnostics or
builds were run for it). Outcomes: one-click full charge stays **out of Clot,
instructions only** (the macOS **Charge to Full Now** menu action); limits
below 80% stay **80–100% research only**; Sailing Mode with independent
thresholds stays **simulated** (policy only); controlled discharge stays
**out**; automatic charging schedules stay **out** except the existing opt-in
daily reminder; temperature-based protection stays **research only** with no
actuation; calibration assistance is **instructions only**. No unsafe
capability, private selector, helper/root path or unattended write was added.
Two related desk investigations remain linked: [battery temperature](battery-temperature.md)
and [plugged-in charge limits](plugged-in-charge-limit.md) (unplugged
requirement retained).

Keep the standard monitor and CLI read-only. Preserve explicit confirmation
for changes, and never retry an uncertain write or silently restore a setting.
The approved research does not authorize unattended writes, new privileges
or live diagnostics. See the [charging evidence](standalone-charge-control.md),
[simulated policy](../policy/README.md) and [safety boundaries](../CONTRIBUTING.md#project-boundaries).

## Phase 16 — Premium interface

Keep the native AppKit controls, OpenMono typography and
[Clot palette](design-palette.md) consistent across Light and Dark modes.

- [x] Refine dropdown spacing and visual hierarchy.
- [x] Polish animations and transitions while respecting Reduce Motion.
- [x] Let users inspect individual readings and times on History charts.
- [x] Add an expanded battery information window.
- [x] Offer more menu-bar display options.
- [x] Improve keyboard navigation, VoiceOver descriptions and readability.
- [x] Introduce first-launch onboarding that explains permissions and supported features.
- [x] Organize Settings into clear sections.

**Status (0.12.0; implemented, audited offline and exercised in the short [Phase 20 live session](phase-20-verification.md)).**
Implemented: dropdown polish (hint text in primary color, fuller Review/picker/
root accessibility labels and help); a Reduce Motion audit across the popover
and utility windows; History chart column inspection (click/keyboard, selected
capsule, footer caption, VoiceOver labels, reset rules); the Battery Info
window; menu-bar display options **Icon + % / Icon only / % only**
(`ClotMenuBarDisplay`, legacy `ClotShowPercentage` migration, native menu
shows effective mode); keyboard/VoiceOver/readability improvements including
cleared Return modifier masks; five-page first-launch onboarding
(`ClotOnboardingSeen`, Skip/Back/Continue/Get Started, Return/Escape); and
Settings grouped under **Appearance & power** and **Menu-bar & startup**.
Covered offline by the final recorded 26 December 2026 run
([overnight-review.md](overnight-review.md)): **39 menu/state, 39 panel, 283
preview and 12 policy** tests in development and release, 38 charge-status
cases, 62 fake PowerUI cases, and both notification and History file bridges
passed; preview includes 40 History, 10 flow, 20 load, 33 store, 12 Health, 40
Insights, 27 settings-model, 8 onboarding-model and 5 selection tests. The
0.12.0 bundle built ad-hoc (readback 0.12.0 / 120), and static and built-bundle
symbol checks passed. The original recorded run's 273 preview tests (31 store,
37 Insights, 25 settings-model, 2 selection) are preserved as historical.
[Phase 20](phase-20-verification.md) covered onboarding, display settings,
the popover and History controls. Live Reduce Motion and VoiceOver checks
and a full layout review remain open. The site still uses synthetic images.

## Phase 17 — Compatibility and security

Track monitoring and charging support separately. Charge control is
currently restricted to Mac16,12 on macOS 27.3 (26C62). Full evidence, gaps,
risk register and the update protocol are in
[compatibility and security](compatibility-security.md).

- [ ] Validate additional Apple silicon MacBook models.
- [ ] Test additional macOS versions and document the results by model and OS build.
- [ ] Detect unsupported charging capabilities automatically while keeping monitoring available.
- [ ] Check compatibility with future macOS updates and disable controls when results are uncertain.
- [ ] Obtain an independent security review of the app and charging component.
- [ ] Run extended stability tests covering sleep, wake, power changes and long sessions.

**Status: documentation and fail-closed guards exist; the work items remain
open.** Only Mac16,12 on macOS 27.3 (26C62) has live evidence; no other Apple
silicon MacBook, macOS 13–26/27.0–27.2 build or Intel Mac has been validated
(artifacts are arm64-only). The charge-limit child checks the exact host/build,
method signatures, option list, enabled flag and power source and fails closed;
monitoring is independent of charging. The historical final 0.12.0 offline
verification (26 December 2026, early morning EET) confirmed the built-bundle
boundary: the new History/Battery Info/onboarding selectors are present only
in the Phase-10 binary and absent from standard, Phase 9 and Phase 8.6. The
current post-mission snapshot adds a read-only host/OS/arm64 preflight in the
popover, an explicit arm64 rule in the child host gate, a final host recheck
immediately before a confirmed write, distinct non-retry unsupported-host/build
status and copy (instead of inviting a retry), sticky blocking after an
unconfirmed or abnormal review until Clot restarts, and fake guard tests,
verified by the final offline run recorded in [overnight-review.md](overnight-review.md)
(39/39/283/12 in development and release, 38 charge-status cases, 62 fake
PowerUI cases, both bridges). The short [Phase 20 live
session](phase-20-verification.md) added limited 0.12.0 UI/History evidence on
that same host only. **Additional models/OS builds, extended 0.12.0 hardware/UI
checks (including live notifications/login, live charge changes, sleep/wake and
adapter transitions), quantitative energy, an independent external security
review and extended stability runs are NOT done** — the two
"detect/future macOS" items are only partly addressed by the fail-closed guards,
the current-tree changes and the written update protocol. See the [compatibility and security](compatibility-security.md)
evidence matrix, [battery temperature](battery-temperature.md) and
[plugged-in charge limits](plugged-in-charge-limit.md). Each live check needs
fresh approval and the protocol in
[Phase 13 verification](phase-13-verification.md#approval-gates).

## Phase 18 — Public release

Use [reviewed source](release.md) for distribution. Anyone with Apple silicon
and Command Line Tools can run `./packaging/build-local.sh`. The build needs
no Apple account, membership or certificate. For automatic startup, add a
stable local copy in System Settings → General → Login Items.

- [x] Publish the [GitHub repository](https://github.com/Hazem-Samak/clot)
  with issue templates and private vulnerability reporting.
- [x] Include the [GPL license and third-party notices](../README.md#license)
  in source and local builds, including the OpenMono font license.
- [x] Publish the [website](https://hazem-samak.github.io/clot/) with hardware
  limitations. GitHub Pages serves `gh-pages` independently of `main`.
- [x] Provide a [local build](../packaging/README.md) that verifies the
  compiler download and the finished bundles.
- [x] After approval, [deploy the revised site](../site/README.md) and
  check the live page, links and assets. *Verified 26 December 2026: remote
  `gh-pages` at `15b599f` matched `main:site` at `e6c4049`, GitHub Pages
  built it, all HTML, CSS and site assets byte-matched over HTTP 200 and all
  11 in-page anchors resolved. Later site edits need a fresh deployment and
  check; current local site edits (History backup/recovery/privacy wording,
  counts and scoped-test warning) are not deployed and await owner approval.*

Developer ID signing, notarization, a public DMG, a Homebrew cask and
automatic updates are outside this plan. The local DMG tests check packaging
behavior only. No payment or donation is required for any feature.

## Phase 19 — History reliability and verification

Current work is tracked offline-first; live hardware or UI checks still need
separate approval. Only items with recorded evidence are checked.

- [x] Offline History recovery behavior: 7 pure protection/recovery tests plus
  native bridge tests cover restore-state classification, save gating, the
  atomic no-clobber v1 upgrade backup, conflict handling and truthful
  recovery/clear copy without presenting old data as current. No live recovery
  test was run.
- [x] Offline measured performance for the current History changes: synthetic
  codec encode/returning-decode/in-place-decode medians are recorded in
  [History v2](history-v2.md); production restore uses the in-place decoder.
  These measurements are synthetic and do not prove live performance or energy.
- [x] CLI offline coverage and latest suite counts: 23 pure CLI policy tests in
  the isolated offline `--test` suite (no `PowerSourcesSys`, FFI manifest or
  live capability); live read remains disabled in root
  `battery_live_tests.blood.in`. At Phase 19, `./menubar/build.sh --test` passed
  39 menu/state, 23 CLI policy, 39 panel, 290 preview (including 7
  recovery/protection tests) and 12 policy tests in development and release —
  403 per mode — plus both bridges, 38 charge-status cases and 62 PowerUI
  guards, with zero skips; Phase 19 itself ran no live tests (the later Phase 20
  session is recorded above and in [phase-20-verification.md](phase-20-verification.md)).
- [ ] Resolve the five unsuppressed `large_copy_struct` lint advisories
  (`CapacityHistory`, `History`, `HistoryData`, `LoadHistory`,
  `RuntimeSession`); Blood `Copy` FFI requirements currently keep them open.
- [x] Documentation: contributor, user-facing and site copy updated for the v1
  backup/storage limits, failed-restore save gating, downgrade warning, latest
  counts and scoped tests. Site edits since the verified `gh-pages` deployment
  are local and pending owner approval; they are not deployed.

**Status:** Phase 19 merged in [PR #2](https://github.com/Hazem-Samak/clot/pull/2).

## Phase 20 — First launch and History on macOS

- [x] Reproduce and fix the first-launch crash. Test utility window presentation
  with and without an existing popover in both build modes.
- [x] [Verify the preview on one Mac](phase-20-verification.md) with disposable
  data: onboarding, display settings, a v1 upgrade and backup, Battery Info,
  export, restart, History charts and Clear History.
- [x] Record short open and closed CPU, memory and file replacement samples.
- [x] Verify recovery from damaged or unsupported files in the app. Damaged and
  unknown-format files were checked in the [Phase 20 follow-up](phase-20-verification.md#follow-up-damaged-and-unsupported-history);
  other recovery faults remain offline-only or unverified.
- [ ] Complete the [extended stability plan](compatibility-security.md#73-extended-supervised-stability-test-plan-proposal-requires-fresh-approval)
  with separate approval, including sleep/wake and adapter transitions.

## Phase 21 — Preview 0.12.1 (121)

- [x] Protect ordinary saves when the History file appears, disappears or
  changes. Explain how to keep unsaved readings and test recovery through
  the production Blood and Objective-C code with disposable files.
- [x] Reopen Welcome from Settings, step through recorded chart columns,
  distinguish sparse coverage from zero, and keep CSV output byte-compatible.
- [x] Stop advertising an unarmed retry and invalidate stale data when
  dispatch scheduling fails. Manual refresh and wake can still recover.
- [x] Measure [History codec and chart costs](history-v2.md#preview-0121-benchmark)
  and check 31 offscreen [native layouts](../menubar/popover/fixtures/layout/README.md).
- [x] Check linked symbols, validate the static site in CI and avoid duplicate
  builds when a PR branch is pushed. Pages deployment still needs approval.

Phase 21 used offline checks. [Phase 25](phase-25-verification.md) later
covered selected features on one Mac. Five large-copy advisories
remain: Blood 0.0.22 pointer reads and writes require `Copy` for the History
snapshot and its fields. Replacing that storage needs a separate design
and measurements. Live keyboard and VoiceOver checks, other disk faults,
the extended stability run and additional Macs remain open.

## Phase 22 — Unsupported charge-limit reads

- [x] Stop after the support query if the service does not return exactly 1.
  Keep the existing hardware and macOS allowlist, consent checks, readback
  rules and unavailable state. Monitoring remains independent.
- [x] Check the number of calls on supported and unsupported fake clients
  and run the 62-case PowerUI fixture in both modes. No private framework
  or hardware is needed. Live behavior on other systems remains unverified.

## Phase 23 — Local build verification

- [x] Keep compiler paths stable across build stages, bound HTTPS downloads
  and verify arm64 and exact signing identifiers in [local builds](../packaging/README.md).

## Phase 24 — Recovery after a missed dispatch

- [x] Discard late readings when dispatch fails. Keep manual recovery
  available and cover the failed scheduling path in the state tests.

## Phase 25 — Daily use on macOS

- [x] [Verify conflict recovery](phase-25-verification.md), five relaunches,
  chart navigation, Welcome replay and short resource samples on 0.12.1.
- [x] Accept the [12-hour passive baseline](phase-25-verification.md#12-hour-passive-baseline)
  at `1460073`. Four one-minute samples succeeded. Later checkpoints are missing.
- [ ] Complete the 24-hour run, including power transitions and longer
  interval checks. Record energy separately from process CPU and memory.

## Phase 26 — History and Battery Info performance

- [x] Derive the displayed runtime and its expiry from one History snapshot
  and trend calculation. If the deadline passes while the view is being built,
  schedule a repaint on the next run-loop turn.
- [x] [Reuse chart columns](history-v2.md#preview-0121-chart-queries) for
  navigation, bars and inspection buttons. Reuse the navigation snapshot
  and timestamp when displaying a selection.

In a synthetic release benchmark on Mac16,12 with Blood 0.0.22, 500,000
calculations of both minutes and deadline took a median 158.9 ms on
`1460073` and 79.9 ms with the shared estimate. Five runs per version
used the same 8,640 occupied five-minute buckets, with an on-battery
discharge trend and a varying query time. The result sums matched. This
measures the pure calculation; it excludes snapshot transfer, native
drawing and power use.

## Phase 27 — Battery Info trends and quieter charging alerts

- [x] Show how much evidence supports the runtime estimate and when a
  charging session has enough readings to estimate its net rate.
- [x] Add an energy calendar, daily and weekly comparisons, full-charge
  capacity changes and battery care guidance to the Trends page.
- [x] Add optional quiet hours and a repeat delay for charging transitions,
  independent of low-battery and limit alerts and the daily reminder.
- [ ] Exercise the new pages with keyboard navigation and VoiceOver.
  Check delivery with explicit permission in a separate supervised session.

These preview changes use the existing 30-day History v2 data and local
preferences. The Phase 25 stability baseline is still `1460073`.

## Phase 28 — Keyboard access and day inspection

- [x] Add Settings shortcuts for Battery Info, Notifications and Welcome.
  Use ⌘T to switch Battery Info pages.
- [x] Inspect a calendar day with the mouse or keyboard. Show estimated
  energy and coverage, keep gaps accessible and exclude future dates.
- [x] Check native button shortcuts, help, date tags and selection states
  in the [offscreen fixture](../menubar/popover/fixtures/layout/README.md).
- [ ] Confirm actual key delivery, focus order after refresh and VoiceOver
  announcements in a supervised session.

## Phase 29 — History restore memory

- [x] Avoid temporary duplicate tables for chronological restores. A full
  v2 file saves 192 KiB of temporary allocations in the decoder.
- [x] [Measure ordered and reversed input](history-v2.md#phase-29--history-restore-memory)
  and check v1/v2 compatibility, discarded duplicates and recovery after
  an invalid file. The five large-copy advisories remain open.

## Phase 30 — macOS deployment targets

- [x] Check the minimum macOS version in the final plist and every bundled
  executable, including the preview helper. The build targets macOS 13.0.
- [ ] Verify runtime behavior on older releases and additional MacBooks.

## Phase 31 — Getting started

- [x] Add an offline setup check for the standard monitor and preview.
- [x] Document [first launch, troubleshooting, updates and removal](getting-started.md).
  Explain manual Login Items and where to find Trends in the Welcome tour.
- [x] Show Overview and Trends in the README and website source using
  synthetic AppKit readings in both appearances.
- [ ] Publish the website changes after owner approval and check the live site.

## Phase 32 — Real-world resource use

- [x] Add an optional [idle wakeup check](idle-wakeups.md) and verify the
  measurement method with synthetic processes.
- [ ] Collect comparable idle and active samples on the current preview
  in a separate supervised run. Actual energy use remains unmeasured.
- [x] Record the [Phase 25 passive results](phase-25-verification.md#12-hour-passive-baseline) separately from any supervised
  sleep, wake, adapter, interval or notification delivery checks.

## Phase 33 — Standalone charge management

- [x] Offer manual **Charge Range** reminders and a Battery Settings shortcut
  on AC. Check their models and native controls offline.
- [x] Observe charge registrations and battery pack temperature on the test
  Mac. Add a read-only registration check and a display-only temperature fallback.
- [ ] Verify the shortcut, notification delivery and temperature display in
  the live preview. Keep this separate from the older Phase 25 run.
- [ ] Verify [plugged-in changes](plugged-in-charge-limit.md) and one-time
  full charging with an unchanged saved limit. Require evidence for each
  transition, cancellation and recovery.
- [ ] Determine which [advanced controls](advanced-charging-research.md)
  have a reversible implementation on this OS. Prioritize independent
  start/stop thresholds, then thermal protection, discharge, schedules
  and calibration. Test recovery across sleep, exit and restart.

## Phase 34 — Plugged-in trial preparation

- [x] Simulate a single 80% → 85% request in an isolated experiment.
  Check cancellation, stale requests and loss of AC. Keep the trial out of
  distributed source and the preview’s unplugged guard in place.
- [x] Verify the [supervised 80% → 85% change](plugged-in-charge-limit.md#phase-41-one-supervised-raise-on-ac),
  independent readback and manual recovery with the owner present.

## Phase 35 — Charging temperature alerts

- [x] Add optional 35–45 °C reminders on the tested host. Check exact
  threshold comparisons, rearming, invalid readings and native controls.
- [ ] Verify delivery during ordinary charging without inducing heat.
  Automatic thermal intervention still requires reversible pause and resume.

## Phase 38 — Charge Reminder

- [x] Support one recurring local reminder, daily or on a selected weekday,
  with an optional 80–95% plan. Preserve existing daily times and switches.
- [x] Check scheduling, editing, cancellation and notification text against
  an in-memory notification center. Keep charging changes manual.
- [x] Compare the next reminder with the battery level, saved limit and
  available charge estimate. Keep the comparison local and read-only.
- [ ] Verify weekly delivery and time-zone behavior in a supervised session.

## Phases 41–42 — Plugged-in changes and one-time charging

- [x] Add a [standalone saved-limit check](../menubar/experimental/charge-status/README.md#modes).
  Exercise two sequential client reads, changed settings, missing support
  and invalid results using fakes. Keep the extended comparison separate.
- [x] Compare the saved limit, Battery Settings, manual registrations and
  battery state in [one supervised AC raise](plugged-in-charge-limit.md#phase-41-one-supervised-raise-on-ac).
  Verify manual recovery while unplugged and recheck after reconnection.
- [x] Observe [charging toward 85%](plugged-in-charge-limit.md#phase-41-follow-up-charging-toward-85)
  after a second supervised raise from 80%. Charging stopped at a reported
  85% with the isolated app closed and AC still connected.
- [x] Show how to check charging status when the battery reaches the saved
  limit while macOS still reports charging. Test the guide offline.
- [ ] Check repeatability, interruptions and override behavior before
  considering direct AC edits in the preview. Other transitions need
  separate verification.
- [x] Simulate one consented Top Up with a session token, OS expiry and
  a separate cancellation check. Keep the saved limit unchanged.
- [ ] In a separate session, observe an owner-initiated **Charge to Full Now**
  across disconnect, relaunch and a later normal hold. Establish who owns
  expiry and cancellation before implementing a temporary request. A saved
  100% limit cannot substitute for a one-time charge.

## Phases 43–47 — Automation simulations

The [policy package](../policy/README.md) has no connection to a battery,
clock, helper or app. These checks model decisions under stated assumptions.
No macOS capability follows from a passing simulation.

- [x] Model a reversible pause with independent ownership evidence, a
  bounded response window and no automatic retry. Compare 70/80 and 75/80
  Sailing thresholds. Exercise heat, cooling and invalid temperatures.
- [x] Model one bounded discharge session. Require a fresh session match
  for cancellation and a separate observation that the session ended.
- [x] Calculate one departure plan with a charge-rate estimate and buffer.
  Reject missed times, ambiguous local times and changes to the plan.
- [x] Test [one controller at a time](../policy/README.md#one-controller-at-a-time)
  across simulated Top Up, discharge and pause requests. Review
  [macOS power assertions](reversible-charging.md) for ownership and recovery.
- [ ] Verify a reversible system control with independent readback,
  safe cancellation and OS-enforced expiry. Test each operation separately
  with consent. Prove recovery across interruptions and outside edits
  before considering integration. No background charging service is enabled.

## Phases 48–50 — Calibration, reliability and release

- [x] Explain above-limit readings in the preview guide without diagnosing
  a calibration cycle. Leave calibration to macOS. No forced discharge
  or full cycle is scheduled.
- [x] Cancel a redundant retry when a power update reuses an existing
  dispatch after a failed manual refresh. Check two million synthetic
  event sequences in automatic and manual mode.
- [x] Compare a reported limit outside the picker with two registration
  snapshots. Keep this information view-only. In a [separate experiment](charge-management.md#supervised-75-experiment--30-december-2026),
  75% was saved on battery and registered on AC after reconnecting.
- [x] Add an on-demand, view-only comparison for saved limits of 80–95%
  on AC. Test registration lag, missing data and interrupted checks offline.
- [x] Show time to a guided Sailing or Discharge threshold and identify a
  lower limit on AC. Verified with simulated readings only.
- [x] Observe 85% down to 75% on AC with three distinct zero-current
  updates at 75%. This checks settling from above.
- [ ] Verify a charging cutoff at 75% from below and recovery of the original
  setting independently. No automatic retry or restore is permitted.
- [ ] Run a separately approved 24-hour stability session on current code.
  Include sleep/wake, adapter transitions, actual idle wakeups and energy,
  notification delivery and accessibility. The accepted [12-hour baseline](phase-25-verification.md#12-hour-passive-baseline)
  consists of four one-minute samples on an earlier revision; it cannot
  establish uninterrupted operation or current energy use.
- [ ] Verify additional hardware and OS builds, complete an independent
  security review and compare real behavior with the [charge management goals](charge-management.md).
  Beyond the narrow 80% → 85% AC review, Clot still lacks general AC editing, a verified one-time override,
  independent automatic pause/resume, thermal intervention, controlled
  discharge and scheduled charging. Keep the stable release open.

## Verification and approvals

Use the [scoped offline suite](../CONTRIBUTING.md#development-and-verification)
for routine checks. Batch physical tests where possible and record simulated
results separately from hardware observations. Live charging changes and
PowerUI diagnostics each require fresh, explicit approval. Obtain separate
approval before real permission prompts, publication, paid enrollment, or any
signed binary release. Under the source-only plan, Apple Developer Program
membership, Developer ID signing, notarization, binary/tap/cask publication
and updater work are not scheduled; login registration tests are not planned
(use the manual System Settings login-item path for local ad-hoc builds).
