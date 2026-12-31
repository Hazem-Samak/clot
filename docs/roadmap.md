# Clot roadmap

The table defines the Preview milestones. The [feature guide](../menubar/README.md)
and [charging capability table](charge-management.md) describe what works today.
Monitor stays lightweight and read-only.

## Preview milestones

| Target | Milestone | Observable result required | Evidence |
| --- | --- | --- | --- |
| 0.13.0 | Reliable Charge Control | Preview uses the controller to apply a confirmed limit, checks it independently, and recovers safely after interruption without repeating a write or overriding an outside edit. | Open |
| 0.14.0 | Sailing Mode | With power connected and the user's consent, charging stops at the upper threshold and resumes at the lower one. Cancelling ends control safely. | Open |
| 0.15.0 | Heat Protection | Charging pauses when the selected temperature is exceeded and resumes only after verified cooling when other limits allow it. Missing readings cannot trigger a resume. | Open |
| 0.16.0 | Top Up & Discharge | A one-time full charge expires and preserves the user's limit. Controlled discharge on AC stops at the chosen reserve. Both modes support cancellation and safe interruption. | Open |
| 0.17.0 | Smart Scheduling | An enabled routine controls charging toward a departure target, handles sleep and missed starts, and yields to cancellation, manual changes and heat protection. | Open |
| 0.18.0 | Performance & Polish | Measured memory and energy use meet agreed budgets over a 24-hour run. Core flows pass keyboard, VoiceOver and layout checks. | Open |
| 1.0.0 | Stable Release | Reliability and recovery checks pass on the declared support matrix, security review is complete and a clean [source distribution](release.md) builds and runs as documented. | Open |

The existing Preview version **0.14.0** predates these acceptance checks.
The controller and opt-in [80–85% Sailing cycle](charge-management.md#automatic-sailing-on-ac)
need supervised verification. Other Sailing ranges are manual. Heat monitoring
warns, Top Up and Discharge give instructions, and schedules start guides.
Use the build number for interim work. Advancing the version requires
evidence for every target through it.

## Current work

The [supervised Sailing trials](charge-management.md#supervised-sailing-results)
confirmed both limit changes, charging resumption at 80% and cutoff at
85% under the saved macOS limit. Build 175 reported completion and passed
the independent check on reopening.
Check cancellation, interrupted requests and outside edits. A failure
must leave the user in control. The Sailing status window placement bug
reported in the build 175 trial has been fixed. The
[75% trial](charge-management.md#monitoring-75) used a separate writer;
Preview can monitor that setting but cannot apply it.

Use that path for threshold, temperature and schedule decisions. If a
hardware capability is blocked, continue independent work on the requested
feature and record the exact missing capability. Keep existing manual aids
available. A guide, notification or isolated policy test leaves the
corresponding automation milestone open.

## Dual-Edition Track (Clot Basic & Clot Pro)

The open-source editions are implemented and packaged alongside the Preview
track: **Clot Basic** (`./packaging/build-local.sh --basic` →
`build/ClotBasic.app`, no helper) and **Clot Pro**
(`./packaging/build-local.sh --pro` → `build/ClotPro.app`, opt-in
`ClotProHelper`). Both share the pure Blood engine, ordered four-backend
resolver, unified state manager, schedules and AppKit surface described in
[architecture](architecture.md#clot-basic--clot-pro-unified-architecture).
Offline implementation and packaging of both editions are complete and
verified by the offline engine, helper, bridge, UI and local-build suites.
Live supervised hardware validation of `ClotProHelper` is the next step; see
the [supervised checklist](testing.md#supervised-clot-pro-helper-checklist).
This track does not advance the Preview milestones above, which remain open
until their own evidence is recorded.

## Accepting a milestone

For each result above, link the implementation and an end-to-end check
showing the requested outcome and its failure path. Record the revision,
expected and observed behavior, limitations and independent review.
Charging claims also require [supervised evidence](testing.md#physical-tests)
on a supported Mac, including readback and recovery. Keep private identifiers
out of reports. A successful offline suite alone leaves physical behavior
unverified.

Once reviewed, replace `Open` with a `Verified` link to that target's
`acceptance/VERSION.md` report. The [version check](testing.md#quick) checks
order and report presence. Reviewers assess the evidence itself.

See [idle wakeups](idle-wakeups.md) and the [compatibility matrix](compatibility-security.md)
for measurement and support gaps. [Archived trials](archive/README.md)
are evidence for specific revisions.
