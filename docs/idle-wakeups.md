# Sample Clot’s idle wakeups on macOS

This optional check uses the `IDLEW` column from macOS `top` for one
already running Clot process. It can help investigate background work
while the menu is closed. It does **not** measure watts, joules, battery
drain, system sleep/wake cycles or every timer event. It excludes any
separate helper process. No elevated privileges or extra permissions
are needed.

Add `--resources` to compare process CPU and memory with Power Flow
closed and open. The default mode reports idle wakeups only.

## During a supervised run

1. Use a separately approved test session. Record the source commit,
   build variant, macOS version, power source and whether the menu is
   open. Let the process settle. Keep it separate from the Phase 25 passive run.
2. In Activity Monitor, identify the PID for the copy you’re observing.
   Confirm its location in Finder. From the repository root, run the
   following, replacing both arguments with the actual PID and absolute
   app path. You can drag the app from Finder into Terminal for the path.

   ```sh
   ./docs/fixtures/sample-idle.sh 1234 "/Applications/Clot.app"
   ```

3. Leave the Mac awake and the app in the same state for about a minute.
   The script checks the PID, executable path and start time at the
   endpoints. It never starts, stops or sends commands to Clot. It
   doesn't read History or preferences. It discards raw system
   summaries and prints only aggregate counts on success.

   ```text
   samples=12 idle_wakeups=9 peak_interval=3
   ```

   This **illustrative** result means nine idle wakeups over twelve
   intervals, with at most three in any one interval. Zero means the
   counter reported zero during that window. It doesn't establish that
   the app did no work.

Discard a run if the Mac slept, the process changed, another interaction
interrupted it or the check exits unsuccessfully. Record unsupported
output as **unavailable**. Keep paths, process IDs and raw logs private.
For comparisons, repeat with the same conditions, sample length and
refresh setting. Investigate reproducible differences across multiple
runs. There is no universal pass threshold.

## Measuring CPU and memory with `--resources`

Use the same supervised setup and pass `--resources` before the PID:

```sh
./docs/fixtures/sample-idle.sh --resources 1234 "/Applications/Clot.app"
```

A successful run prints the wakeup aggregates plus separate CPU and
memory aggregates:

```text
samples=12 idle_wakeups=9 peak_interval=3 cpu_percent_avg=1.25 cpu_percent_peak=4.50 memory_mib_avg=45.67 memory_mib_peak=46.00
```

In this **illustrative** result:

- `samples`, `idle_wakeups` and `peak_interval` are the same idle
  wakeup metrics as the default mode. `peak_interval` is the highest
  idle wakeup count in one interval.
- `cpu_percent_avg` and `cpu_percent_peak` are the average and highest
  `top` `%CPU` readings over the twelve measured intervals. In delta
  mode `%CPU` covers usage since the previous sample. A multithreaded
  process can exceed 100%.
- `memory_mib_avg` and `memory_mib_peak` are the average and highest
  `top` `MEM` physical memory footprint readings over the twelve
  measured samples, converted to MiB using 1024-based units. Memory is
  a point-in-time reading. The parser ignores a trailing `+` or `-`
  change indicator on `MEM`.

For a supervised comparison, collect a minute with the popover and
Power Flow closed. Open Power Flow, close the popover, allow the graph
to settle and repeat. Keep the power source, workload and refresh
setting fixed. Repeat in reverse order to check for drift. Record a
failed sample as **unavailable**. The script prints no partial metrics.

## How the check works

`top -c d` reports deltas between samples. The script requests 13 samples
five seconds apart and drops the first row, which has no preceding
interval. In the default mode it requests `-stats pid,idlew` and expects
one matching `PID IDLEW` row per sample. With `--resources` it requests
`-stats pid,idlew,cpu,mem` and expects one matching `PID IDLEW %CPU MEM`
row per sample. Only the baseline may use `?` for CPU. The parser
requires a nonnegative decimal CPU percentage for each interval and
memory units of `B`, `K`, `M`, `G` or `T`. An unsupported header or
malformed row invalidates the run. A wall-clock check accepts 59–65 seconds to allow
scheduling and timestamp rounding. Short interruptions can still escape
detection.

Other macOS versions may format the columns differently or lack these
counters. The sampler is separate from Clot and the builds.
Run the parser tests without observing any processes:

```sh
./docs/fixtures/test-idle-wakeups.sh
```

## What we verified

On macOS 27.3 (26C62), two disposable test processes ran side by side
for 61 seconds. One waited for a signal. The other scheduled a timer
every 40 ms. Both used the same `top` command and sampling window.

| Synthetic process | Idle wakeups over 12 intervals | Highest interval |
| --- | ---: | ---: |
| Waiting for a signal | 0 | 0 |
| Repeating timer | 247 | 50 |

Some intervals with a running timer still reported zero idle wakeups.
The counts depend on the rest of the system and cannot be used to infer
timer frequency. These observations verify the sampling method on one
Mac. No Clot instance was sampled in this experiment.

The `--resources` parser has synthetic coverage only. The CPU and
memory columns still need a supervised trial on the target macOS build.
