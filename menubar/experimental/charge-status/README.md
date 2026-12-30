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
and an explicit mode argument. Live checks require fresh approval. Use an
external timeout in addition to the eight-second alarm. Inspect the
compiled calls before a live run and stop on any error. Never retry
automatically.

## Modes

- `--read-once` preserves the original full comparison of the saved value,
  current limit, UI state/limit and override flags. Its checks and failure
  exits are unchanged.
- `--saved-only` is a separate strict mode that checks only the enabled
  saved value. It requests two read-only clients in sequence,
  releasing the first before requesting the second. Each client must report
  support, the exact five choices 80, 85, 90, 95 and 100, an enabled setting
  and an offered saved value. It does not call the current-limit, UI-state
  or override getters. Only the saved-setting methods need to match. On
  agreement it prints only `configured=N`; any fault or disagreement fails
  closed with no stdout or stderr output.

Both reads may reflect the same cached state.
It makes no claim about the effective charging target, temporary overrides,
override eligibility, effective control or permission to write. It also
cannot resolve the conflicting override flags reported by the full
comparison because it never inspects those getters. The real backend keeps
all host and compile-time guards, and saved-only rejects a root or
identity-mismatched process before opening a client.

| Exit | Interpretation |
| --- | --- |
| 0 | Complete raw snapshot (full mode) or two agreeing enabled saved values (saved-only); no claim about temporary charging or permission to write |
| 2–5 | Invalid or conflicting invocation, unsupported host or ABI, failed client creation or identity, or exception |
| 10 | Initial enabled configuration unavailable or invalid (first client in saved-only) |
| 11–13 | Invalid current limit, UI state response, or charging flags response, respectively (full mode only) |
| 14 | Retired: [original live check](../../../docs/archive/research/standalone-charge-control.md#phase-121-read-only-status-comparison) found one or both disagreements |
| 15 | Final configuration unavailable or different (full mode), or second configuration unavailable, invalid or different (saved-only) |
| 16 | Override flags disagree (full mode only) |
| 17 | Current and UI limits disagree (full mode only) |
| 18 | Both comparisons disagree (full mode only) |

On exits 16–18, only the two limit fields and two override flags go to
stderr. There is no final configuration check or snapshot on stdout. See
the [second comparison](../../../docs/archive/research/standalone-charge-control.md#phase-122-conflicting-override-flags).
On full-mode success the two configuration checks use the same client and
cannot guarantee an atomic snapshot. The saved value and the two status
limits are reported separately. In particular, 100% and disabled remain
distinct. Saved-only agreement cannot fill in the fields the full
comparison rejected, and the full comparison cannot be replaced by it.
