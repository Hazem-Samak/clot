# History format v2 — offline verification, benchmark and upgrade/downgrade notes

This note closes the offline Phase 14 History v2 verification gaps: downgrade
rejection fixture coverage, safe v1 upgrade coverage, and a repeatable release
benchmark of the v2 codec. Everything here is synthetic and offline. It is not
live app, UI, hardware or persistence verification. Format details and
storage/clearing guidance are in [menubar/README.md](../menubar/README.md#saved-history-0118);
the codec contract is in [history_store.blood](../menubar/popover/history_store.blood).

## Offline downgrade and upgrade coverage

[history_store_tests.blood](../menubar/popover/history_store_tests.blood) now
has **33 tests** (up from 31), including two new cases:

- **v2 rejected by a representative v1-only reader gate.** A realistic v2
  fixture written by the current encoder (5 battery buckets with charging,
  discharging and neutral flags, 3 load buckets and 3 capacity buckets,
  316 bytes) is decoded correctly by the current codec and rejected by a
  test-side representative v1-only gate. v2 stores with no capacity records and
  the empty v2 store are rejected too, and a genuine v1 fixture is accepted by
  the same gate as a baseline. The gate mirrors documented v1 constraints
  (magic, version 1, zero reserved field, no capacity section, charging-only
  flags 0/1, exact framing and CRC). It is **not the original 0.11.9 binary**;
  no live downgrade or upgrade in a running app has been exercised.
- **Safe v1 upgrade.** A v1 fixture is accepted by the gate and current decoder,
  restores battery and load History with empty capacity and
  `discharging = false`, and re-encodes as v2 on the next save. New capacity
  data then accumulates and persists in v2, the upgraded store is rejected by
  the v1-only gate, and battery/load records remain intact.

Run the scoped offline suite with `./menubar/build.sh --test` (development and
release). Never run unfiltered `blood test` at the repository root.

## v2 codec benchmark

### Method

Run:

```sh
./menubar/benchmarks/history_v2.sh
```

The standalone script is opt-in and not staged by the app build or test suite.
It guards Blood 0.0.22, builds only in a temporary directory with offline
environment settings, removes the temporary directory on exit, and never
touches the real History file, Application Support, Downloads, hardware,
AppKit/IOKit, network or user data. The harness
([history_v2_bench.blood](../menubar/benchmarks/history_v2_bench.blood)) uses
only the pure codec and pure models.

- **Input:** deterministic synthetic full 30-day store with 8,640 occupied
  five-minute buckets in each section (battery, load, capacity), ring wrap,
  charging/discharging/neutral flags, load aggregates and capacity values.
  Current v2 encoding is exactly **656,672 bytes** (32-byte header +
  8,640 × 76 payload bytes).
- **Build:** `blood build --release`, Blood 0.0.22, offline settings.
- **Measurement:** 5 separate process runs; each run performs 20 warmup
  iterations and 1,000 timed full encodes and 1,000 timed full decodes using
  the monotonic `std.perf.now_ns()` timer. The timed loops retain encoded
  buffers in 8 rotating slots and decoded `HistoryData` values in 2 rotating
  slots. After timing, the last retained encoded bytes and decoded fields are
  FNV-1a hashed and compared with the source snapshot; a mismatch fails the
  run. The script also rejects any reference to `clot_history_` file-bridge
  symbols.
- **Host:** Apple silicon (`arm64`), macOS 27.3 (26C62), Blood 0.0.22,
  26 December 2026, offline development host.

### Results

First invocation (5 process runs; total time for 1,000 operations and average
per operation):

| Run | Encode total | Encode µs/op | Decode total | Decode µs/op |
| --- | ---: | ---: | ---: | ---: |
| 1 | 256.582 ms | 256.6 | 371.343 ms | 371.3 |
| 2 | 332.606 ms | 332.6 | 392.970 ms | 393.0 |
| 3 | 270.121 ms | 270.1 | 401.199 ms | 401.2 |
| 4 | 258.208 ms | 258.2 | 372.048 ms | 372.0 |
| 5 | 262.821 ms | 262.8 | 382.498 ms | 382.5 |
| **Median** | **262.821 ms** | **262.8** | **382.498 ms** | **382.5** |

A second invocation reproduced the same size and hashes with median
**261.9 µs/op encode** (range 254.2–319.7) and **396.2 µs/op decode** (range
350.2–401.5). Individual runs vary with host load; report medians.

Verified hashes on every run: `encode_hash=13265688501108730349`,
`data_hash=9622394141628532700`.

**Limitations:** this is an offline microbenchmark of the pure codec only. It
excludes file I/O, `fsync`/`rename`, app startup, AppKit, hardware battery
and capacity reads, UI work and energy use. It is synthetic in-memory data on
one host/toolchain and does not prove live app performance, memory behavior or
persistence; the older v1 benchmark in
[phase-13-verification.md](phase-13-verification.md) used a separate harness
and is not a direct comparison.

## Upgrade and downgrade release warning

### Upgrade: v1 (0.11.8 / 0.11.9) → v2 (0.12.0)

Safe and supported: the v2 decoder reads v1, restores battery and power History
with no capacity data and `discharging = false`, and the next accepted reading
rewrites the file as v2. Capacity History starts accumulating only from the
upgrade onward.

Instructions: quit Clot before changing builds; optionally copy
`~/Library/Application Support/local.clot.menubar.preview10/history.bin` to a
private backup location first; install/launch 0.12.0. Do not hand-edit the
file: malformed, truncated or unknown-version files fail closed to empty
History.

### Downgrade: v2 (0.12.0) → v1-only (0.11.8 / 0.11.9)

**Release warning: back up `history.bin` before downgrading.** A v1-only
build rejects the version 2 file (fail closed), starts with empty History, and
on its next accepted reading writes a fresh v1 file that overwrites the v2
store. v2 History — including capacity records and discharging flags — is
lost. This is fail-closed behavior, not corruption, and there is no automated
v2→v1 downgrade.

Instructions:

1. Quit 0.12.0.
2. Copy
   `~/Library/Application Support/local.clot.menubar.preview10/history.bin`
   to a private backup location. `Battery Info… → Export CSV…` can also write
   a readable aggregate CSV, but the binary backup is the exact rollback.
3. Before launching a v1-only build, move the v2 `history.bin` out of the
   Application Support folder (or rely on your backup) so the old build cannot
   overwrite it on its next save. The old build will start empty and create a
   fresh v1 file.
4. To return to 0.12.0: quit the old build first, replace `history.bin` with
   the backed-up v2 file, and relaunch 0.12.0. Keep the v1 file separately if
   you need it. A v1-only build cannot read a v2 file; restoring the backup
   while the old build is running risks it being overwritten.

**Clear History…** in the app removes the saved file and in-memory History;
backups and exported CSV files remain until you delete them. See
[menubar/README.md](../menubar/README.md#saved-history-0118) for clearing
details. Live upgrade/downgrade persistence across relaunch still requires
supervised approval and has not been verified in a running app.
