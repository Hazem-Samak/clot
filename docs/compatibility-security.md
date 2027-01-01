# Compatibility and security evidence

| Scope | Evidence | Limits |
| --- | --- | --- |
| Build | Apple silicon, macOS 15+ build host, macOS 14.4 deployment target, Blood 0.0.28 | A deployment target does not prove runtime coverage. Intel is unsupported. |
| Hardware | Archived trials on Mac16,12, arm64, macOS 27.3 (26C62) | Other model and OS combinations lack live evidence for the current editions. Keep charging edits supervised. |
| Clot Basic & Clot Pro | Offline engine, helper mock, bridge mock, AppKit UI, storage, notification, History and local-build suites | Live `ClotProHelper` registration, helper-backed writes, notification delivery and adaptive refresh under sleep still need supervised evaluation. |
| Background use | [Four one-minute samples](archive/verification/phase-25-verification.md#12-hour-passive-baseline) on an earlier revision | Rounded CPU readings cannot establish continuous uptime, energy use or a 24-hour pass. |
| Limits | Separate archived trials observed 80% and 85% holds and a 75% trial returned to 85% through Settings | Repeatability, long holds, recovery under interruption, crash recovery and 100% behavior need current supervised verification. |

## What to check during review

- **Unsupported private API:** require an exact supported host, fresh consistent
  inputs and explicit confirmation. A changed macOS build needs new evidence.
  A failed helper must leave monitoring available.
- **Interrupted or concurrent changes:** serialize reviews, recheck power and
  the saved value, and preserve uncertainty across restart through
  `recovery.pending`. A consumer can change the setting independently. Never
  overwrite a newer choice to recover.
- **Storage and privacy:** reject unsafe links and malformed or oversized
  data. Exercise external-change conflicts, clear and fail-closed recovery
  acknowledgment. Protect exports, preferences and notification content.
  See [security](../SECURITY.md).
- **Build trust:** inspect changes to scripts, dependencies, workflow pins,
  toolchain checksum, native imports and bundle identities. Ad-hoc signatures
  establish local integrity only. Run [release checks](testing.md#release).
- **Reliability:** exercise delayed callbacks and interrupted sleep/wake with
  fakes. A supervised current-build energy study, wider model and OS testing,
  notification delivery, accessibility review and independent security audit
  remain open.

[Charging capabilities](charge-management.md) describe current behavior.
[Historical evidence](archive/README.md) records individual experiments.
