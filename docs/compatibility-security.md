# Compatibility and security evidence

| Scope | Evidence | Limits |
| --- | --- | --- |
| Build | Apple silicon, macOS 15+ build host, macOS 14.4 deployment target, Blood 0.0.28 | A deployment target does not prove runtime coverage. Intel is unsupported. |
| Hardware | Mac16,12, arm64, macOS 27.3 (26C62) | Other model and OS combinations lack live evidence. Keep charging edits disabled there. |
| Preview | [0.12.1](archive/verification/phase-25-verification.md) covered History replacement, relaunch, navigation and Welcome. [0.12.0](archive/verification/phase-20-verification.md) covered startup, export and recovery. | These sessions predate subsequent changes. Current guides, schedule delivery and Power Flow still need live evaluation. |
| Background use | [Four one-minute samples](archive/verification/phase-25-verification.md#12-hour-passive-baseline) on an earlier revision | Rounded CPU readings cannot establish continuous uptime, energy use or a 24-hour pass. |
| Limits | Separate trials observed 80% and 85% holds. A [75% trial](charge-management.md#monitoring-75) reached 75% from both directions, retained it across one lid sleep and returned to 85% via Settings. | [Post-save checks on both power sources](testing.md#supervised-charge-review), [automatic Sailing](testing.md#supervised-sailing-cycle), recovery comparisons, repeatability, long holds, Preview monitoring on hardware, general AC editing and 100% behavior. |

## What to check during review

- **Unsupported private API:** require an exact supported host, fresh consistent
  inputs and explicit confirmation. A changed macOS build needs new evidence.
  A failed helper must leave monitoring available.
- **Interrupted or concurrent changes:** serialize reviews, recheck power and
  the saved value, and preserve uncertainty across restart. A consumer can
  change the setting independently. Never overwrite a newer choice to recover.
- **Storage and privacy:** reject unsafe links and malformed or oversized
  data. Exercise upgrade, backup conflicts and replacement during a save.
  Protect exports, preferences and notification content. See [security](../SECURITY.md).
- **Build trust:** inspect changes to scripts, dependencies, workflow pins,
  toolchain checksum, native imports and bundle identities. Ad-hoc signatures
  establish local integrity only. Run [release checks](testing.md#release).
- **Reliability:** exercise delayed callbacks and interrupted sleep/wake with
  fakes. A supervised current-build energy study, wider model and OS testing,
  notification delivery, accessibility review and independent security audit
  remain open.

[Charging capabilities](charge-management.md) describe current behavior.
[Historical evidence](archive/README.md) records individual experiments.
