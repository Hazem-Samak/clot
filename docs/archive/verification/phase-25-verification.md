> **Historical record.** This document describes earlier builds and trials. Use [current charging and recovery guidance](../../charge-management.md) and [current tests](../../testing.md) for development. Links below refer to the [preserved source](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/phase-25-verification.md).

# Phase 25: History conflict recovery and passive monitoring on macOS

On 27 December 2026, the 0.12.1 (121) preview at `1460073` detected a
replacement History file while it was running. Two refreshes left the
replacement intact. After relaunch, Clot kept the replacement's readings
and resumed saving. This session predates the Phase 26 performance changes.

## Setup

One Mac16,12 running macOS 27.3 (26C62), arm64. The test used an ad-hoc
signed copy with a unique bundle ID, separate preferences and its own
Application Support directory. The initial v2 file contained three synthetic
charging readings. Clot added live readings. The menu and macOS reported
80% on external power. The popover showed “Not charging” and a saved
80% limit with editing disabled. No charge settings, notification permissions
or login items were changed.

## What happened

1. Welcome advanced, went back and reached page five. Get Started closed
   the window and persisted completion.
2. History showed the initial 45% low and the current 80% level. The range
   and metric controls responded across all four ranges and both charts.
   Previous and Next selected recorded columns. Navigation alone left the
   file unchanged.
3. A second writer replaced the 268-byte file with a valid file of the same
   size and a different inode. It changed the first reading to 44% and
   recomputed the checksum. After each Refresh, the footer said
   “Saved History file changed on disk.” The accessibility text explained
   that new readings stayed in memory. The replacement's SHA-256 digest
   stayed the same after both refreshes.
4. Five normal quit/relaunch cycles retained the 44% reading. Each launch
   wrote a new file with a valid v2 length and checksum and mode `0600`.
   Welcome stayed closed at startup. No `ClotLimit` process remained at
   the quit checks.
5. Settings → Welcome reopened page one. Skip returned to Settings.
   Battery Info reported saved History and insufficient recent on-battery
   data for a runtime estimate.

This tests a specific replacement conflict. See the [save guard limits](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/history-v2.md#changes-to-history-while-clot-is-open-0121)
for in-place edits, concurrent writers and the separate Clear operation.

## Short resource samples

Each row covers 13 process samples five seconds apart on AC, with the display
awake. CPU time is cumulative process time at the two endpoints. RSS is
resident memory. The rows come from different launches with different
windows visited, so their difference cannot establish a memory trend.

| State | CPU readings | CPU time change | RSS range (KiB) | Threads | Observed file replacements |
| --- | ---: | ---: | ---: | ---: | ---: |
| Popover open, default 5 s interval | 0.0% | 0.01 s | 88,656–88,704 | 5 | 0 |
| All windows closed after Settings and Battery Info | 0.0% | 0.00 s | 108,016 | 5 | 0 |

No helper was present at the sample points. Sampling can miss short-lived
processes and intermediate writes. CPU readings are rounded. Energy use
and wakeups were not measured.

## 12-hour passive baseline

**Accepted on 28 December 2026 for preview 0.12.1 (121) at `1460073`.**
The isolated process returned four one-minute samples with Clot’s windows
closed. The last sample ended at 22:12:42 EET on 27 December. This baseline
covers the sampled windows on one Mac. It does not establish continuous
uptime, leak freedom or the performance of later revisions.

The passive run began at 10:11 EET on 27 December, after the final relaunch.
The table uses the saved checkpoint summaries. Each CPU time pair shows
the process’s cumulative counter at the start and end of that window.
RSS is resident memory.

| Checkpoint | Window (EET) | Sampled CPU | CPU time (s) | RSS (KiB) | Threads | History size (bytes) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1 h | 11:11:42–11:12:42 | 0.0% | 1.02 → 1.03 | 90,032 | 6 | 344 |
| 4 h | 14:11:42–14:12:42 | 0.0% | 2.95 → 2.95 | 84,560–84,576 | 5 | 496 |
| 8 h | 18:11:42–18:12:42 | 0.0% | 3.98 → 3.98 | 39,008–39,136 | 5 | 572 |
| 12 h | 22:11:42–22:12:42 | 0.0% | 6.25 → 6.25 | 53,072–57,184 | 4 | 1,028 |

All sampled CPU percentages rounded to 0.0%. The final 6.25 seconds include
startup. Every window completed without an interruption, observed helper
process or observed History file replacement. History grew between windows.
Sampling can miss brief processes, writes and activity between observations.
The checkpoints did not measure energy, idle wakeups or battery temperature.

### Separate battery observations

On the same Mac that evening, a read-only sensor check at 21:20 EET
returned 25 °C. At 21:25 the manual limit registrations agreed at 80%,
and the battery reading showed 80% on AC with charging stopped. These
were separate spot checks. They do not establish battery conditions at
22:12 or throughout the run.

### Why the record ends at 12 hours

The owner reported closing the lid. The 16- and 20-hour checks, scheduled
for 02:11 and 06:11 EET on 28 December, both ran late at 08:57 and returned
no measurements. At 08:58 the isolated process was absent and its temporary
directory, including the sampler and local log, was missing. The saved
checkpoint summaries survived separately. We paused the remaining 24-hour
check because the original session could no longer be sampled.

The evidence cannot establish when or why the process ended, whether it
crashed or why the directory disappeared. Lid closure alone does not
explain those findings. **The 24-hour test remains incomplete.** No
supervised sleep/wake or adapter cycle was verified in this run.

The [extended stability plan](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/compatibility-security.md#73-extended-supervised-stability-test-plan-proposal-requires-fresh-approval)
remains open. It includes owner-assisted sleep/wake and adapter cycles
and longer checks at different System Load intervals. Accessibility actions
covered control labels and responses; keyboard-only navigation, VoiceOver,
notification delivery and login registration were outside this session.
