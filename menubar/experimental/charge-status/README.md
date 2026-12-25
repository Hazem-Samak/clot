# Read-only charge status comparison

This standalone Objective-C diagnostic compares three undocumented getters.
It stays outside the Blood app, CLI and `ClotLimit` packages. It has no
charge commands. The default build uses `ClotTestChargeClient` and contains
no PowerUI loader. Only the fake reads `CLOT_TEST_CASE`.

Run the offline tests from the project root on Apple silicon:

```sh
sh menubar/experimental/charge-status/test.sh
```

`dev`, `asan` and `ubsan` select alternate builds. The regular menu-bar
test suite includes the optimized offline test. The script checks the
binary for unexpected dependencies before running any scenarios.

The real backend requires a separate compile-time opt-in, a matching host
and an explicit `--read-once` argument. Live checks require fresh approval.
Use an external timeout in addition to the eight-second alarm. Inspect the
compiled calls before a live run and stop on any error. Never retry automatically.

| Exit | Interpretation |
| --- | --- |
| 0 | Complete raw snapshot; no claim about temporary charging or permission to write |
| 2–5 | Invalid invocation, unsupported host or ABI, failed client creation, or exception |
| 10 | Initial enabled configuration unavailable or invalid |
| 11–13 | Invalid current limit, UI state response, or charging flags response, respectively |
| 14 | Retired: [original live check](../../../docs/standalone-charge-control.md#phase-121-read-only-status-comparison) found one or both disagreements |
| 15 | Final configuration unavailable or different |
| 16 | Override flags disagree |
| 17 | Current and UI limits disagree |
| 18 | Both comparisons disagree |

On exits 16–18, only the two limit fields and two override flags go to
stderr. There is no final configuration check or snapshot on stdout. See
the [second comparison](../../../docs/standalone-charge-control.md#phase-122-conflicting-override-flags).
On success the two configuration checks use the same client and cannot
guarantee an atomic snapshot. The saved value and the two status limits
are reported separately. In particular, 100% and disabled remain distinct.
