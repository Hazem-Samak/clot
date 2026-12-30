# Local packaging

## Build requirements

Use an Apple silicon Mac with macOS 13 or later and Command Line Tools.
The [wrapper](build-local.sh) uses Blood 0.0.22. Its `BLOOD_URL` and
`BLOOD_SHA` pin the official arm64 archive. If needed it verifies a temporary
download before extraction and removes the temporary toolchain afterward.
Use `--offline` to require the installed compiler; `--doctor` checks setup
without downloading. Stop on checksum, architecture or signature failures.

```sh
./packaging/build-local.sh --doctor
./packaging/build-local.sh                    # Monitor: build/Clot.app
./packaging/build-local.sh --popover          # Preview: build/Phase-10/Clot.app
./packaging/build-local.sh --ci --offline     # full suite and both bundles
```

The preview keeps its historical output directory and bundle ID so updates
retain settings and History. The old `--experimental` and `--preview` app
targets have retired. Use `--popover` for Clot Preview.

The wrapper checks bundle IDs, versions, minimum OS, arm64 executables,
ad-hoc signatures, resources and helper placement. It leaves installation
and launch to the user. In a Git checkout, inspect the build with:

```sh
plutil -extract ClotSourceRevision raw -o - build/Phase-10/Clot.app/Contents/Info.plist
```

`-dirty` means tracked changes were present. A source archive without Git
metadata reports `archive`. The identifier aids debugging; verify the tree
separately before merging.

## Verification and distribution

See [testing](../docs/testing.md) for local checks. `test-build-local.sh`
uses synthetic tools and bundles to exercise the wrapper. The manual
macOS workflow covers packaging and offline builds. Site validation runs
on PRs to main and main pushes.

Clot distributes [reviewed source](../docs/release.md). `build-dmg.sh`,
`test-dmg.sh` and `clot.rb` are dormant references. DMG tests can mount
images; they are outside routine checks.
