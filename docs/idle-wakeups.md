# Sample Clot’s idle wakeups on macOS

This optional check uses the `IDLEW` column from macOS `top` for one
already running Clot process. It can help investigate background work
while the menu is closed. It does **not** measure watts, joules, battery
drain, system sleep/wake cycles or every timer event. It excludes any
separate helper process. No elevated privileges or extra permissions
are needed.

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

## How the check works

`top -c d` reports deltas between samples. The script requests 13 samples
five seconds apart and drops the first row, which has no preceding
interval. It expects one matching `PID IDLEW` row per sample. A missing
or malformed row invalidates the result. A wall-clock check accepts
59–65 seconds to allow scheduling and timestamp rounding. Short
interruptions can still escape detection.

Other macOS versions may format the columns differently or lack this
counter. The sampler is separate from Clot and the builds.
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
