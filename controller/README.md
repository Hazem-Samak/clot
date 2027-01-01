# Charging controller and diagnostics

The standalone `preview/` controller and automatic Sailing sources remain
offline controller references; neither Clot Basic nor Clot Pro stages them.
The active editions own their persisted recovery marker in `menubar/pro/`.
See [charging architecture](../docs/architecture.md#charging) and
[verification](../docs/testing.md#physical-tests).

## ClotInspect — optional administrator diagnostic

Neither Clot Basic nor Clot Pro bundles or launches this command.
It has **one read operation**: `--inspect`. There is no daemon, setuid
binary, installer, IPC listener, write flag or arbitrary path input.
The administrator must start it explicitly; it cannot authorize itself.
It requires both real and effective UID 0 and checks Mac16,12, arm64
and build 26C62 before consulting the preference store.

Build from reviewed sources as an ordinary user in this directory:

```sh
mkdir -p ../build
BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 blood build --release -o ../build/ClotInspect
```

Keep the binary and its directory under trusted control. Do not run a
compiler, build script or unreviewed executable as root. Never install this
as setuid or grant a passwordless exception. No privileged execution is
needed to use the menu app or run the tests.

A single `CFPreferencesCopyMultiple` requests `MCLFeatureState` and
`mclLimitValue` in `com.apple.smartcharging.topoffprotection`, for
the process's current user and any host. The scope and feature flag
are based on [third-party observations](../docs/archive/research/advanced-charging-research.md#2-configurable-charge-limits-below-80).
This is a private schema. The diagnostic accepts only integer state 1
and an integer target of 1–100. It does not synchronize or modify the
store. The snapshot may be cached. Even a fresh matching preference
cannot establish registration, controller ownership or a physical cutoff.
Exit codes: 0 decoded, 2 invocation refused, 3 unsupported host,
4 missing, disabled, overridden or unrecognized data. The system alarm
bounds a stalled inspection. Any abnormal exit means unknown.

On 29 December 2026, a one-shot administrator run on the supported host
returned 85%. PowerUI and a separate registration check agreed. This was
a read-only test of one enabled limit. Other values, overrides and writes
remain unverified on hardware. No service was installed.

`recovery.blood` is a separate **offline** record format and decision
model. Nothing persists a record or uses a verdict to authorize a change.
A checksum detects corruption; the caller must separately establish storage
trust and fresh ownership evidence. Missing proof, expiry or external edits
cannot trigger a retry or restoration. There is no recovery daemon.

`sh fixtures/test.sh` replaces the store call at build time, checks the
imports and exercises real CoreFoundation values against an in-memory
fixture. It never opens the live store. The complete offline test command
is `./menubar/build.sh --test` from the repository root.

### Recovery storage fixture

`record_store.blood.in` is deliberately excluded from ClotInspect. The
offline `fixtures/record-store/test.sh` stages it with test bindings for
an ordinary user's temporary directories. The fixture simulates privileged
ownership and faults around real Darwin file operations. It checks a fixed
leaf, exclusive creation, file and directory sync, identity and checksum,
including partial files, links, incompatible permissions and failed reads.
A matching journal cannot prove that a controller owns a setting or that a
physical operation succeeded. No installed recovery service uses these files.
