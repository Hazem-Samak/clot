// Hardened local storage bridge for Clot Basic / Clot Pro.
//
// POSIX file I/O only (Foundation is used solely to locate Application Support
// and the main bundle identifier). No network, hardware, helper, keychain or
// privileged API is used. The file is ARC-safe: no Objective-C object outlives
// a local scope.

#import <Foundation/Foundation.h>

#include "pro_storage.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/stdio.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

// Upper bound for a single saved history payload (the Blood codec's valid
// store is far smaller; this only refuses absurd FFI lengths).
#define CLOT_PRO_STORAGE_MAX_SAVE_BYTES ((size_t)1024u * 1024u)

// Upper bound for creating the temporary sibling before giving up.
#define CLOT_PRO_STORAGE_TEMP_ATTEMPTS 32u

// Keep temporary names short so the full path stays below PATH_MAX even when a
// symlinked ancestor such as /var -> /private/var expands the kernel path.
#define CLOT_PRO_STORAGE_TEMP_BASENAME_MAX 64u

static const char kHistoryName[] = "history.bin";
static const char kRecoveryName[] = "recovery.pending";
static const char kRecoveryDischargeName[] = "recovery.discharge.pending";
static const char kStorageLockName[] = ".storage.lock";
static const char kControlLockName[] = ".control.lock";
static const char kDischargeLockName[] = ".discharge.lock";

// Optional test seams: absolute app directory, injected dir-fsync failure and
// a pre-flock hook used by deterministic lock-replacement tests.
static char g_test_dir[PATH_MAX];
static bool g_test_dir_set = false;
static int32_t g_test_fail_dir_fsync = 0;
static int32_t g_test_fail_dir_fstat = 0;
static int32_t g_test_fail_restore_create = 0;
static int32_t g_test_fail_marker_fstat = 0;
static int32_t g_test_fail_marker_fstatat = 0;
static void (*g_test_lock_hook)(int32_t stage) = NULL;

static char g_history_path[PATH_MAX];
static bool g_history_path_resolved = false;

// Single main-thread-only in-process metadata baseline for history.bin.
typedef struct {
    bool present;
    struct stat identity;
} StorageBaseline;

typedef struct {
    bool tracked;
    char path[PATH_MAX];
    StorageBaseline baseline;
} StorageTrackedEntry;

static StorageTrackedEntry g_tracked;

// Single main-thread-only in-process ownership state for a recovery-marker
// transaction started by clot_pro_recovery_begin_tx. The marker inodes on disk
// remain the source of truth; this state only authorizes clearing the exact
// markers created or adopted by this transaction.
typedef struct {
    bool active;
    pid_t owner_pid;
    int32_t tx_mode;
    bool provisional_discharge;
    bool has_discharge;
    bool discharge_cleared;
    struct stat marker;
    struct stat discharge;
} StorageTransaction;

static StorageTransaction g_tx;

// Kernel-backed live transaction lock (.control.lock) owned by this process
// for the whole duration of g_tx. Released only after marker cleanup; the
// kernel releases it automatically if the process crashes mid-transaction.
static int g_tx_control_lock_fd = -1;

// Process-lifetime discharge-ownership lock (.discharge.lock). Held while this
// process owns an active Pro SMC discharge obligation, including after end_tx
// until a confirmed release clears the obligation or a definite pre-mutation
// refusal retires a provisional marker. The kernel releases it on crash.
static int g_discharge_lock_fd = -1;
static pid_t g_discharge_lock_pid = 0;

// Per-process identity of the recovery.pending marker this process last
// observed (classified, created by a transaction, marked, or restored after a
// failed clear fsync). A delayed acknowledgment may only clear the exact
// marker identity it observed; a newer marker from another uncertain write is
// refused with -30 instead of being erased.
typedef struct {
    bool valid;
    pid_t owner_pid;
    dev_t dir_dev;
    ino_t dir_ino;
    struct stat marker;
} ClotProObservedRecovery;
static ClotProObservedRecovery g_observed_recovery = {0};

static void storage_observed_recovery_clear(void) {
    memset(&g_observed_recovery, 0, sizeof(g_observed_recovery));
}

// Per-process identity of the recovery.discharge.pending marker this process
// last established or adopted while owning the process-lifetime
// .discharge.lock. Acknowledgment may only clear recovery.pending while the
// owned discharge obligation marker is still the exact validated identity.
typedef struct {
    bool valid;
    pid_t owner_pid;
    dev_t dir_dev;
    ino_t dir_ino;
    struct stat marker;
} ClotProObservedDischarge;
static ClotProObservedDischarge g_observed_discharge = {0};

static void storage_observed_discharge_clear(void) {
    memset(&g_observed_discharge, 0, sizeof(g_observed_discharge));
}

static int storage_fstat_dir(int fd, struct stat *status);
static void storage_discharge_lock_release(void);

// Per-process latch of unrepaired rollback loss (CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST)
// for the app directory this process last unlinked a recovery marker from. While
// active, an absent recovery.pending marker must never satisfy acknowledgment:
// the marker was lost locally and requires recovery_mark() republication first.
typedef struct {
    bool active;
    pid_t owner_pid;
    dev_t dir_dev;
    ino_t dir_ino;
} ClotProRollbackLost;
static ClotProRollbackLost g_rollback_lost = {0};

static void storage_rollback_lost_clear(void) {
    memset(&g_rollback_lost, 0, sizeof(g_rollback_lost));
}

static bool storage_rollback_lost_matches(const struct stat *dir_st) {
    if (!g_rollback_lost.active || g_rollback_lost.owner_pid != getpid()) {
        return false;
    }
    if (g_rollback_lost.dir_dev == 0 && g_rollback_lost.dir_ino == 0) return true;
    return dir_st != NULL &&
        g_rollback_lost.dir_dev == dir_st->st_dev &&
        g_rollback_lost.dir_ino == dir_st->st_ino;
}

static void storage_rollback_lost_record(int dirfd) {
    memset(&g_rollback_lost, 0, sizeof(g_rollback_lost));
    g_rollback_lost.active = true;
    g_rollback_lost.owner_pid = getpid();
    struct stat dir_st;
    if (dirfd >= 0 && storage_fstat_dir(dirfd, &dir_st) == 0) {
        g_rollback_lost.dir_dev = dir_st.st_dev;
        g_rollback_lost.dir_ino = dir_st.st_ino;
    }
}

// Per-process latch recording that this process's retained .discharge.lock
// was proven externally replaced (ownership lost). While active, discharge
// marker publication refuses with CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32)
// instead of resurrecting recovery.discharge.pending retired by the new owner.
// Cleared only when fresh ownership is established.
typedef struct {
    bool active;
    pid_t owner_pid;
} ClotProDischargeOwnershipLost;
static ClotProDischargeOwnershipLost g_discharge_ownership_lost = {0};

static void storage_discharge_ownership_lost_clear(void) {
    memset(&g_discharge_ownership_lost, 0, sizeof(g_discharge_ownership_lost));
}

static void storage_discharge_ownership_lost_record(void) {
    memset(&g_discharge_ownership_lost, 0, sizeof(g_discharge_ownership_lost));
    g_discharge_ownership_lost.active = true;
    g_discharge_ownership_lost.owner_pid = getpid();
}

static bool storage_discharge_ownership_lost_active(void) {
    return g_discharge_ownership_lost.active &&
        g_discharge_ownership_lost.owner_pid == getpid();
}

// Per-process durability-sync target for a recovery.pending marker that exists
// on disk but whose file or parent-directory fsync did not verify (including a
// restored marker created while observed-identity recording failed). Kept
// separate from g_observed_recovery so syncing never adopts a replacement
// marker as this process's acknowledgment identity.
typedef struct {
    bool active;
    pid_t owner_pid;
    bool has_dir;
    dev_t dir_dev;
    ino_t dir_ino;
    bool has_marker;
    struct stat marker;
} ClotProPendingSyncRecovery;
static ClotProPendingSyncRecovery g_pending_sync_recovery = {0};

static void storage_pending_sync_clear(void) {
    memset(&g_pending_sync_recovery, 0, sizeof(g_pending_sync_recovery));
}

static void storage_pending_sync_record(int dirfd, const struct stat *marker) {
    memset(&g_pending_sync_recovery, 0, sizeof(g_pending_sync_recovery));
    if (marker == NULL) return;
    g_pending_sync_recovery.active = true;
    g_pending_sync_recovery.owner_pid = getpid();
    g_pending_sync_recovery.has_marker = true;
    g_pending_sync_recovery.marker = *marker;
    struct stat dir_st;
    if (dirfd >= 0 && storage_fstat_dir(dirfd, &dir_st) == 0) {
        g_pending_sync_recovery.has_dir = true;
        g_pending_sync_recovery.dir_dev = dir_st.st_dev;
        g_pending_sync_recovery.dir_ino = dir_st.st_ino;
    } else {
        g_pending_sync_recovery.has_dir = false;
    }
}

// Arm a non-adopting durability retry when a newly created marker exists on
// disk but neither fstat(fd) nor fstatat() could capture its identity.
static void storage_pending_sync_record_unknown(int dirfd) {
    memset(&g_pending_sync_recovery, 0, sizeof(g_pending_sync_recovery));
    g_pending_sync_recovery.active = true;
    g_pending_sync_recovery.owner_pid = getpid();
    g_pending_sync_recovery.has_marker = false;
    struct stat dir_st;
    if (dirfd >= 0 && storage_fstat_dir(dirfd, &dir_st) == 0) {
        g_pending_sync_recovery.has_dir = true;
        g_pending_sync_recovery.dir_dev = dir_st.st_dev;
        g_pending_sync_recovery.dir_ino = dir_st.st_ino;
    } else {
        g_pending_sync_recovery.has_dir = false;
    }
}

typedef struct {
    char parent[PATH_MAX];
    char base[PATH_MAX];
    size_t parentLength;
    size_t baseLength;
    size_t prefixLength;
} StorageDestination;

static size_t storage_bounded_length(const char *text) {
    size_t length = 0;
    while (length < PATH_MAX && text[length] != '\0') length++;
    return length;
}

static void storage_copy_identity(struct stat *out, const struct stat *status) {
    memset(out, 0, sizeof(*out));
    out->st_dev = status->st_dev;
    out->st_ino = status->st_ino;
    out->st_mode = status->st_mode;
    out->st_nlink = status->st_nlink;
    out->st_uid = status->st_uid;
    out->st_gid = status->st_gid;
    out->st_size = status->st_size;
    out->st_mtimespec = status->st_mtimespec;
}

static bool storage_identity_matches(const struct stat *expected, const struct stat *actual) {
    if (expected == NULL || actual == NULL) return false;
    if (!S_ISREG(expected->st_mode) || !S_ISREG(actual->st_mode)) return false;
    return expected->st_dev == actual->st_dev &&
        expected->st_ino == actual->st_ino &&
        expected->st_mode == actual->st_mode &&
        expected->st_nlink == actual->st_nlink &&
        expected->st_uid == actual->st_uid &&
        expected->st_gid == actual->st_gid &&
        expected->st_size == actual->st_size &&
        expected->st_mtimespec.tv_sec == actual->st_mtimespec.tv_sec &&
        expected->st_mtimespec.tv_nsec == actual->st_mtimespec.tv_nsec;
}

static bool storage_stat_same_marker(const struct stat *a, const struct stat *b) {
    if (a == NULL || b == NULL) return false;
    return a->st_dev == b->st_dev &&
        a->st_ino == b->st_ino &&
        a->st_gen == b->st_gen &&
        a->st_ctimespec.tv_sec == b->st_ctimespec.tv_sec &&
        a->st_ctimespec.tv_nsec == b->st_ctimespec.tv_nsec &&
        a->st_birthtimespec.tv_sec == b->st_birthtimespec.tv_sec &&
        a->st_birthtimespec.tv_nsec == b->st_birthtimespec.tv_nsec;
}

static bool storage_path_valid(const char *path) {
    return path != NULL && path[0] != '\0' &&
        storage_bounded_length(path) < PATH_MAX;
}

static void storage_track_reset(void) {
    memset(&g_tracked, 0, sizeof(g_tracked));
}

static void storage_track_set_missing(const char *path) {
    if (!storage_path_valid(path)) return;
    size_t length = strlen(path);
    memset(&g_tracked, 0, sizeof(g_tracked));
    g_tracked.tracked = true;
    memcpy(g_tracked.path, path, length + 1);
}

static void storage_track_set_present(const char *path, const struct stat *status) {
    if (!storage_path_valid(path) || status == NULL) return;
    size_t length = strlen(path);
    memset(&g_tracked, 0, sizeof(g_tracked));
    g_tracked.tracked = true;
    memcpy(g_tracked.path, path, length + 1);
    g_tracked.baseline.present = true;
    storage_copy_identity(&g_tracked.baseline.identity, status);
}

static StorageTrackedEntry *storage_track_lookup(const char *path) {
    if (!storage_path_valid(path) || !g_tracked.tracked ||
        strcmp(g_tracked.path, path) != 0) {
        return NULL;
    }
    return &g_tracked;
}

static bool storage_split_path(const char *path, size_t pathLength,
                               char *parent, size_t parentCapacity,
                               char *base, size_t baseCapacity) {
    if (path == NULL || pathLength == 0 || pathLength >= PATH_MAX) return false;
    if (path[pathLength - 1] == '/') return false;
    size_t prefixLength = pathLength;
    while (prefixLength > 0 && path[prefixLength - 1] != '/') prefixLength--;
    size_t baseLength = pathLength - prefixLength;
    if (baseLength == 0 || baseLength >= baseCapacity) return false;
    memcpy(base, path + prefixLength, baseLength);
    base[baseLength] = '\0';

    if (prefixLength == 0) {
        if (parentCapacity < 2) return false;
        parent[0] = '.';
        parent[1] = '\0';
    } else {
        size_t parentLength = prefixLength;
        while (parentLength > 1 && path[parentLength - 1] == '/') parentLength--;
        if (parentLength >= parentCapacity) return false;
        memcpy(parent, path, parentLength);
        parent[parentLength] = '\0';
    }
    return true;
}

static bool storage_bundle_identifier_safe(NSString *identifier) {
    if (identifier == nil) return false;
    NSUInteger length = identifier.length;
    if (length == 0 || length > (NSUInteger)255) return false;
    if ([identifier hasPrefix:@"."]) return false;
    for (NSUInteger index = 0; index < length; index++) {
        unichar character = [identifier characterAtIndex:index];
        bool allowed = (character >= 'A' && character <= 'Z') ||
                       (character >= 'a' && character <= 'z') ||
                       (character >= '0' && character <= '9') ||
                       character == '.' || character == '-' || character == '_';
        if (!allowed) return false;
    }
    return true;
}

static bool storage_resolve_app_dir(char *out, size_t cap) {
    if (out == NULL || cap < 2) return false;
    out[0] = '\0';

    if (g_test_dir_set) {
        size_t length = strlen(g_test_dir);
        if (length == 0 || length >= cap) return false;
        memcpy(out, g_test_dir, length + 1);
        return true;
    }

    @autoreleasepool {
        NSArray<NSString *> *directories = NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES);
        NSString *support = directories.firstObject;
        if (support.length == 0) return false;

        NSBundle *bundle = [NSBundle mainBundle];
        NSString *identifier = bundle.bundleIdentifier;
        if (!storage_bundle_identifier_safe(identifier)) {
            bool is_pro = identifier != nil && [identifier hasSuffix:@".pro"];
            if (!is_pro) {
                id display = bundle.infoDictionary[@"CFBundleDisplayName"];
                if ([display isKindOfClass:[NSString class]] &&
                    [(NSString *)display localizedCaseInsensitiveContainsString:@"pro"]) {
                    is_pro = true;
                }
            }
            identifier = is_pro ? @"local.clot.menubar.pro" : @"local.clot.menubar.basic";
        }

        NSString *folder = [support stringByAppendingPathComponent:identifier];
        const char *representation = folder.fileSystemRepresentation;
        if (representation == NULL) return false;
        size_t length = storage_bounded_length(representation);
        if (length == 0 || length >= cap) return false;
        memcpy(out, representation, length + 1);
        return true;
    }
}

void clot_pro_storage_set_test_fail_dir_fsync(int32_t fail) {
    g_test_fail_dir_fsync = fail;
}

void clot_pro_storage_set_test_fail_dir_fstat(int32_t fail) {
    g_test_fail_dir_fstat = fail;
}

void clot_pro_storage_set_test_fail_restore_create(int32_t fail) {
    g_test_fail_restore_create = fail;
}

void clot_pro_storage_set_test_fail_marker_fstat(int32_t fail) {
    g_test_fail_marker_fstat = fail;
}

void clot_pro_storage_set_test_fail_marker_fstatat(int32_t fail) {
    g_test_fail_marker_fstatat = fail;
}

void clot_pro_storage_set_test_lock_hook(void (*hook)(int32_t stage)) {
    g_test_lock_hook = hook;
}

static int storage_fsync_dir(int fd) {
    if (g_test_fail_dir_fsync > 0) {
        g_test_fail_dir_fsync--;
        errno = EIO;
        return -1;
    }
    if (g_test_fail_dir_fsync < 0) {
        errno = EIO;
        return -1;
    }
    return fsync(fd);
}

static int storage_fstat_dir(int fd, struct stat *status) {
    if (g_test_fail_dir_fstat > 0) {
        g_test_fail_dir_fstat--;
        errno = EIO;
        return -1;
    }
    if (g_test_fail_dir_fstat < 0) {
        errno = EIO;
        return -1;
    }
    return fstat(fd, status);
}

static int storage_fstat_marker(int fd, struct stat *status) {
    if (g_test_fail_marker_fstat > 0) {
        g_test_fail_marker_fstat--;
        errno = EIO;
        return -1;
    }
    if (g_test_fail_marker_fstat < 0) {
        errno = EIO;
        return -1;
    }
    return fstat(fd, status);
}

static int storage_fstatat_marker(int dirfd, const char *name,
                                  struct stat *status) {
    if (g_test_fail_marker_fstatat > 0) {
        g_test_fail_marker_fstatat--;
        errno = EIO;
        return -1;
    }
    if (g_test_fail_marker_fstatat < 0) {
        errno = EIO;
        return -1;
    }
    return fstatat(dirfd, name, status, AT_SYMLINK_NOFOLLOW);
}

void clot_pro_storage_set_test_dir(const char *dir) {
    g_history_path_resolved = false;
    g_history_path[0] = '\0';
    storage_track_reset();
    storage_observed_recovery_clear();
    storage_observed_discharge_clear();
    storage_rollback_lost_clear();
    storage_discharge_ownership_lost_clear();
    storage_pending_sync_clear();
    if (g_tx_control_lock_fd >= 0) {
        if (g_tx.active && g_tx.owner_pid == getpid()) {
            (void)flock(g_tx_control_lock_fd, LOCK_UN);
        }
        (void)close(g_tx_control_lock_fd);
        g_tx_control_lock_fd = -1;
    }
    memset(&g_tx, 0, sizeof(g_tx));
    if (g_discharge_lock_fd >= 0) {
        if (g_discharge_lock_pid == getpid()) {
            (void)flock(g_discharge_lock_fd, LOCK_UN);
        }
        (void)close(g_discharge_lock_fd);
        g_discharge_lock_fd = -1;
        g_discharge_lock_pid = 0;
    }
    if (dir == NULL || dir[0] != '/') {
        g_test_dir_set = false;
        g_test_dir[0] = '\0';
        return;
    }
    size_t length = storage_bounded_length(dir);
    if (length <= 1 || length >= sizeof(g_test_dir)) {
        g_test_dir_set = false;
        g_test_dir[0] = '\0';
        return;
    }
    size_t trimmed = length;
    while (trimmed > 1 && dir[trimmed - 1] == '/') trimmed--;
    if (trimmed >= sizeof(g_test_dir)) {
        g_test_dir_set = false;
        g_test_dir[0] = '\0';
        return;
    }
    memcpy(g_test_dir, dir, trimmed);
    g_test_dir[trimmed] = '\0';
    g_test_dir_set = true;
}

const char *clot_pro_storage_history_path(void) {
    if (g_history_path_resolved) return g_history_path;
    g_history_path[0] = '\0';

    char appdir[PATH_MAX];
    if (storage_resolve_app_dir(appdir, sizeof(appdir))) {
        size_t applen = strlen(appdir);
        size_t namelen = sizeof(kHistoryName) - 1u;
        if (applen + 1u + namelen < sizeof(g_history_path)) {
            memcpy(g_history_path, appdir, applen);
            g_history_path[applen] = '/';
            memcpy(g_history_path + applen + 1u, kHistoryName, namelen + 1u);
        }
    }
    g_history_path_resolved = true;
    return g_history_path;
}

// Create dir (and any missing parents) with mode 0700. Existing directories
// are accepted as-is and never chmod'ed; the caller immediately opens the final
// directory with O_NOFOLLOW so a symlinked app folder is still refused.
static int64_t storage_ensure_directory(char *dir) {
    struct stat status;
    if (stat(dir, &status) == 0) {
        return S_ISDIR(status.st_mode) ? CLOT_PRO_STORAGE_OK : CLOT_PRO_STORAGE_ERR_DIRECTORY;
    }
    if (errno != ENOENT) return CLOT_PRO_STORAGE_ERR_DIRECTORY;

    size_t length = strlen(dir);
    for (size_t index = 1; index <= length; index++) {
        if (index < length && dir[index] != '/') continue;
        char saved = dir[index];
        dir[index] = '\0';
        if (dir[0] != '\0') {
            if (mkdir(dir, 0700) == 0) {
                (void)chmod(dir, 0700);
            } else if (errno == EEXIST) {
                struct stat existing;
                if (stat(dir, &existing) != 0 || !S_ISDIR(existing.st_mode)) {
                    dir[index] = saved;
                    return CLOT_PRO_STORAGE_ERR_DIRECTORY;
                }
            } else {
                dir[index] = saved;
                return CLOT_PRO_STORAGE_ERR_DIRECTORY;
            }
        }
        dir[index] = saved;
        while (index + 1 < length && dir[index + 1] == '/') index++;
    }

    if (stat(dir, &status) != 0 || !S_ISDIR(status.st_mode)) {
        return CLOT_PRO_STORAGE_ERR_DIRECTORY;
    }
    return CLOT_PRO_STORAGE_OK;
}

static int storage_open_parent_directory(const char *parent) {
    return open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
}

static int storage_open_app_directory(const char *appdir, bool create) {
    if (create) {
        char copy[PATH_MAX];
        size_t length = strlen(appdir);
        if (length == 0 || length >= sizeof(copy)) return -1;
        memcpy(copy, appdir, length + 1);
        if (storage_ensure_directory(copy) != CLOT_PRO_STORAGE_OK) return -1;
    }
    return open(appdir, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
}

// Serialize cooperating Clot writers with an exclusive advisory flock on a
// private lock entry inside the hardened app directory (.storage.lock for
// brief file operations, .control.lock for the lifetime of a live write
// transaction). New lock files are created exclusively and set to 0600;
// existing entries are validated before any permission change and must already
// be private, regular, single-linked and owned by the app-directory owner.
// After flock succeeds the named entry is verified to still match the opened
// inode, retrying a bounded number of times when a concurrent replacement
// raced the lock. Returns the locked fd or -1 (errno preserved).
static int storage_acquire_lock_named(int dirfd, const char *name,
                                      bool nonblocking, bool use_hook) {
    if (dirfd < 0 || name == NULL) return -1;
    struct stat parent;
    if (fstat(dirfd, &parent) != 0) return -1;
    for (unsigned attempt = 0; attempt < 4u; attempt++) {
        int fd = -1;
        fd = openat(dirfd, name,
                    O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            if (fchmod(fd, 0600) != 0) {
                (void)close(fd);
                return -1;
            }
        } else if (errno == EEXIST) {
            fd = openat(dirfd, name,
                        O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
            if (fd < 0) {
                if (errno == ENOENT || errno == EINTR) continue;
                return -1;
            }
        } else if (errno == ENOENT || errno == EINTR) {
            // A freshly created sibling lock file can briefly report ENOENT
            // on macOS while another process is publishing the entry.
            usleep(1000);
            continue;
        } else {
            return -1;
        }
        struct stat status;
        if (fstat(fd, &status) != 0 ||
            !S_ISREG(status.st_mode) ||
            status.st_uid != parent.st_uid ||
            status.st_nlink != 1 ||
            (status.st_mode & (mode_t)07777) != (mode_t)0600) {
            (void)close(fd);
            errno = EPERM;
            return -1;
        }
        if (use_hook && g_test_lock_hook != NULL) {
            g_test_lock_hook(1);
        }
        if (!nonblocking) {
            // Clear O_NONBLOCK after metadata validation so flock waits for
            // the cooperating writer instead of failing with EWOULDBLOCK.
            int flags = fcntl(fd, F_GETFL);
            if (flags < 0 || fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) != 0) {
                (void)close(fd);
                return -1;
            }
        }
        int operation = LOCK_EX | (nonblocking ? LOCK_NB : 0);
        while (flock(fd, operation) != 0) {
            if (errno == EINTR) continue;
            int flock_error = errno;
            (void)close(fd);
            errno = flock_error;
            return -1;
        }
        struct stat named;
        if (fstatat(dirfd, name, &named, AT_SYMLINK_NOFOLLOW) != 0 ||
            !S_ISREG(named.st_mode) ||
            named.st_dev != status.st_dev ||
            named.st_ino != status.st_ino ||
            named.st_nlink != 1 ||
            named.st_uid != parent.st_uid ||
            (named.st_mode & (mode_t)07777) != (mode_t)0600) {
            (void)flock(fd, LOCK_UN);
            (void)close(fd);
            continue;
        }
        return fd;
    }
    errno = EPERM;
    return -1;
}

static int storage_acquire_lock(int dirfd) {
    return storage_acquire_lock_named(dirfd, kStorageLockName, false, true);
}

static int storage_acquire_control_lock(int dirfd) {
    return storage_acquire_lock_named(dirfd, kControlLockName, true, false);
}

static int storage_acquire_discharge_lock(int dirfd) {
    return storage_acquire_lock_named(dirfd, kDischargeLockName, true, false);
}

static void storage_release_lock(int lockfd) {
    if (lockfd >= 0) {
        (void)flock(lockfd, LOCK_UN);
        (void)close(lockfd);
    }
}

typedef enum {
    STORAGE_LOCK_NOT_HELD = 0,
    STORAGE_LOCK_VALID = 1,
    STORAGE_LOCK_REPLACED = 2,
    STORAGE_LOCK_INCONCLUSIVE = 3
} StorageLockCheck;

// Verify that a retained lock descriptor still names the current hardened
// lock file inside the same app directory. A stale descriptor whose named
// entry was unlinked/replaced is reported as REPLACED; transient metadata
// lookup failures are reported as INCONCLUSIVE so callers never surrender a
// live kernel flock on an inconclusive error.
static StorageLockCheck storage_lock_fd_check_in_dir(int dirfd, int lockfd,
                                                     const char *lock_name) {
    if (dirfd < 0 || lockfd < 0 || lock_name == NULL) {
        return STORAGE_LOCK_INCONCLUSIVE;
    }
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) {
        return STORAGE_LOCK_INCONCLUSIVE;
    }
    struct stat opened;
    if (fstat(lockfd, &opened) != 0) return STORAGE_LOCK_INCONCLUSIVE;
    if (!S_ISREG(opened.st_mode) ||
        (opened.st_mode & (mode_t)07777) != (mode_t)0600 ||
        opened.st_uid != dir_st.st_uid ||
        opened.st_nlink != 1) {
        return STORAGE_LOCK_REPLACED;
    }
    struct stat named;
    if (fstatat(dirfd, lock_name, &named, AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT ? STORAGE_LOCK_REPLACED
                               : STORAGE_LOCK_INCONCLUSIVE;
    }
    if (!storage_stat_same_marker(&opened, &named)) {
        return STORAGE_LOCK_REPLACED;
    }
    return STORAGE_LOCK_VALID;
}

// Revalidate the process-lifetime .discharge.lock descriptor against the
// current named lock file. Only a proven replacement drops the stale
// descriptor; an inconclusive metadata failure preserves the live flock.
static StorageLockCheck storage_discharge_lock_check_in_dir(int dirfd) {
    if (g_discharge_lock_fd < 0 || g_discharge_lock_pid != getpid()) {
        return STORAGE_LOCK_NOT_HELD;
    }
    StorageLockCheck check = storage_lock_fd_check_in_dir(
        dirfd, g_discharge_lock_fd, kDischargeLockName);
    if (check == STORAGE_LOCK_REPLACED) {
        storage_discharge_ownership_lost_record();
        storage_discharge_lock_release();
        return STORAGE_LOCK_REPLACED;
    }
    return check;
}

// Revalidate the live transaction's retained .control.lock descriptor before
// trusting the in-memory transaction ownership state.
static StorageLockCheck storage_tx_control_lock_check_in_dir(int dirfd) {
    if (!g_tx.active || g_tx.owner_pid != getpid() ||
        g_tx_control_lock_fd < 0) {
        return STORAGE_LOCK_NOT_HELD;
    }
    return storage_lock_fd_check_in_dir(dirfd, g_tx_control_lock_fd,
                                        kControlLockName);
}

static void storage_discharge_lock_release(void) {
    storage_observed_discharge_clear();
    if (g_discharge_lock_fd >= 0) {
        if (g_discharge_lock_pid == getpid()) {
            (void)flock(g_discharge_lock_fd, LOCK_UN);
        }
        (void)close(g_discharge_lock_fd);
        g_discharge_lock_fd = -1;
        g_discharge_lock_pid = 0;
    }
}

// Drop lock descriptors inherited across fork without releasing a live
// parent's flock: only close this process's duplicate descriptor.
static void storage_discard_inherited_locks(void) {
    if (g_observed_recovery.valid && g_observed_recovery.owner_pid != getpid()) {
        storage_observed_recovery_clear();
    }
    if (g_observed_discharge.valid &&
        g_observed_discharge.owner_pid != getpid()) {
        storage_observed_discharge_clear();
    }
    if (g_rollback_lost.active && g_rollback_lost.owner_pid != getpid()) {
        storage_rollback_lost_clear();
    }
    if (g_discharge_ownership_lost.active &&
        g_discharge_ownership_lost.owner_pid != getpid()) {
        storage_discharge_ownership_lost_clear();
    }
    if (g_pending_sync_recovery.active &&
        g_pending_sync_recovery.owner_pid != getpid()) {
        storage_pending_sync_clear();
    }
    if (g_tx.active && g_tx.owner_pid != getpid()) {
        if (g_tx_control_lock_fd >= 0) {
            (void)close(g_tx_control_lock_fd);
        }
        g_tx_control_lock_fd = -1;
        memset(&g_tx, 0, sizeof(g_tx));
    } else if (!g_tx.active && g_tx_control_lock_fd >= 0) {
        (void)close(g_tx_control_lock_fd);
        g_tx_control_lock_fd = -1;
    }
    if (g_discharge_lock_fd >= 0 && g_discharge_lock_pid != getpid()) {
        (void)close(g_discharge_lock_fd);
        g_discharge_lock_fd = -1;
        g_discharge_lock_pid = 0;
    }
}

// True while this process retains discharge ownership through either the
// process-lifetime .discharge.lock descriptor or its recorded discharge
// obligation observation. Missing-directory recovery paths use this guard to
// fail closed instead of creating a fresh empty app directory.
static bool storage_retains_discharge_ownership(void) {
    pid_t pid = getpid();
    return (g_discharge_lock_fd >= 0 && g_discharge_lock_pid == pid) ||
        (g_observed_discharge.valid && g_observed_discharge.owner_pid == pid);
}

static int64_t storage_verify_baseline(int parentfd, const char *base,
                                       const StorageBaseline *expected) {
    if (parentfd < 0 || base == NULL || expected == NULL) {
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    struct stat current;
    if (fstatat(parentfd, base, &current, AT_SYMLINK_NOFOLLOW) != 0) {
        if (errno != ENOENT) return CLOT_PRO_STORAGE_ERR_READ;
        return expected->present ? CLOT_PRO_STORAGE_ERR_CONFLICT : CLOT_PRO_STORAGE_OK;
    }
    if (!expected->present) return CLOT_PRO_STORAGE_ERR_CONFLICT;
    if (!storage_identity_matches(&expected->identity, &current)) {
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    return CLOT_PRO_STORAGE_OK;
}

static int64_t storage_read_detailed_impl(const char *path, uint8_t *out, size_t cap,
                                          struct stat *outStatus) {
    if (outStatus != NULL) memset(outStatus, 0, sizeof(*outStatus));
    if (path == NULL || path[0] == '\0' || out == NULL || cap == 0) {
        return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    }
    size_t pathLength = storage_bounded_length(path);
    if (pathLength >= PATH_MAX) return CLOT_PRO_STORAGE_ERR_ARGUMENT;

    char parent[PATH_MAX];
    char base[PATH_MAX];
    if (!storage_split_path(path, pathLength, parent, sizeof(parent), base, sizeof(base))) {
        return CLOT_PRO_STORAGE_READ_UNREADABLE;
    }

    int parentfd = storage_open_parent_directory(parent);
    if (parentfd < 0) {
        int parentError = errno;
        if (parentError == ENOENT) return CLOT_PRO_STORAGE_READ_MISSING;
        if (parentError == ELOOP) return CLOT_PRO_STORAGE_READ_SYMLINK;
        struct stat parentLink;
        if (lstat(parent, &parentLink) == 0 && S_ISLNK(parentLink.st_mode)) {
            return CLOT_PRO_STORAGE_READ_SYMLINK;
        }
        return CLOT_PRO_STORAGE_READ_UNREADABLE;
    }

    int fd = openat(parentfd, base, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    int leafError = errno;
    (void)close(parentfd);
    if (fd < 0) {
        if (leafError == ENOENT) return CLOT_PRO_STORAGE_READ_MISSING;
        if (leafError == ELOOP) return CLOT_PRO_STORAGE_READ_SYMLINK;
        return CLOT_PRO_STORAGE_READ_UNREADABLE;
    }

    int64_t result = CLOT_PRO_STORAGE_ERR_READ;
    struct stat before;
    struct stat after;
    size_t wanted = 0;
    size_t received = 0;

    if (fstat(fd, &before) != 0) goto done;
    if (!S_ISREG(before.st_mode)) {
        result = CLOT_PRO_STORAGE_ERR_NOT_REGULAR;
        goto done;
    }
    if (before.st_size < 0 || (uint64_t)before.st_size > (uint64_t)cap ||
        (uint64_t)before.st_size > (uint64_t)INT64_MAX) {
        result = CLOT_PRO_STORAGE_ERR_TOO_LARGE;
        goto done;
    }

    wanted = (size_t)before.st_size;
    while (received < wanted) {
        ssize_t count = read(fd, out + received, wanted - received);
        if (count < 0) {
            if (errno == EINTR) continue;
            goto done;
        }
        if (count == 0) goto done;
        received += (size_t)count;
    }

    if (fstat(fd, &after) != 0) goto done;
    if (!storage_identity_matches(&before, &after)) goto done;
    result = (int64_t)received;
    if (outStatus != NULL) *outStatus = after;

done:
    if (close(fd) != 0 && result >= 0) result = CLOT_PRO_STORAGE_ERR_READ;
    return result;
}

int64_t clot_pro_history_read_detailed(const char *path, uint8_t *out, size_t cap) {
    struct stat status;
    memset(&status, 0, sizeof(status));
    int64_t result = storage_read_detailed_impl(path, out, cap, &status);
    if (result >= 0) {
        storage_track_set_present(path, &status);
    } else if (result == CLOT_PRO_STORAGE_READ_MISSING) {
        storage_track_set_missing(path);
    }
    return result;
}

static int64_t storage_validate_destination(const char *path, const uint8_t *bytes,
                                            size_t len, StorageDestination *out) {
    if (out == NULL) return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    if (path == NULL || path[0] == '\0') return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    size_t pathLength = storage_bounded_length(path);
    if (pathLength >= PATH_MAX) return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    if (len > CLOT_PRO_STORAGE_MAX_SAVE_BYTES) return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    if (len > 0 && bytes == NULL) return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    if (path[pathLength - 1] == '/') return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    if (!storage_split_path(path, pathLength, out->parent, sizeof(out->parent),
                            out->base, sizeof(out->base))) {
        return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    }
    out->baseLength = strlen(out->base);
    if ((out->baseLength == 1 && out->base[0] == '.') ||
        (out->baseLength == 2 && out->base[0] == '.' && out->base[1] == '.')) {
        return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    }
    out->parentLength = strlen(out->parent);
    out->prefixLength = pathLength - out->baseLength;
    return CLOT_PRO_STORAGE_OK;
}

static bool storage_build_temp_name(char *out, size_t outCap, size_t prefixLength,
                                    const char *base, size_t baseLength, uint64_t nonce) {
    char suffix[64];
    int suffixLength = snprintf(suffix, sizeof(suffix), ".tmp.%ld.%016llx",
                                (long)getpid(), (unsigned long long)nonce);
    if (suffixLength <= 0 || (size_t)suffixLength >= sizeof(suffix)) return false;
    if (prefixLength >= PATH_MAX) return false;

    size_t room = (size_t)PATH_MAX - prefixLength - 1u;
    if (room > (size_t)NAME_MAX) room = (size_t)NAME_MAX;
    if (room < 1u + 1u + (size_t)suffixLength) return false;
    size_t baseBytes = room - 1u - (size_t)suffixLength;
    if (baseBytes > baseLength) baseBytes = baseLength;
    if (baseBytes > CLOT_PRO_STORAGE_TEMP_BASENAME_MAX) {
        baseBytes = CLOT_PRO_STORAGE_TEMP_BASENAME_MAX;
    }
    if (baseBytes == 0) return false;

    size_t nameLength = 1u + baseBytes + (size_t)suffixLength;
    if (nameLength >= outCap) return false;
    out[0] = '.';
    memcpy(out + 1, base, baseBytes);
    memcpy(out + 1 + baseBytes, suffix, (size_t)suffixLength);
    out[nameLength] = '\0';
    return true;
}

static int64_t storage_publish_bytes(int parentfd, const char *path, size_t prefixLength,
                                     const char *base, size_t baseLength,
                                     const uint8_t *bytes, size_t len,
                                     const StorageBaseline *guard,
                                     struct stat *outPublishedStatus) {
    if (outPublishedStatus != NULL) memset(outPublishedStatus, 0, sizeof(*outPublishedStatus));
    uint64_t seed = ((uint64_t)arc4random() << 32) | (uint64_t)arc4random();
    seed ^= (uint64_t)(uintptr_t)path;
    int fd = -1;
    bool tempExists = false;
    char tempName[NAME_MAX + 1];
    struct stat publishedStatus;
    memset(&publishedStatus, 0, sizeof(publishedStatus));
    bool havePublishedStatus = false;
    int64_t result = CLOT_PRO_STORAGE_ERR_WRITE;

    for (unsigned attempt = 0; attempt < CLOT_PRO_STORAGE_TEMP_ATTEMPTS; attempt++) {
        uint64_t nonce = seed + (uint64_t)attempt * UINT64_C(0x9E3779B97F4A7C15);
        if (!storage_build_temp_name(tempName, sizeof(tempName), prefixLength,
                                     base, baseLength, nonce)) {
            return CLOT_PRO_STORAGE_ERR_WRITE;
        }
        fd = openat(parentfd, tempName,
                    O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            tempExists = true;
            break;
        }
        if (errno != EEXIST) return CLOT_PRO_STORAGE_ERR_WRITE;
    }
    if (fd < 0) return CLOT_PRO_STORAGE_ERR_WRITE;

    size_t written = 0;
    if (fchmod(fd, 0600) != 0) goto cleanup;
    while (written < len) {
        ssize_t count = write(fd, bytes + written, len - written);
        if (count < 0) {
            if (errno == EINTR) continue;
            goto cleanup;
        }
        if (count == 0) goto cleanup;
        written += (size_t)count;
    }
    if (fsync(fd) != 0) goto cleanup;
    if (outPublishedStatus != NULL) {
        if (fstat(fd, &publishedStatus) != 0) goto cleanup;
        havePublishedStatus = true;
    }
    if (close(fd) != 0) {
        fd = -1;
        goto cleanup;
    }
    fd = -1;

    if (guard != NULL) {
        int64_t verified = storage_verify_baseline(parentfd, base, guard);
        if (verified != CLOT_PRO_STORAGE_OK) {
            result = verified;
            goto cleanup;
        }
    }

    if (guard != NULL && !guard->present) {
        if (renameatx_np(parentfd, tempName, parentfd, base, RENAME_EXCL) != 0) {
            int renameError = errno;
            result = (renameError == EEXIST || renameError == ENOTEMPTY)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : CLOT_PRO_STORAGE_ERR_RENAME;
            goto cleanup;
        }
    } else {
        if (renameat(parentfd, tempName, parentfd, base) != 0) {
            result = CLOT_PRO_STORAGE_ERR_RENAME;
            goto cleanup;
        }
    }
    tempExists = false;
    if (outPublishedStatus != NULL && havePublishedStatus) {
        *outPublishedStatus = publishedStatus;
    }
    (void)storage_fsync_dir(parentfd);
    return CLOT_PRO_STORAGE_OK;

cleanup:
    if (fd >= 0) (void)close(fd);
    if (tempExists) (void)unlinkat(parentfd, tempName, 0);
    return result;
}

int64_t clot_pro_history_save_checked(const char *path, const uint8_t *bytes, size_t len) {
    StorageDestination dest;
    memset(&dest, 0, sizeof(dest));
    int64_t valid = storage_validate_destination(path, bytes, len, &dest);
    if (valid != CLOT_PRO_STORAGE_OK) return valid;

    StorageTrackedEntry *tracked = storage_track_lookup(path);
    if (tracked == NULL) return CLOT_PRO_STORAGE_ERR_CONFLICT;
    StorageBaseline expected = tracked->baseline;
    if (expected.present && expected.identity.st_nlink != 1) {
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }

    int parentfd = storage_open_parent_directory(dest.parent);
    if (parentfd < 0) {
        int parentError = errno;
        if (!expected.present && parentError == ENOENT) {
            char parentCopy[PATH_MAX];
            memcpy(parentCopy, dest.parent, dest.parentLength + 1);
            int64_t ready = storage_ensure_directory(parentCopy);
            if (ready != CLOT_PRO_STORAGE_OK) return ready;
            parentfd = storage_open_parent_directory(dest.parent);
        }
        if (parentfd < 0) {
            int finalError = errno;
            return (finalError == ENOENT || finalError == ENOTDIR || finalError == ELOOP)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : CLOT_PRO_STORAGE_ERR_DIRECTORY;
        }
    }

    int lockfd = storage_acquire_lock(parentfd);
    if (lockfd < 0) {
        (void)close(parentfd);
        return CLOT_PRO_STORAGE_ERR_WRITE;
    }

    int64_t verified = storage_verify_baseline(parentfd, dest.base, &expected);
    if (verified != CLOT_PRO_STORAGE_OK) {
        storage_release_lock(lockfd);
        (void)close(parentfd);
        return verified;
    }

    struct stat publishedStatus;
    memset(&publishedStatus, 0, sizeof(publishedStatus));
    int64_t result = storage_publish_bytes(parentfd, path, dest.prefixLength,
                                           dest.base, dest.baseLength,
                                           bytes, len, &expected, &publishedStatus);
    if (result == CLOT_PRO_STORAGE_OK) {
        storage_track_set_present(path, &publishedStatus);
    }
    storage_release_lock(lockfd);
    (void)close(parentfd);
    return result;
}

int64_t clot_pro_history_clear(const char *path) {
    if (path == NULL || path[0] == '\0') return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    size_t pathLength = storage_bounded_length(path);
    if (pathLength >= PATH_MAX) return CLOT_PRO_STORAGE_ERR_ARGUMENT;

    char parent[PATH_MAX];
    char base[PATH_MAX];
    if (!storage_split_path(path, pathLength, parent, sizeof(parent), base, sizeof(base))) {
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    int parentfd = storage_open_parent_directory(parent);
    if (parentfd < 0) {
        if (errno == ENOENT) {
            storage_track_set_missing(path);
            return CLOT_PRO_STORAGE_OK;
        }
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    int lockfd = storage_acquire_lock(parentfd);
    if (lockfd < 0) {
        (void)close(parentfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    int64_t result = CLOT_PRO_STORAGE_OK;
    if (unlinkat(parentfd, base, 0) != 0 && errno != ENOENT) {
        result = CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    storage_release_lock(lockfd);
    (void)close(parentfd);
    if (result == CLOT_PRO_STORAGE_OK) {
        storage_track_set_missing(path);
    }
    return result;
}

int64_t clot_pro_wall_clock_s(void) {
    time_t now = time(NULL);
    if (now == (time_t)-1) return 0;
    return (int64_t)now;
}

// ---------------------------------------------------------------------------
// Recovery marker.
// ---------------------------------------------------------------------------

static bool storage_marker_valid_with_dir(const struct stat *dir_st,
                                          const struct stat *status) {
    if (dir_st == NULL || status == NULL) return false;
    return S_ISREG(status->st_mode) &&
        (status->st_mode & (mode_t)07777) == (mode_t)0600 &&
        status->st_uid == dir_st->st_uid &&
        status->st_nlink == 1 &&
        status->st_size == 0;
}

typedef enum {
    STORAGE_MARKER_MATCH = 0,
    STORAGE_MARKER_MISMATCH = 1,
    STORAGE_MARKER_INCONCLUSIVE = 2
} StorageMarkerCheck;

// Distinguish a verified marker identity mismatch (ENOENT or different
// identity/metadata) from an inconclusive metadata lookup failure (transient
// EIO in fstatat or the parent-directory fstat). Callers must never classify
// an inconclusive local I/O error as a shared-ownership conflict (-30/-31).
static StorageMarkerCheck storage_tx_marker_check(int dirfd, const char *name,
                                                  const struct stat *expected) {
    if (dirfd < 0 || name == NULL || expected == NULL) {
        return STORAGE_MARKER_INCONCLUSIVE;
    }
    if (g_test_lock_hook != NULL) g_test_lock_hook(9);
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) {
        return STORAGE_MARKER_INCONCLUSIVE;
    }
    struct stat current;
    if (storage_fstatat_marker(dirfd, name, &current) != 0) {
        return errno == ENOENT ? STORAGE_MARKER_MISMATCH
                               : STORAGE_MARKER_INCONCLUSIVE;
    }
    if (!storage_marker_valid_with_dir(&dir_st, &current) ||
        !storage_stat_same_marker(&current, expected)) {
        return STORAGE_MARKER_MISMATCH;
    }
    return STORAGE_MARKER_MATCH;
}

static bool storage_marker_valid(int dirfd, const struct stat *status) {
    if (dirfd < 0 || status == NULL) return false;
    struct stat parent;
    if (storage_fstat_dir(dirfd, &parent) != 0) return false;
    return storage_marker_valid_with_dir(&parent, status);
}

static bool storage_observed_recovery_record(int dirfd, const struct stat *marker) {
    if (dirfd < 0 || marker == NULL) return false;
    if (!storage_marker_valid(dirfd, marker)) return false;
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) return false;
    g_observed_recovery.valid = true;
    g_observed_recovery.owner_pid = getpid();
    g_observed_recovery.dir_dev = dir_st.st_dev;
    g_observed_recovery.dir_ino = dir_st.st_ino;
    g_observed_recovery.marker = *marker;
    return true;
}

static int32_t storage_marker_is_pending_named(const char *name) {
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return 1;
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        return errno == ENOENT ? 0 : 1;
    }
    struct stat status;
    bool absent = fstatat(dirfd, name, &status, AT_SYMLINK_NOFOLLOW) != 0 &&
        errno == ENOENT;
    bool close_failed = close(dirfd) != 0;
    return (absent && !close_failed) ? 0 : 1;
}

static bool storage_existing_marker_durable(int dirfd, const char *name,
                                            const struct stat *expected,
                                            bool *out_valid,
                                            struct stat *out_stat) {
    if (out_valid != NULL) *out_valid = false;
    if (dirfd < 0 || name == NULL) return false;
    int fd = openat(dirfd, name,
                    O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return false;
    struct stat opened;
    struct stat named;
    memset(&named, 0, sizeof(named));
    bool valid = fstat(fd, &opened) == 0 && storage_marker_valid(dirfd, &opened);
    if (valid) {
        if (fstatat(dirfd, name, &named, AT_SYMLINK_NOFOLLOW) != 0 ||
            named.st_dev != opened.st_dev || named.st_ino != opened.st_ino ||
            !storage_marker_valid(dirfd, &named)) {
            valid = false;
        }
    }
    if (valid && expected != NULL &&
        (named.st_dev != expected->st_dev || named.st_ino != expected->st_ino)) {
        valid = false;
    }
    if (!valid) {
        (void)close(fd);
        return false;
    }
    if (out_valid != NULL) *out_valid = true;
    if (out_stat != NULL) *out_stat = named;
    bool file_synced = (fsync(fd) == 0);
    bool closed = (close(fd) == 0);
    bool dir_synced = (storage_fsync_dir(dirfd) == 0);
    return file_synced && closed && dir_synced;
}

static void storage_tx_unlink_owned(int dirfd, const char *name,
                                    const struct stat *owned);

static int32_t storage_marker_mark_named_ex(int dirfd, const char *name,
                                            bool *out_created,
                                            struct stat *out_stat,
                                            bool *out_has_stat,
                                            bool *out_validated,
                                            bool require_owned_discharge,
                                            int temp_discharge_fd) {
    if (out_created != NULL) *out_created = false;
    if (out_has_stat != NULL) *out_has_stat = false;
    if (out_validated != NULL) *out_validated = false;
    if (dirfd < 0 || name == NULL) return -1;
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) return -7;

    int32_t result = -7;
    // Revalidate discharge ownership under .storage.lock (after any stage-1
    // hook and before touching the marker) so a lock replacement that happened
    // while waiting for .storage.lock can never resurrect a retired marker.
    if (require_owned_discharge) {
        if (storage_discharge_ownership_lost_active()) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
            goto done;
        }
        StorageLockCheck dc = storage_discharge_lock_check_in_dir(dirfd);
        if (dc == STORAGE_LOCK_REPLACED) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
            goto done;
        }
        if (dc == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done;
        }
        if (dc != STORAGE_LOCK_VALID) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done;
        }
    }
    if (temp_discharge_fd >= 0) {
        StorageLockCheck temp = storage_lock_fd_check_in_dir(
            dirfd, temp_discharge_fd, kDischargeLockName);
        if (temp == STORAGE_LOCK_REPLACED) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
            goto done;
        }
        if (temp == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done;
        }
        if (temp != STORAGE_LOCK_VALID) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done;
        }
    }
    struct stat existing;
    if (fstatat(dirfd, name, &existing, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!storage_marker_valid(dirfd, &existing)) goto done;
        bool valid = false;
        struct stat named;
        memset(&named, 0, sizeof(named));
        bool durable = storage_existing_marker_durable(dirfd, name, &existing,
                                                       &valid, &named);
        if (durable) {
            result = 0;
            if (out_validated != NULL) *out_validated = true;
            if (out_has_stat != NULL) *out_has_stat = true;
            if (out_stat != NULL) *out_stat = named;
        } else if (valid) {
            result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
            if (out_validated != NULL) *out_validated = true;
            if (out_has_stat != NULL) *out_has_stat = true;
            if (out_stat != NULL) *out_stat = named;
        }
        goto done;
    } else if (errno != ENOENT) {
        goto done;
    }

    int fd = openat(dirfd, name,
                    O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        if (errno == EEXIST) {
            struct stat raced;
            if (fstatat(dirfd, name, &raced, AT_SYMLINK_NOFOLLOW) == 0 &&
                storage_marker_valid(dirfd, &raced)) {
                bool valid = false;
                struct stat named;
                memset(&named, 0, sizeof(named));
                bool durable = storage_existing_marker_durable(
                    dirfd, name, &raced, &valid, &named);
                if (durable) {
                    result = 0;
                    if (out_validated != NULL) *out_validated = true;
                    if (out_has_stat != NULL) *out_has_stat = true;
                    if (out_stat != NULL) *out_stat = named;
                } else if (valid) {
                    result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
                    if (out_validated != NULL) *out_validated = true;
                    if (out_has_stat != NULL) *out_has_stat = true;
                    if (out_stat != NULL) *out_stat = named;
                }
            }
        }
        goto done;
    }

    bool fchmod_ok = (fchmod(fd, 0600) == 0);
    struct stat opened;
    memset(&opened, 0, sizeof(opened));
    bool have_opened = (storage_fstat_marker(fd, &opened) == 0);
    bool file_synced = (fsync(fd) == 0);
    bool closed = (close(fd) == 0);
    if (!fchmod_ok) {
        // Genuinely broken partial create: remove only the exact file this
        // process opened, never an externally replaced entry at the same name.
        if (have_opened) storage_tx_unlink_owned(dirfd, name, &opened);
        goto done;
    }
    if (g_test_lock_hook != NULL) g_test_lock_hook(7);
    struct stat created;
    memset(&created, 0, sizeof(created));
    bool lookup_ok = (storage_fstatat_marker(dirfd, name, &created) == 0);
    bool valid_created = lookup_ok && storage_marker_valid(dirfd, &created);

    if (have_opened && lookup_ok &&
        !storage_stat_same_marker(&opened, &created)) {
        // An external writer replaced the newly created file between close()
        // and the named lookup. Never adopt the replacement as this process's
        // observation and never report durability from the unlinked fd.
        bool valid = false;
        struct stat named;
        memset(&named, 0, sizeof(named));
        bool durable = storage_existing_marker_durable(dirfd, name, &created,
                                                       &valid, &named);
        if (durable) {
            result = 0;
            if (out_created != NULL) *out_created = false;
            if (out_validated != NULL) *out_validated = true;
            if (out_has_stat != NULL) *out_has_stat = true;
            if (out_stat != NULL) *out_stat = named;
        } else if (valid) {
            result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
            if (out_created != NULL) *out_created = false;
            if (out_validated != NULL) *out_validated = true;
            if (out_has_stat != NULL) *out_has_stat = true;
            if (out_stat != NULL) *out_stat = named;
        } else {
            result = -7;
        }
        goto done;
    }

    bool dir_synced = (storage_fsync_dir(dirfd) == 0);
    if (have_opened && lookup_ok &&
        storage_stat_same_marker(&opened, &created) &&
        valid_created && file_synced && closed && dir_synced) {
        result = 0;
        if (out_created != NULL) *out_created = true;
        if (out_validated != NULL) *out_validated = true;
        if (out_has_stat != NULL) *out_has_stat = true;
        if (out_stat != NULL) *out_stat = created;
    } else {
        // The valid newly created marker is on disk: never unlink it. Report
        // unsynced durability so the caller retries syncing this exact marker.
        result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
        if (out_created != NULL) *out_created = true;
        if (out_validated != NULL) {
            *out_validated = (have_opened && lookup_ok && valid_created &&
                              storage_stat_same_marker(&opened, &created));
        }
        if (out_stat != NULL) {
            if (lookup_ok) {
                *out_stat = created;
            } else if (have_opened) {
                *out_stat = opened;
            }
        }
        if (out_has_stat != NULL) {
            *out_has_stat = (lookup_ok || have_opened);
        }
    }

done:
    storage_release_lock(lockfd);
    return result;
}

// Recreate a hardened zero-byte 0600 marker before releasing the storage lock
// after a failed post-unlink parent fsync. The caller already verified the
// marker existed, so a plain O_EXCL create is sufficient for restart visibility.
// Returns true when a valid marker is present on disk (even if durability could
// not be verified), and reports in *out_durable whether both the file fsync and
// parent-directory fsync verified.
static bool storage_marker_restore_named(int dirfd, const char *name,
                                         bool *out_durable) {
    if (out_durable != NULL) *out_durable = false;
    if (g_test_fail_restore_create > 0) {
        g_test_fail_restore_create--;
        errno = EIO;
        return false;
    }
    if (g_test_fail_restore_create < 0) {
        errno = EIO;
        return false;
    }
    bool restore_recovery = strcmp(name, kRecoveryName) == 0;
    if (g_test_lock_hook != NULL) g_test_lock_hook(6);
    int fd = openat(dirfd, name,
                    O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        if (errno != EEXIST) return false;
        // An unexpected pre-existing entry appeared before rollback recreation.
        // Verify it in place without adopting its identity, then require both
        // the existing entry's file fsync and the parent-directory fsync.
        int existing_fd = openat(dirfd, name,
                                 O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
        if (existing_fd < 0) return false;
        struct stat opened;
        struct stat named;
        bool valid = fstat(existing_fd, &opened) == 0 &&
            storage_marker_valid(dirfd, &opened);
        if (valid) {
            if (fstatat(dirfd, name, &named, AT_SYMLINK_NOFOLLOW) != 0 ||
                named.st_dev != opened.st_dev || named.st_ino != opened.st_ino ||
                !storage_marker_valid(dirfd, &named)) {
                valid = false;
            }
        }
        if (!valid) {
            (void)close(existing_fd);
            return false;
        }
        bool file_synced = (fsync(existing_fd) == 0);
        bool closed = (close(existing_fd) == 0);
        bool dir_synced = (storage_fsync_dir(dirfd) == 0);
        bool durable = file_synced && closed && dir_synced;
        if (restore_recovery) {
            if (durable) {
                storage_pending_sync_clear();
            } else {
                storage_pending_sync_record(dirfd, &named);
            }
        }
        if (out_durable != NULL) *out_durable = durable;
        return true;
    }
    bool fchmod_ok = (fchmod(fd, 0600) == 0);
    struct stat opened;
    memset(&opened, 0, sizeof(opened));
    bool have_opened = (storage_fstat_marker(fd, &opened) == 0);
    bool file_synced = (fsync(fd) == 0);
    bool closed = (close(fd) == 0);
    if (g_test_lock_hook != NULL) g_test_lock_hook(7);
    struct stat created;
    memset(&created, 0, sizeof(created));
    bool lookup_ok = (storage_fstatat_marker(dirfd, name, &created) == 0);
    bool valid_created = lookup_ok && storage_marker_valid(dirfd, &created);

    if (have_opened && lookup_ok &&
        !storage_stat_same_marker(&opened, &created)) {
        // An external writer replaced the newly restored file between close()
        // and the named lookup. Never adopt the replacement into this
        // process's recorded observation (a deliberate acknowledgment after
        // inspecting the current state is still required) and verify the
        // replacement's own durability before reporting it.
        bool valid = false;
        struct stat named;
        memset(&named, 0, sizeof(named));
        bool durable = storage_existing_marker_durable(dirfd, name, &created,
                                                       &valid, &named);
        if (!valid) return false;
        if (restore_recovery) {
            if (durable) {
                storage_pending_sync_clear();
            } else {
                storage_pending_sync_record(dirfd, &named);
            }
        }
        if (out_durable != NULL) *out_durable = durable;
        return true;
    }

    if (!have_opened || !lookup_ok || !valid_created ||
        !storage_stat_same_marker(&opened, &created)) {
        if (restore_recovery && fchmod_ok) {
            // Exclusive creation succeeded: the marker exists on disk even
            // though post-creation identity/validation failed transiently.
            // Never report rollback loss (-12), which could let a retry
            // recreate or adopt a replacement. Arm a non-creating,
            // non-adopting durability retry for this marker instead.
            storage_observed_recovery_clear();
            if (lookup_ok || have_opened) {
                storage_pending_sync_record(dirfd,
                                            lookup_ok ? &created : &opened);
                g_pending_sync_recovery.has_dir = false;
            } else {
                storage_pending_sync_record_unknown(dirfd);
            }
            if (out_durable != NULL) *out_durable = false;
            return true;
        }
        return false;
    }

    bool recorded = !restore_recovery ||
        storage_observed_recovery_record(dirfd, &created);
    if (restore_recovery && !recorded) {
        // The marker exists on disk, but its observed identity could not be
        // recorded (for example the directory identity fstat failed). Never
        // report rollback loss (-12): that would let a retry recreate/observe a
        // marker another process may already have acknowledged. Instead arm a
        // non-creating, non-adopting durability retry for this exact marker.
        storage_observed_recovery_clear();
        storage_pending_sync_record(dirfd, &created);
        g_pending_sync_recovery.has_dir = false;
        bool dir_synced = (storage_fsync_dir(dirfd) == 0);
        (void)dir_synced;
        if (out_durable != NULL) *out_durable = false;
        return true;
    }
    bool dir_synced = (storage_fsync_dir(dirfd) == 0);
    bool durable = fchmod_ok && file_synced && closed && dir_synced;
    if (restore_recovery) {
        if (durable) {
            storage_pending_sync_clear();
        } else {
            storage_pending_sync_record(dirfd, &created);
        }
    }
    if (out_durable != NULL) *out_durable = durable;
    return true;
}

static bool storage_observed_discharge_record(int dirfd,
                                              const struct stat *marker) {
    if (dirfd < 0 || marker == NULL) return false;
    if (!storage_marker_valid(dirfd, marker)) return false;
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) return false;
    g_observed_discharge.valid = true;
    g_observed_discharge.owner_pid = getpid();
    g_observed_discharge.dir_dev = dir_st.st_dev;
    g_observed_discharge.dir_ino = dir_st.st_ino;
    g_observed_discharge.marker = *marker;
    return true;
}

// Fail closed unless this process still owns the exact validated
// .discharge.lock and recovery.discharge.pending marker that established its
// discharge obligation. Caller must hold .storage.lock.
static int32_t storage_verify_owned_discharge_locked(int dirfd) {
    StorageLockCheck lock_check = storage_discharge_lock_check_in_dir(dirfd);
    if (lock_check == STORAGE_LOCK_INCONCLUSIVE) {
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (lock_check == STORAGE_LOCK_REPLACED) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
    }
    if (lock_check != STORAGE_LOCK_VALID) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) {
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (!g_observed_discharge.valid ||
        g_observed_discharge.owner_pid != getpid() ||
        g_observed_discharge.dir_dev != dir_st.st_dev ||
        g_observed_discharge.dir_ino != dir_st.st_ino) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    struct stat d_st;
    if (fstatat(dirfd, kRecoveryDischargeName, &d_st,
                AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT
            ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION
            : CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (!storage_marker_valid_with_dir(&dir_st, &d_st) ||
        !storage_stat_same_marker(&d_st, &g_observed_discharge.marker)) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    return 0;
}

// Clear a named marker under .storage.lock, optionally bound to the marker
// identity observed before any lock was taken. A newer marker identity (from
// another uncertain write) is never unlinked: the new identity is recorded
// so a later deliberate acknowledgment can clear it, and -30 is returned.
// When require_discharge_obligation is true for recovery.pending, the owned
// discharge obligation and its exact marker identity are revalidated under
// the same storage lock immediately before unlinking.
static int32_t storage_marker_clear_named_expected(int dirfd, const char *name,
                                                   const struct stat *expected,
                                                   bool update_observed,
                                                   bool require_discharge_obligation) {
    if (dirfd < 0 || name == NULL) return -9;
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) return -9;

    if (require_discharge_obligation &&
        strcmp(name, kRecoveryName) == 0) {
        int32_t obligation = storage_verify_owned_discharge_locked(dirfd);
        if (obligation != 0) {
            storage_release_lock(lockfd);
            return obligation;
        }
    }

    int32_t result = -9;
    int fd = openat(dirfd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) {
        if (errno == ENOENT) {
            struct stat dir_st;
            if (update_observed && strcmp(name, kRecoveryName) == 0 &&
                storage_fstat_dir(dirfd, &dir_st) != 0) {
                result = -9;
            } else if (update_observed && strcmp(name, kRecoveryName) == 0 &&
                       storage_rollback_lost_matches(&dir_st)) {
                storage_observed_recovery_clear();
                storage_pending_sync_clear();
                result = CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST;
            } else {
                if (update_observed) storage_observed_recovery_clear();
                if (strcmp(name, kRecoveryName) == 0) storage_pending_sync_clear();
                result = 0;
            }
        }
        goto done;
    }
    struct stat opened;
    struct stat named;
    bool valid = fstat(fd, &opened) == 0 && storage_marker_valid(dirfd, &opened);
    if (valid) {
        if (fstatat(dirfd, name, &named, AT_SYMLINK_NOFOLLOW) != 0 ||
            named.st_dev != opened.st_dev || named.st_ino != opened.st_ino ||
            !storage_marker_valid(dirfd, &named)) {
            valid = false;
        }
    }
    if (close(fd) != 0) valid = false;
    if (!valid) goto done;
    if (expected != NULL && !storage_stat_same_marker(&named, expected)) {
        if (update_observed) {
            (void)storage_observed_recovery_record(dirfd, &named);
        }
        result = CLOT_PRO_STORAGE_ERR_CONFLICT;
        goto done;
    }
    if (unlinkat(dirfd, name, 0) != 0 && errno != ENOENT) goto done;
    if (storage_fsync_dir(dirfd) != 0) {
        // Fail closed: recreate the pending marker before releasing the lock so
        // a restart still observes the recovery obligation. Report verified
        // durability (-10) only when the restored file and parent directory
        // fsync both succeeded, durability retry (-11) when the restored marker
        // exists but is unsynced, and rollback loss (-12) when recreation
        // failed so the caller re-arms publication through recovery_mark().
        bool durable = false;
        bool restored = storage_marker_restore_named(dirfd, name, &durable);
        if (!restored) {
            if (update_observed) storage_observed_recovery_clear();
            if (strcmp(name, kRecoveryName) == 0) {
                storage_rollback_lost_record(dirfd);
                storage_pending_sync_clear();
            }
            result = CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST;
        } else if (durable) {
            result = CLOT_PRO_STORAGE_ERR_RESTORED;
        } else {
            result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
        }
        goto done;
    }
    if (update_observed) storage_observed_recovery_clear();
    if (strcmp(name, kRecoveryName) == 0) {
        storage_pending_sync_clear();
        storage_rollback_lost_clear();
    }
    result = 0;

done:
    storage_release_lock(lockfd);
    return result;
}

static void storage_tx_unlink_owned(int dirfd, const char *name,
                                    const struct stat *owned) {
    if (dirfd < 0 || name == NULL || owned == NULL) return;
    if (storage_tx_marker_check(dirfd, name, owned) != STORAGE_MARKER_MATCH) {
        return;
    }
    if (unlinkat(dirfd, name, 0) == 0) {
        (void)storage_fsync_dir(dirfd);
    }
}

// Exclusively create a hardened zero-byte marker owned by the transaction.
// Returns 0 with outStatus populated, -30 when the name already exists or an
// external writer replaced the created entry, or -7 on any other failure.
// Cleanup only ever unlinks the exact identity captured from the opened fd.
static int32_t storage_tx_create_marker(int dirfd, const char *name,
                                        struct stat *outStatus) {
    if (dirfd < 0 || name == NULL || outStatus == NULL) return -7;
    int fd = openat(dirfd, name,
                    O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        return errno == EEXIST ? CLOT_PRO_STORAGE_ERR_CONFLICT
                               : CLOT_PRO_STORAGE_ERR_WRITE;
    }
    bool fchmod_ok = (fchmod(fd, 0600) == 0);
    struct stat opened;
    memset(&opened, 0, sizeof(opened));
    bool have_opened = (storage_fstat_marker(fd, &opened) == 0);
    bool file_synced = fchmod_ok && (fsync(fd) == 0);
    bool closed = (close(fd) == 0);
    if (!fchmod_ok || !file_synced || !closed) {
        if (have_opened) storage_tx_unlink_owned(dirfd, name, &opened);
        return CLOT_PRO_STORAGE_ERR_WRITE;
    }
    if (g_test_lock_hook != NULL) g_test_lock_hook(7);
    struct stat created;
    memset(&created, 0, sizeof(created));
    bool lookup_ok = (storage_fstatat_marker(dirfd, name, &created) == 0);
    if (have_opened && lookup_ok &&
        !storage_stat_same_marker(&opened, &created)) {
        // An external writer replaced the newly created marker between close()
        // and the named lookup. Never adopt or unlink the replacement.
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    if (!have_opened || !lookup_ok ||
        !storage_stat_same_marker(&opened, &created) ||
        !storage_marker_valid(dirfd, &created)) {
        if (have_opened) storage_tx_unlink_owned(dirfd, name, &opened);
        return CLOT_PRO_STORAGE_ERR_WRITE;
    }
    if (storage_fsync_dir(dirfd) != 0) {
        storage_tx_unlink_owned(dirfd, name, &opened);
        return CLOT_PRO_STORAGE_ERR_WRITE;
    }
    *outStatus = created;
    return CLOT_PRO_STORAGE_OK;
}

static bool storage_marker_preliminary_absent(int dirfd, const char *marker_name);

static int32_t storage_require_discharge_absent(int dirfd) {
    struct stat existing;
    if (fstatat(dirfd, kRecoveryDischargeName, &existing, AT_SYMLINK_NOFOLLOW) == 0) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    if (errno != ENOENT) return CLOT_PRO_STORAGE_ERR_WRITE;
    return CLOT_PRO_STORAGE_OK;
}

int32_t clot_pro_recovery_begin_tx(int32_t tx_mode,
                                   int32_t *out_provisional_discharge) {
    if (out_provisional_discharge != NULL) *out_provisional_discharge = 0;
    if (tx_mode < CLOT_PRO_TX_ORDINARY || tx_mode > CLOT_PRO_TX_DISCHARGE_RELEASE) {
        return CLOT_PRO_STORAGE_ERR_ARGUMENT;
    }
    // A forked child inherits static state and the parent's open lock fds.
    // Close only the child's duplicates (never LOCK_UN) so the parent's
    // flocks stay held, then start from clean state.
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    if (g_tx.active && g_tx.owner_pid == getpid()) {
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool holds_discharge = storage_retains_discharge_ownership();
    int dirfd = storage_open_app_directory(appdir, !holds_discharge);
    if (dirfd < 0) {
        if (holds_discharge && errno == ENOENT) {
            // The app directory vanished while this process retains discharge
            // ownership. Never create a fresh empty directory or treat the
            // missing lock as a replacement; keep the lock intact and fail
            // closed.
            return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
        }
        return -6;
    }

    // Revalidate any retained .discharge.lock descriptor against the current
    // named lock file before proceeding. A replaced lock file means this
    // process lost exclusive ownership: fail closed instead of silently
    // re-acquiring the replacement or treating the stale fd as ownership.
    // An inconclusive metadata failure preserves the live flock and fails
    // closed without claiming ownership was lost.
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);

    // Ordinary and new-discharge transactions must observe an existing durable
    // discharge obligation before touching any lock. This preliminary check is
    // lock-free so a live Pro discharge owner is never blocked by a contender
    // that merely inspects the directory.
    if (tx_mode == CLOT_PRO_TX_ORDINARY || tx_mode == CLOT_PRO_TX_DISCHARGE_NEW) {
        struct stat preliminary;
        if (fstatat(dirfd, kRecoveryDischargeName, &preliminary,
                    AT_SYMLINK_NOFOLLOW) == 0) {
            (void)close(dirfd);
            return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
        }
        if (errno != ENOENT) {
            // Transient metadata lookup failure is a local storage error, not
            // a foreign discharge obligation conflict (-31).
            (void)close(dirfd);
            return CLOT_PRO_STORAGE_ERR_WRITE;
        }
    }

    // Universal lock order: .discharge.lock (LOCK_NB) -> .control.lock
    // (LOCK_NB) -> .storage.lock (LOCK_EX). Discharge transaction modes must
    // own the process-lifetime .discharge.lock before touching any marker. A
    // live foreign owner blocks with -31 so a second process can never
    // manufacture a recovery marker that would block the live owner's release.
    bool acquired_discharge_here = false;
    int temp_discharge_fd = -1;
    if (tx_mode != CLOT_PRO_TX_ORDINARY && !owned_discharge) {
        int discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION
                : CLOT_PRO_STORAGE_ERR_WRITE;
        }
        g_discharge_lock_fd = discharge_fd;
        g_discharge_lock_pid = getpid();
        acquired_discharge_here = true;
    } else if (tx_mode == CLOT_PRO_TX_ORDINARY && !owned_discharge) {
        // Never acquire .control.lock ahead of a live Pro discharge owner.
        // Hold a temporary .discharge.lock only through the under-lock marker
        // check and creation below; ordinary transactions never retain it.
        if (g_test_lock_hook != NULL) g_test_lock_hook(3);
        temp_discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (temp_discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION
                : CLOT_PRO_STORAGE_ERR_WRITE;
        }
    }

    int control_fd = storage_acquire_control_lock(dirfd);
    if (control_fd < 0) {
        int lock_error = errno;
        if (temp_discharge_fd >= 0) storage_release_lock(temp_discharge_fd);
        if (acquired_discharge_here) storage_discharge_lock_release();
        (void)close(dirfd);
        return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
            ? CLOT_PRO_STORAGE_ERR_CONFLICT
            : CLOT_PRO_STORAGE_ERR_WRITE;
    }
    if (g_test_lock_hook != NULL) g_test_lock_hook(5);
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        storage_release_lock(control_fd);
        if (temp_discharge_fd >= 0) storage_release_lock(temp_discharge_fd);
        if (acquired_discharge_here) storage_discharge_lock_release();
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_WRITE;
    }

    int32_t result = CLOT_PRO_STORAGE_ERR_WRITE;
    struct stat marker;
    memset(&marker, 0, sizeof(marker));
    bool provisional = false;
    bool has_discharge = false;
    bool create_provisional_discharge = false;
    struct stat discharge;
    memset(&discharge, 0, sizeof(discharge));

    if (tx_mode == CLOT_PRO_TX_ORDINARY || tx_mode == CLOT_PRO_TX_DISCHARGE_NEW) {
        result = storage_require_discharge_absent(dirfd);
        if (result != CLOT_PRO_STORAGE_OK) goto done;
    } else {
        struct stat existing;
        if (fstatat(dirfd, kRecoveryDischargeName, &existing,
                    AT_SYMLINK_NOFOLLOW) == 0) {
            if (!storage_marker_valid(dirfd, &existing)) {
                result = CLOT_PRO_STORAGE_ERR_WRITE;
                goto done;
            }
            discharge = existing;
            has_discharge = true;
            provisional = false;
        } else if (errno == ENOENT) {
            provisional = true;
            create_provisional_discharge = true;
        } else {
            result = CLOT_PRO_STORAGE_ERR_WRITE;
            goto done;
        }
    }

    result = storage_tx_create_marker(dirfd, kRecoveryName, &marker);
    if (result != CLOT_PRO_STORAGE_OK) goto done;

    if (tx_mode == CLOT_PRO_TX_DISCHARGE_NEW) {
        int32_t discharge_result =
            storage_tx_create_marker(dirfd, kRecoveryDischargeName, &discharge);
        if (discharge_result == CLOT_PRO_STORAGE_OK) {
            provisional = true;
            has_discharge = true;
        } else {
            storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
            result = discharge_result == CLOT_PRO_STORAGE_ERR_CONFLICT
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION : discharge_result;
            goto done;
        }
    } else if (create_provisional_discharge) {
        int32_t discharge_result =
            storage_tx_create_marker(dirfd, kRecoveryDischargeName, &discharge);
        if (discharge_result != CLOT_PRO_STORAGE_OK) {
            storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
            result = discharge_result;
            goto done;
        }
        provisional = true;
        has_discharge = true;
    }

    // Final under-lock revalidation of lock descriptors and both required
    // marker identities before committing the transaction. Clean up only
    // proven-owned creations; any external replacement is never adopted or
    // removed.
    StorageLockCheck control_check = storage_lock_fd_check_in_dir(
        dirfd, control_fd, kControlLockName);
    if (control_check != STORAGE_LOCK_VALID) {
        if (provisional && has_discharge) {
            storage_tx_unlink_owned(dirfd, kRecoveryDischargeName, &discharge);
        }
        storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
        result = control_check == STORAGE_LOCK_REPLACED
            ? CLOT_PRO_STORAGE_ERR_CONFLICT : CLOT_PRO_STORAGE_ERR_CLEAR;
        goto done;
    }
    if (tx_mode != CLOT_PRO_TX_ORDINARY) {
        StorageLockCheck dc = storage_discharge_lock_check_in_dir(dirfd);
        if (dc != STORAGE_LOCK_VALID) {
            if (provisional && has_discharge) {
                storage_tx_unlink_owned(dirfd, kRecoveryDischargeName,
                                        &discharge);
            }
            storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
            result = dc == STORAGE_LOCK_INCONCLUSIVE
                ? CLOT_PRO_STORAGE_ERR_CLEAR
                : CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done;
        }
    }
    StorageMarkerCheck marker_check =
        storage_tx_marker_check(dirfd, kRecoveryName, &marker);
    if (marker_check != STORAGE_MARKER_MATCH) {
        if (provisional && has_discharge) {
            storage_tx_unlink_owned(dirfd, kRecoveryDischargeName, &discharge);
        }
        storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
        result = marker_check == STORAGE_MARKER_INCONCLUSIVE
            ? CLOT_PRO_STORAGE_ERR_CLEAR : CLOT_PRO_STORAGE_ERR_CONFLICT;
        goto done;
    }
    if (has_discharge) {
        StorageMarkerCheck discharge_marker_check =
            storage_tx_marker_check(dirfd, kRecoveryDischargeName, &discharge);
        if (discharge_marker_check != STORAGE_MARKER_MATCH) {
            storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
            if (provisional) {
                storage_tx_unlink_owned(dirfd, kRecoveryDischargeName,
                                        &discharge);
            }
            result = discharge_marker_check == STORAGE_MARKER_INCONCLUSIVE
                ? CLOT_PRO_STORAGE_ERR_CLEAR
                : CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done;
        }
    }
    if (tx_mode == CLOT_PRO_TX_ORDINARY) {
        int32_t absent = storage_require_discharge_absent(dirfd);
        if (absent != CLOT_PRO_STORAGE_OK) {
            storage_tx_unlink_owned(dirfd, kRecoveryName, &marker);
            result = absent;
            goto done;
        }
    }

    g_tx.active = true;
    g_tx.owner_pid = getpid();
    g_tx.tx_mode = tx_mode;
    g_tx_control_lock_fd = control_fd;
    g_tx.marker = marker;
    g_tx.provisional_discharge = provisional;
    g_tx.has_discharge = has_discharge;
    g_tx.discharge = discharge;
    g_tx.discharge_cleared = false;
    if (has_discharge &&
        (owned_discharge ||
         (tx_mode != CLOT_PRO_TX_ORDINARY && acquired_discharge_here))) {
        if (!storage_observed_discharge_record(dirfd, &discharge)) {
            storage_observed_discharge_clear();
        }
    }
    (void)storage_observed_recovery_record(dirfd, &marker);
    if (out_provisional_discharge != NULL) {
        *out_provisional_discharge = provisional ? 1 : 0;
    }
    storage_rollback_lost_clear();
    storage_pending_sync_clear();
    if (tx_mode == CLOT_PRO_TX_DISCHARGE_NEW) {
        // A freshly committed discharge transaction establishes new ownership.
        storage_discharge_ownership_lost_clear();
    }
    result = CLOT_PRO_STORAGE_OK;
    control_fd = -1;

 done:
    storage_release_lock(lockfd);
    if (control_fd >= 0) {
        storage_release_lock(control_fd);
    }
    if (temp_discharge_fd >= 0) {
        storage_release_lock(temp_discharge_fd);
    }
    if (acquired_discharge_here && result != CLOT_PRO_STORAGE_OK) {
        storage_discharge_lock_release();
    }
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_end_tx(int32_t clear_marker,
                                 int32_t clear_provisional_discharge) {
    bool owned = g_tx.active && g_tx.owner_pid == getpid();
    int control_fd = -1;
    int inherited_fd = -1;
    if (owned) {
        control_fd = g_tx_control_lock_fd;
    } else if (g_tx.active && g_tx_control_lock_fd >= 0) {
        inherited_fd = g_tx_control_lock_fd;
    }
    int32_t result = CLOT_PRO_STORAGE_OK;
    int dirfd = -1;
    int lockfd = -1;
    bool retired_provisional_discharge = false;
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) {
        result = -1;
        goto cleanup;
    }
    dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (owned) {
            // The retained transaction marker cannot be verified when the app
            // directory vanished.
            result = -9;
        } else {
            bool requested = clear_marker != 0 || clear_provisional_discharge != 0;
            result = (errno == ENOENT && !requested) ? 0 : -9;
        }
        goto cleanup;
    }
    lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        result = -9;
        goto cleanup;
    }

    bool active = owned;
    bool owns_marker = false;
    bool owns_discharge = false;

    if (active && clear_marker == 0) {
        // Retention verification: even when the caller leaves the marker on
        // disk (uncertain write or failed release), prove the durable marker
        // is still present before releasing .control.lock so the caller learns
        // retention failed and keeps retry armed.
        if (storage_tx_marker_check(dirfd, kRecoveryName, &g_tx.marker)
                != STORAGE_MARKER_MATCH) {
            result = -9;
            goto done_locked;
        }
    }
    StorageLockCheck control_check = active
        ? storage_tx_control_lock_check_in_dir(dirfd)
        : STORAGE_LOCK_NOT_HELD;
    bool control_valid = (control_check == STORAGE_LOCK_VALID);
    if (clear_marker != 0) {
        if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done_locked;
        }
        if (!control_valid) {
            result = CLOT_PRO_STORAGE_ERR_CONFLICT;
            goto done_locked;
        }
        StorageMarkerCheck marker_check =
            storage_tx_marker_check(dirfd, kRecoveryName, &g_tx.marker);
        if (marker_check != STORAGE_MARKER_MATCH) {
            result = marker_check == STORAGE_MARKER_INCONCLUSIVE
                ? CLOT_PRO_STORAGE_ERR_CLEAR
                : CLOT_PRO_STORAGE_ERR_CONFLICT;
            goto done_locked;
        }
        owns_marker = true;
    }
    if (clear_provisional_discharge != 0) {
        if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done_locked;
        }
        if (!control_valid || !g_tx.provisional_discharge) {
            result = CLOT_PRO_STORAGE_ERR_CONFLICT;
            goto done_locked;
        }
        StorageLockCheck dc = storage_discharge_lock_check_in_dir(dirfd);
        if (dc == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done_locked;
        }
        if (dc != STORAGE_LOCK_VALID) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done_locked;
        }
        StorageMarkerCheck discharge_marker_check =
            storage_tx_marker_check(dirfd, kRecoveryDischargeName,
                                    &g_tx.discharge);
        if (discharge_marker_check != STORAGE_MARKER_MATCH) {
            result = discharge_marker_check == STORAGE_MARKER_INCONCLUSIVE
                ? CLOT_PRO_STORAGE_ERR_CLEAR
                : CLOT_PRO_STORAGE_ERR_CONFLICT;
            goto done_locked;
        }
        owns_discharge = true;
    }
    if (active && g_tx.has_discharge && clear_provisional_discharge == 0 &&
        !g_tx.discharge_cleared) {
        // A retained discharge obligation must still own the current named
        // .discharge.lock before recovery.pending may be retired. If the lock
        // file was externally replaced (or already invalidated), fail closed so
        // recovery.pending stays on disk for restart protection. Transient
        // metadata failures preserve the live flock and fail closed with -9.
        StorageLockCheck dc = storage_discharge_lock_check_in_dir(dirfd);
        if (dc == STORAGE_LOCK_INCONCLUSIVE) {
            result = CLOT_PRO_STORAGE_ERR_CLEAR;
            goto done_locked;
        }
        if (dc != STORAGE_LOCK_VALID) {
            result = CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done_locked;
        }
        // A retained discharge obligation must still be the exact marker this
        // transaction captured before recovery.pending may be retired. If the
        // obligation vanished or was externally replaced during the backend
        // operation, leave recovery.pending on disk for crash recovery and
        // keep .discharge.lock held.
        StorageMarkerCheck retained_discharge_check =
            storage_tx_marker_check(dirfd, kRecoveryDischargeName,
                                    &g_tx.discharge);
        if (retained_discharge_check != STORAGE_MARKER_MATCH) {
            result = retained_discharge_check == STORAGE_MARKER_INCONCLUSIVE
                ? CLOT_PRO_STORAGE_ERR_CLEAR
                : CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            goto done_locked;
        }
    }

    if (owns_discharge) {
        if (unlinkat(dirfd, kRecoveryDischargeName, 0) != 0 && errno != ENOENT) {
            result = -9;
            goto done_locked;
        }
        if (storage_fsync_dir(dirfd) != 0) {
            bool discharge_durable = false;
            if (!storage_marker_restore_named(dirfd, kRecoveryDischargeName,
                                              &discharge_durable)) {
                result = -9;
                goto done_locked;
            }
            result = -9;
            goto done_locked;
        }
        retired_provisional_discharge = true;
    }
    if (owns_marker) {
        if (owns_discharge) {
            // The provisional discharge marker was just unlinked and its
            // parent directory fsynced. Revalidate recovery.pending against
            // the marker captured by this transaction before unlinking it so
            // an external replacement during the intervening fsync is never
            // deleted.
            if (g_test_lock_hook != NULL) g_test_lock_hook(8);
            StorageLockCheck recheck_control =
                storage_tx_control_lock_check_in_dir(dirfd);
            if (recheck_control == STORAGE_LOCK_INCONCLUSIVE) {
                result = CLOT_PRO_STORAGE_ERR_CLEAR;
                goto done_locked;
            }
            if (recheck_control != STORAGE_LOCK_VALID) {
                result = CLOT_PRO_STORAGE_ERR_CONFLICT;
                goto done_locked;
            }
            StorageMarkerCheck recheck_marker =
                storage_tx_marker_check(dirfd, kRecoveryName, &g_tx.marker);
            if (recheck_marker != STORAGE_MARKER_MATCH) {
                result = recheck_marker == STORAGE_MARKER_INCONCLUSIVE
                    ? CLOT_PRO_STORAGE_ERR_CLEAR
                    : CLOT_PRO_STORAGE_ERR_CONFLICT;
                goto done_locked;
            }
        }
        if (unlinkat(dirfd, kRecoveryName, 0) != 0 && errno != ENOENT) {
            result = storage_tx_marker_check(dirfd, kRecoveryName,
                                             &g_tx.marker) == STORAGE_MARKER_MATCH
                ? CLOT_PRO_STORAGE_ERR_RESTORED : -9;
            goto done_locked;
        }
        if (storage_fsync_dir(dirfd) != 0) {
            bool durable = false;
            bool restored = storage_marker_restore_named(dirfd, kRecoveryName,
                                                         &durable);
            if (!restored) {
                storage_observed_recovery_clear();
                storage_rollback_lost_record(dirfd);
                storage_pending_sync_clear();
                result = CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST;
            } else if (durable) {
                result = CLOT_PRO_STORAGE_ERR_RESTORED;
            } else {
                result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
            }
            goto done_locked;
        }
        storage_observed_recovery_clear();
        storage_pending_sync_clear();
        storage_rollback_lost_clear();
    }

 done_locked:
    storage_release_lock(lockfd);
 cleanup:
    if (dirfd >= 0) (void)close(dirfd);
    memset(&g_tx, 0, sizeof(g_tx));
    g_tx_control_lock_fd = -1;
    if (control_fd >= 0) {
        storage_release_lock(control_fd);
    } else if (inherited_fd >= 0) {
        (void)close(inherited_fd);
    }
    if (retired_provisional_discharge) {
        storage_discharge_lock_release();
    } else if (g_discharge_lock_fd >= 0 && g_discharge_lock_pid != getpid()) {
        (void)close(g_discharge_lock_fd);
        g_discharge_lock_fd = -1;
        g_discharge_lock_pid = 0;
        storage_observed_discharge_clear();
    }
    return result;
}

int32_t clot_pro_recovery_is_pending(void) {
    return storage_marker_is_pending_named(kRecoveryName);
}

int32_t clot_pro_recovery_mark(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    bool holds_discharge = storage_retains_discharge_ownership();
    int dirfd = storage_open_app_directory(appdir, !holds_discharge);
    if (dirfd < 0) {
        if (holds_discharge && errno == ENOENT) {
            // The app directory vanished while this process retains discharge
            // ownership. Never create a fresh empty directory or relinquish the
            // retained lock; fail closed.
            return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
        }
        return -6;
    }
    StorageLockCheck control_check =
        storage_tx_control_lock_check_in_dir(dirfd);
    if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (control_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool owns_tx = (control_check == STORAGE_LOCK_VALID);
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    int discharge_fd = -1;
    if (!owns_tx && !owned_discharge) {
        discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION : -6;
        }
    }
    int control_fd = -1;
    if (!owns_tx) {
        control_fd = storage_acquire_control_lock(dirfd);
        if (control_fd < 0) {
            int lock_error = errno;
            if (discharge_fd >= 0) storage_release_lock(discharge_fd);
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -6;
        }
    }
    bool created_here = false;
    bool validated = false;
    bool has_stat = false;
    struct stat marker_stat;
    memset(&marker_stat, 0, sizeof(marker_stat));
    int32_t result = storage_marker_mark_named_ex(
        dirfd, kRecoveryName, &created_here, &marker_stat, &has_stat,
        &validated, owned_discharge, discharge_fd);
    if (result == 0 && created_here) {
        // Only a marker created by this call becomes this process's recorded
        // observation identity, recorded directly from the locked stat. A
        // pre-existing or externally replaced marker must never silently adopt
        // its identity or replace an earlier recorded observation.
        if (!storage_observed_recovery_record(dirfd, &marker_stat)) {
            storage_observed_recovery_clear();
        }
    }
    if (result == 0) {
        storage_rollback_lost_clear();
        storage_pending_sync_clear();
    } else if (result == CLOT_PRO_STORAGE_ERR_UNSYNCED) {
        // The marker exists on disk again, but its durability sync did not
        // verify. Clear any local rollback-loss latch and arm a durability-only
        // retry for this exact marker identity (never republishing it).
        storage_rollback_lost_clear();
        if (has_stat) {
            storage_pending_sync_record(dirfd, &marker_stat);
            if (!validated) g_pending_sync_recovery.has_dir = false;
            if (created_here && validated) {
                if (!storage_observed_recovery_record(dirfd, &marker_stat)) {
                    storage_observed_recovery_clear();
                    g_pending_sync_recovery.has_dir = false;
                }
            }
        } else {
            // Neither fstat(fd) nor fstatat() captured the marker identity.
            // Arm an unknown-identity durability retry (never compare the real
            // file against a zero stat) and do not adopt any observation.
            storage_pending_sync_record_unknown(dirfd);
            storage_observed_recovery_clear();
        }
    }
    if (control_fd >= 0) {
        storage_release_lock(control_fd);
    }
    if (discharge_fd >= 0) {
        storage_release_lock(discharge_fd);
    }
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_clear(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT) {
            if (g_rollback_lost.active && g_rollback_lost.owner_pid == getpid()) {
                storage_observed_recovery_clear();
                storage_pending_sync_clear();
                return CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST;
            }
            if (storage_retains_discharge_ownership()) {
                // This process still retains discharge ownership while the
                // app directory vanished. Fail closed without releasing the
                // lock, clearing recovery observation state, or latching
                // ownership loss.
                return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            }
            storage_observed_recovery_clear();
            storage_pending_sync_clear();
            return 0;
        }
        return -9;
    }
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return -9;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) {
        (void)close(dirfd);
        return -9;
    }
    struct stat observed;
    if (fstatat(dirfd, kRecoveryName, &observed, AT_SYMLINK_NOFOLLOW) != 0) {
        if (errno == ENOENT) {
            if (storage_rollback_lost_matches(&dir_st)) {
                storage_observed_recovery_clear();
                storage_pending_sync_clear();
                (void)close(dirfd);
                return CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST;
            }
            if (owned_discharge) {
                int verify_lock = storage_acquire_lock(dirfd);
                if (verify_lock < 0) {
                    (void)close(dirfd);
                    return -9;
                }
                int32_t obligation =
                    storage_verify_owned_discharge_locked(dirfd);
                storage_release_lock(verify_lock);
                if (obligation != 0) {
                    (void)close(dirfd);
                    return obligation;
                }
            }
            storage_observed_recovery_clear();
            storage_pending_sync_clear();
            (void)close(dirfd);
            return 0;
        }
        (void)close(dirfd);
        return -9;
    }
    if (!storage_marker_valid(dirfd, &observed)) {
        (void)close(dirfd);
        return -9;
    }
    bool same_directory = g_observed_recovery.valid &&
        g_observed_recovery.owner_pid == getpid() &&
        g_observed_recovery.dir_dev == dir_st.st_dev &&
        g_observed_recovery.dir_ino == dir_st.st_ino;
    if (!same_directory ||
        !storage_stat_same_marker(&observed, &g_observed_recovery.marker)) {
        // Require a previously recorded matching identity before clearing an
        // existing marker. If this process had no recorded observation (e.g.
        // suspended by state()==2 or -30/-31), belongs to another directory,
        // or observed a different marker, record the valid current identity
        // and return -30 without touching any lock; a subsequent deliberate
        // acknowledgment after inspecting the current state may clear it.
        (void)storage_observed_recovery_record(dirfd, &observed);
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    StorageLockCheck control_check =
        storage_tx_control_lock_check_in_dir(dirfd);
    if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return -9;
    }
    if (control_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool owns_tx = (control_check == STORAGE_LOCK_VALID);
    int discharge_fd = -1;
    if (!owns_tx && !owned_discharge) {
        if (g_test_lock_hook != NULL) g_test_lock_hook(4);
        discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
        }
    }
    int control_fd = -1;
    if (!owns_tx) {
        control_fd = storage_acquire_control_lock(dirfd);
        if (control_fd < 0) {
            int lock_error = errno;
            if (discharge_fd >= 0) storage_release_lock(discharge_fd);
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
        }
        if (g_test_lock_hook != NULL) g_test_lock_hook(5);
    }
    int32_t result = storage_marker_clear_named_expected(
        dirfd, kRecoveryName, &observed, true, owned_discharge);
    if (control_fd >= 0) {
        storage_release_lock(control_fd);
    }
    if (discharge_fd >= 0) {
        storage_release_lock(discharge_fd);
    }
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_sync_observed(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT) {
            storage_pending_sync_clear();
            storage_observed_recovery_clear();
            return 0;
        }
        return -6;
    }
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return -9;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    struct stat dir_st;
    if (storage_fstat_dir(dirfd, &dir_st) != 0) {
        (void)close(dirfd);
        return -9;
    }
    bool pending_match = g_pending_sync_recovery.active &&
        g_pending_sync_recovery.owner_pid == getpid() &&
        (!g_pending_sync_recovery.has_dir ||
         (g_pending_sync_recovery.dir_dev == dir_st.st_dev &&
          g_pending_sync_recovery.dir_ino == dir_st.st_ino));

    if (pending_match && !g_pending_sync_recovery.has_marker) {
        // The pending marker exists on disk but neither fstat(fd) nor
        // fstatat() captured its identity. Never compare the real file against
        // a zero stat: verify and sync whatever valid marker is present while
        // leaving any recorded acknowledgment identity untouched.
        struct stat current;
        if (fstatat(dirfd, kRecoveryName, &current, AT_SYMLINK_NOFOLLOW) != 0) {
            if (errno == ENOENT) {
                storage_pending_sync_clear();
                storage_observed_recovery_clear();
                (void)close(dirfd);
                return 0;
            }
            (void)close(dirfd);
            return -9;
        }
        StorageLockCheck control_check =
            storage_tx_control_lock_check_in_dir(dirfd);
        if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
            (void)close(dirfd);
            return -9;
        }
        if (control_check == STORAGE_LOCK_REPLACED) {
            (void)close(dirfd);
            return CLOT_PRO_STORAGE_ERR_CONFLICT;
        }
        bool owns_tx = (control_check == STORAGE_LOCK_VALID);
        int discharge_fd = -1;
        if (!owns_tx && !owned_discharge) {
            if (g_test_lock_hook != NULL) g_test_lock_hook(4);
            discharge_fd = storage_acquire_discharge_lock(dirfd);
            if (discharge_fd < 0) {
                int lock_error = errno;
                (void)close(dirfd);
                return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                    ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION : -9;
            }
        }
        int control_fd = -1;
        if (!owns_tx) {
            control_fd = storage_acquire_control_lock(dirfd);
            if (control_fd < 0) {
                int lock_error = errno;
                if (discharge_fd >= 0) storage_release_lock(discharge_fd);
                (void)close(dirfd);
                return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                    ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
            }
            if (g_test_lock_hook != NULL) g_test_lock_hook(5);
        }
        int lockfd = storage_acquire_lock(dirfd);
        if (lockfd < 0) {
            if (control_fd >= 0) storage_release_lock(control_fd);
            if (discharge_fd >= 0) storage_release_lock(discharge_fd);
            (void)close(dirfd);
            return -9;
        }
        int32_t result = -9;
        int fd = openat(dirfd, kRecoveryName,
                        O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
        if (fd < 0) {
            if (errno == ENOENT) {
                storage_pending_sync_clear();
                storage_observed_recovery_clear();
                result = 0;
            } else {
                result = -9;
            }
        } else {
            struct stat opened;
            struct stat named;
            bool valid = fstat(fd, &opened) == 0 &&
                storage_marker_valid(dirfd, &opened);
            if (valid) {
                if (fstatat(dirfd, kRecoveryName, &named,
                            AT_SYMLINK_NOFOLLOW) != 0 ||
                    named.st_dev != opened.st_dev ||
                    named.st_ino != opened.st_ino ||
                    !storage_marker_valid(dirfd, &named)) {
                    valid = false;
                }
            }
            if (!valid) {
                (void)close(fd);
                result = -9;
            } else {
                bool synced = (fsync(fd) == 0);
                bool closed = (close(fd) == 0);
                bool dir_synced = (storage_fsync_dir(dirfd) == 0);
                if (synced && closed && dir_synced) {
                    storage_pending_sync_clear();
                    result = 0;
                } else {
                    storage_pending_sync_record(dirfd, &named);
                    result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
                }
            }
        }
        storage_release_lock(lockfd);
        if (control_fd >= 0) storage_release_lock(control_fd);
        if (discharge_fd >= 0) storage_release_lock(discharge_fd);
        (void)close(dirfd);
        return result;
    }

    const struct stat *target = NULL;
    if (pending_match && g_pending_sync_recovery.has_marker) {
        target = &g_pending_sync_recovery.marker;
    } else if (g_observed_recovery.valid &&
               g_observed_recovery.owner_pid == getpid() &&
               g_observed_recovery.dir_dev == dir_st.st_dev &&
               g_observed_recovery.dir_ino == dir_st.st_ino) {
        target = &g_observed_recovery.marker;
    }
    if (target == NULL) {
        (void)close(dirfd);
        return 0;
    }
    // Lock-free preliminary check: a positively missing marker was already
    // acknowledged by another process and a different marker identity is a
    // newer replacement that this call must neither touch nor adopt.
    struct stat current;
    if (fstatat(dirfd, kRecoveryName, &current, AT_SYMLINK_NOFOLLOW) != 0) {
        if (errno == ENOENT) {
            storage_pending_sync_clear();
            storage_observed_recovery_clear();
            (void)close(dirfd);
            return 0;
        }
        (void)close(dirfd);
        return -9;
    }
    if (!storage_stat_same_marker(&current, target)) {
        storage_pending_sync_clear();
        (void)close(dirfd);
        return 0;
    }
    StorageLockCheck control_check =
        storage_tx_control_lock_check_in_dir(dirfd);
    if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return -9;
    }
    if (control_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool owns_tx = (control_check == STORAGE_LOCK_VALID);
    int discharge_fd = -1;
    if (!owns_tx && !owned_discharge) {
        if (g_test_lock_hook != NULL) g_test_lock_hook(4);
        discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION : -9;
        }
    }
    int control_fd = -1;
    if (!owns_tx) {
        control_fd = storage_acquire_control_lock(dirfd);
        if (control_fd < 0) {
            int lock_error = errno;
            if (discharge_fd >= 0) storage_release_lock(discharge_fd);
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
        }
        if (g_test_lock_hook != NULL) g_test_lock_hook(5);
    }
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        if (control_fd >= 0) storage_release_lock(control_fd);
        if (discharge_fd >= 0) storage_release_lock(discharge_fd);
        (void)close(dirfd);
        return -9;
    }

    int32_t result = 0;
    int fd = openat(dirfd, kRecoveryName,
                    O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) {
        if (errno == ENOENT) {
            storage_pending_sync_clear();
            storage_observed_recovery_clear();
            result = 0;
        } else {
            result = -9;
        }
        goto done_locked;
    }
    struct stat opened;
    struct stat named;
    bool valid = fstat(fd, &opened) == 0 && storage_marker_valid(dirfd, &opened);
    if (valid) {
        if (fstatat(dirfd, kRecoveryName, &named, AT_SYMLINK_NOFOLLOW) != 0 ||
            named.st_dev != opened.st_dev || named.st_ino != opened.st_ino ||
            !storage_marker_valid(dirfd, &named)) {
            valid = false;
        }
    }
    if (!valid) {
        (void)close(fd);
        result = -9;
        goto done_locked;
    }
    if (!storage_stat_same_marker(&named, target)) {
        // A replacement marker appeared after the preliminary check. Leave
        // the recorded observation untouched (still the older identity).
        (void)close(fd);
        storage_pending_sync_clear();
        result = 0;
        goto done_locked;
    }
    bool synced = (fsync(fd) == 0);
    bool closed = (close(fd) == 0);
    bool dir_synced = (storage_fsync_dir(dirfd) == 0);
    if (synced && closed && dir_synced) {
        storage_pending_sync_clear();
        result = 0;
    } else {
        result = CLOT_PRO_STORAGE_ERR_UNSYNCED;
    }

 done_locked:
    storage_release_lock(lockfd);
    if (control_fd >= 0) storage_release_lock(control_fd);
    if (discharge_fd >= 0) storage_release_lock(discharge_fd);
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_discharge_is_pending(void) {
    return storage_marker_is_pending_named(kRecoveryDischargeName);
}

int32_t clot_pro_recovery_discharge_mark(void) {
    storage_discard_inherited_locks();
    if (storage_discharge_ownership_lost_active()) {
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
    }
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    bool holds_lock = storage_retains_discharge_ownership();
    int dirfd = storage_open_app_directory(appdir, !holds_lock);
    if (dirfd < 0) {
        if (holds_lock && errno == ENOENT) {
            // The app directory vanished while this process still holds
            // .discharge.lock. Never create a brand-new directory or treat
            // that as another process replacing the lock; keep the lock intact
            // and fail closed.
            return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
        }
        return -6;
    }
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    int discharge_fd = -1;
    if (!owned_discharge) {
        discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION : -6;
        }
    }
    bool has_stat = false;
    bool validated = false;
    struct stat marker_stat;
    memset(&marker_stat, 0, sizeof(marker_stat));
    int32_t result = storage_marker_mark_named_ex(
        dirfd, kRecoveryDischargeName, NULL, &marker_stat, &has_stat,
        &validated, owned_discharge, discharge_fd);
    if (result == 0 && owned_discharge && has_stat && validated) {
        if (!storage_observed_discharge_record(dirfd, &marker_stat)) {
            storage_observed_discharge_clear();
        }
    }
    if (discharge_fd >= 0) {
        storage_release_lock(discharge_fd);
    }
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_discharge_clear(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) return -1;
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT) {
            if (storage_retains_discharge_ownership()) {
                // The app directory vanished while this process retains
                // discharge ownership. Fail closed without discarding the
                // obligation, releasing the lock, or creating a new directory.
                return CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION;
            }
            if (g_tx.active && g_tx.owner_pid == getpid() &&
                g_tx_control_lock_fd >= 0 && g_tx.has_discharge) {
                g_tx.discharge_cleared = true;
            }
            storage_discharge_lock_release();
            return 0;
        }
        return -9;
    }
    StorageLockCheck control_check =
        storage_tx_control_lock_check_in_dir(dirfd);
    if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (control_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool owns_tx = (control_check == STORAGE_LOCK_VALID);
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CLEAR;
    }
    if (discharge_check == STORAGE_LOCK_REPLACED) {
        (void)close(dirfd);
        return CLOT_PRO_STORAGE_ERR_CONFLICT;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    bool discharge_tx = owns_tx && g_tx.has_discharge;
    if (!owned_discharge &&
        storage_marker_preliminary_absent(dirfd, kRecoveryDischargeName)) {
        (void)close(dirfd);
        return 0;
    }
    struct stat observed;
    memset(&observed, 0, sizeof(observed));
    if (!discharge_tx) {
        if (fstatat(dirfd, kRecoveryDischargeName, &observed,
                    AT_SYMLINK_NOFOLLOW) != 0) {
            if (errno == ENOENT) {
                if (owned_discharge) storage_discharge_lock_release();
                (void)close(dirfd);
                return 0;
            }
            (void)close(dirfd);
            return -9;
        }
        if (!storage_marker_valid(dirfd, &observed)) {
            (void)close(dirfd);
            return -9;
        }
    }
    int discharge_fd = -1;
    if (!owned_discharge) {
        discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
        }
    }
    int control_fd = -1;
    if (!owns_tx) {
        control_fd = storage_acquire_control_lock(dirfd);
        if (control_fd < 0) {
            int lock_error = errno;
            if (discharge_fd >= 0) storage_release_lock(discharge_fd);
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_STORAGE_ERR_CONFLICT : -9;
        }
    }
    int32_t result = discharge_tx
        ? storage_marker_clear_named_expected(dirfd, kRecoveryDischargeName,
                                              &g_tx.discharge, false, false)
        : storage_marker_clear_named_expected(dirfd, kRecoveryDischargeName,
                                              &observed, false, false);
    if (result == CLOT_PRO_STORAGE_OK) {
        if (discharge_tx) g_tx.discharge_cleared = true;
        if (owned_discharge) {
            storage_discharge_lock_release();
        } else if (discharge_fd >= 0) {
            storage_release_lock(discharge_fd);
            discharge_fd = -1;
        }
    } else if (!owned_discharge && discharge_fd >= 0) {
        storage_release_lock(discharge_fd);
        discharge_fd = -1;
    }
    if (control_fd >= 0) {
        storage_release_lock(control_fd);
    }
    (void)close(dirfd);
    return result;
}

// Lock-free preliminary marker check used before any lock acquisition. Returns
// true only when the marker is positively absent (ENOENT), letting startup
// probes avoid touching .control.lock/.discharge.lock/.storage.lock at all
// when there is nothing to classify.
static bool storage_marker_preliminary_absent(int dirfd, const char *marker_name) {
    struct stat status;
    if (fstatat(dirfd, marker_name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        return false;
    }
    return errno == ENOENT;
}

// Re-check a marker under .storage.lock after the live-owner lock was
// acquired first. Returns 0 for positively absent, 1 for present, and -1 for
// any other lookup error. Caller must hold .storage.lock.
static int32_t storage_marker_recheck_locked(int dirfd, const char *marker_name) {
    struct stat status;
    if (fstatat(dirfd, marker_name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        return 1;
    }
    if (errno == ENOENT) return 0;
    return CLOT_PRO_RECOVERY_ERROR;
}

int32_t clot_pro_recovery_state(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) {
        return CLOT_PRO_RECOVERY_ERROR;
    }
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT) {
            if (storage_retains_discharge_ownership()) {
                // The app directory vanished while this process retains
                // discharge ownership. Fail closed without clearing state or
                // releasing the retained lock.
                return CLOT_PRO_RECOVERY_ERROR;
            }
            storage_pending_sync_clear();
            storage_observed_recovery_clear();
            return 0;
        }
        return CLOT_PRO_RECOVERY_ERROR;
    }
    if (storage_marker_preliminary_absent(dirfd, kRecoveryName)) {
        storage_pending_sync_clear();
        storage_observed_recovery_clear();
        (void)close(dirfd);
        return 0;
    }

    StorageLockCheck control_check =
        storage_tx_control_lock_check_in_dir(dirfd);
    if (control_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_RECOVERY_ERROR;
    }
    bool owns_control = (control_check == STORAGE_LOCK_VALID);
    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_RECOVERY_ERROR;
    }
    bool owned_discharge = (discharge_check == STORAGE_LOCK_VALID);
    int probe_discharge_fd = -1;
    if (!owned_discharge) {
        probe_discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (probe_discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? 2 : CLOT_PRO_RECOVERY_ERROR;
        }
    }
    int probe_control_fd = -1;
    if (!owns_control) {
        probe_control_fd = storage_acquire_control_lock(dirfd);
        if (probe_control_fd < 0) {
            int lock_error = errno;
            if (probe_discharge_fd >= 0) storage_release_lock(probe_discharge_fd);
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? 2 : CLOT_PRO_RECOVERY_ERROR;
        }
    }
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        if (probe_control_fd >= 0) storage_release_lock(probe_control_fd);
        if (probe_discharge_fd >= 0) storage_release_lock(probe_discharge_fd);
        (void)close(dirfd);
        return CLOT_PRO_RECOVERY_ERROR;
    }
    int32_t result = storage_marker_recheck_locked(dirfd, kRecoveryName);
    if (result == 1) {
        struct stat observed;
        if (fstatat(dirfd, kRecoveryName, &observed, AT_SYMLINK_NOFOLLOW) == 0 &&
            storage_marker_valid(dirfd, &observed)) {
            (void)storage_observed_recovery_record(dirfd, &observed);
        }
    } else if (result == 0) {
        storage_pending_sync_clear();
        storage_observed_recovery_clear();
    }
    storage_release_lock(lockfd);
    if (probe_control_fd >= 0) storage_release_lock(probe_control_fd);
    if (probe_discharge_fd >= 0) storage_release_lock(probe_discharge_fd);
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_discharge_state(void) {
    storage_discard_inherited_locks();
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) {
        return CLOT_PRO_DISCHARGE_ERROR;
    }
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT && storage_retains_discharge_ownership()) {
            return CLOT_PRO_DISCHARGE_ERROR;
        }
        return errno == ENOENT ? CLOT_PRO_DISCHARGE_NONE
                               : CLOT_PRO_DISCHARGE_ERROR;
    }

    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_ERROR;
    }
    bool owns_discharge = (discharge_check == STORAGE_LOCK_VALID);
    if (!owns_discharge &&
        storage_marker_preliminary_absent(dirfd, kRecoveryDischargeName)) {
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_NONE;
    }
    int probe_discharge_fd = -1;
    if (!owns_discharge) {
        if (g_test_lock_hook != NULL) g_test_lock_hook(2);
        probe_discharge_fd = storage_acquire_discharge_lock(dirfd);
        if (probe_discharge_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_DISCHARGE_LIVE_FOREIGN
                : CLOT_PRO_DISCHARGE_ERROR;
        }
    }
    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        if (probe_discharge_fd >= 0) storage_release_lock(probe_discharge_fd);
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_ERROR;
    }
    int32_t result = storage_marker_recheck_locked(dirfd, kRecoveryDischargeName);
    storage_release_lock(lockfd);
    if (probe_discharge_fd >= 0) storage_release_lock(probe_discharge_fd);
    (void)close(dirfd);
    return result;
}

int32_t clot_pro_recovery_discharge_adopt(void) {
    char appdir[PATH_MAX];
    if (!storage_resolve_app_dir(appdir, sizeof(appdir))) {
        return CLOT_PRO_DISCHARGE_ERROR;
    }
    storage_discard_inherited_locks();
    int dirfd = storage_open_app_directory(appdir, false);
    if (dirfd < 0) {
        if (errno == ENOENT && storage_retains_discharge_ownership()) {
            return CLOT_PRO_DISCHARGE_ERROR;
        }
        return errno == ENOENT ? CLOT_PRO_DISCHARGE_NONE
                               : CLOT_PRO_DISCHARGE_ERROR;
    }

    StorageLockCheck discharge_check =
        storage_discharge_lock_check_in_dir(dirfd);
    if (discharge_check == STORAGE_LOCK_INCONCLUSIVE) {
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_ERROR;
    }
    bool owned_before = (discharge_check == STORAGE_LOCK_VALID);
    if (!owned_before &&
        storage_marker_preliminary_absent(dirfd, kRecoveryDischargeName)) {
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_NONE;
    }
    int acquired_fd = -1;
    if (!owned_before) {
        if (g_test_lock_hook != NULL) g_test_lock_hook(2);
        acquired_fd = storage_acquire_discharge_lock(dirfd);
        if (acquired_fd < 0) {
            int lock_error = errno;
            (void)close(dirfd);
            return (lock_error == EWOULDBLOCK || lock_error == EAGAIN)
                ? CLOT_PRO_DISCHARGE_LIVE_FOREIGN
                : CLOT_PRO_DISCHARGE_ERROR;
        }
    }

    int lockfd = storage_acquire_lock(dirfd);
    if (lockfd < 0) {
        if (acquired_fd >= 0) storage_release_lock(acquired_fd);
        (void)close(dirfd);
        return CLOT_PRO_DISCHARGE_ERROR;
    }

    int32_t result = CLOT_PRO_DISCHARGE_ERROR;
    struct stat status;
    if (fstatat(dirfd, kRecoveryDischargeName, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!storage_marker_valid(dirfd, &status)) {
            // Malformed marker (non-zero, permissive, symlink, hard-linked or
            // wrong owner): fail closed without claiming or retaining
            // .discharge.lock and leave both markers untouched.
            result = CLOT_PRO_DISCHARGE_ERROR;
        } else if (!storage_observed_discharge_record(dirfd, &status)) {
            result = CLOT_PRO_DISCHARGE_ERROR;
        } else {
            if (!owned_before && acquired_fd >= 0) {
                // Retain the exclusive lock in process-lifetime state before
                // the brief storage lock is released.
                g_discharge_lock_fd = acquired_fd;
                g_discharge_lock_pid = getpid();
                acquired_fd = -1;
            }
            // Fresh ownership of the discharge obligation is established.
            storage_discharge_ownership_lost_clear();
            result = CLOT_PRO_DISCHARGE_ABANDONED;
        }
    } else if (errno == ENOENT) {
        result = CLOT_PRO_DISCHARGE_NONE;
    } else {
        result = CLOT_PRO_DISCHARGE_ERROR;
    }

    storage_release_lock(lockfd);
    if (acquired_fd >= 0) storage_release_lock(acquired_fd);
    (void)close(dirfd);
    return result;
}
