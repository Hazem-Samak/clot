# Overnight Implementation Mission

**Dates:** 25–26 December 2026 (overnight session)  
**Project:** Clot — native macOS menu-bar battery monitor with an optional charge-limit preview  
**Outcome:** Phases 14–18 completed as far as the environment allows; version **0.12.0 (120)** built and verified offline; source repository and website published; signed binary release remains blocked on Apple Developer credentials.

---

## 1. Mission objective

Finish Clot's remaining roadmap phases (14–18) to a release-ready state:

- **Phase 14:** Battery intelligence — History v2, battery health/capacity, charging sessions, daily energy, high-charge time, runtime estimates, CSV export.
- **Phase 15:** Advanced charging research — safe evaluation of seven advanced charging ideas without unsafe code.
- **Phase 16:** Premium interface — Battery Info window, onboarding, menu-bar display options, Settings sections, History chart inspection, dropdown/accessibility/Reduce Motion polish.
- **Phase 17:** Compatibility and security — model/OS matrix, threat model, release risk register, honest gaps.
- **Phase 18:** Public release — packaging/DMG tooling, Homebrew cask template, static website, public GitHub repository and Pages deployment.

Safety rules followed throughout: routine/offline tests only; no live charge-limit writes, SMC/root/private diagnostics, login-item registration, or physical power/sleep experiments without fresh explicit approval; standard menu-bar build and CLI stay read-only; synthetic test data only; no serials, usernames, hostnames, credentials or unredacted device logs published.

---

## 2. Final status snapshot

| Item | Status |
| --- | --- |
| Current Phase 10 preview | **0.12.0 (120)**, `local.clot.menubar.preview10`, arm64, ad-hoc signed |
| Standard monitor | 0.4.0 (4), `local.clot.menubar`, arm64, ad-hoc signed |
| Phase 9 preview | 0.9.1 (91), `local.clot.menubar.preview9`, arm64, ad-hoc signed |
| Phase 8.6 preview | 0.8.6 (86), `local.clot.menubar.preview86`, arm64, ad-hoc signed |
| Offline tests | **39** menu/state + **36** panel + **273** preview + **12** policy, dev and release; notification bridge, History file bridge, **38** charge-status cases |
| Public source repo | https://github.com/Hazem-Samak/clot |
| Published website | https://hazem-samak.github.io/clot/ (GitHub Pages from `gh-pages`) |
| CI | `.github/workflows/macos.yml` — latest run on `main` succeeded |
| Security reporting | Private vulnerability reporting enabled; issue templates added; wiki/discussions off |
| Binary release | **None** — no GitHub release/tag, no signed/notarized DMG, no Homebrew tap, no donation URL |
| Live 0.12.0 UI/hardware tests | **Not run** — requires fresh explicit approval |

Code commit: `fca9fbf` (frozen 0.12.0 code). Docs/verification/publication commit: `2dbd002`. Later commits are documentation/site/packaging-only and leave app code and tests unchanged (current `main` at time of writing: `33499a7`; this summary is added in a later docs-only commit).

---

## 3. Phase 14 — Battery intelligence

### 3.1 History format v2

- Extended `HistoryData` with `CapacityHistory` (capacity/health ring) and added `discharging` to `HistoryBucket`.
- Store format upgraded to **v2**; encoder writes v2 only, decoder reads **v1 and v2**.
- Header: magic `CLOTHIST`, version 2, `capacity_count u16`, battery/load counts `u32`, `payload_len u64`.
- Payload: battery 28 bytes (flags bit0 charging, bit1 discharging), load 24 bytes, capacity 24 bytes `{bucket u64, design_mah u32, full_mah u32, last_ns u64}`.
- CRC over `[0..28] + payload`; retention window 8640 five-minute buckets (30 days); inclusive/underflow-safe near 0 and `u64::MAX`.
- Maximum valid store: **656,672 bytes**; 1 MiB read cap already accommodates it.
- `HistoryData` size: **484,392 bytes** (`History` 207,368 + `LoadHistory` 138,248 + `CapacityHistory` 138,248 + `RuntimeSession` 528 + timestamps).
- Save anchor includes `capacity.newest_ns`; `history_io.blood` passes `data.capacity`.
- **31 store tests** including legacy v1 decode/re-encode-as-v2, malformed headers/records, CRC bit flips, duplicates, full 8640-bucket window, ring wrap, CRC table parity.
- Not yet covered: v2→v1 downgrade fixture/release note, v2 codec benchmark, live v1→v2 upgrade/persistence test.

### 3.2 Capacity/health and insight models

- New `health_model.blood` (12 tests): `CapacityReading`, `CapacityBucket`, `CapacityHistory`, `CapacitySummary`, `CapacityPoint`, `record_capacity`, `capacity_lookup`, `capacity_summary`, `capacity_column`, `capacity_health_percent`.
- New `insights_model.blood` (37 tests): charging sessions, high-charge summary, daily energy (7 local days with offset), energy total, history runtime minutes, recent-runtime freshness gate, history CSV.
- New `capacity_reader.blood` reads `BatteryData` `FullChargeCapacity`/`DesignCapacity` read-only and fails closed on missing/mistyped/out-of-range values.
- `insights_model` runtime freshness: new `history_runtime_minutes_recent(levels, now_ns, hours, max_age_ns)` requires the newest recorded battery sample (any charging state) to be within the requested age (UI uses **30 minutes**) and an on-battery discharge trend of ≥10 minutes and ≥3% drop. The ungated estimator remains unchanged. This prevents restored/stale History from being presented as a current runtime estimate.

### 3.3 Battery Info window and CSV export

- New Settings footer button **Battery Info…** opens an owned 504 × 672 pt window.
- Sections:
  - **Battery Health:** 30-day health trend chart (72 bars), `≈NN%` estimate, design capacity, full capacity, loss from peak, latest reading age, accessible tooltips.
  - **Charging Sessions:** individual sessions from recorded intervals, duration, level change, approximate age, overflow summary.
  - **Daily Energy:** 7-day watt-hour estimate, occupied intervals/coverage, today partial-day, local-day labels; tooltips note current UTC offset/clock-change shift; UTC fallback labeled honestly; failure vs no-readings states distinguished.
  - **High Charge:** time at or above 80% and observed intervals; no-data placeholder.
  - **Runtime (24h):** History-derived estimate with 30-minute freshness gate, explicitly labeled separate from the live session runtime estimate; stale data shows “Not enough recent on-battery data”.
  - Footer: **Export CSV…** and **Done**; tooltip explains estimates use recorded five-minute History and gaps are not interpolated.
- CSV export only on explicit click via `clot_history_export_path` / `clot_history_save` to `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv`; 13 aggregate columns, UTC timestamps, no serials/usernames/hostnames/credentials.
- Battery Info repaints on appearance/theme changes via `repaint_insights(p)`.
- Contrast/a11y improvements local to the window: dark secondary text 5.94:1 on cards, dark bars 4.26:1, light 5.09:1 / 6.72:1; day labels carry full tooltip as accessibility text; columns widened to avoid worst-case truncation (`1000000 mAh` in 112 pt).
- Offline AppKit view-tree probes verified geometry, strings, tooltips, accessibility and contrast; **no live app launch**.

### 3.4 Files added/changed (Phase 14)

- Added: `menubar/popover/health_model.blood`, `health_tests.blood`, `insights_model.blood`, `insights_tests.blood`, `capacity_reader.blood`, `insights.blood`, `insights_view.blood`.
- Changed: `history_model.blood`, `history_tests.blood`, `history_store.blood`, `history_store_tests.blood`, `history.blood`, `history_io.blood`, `history_file.m`, `history_file_test.m`, `flow_model.blood`, `flow_tests.blood`, `surface.blood`, `preferences.blood`, `preferences_view.blood`, `package.blood`, `build.sh`.

---

## 4. Phase 15 — Advanced charging research

Completed `docs/advanced-charging-research.md`, investigating all seven roadmap items against high-trust/primary sources and existing Clot evidence:

1. One-click full charge with automatic expiration and unchanged saved limit — keep out / instructions only.
2. Configurable limits below 80% — keep out / not safely exposed.
3. Sailing Mode with independent stop/restart thresholds — keep out / simulation only.
4. Controlled discharge with verified cancellation and crash/sleep protection — keep out.
5. Automatic charging schedules with missed-time handling — keep out / simulation only.
6. Temperature-based protection once reliable readings exist — conditional on a supervised observation; no temperature registry fallback is implemented (desk research only).
7. Battery calibration assistance respecting macOS safeguards — keep out / instructions only.

No unsafe code changes were made. Standard monitor and CLI remain read-only; explicit confirmation and no-retry/restore rules preserved.

---

## 5. Phase 16 — Premium interface

### 5.1 First-launch onboarding

- New 5-page onboarding window (`440 × 380`): Welcome, Privacy, History, Limits/Care, Ready.
- Copy/state in pure `preview/onboarding_model.blood` (8 tests); view in `popover/onboarding_view.blood`; controller in `popover/onboarding.blood`.
- Controls: **Skip**, **Back**, **Continue** / **Get Started**; Return/Escape key equivalents.
- Persists `ClotOnboardingSeen`; window stays owned until teardown (no release from inside its own action dispatch — fixed after independent review); repaints on system/theme appearance changes; skipped/inert once closed.
- Wired into `Surface` (`onboarding`, `onboarding_step`), selectors `clotOnboardingNext:`, `clotOnboardingBack:`, `clotOnboardingSkip:`, `start_surface` startup hook and `release_surface`.

### 5.2 Menu-bar display options

- New `MenuBarDisplay` model in `preview/settings_model.blood` (25 tests total in file):
  - `IconAndPercentage` (`icon_percentage`), `IconOnly` (`icon_only`), `PercentageOnly` (`percentage_only`).
  - Stored under `ClotMenuBarDisplay`; legacy `ClotShowPercentage` migration; invalid/missing values fail back to legacy/default.
- Settings picker **Menu Bar** with segments `Icon + %`, `Icon only`, `% only`.
- `platform.blood render_button` uses new wrappers; icon lookup skipped when icon hidden; graceful title fallback if IconOnly has no icon.
- Native Settings submenu **Show Percentage** now reads/writes effective display mode (fixed inconsistency after review).
- Standard/experimental builds get `classic.blood` stubs; no new symbols/imports in standard build.

### 5.3 Settings organization

- Settings window height 514 → **590 pt**; sections:
  - **Appearance & power** (theme, power refresh).
  - **Menu bar & startup** (Menu Bar picker, Show Battery Details, Launch at Login + guidance).
- Footer keeps **Notifications…**, **Battery Info…**, **Done**; adaptive height for login guidance; offline AppKit geometry probe verified no overlaps.

### 5.4 History chart inspection

- All 72 columns of Battery and Power charts (6H/24H/7D/30D) are clickable via borderless overlay buttons tagged 0..71.
- Selected column gets a quiet capsule highlight and replaces the second footer footnote with a caption:
  - Battery: `80% · Charging · 2h ago` (or `No reading in that interval.`).
  - Power: `4.8/5.2W avg/peak · 2h ago`.
- Re-clicking the same column clears selection; selection resets on range/metric change and successful Clear History; retained across close/reopen for the session; never persisted.
- Re-clicking the active range/metric segment is now a no-op (does not clear inspection).
- VoiceOver labels include `Column N of 72, oldest to newest…`, selected state, and clear instructions; chart card label mentions selection and orientation.
- Pure caption formatter moved to `history_model.blood` with 6 permanent tests; fragile `flow_text` string splitting replaced by `flow_magnitude_text` helper in `flow_model.blood` (+1 test).
- Footer caption frame clamped to available space so it cannot slide under Clear History.
- `controls.blood` gained `tag` getter; `package.blood` gained `"tag"` and `"clotHistoryInspect:"`.

### 5.5 Dropdown polish, accessibility, Reduce Motion

- Caller hints that disable controls use primary label color; normal guidance remains secondary.
- Review button accessibility label reflects enabled change (`Review charge limit change from 80% to 90%`), picker help includes current limit and shortcuts, root help lists shortcuts and Return behavior, Charge Limit heading tooltip corrected.
- Review Return key equivalent clears modifier mask to 0 for parity with History Done.
- Audited animations: popover, Settings, History, Insights, Onboarding and Alerts all honor Reduce Motion; no new timers.
- Audited status text widths against OpenMono metrics; no truncation/overlap.

### 5.6 Phase 16 test totals

- Preview suite **273** tests, including:
  - History 40, Flow 10, Load 20, Store v2 31, Health 12, Insights 37, Settings model 25, Onboarding model 8, plus 90 other pre-existing preview tests.

---

## 6. Phase 17 — Compatibility and security

Completed `docs/compatibility-security.md` (final doc re-reviewed and accepted):

- Model/OS matrix: only **Mac16,12 / macOS 27.3 (26C62)** validated; current artifacts/toolchain arm64-only; Intel would need an x86_64 build first.
- Charge-limit support separated from monitoring; exact host allowlist and fail-closed behavior documented.
- **Read-only probe rule:** changing only the allowlist is unsafe because a write-capable build enables picker/Review/`--review` → setter. A probe must either compile out the setter/review/picker paths (verified by diff/nm/strings/import checks/tests) or use the standalone `menubar/experimental/charge-status/reader.m` under its own approved opt-in.
- Threat model, launch-context behavior, stability protocol, release risk register (R1–R14), verification coverage vs gaps, and P0/P1 checklists.
- Honest remaining gaps: additional Mac models/OS versions, independent external security review, extended ≥24h stability/soak, quantitative energy, v2→v1 downgrade fixture, v2 codec benchmark, live 0.12.0 UI/v2 persistence testing.

---

## 7. Phase 18 — Public release and publication

### 7.1 Assets prepared

- `packaging/build-dmg.sh`: builds `Clot-<version>.dmg` + `.sha256`, validates app/image/notices, supports optional `--sign` and `--notarize`, requires Developer ID Application authority + hardened runtime + timestamp for notarization, prints copy-pasteable verify command, warns on in-repo output. Locally smoke-tested with ad-hoc 0.12.0 DMG (built and deleted; not published).
- `packaging/clot.rb`: Homebrew Cask template with `Hazem-Samak/clot` URLs, SHA-256/bundle-ID placeholders, not in any tap, not installable yet.
- `packaging/README.md`: usage, status, non-distributable ad-hoc warning, readiness table.
- `site/index.html`, `site/styles.css`, `site/README.md`, `site/assets/`: static, script-free, tracker-free site with local fonts/assets, Light/Dark support, honest download/Homebrew/donation placeholders, security links, accessibility and responsive layout checks.
- `docs/release.md`: full release runbook (repo hygiene, GPL notices, site, DMG, Homebrew, update design, donations, Developer ID signing/notarization, checklists, blockers).

### 7.2 Published

- **GitHub repository:** https://github.com/Hazem-Samak/clot — public, default branch `main`, 186 tracked files at code commit, 182 after removing four obsolete screenshots; excludes `build/`, `dist/`, `.blood/`, `hello/`, `/clot`, design mocks, `.DS_Store`, credentials.
- **Issue templates:** `.github/ISSUE_TEMPLATE/bug_report.yml`, `feature_request.yml`, `config.yml` (synthetic data rules, private reporting link).
- **Private vulnerability reporting:** enabled; security advisories link published in `SECURITY.md` and site.
- **Wiki/discussions:** disabled.
- **GitHub Pages:** deployed from orphan `gh-pages` branch (root built from `site/` via `git subtree split`), canonical URL https://hazem-samak.github.io/clot/ (HTTP 200, CI/Pages builds succeeded).
- **Commit metadata:** history rewritten to GitHub noreply address `292776740+Hazem-Samak@users.noreply.github.com`; old pre-rewrite Actions runs deleted; local git gc pruned dangling objects. GitHub may cache orphaned pre-rewrite SHAs for a while.

### 7.3 Still blocked / not published

- No GitHub release or tag.
- No signed/notarized binary or DMG; ad-hoc DMGs deliberately not published per runbook.
- No Developer ID Application certificate or notary credentials (`security find-identity` → 0 identities).
- No Homebrew tap or published cask.
- No automatic-update code (design only; requires signing/security review first).
- No live donation URL or custom domain.

---

## 8. Verification record (final 0.12.0 run, 26 December 2026)

### Offline suite

- `./menubar/build.sh --test` → exit 0:
  - menu/state + presentation: **39** passed dev & release
  - panel: **36** passed dev & release
  - preview: **273** passed dev & release
  - policy: **12** passed dev & release
  - offline notification bridge passed
  - offline History file bridge passed
  - offline charge status: **38** cases passed
- Preview lint: only 5 pre-existing `large_copy_struct` advices (`CapacityHistory`, `History`, `HistoryData`, `LoadHistory`, `RuntimeSession`).

### Builds and bundle checks

- `./menubar/build.sh --popover`, `--preview`, `--experimental`, default standard → all built, `blood check`/`check_imports` passed, ad-hoc signed, `codesign --verify --deep --strict` passed.
- Readback (all arm64):
  - `build/Phase-10/Clot.app` → `local.clot.menubar.preview10`, **0.12.0 / 120**
  - `build/Phase-9/Clot.app` → `local.clot.menubar.preview9`, 0.9.1 / 91
  - `build/Phase-8.6/Clot.app` → `local.clot.menubar.preview86`, 0.8.6 / 86
  - `build/Clot.app` → `local.clot.menubar`, 0.4.0 / 4
- Symbol boundary: `clotBatteryInfo:`, `clotInsightsExport:`, `clotOnboardingNext:`, `clotHistoryInspect:` etc. only in Phase-10; absent from standard/Phase 9/Phase 8.6. Phase-10 imports `NSTimeZone` and uses `localTimeZone`/`secondsFromGMT` selectors; defines/references `clot_history_export_path`/`clot_history_save`.
- Shell/Ruby checks: `sh -n menubar/build.sh`, `sh -n packaging/build-dmg.sh`, `ruby -c packaging/clot.rb` pass.
- Docs validation: 22 Markdown files, 1000+ relative links/line anchors resolve; fences balanced; site has no scripts/inline handlers/external resources, only outbound GitHub anchors.

### Independent reviews

All major work was reviewed by separate agents and fixed before acceptance:

- History store v2: **ACCEPT** (including differential v1 parity/fuzz harness).
- Insights pure models: **ACCEPT** (32 tests + 6 adversarial tests; later 37).
- Insights/Battery Info UI: first **REJECT** (stale runtime risk), fixed and re-reviewed **ACCEPT**.
- Onboarding UI: first **REJECT** (window lifetime release from action dispatch), fixed and re-reviewed **ACCEPT**.
- History inspection + content polish: **ACCEPT**, then hardening follow-ups re-reviewed **ACCEPT**.
- Compatibility/security doc: first **REJECT**, corrected; final re-review **ACCEPT**.
- Release/packaging/site: first **REJECT** (4 issues), fixed and re-reviewed **ACCEPT**.
- Final whole-project readiness review: first **REJECT** (docs-only), fixed and re-reviewed **ACCEPT**.
- Final citation nits fixed after acceptance.

---

## 9. Key files

### New

- `menubar/popover/health_model.blood`, `health_tests.blood`
- `menubar/popover/insights_model.blood`, `insights_tests.blood`
- `menubar/popover/insights.blood`, `insights_view.blood`
- `menubar/popover/capacity_reader.blood`
- `menubar/popover/onboarding.blood`, `onboarding_view.blood`
- `menubar/preview/onboarding_model.blood`, `onboarding_model_tests.blood`
- `docs/advanced-charging-research.md`, `docs/compatibility-security.md`, `docs/release.md`
- `packaging/build-dmg.sh`, `packaging/clot.rb`, `packaging/README.md`
- `site/index.html`, `site/styles.css`, `site/README.md`, `site/assets/*`
- `.github/ISSUE_TEMPLATE/bug_report.yml`, `feature_request.yml`, `config.yml`

### Updated (major)

- `menubar/popover/history_model.blood`, `history_store.blood`, `history.blood`, `history_view.blood`, `history_io.blood`, `history_file.m`, `flow_model.blood`, `content.blood`, `controls.blood`, `surface.blood`, `preferences.blood`, `preferences_view.blood`, `package.blood`
- `menubar/preview/settings.blood`, `settings_model.blood`, `menubar/classic.blood`, `menubar/platform.blood`
- `menubar/build.sh`, `menubar/experimental/panel/popover_package.blood`
- `README.md`, `CONTRIBUTING.md`, `SECURITY.md`, `menubar/README.md`, `docs/roadmap.md`, `docs/charging-architecture.md`, `docs/phase-13-verification.md`, `docs/plugged-in-charge-limit.md`, `docs/battery-temperature.md`, `docs/standalone-charge-control.md` (anchor updates)
- `.gitignore` (added `/dist/`)

### Removed

- `docs/history-light.png`, `docs/history-dark.png`, `docs/power-light.png`, `docs/power-dark.png` — obsolete renders whose footer claimed “History clears when you quit Clot.”; removed from public docs and replaced with explanatory notes.

---

## 10. How to build and run

```sh
# Offline test suite (safe, synthetic only)
./menubar/build.sh --test

# Build the 0.12.0 Phase 10 preview (ad-hoc, local)
./menubar/build.sh --popover
# → build/Phase-10/Clot.app

# Other variants
./menubar/build.sh              # standard read-only monitor 0.4.0
./menubar/build.sh --preview    # Phase 9 preview 0.9.1
./menubar/build.sh --experimental # Phase 8.6 preview 0.8.6

# Package a local DMG (not distributable without signing/notarization)
packaging/build-dmg.sh --app build/Phase-10/Clot.app --output dist
```

Do **not** run unfiltered `blood test` at the repository root: `battery_tests.blood` contains a live battery test. Use `./menubar/build.sh --test`.

---

## 11. Remaining work and external blockers

### Needs owner / credentials

1. **Apple Developer Program membership + Developer ID Application certificate + notary credentials** → signing, hardened runtime, notarization, stapling, clean-machine Gatekeeper test, signed DMG release, Homebrew tap publication, signed-build Launch at Login verification.
2. **Live 0.12.0 verification (fresh explicit approval):** Battery Info window, CSV export alert/file, onboarding first-launch activation, Menu Bar display picker + legacy migration, grouped Settings layout, History inspection click/keyboard/VoiceOver, Reduce Motion, v1→v2 History upgrade and v2 persistence across relaunch.
3. **Optional:** v2 codec benchmark; v2→v1 downgrade fixture and release note; donation URL; custom domain; final public bundle ID/display name/version decision.
4. **Hardware/OS coverage:** additional Apple silicon MacBook models and macOS versions; Intel needs an x86_64 build first.
5. **External security review and extended ≥24h stability/soak** remain open.

### Known honest limitations

- 0.12.0 UI was verified offline (compile, tests, AppKit view-tree/geometry probes) but **never launched live**.
- History v2 live upgrade/persistence not yet exercised; v1-only builds reject v2 and start empty.
- Runtime (24h) estimate intentionally strict: requires newest recorded battery sample within 30 minutes and on-battery discharge trend; otherwise shows “Not enough recent on-battery data”.
- Daily Energy applies the current UTC offset to all seven local days; days spanning a clock change may shift by an hour (disclosed in tooltips; UTC fallback labeled when local time unavailable).
- Site screenshots are simulated 0.11.9-layout renders (captioned); Settings images are captioned pre-0.12.0.
- Launch at Login blocked on ad-hoc builds (`SMAppService` NotFound, 3).
- Only Mac16,12 / macOS 27.3 (26C62) validated; 100% charge limit simulated only; physical cutoff observed only at 80%; plugged-in charge-limit writes unverified.

---

## 12. Final takeaway

Clot 0.12.0 is a complete, offline-verified, publicly available source release with a live website: History v2 battery intelligence, Battery Info/CSV export, onboarding, configurable menu-bar display, grouped Settings, inspectable History charts, and accessibility/Reduce Motion polish. The only missing release step is Apple-signed/notarized distribution, which requires owner credentials, plus live UI/hardware verification under fresh approval. Everything that could be done safely and offline overnight was completed, reviewed, fixed, tested, documented, and published.
