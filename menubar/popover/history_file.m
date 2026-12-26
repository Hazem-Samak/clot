// Local History file bridge for the Phase 10 popover (Phase 13 persistence).
//
// The Blood History codec owns the byte format. This file only provides the
// Application Support path and byte-level file I/O for it. It is compiled
// only into the --popover build, so the standard and classic builds gain no
// filesystem code. Foundation is used only to locate Application Support and
// the main bundle identifier; the file I/O itself is POSIX. The file is
// ARC-safe: no Objective-C object is retained beyond a local scope.
//
// Exported C API (declared in Blood as an extern service):
//
//   const char *clot_history_path(void);
//       Returns "<Application Support>/<bundle id>/history.bin" in a static
//       buffer valid until process exit (the caller never frees it). The user
//       Application Support directory comes from
//       NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,
//       NSUserDomainMask, YES). The bundle identifier is used only when it is
//       one safe path component (ASCII letters, digits, '.', '-', '_'; not
//       starting with '.'); otherwise "local.clot.menubar.preview10" is used.
//       The result is computed once and cached (main thread only), including
//       failure. Returns "" (never NULL) if no path can be built. It never
//       creates directories or files.
//
//   const char *clot_history_export_path(void);
//       Returns "<Downloads>/Clot-History-YYYYMMDD-HHMMSS.csv" in a static
//       buffer valid until the next call or process exit (the caller never
//       frees it). The Downloads directory comes from
//       NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory,
//       NSUserDomainMask, YES); the timestamp is the current local time with
//       only ASCII digits and a single '-'. Computed fresh on each call
//       (main thread only). Returns "" (never NULL) if the directory is
//       unavailable, the timestamp cannot be formatted, or the path does not
//       fit in PATH_MAX. It never creates directories or files.
//
//   int64_t clot_history_read(const char *path, uint8_t *out, size_t cap);
//       Reads the regular file at path into out, bounded by cap. Returns the
//       number of bytes read (0..cap) on success; a zero-byte file returns 0.
//       On failure returns a negative code and out is unspecified.
//       Security: the parent directory is opened O_RDONLY | O_DIRECTORY |
//       O_CLOEXEC | O_NOFOLLOW, so a symlink at the app-directory component is
//       refused (normal system ancestor symlinks such as /var -> /private/var
//       still resolve normally). The leaf is opened relative to that directory
//       with O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, then fstat'ed and
//       rejected unless it is a regular file. Symlinks are refused by
//       O_NOFOLLOW (ELOOP); directories, FIFOs and devices are refused before
//       any read. O_NONBLOCK only stops a FIFO planted at path from blocking
//       open(); regular-file reads are unaffected. A file larger than cap is
//       rejected (-2), never truncated. The read loop handles EINTR and
//       partial reads and never reads more than the file's initial size. The
//       size is checked again afterwards: if the file shrank or grew, the read
//       fails (-5) instead of returning a partial or inconsistent snapshot.
//       The descriptor is closed on every path.
//
//   int64_t clot_history_save(const char *path, const uint8_t *bytes, size_t len);
//       Atomically replaces path with len bytes; len == 0 writes an empty file
//       and bytes may then be NULL. Returns 0 on success and a negative code on
//       failure, leaving any existing destination intact. This is the History
//       store entry point (normal atomic replacement). Any absolute
//       destination is accepted by the low-level bridge, not only the
//       Application Support store; CSV export uses clot_history_export below.
//       Security: missing parent directories are created with mode 0700;
//       directories that already exist are never chmod'ed or replaced. The
//       parent directory is opened O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW, so a
//       symlink at the app-directory component is refused (normal system
//       ancestor symlinks still resolve). The payload goes to a unique sibling
//       temporary file in the same directory (".<basename>.tmp.<pid>.<nonce>",
//       with the temp component capped at 1 + 64 + suffix bytes: the basename
//       portion is kept to at most 64 bytes and shortened further if needed to
//       fit NAME_MAX and PATH_MAX) opened relative to the parent descriptor
//       with O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW and mode
//       0600, then fchmod'ed to exactly 0600. The file is written completely
//       (handling EINTR and partial writes), fsync'ed, closed (checking close),
//       and renameat()ed over path, which atomically replaces the directory
//       entry itself: a symlink at path is replaced, never followed. The parent
//       directory is fsync'ed best-effort afterwards. On any failure the
//       temporary file is closed and unlinked, so no temporary file is left
//       behind and a previous destination is preserved.
//
//   int64_t clot_history_export(const char *path, const uint8_t *bytes, size_t len);
//       No-clobber atomic publish for CSV export. Writes a 0600 sibling
//       temporary file in the already-existing parent directory and publishes
//       it with renameatx_np(..., RENAME_EXCL). If path already exists (regular
//       file, symlink, directory, or any other entry), the export fails with
//       CLOT_HISTORY_ERR_EXISTS and leaves the existing entry untouched; a
//       symlink destination is never replaced or followed. The parent
//       directory must already exist and be a real directory (not a symlink):
//       this function never creates directories, never chmods the parent, and
//       never changes its permissions. It never creates or modifies Downloads
//       itself; the caller supplies the path. Invalid arguments and payloads
//       follow the same limits as clot_history_save. On failure the temporary
//       file is removed and no destination is created or changed.
//
//   int64_t clot_history_clear(const char *path);
//       unlinkat(parent, path, 0) relative to the O_DIRECTORY | O_NOFOLLOW
//       parent descriptor. Returns 0 when the entry was removed or did not
//       exist (ENOENT, including a missing parent directory); any other error
//       is negative. A symlink at the app-directory component is refused; a
//       symlink at path itself is unlinked and its target is untouched.
//       Directories are refused by unlinkat() and the bundle directory is left
//       in place. It never chmods or otherwise changes directory permissions.
//
// Return codes (stable; Blood should treat any negative value as failure):
//
//   CLOT_HISTORY_OK               0  success
//   CLOT_HISTORY_ERR_ARGUMENT    -1  invalid argument:
//                                    read:  NULL/empty/too-long (>= PATH_MAX)
//                                           path, NULL out, or cap == 0;
//                                    save/export: NULL/empty/too-long path,
//                                           path ending in '/' or naming "." or
//                                           "..", NULL bytes with len > 0, or
//                                           len above CLOT_HISTORY_MAX_SAVE_BYTES
//                                           (64 MiB);
//                                    clear: NULL/empty/too-long path.
//   CLOT_HISTORY_ERR_TOO_LARGE   -2  read: st_size is negative, exceeds cap, or
//                                    does not fit in int64_t.
//   CLOT_HISTORY_ERR_OPEN        -3  read: parent or leaf open() failed
//                                    (missing, EACCES, symlink refused by
//                                    O_NOFOLLOW, ...).
//   CLOT_HISTORY_ERR_NOT_REGULAR -4  read: the entry is not a regular file
//                                    (directory, FIFO, device, socket, ...).
//   CLOT_HISTORY_ERR_READ        -5  read: fstat/read/close failed or the file
//                                    size changed during the read.
//   CLOT_HISTORY_ERR_DIRECTORY   -6  save: a parent path is not a directory, a
//                                    parent symlink was refused, or a missing
//                                    parent could not be created.
//                                    export: parent is missing, not a directory,
//                                    or is a symlink.
//   CLOT_HISTORY_ERR_WRITE       -7  save/export: the temporary file could not
//                                    be named, created (32 total attempts,
//                                    0..31), written, fsync'ed, or closed.
//   CLOT_HISTORY_ERR_RENAME      -8  save: renameat() over the destination
//                                    failed. export: non-collision publish
//                                    failure.
//   CLOT_HISTORY_ERR_CLEAR       -9  clear: unlinkat() failed with an error
//                                    other than ENOENT, or the parent was not
//                                    an accessible real directory.
//   CLOT_HISTORY_ERR_EXISTS     -10  export: destination already exists
//                                    (collision; nothing was replaced).
//
// Threat model: this protects the user's History file and CSV export against
// accidental symlink following, truncation, partial writes, torn replacement,
// overwriting an existing export, and stale temporary files. It does not
// defend against another process that can write to the same directory or to a
// parent directory.

#import <Foundation/Foundation.h>

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/stdio.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define CLOT_HISTORY_OK 0
#define CLOT_HISTORY_ERR_ARGUMENT (-1)
#define CLOT_HISTORY_ERR_TOO_LARGE (-2)
#define CLOT_HISTORY_ERR_OPEN (-3)
#define CLOT_HISTORY_ERR_NOT_REGULAR (-4)
#define CLOT_HISTORY_ERR_READ (-5)
#define CLOT_HISTORY_ERR_DIRECTORY (-6)
#define CLOT_HISTORY_ERR_WRITE (-7)
#define CLOT_HISTORY_ERR_RENAME (-8)
#define CLOT_HISTORY_ERR_CLEAR (-9)
#define CLOT_HISTORY_ERR_EXISTS (-10)

// Generous upper bound for a single store. The History codec needs a few
// hundred KiB for a month of five-minute buckets; 64 MiB leaves ample room
// while refusing an obviously corrupt FFI length without touching bytes.
#define CLOT_HISTORY_MAX_SAVE_BYTES ((size_t)64 * 1024 * 1024)

// Upper bound for creating the temporary sibling; after this many EEXIST
// collisions the save fails instead of spinning.
#define CLOT_HISTORY_TEMP_ATTEMPTS 32u

// Maximum basename bytes copied into the temporary file name. Keeping the
// temporary name short (at most 1 + 64 + suffix bytes) leaves the temporary
// path well below PATH_MAX even for long destination names, including on
// macOS where a symlinked ancestor such as /var -> /private/var makes the
// kernel count the expanded path against its PATH_MAX-sized buffer.
#define CLOT_HISTORY_TEMP_BASENAME_MAX 64u

// Bounded length for untrusted path arguments. Returns PATH_MAX when no NUL
// appears within the first PATH_MAX bytes, which callers treat as too long
// without scanning past that bound.
static size_t historyBoundedLength(const char *text) {
    size_t length = 0;
    while (length < PATH_MAX && text[length] != '\0') length++;
    return length;
}

// Splits path into a parent directory path (no trailing slashes except root)
// and final component. Returns false for empty, trailing-slash, root-only or
// too-long paths. The caller still rejects "." and ".." for save/export.
static bool historySplitPath(const char *path, size_t pathLength,
                             char *parent, size_t parentCapacity,
                             char *base, size_t baseCapacity) {
    if (path == NULL || pathLength == 0 || pathLength >= PATH_MAX) return false;
    if (path[pathLength - 1] == '/') return false;
    size_t trimmed = pathLength;

    size_t prefixLength = trimmed;
    while (prefixLength > 0 && path[prefixLength - 1] != '/') prefixLength--;
    size_t baseLength = trimmed - prefixLength;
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

// Opens the parent directory without following a symlink at the app-directory
// (or destination-directory) component. Ancestor symlinks such as the macOS
// /var -> /private/var system link still resolve normally because O_NOFOLLOW
// only applies to the final component of the path passed to open().
static int historyOpenParentDirectory(const char *parent) {
    return open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
}

// A bundle identifier becomes one path component under Application Support.
// Accept only a conservative ASCII subset as a single component, with no
// leading dot (which also excludes "." and "..").
static bool historyBundleIdentifierIsSafe(NSString *identifier) {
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

const char *clot_history_path(void) {
    // Main thread only. Both statics are zero-initialized; cached either stays
    // "" or receives one complete path before resolved becomes true, so a
    // caller never observes partially written state.
    static char cached[PATH_MAX];
    static bool resolved = false;
    if (resolved) return cached;

    char computed[PATH_MAX];
    computed[0] = '\0';

    @autoreleasepool {
        NSArray<NSString *> *directories = NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES);
        NSString *support = directories.firstObject;
        if (support.length > 0) {
            NSString *identifier = [NSBundle mainBundle].bundleIdentifier;
            if (!historyBundleIdentifierIsSafe(identifier)) {
                identifier = @"local.clot.menubar.preview10";
            }
            NSString *file = [[support stringByAppendingPathComponent:identifier]
                stringByAppendingPathComponent:@"history.bin"];
            const char *representation = file.fileSystemRepresentation;
            if (representation != NULL) {
                size_t length = historyBoundedLength(representation);
                // Reject truncation: anything that does not fit is failure.
                if (length > 0 && length < sizeof(computed)) {
                    memcpy(computed, representation, length + 1);
                }
            }
        }
    }

    size_t length = strlen(computed);
    memcpy(cached, computed, length + 1);
    resolved = true;
    return cached;
}

const char *clot_history_export_path(void) {
    // Main thread only. Computed fresh on each call so the filename reflects
    // the export moment; the static buffer is valid until the next call or
    // process exit and is never freed by the caller. No file or directory is
    // created here.
    static char cached[PATH_MAX];
    cached[0] = '\0';

    char stamp[32];
    stamp[0] = '\0';
    time_t now = time(NULL);
    if (now == (time_t)-1) return cached;
    struct tm local;
    if (localtime_r(&now, &local) == NULL) return cached;
    // "YYYYMMDD-HHMMSS" is exactly 15 ASCII bytes; strftime returns 0 when the
    // buffer is too small. Validate every byte so the filename is sanitized.
    size_t stamped = strftime(stamp, sizeof(stamp), "%Y%m%d-%H%M%S", &local);
    if (stamped != 15u) return cached;
    for (size_t i = 0; i < stamped; i++) {
        bool digit = stamp[i] >= '0' && stamp[i] <= '9';
        bool separator = i == 8u && stamp[i] == '-';
        if (!digit && !separator) return cached;
    }

    char computed[PATH_MAX];
    computed[0] = '\0';
    @autoreleasepool {
        NSArray<NSString *> *directories = NSSearchPathForDirectoriesInDomains(
            NSDownloadsDirectory, NSUserDomainMask, YES);
        NSString *downloads = directories.firstObject;
        if (downloads.length > 0) {
            NSString *stampText = [NSString stringWithUTF8String:stamp];
            if (stampText != nil) {
                NSString *name = [NSString stringWithFormat:@"Clot-History-%@.csv", stampText];
                NSString *file = [downloads stringByAppendingPathComponent:name];
                const char *representation = file.fileSystemRepresentation;
                if (representation != NULL) {
                    size_t length = historyBoundedLength(representation);
                    // Reject truncation: anything that does not fit is failure.
                    if (length > 0 && length < sizeof(computed)) {
                        memcpy(computed, representation, length + 1);
                    }
                }
            }
        }
    }

    size_t length = strlen(computed);
    memcpy(cached, computed, length + 1);
    return cached;
}

// Create dir (and any missing parents) with mode 0700. dir is modified in
// place while splitting it into prefixes and restored before returning.
// Existing directories, including symlinks that resolve to directories, are
// accepted here as-is and never chmod'ed; the caller immediately opens the
// final parent with O_NOFOLLOW so a symlinked app directory is still refused.
// Only directories created by this call are tightened to exactly 0700 (mkdir
// is filtered by umask; chmod is best-effort).
static int64_t historyEnsureDirectory(char *dir) {
    struct stat status;
    if (stat(dir, &status) == 0) {
        return S_ISDIR(status.st_mode) ? CLOT_HISTORY_OK : CLOT_HISTORY_ERR_DIRECTORY;
    }
    if (errno != ENOENT) return CLOT_HISTORY_ERR_DIRECTORY;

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
                    return CLOT_HISTORY_ERR_DIRECTORY;
                }
            } else {
                dir[index] = saved;
                return CLOT_HISTORY_ERR_DIRECTORY;
            }
        }
        dir[index] = saved;
        while (index + 1 < length && dir[index + 1] == '/') index++;
    }

    if (stat(dir, &status) != 0 || !S_ISDIR(status.st_mode)) return CLOT_HISTORY_ERR_DIRECTORY;
    return CLOT_HISTORY_OK;
}

// Build the temporary sibling name only: "." <basename prefix> suffix. The
// name is used relative to the already-open parent descriptor. The basename
// portion is shortened when required so the final component fits within
// NAME_MAX and the full destination path still fits within PATH_MAX, capped at
// CLOT_HISTORY_TEMP_BASENAME_MAX bytes. Uniqueness comes from the pid and nonce
// in suffix plus O_EXCL, not from the basename.
static bool historyBuildTempName(char *out, size_t outCap, size_t prefixLength,
                                 const char *base, size_t baseLength, uint64_t nonce) {
    char suffix[64];
    int suffixLength = snprintf(suffix, sizeof(suffix), ".tmp.%ld.%016llx",
                                (long)getpid(), (unsigned long long)nonce);
    if (suffixLength <= 0 || (size_t)suffixLength >= sizeof(suffix)) return false;
    if (prefixLength >= PATH_MAX) return false;

    // Bytes available for the temporary file name itself, excluding the NUL.
    size_t room = (size_t)PATH_MAX - prefixLength - 1;
    if (room > (size_t)NAME_MAX) room = (size_t)NAME_MAX;

    // Leading '.', at least one basename byte, and the suffix.
    if (room < 1 + 1 + (size_t)suffixLength) return false;
    size_t baseBytes = room - 1 - (size_t)suffixLength;
    if (baseBytes > baseLength) baseBytes = baseLength;
    if (baseBytes > CLOT_HISTORY_TEMP_BASENAME_MAX) baseBytes = CLOT_HISTORY_TEMP_BASENAME_MAX;
    if (baseBytes == 0) return false;

    size_t nameLength = 1 + baseBytes + (size_t)suffixLength;
    if (nameLength >= outCap) return false;
    out[0] = '.';
    memcpy(out + 1, base, baseBytes);
    memcpy(out + 1 + baseBytes, suffix, (size_t)suffixLength);
    out[nameLength] = '\0';
    return true;
}

// Best-effort durability for the directory entry created by rename/renameat.
static void historySyncDirectory(int dirfd) {
    if (dirfd < 0) return;
    (void)fsync(dirfd);
}

typedef enum {
    HISTORY_PUBLISH_REPLACE,
    HISTORY_PUBLISH_EXCLUSIVE,
} historyPublishMode;

// Writes the payload to a unique 0600 sibling temporary file relative to
// parentfd and publishes it either as an atomic replacement (History store) or
// as an atomic no-clobber export (CSV). On any failure the temporary sibling is
// unlinked and the destination is untouched. Collisions in exclusive mode
// return CLOT_HISTORY_ERR_EXISTS.
static int64_t historyPublishBytes(int parentfd, const char *path, size_t prefixLength,
                                   const char *base, size_t baseLength,
                                   const uint8_t *bytes, size_t len, historyPublishMode mode) {
    // Nonce seed: unpredictable temporary names, unique per pid and attempt.
    // O_EXCL is what actually guarantees that an existing entry is never used.
    uint64_t seed = ((uint64_t)arc4random() << 32) | (uint64_t)arc4random();
    seed ^= (uint64_t)(uintptr_t)path;
    int fd = -1;
    bool tempExists = false;
    char tempName[NAME_MAX + 1];
    int64_t result = CLOT_HISTORY_ERR_WRITE;

    for (unsigned attempt = 0; attempt < CLOT_HISTORY_TEMP_ATTEMPTS; attempt++) {
        uint64_t nonce = seed + (uint64_t)attempt * UINT64_C(0x9E3779B97F4A7C15);
        if (!historyBuildTempName(tempName, sizeof(tempName), prefixLength, base, baseLength, nonce)) {
            return CLOT_HISTORY_ERR_WRITE; // No room for a temp sibling in this directory.
        }
        fd = openat(parentfd, tempName, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            tempExists = true;
            break;
        }
        if (errno != EEXIST) return CLOT_HISTORY_ERR_WRITE;
    }
    if (fd < 0) return CLOT_HISTORY_ERR_WRITE;

    size_t written = 0;
    // mkdir/open modes are filtered by umask; fchmod makes 0600 exact.
    if (fchmod(fd, 0600) != 0) goto cleanup;
    while (written < len) {
        ssize_t count = write(fd, bytes + written, len - written);
        if (count < 0) {
            if (errno == EINTR) continue;
            goto cleanup;
        }
        if (count == 0) goto cleanup; // Should not happen for a regular file.
        written += (size_t)count;
    }
    if (fsync(fd) != 0) goto cleanup;
    if (close(fd) != 0) {
        fd = -1; // close() released the descriptor even when it reported an error.
        goto cleanup;
    }
    fd = -1;

    if (mode == HISTORY_PUBLISH_REPLACE) {
        // renameat() atomically replaces the entry at path. If path is a
        // symlink, the symlink itself is replaced and its target is never
        // followed.
        if (renameat(parentfd, tempName, parentfd, base) != 0) {
            result = CLOT_HISTORY_ERR_RENAME;
            goto cleanup;
        }
    } else {
        // No-clobber atomic publish: an existing file, symlink or directory at
        // the destination yields EEXIST and is left untouched.
        if (renameatx_np(parentfd, tempName, parentfd, base, RENAME_EXCL) != 0) {
            int renameError = errno;
            result = (renameError == EEXIST || renameError == ENOTEMPTY)
                ? CLOT_HISTORY_ERR_EXISTS : CLOT_HISTORY_ERR_RENAME;
            goto cleanup;
        }
    }
    tempExists = false; // The temporary name no longer exists after rename.
    historySyncDirectory(parentfd);
    return CLOT_HISTORY_OK;

cleanup:
    if (fd >= 0) (void)close(fd);
    if (tempExists) (void)unlinkat(parentfd, tempName, 0); // Never leave a temp sibling.
    return result;
}

int64_t clot_history_read(const char *path, uint8_t *out, size_t cap) {
    if (path == NULL || path[0] == '\0' || out == NULL || cap == 0) {
        return CLOT_HISTORY_ERR_ARGUMENT;
    }
    size_t pathLength = historyBoundedLength(path);
    if (pathLength >= PATH_MAX) return CLOT_HISTORY_ERR_ARGUMENT;

    char parent[PATH_MAX];
    char base[PATH_MAX];
    if (!historySplitPath(path, pathLength, parent, sizeof(parent), base, sizeof(base))) {
        return CLOT_HISTORY_ERR_OPEN;
    }

    int parentfd = historyOpenParentDirectory(parent);
    if (parentfd < 0) return CLOT_HISTORY_ERR_OPEN;
    // O_NOFOLLOW refuses a symlink at path with ELOOP. O_NONBLOCK keeps a FIFO
    // placed at path from blocking open(); the fstat check below rejects every
    // non-regular entry before a single byte is read.
    int fd = openat(parentfd, base, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    (void)close(parentfd);
    if (fd < 0) return CLOT_HISTORY_ERR_OPEN;

    int64_t result = CLOT_HISTORY_ERR_READ;
    struct stat before;
    struct stat after;
    size_t wanted = 0;
    size_t received = 0;

    if (fstat(fd, &before) != 0) goto done;
    if (!S_ISREG(before.st_mode)) {
        result = CLOT_HISTORY_ERR_NOT_REGULAR;
        goto done;
    }
    // Reject oversize files outright rather than truncating them. st_size is
    // checked for negative or overflowing values before any cast.
    if (before.st_size < 0 || (uint64_t)before.st_size > (uint64_t)cap ||
        (uint64_t)before.st_size > (uint64_t)INT64_MAX) {
        result = CLOT_HISTORY_ERR_TOO_LARGE;
        goto done;
    }

    wanted = (size_t)before.st_size;
    while (received < wanted) {
        ssize_t count = read(fd, out + received, wanted - received);
        if (count < 0) {
            if (errno == EINTR) continue;
            goto done;
        }
        if (count == 0) goto done; // File shrank before the initial size was read.
        received += (size_t)count;
    }

    // Only an unchanged file size counts as a coherent snapshot. No byte past
    // the initial size is read; growth is detected via fstat instead.
    if (fstat(fd, &after) != 0) goto done;
    if (!S_ISREG(after.st_mode) || after.st_size != before.st_size) goto done;
    result = (int64_t)received;

done:
    // Keep the first error if close() also fails; otherwise report the close
    // failure instead of claiming success.
    if (close(fd) != 0 && result >= 0) result = CLOT_HISTORY_ERR_READ;
    return result;
}

// Shared validation, parent-directory handling and publish path for save and
// export. Replacement mode creates missing store parent directories (0700) and
// atomically replaces the leaf; exclusive mode requires an existing real parent
// and never creates/chmods it. Neither mode ever chmods an existing parent.
static int64_t historyPublishPath(const char *path, const uint8_t *bytes, size_t len,
                                  historyPublishMode mode) {
    if (path == NULL || path[0] == '\0') return CLOT_HISTORY_ERR_ARGUMENT;
    size_t pathLength = historyBoundedLength(path);
    if (pathLength >= PATH_MAX) return CLOT_HISTORY_ERR_ARGUMENT;
    if (len > CLOT_HISTORY_MAX_SAVE_BYTES) return CLOT_HISTORY_ERR_ARGUMENT;
    if (len > 0 && bytes == NULL) return CLOT_HISTORY_ERR_ARGUMENT;
    // A trailing slash, "." or ".." cannot name a regular destination file.
    if (path[pathLength - 1] == '/') return CLOT_HISTORY_ERR_ARGUMENT;

    char parent[PATH_MAX];
    char base[PATH_MAX];
    if (!historySplitPath(path, pathLength, parent, sizeof(parent), base, sizeof(base))) {
        return CLOT_HISTORY_ERR_ARGUMENT;
    }
    size_t baseLength = strlen(base);
    if ((baseLength == 1 && base[0] == '.') ||
        (baseLength == 2 && base[0] == '.' && base[1] == '.')) {
        return CLOT_HISTORY_ERR_ARGUMENT;
    }
    size_t prefixLength = pathLength - baseLength;

    if (mode == HISTORY_PUBLISH_REPLACE) {
        int64_t ready = historyEnsureDirectory(parent);
        if (ready < 0) return ready;
    }
    int parentfd = historyOpenParentDirectory(parent);
    if (parentfd < 0) return CLOT_HISTORY_ERR_DIRECTORY;
    int64_t result = historyPublishBytes(parentfd, path, prefixLength, base, baseLength,
                                         bytes, len, mode);
    (void)close(parentfd);
    return result;
}

int64_t clot_history_save(const char *path, const uint8_t *bytes, size_t len) {
    return historyPublishPath(path, bytes, len, HISTORY_PUBLISH_REPLACE);
}

int64_t clot_history_export(const char *path, const uint8_t *bytes, size_t len) {
    return historyPublishPath(path, bytes, len, HISTORY_PUBLISH_EXCLUSIVE);
}

int64_t clot_history_clear(const char *path) {
    if (path == NULL || path[0] == '\0') return CLOT_HISTORY_ERR_ARGUMENT;
    size_t pathLength = historyBoundedLength(path);
    if (pathLength >= PATH_MAX) return CLOT_HISTORY_ERR_ARGUMENT;

    char parent[PATH_MAX];
    char base[PATH_MAX];
    if (!historySplitPath(path, pathLength, parent, sizeof(parent), base, sizeof(base))) {
        return CLOT_HISTORY_ERR_CLEAR;
    }
    int parentfd = historyOpenParentDirectory(parent);
    if (parentfd < 0) {
        // A missing parent means the entry does not exist; anything else
        // (including a symlinked app directory) fails closed.
        return errno == ENOENT ? CLOT_HISTORY_OK : CLOT_HISTORY_ERR_CLEAR;
    }
    int64_t result = CLOT_HISTORY_OK;
    if (unlinkat(parentfd, base, 0) != 0 && errno != ENOENT) {
        result = CLOT_HISTORY_ERR_CLEAR;
    }
    (void)close(parentfd);
    return result;
}
