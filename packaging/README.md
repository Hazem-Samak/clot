# Local packaging

## Build requirements

Build on Apple silicon with macOS 15+ and Command Line Tools. Both apps and
the Preview helpers target macOS 14.4 or later.
The [wrapper](build-local.sh) uses Blood 0.0.28. [toolchain.conf](toolchain.conf)
pins the official arm64 archive by version and SHA-256. If needed it verifies a temporary
download before extraction and removes the temporary toolchain afterward.
Use `--offline` to require the installed compiler; `--doctor` checks setup
without downloading. Staged builds use a disposable compiler cache unless you
set `BLOOD_CACHE_DIR` explicitly. Stop on checksum, architecture or signature failures.

```sh
./packaging/build-local.sh --doctor
./packaging/build-local.sh                    # Monitor: build/Clot.app
./packaging/build-local.sh --popover          # Preview: build/Phase-10/Clot.app
./packaging/build-local.sh --ci --offline     # full suite and both bundles
```

### Updating Blood

Review the release notes, compiler host requirement and app deployment floor.
Set `BLOOD_VERSION` and `BLOOD_SHA` in `packaging/toolchain.conf` using the
official macOS arm64 archive digest. Run `python3 packaging/sync-toolchain.py --write`
to update manifests and guidance. Refresh the third-party notices from the
verified archive. Run the same command without `--write` to check for drift.

Blood initializes missing standard streams with `/dev/null`. For Monitor,
registration and restricted fixtures, [the import check](../menubar/stdio-imports.sh)
checks staged sources and the compiler's arm64 call sites before excluding
runtime imports. Review any code generation changes against the new runtime.
Verify the [merge tree](../docs/testing.md#release) before shipping.

### Bundle verification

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
