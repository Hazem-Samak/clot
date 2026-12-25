# Clot

A native macOS menu-bar battery monitor with an optional charge-limit preview.
Written in [Blood](https://github.com/anomalyco/blood), using AppKit and
IOPowerSources. Clot works locally, without an account, telemetry, administrator
access, a privileged helper or a Shortcuts setup.

Source code: [github.com/Hazem-Samak/clot](https://github.com/Hazem-Samak/clot).
Project site: [hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/).

<p>
  <img src="docs/popover-light.png" width="345" alt="Clot in light mode showing a 67% battery and the current 80% charge limit">
  <img src="docs/popover-dark.png" width="345" alt="Clot in dark mode with 90% selected for review and 80% still configured">
</p>

*Preview with simulated readings.* The gauge shows the battery level. **Saved**
shows the configured limit. Choosing a different percentage leaves that setting
alone until you review and confirm.

## Release and download status

Clot is in development. The **source repository and website are public**, but
there is **no signed installer or binary release yet**: no GitHub release or
tag, no downloadable DMG, no published Homebrew cask and no Developer ID
signing or notarization. Ad-hoc signed local previews are for testing only and must not be
distributed. Until a signed release exists, build locally from source with the
commands below or from the [menu-bar guide](menubar/README.md). See the
[release runbook](docs/release.md) for what remains before a public binary
release.

## Build locally

Use macOS with Apple Command Line Tools and [Blood 0.0.22](https://github.com/anomalyco/blood/releases/tag/v0.0.22).
Development and testing are on Apple silicon. The deployment target is macOS 13;
older macOS versions and Intel Macs still need validation.

```sh
./menubar/build.sh --test       # isolated offline checks, development and release
./menubar/build.sh              # read-only monitor → build/Clot.app
./menubar/build.sh --popover    # experimental controls → build/Phase-10/Clot.app
```

The script ad-hoc signs each app for local use. It does not install or launch it.
Quit other copies of Clot before opening a build. See the [menu-bar guide](menubar/README.md)
for display preferences, earlier previews and recovery. The separate root CLI
prints one battery report and exits.

## What the preview can do

- Show battery state, an estimated health percentage, cycles and temperature
  when available. A dash means the reading is unavailable; the tooltip says
  whether Clot is retrying automatically or waiting for a refresh.
- Show macOS estimates for time remaining or time to full when the reported
  power source and battery state agree.
- See estimated Mac power use in watts under **System Load** in the menu-bar
  dropdown. Choose **Settings → Power refresh** for 1, 2, 5 (default) or
  10 seconds. The refresh timer stops when the dropdown closes.
- Open **History** (⌘Y) to see battery levels and charging over the last
  6 hours, 24 hours, 7 days or 30 days. Clot saves History locally and keeps
  it for 30 days across restarts; **Clear History…** in the History window
  removes it. Click or select a bar to inspect one column; the footer shows
  the selected reading or power value and its age, and selecting the same bar
  again clears it. See [Saved History](menubar/README.md#saved-history-0118).
  Its power snapshot shows the live battery flow, estimated Mac power use and
  cycle changes for the current session.
- Select **History → Power** for average and peak System Load over the same
  four ranges. On battery, Clot also estimates time to empty from recent
  changes in battery level for the current session.
- Open **Settings → Battery Info…** for a 30-day summary computed from saved
  History: estimated health trend, latest reading age, design and full-charge
  capacity, capacity lost from the peak, approximate charging sessions, daily
  energy for the last 7 local days, time at or above 80%, and a 24-hour
  runtime estimate that appears only while the newest recorded sample is
  recent. **Export CSV…** writes a local aggregate-only copy to `~/Downloads`
  only when you click it.
- Read the configured charge limit on demand and offer 80%, 85%, 90%, 95% or
  100% on the supported host. A change needs a fresh reading, battery power,
  a separate confirmation and a matching readback.
- Press **⌘I** for [one-time charging instructions](menubar/README.md#one-time-full-charge-0115)
  and an explanation of when macOS resumes charging. Clot’s 100% choice
  can change the saved limit.
- Open **Settings** (⌘, while the popover is open) to choose System, Light or
  Dark, choose whether the menu bar shows **Icon + %**, **Icon only** or
  **% only**, or hide the battery detail row. Settings are grouped under
  **Appearance & power** and **Menu bar & startup**. Preferences stay local.
  Launch at Login is optional.
- On first launch, a five-page onboarding window explains local monitoring,
  privacy, saved History, the charge-limit preview and optional permissions.
  **Continue** / **Get Started** (Return) or **Skip** (Escape) dismiss it;
  **Back** returns to the previous page. It is not shown again after you
  finish or skip it.
- Choose **Settings → Notifications** for low battery, reaching the last
  checked charge limit, charging started or charging stopped. Set a
  [daily reminder](menubar/README.md#daily-limit-reminder-0116) to review
  your limit. All five switches start off. Clot requests permission only
  when you enable a notification.

**Experimental:** Charge control uses Apple's private PowerUI framework through
a short-lived, unprivileged `ClotLimit` executable. It is restricted to
Mac16,12 on macOS 27.3 (26C62). macOS can change or remove this interface.
A configured limit can persist after Clot quits. For an uncertain result,
check **System Settings → Battery → Charging** before doing anything else.

Earlier supervised trials verified configuration at 80–95%. Only the 80% cutoff
has a physical observation. The 100% option has only been simulated. See
[charging evidence and limitations](docs/standalone-charge-control.md).

## Privacy and where data lives

Clot has no accounts, telemetry, analytics or network code, and stores nothing
outside your Mac. The Phase 10 preview (0.12.0) keeps local settings
(`ClotAppearance`, `ClotMenuBarDisplay` / legacy `ClotShowPercentage`,
`ClotShowBatteryDetails`, `ClotPowerRefreshSeconds`, notification keys and
`ClotOnboardingSeen`) in its own `NSUserDefaults` domain. Its History file at
`~/Library/Application Support/local.clot.menubar.preview10/history.bin`
(format v2, at most 656,672 bytes) holds five-minute aggregates for up to 30
days:

- battery level, low/high, charging and discharging flags, and bucket bounds;
- System Load sample count, sum, peak and latest sample time;
- aggregate battery capacity per occupied bucket: design capacity, current
  full-charge capacity in mAh, and the latest reading timestamp.

It stores no serial numbers, hardware identifiers, usernames, hostnames, paths,
app usage or screen content. **Battery Info** computes health, sessions, daily
energy and runtime estimates from that file on this Mac. **Export CSV…** runs
only on an explicit click and writes 13 aggregate columns with UTC timestamps
(no identifiers) to `~/Downloads/Clot-History-YYYYMMDD-HHMMSS.csv`. Clear
History in the History window or delete the file after quitting Clot. See
[Security and privacy](SECURITY.md) and [Saved History](menubar/README.md#saved-history-0118).

## Roadmap

The current working tree is the **0.12.0** Phase 10 preview (build 120): it
adds the Battery Info window (Phase 14), History format v2 with aggregate
capacity records, History chart inspection, menu-bar display options, Settings
sections and first-launch onboarding (Phase 16). The 0.11.9 history below
remains the latest recorded live session: a supervised verification on
25 December 2026 checked the interactive UI and History, the normal sleep/wake
path, and the daily reminder while Clot was closed; Launch at Login, live
battery alerts and quantitative energy profiling remain unverified. The new
0.12.0 screens are offline-verified and have not been live-tested. The source
repository and website are public; **no signed binary release, DMG or Homebrew
package exists**, and nothing has been signed with a Developer ID or notarized.
See the
[Phase 13 live verification record](docs/phase-13-verification.md), the
[compatibility and security notes](docs/compatibility-security.md), the
[advanced charging research](docs/advanced-charging-research.md), the
[release runbook](docs/release.md) and the [approved roadmap](docs/roadmap.md).

## Contribute

Start with [CONTRIBUTING.md](CONTRIBUTING.md), [security reporting](SECURITY.md)
and the [architecture notes](docs/charging-architecture.md). Use the scoped
test command above. The full root test suite includes a live hardware read.

## License

Clot's original code, documentation and application artwork are available under
the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`),
without warranty. OpenMono is distributed under the [SIL Open Font License 1.1](menubar/fonts/OFL.txt).
See [third-party notices](THIRD_PARTY_NOTICES.md). The license does not grant
trademark rights or endorsement. Please identify modified builds clearly.

The original dropdown design references are excluded from the distribution
pending separate clearance.
