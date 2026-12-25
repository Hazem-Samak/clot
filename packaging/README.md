# Clot packaging

Release packaging for Phase 18 (public release). Everything here is prepared
offline and tested only against the local ad-hoc preview build. Nothing in this
directory publishes, signs with a real identity, notarizes or uploads anything.

**Current status (26 December 2026):** Clot is in development. The public
source repository is [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot)
(code commit `48eebd6`; docs/verification/publication commit `335103c`; subsequent docs/site/packaging commits leave app code and tests unchanged) and the website is published with GitHub Pages at
[hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/). The frozen
Phase 10 preview **0.12.0** (build 120, `local.clot.menubar.preview10`) was
built ad-hoc at `build/Phase-10/Clot.app` on 26 December 2026 and its offline
suite passed. There is **no GitHub release or tag, no signed/notarized DMG, no
public binary download, no Developer ID signature, no notarization and no
published Homebrew tap**. 0.12.0 is built locally only; it is not a released
binary. An ad-hoc DMG is for local testing only and must not be published. The
latest recorded local DMG test with the 0.11.9 preview is below (historical).
A local ad-hoc 0.12.0 DMG smoke test was also built with `build-dmg.sh` on
26 December 2026 into a temporary `build/` subdirectory (2,419,518 bytes,
checksum verified) and deleted; it was never published. **No release DMG
exists.**

The full release runbook — repository preparation, GPL and third-party
compliance, website deployment, DMG details, Homebrew publishing, update
design, donations, Developer ID signing and notarization, checklists and
blockers — is [`docs/release.md`](../docs/release.md). The published site
source and deployment notes are in [`site/`](../site/README.md).

## Prerequisites

- macOS with Apple Command Line Tools (`hdiutil`, `ditto`, `shasum`, `codesign`,
  `plutil`, `xcrun`).
- Ruby is only needed to syntax-check the cask template (`ruby -c`); Homebrew is
  only needed later to publish or test the tap.
- A built app bundle. For the current local preview:

  ```sh
  ./menubar/build.sh --popover   # → build/Phase-10/Clot.app (ad-hoc, local)
  ```

- Developer ID signing and notarization additionally need an approved Apple
  Developer Program membership, a **Developer ID Application** certificate in
  the login keychain, and a `notarytool` keychain profile (owner-only; see
  `docs/release.md`). None of these exist in this workspace.

## `build-dmg.sh`

Packages an already-built, already-signed `Clot.app` into a drag-to-Install disk
image. It never builds, modifies, launches or uploads the app; it stages a copy
in a temporary directory that is removed on exit.

```sh
packaging/build-dmg.sh [--app PATH/Clot.app] [--output DIR] [--version VERSION]
                       [--sign "Developer ID Application: NAME (TEAMID)"]
                       [--notarize [--keychain-profile NAME]]
```

| Option | Default | Meaning |
| --- | --- | --- |
| `--app PATH` | `build/Phase-10/Clot.app` | App bundle to package. Must be a non-symlink Clot bundle (`CFBundleExecutable=Clot`) with a valid signature and `LICENSE`, `THIRD_PARTY_NOTICES.md`, `Fonts/OFL.txt` inside `Contents/Resources`. |
| `--output DIR` | `dist/` | Output directory. Its parent must already exist; the directory is created if missing. |
| `--version VERSION` | app's `CFBundleShortVersionString` | Version label for `Clot-<version>.dmg`. Allowed characters: letters, digits, `. _ + -`. |
| `--sign IDENTITY` | none | Sign the finished DMG with `codesign --timestamp`. Does not re-sign the app. |
| `--notarize` | off | Submit the DMG with `notarytool --wait`, staple, validate and run a Gatekeeper assessment. Requires `--sign "Developer ID Application: …"`, an app (and nested `ClotLimit`, if present) signed with a Developer ID Application identity, hardened runtime and a secure timestamp, plus notary credentials. |
| `--keychain-profile N` | `clot-notary` | `notarytool` keychain profile used with `--notarize`. |

What it does:

1. Validates the app bundle (name, Info.plist, executable, bundled license and
   notice files) and verifies its signature with
   `codesign --verify --deep --strict`. Ad-hoc and Developer ID signatures are
   both accepted for local images; the signing authority is printed in the
   summary.
2. Refuses symlinked or foreign inputs and outputs: symlinked app or output
   directory, an existing output file that is not a disk image or is a disk
   image that is not a Clot image (it is attached read-only without browsing
   and must contain `Clot.app` and the `Applications` symlink), an existing
   checksum file that is not a Clot checksum, or a missing/foreign app.
   `--notarize` additionally requires `--sign` to name a Developer ID
   Application identity and requires the app and `ClotLimit` (if present) to
   carry a Developer ID Application authority, the hardened runtime flag
   (`(runtime)`) and a secure timestamp.
3. Copies the app with `ditto` into a temporary staging directory next to an
   `Applications` symlink, then runs
   `hdiutil create -volname Clot -srcfolder <staging> -ov -format UDZO` into the
   temporary directory.
4. Verifies the image with `hdiutil verify`. With `--sign` it signs the DMG; with
   `--notarize` it submits, staples, validates and assesses the DMG.
5. Computes SHA-256, copies the DMG and `Clot-<version>.dmg.sha256`
   (`<hash>  Clot-<version>.dmg`) into the output directory through temporary
   files, and re-checks the checksum in place. It prints a copy-pasteable
   `verify: (cd '<output>' && shasum -a 256 -c 'Clot-<version>.dmg.sha256')`
   line. If the output directory is inside the repository, it warns that
   artifacts should stay out of commits (`dist/` is git-ignored; ad-hoc images
   must never be published).

### Local test image (no credentials)

```sh
./packaging/build-dmg.sh --output "$(mktemp -d "${TMPDIR:-/tmp}/clot-dmg.XXXXXX")"
```

This produces `Clot-0.12.0.dmg` plus its `.sha256` from the ad-hoc
`build/Phase-10/Clot.app`. It prints a warning that the image is for local
testing only: the app is ad-hoc signed, the image is not notarized, and
Gatekeeper blocks it on other Macs. Do not distribute it.

To verify, run the `verify:` line the script prints (BSD `shasum -c` resolves
the bare file name in the checksum file relative to the current directory), or:

```sh
(cd "$OUT" && shasum -a 256 -c Clot-0.12.0.dmg.sha256)
```

**Current 0.12.0 smoke test — 26 December 2026.** `sh -n packaging/build-dmg.sh`
passes. Running `./packaging/build-dmg.sh --output "$PWD/build/dmg-smoke"` on
the built 0.12.0 bundle printed the updated in-repo warning (`dist/` is
git-ignored; never publish ad-hoc images), built a 2,419,518-byte ad-hoc
`Clot-0.12.0.dmg` with its `.sha256`, verified the checksum ("OK") and the app
inside (`0.12.0, build 120, local.clot.menubar.preview10, ad-hoc`), and printed
the local-test-only warning. The temporary output directory was removed; no
DMG was published or left in the repository. The only change to the script
since the 0.11.9 record was the warning text (it no longer says `dist/` is not
git-ignored).

**Historical local test record — 25 December 2026, 0.11.9 preview.** The test
run below was made with the existing **0.11.9** preview (build 119), the last
release-stamped bundle before the 0.12.0 version bump. The app bundle was
rebuilt from the working tree during that session, so sizes and hashes vary
between runs:

- `sh -n packaging/build-dmg.sh` passes.
- Build produced a 2.2 MB UDZO image (latest run: 2,354,023 bytes, SHA-256
  `d9d5e92c1ce12921ef96dc1f36974743d14576a38023f678c68b11b8272984a4`),
  `hdiutil verify` passed, and the printed `verify:` command reported `OK`
  (including from an output path containing spaces and a single quote).
- Mounting the image read-only showed `Clot.app` and `Applications →
  /Applications`; `codesign --verify --deep --strict` passed on the app inside.
- Replacing an existing valid Clot image in the output directory succeeded.
- Negative checks: missing app, symlinked app, symlinked output directory,
  non-image file at the output path, a disk image that is not a Clot image,
  non-checksum file at the checksum path, non-Clot app bundle, and `--notarize`
  without a Developer ID `--sign` identity or against the ad-hoc app were all
  refused.
- No DMG was left in the repository. (Test artifacts were written to a
  temporary directory and removed.)

Notes:

- macOS 27.3 prints a `hdiutil: WARNING` that `hdiutil create -volname ...` is
  deprecated in favour of `diskutil image create`; the command still works. The
  script intentionally keeps the `hdiutil create` form for compatibility with
  older macOS versions. Revisit if Apple removes it.
- DMG bytes are not reproducible across runs (filesystem timestamps are
  embedded), so always publish the checksum computed from the final artifact.
- The script does not build or sign the app. For a public release the app must
  first be signed with a Developer ID Application certificate, hardened runtime
  and a secure timestamp (see `docs/release.md`).

### Future signed and notarized build (owner only; blocked today)

```sh
# After Developer ID signing of the app and notarytool profile setup:
packaging/build-dmg.sh \
  --app build/Phase-10/Clot.app \
  --output dist \
  --sign "Developer ID Application: <Name> (<TEAMID>)" \
  --notarize \
  --keychain-profile clot-notary
```

This path has **not** been exercised here: no Developer ID identity or notary
credentials exist in this workspace. It requires network access to Apple's
notary service, a `--sign` value beginning with `Developer ID Application:`,
and an app (and nested `ClotLimit`, if present) signed with a Developer ID
Application authority, hardened runtime and a secure timestamp. The script
refuses `--notarize` otherwise. With `--notarize`, the checksum is computed and
written only after notarization, stapling and Gatekeeper assessment, so the
published `.sha256` matches the stapled DMG. In a manual workflow where
`--sign` is used without `--notarize`, the checksum written before stapling is
stale after `stapler staple`; regenerate it from the output directory (see
`docs/release.md`, section 8.5).

## `clot.rb` — Homebrew Cask template

`clot.rb` is a **template only**. It is not in any tap or in `homebrew/cask`,
and `brew install --cask clot` does not work today. The owner/repository
placeholders have been set to `Hazem-Samak/clot` (the public source repository),
so the `url` now points at where a future `Clot-<version>.dmg` release asset
would live; there is no GitHub release or DMG there yet, so the URL does not
resolve to a downloadable release.

- Token: `clot`. Installs `Clot.app` from `Clot-<version>.dmg`; requires arm64
  and macOS 13 (Ventura) or later, matching current builds and the deployment
  target.
- Still placeholders before publishing: `version` (0.12.0 was built locally in
  the working tree, but there is no release DMG yet) and `sha256`; every
  `<bundle-id>` in `uninstall quit:` and `zap trash:`. Confirm the
  `Hazem-Samak/clot` URL/homepage/`verified` values once a signed release
  exists.
- The stable public bundle identifier is not decided yet. The ad-hoc previews
  use `local.clot.menubar.preview10` (Phase 10) and `local.clot.menubar`
  (standard); `zap` paths must match whichever identifier the signed public
  build uses, or they will not remove its data. The comment in the file notes
  where the Phase 10 History path lives.
- Syntax check: `ruby -c packaging/clot.rb` → `Syntax OK` (Ruby 2.6.10).
- Publishing steps (create a `homebrew-clot` tap, fill values, audit, test,
  optionally submit to `homebrew/cask`) are in `docs/release.md`, section 5.
  Owner-only; requires the signed, notarized DMG to exist first.

## What is ready vs. owner-only

| Item | State |
| --- | --- |
| `build-dmg.sh` local ad-hoc DMG | Ready; tested locally with the 0.11.9 preview and a removed ad-hoc 0.12.0 smoke test (2,419,518 bytes, 26 December 2026). No release DMG exists; ad-hoc images are not distributable. |
| `build-dmg.sh --sign / --notarize` | Implemented, untested; blocked on Developer ID certificate and notary credentials. |
| `clot.rb` cask template | Ready as a template; `ruby -c` passes; owner/repo set to `Hazem-Samak/clot`; `version`/`sha256`/bundle-ID remain placeholders until a signed release exists. Not in any tap. |
| Homebrew tap / `brew install --cask clot` | Not published; owner action after the first signed release. |
| `site/` website | Published at [hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/) from the `gh-pages` branch (Pages HTTP 200 at 26 December 2026 check); download, Homebrew and donation placeholders remain. |
| Public repository | Published at [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) (`main`; code commit `48eebd6`; docs/verification/publication commit `335103c`; subsequent docs/site/packaging commits leave app code and tests unchanged), with issue templates and private vulnerability reporting. |
| Domain, custom hosting | Not set up; the site uses GitHub Pages under `hazem-samak.github.io`. No custom domain. |
| Developer ID signing, notarization, stapling | Blocked on Apple Developer Program approval and credentials. |
| Launch at Login on a signed build | Blocked until a signed build exists; unverified (ad-hoc `SMAppService` returns NotFound). |
| In-app automatic updates | Design only in `docs/release.md`; no network code or dependencies added. |
| Donation link | None; placeholder only, owner supplies URL. |
