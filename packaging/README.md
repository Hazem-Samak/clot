# Clot packaging

Release packaging for Phase 18 (public release). Everything here is prepared
offline and tested only against local ad-hoc builds. Nothing in this directory
publishes, signs with a real identity, notarizes or uploads anything. The only
network access in this directory is the optional pinned Blood toolchain
download in `build-local.sh` (build tooling only; see below).

**Current status (26 December 2026):** Clot is in development. The public
source repository is [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot)
and the website is published with GitHub Pages at
[hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/). The current Phase 10 preview is **0.12.1 (121)**. The earlier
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

**The actual release plan is source-only:** publish reviewed source (already
public) and let people build locally for free with
`./packaging/build-local.sh [--popover]` using macOS arm64 and Apple Command
Line Tools. No Apple Developer Program membership, Apple account, Developer ID
certificate, notarization or paid service is required. No ad-hoc/unsigned app,
DMG or Homebrew package is published, and no Gatekeeper or security setting is
bypassed. The DMG and Homebrew material in this directory is **parked**,
conditional engineering for a possible future signed binary release only; it
is not required for or part of the current plan.

The full release runbook — repository preparation, GPL and third-party
compliance, website deployment, DMG details, Homebrew publishing, update
design, donations, Developer ID signing and notarization, checklists and
blockers — is [`docs/release.md`](../docs/release.md). The published site
source and deployment notes are in [`site/`](../site/README.md).

## Prerequisites

- macOS arm64 with Apple Command Line Tools (`hdiutil`, `ditto`, `shasum`,
  `codesign`, `plutil`, `xcrun`). For the local build script, Blood 0.0.22 is
  reused if already installed exactly; otherwise the script downloads the
  official pinned release into a disposable temporary directory (see below).
- Ruby is only needed to syntax-check the parked cask template (`ruby -c`);
  Homebrew is only needed if the parked tap is ever published or tested.
- A built app bundle. The free reviewed-source path builds and verifies one:

  ```sh
  ./packaging/build-local.sh             # standard read-only → build/Clot.app
  ./packaging/build-local.sh --popover   # Phase 10 preview → build/Phase-10/Clot.app
  ```

  You can still call `./menubar/build.sh [--popover]` directly if Blood 0.0.22
  is already on your `PATH`.
- Developer ID signing and notarization are **not part of the current release
  plan**. The parked binary notes in `docs/release.md` §8 additionally need an
  approved paid Apple Developer Program membership, a **Developer ID
  Application** certificate in the login keychain, and a `notarytool`
  keychain profile (owner-only). None of these exist in this workspace and none
  are required to build or use Clot locally.

## Local reviewed-source build (free; no Apple account)

```sh
./packaging/build-local.sh --doctor [--popover] [--offline]
./packaging/build-local.sh [--popover] [--offline]
./packaging/build-local.sh --ci [--offline]
```

Use `--doctor` alone for the standard setup check, or add `--popover`
to check the preview tools too. It checks the platform, macOS version,
Command Line Tools and compiler availability offline. If the compiler
is missing or incompatible, the check explains the verified download
needed at build time. With `--offline`, that condition blocks the build.
A failed check exits nonzero. The check does not build, sign, install
or open Clot. It cannot establish hardware support or verify a download.
See the [setup guide](../docs/getting-started.md) for troubleshooting.

`packaging/build-local.sh` is the simple reviewed-source command. The default
builds the **standard read-only app** (`build/Clot.app`); the Phase 10 preview
is an explicit opt-in with `--popover` (`build/Phase-10/Clot.app`). It does
not install, launch, register at login or publish anything.

- **Platform:** macOS on Apple silicon (arm64) with Apple Command Line Tools
  (`xcode-select -p` and `xcrun --find clang` must work). Current Clot builds
  are arm64-only and target macOS 13 or later.
- **Toolchain reuse and network:** if an exact `blood 0.0.22` is already on
  `PATH`, the script keeps its absolute location across directory changes
  and makes **no network request**. Otherwise it
  downloads the official Blood 0.0.22 arm64 archive from
  `https://github.com/anomalyco/blood/releases/download/v0.0.22/blood-0.0.22-macos-arm64.tar.gz`
  into a fresh temporary directory, verifies SHA-256
  `c25990eff1787df0a1be04a66173f5f46c32d0c9c90766ec3b28a70d6f17d5c4` with
  `shasum -a 256 -c`, and refuses to extract or use the archive unless the
  digest succeeds. The download ignores user curl configuration, requires
  HTTPS even on redirects and allows two retries. The connection timeout is
  15 seconds, with 300 seconds per transfer and a 300-second window for
  starting retries. The temporary directory is removed on exit, including
  failure or interruption. `--offline` forbids any download and fails with a
  clear error unless an exact Blood 0.0.22 is already installed.
- **Network boundary:** that optional toolchain download is the only network
  access in this path and is confined to build tooling. The Clot app, CLI,
  standard monitor and previews contain no network code, telemetry, analytics,
  accounts or credential handling; building does not contact Apple or any
  account service.
- **Build and verification:** the script invokes `menubar/build.sh` (which
  runs `blood check`, the package import checks, ad-hoc signing and strict
  codesign verification). It then independently verifies the resulting local
  bundle: non-symlink bundle and `Info.plist`, executable `Clot`, expected
  bundle identifier/version/build (`local.clot.menubar` 0.4.0/4 for standard;
  `local.clot.menubar.preview10` 0.12.1/121 for `--popover`), arm64-only
  architecture, an exact signing identifier matching the bundle ID,
  `codesign --verify --deep --strict`, an ad-hoc signature (no
  Developer ID authority), and bundled resources compared byte-for-byte with
  `cmp` against the source: `LICENSE`, `THIRD_PARTY_NOTICES.md`,
  `Fonts/OFL.txt`, `Fonts/OpenMono-Regular.ttf` and
  `Fonts/OpenMono-SemiBold.ttf`. Standard must not contain
  `Contents/MacOS/ClotLimit`; `--popover` and the CI preview/experimental
  variants must contain an executable arm64 `ClotLimit` with strict
  verification, an ad-hoc signature, no Developer ID authority and identifier
  `<bundle-id>.limit`. The `--popover` Phase 10 preview must also contain an
  executable arm64 `Contents/MacOS/ClotRegistration` with the same strict
  verification, an ad-hoc signature, no Developer ID authority and identifier
  `<bundle-id>.registration`; standard, Phase 9 preview and Phase 8.6
  experimental bundles must not contain `ClotRegistration`.
- **Deployment target:** the final `Info.plist` must declare macOS 13.0.
  The script uses `otool -l` to verify that `Clot`, any `ClotLimit` and any
  `ClotRegistration` executable each have one macOS `LC_BUILD_VERSION` with
  `minos 13.0`.
  A newer SDK is fine. These checks catch mismatched build settings.
  Running on older macOS releases still needs separate validation.
- **Finder icon:** the standard read-only app and `--popover` preview copy
  `assets/Clot.icns` unchanged into `Contents/Resources/Clot.icns` and set
  `CFBundleIconFile=Clot.icns`, so Finder shows the Clot icon. The verification
  step checks the copy with `cmp`. The older Phase 9 and Phase 8.6 previews are
  unchanged (no bundled `Clot.icns` or `CFBundleIconFile`), and the menu-bar
  template icons (`ClotDrop`, `ClotBolt`, `ClotIdle`) remain popover-only.
- **CI mode:** `--ci` is for the local tree verifier and the optional hosted
  macOS workflow. It bootstraps the toolchain once and then runs the offline
  suite (`./menubar/build.sh --test`) plus all four local builds (standard,
  Phase 10 popover, Phase 9 preview and Phase 8.6 experimental) and verifies
  each bundle. It still makes no release, upload or publish step. Add
  `--offline` to require an already installed Blood 0.0.22. See
  [GitHub Actions CI](#github-actions-ci-macosyml) for the workflows and
  [Verify a reviewed tree locally](#verify-a-reviewed-tree-locally) for the
  full local check.
- **Local-only result:** bundles are ad-hoc signed for this Mac only, not
  Developer ID signed or notarized, and not distributable. Do not upload them
  or tell others to bypass Gatekeeper; a downloaded copy may be blocked. The
  source-only release plan publishes no binaries.
- **Login at startup (manual alternative):** the in-app **Launch at Login**
  switch uses `SMAppService` and is unavailable on ad-hoc builds. As an
  alternative, you can copy a locally built app to a stable location such as
  `/Applications` (or `~/Applications`) yourself and add it manually under
  **System Settings → General → Login Items & Extensions** (Login Items on
  macOS 13). This is a manual user choice: no account, registration, helper or
  script edits your login items, and rebuilding/replacing an ad-hoc bundle may
  require re-adding it. The build script never installs, copies or registers
  the app.
- **Offline script checks:** `./packaging/test-build-local.sh` runs small
  offline tests with temporary tool and bundle fixtures: argument validation,
  `--offline` refusal without Blood, rejection of a different Blood version,
  download limits, SHA-256 failure before extraction, temporary-directory
  cleanup, relative paths with spaces, and rejection of incorrect signing
  identifiers, signatures, extra architectures and mismatched deployment
  targets. It makes no network request, builds or launches no app, and
  touches no user files.
  The local verifier and manual macOS workflow run it before
  `build-local.sh --ci`.

### Verify a reviewed tree locally

Review the changes first: the verifier extracts the requested tree and runs
project scripts with your local permissions. Never run it on unreviewed or
untrusted code.

```sh
./packaging/verify-local.sh "$(git rev-parse HEAD)"
```

The single argument must be a full 40-character lowercase hex commit or tree
object ID present in this repository (for example a reviewed merge tree from
`git merge-tree --write-tree` or a merge commit). Short names, refs and invalid
IDs are rejected. The script resolves the full tree SHA, exports
`BLOOD_OFFLINE=1`, `BLOOD_TOOLCHAIN_AUTO=0` and
`BLOOD_NO_VERDICT_CACHE=1`, then uses a disposable temporary directory
(removed on exit) and a clean `git archive` of that tree, so the tests run on
committed files and leave existing builds alone. Any archive, extraction
or test failure fails the run.

From the extracted tree it runs, in order:
`./docs/fixtures/test-idle-wakeups.sh`,
`sh ./docs/fixtures/test-charge-registration.sh`,
`python3 site/check.py`,
`./packaging/test-build-local.sh`,
`./packaging/build-local.sh --ci --offline`,
`sh menubar/popover/fixtures/layout/test.sh dev`, and
`sh menubar/popover/fixtures/layout/test.sh release`.
It needs macOS arm64 with Command Line Tools and Blood 0.0.22 already on
`PATH` (the offline build never downloads a toolchain). Only after all checks
pass does it print `Verified local macOS tree <full-tree-sha>`.

## GitHub Actions CI (`macos.yml`)

`.github/workflows/macos.yml` is manual-only (`workflow_dispatch`): it does
not run on pushes or pull requests. It keeps the optional hosted Apple silicon
`offline` job, which checks synthetic idle wakeups and charge registrations,
runs `./packaging/test-build-local.sh`, then runs
`./packaging/build-local.sh --ci` for the offline suite, four local builds and
bundle verification.

`.github/workflows/site.yml` (`Site`) runs automatically for pull requests
targeting `main` and pushes to `main`, and manually with
`workflow_dispatch`. Its single `site` job, **Validate site (Python stdlib)**,
runs `python3 site/check.py` on `ubuntu-24.04`. Feature-branch pushes alone do
not run. Both workflows keep top-level `permissions: contents: read`,
`persist-credentials: false` on checkout, no secrets and no write, release,
upload or deployment step. `actions/checkout` is pinned to full commit SHA
`3d3c42e5aac5ba805825da76410c181273ba90b1` (`v7.0.1`, `node24`). Neither
job deploys or launches the app.

Concurrency groups PRs by workflow and ref, so newer commits cancel obsolete
runs of the same PR (`cancel-in-progress` is true only for `pull_request`
events). Site pushes and manual Site runs use a unique group per `run_id`
(GitHub can replace pending runs within a shared group even with
`cancel-in-progress: false`) so newer pushes do not cancel earlier checks.
The site check covers only the website; review and verify the full macOS tree
locally with [`packaging/verify-local.sh`](#verify-a-reviewed-tree-locally)
before merging and again on the merged commit. See the [merge checks](../CONTRIBUTING.md#merge-checks).

The manual macOS workflow requests a standard Apple silicon runner: `macos-26`
for the first attempt and `macos-15` when `github.run_attempt` exceeds one.
Both images can face the same capacity limits. If GitHub reports that
`offline` could not acquire a hosted runner and no steps ran, use
**Re-run failed jobs** or dispatch the workflow again. Verify the requested
label in the jobs API (`labels`) and the image that actually ran under
**Set up job → Runner Image**. A retry may reuse the original label.

## `build-dmg.sh` (parked optional binary path; not the current release plan)

This script is retained for reference only. Clot's actual release plan is
source-only (see above): no ad-hoc/unsigned DMG is published and no Apple
Developer Program membership is required or planned. The local ad-hoc test
image described below is for local packaging checks only; it must not be
distributed. A public signed/notarized DMG would only be considered after a
separate explicit owner decision to enroll and ship binaries.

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
| `--notarize` | off | Submit the DMG with `notarytool --wait`, staple, validate and run a Gatekeeper assessment. Requires `--sign "Developer ID Application: …"`, an app (and nested `ClotLimit` and `ClotRegistration`, if present) signed with a Developer ID Application identity, hardened runtime and a secure timestamp, plus notary credentials. |
| `--keychain-profile N` | `clot-notary` | `notarytool` keychain profile used with `--notarize`. |

What it does:

1. Validates the app bundle (name, Info.plist, executable, bundled license and
   notice files) and verifies its signature with
   `codesign --verify --deep --strict`. Ad-hoc and Developer ID signatures are
   both accepted for local images; the signing authority is printed in the
   summary.
2. Refuses symlinked or foreign inputs and outputs:
   - `--output` that resolves to the input app bundle or any directory inside
     it, including through symlinked parents, `..`, or case-insensitive
     aliases (compared by device/inode before anything is created; a rejected
     new output directory is not created).
   - An existing output file that is not a disk image, or an existing disk
     image that is not a clean Clot image. It is attached read-only without
     browsing and must contain exactly `Clot.app` (a non-symlink bundle with
     `Contents/Info.plist` naming executable `Clot` and an executable
     `Contents/MacOS/Clot`) and `Applications -> /Applications`, with no
     other entries (so images with unexpected/user files or a wrong
     `Applications` target are refused).
   - An existing checksum file unless it is the exact single-line record
     `<64 lowercase hex>  Clot-<version>.dmg` for this output and matches the
     existing DMG. Multi-line/extra records, wrong filenames or spacing, and
     mismatched checksums are refused without modifying either file.
   - A missing/foreign app bundle or symlinked app/output/checksum.
   `--notarize` additionally requires `--sign` to name a Developer ID
   Application identity and requires the app and `ClotLimit` and
   `ClotRegistration` (if present) to carry a Developer ID Application
   authority, the hardened runtime flag (`(runtime)`) and a secure timestamp.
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
and an app (and nested `ClotLimit` and `ClotRegistration`, if present) signed
with a Developer ID Application authority, hardened runtime and a secure
timestamp. The script
refuses `--notarize` otherwise. With `--notarize`, the checksum is computed and
written only after notarization, stapling and Gatekeeper assessment, so the
published `.sha256` matches the stapled DMG. In a manual workflow where
`--sign` is used without `--notarize`, the checksum written before stapling is
stale after `stapler staple`; regenerate it from the output directory (see
`docs/release.md`, section 8.5).

## `test-dmg.sh` — optional offline DMG regression tests

`./packaging/test-dmg.sh` tests `build-dmg.sh` entirely in an isolated
temporary directory. It creates a tiny ad-hoc fixture app (using `/usr/bin/true`
as the executable, not Clot itself), builds temporary disk images, and removes
everything on exit. It never signs with a real identity, launches the app,
installs anything, deploys, probes hardware or touches project outputs or user
files. It is **optional and not run in CI by default** because it mounts
temporary disk images with `hdiutil attach`/`detach`; run it manually on a Mac
with Command Line Tools:

```sh
./packaging/test-dmg.sh
```

It covers the updated safeguards: refusing `--output` equal to or inside the
input app bundle (including symlinked parents, `..`, and case-insensitive
aliases) without changing the app; valid initial builds and replacement;
replacing an existing valid Clot DMG/checksum while preserving unrelated files
in the output directory; refusing multi-record, wrong-filename, extra-line,
wrong-spacing and mismatched checksum files without altering the existing DMG
or checksum; and refusing existing images containing extra user files, a wrong
`Applications` target or a non-Clot `Clot.app`, as well as non-image files at
the output path. The test prints a TAP-style `ok`/summary count and exits
non-zero on failure.

## `clot.rb` — Homebrew Cask template (parked; not the current release plan)

`clot.rb` is a **parked template only** for a possible future signed binary
release; it is not part of the source-only release plan. It is not in any tap
or in `homebrew/cask`,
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
| `build-local.sh` reviewed-source local build | **Current release path (free, no Apple account):** builds standard (`build/Clot.app`, with Finder icon `Clot.icns`) or `--popover` Phase 10 (`build/Phase-10/Clot.app`, icon plus popover menu-bar templates) with `menubar/build.sh`, reuses exact Blood 0.0.22 or downloads the official pinned toolchain with SHA-256 verification into a cleaned temporary directory, supports `--offline`, verifies the local ad-hoc arm64 bundle (including `ClotLimit` presence/absence, popover-only `ClotRegistration`, `cmp` of notices/fonts/icon) and never installs/launches/publishes. CI runs `test-build-local.sh` and `--ci` for the offline suite and all four local builds. |
| `build-dmg.sh` local ad-hoc DMG | Parked optional packaging check, not the release plan. Tested locally with the 0.11.9 preview and a removed ad-hoc 0.12.0 smoke test (2,419,518 bytes, 26 December 2026). Refuses output inside the input app, existing DMGs with unexpected files/wrong layout, and wrong/multi-line checksum files. No release DMG exists; ad-hoc images are not distributable or published. |
| `test-dmg.sh` DMG regression tests | Optional manual offline tests in isolated temp directories; requires mounting temporary disk images with `hdiutil`, so not run in CI by default. |
| `test-build-local.sh` local-build offline checks | Run in CI before `build-local.sh --ci`; fake shims, no network, no app build or launch. |
| `build-dmg.sh --sign / --notarize` | Parked conditional code, implemented but untested; would require a separate owner decision, paid Apple Developer Program membership, Developer ID certificate and notary credentials. Not required or planned for the source-only release. |
| `clot.rb` cask template | Parked template; `ruby -c` passes; owner/repo set to `Hazem-Samak/clot`; `version`/`sha256`/bundle-ID remain placeholders. Not in any tap and not part of the current plan. |
| Homebrew tap / `brew install --cask clot` | Parked; not published and not part of the source-only release plan. |
| `site/` website | Published at [hazem-samak.github.io/clot](https://hazem-samak.github.io/clot/) from the `gh-pages` branch (Pages HTTP 200 at 26 December 2026 check). CI runs the local stdlib validator `python3 site/check.py` on `ubuntu-24.04` without deploying. Current `site/index.html` source presents the source-only **Build from source** path with `./packaging/build-local.sh` / `--popover`, has no binary/Homebrew download card, and states no donations are collected; owner should refresh `gh-pages` if the published copy still shows older placeholders. |
| Public repository | Published at [Hazem-Samak/clot](https://github.com/Hazem-Samak/clot) (`main`; code commit `fca9fbf`; docs/verification/publication commit `2dbd002`; subsequent docs/site/packaging commits leave app code and tests unchanged), with issue templates and private vulnerability reporting. |
| Domain, custom hosting | Not set up; the site uses GitHub Pages under `hazem-samak.github.io`. No custom domain. |
| Developer ID signing, notarization, stapling | Parked, not part of the source-only release plan; would require a separate owner decision and paid membership/credentials. |
| Launch at Login on a signed build | Not applicable to the source-only plan. Built-in `SMAppService` Launch at Login returns NotFound on ad-hoc builds; manual login via System Settings with a locally built app in a stable location is documented above (no registration, no account). |
| In-app automatic updates | Design only in `docs/release.md`; no network code or dependencies added. |
| Donation link | None; the current site states **No donations are collected.** Owner may optionally supply a verified URL later. |
