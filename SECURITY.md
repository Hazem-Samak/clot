# Security and privacy

Clot is distributed as [source](https://github.com/Hazem-Samak/clot) for Apple silicon.

## Reporting a problem

Report vulnerabilities privately through GitHub: open the repository's
[Security → Report a vulnerability](https://github.com/Hazem-Samak/clot/security/advisories/new)
(private vulnerability reporting is enabled for this repository). If the
advisory form is unavailable, open a minimal public issue asking the maintainers
for a private contact before sending sensitive details.
Keep exploit details, serial numbers, battery identifiers, personal
paths and raw logs out of public issues.

Please include the build variant, macOS version, hardware model, a minimal reproduction
with synthetic input, and what changed unexpectedly. For an uncertain charge-limit
change, check **System Settings → Battery → Charging** before taking further action.
Please don't repeat a real write to reproduce a bug.

## Data on this Mac

Monitor and the CLI use public power APIs without saved readings, a helper
or administrator access. Neither app sends telemetry. The build wrapper can
download a pinned compiler; use `--offline` to require an installed copy.

Preview stores display, alert and schedule preferences locally. Custom Power
Flow readings can refresh every five seconds. The five-minute chart stays in
memory. Notification content may appear on a lock screen. macOS may deliver
scheduled reminders while Clot is closed. Disable reminders before removal.

Under `~/Library/Application Support/local.clot.menubar.preview10/`:

| File | Lifetime |
| --- | --- |
| `history.bin` | Up to 30 days of summaries; v2 maximum 656,672 bytes. |
| `history.v1.bin` | Private rollback copy created on a v1 upgrade. Can outlast the rolling window. |
| `review.pending` | Empty marker for a potentially interrupted charge review. Survives relaunch and Clear History. |

History uses a private directory and files (0700/0600). The decoder rejects
unsupported or damaged inputs. An unsafe path, failed restore or conflicting
save can pause persistence. Export unsaved readings before quitting. CSV
exports are separate files: review them before sharing. **Clear History**
removes the backup first and can delete another copy's changes. It leaves
exports and the review marker alone. See [upgrade and rollback](docs/history-v2.md#upgrade-and-downgrade-release-warning).
File checks cannot protect against every same-user edit or a compromised Mac.

## Charging and permissions

Only Preview bundles the unprivileged limit panel and registration reader.
The panel depends on private macOS behavior restricted to the tested host.
A confirmed setting can persist after quit. Reopen the popover on the
same power source to verify the saved value. On AC, Preview also requires
matching macOS registration.
One explicit [Sailing confirmation](docs/charge-management.md#automatic-sailing-on-ac)
can authorize two saved-limit changes on AC. Stop revokes future requests.
It leaves the last setting in place, and a pending change may still complete.
An uncertain reply can mean that a change took effect. The read-only
comparison in the recovery guide never clears the marker. Check Battery
Settings before acknowledging the warning. Avoid retrying or deleting
the marker. Follow the
[recovery guide](docs/charge-management.md#if-a-change-is-unconfirmed).

Treat unexpected prompts, elevation, changes without confirmation, identifier
leaks, cross-target imports and loss of user data as security issues. Neither
app installs an administrator service. See [support and open risks](docs/compatibility-security.md).
