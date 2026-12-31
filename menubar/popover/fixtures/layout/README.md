# Offline native layout smoke check

Standalone, opt-in check for the real Blood view factories behind Settings,
Power Flow, Notifications, Charging Sessions, Schedules, onboarding, History and both Battery Info pages. It constructs the production AppKit
views offscreen with deterministic synthetic History data, in light and dark
appearances, and checks layout, rendered controls, state copy and navigation
wiring without launching Clot.

It is not part of `menubar/build.sh --test` or CI. AppKit needs a local
graphical session and its text metrics vary by OS, so the check is local-only
until portability is proven.

```sh
./menubar/popover/fixtures/layout/test.sh [dev|release] [--output DIR]
```

Requires Blood 0.0.28 on `PATH` and Apple Command Line Tools. The script runs
Blood with `BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0`, stages a temporary package
from the production sources below (never `build/`), and removes it on exit.

## What it checks

- **Factories:** `pop_content`, `preferences_view`, `energy_view`, `alerts_view`, `onboarding_view`, `history_view`,
  `insights_view` and `trends_view` from the working tree, plus their pure models and shared
  layout helpers.
- **Power Flow:** exercise the six menu choices with missing values, charging,
  battery draw, idle, battery draw on AC and maximum readings. Include gaps
  in each populated chart. Verify both entry points and keyboard shortcuts.
- **Geometry and clipping:** root canvas size, every direct subview frame stays
  inside the canvas, single-line labels fit their frames, wrapping labels fit
  their measured height/width, and button/segment titles fit their controls.
- **Keyboard and accessibility:** check for duplicate button shortcuts on
  the same view, missing labels/help on shortcut and tagged buttons, and
  the expected keys and modifiers on the Settings and Battery Info actions.
  Send synthetic Command shortcuts to each offscreen view after substituting
  a local counter for all shortcut targets. Verify enabled buttons respond
  once and disabled buttons stay silent.
- **Settings:** appearance and power pickers, menu-bar picker, Details and
  Launch at Login switches, Welcome…/Notifications…/Battery Info…/Done and
  conditional Open Login Items… buttons, action selectors, Return shortcut,
  guidance copy and disabled Login states, light/dark palettes.
- **Power and reminder:** render the live fields with synthetic values,
  change the battery direction in place, check the accessible values and
  verify that System Load stays separate. Include reminder comparisons
  for charging ahead of or behind plan and a lower saved limit.
- **Charging notices:** check temperature and changed limits alongside a
  reminder, a 100% limit, an unplugged proposal and blocked recovery.
  Verify that the correct action and keyboard shortcut remain available.
- **Charge controls:** an inert header above the real picker and buttons.
  Check the charging state below, at and above the last checked limit,
  matching saved and registered values, a session estimate toward 80%,
  a post-review reading, the 80–85% Sailing action with its disabled
  picker and Stop guidance, 75% monitoring while charging and stopped, the
  manual Sailing preset and view-only results
  for a mismatch, empty registration or failed registration. Check
  that a pending selection gives way to the saved limit on AC, that the
  guide distinguishes charging at the limit, a stopped battery at the
  limit and a reading above it,
  that the Settings shortcut has no Return key and that only the eligible
  unplugged view offers Review. During verification on either source,
  check the progress message, empty picker and disabled review button.
  In recovery, verify that a prior selection
  disappears and that the button opens Battery Settings on either power
  source. Check that the optional recovery comparison remains separate
  from both acknowledgement and editing. The fixture checks the
  selector without opening System Settings.
- **Notifications:** synthetic permission states, thresholds, charge range, supported and unavailable temperature alerts, charging alert
  controls, daily and weekly reminders, planned limits and time pickers. No permission request or delivery.
- **Onboarding:** all five pages in light and dark: page title, wrapped body,
  step counter, primary button (Continue / Get Started), Skip, Back only after
  page one, action selectors and Return/Escape shortcuts.
- **History:** populated/empty/single-bar battery and power charts, stats,
  pickers, Refresh/Clear/Done actions and shortcuts, 72 tagged inspect buttons,
  Previous/Next navigation buttons and enabled states, selected-column caption,
  saved/damaged-blocked/save-failed notices with their accessibility details.
- **Battery Info:** populated, empty and UTC-fallback states; health, capacity,
  charging sessions, daily energy, high-charge and runtime estimates; Export CSV…
  and Done actions; saved, unsaved and damaged-History copy and details.
- **Trends:** Overview/Trends navigation, calendar with sparse and missing
  days, maximum energy totals, comparisons, UTC fallback, export and disk
  conflict guidance. Verify date tags, previous/next keyboard controls and
  selected states for the first date, a gap and today. Require accessible,
  enabled buttons for every chart column and visible date, and exclude
  decorative calendar text from the accessibility tree.

## Optional private snapshots

`--output DIR` must name an existing directory **outside the repository**; the
script refuses paths inside it so generated PNGs are never committed. The
cases cover the five guides, planner permissions, adapter rating, raw and macOS levels,
keyboard selection and view-only limits (1%, 75%, 99%, expiry and recovery),
failed limit reads on battery and AC and disk conflicts in History and Battery Info. Each case renders to
`<case>.png` for private inspection. Existing images are never replaced.
Without `--output`, no snapshots are written.

## Safety boundary

- The temporary package includes only pure popover models/view files, shared
  layout helpers and fixture support; no app entry point, live power reader,
  PowerUI/SMC code, notifications bridge, History file bridge or preferences
  controller.
- `inspect.m` checks in-process views and calls their key-equivalent handler
  directly. It never posts system events or invokes Clot actions.
  It sets the process's `NSApplication` appearance in memory, registers
  `OpenMono` fonts for the process only (CoreText, no installation), and writes
  PNGs only to the explicit outside-repo output directory.
- Before running, the script checks `otool -L`, `nm -u` and `strings`: it
  allows only AppKit/Foundation/CoreText/CoreFoundation system libraries and
  rejects IOPowerSources/IOKit/PowerUI/SMC symbols, ServiceManagement,
  UserNotifications, NSUserDefaults, NSWindow/NSPopover/NSAlert, History/alert/
  reminder bridges, process spawning and direct filesystem mutation imports.
- No live Clot app, hardware reads, real preferences/History, onscreen windows,
  prompts, network, installation, root actions or unfiltered Blood tests.

## Limits

The fixture checks view construction, wiring and offscreen key handling.
It cannot verify live focus, keyboard layouts or VoiceOver speech. It omits
real button actions, controllers, window
presentation, confirmation alerts, preferences or History persistence, CSV
export, notifications, or live hardware behavior. Layout checks use the host's
AppKit text metrics; snapshots are for private inspection only.
