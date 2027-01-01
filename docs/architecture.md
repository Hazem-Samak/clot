# Clot architecture

Two menu-bar targets share a Blood monitoring core. The root CLI takes one
sample. Neither target needs a background daemon.

| Area | Entry points and responsibility |
| --- | --- |
| CLI | `main.blood` calls the reader and formats Battery / Charging / External power through `report.blood`. |
| Shared reader | `power_sources.blood` owns public IOPowerSources access; `battery.blood` validates and normalizes readings. |
| Event loop | `menubar/platform.blood` owns AppKit, sources and timers; `state.blood` and `presentation.blood` keep transitions and display decisions testable. |
| Monitor | `menubar/standard.blood`, `classic.blood` and `plain.blood` supply the read-only menu and stubs. |
| Preview | `menubar/preview/` supplies shared settings and battery details; `menubar/popover/` owns the feature UI and models. |
| Packaging | `menubar/build.sh` stages explicit file sets and verifies imports; `packaging/build-local.sh` verifies shipped bundle contents. |

## Reading and display

Process updates on the main thread. Coalesce bursts and discard completions
from obsolete generations. Wake invalidates prior samples and refreshes the
reader. Bounded retries recover missing data; manual refresh remains available.
A missing percentage must not turn an earlier sample into a current one.
Keep external power, charging and level separate.

Preview's `surface.blood` coordinates UI and child tasks. `content.blood`
builds the popover. Power Flow keeps a short in-memory timeline; its custom
menu metric opts into additional reads. `history_store.blood` owns the codec,
`history_io.blood` connects it to `history_file.m`. See [History](history-v2.md)
for migration and conflict handling.

## Charging

The Preview parent checks host support and displays readings. Only its
unprivileged `ClotLimit` sibling in `menubar/experimental/panel/` can request
a saved-limit change through private PowerUI. The separate `ClotRegistration`
reader runs a fixed read-only query and cannot supply a write request.
`menubar/popover/charge_control_model.blood` coordinates the saved read,
registration and second saved read under one deadline. `surface.blood`
owns the children and rechecks eligibility at handoff. Only a stable saved
value can become a target. For 75% and 80–95% on AC, registration must also
match. `tracking_limit` converts the encoded 75% reading into a monitoring
target only after that check. The picker and review paths retain the encoded
value and reject it. The manual Sailing preset uses separate session thresholds.
`review_file.m` persists an interrupted review independently of History.
The panel stages the [Preview controller](../controller/preview/controller.blood)
and [Sailing loop](../controller/preview/sailing.blood). A confirmed edit and
each authorized threshold transition consume a separate intent. The PowerUI
adapter checks the expected baseline before the setter and checks a successful
reply with two new clients. Sailing also observes the charging state through
IOKit. The parent holds one recovery marker for the entire cycle. If the
window becomes unavailable after a write, the panel requires recovery
unless it observed the Stop action and verified the final setting.

For popover reviews, a normal exit of 5 reports a one-time AC change and
6 a battery change. Only a Sailing launch can return 7 (last saved 80%)
or 8 (last saved 85%). These codes identify the value to verify, including
after Stop. Exit 0 covers cancellation before a write and other no-write
outcomes. The parent binds the result to the original route and holds
the marker through a new read on reopen. AC requires a saved–registered–saved
match at the reported target. Battery requires a new helper's paired saved readings to
match the selected value. A source change, stale observation, wake or
unexpected result invalidates verification. The menu bar can still bring
a running Sailing window forward so the user can reach Stop. Returning
to AC does not restore verification eligibility. Quitting loses the
in-memory request and leaves the marker for manual recovery.

While blocked, a separate user action can reserve the pending marker
and panel lock for a read-only comparison on AC. This path keeps its
result separate from the picker and releases the reservation without
deleting the marker. Acknowledgement remains a separate modal action.
The optional comparison of a review goal with the next reading stays in memory.

Guides, estimates, alerts and schedules have no write authority. The
[charging guide](charge-management.md) owns current behavior, consent and
recovery. [Policy](../policy/README.md) is a disconnected simulation.
[Controller](../controller/README.md) and [SMC](../smc/README.md) diagnostics
remain outside both bundles.

## Clot Basic & Clot Pro unified architecture

The open-source editions share one pure Blood 0.0.28 engine and one menu-bar
surface, split at compile time by edition:

| Area | Entry points and responsibility |
| --- | --- |
| Engine | `pro/engine/` contains the pure `Intent` model, edition-gated `BackendResolver`, unified `StateManager`, `Calibration` state machine and `Schedules` evaluator. It performs no I/O and probes nothing. |
| Helper | `pro/helper/` builds `ClotProHelper`, an on-demand raw-XPC Mach service (`local.clot.pro.helper`). It verifies every peer's audit token, enforces an 11-key SMC allowlist and saves each key's original bytes in a reset dictionary restored on peer invalidation and `SIGTERM`/`SIGINT`. Its `com.apple.smartcharging.topoffprotection` CFPreferences driver is domain-locked and verifies writes with up to three readback attempts. It also owns IOPM sleep assertions and MagSafe LED (`ACLC`). |
| Bridge | `pro/bridge/` holds `clot_powerui.m`, the unprivileged runtime PowerUI driver used by both editions, and `clot_pro_client.m`, the Pro-only XPC client and `SMAppService` wrapper. Both expose injectable operations so offline tests never load private frameworks, launchd or AppleSMC. |
| History | `menubar/pro/pro_history_model.blood` owns the pure rolling telemetry log (up to 24 hours in fixed 5-minute buckets), binary encode/decode with UTC wall-clock pruning, power-flow estimate, ETA, 24-hour summary, chart downsampling and CSV export. `menubar/pro/pro_storage.m` provides hardened POSIX persistence for `history.bin` and the restart-surviving `recovery.pending` marker under a private 0700 Application Support app folder, with checked atomic saves and external-change conflict detection. No I/O lives in the Blood model. |
| Services | `menubar/pro/pro_services.m` provides the shared unprivileged services: standard Launch at Login (`SMAppService.mainAppService` only), opt-in `UNUserNotificationCenter` banners and the `NSSavePanel` CSV export. Injectable operation tables keep offline tests away from real system state. |
| Menu bar | `menubar/pro/` holds the compile-time edition split (`edition_basic.blood` and `edition_pro.blood`), the pure runtime bridge (`pro_bridge.blood`), the shared surface (`pro_surface.blood`) and the native AppKit interface (`pro_ui.m`). `pro_ui.m` renders the CoreGraphics battery ring, Power Flow and History charts, five menu-bar styles, preferences and history views. `pro_surface.blood` supplies the shell hooks (dynamic menu-bar icon/title, custom staged `ClotDrop`/`ClotBolt`/`ClotIdle` template icons with SF Symbol fallback, settings refresh, notification and CSV requests). Presentation-only actions such as menu-bar style, notifications, Launch at Login, CSV export and Clear History skip charging reconciliation, while control and refresh actions always take a fresh observation first. |

The Basic/Pro security boundary is enforced at compile time. `ClotBasic.app`
stages only `edition_basic.blood`, `clot_powerui.m`, `pro_storage.m`,
`pro_services.m`, `pro_ui.m` and `power_assertion.m`; it links no helper client, daemon/agent
registration API, SMC or root symbols. It links `ServiceManagement` solely for
the unprivileged `SMAppService.mainAppService` Launch at Login switch, plus
`UserNotifications` and `UniformTypeIdentifiers` for opt-in notifications and
the CSV save panel. `pro_services.m` never names `local.clot.pro.helper`,
daemon/agent/login-item service APIs or SMC keys. The build verifies that
absence, and `edition_basic.blood` never names a helper symbol.
`ClotPro.app` adds `edition_pro.blood` and `clot_pro_client.m`; the helper
itself is installed only by explicit user registration from Clot Pro. The
Basic/Pro menu-bar shell does not stage `classic.blood`; `pro_surface.blood`
supplies its hooks and reads the persisted menu-bar style.

## Changing a boundary

Review the staged file list, package manifest, native imports, child identities
and `menubar/charge-boundary.awk` together. Check both targets with the
[release verifier](testing.md#release). The import and string checks detect
known regressions; they cannot establish hardware safety.
