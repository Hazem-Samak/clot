# Clot website

Static, self-contained website for Clot. It is a plain `index.html` +
`styles.css` site with no JavaScript, no analytics, no cookies, no external
fonts and no external resources (fonts and images are local files). Outbound
links are plain anchors to the public GitHub repository, its `SECURITY.md` and
the private security advisory form. Download, Homebrew and donation items remain
deliberately marked as not yet available.

**Status (26 December 2026):** **published** with GitHub Pages at the
canonical URL [https://hazem-samak.github.io/clot/](https://hazem-samak.github.io/clot/),
served from the orphan `gh-pages` branch (site root built from `site/` via
`git subtree split`). A read-only `curl` check on 26 December 2026 returned
HTTP 200. Clot is still in development: the source repository is public at
[https://github.com/Hazem-Samak/clot](https://github.com/Hazem-Samak/clot)
(frozen 0.12.0 code commit `fca9fbf`; docs/verification/publication commit `2dbd002`;
subsequent docs/site/packaging commits leave app code and tests unchanged), but there is no
GitHub release/tag, signed DMG, Homebrew cask or notarized binary yet.

## Files

| Path | Purpose |
| --- | --- |
| `index.html` | Single-page site: features, preview boundary, hardware and limitations, privacy, download placeholders, optional donation placeholder, license. |
| `styles.css` | Light and dark themes derived from `docs/design-palette.md`, responsive layout, local `@font-face` rules. |
| `assets/clot-icon.png` | Copy of `assets/clot-icon-1024.png` (Clot application artwork, GPL-3.0-only). |
| `assets/popover-light.png`, `assets/popover-dark.png` | Copies of the simulated Phase 10 preview screenshots in `docs/` (0.11.9 layout; the 0.12.0 screens are not pictured); captioned as simulated in the page. |
| `assets/fonts/OpenMono-Regular.ttf`, `OpenMono-SemiBold.ttf`, `OFL.txt` | Unmodified OpenMono v1.002 fonts with the SIL Open Font License 1.1. SHA-256 hashes match `menubar/fonts/README.md`. |

No local design-reference images (`docs/design-dropdown-mock-*.png`) and no
other repository screenshots are used. The obsolete `docs/history-*.png`,
`docs/power-*.png` (footer claimed History clears on quit) and the pre-0.12.0
Settings screenshots are not used here; the history and power image files
were removed from `docs/` on 26 December 2026.

## Preview locally

From the repository root:

```sh
python3 -m http.server 8000 --directory site
# open http://localhost:8000/ in a browser
```

Opening `site/index.html` directly as a `file://` URL also renders the page,
but some browsers restrict local `@font-face` loading under `file://`; the text
then falls back to the system monospace stack. Use the local HTTP server above
for an exact font check. Toggle macOS Appearance between Light and Dark to
check both palettes; the popover image switches via `<picture>` and
`prefers-color-scheme`.

## Deployment (current setup) and remaining owner actions

**Current hosting.** GitHub Pages serves the site from the orphan `gh-pages`
branch at the repository root, built from `site/` with `git subtree split`
(push the split commit to `gh-pages`; Pages is configured for that branch).
Canonical URL: `https://hazem-samak.github.io/clot/` (also set as the GitHub
repository homepage). There is no custom domain. Page loads as static files
with no build step or server-side code. Do not deploy from a fork or a modified
copy under the Clot name.

To publish later `site/` changes: update `site/`, validate locally, then
refresh `gh-pages` from `site/` (for example, `git subtree split --prefix=site
-b gh-pages-tmp` followed by a fast-forward push of that commit to `gh-pages`)
and confirm the Pages URL returns HTTP 200 with the expected content. Keep the
site source and `gh-pages` in sync.

1. **Repository and security links are live.** `index.html` links the public
   repository `https://github.com/Hazem-Samak/clot` (nav, source card, footer
   and security panel), its policy at
   `https://github.com/Hazem-Samak/clot/blob/main/SECURITY.md`, and private
   vulnerability reporting at
   `https://github.com/Hazem-Samak/clot/security/advisories/new`. The site
   does not link the `.github/ISSUE_TEMPLATE/` files directly; GitHub surfaces
   those on the repository's new-issue page. License and notices remain in the
   repository (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `SECURITY.md`,
   `docs/release.md`).
2. **Remaining placeholders in `index.html`:**
   - Replace the "DMG coming soon" block with the actual signed, notarized and
     stapled `Clot-<version>.dmg` link and its published SHA-256 **only after
     the release exists**. There is no GitHub release or tag today. Prefer a
     relative link to the file on the same host or a link to the GitHub release
     asset.
   - Replace "Not yet published" for Homebrew only after the tap is live and
     the cask has been tested. The cask template is in the repository only.
   - Add the verified donation URL only when the maintainer supplies one. Keep
     donations optional, outside the download path, and never gate features.
   - Update the version/build strings when a new release or preview ships. Do
     not claim a stable release, notarization, broader hardware support or
     unverified features before they are true.
   - Update the "Tested and targeted" and "What has been verified — and what
     has not" text if the release verification record changes.
3. **Check claims against the release.** The page deliberately says: Phase 10
   preview 0.12.0 (build 120, built locally and offline-verified; no released
   binary), ad-hoc local previews only, charge-limit control restricted to
   Mac16,12 on macOS 27.3 (26C62), physical cutoff observed only at 80%, 100%
   simulated only, Launch at Login blocked on ad-hoc builds, no stable public
   binary release. Keep those caveats until the corresponding work is done and
   documented.
   - **History/privacy wording and publication state were reconciled.** The
     page describes History format v2 (battery level/flags, System Load,
     aggregate design/full-charge capacity per five-minute bucket), CSV export
     on click to `~/Downloads`, Battery Info, onboarding and menu-bar display
     options; the recorded final offline verification (26 December 2026) is
     noted; the source repository is linked as public while download/Homebrew/
     donation remain placeholders. The screenshots are still the simulated
     0.11.9 layout and the caption says so. **Before or after any further
     change, re-check every count, claim and privacy item against the actual
     built tree**; the 0.12.0 UI has not been live-tested or visually verified.
4. **No analytics decision.** The site has none and should stay that way unless
   the maintainer explicitly chooses otherwise and updates the privacy wording.
   Do not add third-party fonts, embeds, trackers or CDNs. Outbound `<a>` links
   to GitHub are allowed; external scripts, stylesheets, fonts, images or
   trackers are not.
5. **Verify after deploy:** page loads with no console errors and no requests
   to third-party origins for page resources; Light and Dark modes both pass
   contrast checks; keyboard focus is visible; the layout holds at ~360 px,
   ~768 px and desktop widths; every link resolves; no placeholder token such
   as `TODO` or `OWNER` remains in rendered text (the donation placeholder is
   intentional). The offline validation script checks HTML structure, IDs,
   local assets, scripts, external resource URLs and in-page anchors; outbound
   anchor URLs (GitHub repo/security/issues) are expected and should return
   HTTP 200 when checked.

## Maintenance notes

- Keep the palette in sync with `docs/design-palette.md` if it changes.
- If OpenMono is updated, replace the font files and `OFL.txt` together and
  update the hashes in `menubar/fonts/README.md` and this directory.
- If a screenshot is refreshed, copy the new simulated render from `docs/` and
  re-check the alt text and caption.
- The page must not link to `docs/design-dropdown-mock-*.png`; those design
  references are excluded from distribution pending separate clearance.
