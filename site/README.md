# Clot website

Static, script-free site for Clot: plain `index.html` + `styles.css`, local OpenMono
fonts and local artwork only. No JavaScript, analytics, cookies, third-party requests,
download buttons, Homebrew card or donation link. Outbound links are plain anchors to
GitHub (repository, `SECURITY.md`, advisory form, docs, license, notices, OFL,
`CONTRIBUTING.md`, build notes, user guide, History upgrade warning).

**Status:** published via GitHub Pages at
[https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/) from the
orphan `gh-pages` branch (site root from `site/` via `git subtree split`; HTTP 200 on
26 December 2026). Source is public at
[https://github.com/Hazem-Samak/clot](https://github.com/Hazem-Samak/clot). No GitHub
release/tag, signed DMG, Homebrew cask or notarized binary exists. The redesign matches
`main:site` at `e6c4049`; remote `gh-pages` at `15b599f` was built by GitHub Pages, and
on 26 December 2026 HTML, CSS and all site assets byte-matched over HTTP 200 with all 11
in-page anchors resolved. Current local site edits (source-only copy, offline-render
captions, accessibility/touch-target CSS, canonical/Open Graph/Twitter metadata, CSP and
no-referrer meta tags, `sitemap.xml`, build/footer doc links and `check.py`; plus the
History recovery notes, setup guide and Overview/Trends switcher) are
**not deployed**; they remain pending owner approval and a fresh `gh-pages` deployment
and check.

## Structure and anchors

- **Hero** (`#hero-title`): "Your battery, told straight."; status reads "in
  development / source only"; fineprint says no binary, DMG or Homebrew package is
  published. Primary call **Build from source** → `#build`. Right column is a
  script-free preview stage with an Auto / Light / Dark control (caption: Clot 0.12.0
  preview, rendered offline in AppKit with synthetic readings — not a live capture).
- **Facts strip**: read-only, 30 days, no network, GPL-3.0-only.
- **Battery Info** (`#battery-info`): native radio buttons switch between
  Overview and Trends with arrow keys or clicks. Each page uses separate
  synthetic readings. The visible `<picture>` follows `prefers-color-scheme`.
  The other page is hidden from the accessibility tree with `display: none`.
- **What Clot does** (`#features`): four rows (At a glance, System Load,
  History, Charge limit).
- **Choose your build** (`#preview`): short source/shared-build intro, then a four-row
  table (Build, Shows, Changes, Saves). ARIA table roles keep it a table when rows stack
  at ≤760 px; each `td[data-label]` matches its column header.
- **Build from source** (`#build`, alias `#download`, heading id `download-title`):
  terminal block, three notes, callout on manual login items, charge-limit recovery and
  the off-limit `blood test` warning, then links to `docs/getting-started.md`, `packaging/README.md`,
  `CONTRIBUTING.md`, `menubar/README.md` and the History upgrade warning in
  `docs/history-v2.md#upgrade-and-downgrade-release-warning`.
- **Tested on one Mac** (`#hardware`), **Local by default** (`#privacy`, `#security`),
  **License** (`#license`, with `#donate` on "No donations are collected."), footer
  (footer links: Source, User guide, Contributing, Security, License, Back to top).
- **Legacy IDs kept:** `#top`, `#main`, `#hero-title`, `#features`,
  `#features-title`, `#preview`, `#preview-title`, `#hardware`, `#hardware-title`,
  `#privacy`, `#privacy-title`, `#download`, `#download-title`, `#license`,
  `#license-title`, `#donate`. New: `#battery-info`, `#battery-info-title`,
  `#security`, `#build`.

## Preview stage

- Clipped native radios `#pv-auto` (default), `#pv-light`, `#pv-dark` share
  `name="pv-theme"` in a `<fieldset>` with an `.sr-only` legend; labels are the
  segmented control. Arrow keys work natively; the focus ring is drawn on the label via
  `#pv-…:focus-visible ~ .pv-bar label[for="pv-…"]`.
- Touch targets: `.pv-switch label` is at least 28 px high on fine pointers and 44 px on
  screens ≤760 px or coarse pointers; brand, nav, footer and record/build links share the
  44 px minimum on those screens. This affects only the bar above the stage; the stage
  alignment geometry below is unchanged.
- `#pv-auto` follows `prefers-color-scheme`; Light/Dark override the preview only.
  Sibling rules swap `.pv-img-light` / `.pv-img-dark` with `display`, so the hidden
  image leaves the accessibility tree and each keeps its own alt text.
- Stage colours match the renders: light `#f9f5f2` / ink `#241318`; dark `#180e12` /
  ink `#f5f2f0`; `--pv-*` also sets bar tint, hairline, border and shadow.
- **Alignment:** the menu-bar strip spans the stage; `.pv-menubar` and `.pv-device`
  share 44 px gutters, and `.pv-menubar-inner` uses `padding-inline: 3.39%`, matching
  the render's right content inset (24 / 708). The 67% item's right edge aligns with the
  popover panel's right edge at every width; below 520 px gutters become 0 and the
  percentage holds alignment. Measured in Chromium: 1440 px → 1243.37 vs 1243.38 px;
  390 px → 360.93 vs 360.94 px. Re-measure these, the gutters and `--pv-*` colours if
  the popover renders change. The menu-bar item is `aria-hidden`.

## Discoverability and privacy headers

- `<link rel="canonical">`, `<link rel="sitemap">`, `og:url` and `sitemap.xml` use
  the published GitHub Pages URL `https://hazem-samak.github.io/clot/`. Update them only
  if the site moves. There is no `robots.txt`: crawlers read it only at the host root
  (`https://hazem-samak.github.io/robots.txt`), not under this project subpath, so a copy
  here would have no effect. Search indexing still depends on GitHub Pages and external
  search engines; the sitemap and its in-page link advertise the canonical URL.
- `meta name="description"`, `og:description` and `twitter:description` share one
  source-only description; `og:image`/`twitter:image` use the published
  `assets/popover-light.png` (708×826) with alt text.
- `meta name="referrer" content="no-referrer"` keeps outbound clicks from sending page
  paths as referrers.
- `meta http-equiv="Content-Security-Policy"` sets `default-src 'none'` with `'self'`
  only for images, styles and fonts, plus `base-uri 'none'` and `form-action 'none'`.
  No inline style or script is allowed, and `frame-ancestors` is omitted because meta
  CSP ignores it.
- No JSON-LD or inline scripts: structured data would need a script tag and is omitted
  so the no-scripts claim stays true.

## Files

| Path | Purpose |
| --- | --- |
| `index.html`, `styles.css` | Page and styles: source-only metadata (canonical, Open Graph, Twitter, CSP, no-referrer), palette from `docs/design-palette.md`, OpenMono headings with system sans body, preview control, responsive rules and touch targets. |
| `sitemap.xml` | Single-URL sitemap for the published Pages origin. |
| `check.py` | Stdlib-only offline structural validator (`python3 site/check.py`). Checks required files, duplicate/missing IDs, fragments, label and ARIA references, image alt/width/height, local and CSS URL resources, blocked scripts/embeds/inline handlers/external loads, repository blob link paths, and canonical/sitemap agreement. Deliberately ignores copy, versions, test counts and CSS appearance values. |
| `assets/clot-icon.png` | Copy of `assets/clot-icon-1024.png` (GPL-3.0-only). |
| `assets/popover-light.png`, `popover-dark.png` | Native 0.12.0 popover views (708×826) rendered offscreen with synthetic readings. The website and GitHub README share these files. |
| `assets/battery-info-{light,dark}.png`, `assets/trends-{light,dark}.png` | Native 0.12.1 AppKit renders (1008×1344). Use `insights-populated` and `trends-calendar` from the [layout fixture](../menubar/popover/fixtures/layout/README.md). Shared with the root README. |
| `assets/fonts/` | Unmodified OpenMono v1.002 Regular/SemiBold + `OFL.txt` (SIL OFL 1.1); hashes match `menubar/fonts/README.md`. |

`docs/design-dropdown-mock-*.png`, `docs/history-*.png`, `docs/power-*.png` and older
Settings/Notifications/guide renders are not used.

## Build instructions

```sh
git clone https://github.com/Hazem-Samak/clot.git
cd clot
./packaging/build-local.sh --doctor    # offline setup check; add --popover to check the preview
./packaging/build-local.sh              # read-only monitor → build/Clot.app
./packaging/build-local.sh --popover    # opt-in 0.12.1 preview → build/Phase-10/Clot.app
```

Default: standard read-only app 0.4.0 (`local.clot.menubar`). `--popover`: opt-in Phase 10
preview 0.12.1 / 121 (`local.clot.menubar.preview10`). The wrapper reuses Blood 0.0.22 if
installed, else temporarily downloads the official arm64 archive, verifies its pinned
SHA-256 before extraction, and removes it on exit; `--offline` forbids the download and
requires installed Blood 0.0.22. Needs an Apple silicon Mac with Apple Command Line
Tools; no Apple account. It ad-hoc signs and verifies, and never installs, launches,
registers at login or publishes. Manual login: move the app to Applications, open once,
add under System Settings → General → Login Items. Offline checks:
`./menubar/build.sh --test`; never run unfiltered `blood test` at the root.

## Preview locally and checks

Run the offline structural validator before every change (standard library only, no
network, no browser; deterministic):

```sh
python3 site/check.py
```

It checks `index.html` and `styles.css` for required files, duplicate or missing IDs,
broken fragments, label and ARIA references, image alt/width/height attributes, local
resources and CSS `url()` targets (including fonts), blocked scripts, embeds, inline
handlers and external loaded assets, repository blob link paths, and canonical/sitemap
agreement. It deliberately does not assert copy, versions, test counts or CSS appearance
values. To serve the page locally:

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory site
```

The validator does not replace browser QA. Check before every change: no scripts, inline
handlers, iframes or external resources; unique IDs, working anchors, legacy IDs
present; no horizontal overflow at 320, 360, 375, 390, 520, 768, 1024 and 1440 px; table
stacks at ≤760 px; terminal wraps without sideways scrolling on mobile; both OS schemes
and all preview states; arrow keys, focus rings, skip link; 44 px touch targets on
narrow/coarse screens; menu-bar/popover alignment; Battery Info pair present at 1008×1344
and loading via `<picture>`; README image paths resolve. Contrast: light ink 16.4:1,
muted `#66535a` 6.6:1, accent `#b80d28` 6.2:1, white on `#b80d28` 6.7:1; dark ink 17.0:1,
muted `#b7a9ae` 8.4:1, accent `#ff7a86` 7.6:1, white on `#c8102e` 5.9:1; terminal
`#f5f2f0` 17.0:1 on `#1a0d12`. Earlier revisions were checked with a local server and
headless Chromium/Playwright in both schemes using the real Battery Info PNGs; no app
launched, no hardware test. The metadata, copy and touch-target edits in this revision
passed `python3 site/check.py` and local Chromium checks in both colour schemes,
including the keyboard controls, table semantics and narrow layouts.

## Deploy and maintain

- **Publishing:** Pages serves `gh-pages` at the repository root. After approval and updating
  `site/`, refresh it from `site/` (e.g. `git subtree split --prefix=site -b gh-pages-tmp`
  then fast-forward push to `gh-pages`) and confirm the canonical URL and assets load.
- **Claims to keep true:** 0.12.1 in development; no signed binary/DMG/Homebrew; no
  donations collected; charge control only on Mac16,12 / macOS 27.3 (26C62); 0.12.0
  has a [short live test on one Mac](../docs/phase-20-verification.md) covering
  onboarding, the popover, Settings, Battery Info, History upgrade, backup,
  relaunch, export and clearing. A follow-up [live check](../docs/phase-20-verification.md#follow-up-damaged-and-unsupported-history)
  covered damaged and unknown-format History files. The [0.12.1 live check](../docs/phase-25-verification.md)
  covered a replacement file conflict, chart navigation, Welcome replay and five restarts.
  The [passive baseline](../docs/phase-25-verification.md#12-hour-passive-baseline)
  covers four one-minute samples through hour 12. The 24-hour test remains incomplete.
  Keep the 0.11.9 sleep/wake and reminder evidence separate. See
  [the verification guide](../CONTRIBUTING.md#development-and-verification)
  for current offline coverage. Built-in Launch at Login failed on the tested ad-hoc build. History storage claims: 30-day active
  `history.bin` (max 656,672 bytes) plus one private fixed `history.v1.bin` v1-upgrade
  backup until Clear History or manual removal; upgrade requires the original still
  present matching v1 header, framing and CRC validation plus a private backup, so
  changed originals or existing backup conflicts block migration; the backup cannot
  restore newer v2-only readings, and a failed restore blocks saves while monitoring
  continues in memory until relaunch retry or Clear History (removes any Clot-made
  backup first and stops if it cannot be removed, then attempts `history.bin`; failed
  main removal may leave only `history.bin`, and exports stay). When a
  signed release exists, replace the hero fineprint, build lede and comparison copy with
  real download/checksum info while keeping build-from-source; add a donation URL only
  if the maintainer supplies one, outside the build path.
- **No analytics or third-party assets.** Keep palette, fonts, README (it mirrors claims,
  quick start and Battery Info render; docs link its `## Privacy and where data lives` and
  `## License` headings), the popover stage geometry/alt/caption and the canonical Pages
  URL in sync. Never link `docs/design-dropdown-mock-*.png`.
- **When structure changes:** run `python3 site/check.py` after editing pages, assets,
  links or `sitemap.xml`, and update this README if files or anchors change. The
  validator follows the page's canonical URL and checks linked repository file paths; it
  does not encode copy, versions, test counts or CSS values.
