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
| Unified engine, resolver, calibration and schedules | `./menubar/build.sh --test engine` |
| Clot Basic / Pro models, History, storage and runtime | `./menubar/build.sh --test pro` |
| Clot Pro helper (mock transport) | `sh pro/helper/tests/test.sh` |
| Pro bridge, runtime PowerUI and XPC client | `sh pro/bridge/tests/test.sh` |
| Pro AppKit UI and import guard | `sh menubar/pro/tests/test_ui.sh` |
| Local Clot Basic bundle (default) | `./packaging/build-local.sh --offline` |
| Local Clot Pro bundle | `./packaging/build-local.sh --pro --offline` |
| Both local bundles and full suite | `./packaging/build-local.sh --ci --offline` |
| Dual-edition DMG packaging | `sh packaging/test-dmg.sh` |
| Simulations | `./menubar/build.sh --test policy` |
| Diagnostic and recovery models | `./menubar/build.sh --test controller` |
| Website | `python3 site/check.py` |
| Documentation | `python3 docs/check-links.py` |
| Compiler pins | `python3 packaging/sync-toolchain.py` |
| Build wrapper | `./packaging/test-build-local.sh` |
| Pro helper installer/uninstaller | `sh packaging/test-helper-install.sh` |
| Synthetic wakeup and registration parsers | `./docs/fixtures/test-idle-wakeups.sh` and `sh ./docs/fixtures/test-charge-registration.sh` |

The build script stages isolated packages and runs both development and
release tests. The Pro runtime suite covers the edition split, menu-bar style
persistence and formatting, rolling History codec and persistence, recovery
marker latches, adaptive refresh decisions, everyday alerts, appearance
override, keyboard shortcuts, presentation-only action separation from
charging reconciliation, discharge release and notification edge transitions;
the Pro UI audit compiles `pro_services.m` and `pro_storage.m` with strict
warnings and verifies the Basic/Pro unprivileged service boundary. The
storage suite covers private directory and file permissions, atomic saves,
external-change conflict detection, clear, fail-closed recovery markers,
Pro discharge-obligation markers, flock-serialized concurrent writers,
injected parent-fsync rollback and damaged History byte preservation.

Both Clot Basic and Clot Pro start in observation-only mode: the runtime
performs no write until the user clicks **Enable Charge Control** or makes
an explicit control change (setting a limit or starting Top Up, Discharge
or Calibration). Backend badges describe setting readback (for example
**PowerUI (macOS setting)** or the software fallback) rather than proving
physical current flow. See [SMC](../smc/README.md) for the separate offline
diagnostics suite.

## Full

Run `./menubar/build.sh --test` for a completed app feature. This includes
the groups above, controller fixtures, the diagnostic `ClotInspect` build
and Pro helper/bridge/UI checks. It does not run the website or packaging
checks. Run `python3 docs/check-links.py` and `python3 site/check.py` after
documentation or website changes.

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
synthetic wakeup and registration checks, site validation, packaging
fixtures, the full offline suite and both app builds. The final line must
identify the verified tree. Hosted macOS is optional and manual.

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

### Supervised power and recovery checks

Use the exact reviewed Basic or Pro bundle with owner approval for each
case. Record the revision, power source, battery level, charging state and
saved limit at each checkpoint. Keep owner IDs and raw diagnostic dumps
private. Agree on the desired final setting and a way to check it in
Battery Settings before starting. A missing prerequisite or an existing
recovery warning means skip the edit case.

1. **Observe only.** With a known saved setting on AC, open the popover,
   compare the displayed level and reading, and refresh (⌘R). Confirm the
   observation-only state performs no write.
2. **One requested change.** With separate approval, apply one supported
   limit or Top Up/Sailing request. Record the app result, saved value and
   independent readback. Stay on the same power source and verify before
   changing adapters.
3. **Recovery.** With separate approval, interrupt one request or close the
   app after a write. Reopen and confirm the warning and suspended writes
   survive restart through `recovery.pending`. Check Battery Settings
   before acknowledging recovery. Confirm acknowledgment clears the marker
   only after a successful clear. Never repeat an ambiguous request.
4. **Sleep and wake.** With approval, exercise lid sleep and wake while
   observing adaptive refresh and Keep Awake behavior. Stop on unexpected
   drain, heat or conflicting readings.

Stop on a new warning, a changed baseline, lost power, sleep, another manager,
unexpected prompt or disagreement. Never repeat an ambiguous request.
Exercise crash, timeout and conflict cases with fakes first.
