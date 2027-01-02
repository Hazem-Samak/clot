# Local packaging

## Build requirements

Build on Apple silicon with macOS 15+ and Command Line Tools. Both editions
target macOS 14.4 or later.
The [wrapper](build-local.sh) uses Blood 0.0.28. [toolchain.conf](toolchain.conf)
pins the official arm64 archive by version and SHA-256. If needed it verifies a temporary
download before extraction and removes the temporary toolchain afterward.
Use `--offline` to require an installed compiler; `--doctor` checks setup
without downloading. Staged builds use a disposable compiler cache unless you
set `BLOOD_CACHE_DIR` explicitly. Stop on checksum, architecture or signature failures.

```sh
./packaging/build-local.sh --doctor
./packaging/build-local.sh                    # Clot Basic: build/ClotBasic.app
./packaging/build-local.sh --basic            # explicit Clot Basic
./packaging/build-local.sh --pro              # Clot Pro: build/ClotPro.app
./packaging/build-local.sh --ci --offline     # full suite and both bundles
```

Omitting the edition builds Clot Basic. Clot Basic has no privileged helper;
Clot Pro bundles the opt-in `ClotProHelper` daemon. The retired Clot Monitor
and Clot Preview build options are rejected.

### Updating Blood

Review the release notes, compiler host requirement and app deployment floor.
Set `BLOOD_VERSION` and `BLOOD_SHA` in `packaging/toolchain.conf` using the
official macOS arm64 archive digest. Run `python3 packaging/sync-toolchain.py --write`
to update manifests and guidance. Refresh the third-party notices from the
verified archive. Run the same command without `--write` to check for drift.

Verify the [merge tree](../docs/testing.md#release) before shipping.

### Bundle verification

Both editions use canonical output names and bundle identifiers:

- `ClotBasic.app` carries `local.clot.menubar.basic`.
- `ClotPro.app` carries `local.clot.menubar.pro`.

The wrapper checks bundle IDs, versions, minimum OS, arm64 executables,
ad-hoc signatures, resources and helper placement. It verifies that neither
edition contains the retired `ClotLimit` or `ClotRegistration` siblings, that
Clot Basic contains no `ClotProHelper` or LaunchDaemon plist, and that Clot
Pro contains a valid `ClotProHelper` and canonical launchd plist. It leaves
installation and launch to the user. In a Git checkout, inspect the build
with:

```sh
plutil -extract ClotSourceRevision raw -o - build/ClotBasic.app/Contents/Info.plist
```

`-dirty` means tracked changes were present. A source archive without Git
metadata reports `archive`. The identifier aids debugging; verify the tree
separately before merging.

## Verification and distribution

See [testing](../docs/testing.md) for local checks. `test-build-local.sh`
uses synthetic tools and bundles to exercise the wrapper. The manual
macOS workflow covers packaging and offline builds. Site validation runs
on PRs to main and main pushes.

Clot distributes [reviewed source](../docs/release.md). `build-dmg.sh` and
`test-dmg.sh` package and verify edition-specific drag-to-Install disk images
for `ClotBasic.app` and `ClotPro.app`; legacy Monitor and Preview bundles are
rejected. `clot-basic.rb` and `clot-pro.rb` remain dormant Homebrew cask
templates and are not published.
