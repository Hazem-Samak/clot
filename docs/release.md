# Clot release runbook — Phase 18 (public release)

**Prepared 25 December 2026; final offline verification recorded 26 December 2026 (early morning EET); updated 26 December 2026 after publication of the source repository and website. Status: public source repository [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) (code commit `48eebd6`; docs/verification/publication update `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged) and website [hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/) are published; no GitHub release/tag, no signed binary/DMG, no Homebrew tap/package and no Developer ID signing or notarization.**

Clot is in development. The public GitHub repository and the GitHub Pages
website now exist, but there is **no stable public binary release**: no GitHub
release or tag, no public signed/notarized DMG, no published Homebrew tap and
no Developer ID certificate or notarization credentials in this workspace.
Everything below separates what is published and verified offline from owner
actions that still need credentials, an approved paid Apple Developer Program
membership, a custom domain purchase, or explicit approval to publish a binary
release.

Nothing in this document authorizes creating tags or releases, publishing
binaries or ad-hoc DMGs, registering a custom domain, spending money, signing
with credentials, or running live hardware, SMC, charging or login-item tests.
Those steps are marked **OWNER ACTION** or **BLOCKED**.

Related files (prepared in the Phase 18 offline pass; docs updated for 0.12.0
and the 26 December 2026 publication):

| File | Purpose |
| --- | --- |
| `packaging/build-dmg.sh` | Builds `Clot-<version>.dmg` + `.sha256` from a built app; optional DMG signing and notarization. |
| `packaging/clot.rb` | Homebrew Cask template (`Hazem-Samak/clot` URLs; `sha256`/bundle-ID placeholders); not in any tap. |
| `packaging/README.md` | How to use the packaging scripts and templates. |
| `site/index.html`, `site/styles.css`, `site/README.md`, `site/assets/` | Published static website (GitHub Pages from the orphan `gh-pages` branch) with no scripts, trackers or external resources. |
| `docs/release.md` | This runbook. |

---

## 0. Current state

| Item | State at this revision (26 December 2026; final offline verification early morning EET, publication updates later the same day) |
| --- | --- |
| Phase | Phase 14 Battery Info/CSV and Phase 16 interface work are implemented and offline-verified in the frozen 0.12.0 tree (final `--test` run and all four bundle builds recorded 26 December 2026); Phase 15 research is complete; Phase 18 source repository and website are published (items 1–3), while binary release items 4–8 remain open. Phases 13 and 17 still contain open live/verification work (see `docs/roadmap.md`). |
| Current preview (working tree) | Phase 10 preview **0.12.0**, build **120**, bundle ID `local.clot.menubar.preview10`, display name `Clot Preview`, bundle file `Clot.app`, built ad-hoc at `build/Phase-10/Clot.app` by `./menubar/build.sh --popover` (rebuilt 26 December 2026; arm64; `Info.plist` readback 0.12.0/120). **Not signed with a Developer ID, not notarized, not published, and its new UI has not been live-tested.** |
| Latest recorded live session | The 25 December 2026 supervised session ran the earlier **0.11.9**, build **119** bundle with History format v1 (now historical; see `docs/phase-13-verification.md`). No live session has been run on 0.12.0. |
| Standard monitor | **0.4.0**, build **4**, bundle ID `local.clot.menubar`, built ad-hoc at `build/Clot.app` by `./menubar/build.sh` (rebuilt 26 December 2026; arm64; readback confirmed). |
| Earlier previews | Phase 9 preview 0.9.1 (91, `local.clot.menubar.preview9`); Phase 8.6 preview 0.8.6 (86, `local.clot.menubar.preview86`) — both rebuilt 26 December 2026 with readback confirmed; earlier Phase 10 preview 0.11.9 (119) was the bundle used for the 25 December live session and has been replaced at `build/Phase-10/Clot.app` by the 0.12.0 build. |
| Next/public version | 0.12.0 / 120 is the current development preview in the public source (code commit `48eebd6`; docs/verification/publication update `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged), not a binary release. There is no tag or GitHub release. A final public version/build and public identity are undecided; this document uses `<version>` in templates and examples for the eventual release. Do not tag, sign or announce 0.12.0 as a released binary until signing, notarization and publication actually happen. |
| Signing | Ad-hoc only. `security find-identity -v -p codesigning` reports **0 valid identities**. No Developer ID, no hardened runtime, no notarization, no stapling. |
| Launch at Login | Blocked on ad-hoc builds: `SMAppService.mainAppService.status` returned NotFound (3) from the build path and a temporary `/Applications` copy (`docs/phase-13-verification.md`). Needs a signed build and live verification. |
| Network | The standard monitor, CLI and previews contain no network code, telemetry, analytics, accounts or credential handling. |
| License | Original code, documentation and artwork: **GPL-3.0-only**. OpenMono Regular/SemiBold: **SIL OFL 1.1**. |
| Public surfaces | **Published:** source repository [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) (`main`; first/code commit `48eebd6` "Clot 0.12.0: battery intelligence, premium UI, and release preparation", 186 tracked files at that commit; docs/verification/publication update `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged; `build/`, `dist/`, `.blood/`, `hello/`, `/clot`, design-dropdown mocks and `.DS_Store` excluded via `.gitignore`, with `/dist/` added), issue templates under `.github/ISSUE_TEMPLATE/` (`bug_report.yml`, `feature_request.yml`, `config.yml` linking private vulnerability reporting and `CONTRIBUTING.md`), private vulnerability reporting enabled, no Discussions, topics `battery`, `macos`, `menu-bar`, `swift-alternative`; website [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/) served by GitHub Pages from the orphan `gh-pages` branch (root, built from `site/` via `git subtree split`), also set as the repository homepage; a read-only curl check on 26 December 2026 returned HTTP 200. **Not published:** GitHub release/tag, binary/DMG, Homebrew tap, custom domain, donation URL. |
| Local git state | `main` is clean and up to date with `origin/main`; local `build/` bundles are ignored and a local `gh-pages` branch/worktree may exist. Remote CI run status was not checked. |
| Notary tooling | `xcrun notarytool` and `xcrun stapler` are present via Command Line Tools; no keychain profile or credentials exist. |
| CI | `.github/workflows/macos.yml` exists on `main` and runs offline tests and both local builds on `macos-15` (arm64). It has no release or publishing job and no secrets. Remote run status not checked in this docs pass. |
| Working tree | 0.12.0 / 120 is version-bumped and includes **History format v2** (capacity records and a discharging flag, 656,672-byte maximum; decoder reads v1), Battery Info/insights, CSV export, History chart inspection, menu-bar display options (`ClotMenuBarDisplay`), grouped Settings, onboarding (`ClotOnboardingSeen`) and the Phase 16 polish. The offline docs/privacy wording in `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `menubar/README.md`, `docs/`, `site/` and this runbook was reconciled for 0.12.0 and the site `RELEASE TODO` was removed. **Final offline verification of the frozen code was recorded on 26 December 2026 (early morning EET):** `./menubar/build.sh --test` exited 0 (menu/state 39, panel 36, preview 273, policy 12, development and release; offline notification bridge, offline History file bridge and 38 charge-status cases passed; preview lint showed only 5 pre-existing `large_copy_struct` advices), and the standard, Phase 8.6, Phase 9 and Phase 10 bundles all built with `blood check`, `check_imports`, ad-hoc signing and strict `codesign` verification passing. A local ad-hoc 0.12.0 DMG smoke test was built with `packaging/build-dmg.sh` and deleted (not published; ad-hoc images are not distributable). Still pending: **live** UI/v2 persistence/upgrade verification, a v2→v1-downgrade fixture, a v2 codec benchmark, a signed/notarized release DMG, and all Developer ID signing/notarization/publication steps. |

### Phase 18 roadmap mapping

| # | Roadmap item | State at this revision | Still needs |
| --- | --- | --- | --- |
| 1 | Prepare and publish the public GitHub repository | **Done/published:** [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot), default branch `main`, first commit `48eebd6`, 186 tracked files; repository hygiene and excludes verified; issue templates (`bug_report.yml`, `feature_request.yml`, `config.yml` linking private reporting and `CONTRIBUTING.md`) added; private vulnerability reporting enabled; no Discussions (§1) | Optional: branch/tag protection for `main` and `v*` tags, Discussions/Sponsors decision |
| 2 | Distribute source under GPL-3.0-only with required notices | **Done/published for source:** `LICENSE` (GPL-3.0-only), `THIRD_PARTY_NOTICES.md`, OpenMono OFL and font hashes are in the public `main` tree; DMG script refuses bundles missing notices (§2) | For any future binary release: publish a source tag matching the built commit, attach GPL source/notices to the release; optional legal review |
| 3 | Launch the official website with supported hardware and known limitations | **Done/published:** [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/) from the orphan `gh-pages` branch (GitHub Pages, repo homepage/canonical URL set); curl check 26 December 2026 returned HTTP 200; content reflects 0.12.0 and links the public repo/security reporting; download, Homebrew and donation remain placeholders (§3) | Replace download/Homebrew/donation placeholders after a signed release; optional custom domain; re-verify after any site change |
| 4 | Provide a downloadable DMG installer | `packaging/build-dmg.sh`; tested locally with the ad-hoc 0.11.9 preview (no 0.12.0 DMG built; ad-hoc images are not distributable); checksum written and verified (§4) | BLOCKED: Developer ID signed app + notarization before public download |
| 5 | Support installation through Homebrew | `packaging/clot.rb` Cask template; `ruby -c` passes; owner/repo set to `Hazem-Samak/clot`; no tap/cask published (§5) | OWNER: after a signed release exists, fill `version`/`sha256`/bundle ID, create tap, audit/test, publish |
| 6 | Optional automatic updates preserving offline use | Design evaluation of Sparkle 2 vs. custom lightweight check, privacy/security requirements, recommendation (§6) | OWNER/engineering: decision and security review after signing; no code or dependencies added |
| 7 | Offer a way to donate without restricting features | Site placeholder with no live URL; wording and policy (§7) | OWNER: supply verified donation URL; no feature gating |
| 8 | Developer ID signing and notarization when membership approved | Step-by-step runbook, entitlements/sandbox analysis, `--sign`/`--notarize` support in `build-dmg.sh` (§8) | BLOCKED: Apple Developer Program approval, certificate, notary credentials |

---

## 1. Public GitHub repository (published)

### 1.1 What is published

The repository is public at [https://github.com/Hazem-Samak/clot](https://github.com/Hazem-Samak/clot):
default branch `main`; code commit `48eebd6` ("Clot 0.12.0: battery intelligence, premium UI, and release preparation"; 186 tracked files at that commit); docs/verification/publication update `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged.
`build/`, `dist/`, `.blood/`, `hello/`, `/clot`, the design-dropdown
mocks and `.DS_Store` are excluded via `.gitignore` (`/dist/` was added).

- **Source layout** is clear and already separated by boundary:
  - Root CLI: `main.blood`, `battery.blood`, `power_sources.blood`, `report.blood`, `battery_tests.blood`, `package.blood`.
  - Menu-bar app: `menubar/` (`build.sh`, `Info.plist`, shared `state.blood`/`presentation.blood`/`platform.blood`, `preview/`, `popover/`, `experimental/`, `fonts/`).
  - Isolated research packages: `policy/` (simulated only) and `smc/` (disabled diagnostics).
  - Documentation: `README.md`, `CONTRIBUTING.md`, `SECURITY.md`, `THIRD_PARTY_NOTICES.md`, `LICENSE`, `docs/`.
  - Assets: `assets/` (icon artwork), `docs/*.png` (simulated renders), `site/` (website source), `packaging/` (release tooling).
  - CI: `.github/workflows/macos.yml`; issue templates: `.github/ISSUE_TEMPLATE/` (`bug_report.yml`, `feature_request.yml`, `config.yml`).
- **README.md** covers the repository/website links, release and download status, build commands, the preview's features, the experimental charge-control caveat, the roadmap, contributing and licensing. It links `CONTRIBUTING.md`, `SECURITY.md`, `LICENSE`, `THIRD_PARTY_NOTICES.md`, `menubar/fonts/OFL.txt` and the architecture/evidence docs.
- **SECURITY.md** states that the source repository and website are public while no signed binary release has been published, and directs reports to GitHub **Security → Report a vulnerability** at `https://github.com/Hazem-Samak/clot/security/advisories/new` (private vulnerability reporting is enabled on the repository).
- **Issue templates and reporting:** `.github/ISSUE_TEMPLATE/bug_report.yml` and `feature_request.yml` ask for synthetic values only; `config.yml` links to private vulnerability reporting and `CONTRIBUTING.md`. Discussions are not enabled.
- **CONTRIBUTING.md** states GPL-3.0-only, font obligations, the read-only boundary, privacy rules, the scoped offline test command and the prohibition on running unfiltered `blood test` at the root.
- **CI** is read-only (`permissions: contents: read`), pins `actions/checkout` to a commit SHA, downloads Blood 0.0.22 with a pinned SHA-256, runs `./menubar/build.sh --test`, `./menubar/build.sh` and `./menubar/build.sh --popover`. It has no publishing job, no secrets and no release upload. The workflow exists on `main`; remote CI run status was not checked in this pass.
- **`.gitignore`** excludes `.DS_Store`, `.blood/`, `build/`, `dist/`, `/clot`, `/hello/`, `*.dSYM/`, `*.xcuserstate`, `*.p12`, `*.p8`, `*.mobileprovision`, `.env`, `.env.*` and the local-only design references `/docs/design-dropdown-mock-*.png`.
- **Screenshots and examples** in `README.md`, `menubar/README.md` and `docs/` are simulated and use synthetic values. Do not replace them with real serial numbers, hardware identifiers, usernames, hostnames or device logs.

### 1.2 What must not be published

- `docs/design-dropdown-mock-light.png` and `docs/design-dropdown-mock-dark.png` are local design references excluded from distribution pending separate clearance (README; `.gitignore`). Keep them out of commits, source archives and the site.
- `build/` (local bundles, including `build/Clot-0.11.7-preview.zip`), `.DS_Store`, `.blood/`, `/clot`, `/hello/`, `*.dSYM/`.
- Any credentials or signing material: `*.p12`, `*.p8`, `*.mobileprovision`, `.env*`, notary profiles, App Store Connect API keys. None exist in this workspace; keep it that way.
- Ad-hoc DMG test images. Do not attach them to releases or the site.

### 1.3 Repository hygiene (maintained after publication)

The repository is initialised and public (`origin` = `https://github.com/Hazem-Samak/clot.git`;
`main` tracks `origin/main` and is clean at this revision). Code commit `48eebd6`,
docs/verification/publication update `335103c`; subsequent commits are documentation/site/packaging-only and leave app code and tests unchanged.
Local `build/` bundles and the local `gh-pages` branch may remain in the working
copy; both are ignored/not part of `main`. For every future commit, re-run:

```sh
# Confirm excluded paths stay untracked/ignored:
git check-ignore -v build/ dist/ docs/design-dropdown-mock-light.png docs/design-dropdown-mock-dark.png .DS_Store
git ls-files | grep -E 'design-dropdown-mock|^build/|^dist/|\.DS_Store|\.p12$|\.p8$|\.mobileprovision$|(^|/)\.env' \
  && echo "UNEXPECTED FILE TRACKED" || echo "no unwanted files tracked"

# Credential-marker scan over tracked text files:
git grep -n -I -E 'BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|APPLE_ID|APP_SPECIFIC_PASSWORD' -- . \
  ':!docs/release.md' ':!packaging/README.md' || echo "no credential markers found"
```

Keep `docs/design-dropdown-mock-*.png`, `build/`, `dist/`, `.DS_Store`,
`*.p12`, `*.p8`, `*.mobileprovision` and `.env*` out of commits, source
archives, releases and the site. `/dist/` is now in `.gitignore`; still prefer
passing `packaging/build-dmg.sh --output` a directory outside the repository.

### 1.4 Remaining GitHub actions

Done on the public repository: created and pushed ([Hazem-Samak/clot](https://github.com/Hazem-Samak/clot),
default branch `main`; code commit `48eebd6`; docs/verification/publication update `335103c`; subsequent commits documentation/site/packaging-only); private vulnerability reporting
enabled (PUT 204); issue templates added under `.github/ISSUE_TEMPLATE/`
(`bug_report.yml` asks for variant/version/build — standard 0.4.0, Phase 9
0.9.1, Phase 10 0.12.0; latest live session was 0.11.9 — plus macOS build, Mac
model, steps, expected vs observed and synthetic-only values; `feature_request.yml`
covers the problem, proposed behavior and read-only/privacy/safety impact; `config.yml`
links private vulnerability reporting and `CONTRIBUTING.md`); repository homepage
set to the Pages URL; topics `battery`, `macos`, `menu-bar`, `swift-alternative`;
GitHub secret scanning and push protection enabled by GitHub defaults; no
Discussions; README and site link the repository; site deployed from `gh-pages`
(§3).

Still open (owner/integration):

- **OWNER:** branch/tag protection for `main` and future `v*` tags; optionally a
  security policy link in the repository sidebar.
- **OWNER:** decide whether to enable Discussions or Sponsors (see §7);
  neither is enabled today.
- **OWNER:** check the remote CI run status of `.github/workflows/macos.yml` on
  `main` (the workflow exists; remote status was not checked in this pass).
- **OWNER:** create a tag and GitHub release only after a signed/notarized
  binary exists (§8, §9.2–9.3). No tag/release exists now; update the README and
  site download/release links at that point.
- **OWNER:** keep `gh-pages` in sync whenever `site/` changes (see `site/README.md`).

---

## 2. GPL-3.0-only source distribution, notices and font integrity

### 2.1 License facts

- Clot's original code, documentation and application artwork are licensed under
  the **GNU General Public License, version 3 only** (`GPL-3.0-only`), without
  warranty. `LICENSE` at the repository root contains the GPLv3 text (232 lines,
  including the "How to Apply" appendix). No existing license file was changed
  in this pass.
- The license does not grant trademark rights or endorsement. Modified builds
  must be identified clearly.
- **OpenMono v1.002** Regular and SemiBold are bundled unmodified under the
  **SIL Open Font License 1.1** (`menubar/fonts/OFL.txt`; in an app bundle,
  `Contents/Resources/Fonts/OFL.txt`). Source and hashes are recorded in
  `menubar/fonts/README.md`.
- **Blood 0.0.22** is the build toolchain (MIT) and is not bundled in the app.
  `THIRD_PARTY_NOTICES.md` includes Blood's MIT license and the notices of works
  it derives from for reference, plus the OpenMono attribution.
- macOS frameworks and SF Symbols are accessed at runtime; no Apple framework or
  symbol library is bundled.
- The original dropdown design references are excluded pending clearance.

### 2.2 Integrity check — verified 25 December 2026

Hashes of the repository files and the copies inside `build/Phase-10/Clot.app`
matched:

| File | SHA-256 |
| --- | --- |
| `menubar/fonts/OpenMono-Regular.ttf` | `bbda8a0991d8b6383c5c47dd4b77dbe7520bc8ccb4cf053958222bca2421be5b` |
| `menubar/fonts/OpenMono-SemiBold.ttf` | `fed7594185931abb3428365ff8e4c95636adc9bfd5140ee6a50334d6081e4fc9` |
| `menubar/fonts/OFL.txt` | `1cd7104eb5b154ededc31554380a42d73aff422da1be1e726e3317581b6b4962` |
| `LICENSE` | `fb981668c18a279e285fc4d83fba1e836cc84dd4daa73c9697d3cfd2d8aca6e0` |
| `THIRD_PARTY_NOTICES.md` | `ab1a3a4c5788b2280619ca7ef0db069658f7aabf4b0d5e01c2fd07ef28d45c16` |

The font hashes match the table in `menubar/fonts/README.md`, and the copies in
`site/assets/fonts/` match the same three font/OFL hashes. The app bundle's
`Contents/Resources/LICENSE`, `Contents/Resources/THIRD_PARTY_NOTICES.md` and
`Contents/Resources/Fonts/*` are byte-identical to the repository files.

Re-run before every release:

```sh
shasum -a 256 \
  menubar/fonts/OpenMono-Regular.ttf \
  menubar/fonts/OpenMono-SemiBold.ttf \
  menubar/fonts/OFL.txt \
  LICENSE THIRD_PARTY_NOTICES.md

APP=build/Phase-10/Clot.app
cmp LICENSE "$APP/Contents/Resources/LICENSE"
cmp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
cmp menubar/fonts/OFL.txt "$APP/Contents/Resources/Fonts/OFL.txt"
cmp menubar/fonts/OpenMono-Regular.ttf "$APP/Contents/Resources/Fonts/OpenMono-Regular.ttf"
cmp menubar/fonts/OpenMono-SemiBold.ttf "$APP/Contents/Resources/Fonts/OpenMono-SemiBold.ttf"
```

`menubar/build.sh` copies these files into every bundle before signing, and
`packaging/build-dmg.sh` refuses to package a bundle that is missing
`LICENSE`, `THIRD_PARTY_NOTICES.md` or `Fonts/OFL.txt`.

### 2.3 GPLv3 source-distribution checklist

GPLv3 §6(d) allows conveying object code by offering it from a designated place
if equivalent access to the Corresponding Source is offered from the same place
at no further charge. For Clot's direct distribution this means:

- [ ] Every public binary release (DMG) has a matching public source tag
      `v<version>` containing the complete preferred source for building it:
      root CLI sources, `menubar/`, `policy/`, `smc/`, `docs/`, `assets/`,
      `packaging/`, `site/` (if shipped), build scripts, `LICENSE`,
      `THIRD_PARTY_NOTICES.md`, font files and `OFL.txt`.
- [ ] The release notes and the download page next to the DMG state where to
      get the corresponding source for that exact tag (for example, the GitHub
      source archive link for `v<version>`), with no extra charge and no
      registration.
- [ ] Optionally attach a source archive to the same release:
      `git archive --format=tar.gz --prefix="Clot-<version>/" -o "dist/Clot-<version>-source.tar.gz" "v<version>"`
      (run after the release tag exists and after excluding
      `docs/design-dropdown-mock-*.png`, which are git-ignored).
- [ ] Build instructions are public (`README.md`, `CONTRIBUTING.md`,
      `menubar/README.md`), including the pinned Blood 0.0.22 toolchain and how
      to obtain it. The CI workflow shows the exact pinned download and SHA-256
      (`c25990eff1787df0a1be04a66173f5f46c32d0c9c90766ec3b28a70d6f17d5c4`).
- [ ] The shipped app bundle contains `LICENSE`, `THIRD_PARTY_NOTICES.md` and
      `Fonts/OFL.txt`; the website and release notes link to the license and
      notices.
- [ ] No extra restrictions are added to the binary, the source or the
      download (no mandatory accounts, no feature gating, no anti-circumvention
      DRM).
- [ ] Modified builds are marked as modified and remain under GPL-3.0-only;
      the Clot name is not used in a way that implies endorsement.
- [ ] If a release is ever shipped as a "User Product" under GPLv3 §6, review
      the Installation Information requirement with counsel. A macOS app
      downloaded directly is normally not such a product, but this runbook is
      not legal advice.

The corresponding source must remain available for as long as the binary is
offered. Keep old release tags and source archives online; do not delete them
during rollback (§10).

---

## 3. Official website (published)

### 3.1 Published site and source

**Published (26 December 2026):** [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/).
GitHub Pages serves the **orphan `gh-pages` branch at its root**, built from
`site/` via `git subtree split`. The Pages URL is set as the repository
homepage and canonical site URL. A read-only `curl` check on 26 December 2026
returned HTTP 200 at the canonical URL. There is no custom domain. The
repository is public at [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot)
(code commit `48eebd6`; docs/verification/publication update `335103c`).

`site/` is a static, self-contained site:

- `site/index.html` — one page with: hero and current status (Phase 10 preview
  0.12.0, build 120, in development, no stable public release); features (menu
  bar, battery detail, saved History with column inspection and v2 capacity
  aggregates, Battery Info & local CSV, onboarding/menu-bar display/Settings
  sections, System Load/runtime, experimental charge limit, notifications,
  one-time full charge guide, appearance/type); the standard vs. Phase 10
  preview boundary and verification scope (273 preview tests, 26 December 2026
  final offline run/build, 0.11.9 live session, 0.12.0 UI offline-only);
  supported hardware and known limitations; privacy and security reporting
  (History v2 fields, CSV export on click, preferences, repository security
  links); download placeholders with the source repository linked; optional
  donation placeholder; GPL/OFL/third-party credits. Outbound anchors point to
  `https://github.com/Hazem-Samak/clot`, its `SECURITY.md` and
  `https://github.com/Hazem-Samak/clot/security/advisories/new`; no external
  scripts, styles, fonts, images or trackers are loaded. The screenshots remain
  the simulated 0.11.9 layout and are captioned as such.
- `site/styles.css` — light and dark palettes from `docs/design-palette.md`,
  responsive layout, local `@font-face` for OpenMono, focus styles, reduced
  motion support. No JavaScript.
- `site/assets/` — copies of `assets/clot-icon-1024.png`, the simulated
  `docs/popover-light.png`/`popover-dark.png` renders, and OpenMono Regular,
  SemiBold and `OFL.txt` (hashes match the source files).
- `site/README.md` — file provenance, local preview command and the actual
  GitHub Pages/`gh-pages` deployment notes.

Checked offline: HTML tags balance with no duplicate IDs, all in-page anchors
resolve, all image/font references exist, no `<script>` tags, no inline
styles, no external resource URLs in HTML/CSS (only outbound `<a href>` links
to the GitHub repository, `SECURITY.md` and the private advisory form), CSS
braces balance, and all text/background pairs used for body, muted text, accent
text and buttons meet WCAG AA contrast (light and dark). The recorded online
check on 26 December 2026 was a single `curl` request to the canonical URL
(HTTP 200); browser console/network and responsive renders on the live site
were not independently re-run after publication.

### 3.2 Accuracy constraints (keep these until they change in the repo)

- State that Clot is in development, that the **source repository and website
  are public**, and that **no stable public binary release has been published**
  (no GitHub release/tag, no DMG, no Homebrew cask).
- State that current builds are **ad-hoc signed local previews**, not
  Developer ID signed or notarized, and that Gatekeeper blocks them on other
  Macs. Ad-hoc DMGs must not be published.
- State that the website is served by GitHub Pages from `gh-pages` with no
  custom domain; the source is linked, but download, Homebrew and donation
  entries remain placeholders.
- Charge control is **experimental**, uses Apple's private PowerUI framework
  through a short-lived unprivileged `ClotLimit`, and is restricted to
  **Mac16,12 on macOS 27.3 (26C62)**. Configuration was verified at 80–95% in
  supervised unplugged trials; only the 80% cutoff has a physical observation;
  100% has only been simulated and can change the saved limit; a saved limit
  can persist after Clot quits; there is no automatic retry.
- **Launch at Login is blocked on ad-hoc builds** (`SMAppService` NotFound) and
  needs a signed build and live verification.
- Do not claim verified live battery-alert delivery, quantitative energy
  profiling, a temperature registry fallback (none is implemented; desk
  research only, conditional on a supervised observation), plugged-in
  charge-limit changes, Intel support, or macOS versions other than the tested
  Mac16,12 on macOS 27.3.
- State that 0.12.0's new UI (Battery Info, CSV export, History inspection,
  menu-bar display picker, onboarding, Settings sections, polish/Reduce Motion)
  is offline-verified only and has not been live-tested or visually verified;
  the latest recorded live session used 0.11.9/119 and History format v1.
- Do not claim a download, Homebrew install, automatic updates or donation link
  until each exists and is tested.

### 3.3 Remaining site owner actions

Done: repository and source/license/security links are live in the site;
GitHub Pages is enabled from the orphan `gh-pages` branch (root, built from
`site/` via `git subtree split`); canonical URL
`https://hazem-samak.github.io/clot/` is live (curl HTTP 200, 26 December 2026)
and set as the repository homepage.

Still open (owner/integration):

- **OWNER:** optional custom domain and registrar choice (none registered; the
  site uses `hazem-samak.github.io/clot/`).
- **OWNER / integration:** after a signed release exists, replace the download
  placeholder in `site/index.html` with the real DMG link + SHA-256, replace
  Homebrew "Not yet published" only after the tap is live and tested, and add
  the donation URL only if the owner supplies one. There is no GitHub release
  or tag today.
- **OWNER:** keep `gh-pages` in sync whenever `site/` changes (refresh the
  orphan branch from `site/` and push; see `site/README.md`), then confirm the
  canonical URL returns HTTP 200.
- **OWNER:** after a deploy, verify in a browser: no third-party resource
  requests, no console errors, Light and Dark appearance, keyboard focus,
  ~360 px / ~768 px / desktop widths, all links and GitHub outbound links
  resolve, and no leftover `TODO`/`OWNER`/placeholder text visible on the page.
- Do not add analytics, third-party fonts, embeds or CDNs unless the owner
  explicitly decides to and the privacy wording is updated.

---

## 4. Downloadable DMG installer

### 4.1 What the script does

`packaging/build-dmg.sh` packages an already-built, already-signed app bundle.
It never builds, modifies, launches or uploads the app. In order it:

1. Validates the app bundle: `.app` directory, not a symlink, valid
   `Contents/Info.plist`, `CFBundleExecutable=Clot`, safe
   `CFBundleIdentifier`, executable `Contents/MacOS/Clot`, and the bundled
   `LICENSE`, `THIRD_PARTY_NOTICES.md`, `Fonts/OFL.txt`.
2. Verifies the signature with `codesign --verify --deep --strict` and records
   whether the app is ad-hoc or Developer ID signed. With `--notarize` it also
   requires `--sign` to start with `Developer ID Application:` and requires the
   app bundle (and `Contents/MacOS/ClotLimit`, if present) to carry a Developer
   ID Application authority, the hardened runtime flag (`(runtime)`) and a
   secure timestamp (`Timestamp=`). Ad-hoc apps or apps signed without
   `--options runtime`/`--timestamp` are refused before any image is built.
3. Refuses symlinked app or output directory, an existing output file that is
   not a disk image or is a disk image that is not a Clot image (it is attached
   read-only without browsing and must contain `Clot.app` and the `Applications`
   symlink), an existing checksum file that is not a Clot checksum, and
   missing/foreign app bundles. If the output directory is inside the
   repository, it prints a warning that artifacts should stay out of commits
   and ad-hoc images must never be published (`/dist/` is now in `.gitignore`).
4. Copies the app with `ditto` into a temporary staging directory with an
   `Applications` symlink and creates the image with:
   `hdiutil create -volname Clot -srcfolder <staging> -ov -format UDZO`.
5. Verifies the image with `hdiutil verify`; optionally signs the DMG
   (`codesign --force --sign <identity> --timestamp`); with `--notarize` runs
   `notarytool submit --wait`, `stapler staple`, `stapler validate` and
   `spctl --assess --type open`. The checksum is computed only after stapling,
   so it matches the final notarized image.
6. Computes SHA-256, writes `Clot-<version>.dmg` and
   `Clot-<version>.dmg.sha256` (`<hash>  Clot-<version>.dmg`) into the output
   directory through temporary files, re-verifies the checksum in place, and
   prints a copy-pasteable
   `verify: (cd '<output>' && shasum -a 256 -c 'Clot-<version>.dmg.sha256')`
   line.
7. Removes the staging directory on exit. The source app bundle is untouched.

Options and defaults are documented in `packaging/README.md`.

### 4.2 Build and test locally now (ad-hoc; no credentials)

```sh
./menubar/build.sh --test
./menubar/build.sh --popover                 # → build/Phase-10/Clot.app (0.12.0, ad-hoc)
packaging/build-dmg.sh --output "$(mktemp -d "${TMPDIR:-/tmp}/clot-dmg.XXXXXX")"
```

Or use the default output directory `dist/` (`/dist/` is now in `.gitignore`;
still keep build artifacts out of commits):

```sh
packaging/build-dmg.sh                       # → dist/Clot-0.12.0.dmg + .sha256
```

Verify the result:

```sh
# BSD shasum -c resolves the bare file name inside the checksum file relative
# to the current directory, so verify from the output directory (or use the
# "verify:" line that build-dmg.sh prints):
(cd dist && shasum -a 256 -c Clot-0.12.0.dmg.sha256)
hdiutil verify dist/Clot-0.12.0.dmg

MNT=$(mktemp -d "${TMPDIR:-/tmp}/clot-mnt.XXXXXX")
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MNT" dist/Clot-0.12.0.dmg
ls -la "$MNT"                                  # Clot.app and Applications -> /Applications
codesign --verify --deep --strict "$MNT/Clot.app"
hdiutil detach "$MNT" && rmdir "$MNT"
```

Do not launch the app from the mounted image as part of packaging checks.

These commands are the current-tree instructions. The 0.12.0 app bundles were
built on 26 December 2026 and `sh -n packaging/build-dmg.sh` passes. A local
ad-hoc 0.12.0 DMG smoke test was built with this script into a temporary
`build/` subdirectory on 26 December 2026 (2,419,518 bytes; checksum verified;
image and checksum deleted; never published — ad-hoc images are not
distributable). **No release DMG exists.** The recorded test below is
historical, from 0.11.9.

**Historical local test record — 25 December 2026, 0.11.9 preview.** Ran with
the existing `build/Phase-10/Clot.app` (**0.11.9**, build 119, ad-hoc; the
bundle was rebuilt from the working tree during the session, so sizes and
hashes differ between runs) into a temporary output directory, before the
0.12.0 version bump:

- `sh -n packaging/build-dmg.sh` passed.
- Latest image built: `Clot-0.11.9.dmg`, **2,354,023 bytes (2.2 MB)**, SHA-256
  `d9d5e92c1ce12921ef96dc1f36974743d14576a38023f678c68b11b8272984a4`;
  the printed `verify:` command reported `OK` (also tested from an output path
  containing spaces and a single quote); `hdiutil verify` passed. (Test
  artifacts were removed. Checksums differ between builds because filesystem
  timestamps are embedded.)
- Read-only mount showed `Clot.app` and `Applications -> /Applications`;
  `codesign --verify --deep --strict` passed on the app inside the image.
- Replacing an existing valid Clot image and checksum in the output directory
  succeeded.
- Negative cases refused with non-zero exit: missing app, symlinked app,
  symlinked output directory, non-image file at the output path, a disk image
  that is not a Clot image (a DMG named `Clot-0.11.9.dmg` without `Clot.app`),
  non-checksum file at the checksum path, non-Clot app bundle
  (`CFBundleExecutable=Other`), `--notarize` without `--sign`, `--notarize`
  with a non-Developer-ID `--sign` value, and `--notarize` against the ad-hoc
  app. Running with the default output directory warned that `dist/` is inside
  the repository; the warning text was later updated now that `/dist/` is in
  `.gitignore`.
- macOS 27.3 prints `hdiutil: WARNING: 'hdiutil create -volname ...' is
  deprecated` in favour of `diskutil image create`; the image is still created
  and verified. The script keeps `hdiutil create` as required for compatibility.
- No DMG or `dist/` was left in the repository.

### 4.3 Why the local DMG is not distributable

The ad-hoc image is useful for testing the packaging path and the drag-install
layout, but it is not a public installer:

- The app is ad-hoc signed with no Team ID and is not notarized. Gatekeeper
  blocks quarantined downloads on other Macs; users would be told to bypass
  Gatekeeper, which is not an acceptable release instruction.
- Launch at Login returns `SMAppService` NotFound on this ad-hoc bundle
  (`docs/phase-13-verification.md`).
- The bundle identifier and display name are still preview identities
  (`local.clot.menubar.preview10`, "Clot Preview").

Do not publish, attach to a release, or send this test image to users.

### 4.4 Public release DMG (after §8)

Once the app is Developer ID signed with hardened runtime and a secure
timestamp, and the notary credentials exist:

```sh
packaging/build-dmg.sh \
  --app build/Phase-10/Clot.app \
  --output dist \
  --sign "Developer ID Application: <Name> (<TEAMID>)" \
  --notarize \
  --keychain-profile clot-notary
```

The output `dist/Clot-<version>.dmg` and `dist/Clot-<version>.dmg.sha256` are
the release assets (the checksum is computed after stapling). Publish both,
plus the matching source tag, in the GitHub release. Re-run
`(cd dist && shasum -a 256 -c Clot-<version>.dmg.sha256)` and
`spctl --assess --type open --context context:primary-signature -v dist/Clot-<version>.dmg`
on the exact files being uploaded.

---

## 5. Homebrew installation

### 5.1 Template

`packaging/clot.rb` is a Homebrew **Cask** template (the right Homebrew form
for a GUI `.app` distributed in a DMG; no formula is needed). It is not in any
tap or in `homebrew/cask`, and `brew install --cask clot` does not work today.

The template contains:

- `version "0.12.0"` — a placeholder for the current in-tree development
  version, not a published release.
- `sha256 "REPLACE_WITH_64_HEX_SHA256_FROM_DMG_CHECKSUM_FILE"`.
- `url`/`homepage`/`verified` now use `Hazem-Samak/clot` (the public source
  repository) and asset name `Clot-#{version}.dmg`; they point at where a
  future release asset would live — there is no GitHub release or DMG there
  yet, and the cask is not in any tap.
- `depends_on arch: :arm64` and `depends_on macos: ">= :ventura"` — current
  builds are arm64-only and target macOS 13.
- `app "Clot.app"` — matches the bundle file name in the DMG. If the public
  bundle is renamed (for example to `Clot Preview.app`), update this and the
  DMG contents together.
- `uninstall quit: "<bundle-id>"` and `zap trash:` entries for
  `~/Library/Application Support/<bundle-id>`, `~/Library/Caches/<bundle-id>`,
  `~/Library/Preferences/<bundle-id>.plist` and
  `~/Library/Saved Application State/<bundle-id>.savedState`.
- `caveats` with the development, experimental charge-control and
  no-telemetry notes.

**Bundle identifier caution.** The stable public bundle identifier has not been
chosen. The ad-hoc builds use `local.clot.menubar.preview10` (Phase 10; its
History lives at `~/Library/Application Support/local.clot.menubar.preview10/history.bin`)
and `local.clot.menubar` (standard). Do not ship the `<bundle-id>` placeholder,
and do not list the preview domain in `zap` unless the public app actually uses
it. `zap` deletes local preferences and History, so it must match the shipped
identifier exactly.

Syntax check performed: `ruby -c packaging/clot.rb` → `Syntax OK`
(Ruby 2.6.10). The template is intentionally not installable and would fail
`brew audit` until the placeholders are replaced.

### 5.2 Publishing steps (OWNER ACTION; after the first signed release)

1. **Decide the tap.** Create a public repository named `homebrew-clot` under
   `Hazem-Samak` (Homebrew tap naming convention; no tap exists today). Add
   `Casks/clot.rb` from the template, plus a short README.
2. **Fill the template from the actual release:**
   - `version` = released `<version>`; URL = the real GitHub release asset (or
     official HTTPS host) and `verified` matching that host.
   - `sha256` = the 64-character hash in `Clot-<version>.dmg.sha256`.
   - `homepage` = the official site (`https://hazem-samak.github.io/clot/`) or
     repository (`https://github.com/Hazem-Samak/clot`); the template currently
     uses the repository.
   - `<bundle-id>` = the stable public bundle identifier actually embedded in
     the signed app (check with
     `plutil -extract CFBundleIdentifier raw -o - /Applications/Clot.app/Contents/Info.plist`).
   - Confirm `app "Clot.app"` matches the DMG and `depends_on arch`/`macos`
     still match the build.
3. **Validate locally in the tap checkout:**

   ```sh
   ruby -c Casks/clot.rb
   brew style Casks/clot.rb
   brew audit --cask --strict --new clot      # --new on first submission; adjust to your tap state
   brew install --cask ./Casks/clot.rb        # or: brew tap <owner>/clot && brew install --cask clot
   ```

   Check that the installed app launches, has the expected version and bundle
   ID, and is accepted by Gatekeeper. Then test uninstall and (on a disposable
   account or after backing up local data, because it deletes preferences and
   History) `brew uninstall --zap --cask clot`.
4. **Commit and push the tap.** Users install with
   `brew tap <owner>/clot && brew install --cask clot`. (If the tap is named
   `homebrew-clot`, the tap shorthand is `<owner>/clot`.)
5. **Optional: submit to `homebrew/cask`.** Only after the app is stable,
   notarized and meets Homebrew's notability and maintenance requirements; the
   token `clot` must be available and the maintainers may decline. Until then
   the tap is the supported route. The site's "Homebrew" card stays "Not yet
   published" until the tap is live and tested.
6. **Every new release:** bump `version`, replace `sha256` (and URL if the asset
   pattern changes), re-run audit, test, and push. Never change the checksum of
   an already-published version in place; publish a new version instead.

No tap was created, no network request was made to Homebrew, and no cask was
installed in this pass.

---

## 6. Optional automatic updates while preserving offline use

**Status: design only. No updater code, network code, dependencies or keys were
added.** Adding any updater changes Clot's security and privacy boundary
(network access, new code and signing keys) and requires an explicit review
under `CONTRIBUTING.md` and `SECURITY.md` before implementation.

### 6.1 Hard requirements

- **Offline-first:** Clot must remain fully functional with no network. A failed
  or skipped update check must never block launch, readings, History, alerts or
  quit, and must not produce repeated errors or nagging.
- **No telemetry, no battery data:** an update request must not include battery
  level, health, cycles, temperature, power state, hardware model, serial,
  History, usage data, identifiers, accounts or credentials. The request should
  be a plain HTTPS `GET` of a static feed with no query string or cookies.
- **Explicit, user-controlled:** either a manual **Check for Updates…** action
  only, or a clearly opt-in preference that starts **off**. No automatic
  background checks by default; no silent download or install.
- **Never requires an account.**
- **Only after Developer ID + notarization:** updates must be signed, verified
  and installed by a properly signed, notarized, hardened-runtime app. Shipping
  an updater on ad-hoc builds would be unsafe and untestable.
- **HTTPS appcast/feed + signature verification:** EdDSA (ed25519) signature
  over the update metadata and/or archive, verified with a public key embedded
  in the app; TLS alone is not sufficient. Reject unsigned, malformed,
  downgraded or redirected-to-unexpected-host updates.
- **No privilege escalation:** no `sudo`, no privileged helper, no admin
  prompt. Installation replaces the app in a user-writable location (normally
  `/Applications`) only after explicit user consent.

### 6.2 Options evaluated

| Option | How it works | Strengths | Costs / risks | Fit for Clot |
| --- | --- | --- | --- | --- |
| **A. No in-app updater** | Users download new DMGs from the site/GitHub Releases or run `brew upgrade --cask clot`; release notes/RSS announce updates. | Zero new network code, zero new dependencies, offline claim stays absolute, smallest attack surface, no signing-key custody beyond the app. | Manual discovery; no in-app notification. | **Recommended for the first public release and until an updater has a full security review.** |
| **B. Sparkle 2** | Embed Sparkle 2 framework + XPC services; `Info.plist` keys `SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks=false`, `SUAutomaticallyUpdate=false`, `SUEnableSystemProfiling=false`; appcast XML with EdDSA `sparkle:edSignature`; optional delta updates. | Mature, widely reviewed, handles EdDSA, secure timestamps via Developer ID signing, code-signature validation, atomic install and rollback; standard appcast tooling. | Adds a framework and XPC services to a non-Xcode Blood build (`menubar/build.sh` stages Blood packages; integration is non-trivial); more code to sign/notarize; Sparkle defaults and user-agent/network behavior must be audited and pinned; its installer launches a helper process; update of nested `ClotLimit` must be covered; larger security-boundary review. | Viable later if the build integration and a privacy review pass. Not now. |
| **C. Custom lightweight check** | A menu item and/or opt-in preference (default off) performs one HTTPS `GET` of a static signed JSON/XML feed, compares versions, shows release notes and opens the download page or downloads the DMG to `~/Downloads` only after the user clicks; verifies the feed's EdDSA signature and the downloaded app's Developer ID signature/notarization before offering installation; never auto-installs. | Small, auditable surface; exact control over requests (no identifiers, no query strings, no telemetry); trivially offline-safe and default-off; no third-party framework. | Clot is written in Blood and currently has no network code; using Blood's TLS/HTTP stack adds new imports and ATS/hardened-runtime review; must implement redirect policy, timeouts, size limits, parsing safety, replay/downgrade protection, signature verification and key rotation carefully; maintenance burden; users expect the polish of Sparkle. | Viable as a **manual, opt-in** check after a dedicated design + security review and only after signing/notarization. |

### 6.3 Recommended architecture (for a future reviewed change)

1. **Short term (first signed release): Option A.** Keep Clot network-free.
   Publish a signed, notarized DMG, its SHA-256, release notes and a source
   tag; let Homebrew and the site carry updates.
2. **Later, if in-app updates are wanted:** prefer **Option C** as a manual
   **Check for Updates…** menu item, with an optional opt-in preference
   (default off) for a check at most once per day. If Sparkle 2 is chosen
   instead, treat its integration as a separate reviewed project with the
   constraints below.
3. **Feed:** static, cacheable HTTPS resource (GitHub Pages / release asset /
   official site), no cookies, no query parameters, no user-specific content.
   Example (Sparkle 2 appcast shape; placeholders only):

   ```xml
   <?xml version="1.0" encoding="utf-8"?>
   <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
     <channel>
       <title>Clot</title>
       <item>
         <title>Clot &lt;version&gt;</title>
         <pubDate>...</pubDate>
         <sparkle:version>120</sparkle:version>
         <sparkle:shortVersionString>0.12.0</sparkle:shortVersionString>
         <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
         <enclosure
           url="https://example.invalid/Clot-&lt;version&gt;.dmg"
           length="0"
           type="application/octet-stream"
           sparkle:edSignature="BASE64_ED25519_SIGNATURE"/>
       </item>
     </channel>
   </rss>
   ```

   A custom feed (Option C) would carry the same fields in JSON plus a detached
   Ed25519 signature; either way the signature is verified **before** trusting
   any URL, version or release notes.
4. **Keys:** an Ed25519 update-signing key pair generated only after the design
   is approved; private key stored in the login Keychain or an offline backup
   for the owner, never in the repository or CI logs; public key embedded in
   the app. Separate key from the Developer ID certificate. Document rotation
   and compromise response.
5. **Signing:** every release app signed with Developer ID Application,
   hardened runtime and a **secure timestamp** (`codesign --timestamp`), then
   notarized and stapled. The updater must verify the downloaded app's code
   signature and notarization before presenting Install.
6. **User experience:** the check is user-triggered or opt-in; shows current
   vs. available version and release notes; **Install** only on explicit
   action; **Skip**/**Later** available; no repeated prompts; clear failure
   message when offline; no auto-download in the background.
7. **Offline behavior:** if there is no network, DNS fails, TLS fails, the
   response is slow or malformed, or the signature is invalid, the check ends
   quietly with a message and the app is unchanged. Nothing is retried in a
   loop. No History or preferences are written by a failed check.

### 6.4 What can and cannot be done before signing

| Can be done now (offline, no network code) | Cannot be done before Developer ID signing/notarization |
| --- | --- |
| Review this design and choose Option A, B or C. | Ship a working in-app updater that installs updates. |
| Define feed schema, privacy rules and threat model; write UI copy. | Generate production update keys or embed a public key in a shipping app. |
| Prepare a static HTTPS location and release-note workflow on paper. | Test update installation end to end (needs a signed/notarized app). |
| Add a manual "Download the latest version" link on the site once releases exist. | Guarantee Gatekeeper acceptance of updated builds. |

### 6.5 Security and privacy review checklist (before any implementation)

- [ ] Data sent: only the static feed URL; no identifiers, no battery or
      hardware data, no telemetry, no cookies, no query string. Document what
      the server can see (IP address, time, standard HTTP user agent).
- [ ] Defaults: no network at launch, no automatic checks unless the user opts
      in; manual check is the primary path.
- [ ] Transport: HTTPS only, certificate validation, strict redirect policy
      (no cross-scheme or unexpected-host redirects), timeouts, response size
      limit, no proxies/credentials.
- [ ] Integrity: Ed25519 signature verified over the exact signed bytes;
      reject unknown keys, downgrade, replay and version mismatch; verify the
      downloaded app's Developer ID signature and notarization ticket before
      installation.
- [ ] Installation: explicit user consent, atomic replace, no `sudo`/helper,
      rollback on failure, quarantine handling, nested `ClotLimit` covered,
      app not modified while running.
- [ ] Offline/failure paths: silent, non-blocking, no retry loops, no error
      spam.
- [ ] Entitlements/hardened runtime/notarization impact reviewed; no
      `disable-library-validation` or other weakening unless separately proven
      necessary.
- [ ] Key custody, rotation and revocation documented.
- [ ] No change to the read-only boundary of the standard monitor; updater code
      lives outside the standard build or behind an explicit opt-in.
- [ ] Privacy wording in `SECURITY.md`, README and site updated and reviewed.

---

## 7. Donations — optional, without restricting features

### 7.1 Policy

- Donations are **optional and never required**. Every feature is available
  without donating: no paid tier, no accounts, no license keys, no feature
  gating, no donation nag in the app, no "donate to unlock", and no gating of
  downloads or updates.
- No payment URL exists today. No live donation link, button target, QR code or
  payment account has been created.
- The app contains no donation or payment code and makes no network requests.
- Clot stays GPL-3.0-only regardless of donations.

### 7.2 Current placeholder

- `site/index.html` has a visible **Donations — Optional. Never required.**
  section with a disabled "Donation link coming soon" element and a note that
  no payment link is live, plus an HTML comment marking the owner TODO.
- `README.md` currently has no donation section. If the owner supplies a
  verified URL, add an optional short section, for example:

  ```md
  ## Support Clot

  Clot is free software under GPL-3.0-only and every feature is available
  without donating. If you find it useful and want to support development,
  optional donations are accepted at: <OWNER-SUPPLIED URL>.
  Donating does not unlock features and is never required.
  ```

### 7.3 Owner actions

- **OWNER:** decide whether to accept donations and supply the verified URL
  (for example a GitHub Sponsors profile, Open Collective, Liberapay or another
  provider). Create the account only if desired; do not put an unverified or
  placeholder URL in the README or site.
- **OWNER / integration:** add the URL to the site's Donations section and
  (optionally) README; remove the "coming soon" placeholder text; keep the
  wording clear that donations are optional and do not change features.
- Do not add payment SDKs, trackers or third-party embeds to the app; if the
  site links to a provider, it is an ordinary link.
- Do not claim tax-deductibility or charitable status unless it is true.
- If donations are never set up, remove the placeholder section before launch
  rather than leaving a dead "coming soon" block indefinitely.

---

## 8. Developer ID signing and notarization (BLOCKED until membership/credentials)

**Status: blocked.** `security find-identity -v -p codesigning` reports 0 valid
identities; no Apple Developer Program membership, Developer ID certificate,
Team ID or notary credentials exist in this workspace. Do not run the commands
in this section until the owner has an approved membership and has installed
the certificate and credentials. No signing or notarization was attempted.

### 8.1 Owner prerequisites

1. **Apple Developer Program membership approved** (paid enrollment; owner
   decision and payment). Nothing here enrolls, pays or sends network requests.
2. **Developer ID Application certificate** issued for the team and installed
   with its private key in the login keychain (via the Apple Developer portal
   or Xcode's Accounts settings). Verify:
   ```sh
   security find-identity -v -p codesigning
   ```
   Expected: at least one `Developer ID Application: <Name> (<TEAMID>)` valid
   identity. Do not use an "Apple Development" or "Mac Developer" certificate
   for distribution.
3. **Notary credentials** stored as a `notarytool` keychain profile named
   `clot-notary` (or another name passed to `--keychain-profile`). Run the
   command interactively and let `notarytool` prompt for the app-specific
   password; do **not** pass `--password` on the command line, where it would
   be visible in process lists and saved in shell history. Either an Apple ID
   with an app-specific password, or an App Store Connect API key:
   ```sh
   # notarytool prompts for the app-specific password without echoing it:
   xcrun notarytool store-credentials "clot-notary" \
     --apple-id "<apple-id>" --team-id "<TEAMID>"

   # or use an App Store Connect API key instead of an Apple ID:
   xcrun notarytool store-credentials "clot-notary" \
     --key "<path>/AuthKey_<KEYID>.p8" --key-id "<KEYID>" --issuer "<ISSUER-UUID>"

   xcrun notarytool history --keychain-profile clot-notary
   ```
   Credentials live in the login keychain only. Never put them in the
   repository, scripts, CI logs or this document.
4. **Decide the public identity before signing** (integration + owner):
   - Final version and build number: the working tree's Phase 10 preview is
     now `0.12.0` / `120`; `menubar/build.sh` (`--popover` branch) sets
     `VERSION=0.12.0 BUILD=120`, `menubar/popover/package.blood` declares
     `version: "0.12.0"`, and `preferences_view.blood` displays
     `Version 0.12.0`. The `--preview` and `--experimental` branches remain
     0.9.1/91 and 0.8.6/86 and the standard `Info.plist` remains 0.4.0/4.
     Decide whether the first signed public release uses 0.12.0/120 or a new
     version/build, and update docs/README/roadmap text if it changes.
   - Final bundle identifier and display name. Today the Phase 10 bundle is
     `local.clot.menubar.preview10` with display name "Clot Preview" (file
     `Clot.app`); the standard bundle is `local.clot.menubar` ("Clot"). A
     public identity should be a stable, owned reverse-DNS identifier. Changing
     the bundle identifier changes the preferences domain and History path, so
     existing preview data will not carry over; document that clearly.
   - Confirm the public build is the Phase 10 feature set (or decide which
     features ship). The ad-hoc Launch at Login blocker should be re-tested on
     the signed build before the feature is advertised as working.

   These are code/configuration changes for a separate reviewed integration
   pass; this runbook does not edit them.

### 8.2 Signing concepts: current ad-hoc vs. public release

| Aspect | Current local builds | Public release |
| --- | --- | --- |
| Identity | `--sign -` (ad-hoc), no Team ID | `Developer ID Application: <Name> (<TEAMID>)` |
| Timestamp | `--timestamp=none` | `--timestamp` (secure Apple timestamp; required for notarization) |
| Hardened runtime | None | `--options runtime` on every executable and the app bundle |
| Entitlements | None | None for a first non-sandboxed release unless a reviewed test proves a need |
| App Sandbox | Not sandboxed | Not required for direct distribution; keep non-sandboxed for the first release (see §8.3) |
| Notarization | None | `notarytool submit --wait`, then staple and validate |
| Gatekeeper | Blocks ad-hoc builds on other Macs | Opens normally after notarization + stapling |

`menubar/build.sh` currently signs the nested `ClotLimit` first (ad-hoc,
identifier `<ID>.limit`) and then the app bundle (ad-hoc, identifier `<ID>`).
For public release, sign the nested executable with the Developer ID identity,
hardened runtime and timestamp first, then sign the outer bundle the same way.
Use `--deep` only for verification, never for signing.

### 8.3 Entitlements and sandbox considerations

- **No entitlements are currently declared.** The app is non-sandboxed and uses
  public IOPowerSources APIs, `AppleSmartBattery` registry reads (System Load
  and fallbacks), `UserNotifications`, `SMAppService`, and the sibling
  `ClotLimit` executable which uses Apple's private PowerUI framework.
- **App Sandbox is not required for Developer ID direct distribution** (it is
  a Mac App Store requirement). Enabling it would require a separate design and
  review: container-relative History storage and migration, launching and
  validating the sibling `ClotLimit`, private PowerUI access, registry reads,
  `SMAppService` and notification behavior would all need verification. Do not
  enable the sandbox as part of the first public release.
- **Start with no entitlements.** Hardened runtime does not by itself require
  entitlements for this feature set. Do not add `com.apple.security.app-sandbox`,
  `com.apple.security.get-task-allow`, `com.apple.security.cs.disable-library-validation`
  or `com.apple.security.cs.allow-jit` unless a specific reviewed failure proves
  a need; document any entitlement that is added.
- **Private framework and hardened runtime:** the charge-limit preview depends
  on Apple's private PowerUI framework through `ClotLimit`. Hardened runtime
  must be tested with the signed build for read and review flows under explicit
  owner approval (and live charging writes only under a separate, fresh
  approval with the recovery checks in `docs/standalone-charge-control.md`).
  If hardened runtime blocks a legitimate read, fix the cause in reviewed code
  rather than weakening protections. Private API use remains a platform risk
  (macOS may change or remove it) regardless of signing.
- **Verify after signing:**
  ```sh
  codesign --verify --deep --strict --verbose=2 "$APP"
  codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|Timestamp|flags'
  codesign -dv --verbose=4 "$APP/Contents/MacOS/ClotLimit" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|Timestamp|flags'
  codesign -d --entitlements - "$APP" 2>&1   # expect "none" or the reviewed list
  ```
  `flags` should include `runtime` (`flags=0x10000(runtime)`), `Authority`
  should start with `Developer ID Application:`, `Timestamp` should be present,
  and `TeamIdentifier` should be the team ID.

### 8.4 Signing the app (after prerequisites; example uses the Phase 10 bundle)

```sh
./menubar/build.sh --test
./menubar/build.sh --popover

APP="build/Phase-10/Clot.app"
BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")
ID="Developer ID Application: <Name> (<TEAMID>)"

# 1. Nested executable first.
codesign --force --sign "$ID" --options runtime --timestamp \
  --identifier "$BUNDLE_ID.limit" "$APP/Contents/MacOS/ClotLimit"

# 2. Outer app bundle (no --deep for signing).
codesign --force --sign "$ID" --options runtime --timestamp \
  --identifier "$BUNDLE_ID" "$APP"

# 3. Verify.
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|Timestamp|flags'
codesign -dv --verbose=4 "$APP/Contents/MacOS/ClotLimit" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|Timestamp|flags'
```

If a reviewed entitlements file is ever required, add
`--entitlements packaging/<name>.entitlements` to the relevant `codesign`
command. None is provided or needed for the initial non-sandboxed release.

If `menubar/build.sh` is later extended to sign with a Developer ID directly,
prefer that over post-signing; until then the commands above re-sign the
freshly built bundle in place. Do not rebuild or modify the bundle after
signing.

### 8.5 Package, notarize, staple and verify

**Recommended path — sign and notarize the DMG** (uses `packaging/build-dmg.sh`;
the app inside must already be Developer ID signed as in §8.4):

```sh
packaging/build-dmg.sh \
  --app "$APP" \
  --output dist \
  --sign "$ID" \
  --notarize \
  --keychain-profile clot-notary
```

This signs the DMG with a secure timestamp, submits it with
`xcrun notarytool submit <dmg> --keychain-profile clot-notary --wait`, runs
`xcrun stapler staple` and `stapler validate`, and assesses it with
`spctl --assess --type open --context context:primary-signature`. The script
then writes `dist/Clot-<version>.dmg` and its `.sha256`.

**Manual equivalent** (if doing the steps by hand):

```sh
packaging/build-dmg.sh --app "$APP" --output dist --sign "$ID"
xcrun notarytool submit "dist/Clot-<version>.dmg" --keychain-profile clot-notary --wait
xcrun stapler staple "dist/Clot-<version>.dmg"
xcrun stapler validate "dist/Clot-<version>.dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "dist/Clot-<version>.dmg"

# Stapling changes the DMG bytes, so the .sha256 written by --sign (without
# --notarize) before stapling is now stale. Regenerate and verify it from the
# output directory:
( cd dist && shasum -a 256 "Clot-<version>.dmg" > "Clot-<version>.dmg.sha256" \
  && shasum -a 256 -c "Clot-<version>.dmg.sha256" )
```

Notes:

- In the manual path above, never publish the checksum written before
  `stapler staple`; it no longer matches the DMG. The recommended
  `--notarize` path computes the checksum only after notarization, stapling
  and Gatekeeper assessment.
- `notarytool submit --wait` can take several minutes and requires network
  access to Apple's service. Record the submission ID and result.
- If notarization fails, inspect the log and fix the cause (usually a missing
  hardened runtime, missing timestamp, unsigned nested code, or an invalid
  bundle):
  ```sh
  xcrun notarytool log "<submission-id>" --keychain-profile clot-notary
  ```
  Rebuild with a new build number if needed, re-sign and resubmit.
- **Alternative: notarize and staple the app as well.** This is optional for
  DMG distribution, but lets the `.app` carry its own ticket if it is later
  copied or moved out of the DMG. Notarize a zipped copy of the signed app,
  staple the app, then package the stapled app:
  ```sh
  ditto -c -k --keepParent "$APP" "dist/Clot-<version>-app.zip"
  xcrun notarytool submit "dist/Clot-<version>-app.zip" --keychain-profile clot-notary --wait
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  rm -f "dist/Clot-<version>-app.zip"   # do not publish this zip unless intended
  ```
  Then build the DMG as above. For the DMG-only workflow, notarizing and
  stapling the DMG is sufficient for DMG distribution; whichever path is used,
  the published `.sha256` must be generated from the final DMG after all
  signing and stapling. The app-only path has not been exercised here (no
  Developer ID identity exists in this workspace).
- **Gatekeeper check on a clean Mac or clean user account (OWNER, later):**
  download the DMG through a browser (so it carries the quarantine attribute),
  open it, drag Clot to Applications, launch it, and confirm no Gatekeeper
  block; optionally run
  `spctl --assess --type execute --verbose=4 /Applications/Clot.app` and
  `xcrun stapler validate dist/Clot-<version>.dmg` (in the DMG-only workflow
  the ticket is stapled to the DMG, not separately to the app). Do not claim
  notarization before this passes on the exact published artifact.
- **Launch at Login on the signed build (OWNER, later, separate approval):**
  with the signed app at a stable path, exercise registration, approval,
  logout/restart startup and removal per `docs/phase-13-verification.md`, then
  remove the login item. Do not leave it registered. Update the roadmap and
  docs with the observed result.
- **Homebrew cask:** after the release exists, copy the SHA-256 from
  `dist/Clot-<version>.dmg.sha256` into `packaging/clot.rb` and publish the tap
  (§5).

### 8.6 Rollback

- **Never replace a published DMG/checksum under the same version and build
  number.** Publish a new version/build with the fix so checksums, notarization
  tickets and Homebrew casks stay consistent.
- **Bad but not security-critical release:** mark the GitHub release as a
  pre-release or add a clear advisory note, update the website download card to
  the fixed release, update the Homebrew tap cask (`version`/`sha256`) or revert
  its commit to the previous good version, and publish a fixed patch release.
  Keep the old tag and source available for GPL compliance.
- **Update feed (if one exists in future):** point the appcast/feed at the fixed
  release, mark the withdrawn build as critical/withdrawn per the chosen
  updater's mechanism, and confirm clients reject the bad version. Never sign a
  feed entry pointing at an unverified artifact.
- **Signing/notarization compromise:** revoke the Developer ID certificate in
  the Apple Developer portal, rotate the notary credentials and any update
  signing keys, publish a security advisory, and ship a newly signed build.
  Notarization itself is a malware scan, not a revocation mechanism; treat
  revoked certificates as urgent.
- **Privacy/security defect:** follow `SECURITY.md`, keep exploit details out
  of public issues, disclose what is known, and state plainly that Clot has no
  telemetry or accounts (so there is no server-side user data to breach).
- **Site/Homebrew mistakes:** revert the site change and tap commit; verify
  links and checksums again.

---

## 9. Release checklist

### 9.1 Pre-release (offline, routine)

- [x] `./menubar/build.sh --test` — **recorded final run, 26 December 2026
      (early morning EET), frozen code, exit 0**, in development and release
      modes: menu/state + presentation **39**, panel **36**, preview **273**
      (40 battery History, 10 flow, 20 System Load, 31 History store v2/v1,
      12 Health, 37 Insights, 25 settings-model, 8 onboarding-model, plus 90
      remaining pre-existing preview tests) and policy **12**. Offline
      notification bridge passed, offline History file bridge passed, offline
      charge-status **38 cases passed**. Preview lint showed only 5 pre-existing
      `large_copy_struct` advices (`CapacityHistory`, `History`, `HistoryData`,
      `LoadHistory`, `RuntimeSession`). The recorded 0.11.9 run (189 preview
      tests) is historical. The root CLI's 23 offline policy tests are separate
      and were not part of the `--test` output.
- [x] `./menubar/build.sh` (default standard) succeeded; `blood check`,
      `check_imports` and `codesign --verify --deep --strict build/Clot.app`
      passed (26 December 2026). Readback: `local.clot.menubar` 0.4.0 / 4,
      arm64, ad-hoc.
- [x] `./menubar/build.sh --popover` succeeded; `blood check`, `check_imports`,
      ad-hoc signing and `codesign --verify --deep --strict
      build/Phase-10/Clot.app` passed (26 December 2026). Readback:
      `local.clot.menubar.preview10` 0.12.0 / 120, arm64. Symbol checks:
      `clotHistoryInspect:`, `clotOnboardingNext:` and `clotBatteryInfo:` are
      present only in the Phase-10 binary; it contains the insights/onboarding
      strings and `clot_history_export_path`/`clot_history_save`, and imports
      `NSTimeZone` and the `localTimeZone`/`secondsFromGMT` Objective-C selector strings (only `NSTimeZone` is an imported symbol).
- [x] `--preview` and `--experimental` also built, passed `blood check` /
      `check_imports` / strict `codesign` verification and read back as
      `local.clot.menubar.preview9` 0.9.1 / 91 and
      `local.clot.menubar.preview86` 0.8.6 / 86 (arm64, ad-hoc), with the new
      Phase-10 selectors absent (26 December 2026).
- [x] `sh -n packaging/build-dmg.sh` passes; `ruby -c packaging/clot.rb` passes;
      `sh -n menubar/build.sh` passes.
- [x] Site check (offline validation in the docs pass): HTML parses with
      balanced tags, no duplicate IDs, in-page anchors resolve, local assets
      exist, no scripts and no external requests in HTML or CSS
      (`site/README.md`). No browser render was performed.
- [x] Version strings bumped in the working tree for the 0.12.0 preview:
      `menubar/build.sh` preview branch (`VERSION=0.12.0 BUILD=120`),
      `menubar/popover/package.blood` (`version: "0.12.0"`),
      `preferences_view.blood` (`Version 0.12.0`), `README.md`,
      `menubar/README.md`, `docs/roadmap.md`, `docs/charging-architecture.md`,
      `site/index.html`, `packaging/clot.rb` (placeholder) and this runbook.
      Bundle ID stays `local.clot.menubar.preview10`; standard/Phase 9/Phase
      8.6 remain 0.4.0/4, 0.9.1/91, 0.8.6/86. *(No Developer ID signing,
      notarization or publication has occurred.)*
- [x] Final build readback confirmed (26 December 2026): `Info.plist` inside
      `build/Phase-10/Clot.app` reports 0.12.0 (120) and
      `local.clot.menubar.preview10`; the other three bundles report
      0.9.1/91 (`preview9`), 0.8.6/86 (`preview86`) and 0.4.0/4
      (`local.clot.menubar`). All are arm64 and ad-hoc signed; none is
      Developer ID signed or notarized. Re-check release notes and docs if code
      or claims change before publication.
- [ ] Public identity decision recorded: stable bundle identifier, display
      name, app file name (`Clot.app`), minimum macOS and architecture support.
- [x] **Reconcile privacy and History wording for 0.12.0 (offline docs pass).**
      History format v2 (capacity records and discharging flag, 656,672-byte
      maximum, v1 decode/upgrade), Battery Info/insights, CSV export to
      `~/Downloads` on explicit click, onboarding (`ClotOnboardingSeen`),
      menu-bar display options (`ClotMenuBarDisplay`) and the version bump were
      written into `site/index.html` (the `RELEASE TODO` comment was removed),
      `site/README.md`, `README.md`, `SECURITY.md`, `CONTRIBUTING.md`,
      `menubar/README.md`, `docs/charging-architecture.md`,
      `docs/phase-13-verification.md` (historical note added),
      `docs/compatibility-security.md`, `packaging/README.md` and this
      runbook. Re-check the wording once more only if code/claims change
      before release.
- [ ] Privacy review: no network access, telemetry, analytics, accounts or
      credential handling added; no persisted data beyond documented
      preferences, History (Phase 10 preview, reconciled with the shipped
      format as above) and macOS notification state; no serial numbers,
      hardware identifiers, usernames, hostnames or personal paths in repo,
      screenshots, docs or site.
- [ ] License/assets review: `LICENSE`, `THIRD_PARTY_NOTICES.md`,
      `menubar/fonts/*` hashes match; `docs/design-dropdown-mock-*.png` are
      excluded from git and archives; screenshots are simulated; site uses only
      cleared assets and fonts with `OFL.txt`.
- [ ] `git status`/`git ls-files` review: no `build/`, `dist/`, `.DS_Store`,
      credentials, certificates, `.env*` or design references (the first/code
      commit `48eebd6` had 186 tracked files with those exclusions; local
      `build/` and `gh-pages` remain ignored/untracked); CI workflow is
      unchanged and green on the release commit (remote CI status not checked
      in this pass).
- [ ] Live checks requiring separate owner approval are scheduled or explicitly
      waived with their limits documented: signed-build Launch at Login,
      live battery alerts, signed-build charge-limit read (writes only with
      fresh approval), clean-Mac Gatekeeper launch, quantitative energy
      profiling if desired, and the 0.12.0 UI checks (Battery Info, CSV export
      dialog, History column inspection, onboarding, menu-bar display picker,
      Settings layout, Reduce Motion/VoiceOver). Record what was not verified.

### 9.2 Build and sign the release (owner; after §8 prerequisites)

- [ ] `security find-identity -v -p codesigning` shows the Developer ID
      Application identity; `xcrun notarytool history --keychain-profile clot-notary` works.
- [ ] Clean checkout at the release commit; run §9.1 tests again.
- [ ] Build the public variant; sign `ClotLimit` then the app with Developer ID,
      `--options runtime`, `--timestamp` (§8.4); verify `Authority`,
      `TeamIdentifier`, `Timestamp`, `flags=runtime`; check entitlements.
- [ ] Optional: notarize and staple the `.app` itself before packaging (§8.5)
      if the app should carry its own ticket when moved out of the DMG;
      otherwise notarizing and stapling the DMG is sufficient.
- [ ] `packaging/build-dmg.sh --app <app> --output dist --sign "$ID" --notarize --keychain-profile clot-notary`.
      (The script refuses `--notarize` unless `--sign` is a Developer ID
      Application identity and the app and `ClotLimit` have hardened runtime
      and a secure timestamp; it computes the checksum after stapling.)
- [ ] `(cd dist && shasum -a 256 -c Clot-<version>.dmg.sha256)`, `hdiutil verify dist/Clot-<version>.dmg`, `xcrun stapler validate dist/Clot-<version>.dmg`, and `spctl --assess --type open --context context:primary-signature -v dist/Clot-<version>.dmg` all pass.
- [ ] Record: version, build, bundle ID, DMG size, SHA-256, notarization
      submission ID/date, signing identity (team), and test results.

### 9.3 Publish (owner; only after explicit approval)

- [ ] Push the release commit and annotated tag `v<version>`; verify the tag
      points at the built commit.
- [ ] Create the GitHub release: `Clot-<version>.dmg`,
      `Clot-<version>.dmg.sha256`, optional source archive, release notes with
      SHA-256, supported hardware/known limitations, the experimental
      charge-control warning, GPL-3.0-only license and a link to the
      corresponding source for that tag.
- [ ] Verify the uploaded assets' checksum matches the local artifact
      (`shasum -a 256` after download).
- [ ] Update `site/index.html`: version, download link + checksum, remove
      "coming soon" for what now exists (repository/security links are already
      live); refresh `gh-pages` from `site/` and verify the canonical URL live
      (curl HTTP 200 and a browser check).
- [ ] Update and publish the Homebrew tap cask (`version`, `sha256`, URLs,
      bundle ID; owner/repo `Hazem-Samak/clot` is already set); run
      `brew audit --cask --strict`, install, launch, uninstall and (carefully)
      zap tests.
- [ ] Update README download/release links (repository and site links are
      already live; add the signed DMG/release link only when it exists).
- [ ] Announce only verified claims; do not claim Launch at Login, live battery
      alerts, energy results, broader hardware support or automatic updates
      unless those are verified and documented.

### 9.4 Post-release

- [ ] On a clean Mac or clean user account: download via browser, verify
      Gatekeeper opens the DMG and app without bypass, drag-install, launch,
      quit, relaunch; check version and bundle ID in the app.
- [ ] Verify the download URL, checksum on the site, Homebrew install and
      `brew upgrade` path, source tag/source link, license/notices links, and
      that the site makes no third-party requests.
- [ ] Confirm GitHub private vulnerability reporting and issue templates work;
      pin a release/security note if needed.
- [ ] Monitor issues for accidental sensitive data and remove/redact it; never
      ask for serial numbers, battery identifiers or raw logs in public.
- [ ] Keep the previous release and source tag available for rollback; update
      the roadmap/checklists with what shipped and what remains.

---

## 10. Current blockers and owner actions

| Blocker / action | Who | Needed for | Notes |
| --- | --- | --- | --- |
| Apple Developer Program membership approved | Owner (paid) | Developer ID certificate, notarization, signed Launch at Login verification | No membership exists here; nothing was enrolled or purchased. |
| Developer ID Application certificate in login keychain | Owner | Signing the app/DMG with hardened runtime + timestamp | `security find-identity -v -p codesigning` → 0 identities today. |
| Notary credentials (`notarytool store-credentials`) | Owner | `--notarize`, stapling, Gatekeeper acceptance | Keep in login keychain only; never in repo/CI logs. |
| Final public version, bundle identifier and display name | Owner + integration | Signing, DMG naming, cask `zap` paths, History/preferences continuity | 0.12.0 / 120 is the current in-tree preview version (not signed, notarized or released as a binary; source repo/site are public); preview ID is `local.clot.menubar.preview10`, display "Clot Preview". The final public version/ID remain undecided. |
| ~~Public GitHub repository, private vulnerability reporting, issue templates~~ | Owner | Public source distribution, security reporting | **Done 26 December 2026:** [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) published (code commit `48eebd6`, docs/verification/publication update `335103c`, 186 tracked files at the first commit); private vulnerability reporting enabled; issue templates under `.github/ISSUE_TEMPLATE/`; homepage set to Pages URL; topics set; no Discussions. Still open: branch/tag protection, optional Discussions/Sponsors, remote CI run status (not checked). |
| ~~Domain, hosting and site deployment~~ | Owner | Official website launch | **Done 26 December 2026:** GitHub Pages from orphan `gh-pages` at [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/) (curl HTTP 200); no custom domain; download/Homebrew/donation placeholders remain until a signed release exists. |
| GitHub release/tag and public binary download | Blocked by signing | Downloadable DMG, cask URL/sha256, release notes | No release or tag exists. Local ad-hoc DMGs were built only for testing (0.11.9 preview; plus a removed 0.12.0 smoke test, 2,419,518 bytes) and must not be published; no release DMG exists. |
| Homebrew tap creation and publication | Owner | `brew install --cask clot` | Template only in the public repo (`Hazem-Samak/clot` URLs, `sha256`/bundle-ID placeholders); `ruby -c` passes; no tap exists. |
| Signed-build Launch at Login verification | Owner (after signing) | Claiming Launch at Login works | Ad-hoc `SMAppService` returns NotFound; unverified. |
| Live battery-alert delivery, quantitative energy profiling, temperature fallback (none is implemented; desk research only, conditional on a supervised observation), plugged-in charge-limit decision | Owner (supervised, separate approvals) | Claiming those Phase 13/17 items | Open in `docs/roadmap.md`; none run here. |
| Optional automatic-update decision and security review | Owner + engineering | In-app updates | Design only; no code/dependencies added; recommended to ship without an in-app updater first. |
| Donation URL (optional) | Owner | Live donation link | None exists; site placeholder only; features are never gated. |
| Legal review of GPL/third-party notices and private-API risk (optional) | Owner | Extra assurance before public launch | Not legal advice; existing license files were not changed. |
| ~~Add `dist/` to `.gitignore` or always build outside the repo~~ | Integration | Avoiding accidental commit of DMG artifacts | **Done:** `/dist/` was added to `.gitignore`; `build/` and `dist/` are excluded from the public repo. `build-dmg.sh` still warns when the output is inside the repository. |
| ~~Reconcile History v2 / insights / onboarding / version wording in site, README, SECURITY and release docs~~ | Integration | Accurate privacy claims and release notes | **Resolved in the offline 0.12.0 docs pass** for the current tree: site, README, SECURITY, CONTRIBUTING, menubar/README, docs/, packaging/README and this runbook now describe 0.12.0/120 and History v2; site `RELEASE TODO` removed (§9.1). Re-check only if code/claims change. |
| Final 0.12.0 offline verification (frozen code) | Integration | Release evidence for 0.12.0 | **Recorded 26 December 2026 (early morning EET):** `--test` exit 0 (39/36/273/12 in dev and release; notification fake, History file bridge, 38 charge-status cases); all four menu-bar variants built ad-hoc with `blood check`/`check_imports`/strict `codesign`; Phase-10 readback 0.12.0/120; new selectors only in Phase-10. A local ad-hoc 0.12.0 DMG smoke test (2,419,518 bytes, 26 December 2026) was built and deleted; not published. |
| Live UI and persistence verification for 0.12.0: Battery Info/CSV export dialog, v2 persistence and v1→v2 upgrade, History inspection, menu-bar display picker, onboarding, Settings layout/Reduce Motion/VoiceOver, plus confirm the built bundle's live UI matches the offline checks | Owner + integration (fresh approval required for live checks) | Claiming the new UI works in a running app | Not done; needs supervised approval. The 25 December live session covers 0.11.9/119 and History v1 only. No v2→v1-downgrade fixture and no v2 codec benchmark exists; the only benchmark is v1. |

### What was done and verified (offline only)

**Final 0.12.0 offline verification — recorded 26 December 2026 (early morning EET), frozen code, synthetic/offline only (no live UI, hardware, network, signing or publication).**

- `./menubar/build.sh --test` **exit 0**: menu/state + presentation **39**, panel **36**, preview **273**, policy **12**, in development and release. Offline notification bridge passed; offline History file bridge passed; offline charge-status **38 cases passed**. Preview lint showed only 5 pre-existing `large_copy_struct` advices (`CapacityHistory`, `History`, `HistoryData`, `LoadHistory`, `RuntimeSession`).
- `./menubar/build.sh --popover`, `--preview`, `--experimental` and the default standard build all succeeded; `blood check`, `check_imports`, ad-hoc signing and `codesign --verify --deep --strict` passed for all four.
- Built bundles (arm64): `build/Phase-10/Clot.app` = `local.clot.menubar.preview10` **0.12.0 / 120**; `build/Phase-9/Clot.app` = `local.clot.menubar.preview9` 0.9.1 / 91; `build/Phase-8.6/Clot.app` = `local.clot.menubar.preview86` 0.8.6 / 86; `build/Clot.app` = `local.clot.menubar` 0.4.0 / 4.
- Symbol/import check: `clotHistoryInspect:`, `clotOnboardingNext:` and `clotBatteryInfo:` present only in the Phase-10 binary, absent from standard/Phase 9/Phase 8.6. The Phase-10 binary contains the insights/onboarding strings and `clot_history_export_path`/`clot_history_save`, and imports `NSTimeZone` and the `localTimeZone`/`secondsFromGMT` Objective-C selector strings (only `NSTimeZone` is an imported symbol); standard, Phase 9 and Phase 8.6 are unaffected.
- `sh -n menubar/build.sh`, `sh -n packaging/build-dmg.sh` and `ruby -c packaging/clot.rb` passed; docs link/anchor validation (1000+ relative links across 22 Markdown files), Markdown fence balance and site HTML checks passed. A local **ad-hoc 0.12.0 DMG smoke test** was built with `packaging/build-dmg.sh` on 26 December 2026 (2,419,518 bytes, checksum verified, temporary `build/` output removed; the revised in-repo warning printed; not published), no Developer ID signing or notarization was attempted, and no live UI/v2 persistence/upgrade test was run. Still missing: a v2→v1-downgrade fixture, a v2 codec benchmark (the only benchmark is v1), and live verification of the 0.12.0 UI.

*The subsection below records the earlier Phase 18 preparation pass with the 0.11.9 preview.*

- Created `packaging/build-dmg.sh` (POSIX `sh`, `set -eu`, executable),
  `packaging/clot.rb`, `packaging/README.md`, `site/index.html`,
  `site/styles.css`, `site/README.md`, `site/assets/*` and this runbook.
- `sh -n packaging/build-dmg.sh` passed. `packaging/build-dmg.sh` built a
  2,354,023-byte (2.2 MB) `Clot-0.11.9.dmg` from the existing
  `build/Phase-10/Clot.app` (0.11.9, build 119, ad-hoc) into a temporary
  directory, SHA-256
  `d9d5e92c1ce12921ef96dc1f36974743d14576a38023f678c68b11b8272984a4`;
  the printed `verify:` command and `hdiutil verify` passed, the read-only
  mount contained `Clot.app` and `Applications -> /Applications`, and the app
  inside passed `codesign --verify --deep --strict`. Replacing an existing
  valid Clot image worked. Negative input tests were refused, including a
  Clot-named disk image that was not a Clot image and `--notarize` without a
  Developer ID `--sign` identity or against the ad-hoc app. The test image and
  temporary directories were removed; no DMG was left in the repository.
  Sizes and hashes vary between runs because the app bundle was rebuilt from
  the working tree and DMG filesystem timestamps are embedded.
- `ruby -c packaging/clot.rb` → `Syntax OK`.
- Site HTML parsed with balanced tags, no duplicate IDs, resolving anchors and
  local assets, no scripts, no external URLs; CSS references exist and braces
  balance; text/background contrast checked for both palettes; Playwright
  renders at 390, 768 and 1280 px in light and dark showed no horizontal
  overflow.
- License and font integrity verified against `menubar/fonts/README.md` and
  the app bundle.
- Review fixes applied: Battery detail and Appearance & type cards are tagged
  Phase 10 preview with standard-build scope stated; hero and privacy wording
  distinguishes standard vs. previews; checksum verification commands run
  from the output directory (and the script prints a copy-pasteable one);
  the manual notarization path regenerates the checksum after stapling;
  notary credentials are entered via prompt; cask `desc` has no "macOS";
  issue-template markdown fixed; site skip link target, alt text and status
  spans cleaned up; `build-dmg.sh` warns on in-repo output, verifies existing
  Clot images and requires hardened runtime + timestamp + Developer ID for
  `--notarize`; History v2/insights/version reconciliation is tracked as a
  release checklist item.
- No existing files were modified; no network requests, publication,
  registration, signing, notarization, payment, or live hardware/SMC/charging/
  login tests were performed.
