# History format v2 (archived legacy Preview store)

> **Archived historical record.** This note documents the retired Preview v1/v2
> 30-day history store and its benchmark lineage. Current Clot Basic and Clot
> Pro use the `CLOTPH01` v1 rolling 24-hour codec in
> `menubar/pro/pro_history_model.blood` and `menubar/pro/pro_storage.m`; the
> legacy benchmark scripts under `menubar/benchmarks/` were removed.

This note closes the offline Phase 14 History v2 verification gaps: downgrade
rejection fixture coverage, safe v1 upgrade coverage, and a repeatable release
benchmark of the v2 codec. The coverage and benchmark sections here are
synthetic and offline. This note documents the legacy v2 History format and
codec lineage; current Clot Basic and Clot Pro persist a 24-hour, 288-bucket
rolling store in `menubar/pro/pro_history_model.blood` and
`menubar/pro/pro_storage.m` under `local.clot.menubar.basic` or
`local.clot.menubar.pro`, with no automatic `history.v1.bin` backup. The [Phase 20 session](verification/phase-20-verification.md)
checked a synthetic v1 upgrade, private backup and v2 restore on one Mac
using a separate bundle ID; a later [follow-up](verification/phase-20-verification.md#follow-up-damaged-and-unsupported-history)
covered damaged and unknown-format files. Format details
and storage/clearing guidance are in
[menubar/README.md](../../menubar/README.md#saved-history);
the codec contract is in
[pro_history_model.blood](../../menubar/pro/pro_history_model.blood) and
[pro_storage.m](../../menubar/pro/pro_storage.m).

## Offline downgrade and upgrade coverage

The Pro model and runtime suites cover this codec lineage, including these two
migration cases:

- **v2 rejected by a representative v1-only reader gate.** A realistic v2
  fixture written by the current encoder (5 battery buckets with charging,
  discharging and neutral flags, 3 load buckets and 3 capacity buckets,
  316 bytes) is decoded correctly by the current codec and rejected by a
  test-side representative v1-only gate. v2 stores with no capacity records and
  the empty v2 store are rejected too, and a genuine v1 fixture is accepted by
  the same gate as a baseline. The gate mirrors documented v1 constraints
  (magic, version 1, zero reserved field, no capacity section, charging-only
  flags 0/1, exact framing and CRC). It is **not the original 0.11.9 binary**;
  no live downgrade has been exercised.
- **Safe v1 upgrade.** A v1 fixture is accepted by the gate and current decoder,
  restores battery and load History with empty capacity and
  `discharging = false`, and re-encodes as v2 on the next save. New capacity
  data then accumulates and persists in v2, the upgraded store is rejected by
  the v1-only gate, and battery/load records remain intact.

The offline storage and protection suite in
[test_pro_storage.m](../../menubar/pro/tests/test_pro_storage.m) covers private
directory and file permissions, checked atomic saves, external-change
conflict detection, clear and fail-closed recovery markers for the current
editions. Legacy v1/v2 migration behavior was exercised by the retired
Preview fixtures. See [Development and verification](../../CONTRIBUTING.md#development-and-verification)
for current test counts.

Run the scoped offline suite with `./menubar/build.sh --test` (development and
release). Never run unfiltered `blood test` at the repository root.

## v2 codec benchmark

### Method

The retired standalone script `menubar/benchmarks/history_v2.sh` was opt-in and not staged by the app build or test suite.
It checks the pinned Blood version, builds only in a temporary directory with offline
environment settings, removes the temporary directory on exit, and never
touches the real History file, Application Support, Downloads, hardware,
AppKit/IOKit, network or user data. The harness
(the retired `menubar/benchmarks/history_v2_bench.blood` harness) uses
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
  symbols. The Phase 19 harness adds a third timed loop of 1,000 in-place
  decodes through `decode_history_store_into` into one reused snapshot
  (`decode_into_ns` in the output) and hashes that result too; the Phase 14
  table below predates that extra loop, and the paired Phase 19 section below
  reports both decode paths from the revised harness.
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
[phase-13-verification.md](verification/phase-13-verification.md) used a separate harness
and is not a direct comparison.

## Phase 19 copy and performance revision (26 December 2026)

This revision adds in-place reset helpers and `decode_history_store_into` (clears the reused
snapshot; fails closed), preserving History format, codec results and the 33 store tests
(extended with assertions). The production restore path uses the in-place decoder through
`history_state_and_decode` (`history_protection.blood`/`history_io.blood`). The benchmark
times and FNV-1a verify both decode paths.

**Method.** Pre-change and revised release binaries were built offline with Blood 0.0.22 and run
alternately 7 times each (Apple silicon arm64, macOS 27.3, 26 December 2026). Each run performs
20 warmup and 1,000 timed operations per path on the same deterministic 30-day store (8,640
buckets per section, 656,672 bytes); values are median µs/op (range). Returning decode retains
two rotating slots while in-place decode reuses one, so slot handling also differs.

| Path | Baseline median µs/op (range) | Revised median µs/op (range) | Change |
| --- | ---: | ---: | ---: |
| Encode (`encode_history_store`) | 230.5 (221.0–234.2) | 230.2 (224.1–231.8) | unchanged code; within noise |
| Decode returning (`decode_history_store`) | 325.2 (319.4–330.2) | 320.9 (315.6–324.6) | about 1.3% lower |
| Decode in place (`decode_history_store_into`) | not present | 310.6 (304.4–314.7) | 4.5% lower than baseline returning; 3.2% lower than revised returning |

Every run produced the same store size and hashes:
`encode_hash=13265688501108730349`, `data_hash=9622394141628532700`.

`blood lint` still reports the same **5** `large_copy_struct` advices (`CapacityHistory`
138,248 B, `History` 207,368 B, `HistoryData` 484,392 B, `LoadHistory` 138,248 B,
`RuntimeSession` 528 B), with no lint suppression configured. Blood 0.0.22
`Ptr.read`/`Ptr.read_at`/`MutPtr.write`/`MutPtr.write_at` require `T: std.Copy`,
`@derive(Copy)` requires every field to be `Copy`, and `menubar/pro/pro_history_model.blood`
accesses its calloc-backed `HistoryData` only through those calls. Removing `Copy` therefore
needs a transport/storage change in `history.blood` and `surface.blood`/`platform.blood`,
not an unsafe cast. Production FFI snapshot copies are outside this codec benchmark.

**Scope.** Offline, synthetic, in-memory codec measurements on one host and toolchain; they do
not cover file I/O, app startup, AppKit, hardware, UI, energy, live performance or the
remaining FFI copies.

## Earlier 0.12.1 benchmark

The retired `menubar/benchmarks/history_v2.sh --hotpaths` harness measured
observation, chart, CRC and codec timings with synthetic data. It reports total nanoseconds per
loop. These medians compare five release processes per version on the same
arm64 Mac (Blood 0.0.22, macOS 27.3). Both used the same benchmark, first
with the `dfd41ff` models and then with the optimized models. The 30-day
store holds 8,640 buckets per section. All reported hashes matched.

| Full-store operation | Calls/run | Before (µs/call) | After (µs/call) |
| --- | ---: | ---: | ---: |
| Encode | 500 | 230.5 | 199.6 |
| Decode, returning | 500 | 325.1 | 205.9 |
| Decode, in place | 500 | 316.1 | 194.1 |
| Capacity chart query | 200 | 8.0 | 6.2 |

This version used wider CRC tables for long inputs and tracked duplicate
buckets in separate bounded tables. Capacity queries walk the ring directly.
Sparse encoding (72 buckets) varied from 13.1 to 13.4 µs/call in this
comparison. Timing varies by machine and load. These measurements exclude
disk I/O, UI rendering and energy use. The file format and immediate save
policy are unchanged.

## Phase 29 — History restore memory

Clot writes each section in chronological order. The decoder now detects
duplicate retained buckets in the destination ring itself: two different
buckets in the same 8,640-bucket window cannot occupy the same slot.
Expired and future records still undergo validation. If the discarded
bucket numbers in a section fail to increase strictly, the decoder checks
that whole section with a bounded table. This preserves compatibility with
unordered files and rejects duplicates even when neither copy is retained.

A full chronological v2 restore avoids three temporary tables of 16,384
four-byte entries each (192 KiB total). A native test enforces zero heap
allocations for the in-place decoder on ordered input. It starts with the
input bytes and output snapshot already allocated. This does not measure
app memory, disk I/O or energy consumption.

Median microseconds per in-place decode on Mac16,12, macOS 27.3, Blood
0.0.22 release. Seven alternating process runs per version, 20 warmups per
case. The full chronological input uses the retired `menubar/benchmarks/history_hotpaths_bench.blood` benchmark
fixture. The other inputs use synthetic v2 records with identical bucket
numbers across all three sections.

| Records per section | Decodes per run | Before (`7e08aec`) | After |
| --- | ---: | ---: | ---: |
| 8,640 chronological | 500 | 193.24 | 180.22 |
| 72 chronological | 5,000 | 10.34 | 10.24 |
| 8,640 reversed, all retained | 300 | 194.80 | 182.65 |
| 8,640 reversed, all expired | 300 | 187.78 | 197.48 |

Reversed, fully expired files cost about 10 µs more per decode because
every section needs a second pass. The normal writer produces ordered
sections. The file format, retention window and save policy are unchanged.

## Earlier 0.12.1 chart queries

The Phase 26 History window computes each active column once per repaint
for its bar, inspection button and navigation state. Only the visible
metric needs a summary. Previous and Next use the same snapshot and clock
reading to choose and paint a column, including at a five-minute boundary.
Each navigation action avoids a second 484,392-byte snapshot read.

Median microseconds per set of chart queries in a synthetic 30-day view:

| Occupied five-minute buckets | Battery before | Battery after | Power before | Power after |
| --- | ---: | ---: | ---: | ---: |
| 8,640 | 16.89 | 7.70 | 42.39 | 19.13 |
| 36 | 17.79 | 8.26 | 21.51 | 8.88 |
| 0 | 20.37 | 0.16 | 17.46 | 0.16 |

This comparison used a temporary Blood 0.0.22 release harness on Mac16,12,
macOS 27.3 (26C62), with the same synthetic data generator as the
retired `menubar/benchmarks/history_hotpaths_bench.blood` hot-path benchmark.
The sparse case used every 240th bucket. After a warm-up, five runs per
version each queried the summary, navigation, bars and inspection data
1,500 times per case, varying time and selection. Output hashes matched
`1460073` in all six cases. These timings exclude AppKit, disk I/O and
snapshot transfer. The standard benchmark script measures individual
queries separately.

## Changes to History while Clot is open (0.12.1)

The earlier build remembered one file path and its state in memory. A
successful restore or save records the file's device, inode, mode, owner,
group, link count, size and modification time (nanoseconds). A missing
restore or successful Clear records that Clot expects no file.

For an ordinary save, `clot_history_save_checked` checks this state before
writing and again just before publishing the temporary file. It checks the
entry relative to the open parent directory without following the final
symlink. An existing destination must still be a single-link regular file.
For an absent destination, `RENAME_EXCL` also prevents replacing a file
created after the last check. The v1 upgrade keeps its separate CRC and
backup requirements and rechecks the v1 file before publishing v2.

- A mismatch (`-12`) pauses saves for this session. Monitoring continues.
  To keep unsaved readings, **Export CSV…** from Battery Info before quitting.
  Close other copies, check the saved files and relaunch to load from disk.
  Clot does not merge two sessions. **Clear History…** deliberately removes
  both named entries, even if another copy changed them.
- An untracked path (`-13`) cannot be saved. Ordinary I/O errors keep the
  previous baseline and retry on the next accepted reading.
- These metadata checks detect common accidental changes. A same-size edit
  that preserves the modification time and all other checked metadata can
  escape detection. Another writer can also race the last check and rename
  of an existing file, or replace a parent directory. Run one copy at a time.

## Upgrade and downgrade release warning

The 0.12.0 instructions below also apply to 0.12.1. Both use format v2.

### Upgrade: v1 (0.11.8 / 0.11.9) → v2 (0.12.0)

The v2 decoder reads v1 at launch, restores battery and power History with no
capacity data and `discharging = false`, and re-encodes the file as v2 on the
next save; capacity History starts accumulating only from the upgrade onward.
Before that first v2 save, Clot creates one new private fixed sibling backup,
`history.v1.bin` (mode 0600, same Application Support folder), preserving the
exact original v1 bytes with an atomic no-clobber publish. The upgrade requires
the original `history.bin` still present and matching v1 header, framing and
CRC validation (equal to the header CRC carried from restore) plus a private
backup. A missing, changed or invalid original, or a conflicting backup entry
at that path (for example a different file, symlink or directory), blocks
migration: the save fails safely and leaves `history.bin` and the existing
backup entry untouched. The backup may outlast the rolling 30-day active
`history.bin` (max 656,672 bytes) until **Clear History…** or manual removal.

A missing `history.bin` starts empty normally. A failed restore is distinct:
the original file is left untouched and saves are blocked while new readings
continue in memory only, until relaunching retries restoration or **Clear
History…**. Clear History removes any Clot-made backup first and stops if it
cannot be removed (preserving `history.bin`), then attempts `history.bin`; a
failed main removal may leave only `history.bin`, and exported CSV files are
left in place. Do not hand-edit the file: malformed, truncated or
unknown-version input fails closed.

### Downgrade: v2 (0.12.0) → v1-only (0.11.8 / 0.11.9)

**Release warning: back up the v2 `history.bin` before downgrading.** A
v1-only build rejects the version 2 file (fail closed), starts with empty
History, and writes a fresh v1 file on its next save that overwrites the v2
store. v2 History — including capacity records and discharging flags — is
lost unless the exact v2 file is kept and restored after returning to 0.12.0.
The automatic `history.v1.bin` backup contains only the original v1 bytes and
cannot restore newer v2-only readings; copy the v2 file aside before
downgrading. The backup may outlast rolling History until **Clear History…**
or manual removal.

Instructions:

1. Quit 0.12.0.
2. Copy `history.bin` from
   `~/Library/Application Support/local.clot.menubar.preview10/` (historical
   Preview builds) or `local.clot.menubar.basic` / `local.clot.menubar.pro`
   (current editions) to a private backup location. **Export CSV…** can also
   write a readable aggregate CSV, but the binary copy is the exact rollback.
3. Keep the v2 `history.bin` aside before launching a v1-only build so the old
   build cannot overwrite it on its next save; the old build starts empty and
   writes a fresh v1 file. To roll back to the original v1 History instead, quit
   Clot, move the v2 `history.bin` aside, copy `history.v1.bin` over
   `history.bin`, and move or delete any old `history.v1.bin` that no longer
   matches the v1 file you plan to upgrade later (an existing differing backup
   blocks migration).
4. To return to 0.12.0: quit the old build first, replace `history.bin` with
   the backed-up v2 file, and relaunch 0.12.0. Keep the v1 file separately if
   you need it. A v1-only build cannot read a v2 file; restoring the backup
   while the old build is running risks it being overwritten.

**Clear History…** removes any Clot-made `history.v1.bin` backup first and
stops if it cannot be removed (preserving `history.bin`), then attempts
`history.bin`; a failed main removal may leave only `history.bin`. On success
it also clears in-memory History, leaving exported CSV files and other manual
backups until you delete them. See
[menubar/README.md](../../menubar/README.md#saved-history) for clearing
details. The live session covered successful export, restart and clearing,
and a [follow-up](verification/phase-20-verification.md#follow-up-damaged-and-unsupported-history) covered damaged and unknown-format
files. Long-term persistence, backup conflicts and other recovery faults still
need live verification.
