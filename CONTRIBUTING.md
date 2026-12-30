# Contributing to Clot

Clot is a macOS battery monitor written in Blood. It has a one-shot CLI (the root package) and a menu-bar app (`menubar/`). The standard CLI and menu-bar app are **read-only** and use public IOPowerSources APIs. Charge-limit previews are separate, local experiments.

## Licensing

- Clot is licensed under **GPL-3.0-only**.
- The bundled OpenMono Regular and SemiBold fonts are separate third-party assets under the **SIL Open Font License 1.1**. Preserve the upstream license and keep the source and file hashes in `menubar/fonts/README.md` current.
- Do not change the project's license or add assets with conflicting terms as part of an unrelated change.

## Project boundaries

Keep the standard build read-only and narrow:

- It reads battery and power-source state through public IOPowerSources APIs. It has no charging controls, privileged helper, SMC entry point, login item, sleep prevention, or root requirement.
- The CLI (`main.blood`, `battery.blood`, `power_sources.blood`, `report.blood`) stays independent of the menu bar, preview, policy, and SMC packages. Its contract is one sample rendered as the three-line `Battery` / `Charging` / `External power` report.
- The menu bar is a separate package. `state.blood` and `presentation.blood` stay testable without AppKit; `platform.blood` owns AppKit and run-loop work.
- `menubar/popover/`, `menubar/preview/` and `menubar/experimental/` are opt-in, separately bundled experiments. Keep their FFI, preference, login-item, and charge-control code out of the standard build. The import checks in `menubar/build.sh` are part of this boundary. Persisted History exists only in the Phase 10 popover preview, through `menubar/popover/history_io.blood` and `history_file.m`. Classic builds stage `plain.blood`, whose `StoreSys` stub reuses `objc_release`; standard, Phase 9 and Phase 8.6 builds must not gain `clot_history_*` symbols or History filesystem imports. For non-popover builds, `check_imports` in `menubar/build.sh` rejects History-bridge filesystem imports such as `open`, `openat`, `rename`, `renameatx_np`, `link`, `linkat`, `unlink`, `fsync`, `fchmod`, `mkdir`, `stat`, `fstat`, `read`, `pread`, `close` and `chmod`; `write` remains allowed as a pre-existing runtime import. It also scans the full symbol table of the app and charge-limit panel for accidental networking dependencies (including sockets and NSURLSession) and rejects linked-in `clot_history_*` functions outside the popover app. These checks cannot detect every dynamic lookup.
- Before packaging, `menubar/charge-boundary.awk` checks printable strings in each menu-bar executable and panel. Only `ClotLimit` can contain the known PowerUI charging selectors, and it must contain the client and saved-limit setter. Both roles reject known temporary override, fake client and AppleSMC markers. This regression check cannot detect names assembled at runtime or establish hardware safety.
- The popover alone includes `ClotRegistration`. Keep its fixed `pmset` query, host and sibling checks isolated from the app and `ClotLimit`. An exit code from this observer never supplies a saved value or change request.
- `policy/` is a pure, simulated advisory model with no hardware or command effects. It is not imported by production code.
- `smc/` diagnostics are isolated and disabled by default. The `.blood.in` templates stay disabled unless a live attempt has separate explicit approval.

### Honest state and privacy

- Display the configured limit only from a successful system read. "Not charging" does not identify a charge limit, optimized charging, or another cause; a percentage does not establish a limit or a "Holding" state.
- Missing, malformed, or contradictory readings must fail closed to unavailable/unknown. Never reuse an old percentage as a current reading. Keep the documented freshness, sleep/wake, and bounded-retry behavior.
- The current standard build sends no battery data over the network and contains no telemetry, analytics, accounts, or credential handling. Call out any change that would add network access, telemetry, account/credential handling, or new persisted data so it can be reviewed explicitly.
- The standard menu bar shows locally read percentage, charging status, external power, and last-update time. The Phase 9 and 10 previews also read health, cycles, and temperature. Both prefer IOPowerSources for temperature. Only the Phase 10 popover has a [host-specific pack fallback](docs/charge-management.md#battery-temperature) when the temperature key is absent. A malformed reading stays unavailable. The previews can also read health and cycle count from `AppleSmartBattery` when missing from IOPowerSources. The previews store their display preferences in separate `NSUserDefaults` domains and offer `SMAppService` registration. Ad-hoc builds can return Not Found; use System Settings → General → Login Items with a stable local copy.
- Preserve the popover's interruption marker independently of History. Review policy and confirmation stay in Blood; `review_file.m` handles path, lock and file operations. Run the temporary-directory marker tests via `./menubar/build.sh --test`. Never test by interrupting a real limit change.
- The Phase 10 preview also saves local History in format v2 (`CLOTHIST`, version 2; decoder reads v1 and upgrades on the next save; active file max 656,672 bytes) at `~/Library/Application Support/local.clot.menubar.preview10/history.bin`. On the first v2 save after restoring a valid v1 file, it creates one private fixed sibling backup, `history.v1.bin` (mode 0600, atomic no-clobber); the upgrade requires the original still present and matching v1 header, framing and CRC validation plus a private backup, and a missing/changed/invalid original or conflicting backup blocks migration without replacing either entry. The backup may outlast the rolling 30-day History until **Clear History** or manual removal of both files. The backup holds original v1 bytes only and cannot restore newer v2-only readings; copy the v2 file aside before downgrading. A failed restore leaves the original untouched and blocks saves while in-memory monitoring continues, until relaunch retries or **Clear History** removes any Clot-made backup first (stopping if it cannot be removed) then attempts `history.bin` (failed main removal may leave only `history.bin`; exports stay). Per occupied five-minute bucket, for up to 30 days, it keeps battery level, low/high, charging and discharging flags and bucket bounds; System Load count, sum, peak and last time; and aggregate battery capacity (design capacity, full-charge capacity in mAh and latest reading timestamp). It contains no serial numbers, hardware identifiers, usernames, hostnames, paths, app usage or screen content. Its Battery Info window computes local estimates from that file (the 24 h runtime estimate is shown only when the newest recorded sample is at most 30 minutes old), and **Export CSV…** writes 13 aggregate columns with UTC timestamps to `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv` only on an explicit click. Existing files are never overwritten. The preview also keeps local preferences in its own defaults domain, including `ClotMenuBarDisplay` and `ClotOnboardingSeen`. Previews send no data over the network and add no telemetry, accounts or credentials. Clearing instructions are in the [menu-bar guide](menubar/README.md#saved-history-0118).
- Use synthetic values in tests, fixtures, and examples. Do not put real serial numbers, battery identifiers, usernames, hostnames, credentials, or unsanitized device logs and screenshots in the repository or a report.

## Development and verification

Prerequisites are macOS with Apple Command Line Tools and **Blood 0.0.22**. That is the only pinned toolchain version; `menubar/build.sh` checks it and runs with offline settings. The deployment target is macOS 13 or later.

From the project root, run the routine offline suite with:

```sh
./menubar/build.sh --test
```

This stages temporary packages and runs check, lint, and native-engine tests in development and release modes using synthetic values: 866 tests per mode — 44 menu/state and presentation, 23 CLI policy, 48 panel, 10 registration, 569 preview, 147 policy, 20 diagnostic/recovery and 5 storage. A separate [planner bridge fixture](menubar/popover/fixtures/planner-bridge/test.sh) exercises startup cancellation and 56 combinations of reminder permissions and enabled slots across the Blood-to-C interface. The isolated CLI stage contains only `battery.blood`, `report.blood` and `battery_tests.blood`, with no `power_sources.blood`, `PowerSourcesSys` or FFI manifest, so it has no live hardware capability. Each suite must match its exact expected pass count in both modes with zero failures, skips or refusals, so a missing suite or unexpected skip fails the run. It does not open a power source or change charging. The menu/state and presentation suites include two million six-event sequences covering wake, retry, delayed completion and timer failures; the preview suite includes the History v2 store codec tests (39, including modeled downgrade rejection, legacy v1 decode and re-encode, CRC table parity and ring-wrap ordering), 9 History protection/recovery tests, 10 chart navigation, 41 battery History, 21 System Load, 13 Health, 48 Insights, 17 flow, 10 guided session progress, 29 scheduled session profile and timing, 22 Power Flow and menu metric, 27 settings-model and 10 onboarding-model tests. `--test` also compiles `menubar/popover/history_file_test.m` against `history_file.m` with `-Wall -Wextra -Werror` and runs the file bridge tests in temporary directories, covering restore/backup/clear paths. The file bridge test inspects the real Application Support path only as a string and never creates or reads it, and checks the Downloads export path shape without creating files.

Other `--test` checks cover 26 [registration scenarios](menubar/experimental/registration/fixtures/test.sh) using a fake command and host, the notification bridge, 12 [preference snapshots](controller/fixtures/test.sh), 68 [power scenarios](menubar/experimental/panel/fixtures/unplugged/test.sh), 219 [confirmation scenarios](menubar/experimental/panel/fixtures/review/test.sh) across both pickers and the AC check with synthetic power changes and notification errors, 99 offline charge-status cases (38 original checks plus 61 argument and saved-limit cases), 112 read-guard cases in both modes using fake Objective-C classes (including a check that an unsupported service receives no further queries), and the window-presentation fixture, which builds `menubar/popover/window_presentation.blood` against fake services in development and release modes to cover first-launch presentation with no popover and dismiss/present behavior with an existing popover. The [History I/O fixture](menubar/popover/fixtures/history-io/test.sh) also runs in both modes. It uses Python 3 to independently check exact bytes and file modes after upgrade, external changes and Clear.

For local graphical checks, run [the offscreen layout fixture](menubar/popover/fixtures/layout/README.md). Run `python3 site/check.py` for site changes and `./menubar/benchmarks/history_v2.sh --hotpaths` for synthetic History timings.

For a free local build with a temporary checksum-verified compiler if needed, use [`./packaging/build-local.sh`](packaging/README.md). Pass `--offline` to require an installed compiler. The CI command `./packaging/build-local.sh --ci` runs the offline suite and verifies all four bundles.

Local builds with Blood already installed:

```sh
./menubar/build.sh                 # standard read-only app: build/Clot.app
./menubar/build.sh --popover       # Phase 10 preview: build/Phase-10/Clot.app
./menubar/build.sh --preview       # Phase 9 preview: build/Phase-9/Clot.app
./menubar/build.sh --experimental  # Phase 8.6 charge-limit preview: build/Phase-8.6/Clot.app
```

Bundles are ad-hoc signed for local use only, with no Developer ID or notarization. Building does not launch or install the app; quit any existing copy before replacing or opening a preview. Preview charge-limit controls are for supervised testing only.

For `policy/` changes, use only its isolated synthetic checks described in `policy/README.md`. For `smc/` changes, use only the isolated offline checks in `smc/README.md` and keep the templates disabled.

### Do not run as routine verification

- **Do not run unfiltered `blood test` at the project root.** The live battery hardware test is a disabled root template, `battery_live_tests.blood.in`, kept outside Blood discovery. The 23 offline CLI policy tests in root `battery_tests.blood` run in the isolated `./menubar/build.sh --test` stage. Only after separate explicit approval, copy the root CLI sources, `package.blood` and that template into a fresh disposable directory outside the repo, rename it to `battery_live_tests.blood`, and run `blood test battery_live_tests.blood --tag live` there. Never stage it in the repository or run unfiltered root tests.
- Do not run live charge-limit or charging tests, live SMC probes, login-item registration tests, or physical plug/sleep/wake experiments as part of an ordinary change. They require separate explicit approval and a supervised, reversible plan with the recovery checks in `docs/standalone-charge-control.md` and `smc/README.md`.
- Never run SMC diagnostics as root, with `sudo`, or by seeking elevated privileges.
- Do not treat a simulated result or one machine's trial as proof of cutoff behavior. The 100% choice has only been tested in simulation.

## Merge checks

Before merging, review the changes, including scripts and fixtures. A temporary
archive protects the checkout, but scripts run with your local permissions.
Never run code from an untrusted pull request on your personal Mac.

Use a clean checkout with the reviewed commits available locally. On Apple
silicon with Command Line Tools and Blood 0.0.22 installed, check the proposed
merge tree using the full base and head commit IDs:

```sh
tree=$(git merge-tree --write-tree "$base" "$head") &&
  ./packaging/verify-local.sh "$tree"
```

Require both the local success line for that tree and a successful
**Validate site (Python stdlib)** check from [Site](.github/workflows/site.yml)
on the same PR revision. Record the IDs and results without local paths or
machine data. Recheck the base and head before merging. If either moves,
review and verify again. A site check alone covers only the website.

After merging, confirm the parents and tree, run
`./packaging/verify-local.sh "$merge_commit"` and check the site run on
`main`. [Hosted macOS](.github/workflows/macos.yml) is available manually
for another environment. No GitHub runner needs to be installed locally.

## Review expectations

Clot-specific review looks for:

1. **Read-only boundary and isolation.** No charging writes, helper, root path, SMC access, private framework, login item, sleep prevention or History persistence leaks into the standard CLI or menu bar. Preview and experimental code remain separately built and signed with their own bundle identifiers. CLI modules remain free of UI and preview dependencies.
2. **Observable, fail-closed behavior.** Tests cover missing, wrong-type, omitted, malformed, and contradictory power-source values; source fallback and disagreement; stale/unavailable transitions; coalesced refresh; bounded retries; and sleep/wake. History files fail closed on corrupt, oversized, symlinked or unreadable input without overwriting the original; failed restores block saves while monitoring stays in memory until relaunch retry or Clear History removes any Clot-made backup first (stopping on failure) then attempts `history.bin` (failed main removal may leave only `history.bin`; exports stay). A first v2 upgrade of valid v1 requires the original still present matching v1 header, framing and CRC validation plus a private atomic no-clobber `history.v1.bin` backup; changed originals or existing conflicts block migration, the backup may outlast rolling History, and it cannot restore newer v2-only readings. A failed save never presents saved data as current. UI and docs must not claim a limit, cutoff, or cause that was not observed.
3. **Native and FFI safety.** Callbacks stay on the main thread, source and timer ownership is explicit, teardown is idempotent and leaves no callback able to run afterward, and new imports are reflected in the package manifest and build import checks. Prefer synthetic fakes over live hardware.
4. **CLI compatibility.** Keep the three-line report and the pure core intact when changing shared battery code. Do not import menu-bar, preview, policy, or SMC code into the CLI.
5. **Evidence and scope.** State which offline tests you ran and what they do not prove. Keep simulated, physical, and preview observations distinct, and avoid broad compatibility or safety claims from a single trial.
6. **Privacy and assets.** Keep fixtures and screenshots synthetic or redacted. Preserve OFL notices and font integrity. Do not add data collection, network access, or credential handling without making it explicit for review.
7. **Documentation.** Update `menubar/README.md`, `docs/charging-architecture.md`, or the relevant package README when behavior, build outputs, test counts, or safety boundaries change.
