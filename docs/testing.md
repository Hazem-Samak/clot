# Testing Clot

Run from the repository root on Apple silicon running macOS 15+ with Command Line Tools and
Blood 0.0.28. Use synthetic data throughout. Avoid unfiltered root `blood test`:
the scoped CLI stage deliberately excludes live bindings. The separate
`battery_live_tests.blood.in` template stays outside discovery.

## Quick

Run the smallest relevant check while iterating:

| Change | Command |
| --- | --- |
| State and presentation | `./menubar/build.sh --test menu` |
| CLI formatting and policy | `./menubar/build.sh --test cli` |
| Picker and review models | `./menubar/build.sh --test panel` |
| Preview controller, confirmation and automatic Sailing with fake services | `sh menubar/experimental/panel/fixtures/review/test.sh dev` |
| Offscreen Sailing status, event handling and Stop action | `sh menubar/experimental/panel/fixtures/sail-window/test.sh dev` |
| Preview models, History, alerts and schedules | `./menubar/build.sh --test preview` |
| Unified engine, resolver, calibration and schedules | `./menubar/build.sh --test engine` |
| Clot Basic / Pro models and runtime | `./menubar/build.sh --test pro` |
| Clot Pro helper (mock transport) | `sh pro/helper/tests/test.sh` |
| Pro bridge, runtime PowerUI and XPC client | `sh pro/bridge/tests/test.sh` |
| Pro AppKit UI and import guard | `sh menubar/pro/tests/test_ui.sh` |
| Local Clot Basic bundle | `./packaging/build-local.sh --basic --offline` |
| Local Clot Pro bundle | `./packaging/build-local.sh --pro --offline` |
| Dual-edition DMG packaging | `sh packaging/test-dmg.sh` |
| Simulations | `./menubar/build.sh --test policy` |
| Diagnostic and recovery models | `./menubar/build.sh --test controller` |
| Website | `python3 site/check.py` |
| Documentation | `python3 docs/check-links.py` |
| Preview metadata and [milestone evidence](roadmap.md#preview-milestones) | `python3 packaging/check-preview.py` |
| Reject unsupported Preview version advances | `python3 packaging/test-check-preview.py` |
| Compiler pins | `python3 packaging/sync-toolchain.py` |
| Build wrapper | `./packaging/test-build-local.sh` |

The build script stages isolated packages and runs both development and
release tests. Replace `dev` with `release` for the optimized native fixtures.
Add a focused native fixture when changing a bridge. The Pro runtime suite
covers menu-bar style persistence and formatting, rolling history/flow/CSV,
presentation-only action separation from charging reconciliation, discharge
release, notification edge transitions and auto-discharge ETA targets; the Pro
UI audit compiles `pro_services.m` with strict warnings and verifies the
Basic/Pro unprivileged service boundary.
Both Clot Basic and Clot Pro start in observation-only mode: the runtime
performs no write until the user clicks **Enable Charge Control** or makes
an explicit control change (setting a limit or starting Top Up, Discharge
or Calibration). Backend badges describe setting readback (for example
**PowerUI (macOS setting)** or the software fallback) rather than proving
physical current flow.
See [layout](../menubar/popover/fixtures/layout/README.md) for AppKit checks
and [SMC](../smc/README.md) for the separate offline diagnostics suite.

## Full

Run `./menubar/build.sh --test` for a completed app feature. This includes
the groups above, synthetic registration, storage, panel, review callbacks, notification,
History and other native fixtures. It does not run the website, packaging
or layout checks. For UI changes run the layout fixture in both modes.

The test harness counts named Blood declarations and checks the executed
totals, failures, skips and refusals. Keep each `test "name"` declaration
on its own line. Stage new files explicitly in `menubar/build.sh`; the suite
compares source and staged counts. Check removed tests in code review.
Keep run totals with the tested revision.

## Release

Review the proposed merge, including scripts. The verifier runs code with
your permissions in a temporary archive. Use only trusted branches. With
`base` and `head` set to the reviewed full commit IDs and the PR up to date:

```sh
tree=$(git merge-tree --write-tree "$base" "$head") &&
  ./packaging/verify-local.sh "$tree"
```

Use the verifier from the reviewed PR checkout. This runs documentation,
synthetic wakeup and registration checks, site validation, packaging fixtures,
the full offline suite, both app builds and both layout modes. The final line
must identify the verified tree. Hosted macOS is optional and manual.

Record the IDs, result and Site status. Reuse a successful local run only
within the same merge operation on the same Mac with unchanged tools and
identical tree and expected parents. Verify Site on the merged revision
separately. After an interruption or an environment change, verify the exact
merge commit afresh. A different tree or unexpected parents require review.

## Physical tests

Keep live observations, charging changes, SMC probes, power transitions,
permission prompts and login registration outside routine verification.
Agree on a supervised plan, scope, stop conditions and independent recovery
check first. A plan can cover a sequence of steps. Stop on an ambiguous
result; a failed reply can follow a successful write. See
[recovery](charge-management.md#if-a-change-is-unconfirmed).

### Supervised Sailing cycle

Obtain separate approval for the exact build, one cycle, any stop tests
and the desired final setting. Start with both readings at 85%, battery
80–85%, a connected adapter, other managers closed and no pending review.
Keep the Mac awake and supervised. Skip the test if prerequisites fail.

1. Cancel at confirmation. Check the unchanged setting independently.
2. With approval, start one cycle. Record percent, AC state, charging
   state, battery current, Battery Settings and registration before and
   after each request. During the hold, switch apps and move the pointer
   normally. Check that Sailing stays active and Stop remains available.
   Look for a saved 80% limit at the upper crossing and charging stopped;
   then a saved 85% limit at the lower crossing and charging resumed.
   Record distinct battery update times. Check whether Clot reports
   completion when a status update arrives after the first 55 seconds.
   Compare the final saved limit and registration on reopening.
   Stay connected. If the battery was already idle at 85%, record that
   separately. Only a transition from charging can demonstrate cutoff.
3. In a separately approved cancellation case, Stop while holding 80%.
   Check that no second request occurs and verify the last setting on AC.
   Check the final registration again on reopening Preview.
4. Stop for unexpected drain, excessive heat, conflicting readings, an
   outside edit or any uncertainty. Do not repeat a request. Use the
   [recovery procedure](charge-management.md#if-a-change-is-unconfirmed)
   and independently confirm the agreed final setting before ending.

### Supervised Clot Pro Helper checklist

Use the exact reviewed Pro bundle with owner approval for each case. Keep
the adapter connected, other charge managers closed and a recovery plan
ready. These checks have not been run on hardware yet. Stop on an
ambiguous reply, unexpected prompt, conflicting reading or heat.

1. **Register and observe.** Register `ClotProHelper` from Clot Pro only
   when approved. Confirm the helper status and Login Items entry. Leave
   the adapter connected and record the initial saved limit, active
   backend badge and power state without changing anything.
2. **One helper-backed change.** With separate approval, apply one
   helper-backed limit change (for example below 80%). Record the helper
   reply, the in-app badge, Battery Settings and independent registration
   or readback. Confirm the active backend matches the resolver order.
3. **Discharge-only Tahoe rule.** On macOS ≥ 27, confirm the Tahoe SMC
   backend refuses charge and hold intents and falls through to the next
   eligible backend; verify discharge is the only intent it accepts.
4. **Preferences honesty badge.** When only the Preferences backend is
   eligible, confirm the app shows the preference-unverified software
   fallback badge and does not claim hardware verification.
5. **Termination reset.** With approval, quit or terminate the helper
   after a helper-backed write. Confirm saved SMC bytes are restored,
   sleep assertions are released and the saved charge limit is restored.
   Verify the final setting independently in Battery Settings.
6. **Unregister.** Unregister the helper when done and confirm no daemon
   or transient state remains. Restore the agreed final limit and verify
   it independently.

### Supervised charge review

Use the exact reviewed Preview bundle on the supported model and OS build.
Record the revision, power source, battery level, charging state, saved
limit and macOS registration at each checkpoint. Keep owner IDs and raw
diagnostic dumps private. Agree on the desired final setting and a way to
check it in Battery Settings before starting. Each case needs explicit
approval. A missing prerequisite means skip the case.

1. **Observe only.** With a known saved setting on AC, open the popover,
   compare the two percentages and refresh. Record whether the charging
   state changes after the gauge reaches the target. With an existing 75%
   setting, check the [75% display](charge-management.md#monitoring-75),
   including the disabled picker. Never create a 75% setting for this check.
2. **Cancel.** If the saved and registered limits are 80% and the battery
   has stopped charging at 80% on AC, start the ten-second check and
   cancel at confirmation. Reopen and verify the original setting.
3. **Confirm one change.** Only when separately approved and the same
   prerequisites still hold, confirm 85% once. Leave AC connected. Record
   the panel result, reopen Clot and wait for both percentages. Compare
   with Battery Settings and record the actual charging state separately.
   A match does not prove cutoff. Observe a hold only within the agreed
   time window.
4. **Battery review.** With separate approval for a particular change
   within 80–95%, disconnect external power, refresh and check the baseline.
   Review and confirm once. Stay on battery, reopen the popover and compare
   the requested and saved percentages with Battery Settings. Only after
   verification, if approved, reconnect and refresh to check registration.
   Keep 100% and all interruption cases synthetic.

If you already have a recovery warning, skip the edit cases. With separate
approval for observation, use **⌘I → Check saved limit** on AC and compare
the result with Battery Settings. Check that the warning remains, the picker
stays empty and no edit is offered. Do not manufacture a real interruption
to exercise this flow.

Stop on a new warning, a changed baseline, lost power, sleep, another manager,
unexpected prompt or disagreement. Never repeat an ambiguous request.
Preserve the marker. An edit in Settings, a return to the original limit,
administrator inspection and deliberate interruption of a real change are
separate decisions. Exercise crash and timeout cases with fakes first.
