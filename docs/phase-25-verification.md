# Phase 25: History conflict recovery on macOS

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

This tests a specific replacement conflict. See the [save guard limits](history-v2.md#changes-to-history-while-clot-is-open-0121)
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

The [extended stability plan](compatibility-security.md#73-extended-supervised-stability-test-plan-proposal-requires-fresh-approval)
remains open. It includes owner-assisted sleep/wake and adapter cycles
and longer checks at different System Load intervals. Accessibility actions
covered control labels and responses; keyboard-only navigation, VoiceOver,
notification delivery and login registration were outside this session.
