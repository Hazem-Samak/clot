# Clot website draft

Static, self-contained draft of the official Clot website for Phase 18. It is a
plain `index.html` + `styles.css` site with no JavaScript, no analytics, no
cookies, no external fonts and no external requests. All links are in-page
anchors; download, Homebrew and donation items are deliberately marked as not
yet available rather than pointing at dead URLs.

**Status:** draft only — not deployed. Clot is still in development and no
stable public release has been published.

## Files

| Path | Purpose |
| --- | --- |
| `index.html` | Single-page site: features, preview boundary, hardware and limitations, privacy, download placeholders, optional donation placeholder, license. |
| `styles.css` | Light and dark themes derived from `docs/design-palette.md`, responsive layout, local `@font-face` rules. |
| `assets/clot-icon.png` | Copy of `assets/clot-icon-1024.png` (Clot application artwork, GPL-3.0-only). |
| `assets/popover-light.png`, `assets/popover-dark.png` | Copies of the simulated Phase 10 preview screenshots in `docs/` (0.11.9 layout; the 0.12.0 screens are not pictured); captioned as simulated in the page. |
| `assets/fonts/OpenMono-Regular.ttf`, `OpenMono-SemiBold.ttf`, `OFL.txt` | Unmodified OpenMono v1.002 fonts with the SIL Open Font License 1.1. SHA-256 hashes match `menubar/fonts/README.md`. |

No local design-reference images (`docs/design-dropdown-mock-*.png`) and no
other repository screenshots are used. In particular, `docs/history-light.png`
and `docs/history-dark.png` are older pre-0.11.8 renders whose caption says
History clears on quit, so they are not used here.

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

## Before deploying (owner actions)

1. **Decide the canonical URL and hosting.** GitHub Pages can serve this
   directory directly (for example, publish the contents of `site/` to a
   `gh-pages` branch or configure Pages to deploy from a workflow). Any static
   host works because there is no build step or server-side code. Do not deploy
   from a fork or a modified copy under the Clot name.
2. **Replace the placeholders in `index.html`:**
   - Add the real source repository URL once the repository is public and link
     the download/source/license/security references (`LICENSE`,
     `THIRD_PARTY_NOTICES.md`, `SECURITY.md`, `docs/release.md`).
   - Replace the "DMG coming soon" block with the actual signed, notarized and
     stapled `Clot-<version>.dmg` link and its published SHA-256 **only after
     the release exists**. Prefer a relative link to the file on the same host
     or a link to the GitHub release asset.
   - Replace "Not yet published" for Homebrew only after the tap is live and
     the cask has been tested.
   - Add the verified donation URL only when the maintainer supplies one. Keep
     donations optional, outside the download path, and never gate features.
   - Update the version/build strings when a new release or preview ships. Do
     not claim a stable release, notarization, broader hardware support or
     unverified features before they are true.
   - Update the "Tested and targeted" and "What has been verified — and what
     has not" text if the release verification record changes.
3. **Check claims against the release.** The page deliberately says: Phase 10
   preview 0.12.0 (build 120) in the working tree, ad-hoc local previews only,
   charge-limit control restricted to Mac16,12 on macOS 27.3 (26C62), physical
   cutoff observed only at 80%, 100% simulated only, Launch at Login blocked on
   ad-hoc builds, no stable public release. Keep those caveats until the
   corresponding work is done and documented.
   - **History/privacy wording was reconciled for 0.12.0 (offline pass).** The
     page now describes History format v2 (battery level/flags, System Load,
     aggregate design/full-charge capacity per five-minute bucket), CSV export
     on click to `~/Downloads`, Battery Info, onboarding and menu-bar display
     options; the `RELEASE TODO` comment in `index.html` was removed and the
     counts updated (273 preview tests). The screenshots are still the
     simulated 0.11.9 layout and the caption says so. **Before publishing or
     after any further code change, re-check every count, claim and privacy
     item against the actual shipped build**; the 0.12.0 UI has not been
     live-tested or visually verified.
4. **Add a privacy-friendly analytics decision or none.** The draft has none
   and should stay that way unless the maintainer explicitly chooses otherwise
   and updates the privacy wording. Do not add third-party fonts, embeds,
   trackers or CDNs.
5. **Verify after deploy:** page loads with no console errors and no requests
   to third-party origins; Light and Dark modes both pass contrast checks;
   keyboard focus is visible; the layout holds at ~360 px, ~768 px and desktop
   widths; every link resolves; no placeholder token such as `TODO` or `OWNER`
   remains in rendered text.

## Maintenance notes

- Keep the palette in sync with `docs/design-palette.md` if it changes.
- If OpenMono is updated, replace the font files and `OFL.txt` together and
  update the hashes in `menubar/fonts/README.md` and this directory.
- If a screenshot is refreshed, copy the new simulated render from `docs/` and
  re-check the alt text and caption.
- The page must not link to `docs/design-dropdown-mock-*.png`; those design
  references are excluded from distribution pending separate clearance.
