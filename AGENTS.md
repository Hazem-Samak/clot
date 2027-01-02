# Clot — Agent Instructions

## Mission

Build a free, private, standalone macOS battery manager in Blood,
with feature coverage comparable to AlDente Pro.

Prioritize useful, working features, reliability, performance,
native macOS integration and user control.

## Working agreement

- Work autonomously within the user's requested scope.
- Implement, test, diagnose and fix ordinary development issues
  without requesting approval for routine decisions.
- Prefer complete, usable features over unnecessary development phases.
- Avoid artificial milestones, repetitive planning and speculative
  simulation work without a concrete integration purpose.
- Use delegation when appropriate and permitted by the user.
- The lead agent owns architecture, integration, independent
  verification and shipping.
- Follow the user's current instructions over historical preferences.
- Preserve unrelated user changes, installations and personal data.
- Never claim verification that was not performed.

## Milestone work

- Before planning, delegating or resuming a version request, read
  [Release milestones](docs/roadmap.md#release-milestones). Name the
  requested outcome and the end-to-end check that would demonstrate it.
  Preserve both in worker assignments and handoffs. Resolve missing or
  conflicting scope with the user before assigning a new meaning to a version.
- Compare the integrated result with each requested outcome before
  advancing or reporting completion. Record evidence or name the missing
  behavior and continue any unblocked work toward it. Report supporting
  changes separately. Use the [acceptance rules](docs/roadmap.md#accepting-a-milestone)
  for version changes.

## Technology

- Blood 0.0.28 is the primary implementation language.
- Read the installed Blood skill before Blood development.
- Use native bridges where Blood cannot reasonably provide the
  required macOS functionality.
- Keep dependencies minimal.
- Target Apple silicon and macOS 14.4 or later. Build on macOS 15+.
- Preserve GPL-3.0-only licensing and third-party notices.

## Application architecture

Clot maintains two open-source application editions:

- Clot Basic: unprivileged, zero-helper battery management.
- Clot Pro: full charging management with an opt-in `ClotProHelper` daemon.

Preserve the compile-time Basic/Pro security boundary: `ClotBasic.app` must
contain zero helper, daemon, SMC or root symbols. Develop advanced controls
in isolated, testable components and keep the shared Blood core pure.

Project map:

- Root: one-shot CLI and shared battery reader.
- menubar/: application lifecycle and presentation.
- menubar/pro/: Basic/Pro edition split, runtime bridge, UI and models.
- pro/: pure engine, helper and bridges.
- controller/: diagnostic and controller development.
- policy/: synthetic charging policy models.
- smc/: isolated hardware diagnostics.
- packaging/: builds and verification.
- site/: public website.

## Development freedom

Agents may independently:

- Implement and refactor features.
- Modify architecture when justified by the task.
- Create and improve tests and synthetic fixtures.
- Build local application bundles.
- Investigate documented and private macOS interfaces.
- Develop charging controls, automation and recovery mechanisms
  using offline and simulated environments.
- Improve performance, accessibility and user experience.
- Update relevant documentation.

Existing limitations and historical research are starting points
for investigation. Reconsider them when new evidence warrants it.

## Hardware and system safety

- Obtain approval for a defined supervised physical experiment
  before performing live hardware operations.
- An approved experiment may cover multiple agreed steps.
- Preserve explicit user confirmation for real charging changes
  outside an authorized experiment.
- Use independent readback and recovery verification.
- Retry ordinary reads within reasonable bounds.
- Resolve uncertain charging writes before issuing another request.
- Preserve recovery markers and existing user settings.
- Never perform unauthorized administrator, keychain, trust,
  installation or login-item changes.
- Never execute untrusted pull request code on the user's Mac.
- Keep routine development and verification offline and synthetic.

## Verification

Choose verification proportional to the change.

1. Quick: targeted component checks during implementation.
2. Full: offline application suite for completed features.
3. Release: reviewed merge-tree verification, both application
   builds, integration checks and GitHub Site validation.

Use docs/testing.md for commands.

Fix regressions before shipping. Report remaining limitations.
Avoid unnecessary repetition of identical successful verification.

## Git and delivery

- Use focused branches and pull requests.
- Independently review implementation changes before merging.
- Preserve unrelated working-directory changes.
- Keep main synchronized after authorized merges.
- Clean up completed branches and temporary worktrees.
- Keep generated artifacts outside tracked source.
- Obtain authorization before publishing releases or deploying
  the public website.

## Documentation

Read only documentation relevant to the task.

- docs/architecture.md — current implementation boundaries.
- docs/charge-management.md — charging behavior and recovery.
- docs/testing.md — verification procedures.
- SECURITY.md — privacy and security expectations.

Historical documents under docs/archive/ are optional evidence.
They do not define current development instructions.

Update documentation when behavior or architecture changes.
Keep test totals and development narratives out of permanent
documentation unless they establish important historical evidence.

## Completion

Deliver working code and report:

- What changed.
- What was verified.
- What remains unverified.
- Any important risks or decisions.
