# Overnight review · 26 December 2026

**Decision: distribute reviewed source for Apple silicon.** No Apple account is required. Keep the standard monitor read-only. The separate 0.12.0 popover remains experimental. Leave automatic updates, a binary Homebrew cask and downloadable disk images out of this release.

The [mission report](../Overnight%20Implementation%20mission.md) describes the original work. This review covers the initial implementation at `fca9fbf` and all follow-ups through `9ee8a9a`. The initial commit already contained the app, so a comparison of those two revisions alone would miss most of the work.

## Standards

Findings against the [contribution rules](../CONTRIBUTING.md#review-expectations), especially failure handling, privacy, process isolation and native ownership:

| Priority | Original finding | Change and evidence |
| --- | --- | --- |
| High | Two exports with the same timestamp could replace a file in Downloads. A symlink at the History directory could redirect operations. | Publish CSV exclusively and address files relative to an opened parent directory. A synthetic race of 24 exports to one path produced one intact 0600 file and 23 collision responses. |
| High | An unconfirmed charge change could return a successful child exit status. A subsequent review could start despite uncertainty. | Block further popover reviews for that process after an uncertain result. Keep the legacy limit action out of the fallback menu. Keep the exact model/build restriction and check eligibility again before a change. Verify the saved setting in System Settings before taking any other action. |
| High | Battery Info could claim unsaved observations had been saved. | Pass the save result through to the view and show a warning. |
| High | The DMG builder accepted output inside its own signed input, and a loosely matching checksum line could authorize replacement of unrelated content. | Reject nested output before creating it. Check the existing image layout, checksum filename, record count and digest. Use local fixtures only. |
| Medium | Failed Clear History alert initialization could release the receiver twice. Deferred reader and expiry callbacks survived teardown. | Respect initializer ownership and cancel the delayed requests. |
| Medium | The display picker could report success when the backward-compatible preference was missing or wrong. | Verify both stored values and match the entire mode string. |

The duplicate capacity assignment and redundant onboarding helper were maintenance issues. Both were simplified. The five existing Blood lint advisories for large copied History and runtime structures remain. The [codec benchmark](history-v2.md) measures encode/decode time; it cannot establish whole-app memory or energy use.

## Spec

| Phase | Review outcome |
| --- | --- |
| 14 · Battery intelligence | Corrected day-level energy rounding and mixed-state charging session starts. A 200 W synthetic day previously showed 4,800.96 Wh; it now integrates to 4,800 Wh. Days with no samples are marked unavailable. Added v1 upgrade and representative downgrade fixtures. |
| 15 · Charging research | All seven ideas have documented decisions. No automated charge cycling, schedules, new thresholds, temperature fallback or calibration writes were added. |
| 16 · Interface | An open Battery Info window could retain cleared readings and expired runtime estimates. Refresh visible data, expire estimates, and give manual Login Items guidance when automatic registration is unavailable. |
| 17 · Compatibility | Unknown hosts previously got a misleading retry hint. Restrict the preview by architecture, model and build and give unsupported Macs a distinct outcome. Additional models and OS versions remain unverified. |
| 18 · Distribution | The published page gave space to unavailable downloads. Lead with a local source build, show the actual preview using synthetic data and distinguish the two builds in the README. The default monitor now carries the supplied Finder icon. |

## Verification

| Check | Result |
| --- | --- |
| Offline Blood tests, development and release | 39 menu/state, 39 panel, 283 preview, 12 policy in each mode. Original counts: 39, 36, 273, 12. |
| Native boundaries | Notification and History file bridge tests passed. 38 charge-status cases passed, including separate AddressSanitizer and UndefinedBehaviorSanitizer runs. History file bridge passed with both sanitizers. |
| Compatibility | 62 cases using fake Objective-C classes, including missing methods, changed signatures and malformed options. This checks the read guards without loading the private framework or calling the setter. |
| Packaging | Bootstrap refusal, checksum and cleanup tests passed. Built with a local compiler offline and with a fresh verified toolchain. All four local bundles passed strict ad-hoc signature and resource checks. 38 optional local DMG checks passed. |
| Native layout | Constructed AppKit views offscreen with synthetic data. Checked light/dark Battery Info, Settings, onboarding and the popover, including unavailable and blocked states. The [site images](../site/assets/) use these fixtures. |

## What remains

- **Before recommending the experimental preview:** run a separately approved, supervised session on 0.12.0. Check first launch, preference migration, accessibility, the History inspector, refresh and clear with Battery Info open, CSV feedback, notification delivery and persistence across restart. Use a disposable v1 copy for upgrade testing; see [downgrade precautions](history-v2.md).
- **Before expanding support:** test more Apple silicon Macs and macOS versions, run a 24-hour stability and energy check, and get an independent external security review. Keep charge changes restricted to the existing allowlist. The only physical cutoff observation is at 80%; 100% remains simulated.
- **Publication:** a merge updates the source on `main`. Updating the [public website](https://hazem-samak.github.io/clot/) is a separate, owner-approved `gh-pages` deployment. No Apple enrollment is needed for this workflow.