#ifndef CLOT_PRO_STORAGE_H
#define CLOT_PRO_STORAGE_H

#include <stddef.h>
#include <stdint.h>

// Hardened local storage for Clot Basic / Clot Pro.
//
// Small per-user files live in one private app directory under
// ~/Library/Application Support/<safe-bundle-id>/ (fallback
// local.clot.menubar.basic or local.clot.menubar.pro):
//
//   history.bin                 persisted rolling telemetry history (Blood
//                               codec owns the byte format; this bridge only
//                               does safe POSIX I/O)
//   recovery.pending            zero-byte restart-surviving recovery marker
//   recovery.discharge.pending  zero-byte restart-surviving SMC
//                               discharge-release obligation marker (Pro)
//   .storage.lock               private 0600 advisory flock lock file
//   .control.lock               private 0600 kernel-backed transaction lock
//                               held for the lifetime of a live write
//                               transaction (kernel-released on crash)
//   .discharge.lock             private 0600 kernel-backed process-lifetime
//                               discharge-ownership lock held while this
//                               process owns an active SMC discharge
//                               obligation (kernel-released on crash)
//
// The directory is created 0700 (existing directories are never chmod'ed) and
// opened with O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW. Leaves are
// opened relative to that directory with O_NOFOLLOW and regular-file checks.
// No network, hardware, helper, keychain or privileged API is used here.
//
// Mutating history and recovery-marker operations are serialized between
// cooperating Clot processes with an advisory flock(LOCK_EX) on the private
// .storage.lock entry. Uncoordinated external writers cannot take that lock;
// they are detected through the metadata identity baseline recorded for
// history.bin.

#define CLOT_PRO_STORAGE_OK 0
#define CLOT_PRO_STORAGE_ERR_ARGUMENT (-1)
#define CLOT_PRO_STORAGE_ERR_TOO_LARGE (-2)
#define CLOT_PRO_STORAGE_ERR_OPEN (-3)
#define CLOT_PRO_STORAGE_ERR_NOT_REGULAR (-4)
#define CLOT_PRO_STORAGE_ERR_READ (-5)
#define CLOT_PRO_STORAGE_ERR_DIRECTORY (-6)
#define CLOT_PRO_STORAGE_ERR_WRITE (-7)
#define CLOT_PRO_STORAGE_ERR_RENAME (-8)
#define CLOT_PRO_STORAGE_ERR_CLEAR (-9)
// A marker was verified present on disk after an unlink/fsync failure: either
// an unlink refusal left the owned marker in place, or a failed post-unlink
// parent fsync recreated (restored) the marker and recorded its identity, and
// both the file fsync and parent-directory fsync were verified. Callers must
// treat the marker as durably persisted rather than missing.
#define CLOT_PRO_STORAGE_ERR_RESTORED (-10)
// A marker was recreated or already present on disk after a failed post-unlink
// parent fsync, but its file fsync or parent-directory fsync did not verify, so
// durability is not yet established. Callers must retry durability
// synchronization through clot_pro_recovery_sync_observed() (never by calling
// clot_pro_recovery_mark()).
#define CLOT_PRO_STORAGE_ERR_UNSYNCED (-11)
// A recovery marker was unlinked, the post-unlink parent-directory fsync
// failed, and rollback recreation also failed, so the marker is missing on
// disk (or a subsequent clear still observes that unrepaired local rollback
// loss while the marker is absent). Callers must re-arm publication through
// clot_pro_recovery_mark() while keeping recovery suspension latched until the
// marker is restored. An absent marker never satisfies acknowledgment while
// local rollback loss is unrepaired.
#define CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST (-12)

// Detailed read classifications (the popover uses the same numbering).
#define CLOT_PRO_STORAGE_READ_MISSING (-20)
#define CLOT_PRO_STORAGE_READ_UNREADABLE (-21)
#define CLOT_PRO_STORAGE_READ_SYMLINK (-22)

// Checked save refusal when the on-disk entry no longer matches the in-process
// baseline (changed, replaced, removed, hard-linked, or unexpected entry), or
// when another live Clot process owns the control transaction lock.
#define CLOT_PRO_STORAGE_ERR_CONFLICT (-30)

// Ordinary Pro write refusal because a durable recovery.discharge.pending
// obligation exists on disk (or a new discharge marker already exists).
#define CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31)

// This process's retained .discharge.lock was proven externally replaced, so
// its discharge ownership is lost. Returned by
// clot_pro_recovery_discharge_mark() and clot_pro_recovery_clear() without
// recreating recovery.discharge.pending until fresh ownership is established
// through clot_pro_recovery_discharge_adopt() == 1 or a successful
// clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, ...).
#define CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32)

// Explicit transaction modes for clot_pro_recovery_begin_tx.
#define CLOT_PRO_TX_ORDINARY 0
#define CLOT_PRO_TX_DISCHARGE_NEW 1
#define CLOT_PRO_TX_DISCHARGE_UPDATE 2
#define CLOT_PRO_TX_DISCHARGE_RELEASE 3

// Atomic adoption classifications for clot_pro_recovery_discharge_adopt.
#define CLOT_PRO_DISCHARGE_NONE 0
#define CLOT_PRO_DISCHARGE_ABANDONED 1
#define CLOT_PRO_DISCHARGE_LIVE_FOREIGN 2
#define CLOT_PRO_DISCHARGE_ERROR (-1)

// Live-owner classification error for clot_pro_recovery_state().
#define CLOT_PRO_RECOVERY_ERROR (-1)

// Test-only seam: when dir is an absolute path, all storage resolves directly
// under that directory (history.bin and recovery.pending live inside it) so
// offline tests never touch the real Application Support directory. Passing
// NULL or an empty string restores normal Application Support resolution.
void clot_pro_storage_set_test_dir(const char *dir);

// Test-only seam for deterministic directory-fsync failures in this bridge:
//   fail == 0: normal fsync behavior (succeeds).
//   fail > 0: fail the next `fail` calls to the directory fsync path with EIO,
//     decrementing the counter on each failed call. A value of 1 is a
//     one-shot failure (for example on the unlink fsync, allowing the
//     rollback-restore fsync to succeed).
//   fail < 0: persistent failure (every directory fsync call fails with EIO)
//     until reset to 0.
// Passing 0 restores normal fsync behavior.
void clot_pro_storage_set_test_fail_dir_fsync(int32_t fail);

// Test-only seam for deterministic directory-identity fstat failures in this
// bridge (the directory identity lookup used by clear/sync/record):
//   fail == 0: normal fstat behavior (succeeds).
//   fail > 0: fail the next `fail` calls with EIO, decrementing on each call.
//   fail < 0: persistent failure until reset to 0.
void clot_pro_storage_set_test_fail_dir_fstat(int32_t fail);

// Test-only seam for deterministic rollback marker-recreation failures:
//   fail == 0: normal creation behavior.
//   fail > 0: fail the next `fail` calls with EIO, decrementing on each call.
//   fail < 0: persistent failure until reset to 0.
void clot_pro_storage_set_test_fail_restore_create(int32_t fail);

// Test-only seams for deterministic marker identity lookup failures in this
// bridge (the post-creation marker fstat/fstatat paths used by mark/restore):
//   fail == 0: normal fstat/fstatat behavior (succeeds).
//   fail > 0: fail the next `fail` calls with EIO, decrementing on each call.
//   fail < 0: persistent failure until reset to 0.
void clot_pro_storage_set_test_fail_marker_fstat(int32_t fail);
void clot_pro_storage_set_test_fail_marker_fstatat(int32_t fail);

// Test-only seam: invoked inside the .storage.lock acquisition path right
// after openat + metadata validation and before flock, letting offline tests
// deterministically prove post-flock inode retry without sleep-based timing.
// Passing NULL restores normal behavior.
void clot_pro_storage_set_test_lock_hook(void (*hook)(int32_t stage));

// Returns "<app-dir>/history.bin" in a static buffer valid until process exit
// or the next clot_pro_storage_set_test_dir call. Returns "" (never NULL) when
// no path can be built. Never creates directories or files.
const char *clot_pro_storage_history_path(void);

// Safe bounded read of a regular non-symlink history entry. Returns the byte
// count (0..cap) on success, or a negative code:
//   -1 invalid argument, -2 oversize, -4 not regular, -5 read/fstat/close
//   failure or metadata changed during the read,
//   -20 missing entry/app folder, -21 unreadable/open failure,
//   -22 symlink at the leaf or app-directory component.
// On success (including 0 bytes) the in-process metadata baseline is recorded.
// A missing read records the tracked path as expected absent; other failures
// retain any previous baseline.
int64_t clot_pro_history_read_detailed(const char *path, uint8_t *out, size_t cap);

// Atomically replaces path with len bytes only when the on-disk entry still
// matches the tracked metadata baseline from the last read/save/clear. Returns
// 0 on success or a negative code; -30 means the destination or parent changed
// externally (destination untouched, baseline retained). Missing parent
// directories are created 0700 only when the baseline was expected-absent.
// Existing directories are never chmod'ed. Writes a private 0600 sibling temp
// file (O_EXCL|O_NOFOLLOW), fsyncs it, closes checked, publishes atomically,
// fsyncs the parent, and records the published metadata identity.
int64_t clot_pro_history_save_checked(const char *path, const uint8_t *bytes, size_t len);

// Safely unlinks history.bin relative to the O_DIRECTORY | O_NOFOLLOW app
// folder and resets tracking to expected-absent so subsequent checked saves
// work cleanly. Missing entries/folders return 0 idempotently. A symlinked app
// folder or a non-ENOENT unlink failure returns -9 and keeps prior tracking.
int64_t clot_pro_history_clear(const char *path);

// UTC wall-clock Unix epoch seconds, or 0 when the clock is unavailable.
int64_t clot_pro_wall_clock_s(void);

// Restart-surviving recovery marker (zero-byte regular 0600 non-symlink file).
//
// clot_pro_recovery_is_pending fails closed: returns 1 when the marker exists
// or on any error other than a positively missing app folder/marker; returns 0
// only when the marker is positively absent.
int32_t clot_pro_recovery_is_pending(void);

// Atomically creates or verifies the zero-byte regular 0600 non-symlink marker
// and fsyncs the parent directory. An existing entry is accepted only when it
// already has those exact properties. Validating a pre-existing marker does
// not replace this process's recorded observation identity; only a marker
// newly created by this call records the observed recovery identity. Unless
// this process already owns the active transaction (and/or .discharge.lock),
// acquires .discharge.lock non-blockingly first (refusing with -31 when a live
// foreign discharge owner exists), then .control.lock non-blockingly (refusing
// with -30), then .storage.lock, and releases the temporary locks before
// returning. Returns 0 when the marker is durably present on disk. A valid
// marker that exists on disk (newly created or pre-existing) whose file or
// parent-directory fsync did not verify is preserved on disk and returns
// CLOT_PRO_STORAGE_ERR_UNSYNCED (-11) so the caller retries durability through
// clot_pro_recovery_sync_observed() (never by republishing); a pre-existing
// marker on this path never replaces this process's recorded observation
// identity. When this process retains discharge ownership and the app directory
// vanished (ENOENT), returns CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31)
// without creating an empty directory, releasing .discharge.lock or latching
// ownership loss. Once a retained .discharge.lock has been proven externally
// replaced, returns CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32) without
// publishing recovery.pending. Returns another negative code on failure (for
// example -7 for an invalid or tampered entry).
int32_t clot_pro_recovery_mark(void);

// Verifies the marker is a zero-byte regular 0600 non-symlink single-linked
// file owned by the app directory owner, unlinks it and fsyncs the parent.
// Performs a lock-free preliminary lookup first: a positively missing app
// folder or marker clears any recorded observation and returns 0 without
// touching any lock. Clearing an existing marker requires a previously
// recorded matching identity in the same app directory from this process
// (recorded via state(), begin_tx(), mark() or a fsync rollback restore): if
// this process has no recorded observation (for example it was suspended by
// state()==2 or a -30/-31 refusal), belongs to another directory, or observed
// a different marker identity (a newer uncertain write replaced the previously
// observed marker), clear records the valid current identity and returns -30
// without touching any lock; a subsequent deliberate acknowledgment after
// inspecting the current state may clear it. An invalid marker entry returns
// -9 and is left untouched. Otherwise acquires .discharge.lock
// non-blockingly (unless this process owns the active transaction or
// .discharge.lock), then .control.lock non-blockingly (unless this process owns
// the active transaction), then .storage.lock. A live foreign discharge owner
// refuses with -30 without touching .control.lock. Under the storage lock,
// openat + fstat + fstatat must agree on the same inode and match the identity
// observed before lock acquisition; a mismatch leaves the newer marker
// untouched, records it, and returns -30. If the post-unlink parent fsync fails
// the marker is recreated (and its restored identity recorded) before releasing
// the lock and failure is returned. A verified durable restore after a failed
// post-unlink parent fsync returns CLOT_PRO_STORAGE_ERR_RESTORED (-10); a
// restored marker whose file or parent-directory fsync did not verify returns
// CLOT_PRO_STORAGE_ERR_UNSYNCED (-11) so the caller retries durability through
// clot_pro_recovery_sync_observed(); if rollback recreation fails after a
// successful unlink and failed post-unlink fsync, the marker is missing and
// CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST (-12) is returned so the caller re-arms
// publication through clot_pro_recovery_mark(). While unrepaired local
// rollback loss is latched for this process and app directory, any subsequent
// clear that finds the marker missing (preliminary or under-lock ENOENT) also
// returns CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST (-12), never 0, so a repeated
// acknowledgment cannot clear suspension before republication succeeds.
// While this process owns .discharge.lock, the same .storage.lock critical
// section revalidates immediately before unlinking recovery.pending that the
// named .discharge.lock still matches the retained descriptor and that
// recovery.discharge.pending still exists, is valid, and matches the exact
// identity this process last adopted or established; a replaced .discharge.lock
// fails closed with CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32), while an owned
// obligation marker that is missing, invalid, or unobserved fails closed with
// CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31), without unlinking
// recovery.pending; an inconclusive metadata lookup failure fails closed with
// -9 while preserving the live flock.
// Existing-marker mark/clear durability paths require both the marker's file
// fsync and the parent-directory fsync to verify. Missing app folder/marker
// returns 0 idempotently unless local rollback loss is latched (-12) or this
// process still retains discharge ownership (-31); any unsafe or invalid entry
// returns <0 and is left untouched.
int32_t clot_pro_recovery_clear(void);

// Retry durability synchronization for a recovery.pending marker whose file
// fsync or parent-directory fsync did not verify (for example a restored marker
// returned as CLOT_PRO_STORAGE_ERR_UNSYNCED, including a rollback-restored
// marker created while observed-identity recording failed). Tracks a dedicated
// durability target separate from the recorded acknowledgment identity so a
// verified-sync pass never adopts a replacement marker. Never creates the app
// directory or the marker. Opens the hardened app directory without creating
// anything; if the app folder is missing it clears stale sync/observation
// state and returns 0. When neither a pending sync target nor a recorded
// observation matches this process and directory, returns 0 without touching
// locks. A lock-free preliminary fstatat then returns 0 without touching any
// lock when the marker is already gone (acknowledged by another process) or
// when a different marker identity is present (clearing only the pending sync
// target and leaving the recorded observation untouched). Otherwise it follows
// the universal lock order .discharge.lock (LOCK_NB) -> .control.lock
// (LOCK_NB) -> .storage.lock (LOCK_EX), skipping locks already owned by this
// process (returning -31/-30 on EWOULDBLOCK), re-opens and validates
// recovery.pending under the storage lock, and requires the same marker
// identity before syncing file and directory. Returns 0 when the marker is
// absent, different from the tracked marker, or verified durable; returns
// CLOT_PRO_STORAGE_ERR_UNSYNCED (-11) when the file or directory fsync still
// fails; returns another negative code on lookup (including directory identity
// fstat), lock, or validation failure.
int32_t clot_pro_recovery_sync_observed(void);

// Companion restart-surviving SMC discharge-release obligation marker
// (recovery.discharge.pending, same hardened zero-byte 0600 non-symlink rules).
//
// clot_pro_recovery_discharge_is_pending fails closed: returns 1 when the
// marker exists or on any lookup error other than a positively missing app
// folder/marker; returns 0 only when positively absent.
int32_t clot_pro_recovery_discharge_is_pending(void);

// Atomically creates or verifies recovery.discharge.pending under the storage
// lock and fsyncs the parent directory. Unless this process already owns
// .discharge.lock, acquires it non-blockingly first (refusing with -31 when a
// live foreign discharge owner exists) and releases it before returning.
// Returns 0 on success, <0 on failure. When this process retained discharge
// ownership (.discharge.lock) and the app directory vanished (ENOENT), returns
// CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31) without creating an empty
// directory or releasing the lock. Once this process's retained
// .discharge.lock was proven externally replaced, refuses with
// CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32) without touching locks or
// recreating recovery.discharge.pending until fresh ownership is established
// through clot_pro_recovery_discharge_adopt() == 1 or a successful
// clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, ...).
int32_t clot_pro_recovery_discharge_mark(void);

// Verifies and clears recovery.discharge.pending with the same inode-checked,
// flock-serialized, fsync-rollback semantics as clot_pro_recovery_clear,
// including the .control.lock live-transaction refusal (-30) and the
// .discharge.lock live-owner refusal (-30). The clear is always bound to an
// observed marker identity: inside an active discharge transaction that
// captured recovery.discharge.pending it must match the transaction's exact
// recorded (st_dev, st_ino); standalone clears capture the marker identity
// with a lock-free fstatat before locking. An external replacement is never
// unlinked and returns CLOT_PRO_STORAGE_ERR_CONFLICT (-30); inside the
// transaction this leaves g_tx.discharge_cleared unset and keeps
// .discharge.lock and the retained discharge obligation intact. On confirmed
// unlink and parent fsync success, records that the transaction's discharge
// marker was cleared and releases this process's .discharge.lock ownership.
// When this process retains discharge ownership and the app directory vanished
// (ENOENT), returns CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31) without
// discarding the obligation or releasing the lock.
int32_t clot_pro_recovery_discharge_clear(void);

// Live-owner classification for the transient recovery.pending marker:
//   0 absent (positively missing app folder or marker)
//   1 abandoned/fail-closed (marker present, no live foreign .control.lock)
//   2 live foreign transaction (marker present and another live process holds
//     .control.lock)
//  -1 error (resolve, directory, lock, or lookup failure, or missing app
//     directory while this process retains discharge ownership)
// Performs a lock-free preliminary fstatat of recovery.pending first: when the
// marker is positively absent, returns 0 immediately without touching
// .discharge.lock, .control.lock or .storage.lock. Only when the marker is
// present (or the preliminary lookup fails other than ENOENT) does it acquire
// a temporary .discharge.lock non-blockingly FIRST (returning 2 if a live
// foreign discharge owner holds it), then .control.lock non-blockingly (unless
// this process owns the active transaction), then .storage.lock, then re-check
// the marker under all locks so a marker retired by the previous owner cannot
// be misclassified. Probes never disturb this process's own transaction or
// process-lifetime lock state.
int32_t clot_pro_recovery_state(void);

// Live-owner classification for recovery.discharge.pending:
//   0 absent (positively missing app folder or marker)
//   1 abandoned/fail-closed (marker present, no live foreign .discharge.lock)
//   2 live foreign discharge owner (marker present and another live process
//     holds .discharge.lock)
//  -1 error (resolve, directory, lock, or lookup failure, or missing app
//     directory while this process retains discharge ownership)
// Performs a lock-free preliminary fstatat of recovery.discharge.pending
// first (unless this process already owns .discharge.lock): when the marker
// is positively absent, returns 0 immediately without touching
// .discharge.lock or .storage.lock. Otherwise acquires .discharge.lock
// non-blockingly FIRST, then .storage.lock, then re-checks the marker under
// both locks and releases both temporary locks. Never disturbs this process's
// own process-lifetime discharge lock state.
int32_t clot_pro_recovery_discharge_state(void);

// Atomically classifies and, when needed, adopts an abandoned Pro discharge
// obligation. Opens the hardened app directory; a missing folder returns
// CLOT_PRO_DISCHARGE_NONE, a directory error other than ENOENT returns
// CLOT_PRO_DISCHARGE_ERROR, and any lock/lookup error fails closed with
// CLOT_PRO_DISCHARGE_ERROR.
//   CLOT_PRO_DISCHARGE_NONE (0): no discharge obligation exists. Any temporary
//     .discharge.lock probe acquired by this call is released.
//   CLOT_PRO_DISCHARGE_ABANDONED (1): a valid hardened
//     recovery.discharge.pending exists and this call atomically retains
//     exclusive .discharge.lock ownership in the process-lifetime state before
//     releasing .storage.lock.
//   CLOT_PRO_DISCHARGE_LIVE_FOREIGN (2): another live process still owns
//     .discharge.lock; this process acquires and writes nothing.
//   CLOT_PRO_DISCHARGE_ERROR (-1): resolve, directory, lock, lookup, or
//     malformed-marker validation error (including a missing app directory
//     while this process retains discharge ownership); any newly acquired
//     descriptor is released, no obligation is claimed, and both markers
//     remain untouched.
// Performs a lock-free preliminary fstatat of recovery.discharge.pending first
// (unless this process already owns .discharge.lock): when the marker is
// positively absent, returns NONE immediately without touching
// .discharge.lock or .storage.lock. The lock-first order followed by a marker
// re-check under .storage.lock ensures a contender paused before acquiring
// .discharge.lock observes the retired marker as absent and never resurrects
// it, while simultaneous crash recovery contenders elect strictly one owner.
int32_t clot_pro_recovery_discharge_adopt(void);

// Transaction-owned write-ahead markers for charging writes and discharge
// releases. Universal lock order across every recovery operation is
// .discharge.lock (LOCK_NB) -> .control.lock (LOCK_NB) -> .storage.lock
// (LOCK_EX). begin_tx acquires the kernel-backed .control.lock with
// flock(LOCK_EX|LOCK_NB) and keeps that fd open for the whole transaction
// (fail immediately with -30 if another live process owns it; a process crash
// releases it automatically in the kernel). Discharge transaction modes also
// acquire the process-lifetime .discharge.lock non-blockingly and keep it open
// across end_tx while the discharge remains active (refuse with -31 if another
// live process owns it; release on a definite pre-mutation refusal or after a
// confirmed discharge clear). Ordinary transactions take a temporary
// .discharge.lock only for the duration of begin_tx so they can never acquire
// .control.lock ahead of a live discharge owner; it is always released before
// begin_tx returns. Ordinary and new-discharge modes perform a lock-free
// preliminary absence check of recovery.discharge.pending before touching any
// lock and refuse with -31 when it exists or cannot be classified as absent.
// Under the brief .storage.lock it creates recovery.pending exclusively and
// applies tx_mode:
//   CLOT_PRO_TX_ORDINARY: refuse with -31 if recovery.discharge.pending exists
//     (or its lookup fails other than ENOENT); revalidated under all locks.
//   CLOT_PRO_TX_DISCHARGE_NEW: refuse with -31 if recovery.discharge.pending
//     already exists; otherwise create it exclusively and report provisional 1.
//   CLOT_PRO_TX_DISCHARGE_UPDATE: preserve a valid existing discharge marker
//     (provisional 0) or create one provisionally (provisional 1).
//   CLOT_PRO_TX_DISCHARGE_RELEASE: same as UPDATE, allowing an existing valid
//     marker or marking it when absent.
// Before committing the transaction it revalidates both required marker
// identities under .storage.lock: recovery.pending must still match the marker
// this call created, a required recovery.discharge.pending (captured existing
// or newly created provisional) must still match the identity captured for
// this transaction, and ORDINARY mode must still observe
// recovery.discharge.pending absent. On mismatch only proven-owned creations
// are unlinked (an external replacement is never adopted or removed), any
// locks newly acquired by this call (including .discharge.lock) are released,
// and begin_tx returns CLOT_PRO_STORAGE_ERR_CONFLICT (-30) when
// recovery.pending was replaced or
// CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31) when the discharge marker
// identity or absence requirement failed.
// Returns 0 on success or <0 on failure (including -30 conflict and -31
// discharge-obligation refusal). If a later step fails, any locks newly
// acquired by this call (including .discharge.lock) are closed cleanly before
// returning.
int32_t clot_pro_recovery_begin_tx(int32_t tx_mode, int32_t *out_provisional_discharge);

// Ends the current transaction. Under the brief .storage.lock it clears
// recovery.pending (clear_marker) or a transaction-owned provisional
// recovery.discharge.pending (clear_provisional_discharge) after verifying the
// on-disk inode still matches the transaction's recorded (st_dev, st_ino) and
// passes marker validation. When the transaction owns the markers
// (clear_marker == 0) it verifies recovery.pending still matches the
// transaction's recorded marker before releasing .control.lock, returning -9
// if retention cannot be verified (including when the app directory vanished).
// When the transaction captured a discharge obligation that is retained
// rather than cleared (has_discharge, clear_provisional_discharge == 0, and
// clot_pro_recovery_discharge_clear() did not record a successful clear), it
// verifies recovery.discharge.pending still matches the transaction's recorded
// identity before unlinking recovery.pending (for both clear_marker values).
// If the retained obligation vanished or was externally replaced,
// recovery.pending is left intact on disk, .discharge.lock remains held, and
// end_tx returns CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION (-31) so the caller
// suspends writes while crash recovery protection is preserved.
// Unlinks are followed by an app-directory fsync. If an owned recovery.pending
// unlink refuses or the post-unlink fsync fails and the marker is verified
// present/restored (recording its restored observed identity), end_tx returns
// CLOT_PRO_STORAGE_ERR_RESTORED (-10) when both the restored marker's file
// fsync and parent-directory fsync verified, CLOT_PRO_STORAGE_ERR_UNSYNCED
// (-11) when the marker exists on disk but durability sync still needs a retry
// through clot_pro_recovery_sync_observed(), or
// CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST (-12) when rollback recreation failed and
// the marker is missing so the caller must re-arm publication through
// clot_pro_recovery_mark(); an unverified retention failure returns -9. A
// successful provisional-discharge retirement also releases the
// process-lifetime .discharge.lock; otherwise that lock stays open while
// discharge remains active. Always clears the in-process transaction state
// while preserving any unretired on-disk markers, then releases and closes the
// .control.lock fd.
int32_t clot_pro_recovery_end_tx(int32_t clear_marker, int32_t clear_provisional_discharge);

#endif
