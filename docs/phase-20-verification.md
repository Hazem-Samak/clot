# Phase 20: first launch and History on macOS

On 26 December 2026, the 0.12.0 (120) popover preview exited before showing
onboarding on `168a087`. The corrected build at `c340316` completed onboarding,
upgraded a disposable v1 file, and restored History after a clean quit and
relaunch. This was a short supervised session on one Mac16,12 running
macOS 27.3 (26C62).

## First-launch regression

`start_surface` can show onboarding before the first menu-bar click creates
a popover. The original `present_window` tried to animate that missing object.
A second launch captured `assertion_failed in clot:clot.present_window` at
`preferences.blood:95`. The v1 file remained unchanged.

The fix checks for a popover before disabling animation and dismissing it.
Window activation, Reduce Motion handling and presentation still run in both
cases. The [offline fixture](../menubar/popover/fixtures/window-presentation/)
builds the production function with fake services. Running it against the
pre-fix function reproduced the assertion (exit 101). Both development and
release runs passed with the fix, including the existing-popover case.

## Supervised checks

The test used a temporary, ad-hoc signed copy with a separate bundle ID,
its own preferences, a legacy display preference and a synthetic v1 file
containing three charging readings. Clot also read live battery data and
displayed the saved charge limit. No limit was changed.

| Check | Observation |
| --- | --- |
| Onboarding | All five pages opened. Back, Continue and Get Started worked. After one quit and relaunch, onboarding stayed closed. |
| Display | Opened the popover and Settings. Selected all three appearance choices and all three menu-bar modes. System appearance and icon-only display persisted. |
| Upgrade | The 116-byte v1 input survived byte for byte as `history.v1.bin` with mode `0600`. The first v2 file had a valid CRC, the original three records and a new battery reading. |
| Battery Info and export | Battery Info showed the seeded charging session. The private CSV in Downloads had 13 columns, five data rows and the three seeded levels in order. |
| History after relaunch | The v2 CRC still checked out and the chart showed the three seeded readings. Exercised 6H, 24H, 7D and 30D, Battery and Power, a column press and Refresh. |
| Clear History | Cancel kept both files. Confirming removed both, emptied the chart, preserved preferences and left the CSV checksum unchanged. A subsequent reading created a fresh `history.bin`. |

## Short resource samples

Each burst used seven `ps` readings five seconds apart and checked the
History file's inode and size. The open burst was on the first run after
onboarding. The closed burst was on the second run before opening a window.

| 30-second burst | Sampled CPU | RSS (KiB) | Process CPU time added | History file |
| --- | ---: | ---: | ---: | --- |
| Popover open, default 5 s interval | 0.0–0.3% | 95,872–96,064 | 0.05 s | Same inode, 192 bytes |
| Popover closed after relaunch | 0.0% | 53,376–53,552 | 0.02 s | One observed inode change, 268 bytes |

CPU percentages are rounded snapshots. An inode change indicates file
replacement; the samples cannot count writes between observations. These
bursts had different startup conditions and exclude UI interaction spikes.
They cannot establish long-term memory use, battery drain or energy impact.

## Scope and cleanup

Both corrected runs quit through the popover. No Clot or ClotLimit process
remained. The temporary apps, test preferences, History, export and captures
were removed. The regular preview's Application Support directory remained
absent. No raw readings, screenshots or exported files are included here.

Damaged files, conflicts and blocked saves remain covered by offline tests.
This session did not exercise the normal bundle identity, notification
delivery, login items, charge changes, sleep/wake, adapter transitions or
other Mac and OS combinations. The [extended stability plan](compatibility-security.md#73-extended-supervised-stability-test-plan-proposal-requires-fresh-approval)
requires separate approval. The [earlier 0.11.9 session](phase-13-verification.md)
records sleep/wake and reminder evidence for that build.
