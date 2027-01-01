# Clot architecture

Two menu-bar editions share a Blood monitoring core: **Clot Basic** and
**Clot Pro**. The root CLI takes one sample. Neither edition needs a
background daemon; Clot Pro adds an opt-in on-demand helper when the user
registers it.

| Area | Entry points and responsibility |
| --- | --- |
| CLI | `main.blood` calls the reader and formats Battery / Charging / External power through `report.blood`. |
| Shared reader | `power_sources.blood` owns public IOPowerSources access; `battery.blood` validates and normalizes readings. |
| Event loop | `menubar/platform.blood` owns AppKit, sources and timers; `state.blood` and `presentation.blood` keep transitions and display decisions testable. `menubar/standard.blood` supplies the base read-only menu hooks staged into both editions. |
| Packaging | `menubar/build.sh` stages explicit Basic or Pro file sets and verifies symbols; `packaging/build-local.sh` verifies shipped bundle contents. |

## Reading and display

Process updates on the main thread. Coalesce bursts and discard completions
from obsolete generations. Wake invalidates prior samples and refreshes the
reader. Bounded retries recover missing data; manual refresh remains available.
A missing percentage must not turn an earlier sample into a current one.
Keep external power, charging and level separate.

`menubar/pro/pro_surface.blood` coordinates the edition surface, telemetry
and child tasks. `menubar/pro/pro_ui.m` renders the CoreGraphics battery
ring, Temperature/Health/Cycles metrics, Adapter / MacBook / Battery power
card, Live History chart, five menu-bar styles, settings and history views.
Telemetry also reads the rated external adapter (`IOPSCopyExternalPowerAdapterDetails`),
full/design capacity in mAh and an approximate hardware percentage when
macOS exposes them. Refresh is adaptive: five seconds while the popover is
open or the menu-bar style shows live watts or temperature, and once per
minute otherwise. The fast cadence is presentation-only and never steps the
charging engine or issues backend writes.

`menubar/pro/pro_surface.blood` also applies the persisted appearance
override (System/Light/Dark), refreshes the status item, and routes keyboard
shortcuts (⌘, Settings, ⌘R Refresh, ⌘Q Quit) through AppKit. Notifications
are opt-in and evaluated from explicit fresh or stale observations,
including shared everyday low-battery, limit-reached and high-temperature
alerts plus Pro-only transition alerts.

## Charging

Both editions share one pure Blood 0.0.28 engine, split at compile time by
edition. They start in observation-only mode; no charging write occurs until
the user explicitly enables control or requests a change.

`BackendResolver` evaluates intents in a fixed order:

1. **PowerUI** — unprivileged runtime driver used by both editions. It
   probes macOS ≥ 26 and verifies the private Objective-C method signatures
   at runtime, supporting 80–100% limits on AC and battery. Clot Basic clamps
   lower requests to 80% and never considers helper-backed backends.
2. **GoldenGate SMC** — Clot Pro with `ClotProHelper` connected; 20–100%.
3. **Tahoe SMC** — Clot Pro with `ClotProHelper` connected. On macOS ≥ 27
   only discharge is eligible; classic `CH0I`+`CHIE` hardware and the tested
   M4 `CHIE`-only hardware are handled read-only first.
4. **Preferences** — Clot Pro with `ClotProHelper` connected. Writes the
   domain-locked `com.apple.smartcharging.topoffprotection` preference and
   verifies with up to three readback attempts. Reported honestly as a
   software fallback.

A backend that refuses an intent before mutating anything is traced as
unsupported, and a failed pre-mutation apply may fall through. Any partial
or ambiguous mutation suspends automatic writes and enters recovery until
the user explicitly acknowledges recovery; automatic resolution never falls
back after an uncertain write. See
[charge management](charge-management.md) for behavior, consent and
recovery.

Guides, estimates, alerts and schedules have no independent write authority.
[Policy](../policy/README.md) is a disconnected simulation.
[Controller](../controller/README.md) and [SMC](../smc/README.md) diagnostics
remain outside both bundles.

## Clot Basic & Clot Pro unified architecture

The two open-source editions share one pure Blood 0.0.28 engine and one
menu-bar surface, split at compile time by edition:

| Area | Entry points and responsibility |
| --- | --- |
| Engine | `pro/engine/` contains the pure `Intent` model, edition-gated `BackendResolver`, unified `StateManager`, `Calibration` state machine and `Schedules` evaluator. It performs no I/O and probes nothing. |
| Helper | `pro/helper/` builds `ClotProHelper`, an on-demand raw-XPC Mach service (`local.clot.pro.helper`). It verifies every peer's audit token, enforces an 11-key SMC allowlist and saves each key's original bytes in a reset dictionary restored on peer invalidation and `SIGTERM`/`SIGINT`. Its `com.apple.smartcharging.topoffprotection` CFPreferences driver is domain-locked and verifies writes with up to three readback attempts. It also owns IOPM sleep assertions and MagSafe LED (`ACLC`). |
| Bridge | `pro/bridge/` holds `clot_powerui.m`, the unprivileged runtime PowerUI driver used by both editions, and `clot_pro_client.m`, the Pro-only XPC client and `SMAppService` wrapper. Both expose injectable operations so offline tests never load private frameworks, launchd or AppleSMC. |
| History | `menubar/pro/pro_history_model.blood` owns the pure rolling telemetry log (up to 24 hours in fixed 5-minute buckets), binary encode/decode with UTC wall-clock pruning, power-flow estimate, ETA, 24-hour summary, chart downsampling and CSV export. `menubar/pro/pro_storage.m` provides hardened POSIX persistence for `history.bin`, the restart-surviving `recovery.pending` marker and the Pro `recovery.discharge.pending` discharge-release obligation marker under a private 0700 Application Support app folder, with checked atomic saves, `flock` serialization between cooperating writers, a kernel-backed `.control.lock` live-transaction lock that prevents cross-process marker clears, a process-lifetime `.discharge.lock` with lock-first marker revalidation and atomic crash-recovery adoption, inode-checked marker clears with fsync rollback and publication re-arm if rollback loses the marker, verified file and parent-directory durability sync with durability-only retry for restored markers, discharge-obligation refusal for ordinary Pro writes and external-change conflict detection. Damaged or unreadable History is preserved byte-for-byte and pauses auto-save until explicit Clear History. No I/O lives in the Blood model. |
| Services | `menubar/pro/pro_services.m` provides the shared unprivileged services: standard Launch at Login (`SMAppService.mainAppService` only), opt-in `UNUserNotificationCenter` banners and the `NSSavePanel` CSV export. Injectable operation tables keep offline tests away from real system state. |
| Menu bar | `menubar/pro/` holds the compile-time edition split (`edition_basic.blood` and `edition_pro.blood`), the pure runtime bridge (`pro_bridge.blood`), the shared surface (`pro_surface.blood`) and the native AppKit interface (`pro_ui.m`). `pro_ui.m` renders the battery ring, Power Flow and History charts, five menu-bar styles, preferences, history and hardware views. `pro_surface.blood` supplies the shell hooks (dynamic menu-bar icon/title, custom staged `ClotDrop`/`ClotBolt`/`ClotIdle` template icons with SF Symbol fallback, adaptive refresh, appearance override, settings refresh, notification and CSV requests). Presentation-only actions such as menu-bar style, appearance, notifications, Launch at Login, CSV export and Clear History skip charging reconciliation, while control and refresh actions always take a fresh observation first. |

The Basic/Pro security boundary is enforced at compile time. `ClotBasic.app`
stages only `edition_basic.blood`, `clot_powerui.m`, `pro_storage.m`,
`pro_services.m`, `pro_ui.m` and `power_assertion.m`; it links no helper
client, daemon/agent registration API, SMC or root symbols. It links
`ServiceManagement` solely for the unprivileged
`SMAppService.mainAppService` Launch at Login switch, plus
`UserNotifications` and `UniformTypeIdentifiers` for opt-in notifications and
the CSV save panel. `pro_services.m` never names `local.clot.pro.helper`,
daemon/agent/login-item service APIs or SMC keys. The build verifies that
absence, and `edition_basic.blood` never names a helper symbol.
`ClotPro.app` adds `edition_pro.blood` and `clot_pro_client.m`; the helper
itself is installed only by explicit user registration from Clot Pro. The
Basic/Pro menu-bar shell does not stage the retired classic menu files;
`pro_surface.blood` supplies its hooks and reads the persisted menu-bar style.
Neither edition stages the retired `ClotLimit` or `ClotRegistration` helpers.

## Changing a boundary

Review the staged file list, package manifests, native imports, bundle
identities and test fixtures together. Check both editions with the
[release verifier](testing.md#release). The import and symbol checks detect
known regressions; they cannot establish hardware safety.
