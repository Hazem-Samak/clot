# Clot roadmap

**Approved 25 December 2026 · Frozen 0.12.0 Phase 10 preview (build 120) — Phase 14 Battery Info, History format v2, and Phase 16 interface work are implemented and offline-verified (final `--test` run and four ad-hoc bundle builds recorded 26 December 2026, early morning EET). The public source repository ([Hazem-Samak/clot](https://github.com/Hazem-Samak/clot); frozen 0.12.0 code commit `48eebd6`, docs/verification/publication commit `335103c`, subsequent docs/site/packaging commits leave app code and tests unchanged) and website ([hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/)) are published; there is no GitHub release/tag, signed binary/DMG, Homebrew tap or notarization, and the 0.12.0 UI has not been live-tested. The Phase 13 live session ran the 0.11.9 (build 119) bundle.**

Clot aims to be a free, open-source macOS battery manager that people can
leave running every day. Keep the app native, lightweight and useful offline,
with no account, telemetry, administrator access, privileged helper or manual
Shortcuts setup.

The 0.11.8 preview shipped persistent local History with 7-day and 30-day
views; 0.11.9 added faster History encoding, wake/retry recovery and clearer
charge-limit hints. A supervised live session on 25 December 2026 ran the
**0.11.9** bundle and verified the interactive UI and History, the normal
sleep/wake path, the daily reminder while Clot was closed, and short live
resource samples; it also found the Launch at Login blocker for ad-hoc builds
([0.11.9 record](phase-13-verification.md)).

The current working tree is **0.12.0 (build 120)**, still the Phase 10 preview
bundle (`local.clot.menubar.preview10`). It adds the **Battery Info** window and
local CSV export (Phase 14), **History format v2** with aggregate capacity
records and a discharging flag, **History chart inspection**, **menu-bar
display options**, grouped Settings and first-launch onboarding (Phase 16),
plus the completed Phase 15 desk research. **Phase 18:** the public source
repository [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) and website
[hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/) are now
published (no release/tag, DMG, Homebrew tap or custom domain yet).
**Final offline verification was recorded on 26 December 2026 (early
morning EET):** `./menubar/build.sh --test` exited 0 with 39 menu/state, 36
panel, 273 preview and 12 policy tests in development and release (plus the
offline notification bridge, offline History file bridge and 38 charge-status
cases), and all four menu-bar variants built ad-hoc and passed `blood check`,
`check_imports` and strict `codesign` verification. `build/Phase-10/Clot.app`
reads back as `local.clot.menubar.preview10` 0.12.0 / 120 (arm64), while
standard/Phase 9/Phase 8.6 read back 0.4.0/4, 0.9.1/91 and 0.8.6/86. These are
synthetic/offline results only: **none of the 0.12.0 UI or v2 persistence/upgrade
has been live-tested, there is no v2 codec benchmark or v2→v1-downgrade
fixture, no release DMG exists (only a removed local ad-hoc 0.12.0 DMG smoke
test), and nothing has been signed with a Developer ID or notarized; the source
repository and website are public, but there is no signed binary release.** Live battery-alert
delivery, a signed Launch at Login check, quantitative energy profiling,
interactive failure paths, additional-model/OS validation and an independent
security review remain open. See [Phase 13 live verification](phase-13-verification.md),
[Compatibility and security](compatibility-security.md),
[Advanced charging research](advanced-charging-research.md) and the
[release runbook](release.md).

The checklists track planned work. For features available in the 0.12.0
preview, see the [menu-bar guide](../menubar/README.md). Check off an item
when its behavior has been verified and documented; for investigations,
record the findings and any remaining limitations. Items below that are
checked as implemented or investigated are explicitly marked offline-only
where live verification is still pending.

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
- [ ] Verify Launch at Login registration, startup and removal on macOS.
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
trigger logic and cancellation.

**Launch at Login (still open).** The 25 December 2026 session was blocked
before registration: Settings showed Launch at Login disabled with
`Clot isn’t listed in Login Items.` and `SMAppService.mainAppService.status`
returned NotFound (3) both from the build path and from a temporary
`/Applications` copy. The bundle is ad-hoc signed with no team identifier, and
no valid code-signing identity was available. Registration, logout/restart
startup and removal were not exercised; the item needs a signed build
(Phase 18) or further investigation.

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
- [x] Let users export their history to a local CSV file.

**Status (0.12.0, offline-verified; not live-verified).** All eight items are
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
Offline coverage: 12 Health, 37 Insights, 31 store-v2, 40 History and 10 flow
tests; the final recorded run on 26 December 2026 passed the full preview
suite in development and release (39/36/273/12 across suites) and built the
0.12.0 Phase-10 bundle ad-hoc (readback 0.12.0 / 120). **No Battery Info or
CSV-export UI has been live-tested or visually verified, and no v2 codec
benchmark is recorded.**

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

**Status (0.12.0, implemented and audited offline; live UI checks pending).**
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
Covered offline by 273 preview tests (40 History including 6 caption-formatter
tests, 10 flow, 25 settings-model, 8 onboarding-model, 37 Insights, etc.) —
passed in the recorded 26 December 2026 final run in development and release,
with the 0.12.0 bundle built ad-hoc (readback 0.12.0 / 120) — and by static
and built-bundle symbol checks. **Not verified live:** every new window, onboarding,
Settings picker, History inspection interaction, Reduce Motion behavior and
VoiceOver output in a running app; no screenshots were regenerated for 0.12.0.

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
monitoring is independent of charging. The final 0.12.0 offline verification
(26 December 2026) confirmed the built-bundle boundary: the new
History/Battery Info/onboarding selectors are present only in the Phase-10
binary and absent from standard, Phase 9 and Phase 8.6. **Additional models/OS
builds, a distinct unsupported-host message in the popover, an independent
security review and extended stability runs are NOT done** — the two
"detect/future macOS" items are only partly addressed by the existing
fail-closed guards and the written update protocol. See the [compatibility and security](compatibility-security.md)
evidence matrix, [battery temperature](battery-temperature.md) and
[plugged-in charge limits](plugged-in-charge-limit.md). Each live check needs
fresh approval and the protocol in
[Phase 13 verification](phase-13-verification.md#approval-gates).

## Phase 18 — Public release

Plan for free, direct distribution. Keep donations optional and retain
Clot’s branding. Review [licensing and third-party assets](../README.md#license)
before publishing. The public source repository
([Hazem-Samak/clot](https://github.com/Hazem-Samak/clot)) and website
([hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/)) are
published; release tooling is in [`docs/release.md`](release.md),
[`packaging/`](../packaging/README.md) and [`site/`](../site/README.md).
**No GitHub release or tag, signed binary/DMG, Homebrew tap or notarization
exists yet — there is nothing downloadable to install.**

- [x] Prepare and publish the public GitHub repository. *Published at [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot): default branch `main`; first/code commit `48eebd6` ("Clot 0.12.0: battery intelligence, premium UI, and release preparation"; 186 tracked files at that commit); docs/verification/publication commit `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged; `build/`, `dist/`, `.blood/`, `hello/`, `/clot`, design-dropdown mocks and `.DS_Store` excluded via `.gitignore`; issue templates (`bug_report.yml`, `feature_request.yml`, `config.yml`) under `.github/ISSUE_TEMPLATE/`; private vulnerability reporting enabled; no Discussions. Optional follow-ups: branch/tag protection, remote CI status check.*
- [x] Distribute source under GPL-3.0-only with the required notices. *The public `main` tree carries `LICENSE` (GPL-3.0-only), `THIRD_PARTY_NOTICES.md`, and the OpenMono fonts with `OFL.txt` and matching hashes. No tagged binary release exists yet, so no per-release source tag/archive has been created.*
- [x] Launch the official website with supported hardware and known limitations. *Published at [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/) via GitHub Pages from the orphan `gh-pages` branch (built from `site/` via `git subtree split`), also set as the repository homepage; a read-only curl check on 26 December 2026 returned HTTP 200. Download, Homebrew and donation entries remain placeholders; no custom domain.*
- [ ] Provide a downloadable DMG installer. *`packaging/build-dmg.sh` is ready; it was tested locally with the ad-hoc 0.11.9 preview and a removed local ad-hoc 0.12.0 smoke test (2,419,518 bytes; not published). No release DMG exists and ad-hoc DMGs must not be published. Blocked on Developer ID signing and notarization.*
- [ ] Support installation through Homebrew. *`packaging/clot.rb` Cask template only (`ruby -c` passes; owner/repo set to `Hazem-Samak/clot`, `sha256` and bundle-ID placeholders remain); no tap is published.*
- [ ] Add optional automatic updates while preserving offline use. *Design only in `docs/release.md`; no updater code, network code or dependencies were added.*
- [ ] Offer a way to donate without restricting features. *Policy and site placeholder only; no live donation URL. Features are never gated.*
- [ ] Arrange Developer ID signing and notarization when Apple Developer membership is approved. *Blocked: 0 signing identities, no membership/certificate/notary credentials; 0.12.0 is ad-hoc local only and no notarization has been attempted.*

## Verification and approvals

Use the [scoped offline suite](../CONTRIBUTING.md#development-and-verification)
for routine checks. Batch physical tests where possible and record simulated
results separately from hardware observations. Live charging changes and
PowerUI diagnostics each require fresh, explicit approval. Obtain separate
approval before real permission prompts, login registration, publication
or paid enrollment.
