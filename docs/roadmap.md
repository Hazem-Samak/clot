# Clot roadmap

Keep Monitor small and read-only. Build Preview into a free, private,
standalone battery manager. See the [feature guide](../menubar/README.md)
and [charging capability table](charge-management.md) for what ships.

## Next decisions

1. **Reliable charge control.** Validate [verification and recovery on both power sources](testing.md#supervised-charge-review)
   before widening the guarded AC change. The [75% trial](charge-management.md#monitoring-75)
   showed cutoff and manual recovery on one Mac. Validate Preview monitoring
   separately. Setting 75% in the app still needs a safe authorization path,
   crash recovery and repeatable independent checks. No automatic restore.
2. **Useful automation.** Keep guided sessions usable while investigating
   ownership, cancellation and OS-enforced expiry for a true one-time Top Up,
   pause/resume, thermal intervention and bounded discharge. Tie simulations
   to a concrete integration decision. Preserve manual controls when capability
   is uncertain.
3. **Daily use.** Evaluate Power Flow overhead, session timing, reminder
   delivery, sleep/wake, accessibility and a full 24-hour stability window.
   Record missed observations. See [idle wakeups](idle-wakeups.md).
4. **Compatibility.** Expand the [evidence matrix](compatibility-security.md)
   and obtain an independent security review before broader support claims.

Use [offline verification](testing.md) during development. Arrange physical
sessions separately. Distribution remains [source only](release.md).
Completed work lives in Git history; [archived trials](archive/README.md)
are evidence for specific revisions.
