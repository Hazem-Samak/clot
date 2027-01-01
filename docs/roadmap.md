# Clot roadmap

The [feature guide](../menubar/README.md) and
[charging capability table](charge-management.md) describe what works today.
Clot maintains two open-source editions: **Clot Basic** and **Clot Pro**.

## Release milestones

| Target | Milestone | Observable result required | Evidence |
| --- | --- | --- | --- |
| 1.0.0 | Basic & Pro local builds | Both editions build locally from the same source, pass the offline engine, helper, bridge, UI and packaging suites, and produce signed `ClotBasic.app` and `ClotPro.app` bundles with Basic's zero-helper boundary verified. | Open |
| 1.1.0 | Supervised helper validation | On an approved Mac, `ClotProHelper` registers, performs one requested helper-backed change with independent readback, restores saved SMC bytes on termination and unregisters cleanly. | Open |
| 1.2.0 | Reliability and recovery verification | Supervised checks cover interrupted writes, mismatch storms, restart-surviving recovery, sleep/wake, Schedules and adaptive refresh without repeating an uncertain write. | Open |
| 1.3.0 | Stable release | Reliability and recovery checks pass on the declared support matrix, accessibility and layout checks pass, security review is complete and a clean [source distribution](release.md) builds and runs as documented. | Open |

## Current work

Both editions share the pure Blood engine, ordered four-backend resolver,
unified state manager, schedules, persistent local History, restart-surviving
recovery marker, rich telemetry, adaptive 5 s/60 s refresh, appearance
override, everyday notifications and keyboard shortcuts described in
[architecture](architecture.md#clot-basic--clot-pro-unified-architecture).
Offline implementation and packaging are complete and verified by the
offline engine, helper, bridge, UI, storage and local-build suites. See
the [supervised checklist](testing.md#supervised-clot-pro-helper-checklist).

Live supervised hardware validation of `ClotProHelper` is the next step.
Until then, hardware charging controls remain subject to the owner's
supervision and independent verification. Historical archived trials on
Mac16,12 recorded charging stops at 75%, 80% and 85% and recovery through
System Settings; they predate the current editions. See
[charge management](charge-management.md) and
[compatibility and security evidence](compatibility-security.md).

## Accepting a milestone

For each result above, link the implementation and an end-to-end check
showing the requested outcome and its failure path. Record the revision,
expected and observed behavior, limitations and independent review.
Charging claims also require [supervised evidence](testing.md#physical-tests)
on a supported Mac, including readback and recovery. Keep private identifiers
out of reports. A successful offline suite alone leaves physical behavior
unverified.

Once reviewed, replace `Open` with a `Verified` link to that target's
acceptance report and record the revision and evidence. Reviewers assess the
evidence itself.

See [idle wakeups](idle-wakeups.md) and the
[compatibility matrix](compatibility-security.md) for measurement and support
gaps. [Archived trials](archive/README.md) are evidence for specific revisions.
