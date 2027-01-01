# Contributing to Clot

Build locally on Apple silicon running macOS 15+ with Command Line Tools and Blood 0.0.28.
See [setup](docs/getting-started.md) and the [source map](docs/architecture.md).
The app targets macOS 14.4 or later. Keep dependencies minimal.

## Development and verification

Use the [testing guide](docs/testing.md) to choose a quick check, the full
offline suite or release verification. Work with synthetic data. A scoped
offline change can proceed through implementation and tests without a live
trial. Keep the root live test and SMC templates disabled.

- Preserve the CLI's three lines and the public, read-only boundary.
  Basic/Pro features and native imports belong in their isolated targets, and
  `ClotBasic.app` must stay free of helper, SMC and root symbols.
- Cover malformed, missing, contradictory and stale readings. Report unknown
  state explicitly. A stopped charge alone cannot identify its cause.
- Keep AppKit callbacks on the main thread. Check lifetime, teardown, late
  callbacks and wake recovery when changing scheduling or native bridges.
- Preserve user files on failed restore or conflicting saves. Treat interrupted
  limit reviews independently of History. See [security](SECURITY.md).
- Update the relevant guide when behavior changes. Put test results and
  limitations in the PR. Keep device identifiers, private paths, unsanitized
  logs and real History out of examples and screenshots.
- Preserve GPL-3.0-only licensing and [OpenMono's OFL and provenance](menubar/fonts/README.md).
  Flag new network access, credentials, permissions or persistence for review.

## Merge checks

Work on a branch and submit a PR against `main`. Describe the user impact,
affected targets and evidence. Review the complete diff, including workflows
and test scripts. Run only trusted code on a personal Mac.

For a release check, verify the proposed tree locally and require **Validate
site (Python stdlib)** on the PR revision. Recheck the base and head before
merging. If either changed, review the new diff and verify again. After the
merge, confirm both parents, tree identity and Site success on the main push.
[Verification details](docs/testing.md#release) cover reuse and recovery.

Merging does not authorize installation, live testing or deployment.
