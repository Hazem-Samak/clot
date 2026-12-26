// Offline tests for the local History file bridge (history_file.m).
//
// Everything here is pure file I/O inside one unique directory created under
// NSTemporaryDirectory(). The real Application Support path returned by
// clot_history_path() is inspected as a string only and is never created,
// opened, cleared or read. No hardware, SMC, charging, login-item, network or
// notification APIs are touched.
//
// Return-code contract under test (must match history_file.m):
//    0  success
//   -1  invalid argument (NULL/empty/too-long path, bad destination name,
//       NULL out, cap == 0, NULL bytes with len > 0, len over 64 MiB)
//   -2  read: file larger than cap (or invalid/overflowing size)
//   -3  read: open failed (missing, permission, symlink refused by O_NOFOLLOW)
//   -4  read: entry is not a regular file (directory, FIFO, ...)
//   -5  read: I/O error, close error, or file size/metadata changed while reading
//   -6  save: parent is not a directory or missing parents cannot be created
//   -7  save: temporary file creation/write/fsync/close (or temp naming) failed
//   -8  save: rename over the destination failed
//   -9  clear: unlink failed with an error other than ENOENT
//  -10  export: destination already exists (no-clobber collision)
//  -11  upgrade_save: v1 backup could not be secured; original untouched
//  -12  save_checked: on-disk metadata/parent no longer matches the in-process
//       baseline (changed, replaced, removed, unexpected entry, symlink,
//       hard link, non-regular or unverifiable); destination untouched
//  -13  save_checked: path is not the single tracked path / has no baseline
//  -20/-21/-22 detailed read: missing / unreadable / symlink
//
// Security properties exercised below: read uses O_NOFOLLOW (symlink refused)
// and rejects non-regular entries without reading them; oversize reads are
// rejected, never truncated; save writes a 0600 sibling temporary file with
// O_CREAT|O_EXCL|O_NOFOLLOW, fsyncs it, and atomically rename()s it over the
// destination, replacing (not following) a destination symlink; failures
// leave the previous destination and directory contents untouched and never
// leave a temporary sibling behind; export publishes with RENAME_EXCL and
// refuses existing files, symlinks and directories without touching them,
// never creates missing parent directories, and never changes parent
// permissions; a symlink at the app-directory parent component is refused by
// read/save/clear while normal ancestor symlinks (such as macOS /var) still
// work; detailed reads distinguish missing, unreadable, symlink, oversize
// and non-regular entries; upgrade_save preserves a valid v1 original in a
// 0600 atomic no-clobber sibling backup (history.v1.bin) before replacing it
// with v2, requires the same stored v1 CRC and existing original/folder (no
// creation when missing), accepts only a private 0600 single-link same-owner
// identical existing backup, and fails safely on conflicting backups, unsafe
// originals and unwritable folders; clear removes any app-created backup
// sibling first and stops before the main entry if that fails, then removes
// the main entry and treats ENOENT as success; parent directories are created
// 0700 without touching existing ones. The opt-in clot_history_save_checked
// bridge and single-path metadata-only tracking (dev/ino/mode/nlink/uid/gid/
// size/nanosecond st_mtimespec, never ctime, no content reads) on detailed
// reads, raw/upgrade/checked saves and Clear are exercised below in temporary
// directories: matching baselines save, metadata changes/replacement/removal/
// hard links/symlinks/directories/expected-missing collisions (including the
// RENAME_EXCL no-clobber path) fail closed with -12, other/untracked paths
// fail closed with -13, failed saves/upgrades/Clear retain baseline, failed
// detailed reads do not establish a new baseline, same-size+mtime spoofing is
// explicitly documented as undetected metadata-only behavior, and legacy raw
// save/export/read APIs keep their prior behavior.
//
// Build and run (offline; matches menubar/build.sh warnings):
//   xcrun clang -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=13.0 \
//       -framework Foundation menubar/popover/history_file.m \
//       menubar/popover/history_file_test.m -o /tmp/test-history-file
//   /tmp/test-history-file

#import <Foundation/Foundation.h>

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

// Exported by history_file.m (no shared header is added by this work package).
extern const char *clot_history_path(void);
extern const char *clot_history_export_path(void);
extern int64_t clot_history_read(const char *path, uint8_t *out, size_t cap);
extern int64_t clot_history_read_detailed(const char *path, uint8_t *out, size_t cap);
extern int64_t clot_history_save(const char *path, const uint8_t *bytes, size_t len);
extern int64_t clot_history_save_checked(const char *path, const uint8_t *bytes, size_t len);
extern int64_t clot_history_upgrade_save(const char *path, const uint8_t *bytes, size_t len, uint32_t expectedV1Crc);
extern int64_t clot_history_export(const char *path, const uint8_t *bytes, size_t len);
extern int64_t clot_history_clear(const char *path);

// Keep in sync with history_file.m.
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
#define CLOT_HISTORY_ERR_BACKUP (-11)
#define CLOT_HISTORY_ERR_CONFLICT (-12)
#define CLOT_HISTORY_ERR_UNTRACKED (-13)
#define CLOT_HISTORY_READ_MISSING (-20)
#define CLOT_HISTORY_READ_UNREADABLE (-21)
#define CLOT_HISTORY_READ_SYMLINK (-22)
#define CLOT_HISTORY_MAX_STORE_BYTES ((size_t)656672)

static bool check(bool condition, const char *expression, const char *file, int line) {
    if (condition) return true;
    fprintf(stderr, "history_file_test: FAIL %s:%d: %s\n", file, line, expression);
    return false;
}

#define CHECK(expression) \
    do { \
        if (!check((expression), #expression, __FILE__, __LINE__)) { \
            failed = true; \
            goto cleanup; \
        } \
    } while (0)

static bool endsWith(const char *text, const char *suffix) {
    size_t textLength = strlen(text);
    size_t suffixLength = strlen(suffix);
    return textLength >= suffixLength && strcmp(text + textLength - suffixLength, suffix) == 0;
}

static bool joinPath(char *out, size_t capacity, const char *directory, const char *name) {
    int length = snprintf(out, capacity, "%s/%s", directory, name);
    return length > 0 && (size_t)length < capacity;
}

// Fixture helper: create a brand-new file with exact content.
static bool writeRawFile(const char *path, const uint8_t *bytes, size_t length) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) return false;
    size_t written = 0;
    bool ok = true;
    while (written < length) {
        ssize_t count = write(fd, bytes + written, length - written);
        if (count < 0) {
            if (errno == EINTR) continue;
            ok = false;
            break;
        }
        if (count == 0) {
            ok = false;
            break;
        }
        written += (size_t)count;
    }
    if (close(fd) != 0) ok = false;
    return ok;
}

// Fixture helper: truncate/overwrite an existing file in place (keeps inode).
static bool overwriteRawFile(const char *path, const uint8_t *bytes, size_t length) {
    int fd = open(path, O_WRONLY | O_TRUNC | O_CLOEXEC);
    if (fd < 0) return false;
    size_t written = 0;
    bool ok = true;
    while (written < length) {
        ssize_t count = write(fd, bytes + written, length - written);
        if (count < 0) {
            if (errno == EINTR) continue;
            ok = false;
            break;
        }
        if (count == 0) {
            ok = false;
            break;
        }
        written += (size_t)count;
    }
    if (close(fd) != 0) ok = false;
    return ok;
}

// Fixture helper: verify a file holds exactly expected (no more, no less).
static bool fileEquals(const char *path, const uint8_t *expected, size_t length) {
    if (length > 256) return false;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    uint8_t buffer[256];
    size_t got = 0;
    bool ok = true;
    while (got < length) {
        ssize_t count = read(fd, buffer + got, length - got);
        if (count < 0) {
            if (errno == EINTR) continue;
            ok = false;
            break;
        }
        if (count == 0) {
            ok = false;
            break;
        }
        got += (size_t)count;
    }
    if (ok) {
        uint8_t extra;
        ssize_t more;
        do {
            more = read(fd, &extra, 1);
        } while (more < 0 && errno == EINTR);
        if (more != 0) ok = false;
    }
    close(fd);
    return ok && memcmp(buffer, expected, length) == 0;
}

static void fillPattern(uint8_t *bytes, size_t length, uint8_t start, uint8_t step) {
    for (size_t i = 0; i < length; i++) {
        bytes[i] = (uint8_t)(start + i * step);
    }
}

static bool makeDir(char *out, size_t capacity, const char *root, const char *name) {
    return joinPath(out, capacity, root, name) && mkdir(out, 0700) == 0;
}

// Establish a present baseline through the detailed-read bridge and verify it
// returned exactly the expected bytes.
static bool establishPresentBaseline(const char *path, const uint8_t *bytes, size_t length) {
    if (length > 256) return false;
    uint8_t out[256];
    if (clot_history_read_detailed(path, out, sizeof(out)) != (int64_t)length) return false;
    return length == 0 || memcmp(out, bytes, length) == 0;
}

static bool establishMissingBaseline(const char *path) {
    uint8_t out[1];
    return clot_history_read_detailed(path, out, sizeof(out)) == CLOT_HISTORY_READ_MISSING;
}

static bool conflictPreserves(const char *path, const uint8_t *attempt, size_t attemptLength,
                              const uint8_t *expected, size_t expectedLength) {
    return clot_history_save_checked(path, attempt, attemptLength) == CLOT_HISTORY_ERR_CONFLICT &&
        fileEquals(path, expected, expectedLength);
}

static bool setupBaselineFile(const char *root, const char *name,
                              const uint8_t *bytes, size_t length,
                              char *dir, size_t dirCapacity,
                              char *path, size_t pathCapacity) {
    return makeDir(dir, dirCapacity, root, name) &&
        joinPath(path, pathCapacity, dir, "history.bin") &&
        writeRawFile(path, bytes, length) &&
        establishPresentBaseline(path, bytes, length);
}

static bool setupMissingFile(const char *root, const char *name,
                             char *dir, size_t dirCapacity,
                             char *path, size_t pathCapacity) {
    return makeDir(dir, dirCapacity, root, name) &&
        joinPath(path, pathCapacity, dir, "history.bin") &&
        establishMissingBaseline(path);
}

static bool setFileMtime(const char *path, struct timespec mtime) {
    struct timespec times[2];
    times[0] = mtime;
    times[1] = mtime;
    return utimensat(AT_FDCWD, path, times, 0) == 0;
}

// Number of entries other than "." and ".."; -1 when the directory cannot be read.
static int directoryEntryCount(const char *path) {
    DIR *directory = opendir(path);
    if (directory == NULL) return -1;
    int count = 0;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        count++;
    }
    closedir(directory);
    return count;
}

// True only when the directory holds exactly one entry with the given name.
// This is also how the tests assert that no temporary sibling was left behind.
static bool directoryHasOnly(const char *path, const char *name) {
    DIR *directory = opendir(path);
    if (directory == NULL) return false;
    int count = 0;
    bool match = false;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        count++;
        if (strcmp(entry->d_name, name) == 0) match = true;
    }
    closedir(directory);
    return count == 1 && match;
}

// Build a nested directory chain under root so the final directory path is
// targetLength bytes long (or one byte shorter when the remainder cannot be
// split legally). Every component stays within componentLimit bytes, which is
// kept below NAME_MAX; every intermediate path stays below PATH_MAX.
static bool createDeepDirectory(char *out, size_t capacity, const char *root, const char *first,
                                size_t targetLength, size_t componentLimit, int fill) {
    int length = snprintf(out, capacity, "%s/%s", root, first);
    if (length <= 0 || (size_t)length >= capacity) return false;
    size_t used = (size_t)length;
    if (used > targetLength) return false;
    if (mkdir(out, 0700) != 0) return false;
    while (used < targetLength) {
        size_t remaining = targetLength - used;
        if (remaining <= 1) break; // A bare "/" cannot be a component.
        size_t component = remaining - 1;
        if (component > componentLimit) component = componentLimit;
        if (used + 1 + component >= capacity) return false;
        out[used] = '/';
        memset(out + used + 1, fill, component);
        used += 1 + component;
        out[used] = '\0';
        if (mkdir(out, 0700) != 0) return false;
    }
    return true;
}

int main(void) {
    int exitStatus = EXIT_FAILURE;
    @autoreleasepool {
        bool failed = false;
        char root[PATH_MAX];
        root[0] = '\0';
        // Directory that test 7 makes read-only; kept here so cleanup can
        // restore write permission even when a check fails mid-test.
        char preserveDir[PATH_MAX];
        preserveDir[0] = '\0';

        NSString *temporary = NSTemporaryDirectory();
        const char *temporaryPath = temporary.fileSystemRepresentation;
        if (temporaryPath == NULL || temporaryPath[0] != '/') {
            fprintf(stderr, "history_file_test: FAIL NSTemporaryDirectory() unavailable\n");
            return EXIT_FAILURE;
        }
        size_t temporaryLength = strlen(temporaryPath);
        bool needsSlash = temporaryLength > 0 && temporaryPath[temporaryLength - 1] != '/';
        int templateLength = snprintf(root, sizeof(root), "%s%sclot-history-file-test.XXXXXX",
                                      temporaryPath, needsSlash ? "/" : "");
        if (templateLength <= 0 || (size_t)templateLength >= (size_t)PATH_MAX) {
            fprintf(stderr, "history_file_test: FAIL temp directory path too long\n");
            return EXIT_FAILURE;
        }
        if (mkdtemp(root) == NULL) {
            fprintf(stderr, "history_file_test: FAIL mkdtemp: %s\n", strerror(errno));
            return EXIT_FAILURE;
        }

        // 1. Application Support path shape and stability. String checks only:
        //    the real path is never created, opened, read or cleared.
        {
            const char *first = clot_history_path();
            const char *second = clot_history_path();
            const char *third = clot_history_path();
            CHECK(first != NULL);
            CHECK(first[0] != '\0');
            CHECK(first == second && first == third);
            CHECK(strcmp(first, second) == 0 && strcmp(first, third) == 0);
            CHECK(strlen(first) < (size_t)PATH_MAX);
            CHECK(endsWith(first, "/history.bin"));
            CHECK(strstr(first, "/Application Support/") != NULL);
            // A standalone test tool has no bundle identifier, so the
            // documented fallback component must be present.
            if (NSBundle.mainBundle.bundleIdentifier.length == 0) {
                CHECK(strstr(first, "/local.clot.menubar.preview10/history.bin") != NULL);
            }
        }

        // 2. save -> read round trip of arbitrary binary bytes (NULs, 0xFF, all
        //    256 byte values) with exact length and content.
        {
            char path[PATH_MAX];
            CHECK(joinPath(path, sizeof(path), root, "roundtrip.bin"));
            uint8_t payload[512];
            // An odd step modulo 256 visits every byte value (NUL and 0xFF
            // included) in the first 256 entries; the rest alternates 0x00/0xFF.
            for (size_t i = 0; i < 256; i++) {
                payload[i] = (uint8_t)(i * 37u + 11u);
            }
            for (size_t i = 256; i < sizeof(payload); i++) {
                payload[i] = (i % 2 == 0) ? 0x00 : 0xFF;
            }
            bool seen[256] = {false};
            for (size_t i = 0; i < 256; i++) seen[payload[i]] = true;
            bool coversAllBytes = true;
            for (int value = 0; value < 256; value++) {
                if (!seen[value]) coversAllBytes = false;
            }
            CHECK(coversAllBytes);
            CHECK(seen[0x00] && seen[0xFF]);

            CHECK(clot_history_save(path, payload, sizeof(payload)) == CLOT_HISTORY_OK);

            uint8_t out[600];
            memset(out, 0xA5, sizeof(out));
            CHECK(clot_history_read(path, out, sizeof(out)) == (int64_t)sizeof(payload));
            CHECK(memcmp(out, payload, sizeof(payload)) == 0);
            bool beyondUntouched = true;
            for (size_t i = sizeof(payload); i < sizeof(out); i++) {
                if (out[i] != 0xA5) beyondUntouched = false;
            }
            CHECK(beyondUntouched);

            // A buffer sized exactly to the file also succeeds.
            uint8_t exact[512];
            memset(exact, 0x5A, sizeof(exact));
            CHECK(clot_history_read(path, exact, sizeof(exact)) == (int64_t)sizeof(payload));
            CHECK(memcmp(exact, payload, sizeof(payload)) == 0);

            struct stat status;
            CHECK(lstat(path, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
        }

        // 3. save replaces existing content atomically (new inode), never
        //    leaves temporary siblings, and handles the zero-length store.
        {
            char directory[PATH_MAX];
            char path[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "replace"));
            CHECK(mkdir(directory, 0700) == 0);
            CHECK(joinPath(path, sizeof(path), directory, "history.bin"));

            uint8_t firstPayload[100];
            memset(firstPayload, 'A', sizeof(firstPayload));
            CHECK(clot_history_save(path, firstPayload, sizeof(firstPayload)) == CLOT_HISTORY_OK);
            struct stat before;
            CHECK(lstat(path, &before) == 0 && S_ISREG(before.st_mode));

            uint8_t secondPayload[37];
            for (size_t i = 0; i < sizeof(secondPayload); i++) {
                secondPayload[i] = (uint8_t)(0xF0 - i);
            }
            CHECK(clot_history_save(path, secondPayload, sizeof(secondPayload)) == CLOT_HISTORY_OK);
            struct stat after;
            CHECK(lstat(path, &after) == 0 && S_ISREG(after.st_mode));
            // The first file still existed while the temp file was created, so
            // a fresh inode proves replacement instead of in-place rewriting.
            CHECK(after.st_ino != before.st_ino);
            CHECK(after.st_size == (off_t)sizeof(secondPayload));
            CHECK((after.st_mode & 0777) == 0600);
            CHECK(directoryHasOnly(directory, "history.bin"));

            uint8_t out[128];
            memset(out, 0xCC, sizeof(out));
            CHECK(clot_history_read(path, out, sizeof(out)) == (int64_t)sizeof(secondPayload));
            CHECK(memcmp(out, secondPayload, sizeof(secondPayload)) == 0);
            bool restUntouched = true;
            for (size_t i = sizeof(secondPayload); i < sizeof(out); i++) {
                if (out[i] != 0xCC) restUntouched = false;
            }
            CHECK(restUntouched);

            // len == 0 with bytes == NULL writes an empty file atomically.
            CHECK(clot_history_save(path, NULL, 0) == CLOT_HISTORY_OK);
            CHECK(lstat(path, &after) == 0 && S_ISREG(after.st_mode));
            CHECK(after.st_size == 0);
            CHECK((after.st_mode & 0777) == 0600);
            CHECK(directoryHasOnly(directory, "history.bin"));
            uint8_t emptyOut[8];
            memset(emptyOut, 0x77, sizeof(emptyOut));
            CHECK(clot_history_read(path, emptyOut, sizeof(emptyOut)) == 0);
            CHECK(emptyOut[0] == 0x77); // A zero-byte read writes nothing.

            // A later non-empty store still replaces the empty file.
            CHECK(clot_history_save(path, secondPayload, sizeof(secondPayload)) == CLOT_HISTORY_OK);
            memset(out, 0, sizeof(out));
            CHECK(clot_history_read(path, out, sizeof(out)) == (int64_t)sizeof(secondPayload));
            CHECK(memcmp(out, secondPayload, sizeof(secondPayload)) == 0);
            CHECK(directoryHasOnly(directory, "history.bin"));
        }

        // 4. Missing parent chains are created 0700; the file is 0600; existing
        //    directories keep their permissions.
        {
            char base[PATH_MAX];
            char nested[PATH_MAX];
            char path[PATH_MAX];
            CHECK(joinPath(base, sizeof(base), root, "App Support Test"));
            CHECK(joinPath(nested, sizeof(nested), base, "SomeBundle"));
            CHECK(joinPath(path, sizeof(path), nested, "history.bin"));

            struct stat status;
            CHECK(lstat(base, &status) != 0 && errno == ENOENT);
            CHECK(lstat(nested, &status) != 0 && errno == ENOENT);

            uint8_t payload[64];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(i ^ 0x5A);
            CHECK(clot_history_save(path, payload, sizeof(payload)) == CLOT_HISTORY_OK);

            CHECK(lstat(base, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0700);
            CHECK(lstat(nested, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0700);
            CHECK(lstat(path, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
            CHECK(directoryHasOnly(nested, "history.bin"));

            uint8_t out[64];
            CHECK(clot_history_read(path, out, sizeof(out)) == (int64_t)sizeof(payload));
            CHECK(memcmp(out, payload, sizeof(payload)) == 0);

            // An existing directory keeps its mode while a missing child is created.
            char existing[PATH_MAX];
            char child[PATH_MAX];
            char childFile[PATH_MAX];
            CHECK(joinPath(existing, sizeof(existing), root, "existing-parent"));
            CHECK(mkdir(existing, 0700) == 0);
            CHECK(chmod(existing, 0755) == 0);
            CHECK(joinPath(child, sizeof(child), existing, "child"));
            CHECK(joinPath(childFile, sizeof(childFile), child, "history.bin"));
            CHECK(clot_history_save(childFile, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(existing, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0755);
            CHECK(lstat(child, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0700);
            CHECK(lstat(childFile, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(directoryHasOnly(existing, "child"));
            CHECK(directoryHasOnly(child, "history.bin"));
        }

        // 5. Read failure modes: missing, directory, symlink (O_NOFOLLOW), FIFO,
        //    oversize, overlong path, invalid arguments; and empty-file success.
        {
            char directory[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "read"));
            CHECK(mkdir(directory, 0700) == 0);
            struct stat status;
            uint8_t out[32];
            memset(out, 0x3C, sizeof(out));

            // Missing file.
            char missing[PATH_MAX];
            CHECK(joinPath(missing, sizeof(missing), directory, "missing.bin"));
            CHECK(clot_history_read(missing, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            CHECK(lstat(missing, &status) != 0 && errno == ENOENT);

            // Directory at the path (open succeeds, fstat rejects it).
            char subdir[PATH_MAX];
            CHECK(joinPath(subdir, sizeof(subdir), directory, "directory.bin"));
            CHECK(mkdir(subdir, 0700) == 0);
            CHECK(clot_history_read(subdir, out, sizeof(out)) == CLOT_HISTORY_ERR_NOT_REGULAR);

            // Regular target for symlink and size tests.
            char target[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), directory, "target.bin"));
            uint8_t payload[24];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(0x80 + i);
            CHECK(clot_history_save(target, payload, sizeof(payload)) == CLOT_HISTORY_OK);

            // Absolute symlink to a valid file: O_NOFOLLOW refuses it and the
            // output buffer stays untouched.
            char link[PATH_MAX];
            CHECK(joinPath(link, sizeof(link), directory, "link.bin"));
            CHECK(symlink(target, link) == 0);
            CHECK(clot_history_read(link, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            bool linkUntouched = true;
            for (size_t i = 0; i < sizeof(out); i++) {
                if (out[i] != 0x3C) linkUntouched = false;
            }
            CHECK(linkUntouched);

            // Relative symlink and dangling symlink are also refused.
            char relativeLink[PATH_MAX];
            CHECK(joinPath(relativeLink, sizeof(relativeLink), directory, "relative.bin"));
            CHECK(symlink("target.bin", relativeLink) == 0);
            CHECK(clot_history_read(relativeLink, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            char dangling[PATH_MAX];
            CHECK(joinPath(dangling, sizeof(dangling), directory, "dangling.bin"));
            CHECK(symlink("nowhere.bin", dangling) == 0);
            CHECK(clot_history_read(dangling, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);

            // The symlink targets are still intact and readable as regular files.
            uint8_t targetOut[24];
            CHECK(clot_history_read(target, targetOut, sizeof(targetOut)) == (int64_t)sizeof(payload));
            CHECK(memcmp(targetOut, payload, sizeof(payload)) == 0);

            // Too-small capacity is rejected distinctly, without partial output.
            uint8_t small[23];
            memset(small, 0x3C, sizeof(small));
            CHECK(clot_history_read(target, small, sizeof(small)) == CLOT_HISTORY_ERR_TOO_LARGE);
            bool smallUntouched = true;
            for (size_t i = 0; i < sizeof(small); i++) {
                if (small[i] != 0x3C) smallUntouched = false;
            }
            CHECK(smallUntouched);
            // A one-byte buffer is rejected the same way.
            uint8_t tiny[1] = {0x3C};
            CHECK(clot_history_read(target, tiny, sizeof(tiny)) == CLOT_HISTORY_ERR_TOO_LARGE);
            CHECK(tiny[0] == 0x3C);

            // Exact capacity always works.
            uint8_t exact[24];
            CHECK(clot_history_read(target, exact, sizeof(exact)) == (int64_t)sizeof(payload));
            CHECK(memcmp(exact, payload, sizeof(payload)) == 0);

            // FIFO: rejected as not regular and, thanks to O_NONBLOCK during
            // open, this test completes instead of hanging for a writer.
            char fifo[PATH_MAX];
            CHECK(joinPath(fifo, sizeof(fifo), directory, "fifo.bin"));
            CHECK(mkfifo(fifo, 0600) == 0);
            CHECK(clot_history_read(fifo, out, sizeof(out)) == CLOT_HISTORY_ERR_NOT_REGULAR);

            // Empty regular file reads successfully as zero bytes.
            char emptyPath[PATH_MAX];
            CHECK(joinPath(emptyPath, sizeof(emptyPath), directory, "empty.bin"));
            CHECK(clot_history_save(emptyPath, NULL, 0) == CLOT_HISTORY_OK);
            memset(out, 0x3C, sizeof(out));
            CHECK(clot_history_read(emptyPath, out, sizeof(out)) == 0);
            CHECK(out[0] == 0x3C);

            // Invalid arguments.
            CHECK(clot_history_read(NULL, out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read("", out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read(target, NULL, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read(target, out, 0) == CLOT_HISTORY_ERR_ARGUMENT);
            char tooLong[PATH_MAX + 16];
            memset(tooLong, 'z', PATH_MAX + 8);
            tooLong[PATH_MAX + 8] = '\0';
            CHECK(clot_history_read(tooLong, out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
        }

        // 6. clear removes only the named file, returns 0 for missing entries,
        //    refuses invalid paths and directories, and unlinks symlinks only.
        {
            char directory[PATH_MAX];
            char history[PATH_MAX];
            char keep[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "clear"));
            CHECK(mkdir(directory, 0700) == 0);
            CHECK(joinPath(history, sizeof(history), directory, "history.bin"));
            CHECK(joinPath(keep, sizeof(keep), directory, "keep.txt"));

            uint8_t payload[16];
            memset(payload, 0x42, sizeof(payload));
            CHECK(clot_history_save(history, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(writeRawFile(keep, (const uint8_t *)"keep me", 7));

            struct stat status;
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            CHECK(lstat(history, &status) != 0 && errno == ENOENT);
            CHECK(fileEquals(keep, (const uint8_t *)"keep me", 7));
            CHECK(directoryHasOnly(directory, "keep.txt"));

            // Clearing a missing file is success (idempotent).
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            char missingParent[PATH_MAX];
            CHECK(joinPath(missingParent, sizeof(missingParent), directory, "no-such-dir/history.bin"));
            CHECK(clot_history_clear(missingParent) == CLOT_HISTORY_OK);

            // Invalid paths.
            CHECK(clot_history_clear(NULL) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_clear("") == CLOT_HISTORY_ERR_ARGUMENT);
            char tooLong[PATH_MAX + 16];
            memset(tooLong, 'z', PATH_MAX + 8);
            tooLong[PATH_MAX + 8] = '\0';
            CHECK(clot_history_clear(tooLong) == CLOT_HISTORY_ERR_ARGUMENT);

            // Directories are never removed, with or without a trailing slash.
            char subdir[PATH_MAX];
            CHECK(joinPath(subdir, sizeof(subdir), directory, "subdir"));
            CHECK(mkdir(subdir, 0700) == 0);
            CHECK(clot_history_clear(subdir) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(subdir, &status) == 0 && S_ISDIR(status.st_mode));
            char subdirSlash[PATH_MAX];
            int slashLength = snprintf(subdirSlash, sizeof(subdirSlash), "%s/", subdir);
            CHECK(slashLength > 0 && (size_t)slashLength < sizeof(subdirSlash));
            CHECK(clot_history_clear(subdirSlash) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(subdir, &status) == 0 && S_ISDIR(status.st_mode));

            // A symlink at the path is unlinked; its target file is untouched.
            char link[PATH_MAX];
            CHECK(joinPath(link, sizeof(link), directory, "history-link"));
            CHECK(symlink(keep, link) == 0);
            CHECK(clot_history_clear(link) == CLOT_HISTORY_OK);
            CHECK(lstat(link, &status) != 0 && errno == ENOENT);
            CHECK(fileEquals(keep, (const uint8_t *)"keep me", 7));
            CHECK(directoryEntryCount(directory) == 2); // keep.txt and subdir only
        }

        // 7. Failed saves: invalid arguments and names, parent-is-file, destination
        //    is a directory, unwritable parent (existing file preserved), and a
        //    destination symlink replaced rather than followed.
        {
            uint8_t payload[16];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(0x20 + i);
            uint8_t replacement[9];
            for (size_t i = 0; i < sizeof(replacement); i++) replacement[i] = (uint8_t)(0xD0 + i);

            char directory[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "fail"));
            CHECK(mkdir(directory, 0700) == 0);
            char target[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), directory, "history.bin"));

            // Invalid arguments never touch the directory.
            CHECK(clot_history_save(NULL, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save("", payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save(target, NULL, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            // A length above the 64 MiB bridge cap is rejected before bytes are read.
            CHECK(clot_history_save(target, payload, (size_t)INT64_MAX) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save(target, NULL, (size_t)INT64_MAX) == CLOT_HISTORY_ERR_ARGUMENT);

            // Trailing slash, ".", ".." and overlong paths are argument errors.
            char badName[PATH_MAX];
            int length = snprintf(badName, sizeof(badName), "%s/", directory);
            CHECK(length > 0 && (size_t)length < sizeof(badName));
            CHECK(clot_history_save(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), directory, "."));
            CHECK(clot_history_save(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), directory, ".."));
            CHECK(clot_history_save(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            char tooLong[PATH_MAX + 16];
            memset(tooLong, 's', PATH_MAX + 8);
            tooLong[PATH_MAX + 8] = '\0';
            CHECK(clot_history_save(tooLong, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(directoryEntryCount(directory) == 0);

            // Parent path is a regular file: no temp or destination is created.
            char blocker[PATH_MAX];
            char blockedPath[PATH_MAX];
            char nestedBlockedPath[PATH_MAX];
            CHECK(joinPath(blocker, sizeof(blocker), directory, "blocker"));
            CHECK(writeRawFile(blocker, (const uint8_t *)"block", 5));
            CHECK(joinPath(blockedPath, sizeof(blockedPath), blocker, "history.bin"));
            CHECK(clot_history_save(blockedPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(joinPath(nestedBlockedPath, sizeof(nestedBlockedPath), blockedPath, "deeper/history.bin"));
            CHECK(clot_history_save(nestedBlockedPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(fileEquals(blocker, (const uint8_t *)"block", 5));
            CHECK(directoryHasOnly(directory, "blocker"));

            // Destination path names a directory: rename fails, the temp file is
            // removed and the directory is preserved.
            char destDirectory[PATH_MAX];
            char destDirectoryEntry[PATH_MAX];
            CHECK(joinPath(destDirectory, sizeof(destDirectory), directory, "dest-dir"));
            CHECK(mkdir(destDirectory, 0700) == 0);
            CHECK(joinPath(destDirectoryEntry, sizeof(destDirectoryEntry), destDirectory, "history.bin"));
            CHECK(mkdir(destDirectoryEntry, 0700) == 0);
            struct stat status;
            CHECK(clot_history_save(destDirectoryEntry, payload, sizeof(payload)) == CLOT_HISTORY_ERR_RENAME);
            CHECK(lstat(destDirectoryEntry, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(directoryHasOnly(destDirectory, "history.bin"));

            // Existing destination is preserved when the temporary file cannot
            // be created (read-only parent directory). Skipped for root, where
            // permission bits do not deny writes.
            char preservedPath[PATH_MAX];
            CHECK(joinPath(preserveDir, sizeof(preserveDir), root, "preserve"));
            CHECK(mkdir(preserveDir, 0700) == 0);
            CHECK(joinPath(preservedPath, sizeof(preservedPath), preserveDir, "history.bin"));
            CHECK(clot_history_save(preservedPath, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(chmod(preserveDir, 0500) == 0);
            int64_t deniedResult = CLOT_HISTORY_OK;
            if (geteuid() != 0) {
                deniedResult = clot_history_save(preservedPath, replacement, sizeof(replacement));
            }
            // Restore write permission before asserting; cleanup also restores
            // preserveDir unconditionally in case an earlier check failed.
            CHECK(chmod(preserveDir, 0700) == 0);
            if (geteuid() != 0) {
                CHECK(deniedResult == CLOT_HISTORY_ERR_WRITE);
                CHECK(fileEquals(preservedPath, payload, sizeof(payload)));
                CHECK(directoryHasOnly(preserveDir, "history.bin"));
            }
            // Once writable again the same path saves normally.
            CHECK(clot_history_save(preservedPath, replacement, sizeof(replacement)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(preservedPath, replacement, sizeof(replacement)));
            CHECK(directoryHasOnly(preserveDir, "history.bin"));

            // A symlink at the destination is replaced as a directory entry; its
            // old target is never written through.
            char symlinkDir[PATH_MAX];
            char symlinkTarget[PATH_MAX];
            char symlinkDest[PATH_MAX];
            CHECK(joinPath(symlinkDir, sizeof(symlinkDir), directory, "symlink-dest"));
            CHECK(mkdir(symlinkDir, 0700) == 0);
            CHECK(joinPath(symlinkTarget, sizeof(symlinkTarget), symlinkDir, "target.bin"));
            CHECK(joinPath(symlinkDest, sizeof(symlinkDest), symlinkDir, "history.bin"));
            CHECK(writeRawFile(symlinkTarget, (const uint8_t *)"TARGET", 6));
            CHECK(symlink(symlinkTarget, symlinkDest) == 0);
            CHECK(clot_history_save(symlinkDest, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(symlinkDest, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
            CHECK(fileEquals(symlinkDest, payload, sizeof(payload)));
            CHECK(fileEquals(symlinkTarget, (const uint8_t *)"TARGET", 6));
            CHECK(directoryEntryCount(symlinkDir) == 2);
        }

        // 8. Path-length and name-length edges.
        {
            uint8_t payload[32];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(i * 7u + 3u);
            uint8_t out[64];
            struct stat status;

            // (a) Paths of PATH_MAX bytes or more are rejected before any syscall.
            char limitDir[PATH_MAX];
            CHECK(joinPath(limitDir, sizeof(limitDir), root, "limits"));
            CHECK(mkdir(limitDir, 0700) == 0);
            size_t limitLength = strlen(limitDir);
            char overPath[PATH_MAX + 16];
            memcpy(overPath, limitDir, limitLength);
            overPath[limitLength] = '/';
            memset(overPath + limitLength + 1, 'p', PATH_MAX - limitLength - 1);
            overPath[PATH_MAX] = '\0';
            CHECK(strlen(overPath) == (size_t)PATH_MAX);
            CHECK(clot_history_save(overPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read(overPath, out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_clear(overPath) == CLOT_HISTORY_ERR_ARGUMENT);
            memcpy(overPath, limitDir, limitLength);
            overPath[limitLength] = '/';
            memset(overPath + limitLength + 1, 'q', PATH_MAX + 8 - limitLength - 1);
            overPath[PATH_MAX + 8] = '\0';
            CHECK(strlen(overPath) == (size_t)PATH_MAX + 8);
            CHECK(clot_history_save(overPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read(overPath, out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_clear(overPath) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(directoryEntryCount(limitDir) == 0);

            // (b) A deep path plus a long basename whose full path is just under
            //     PATH_MAX saves, reads, shows no temp sibling, and clears.
            char longDir[PATH_MAX];
            char longName[PATH_MAX];
            char longPath[PATH_MAX];
            CHECK(createDeepDirectory(longDir, sizeof(longDir), root, "long", 900, 200, 'd'));
            size_t longDirLength = strlen(longDir);
            size_t targetLength = (size_t)PATH_MAX - 20;
            CHECK(longDirLength < targetLength);
            size_t nameLength = targetLength - longDirLength - 1;
            CHECK(nameLength >= 40 && nameLength <= (size_t)NAME_MAX);
            for (size_t i = 0; i < nameLength; i++) longName[i] = (char)('A' + (int)(i % 26));
            longName[nameLength] = '\0';
            CHECK(joinPath(longPath, sizeof(longPath), longDir, longName));
            CHECK(strlen(longPath) == targetLength);
            CHECK(clot_history_save(longPath, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(longPath, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
            CHECK(directoryHasOnly(longDir, longName));
            memset(out, 0xEE, sizeof(out));
            CHECK(clot_history_read(longPath, out, sizeof(out)) == (int64_t)sizeof(payload));
            CHECK(memcmp(out, payload, sizeof(payload)) == 0);
            CHECK(out[sizeof(payload)] == 0xEE);
            CHECK(clot_history_clear(longPath) == CLOT_HISTORY_OK);
            CHECK(lstat(longPath, &status) != 0 && errno == ENOENT);
            CHECK(directoryEntryCount(longDir) == 0);

            // (c) A destination that fits in PATH_MAX but leaves no room for a
            //     temporary sibling fails cleanly without creating anything.
            char deepDir[PATH_MAX];
            char deepTarget[PATH_MAX];
            CHECK(createDeepDirectory(deepDir, sizeof(deepDir), root, "deep", PATH_MAX - 20, 200, 'e'));
            size_t deepDirLength = strlen(deepDir);
            CHECK(deepDirLength >= (size_t)PATH_MAX - 21 && deepDirLength <= (size_t)PATH_MAX - 20);
            CHECK(joinPath(deepTarget, sizeof(deepTarget), deepDir, "x"));
            CHECK(strlen(deepTarget) < (size_t)PATH_MAX);
            CHECK(clot_history_save(deepTarget, payload, sizeof(payload)) == CLOT_HISTORY_ERR_WRITE);
            CHECK(lstat(deepTarget, &status) != 0 && errno == ENOENT);
            CHECK(directoryEntryCount(deepDir) == 0);

            // (d) Basename of NAME_MAX bytes works; NAME_MAX + 1 fails at rename
            //     and leaves no temporary file behind.
            char nameDir[PATH_MAX];
            CHECK(joinPath(nameDir, sizeof(nameDir), root, "names"));
            CHECK(mkdir(nameDir, 0700) == 0);
            char maxName[NAME_MAX + 1];
            char maxPath[PATH_MAX];
            memset(maxName, 'm', (size_t)NAME_MAX);
            maxName[NAME_MAX] = '\0';
            CHECK(joinPath(maxPath, sizeof(maxPath), nameDir, maxName));
            CHECK(strlen(maxPath) < (size_t)PATH_MAX);
            CHECK(clot_history_save(maxPath, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(maxPath, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
            CHECK(directoryHasOnly(nameDir, maxName));
            memset(out, 0xEE, sizeof(out));
            CHECK(clot_history_read(maxPath, out, sizeof(out)) == (int64_t)sizeof(payload));
            CHECK(memcmp(out, payload, sizeof(payload)) == 0);
            CHECK(clot_history_clear(maxPath) == CLOT_HISTORY_OK);
            CHECK(directoryEntryCount(nameDir) == 0);

            char tooLongName[NAME_MAX + 2];
            char tooLongPath[PATH_MAX];
            memset(tooLongName, 'n', (size_t)NAME_MAX + 1);
            tooLongName[NAME_MAX + 1] = '\0';
            CHECK(joinPath(tooLongPath, sizeof(tooLongPath), nameDir, tooLongName));
            CHECK(strlen(tooLongPath) < (size_t)PATH_MAX);
            CHECK(clot_history_save(tooLongPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_RENAME);
            CHECK(directoryEntryCount(nameDir) == 0);
        }

        // 9. History-scale payload (512 KiB) round trip, plus oversize rejection.
        {
            char directory[PATH_MAX];
            char path[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "scale"));
            CHECK(mkdir(directory, 0700) == 0);
            CHECK(joinPath(path, sizeof(path), directory, "history.bin"));

            const size_t size = 512u * 1024u;
            uint8_t *payload = malloc(size);
            uint8_t *out = malloc(size);
            CHECK(payload != NULL && out != NULL);
            uint32_t state = 0x12345678u;
            for (size_t i = 0; i < size; i++) {
                state = state * 1664525u + 1013904223u;
                payload[i] = (uint8_t)(state >> 24);
            }
            CHECK(clot_history_save(path, payload, size) == CLOT_HISTORY_OK);
            memset(out, 0, size);
            CHECK(clot_history_read(path, out, size) == (int64_t)size);
            CHECK(memcmp(out, payload, size) == 0);

            struct stat status;
            CHECK(lstat(path, &status) == 0 && S_ISREG(status.st_mode));
            CHECK(status.st_size == (off_t)size);
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(directoryHasOnly(directory, "history.bin"));

            // One byte short of the store is rejected rather than truncated.
            CHECK(clot_history_read(path, out, size - 1) == CLOT_HISTORY_ERR_TOO_LARGE);
            free(payload);
            free(out);
        }

        // 10. Export path shape and filename safety. String checks only: the
        //     real Downloads path is never created, opened, stat'ed, read,
        //     written or cleared. clot_history_export_path() only computes a
        //     path string and creates no file or directory.
        {
            const char *exportPath = clot_history_export_path();
            CHECK(exportPath != NULL);
            CHECK(exportPath[0] != '\0');
            CHECK(strlen(exportPath) < (size_t)PATH_MAX);
            CHECK(exportPath[0] == '/');
            CHECK(strstr(exportPath, "/Downloads/") != NULL);
            CHECK(endsWith(exportPath, ".csv"));
            CHECK(strstr(exportPath, "//") == NULL);
            CHECK(strstr(exportPath, "/../") == NULL);
            CHECK(strstr(exportPath, "/./") == NULL);

            // The basename must be exactly Clot-History-YYYYMMDD-HHMMSS.csv.
            const char *base = strrchr(exportPath, '/');
            CHECK(base != NULL);
            base++;
            size_t baseLength = strlen(base);
            CHECK(baseLength == strlen("Clot-History-YYYYMMDD-HHMMSS.csv"));
            CHECK(strncmp(base, "Clot-History-", 13) == 0);
            CHECK(base[21] == '-');
            CHECK(strcmp(base + baseLength - 4, ".csv") == 0);
            // Only ASCII digits in the date/time fields and one separator dash;
            // the suffix was verified to be ".csv" above.
            for (size_t i = 13; i < baseLength - 4; i++) {
                char character = base[i];
                bool digit = character >= '0' && character <= '9';
                bool separator = character == '-' && i == 21;
                CHECK(digit || separator);
            }
            // No control, whitespace, path-separator or non-ASCII bytes.
            for (size_t i = 0; i < baseLength; i++) {
                unsigned char character = (unsigned char)base[i];
                CHECK(character >= 0x21 && character <= 0x7e &&
                      character != '/' && character != '\\');
            }

            // A second call stays valid in the same shape (the timestamp may
            // advance by one second); no file is touched either way.
            const char *again = clot_history_export_path();
            CHECK(again != NULL);
            CHECK(again[0] != '\0');
            CHECK(strstr(again, "/Downloads/") != NULL);
            CHECK(endsWith(again, ".csv"));
        }

        // 11. CSV export uses no-clobber atomic publish: collisions leave the
        //     existing file, symlink or directory untouched, missing parent
        //     directories are never created, and parent permissions are never
        //     changed. All paths are synthetic temp-directory paths; the real
        //     Downloads directory is never touched.
        {
            uint8_t payload[24];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(0x60 + i);
            uint8_t replacement[9];
            for (size_t i = 0; i < sizeof(replacement); i++) replacement[i] = (uint8_t)(0xC0 + i);

            char downloads[PATH_MAX];
            CHECK(joinPath(downloads, sizeof(downloads), root, "Downloads"));
            CHECK(mkdir(downloads, 0755) == 0);
            CHECK(chmod(downloads, 0755) == 0);
            struct stat status;
            CHECK(lstat(downloads, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0755);

            // First export creates a 0600 regular file with exact bytes, leaves
            // no temporary sibling, and leaves the parent directory mode alone.
            char path[PATH_MAX];
            CHECK(joinPath(path, sizeof(path), downloads, "Clot-History-20261226-120000.csv"));
            CHECK(clot_history_export(path, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(path, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(payload));
            CHECK(fileEquals(path, payload, sizeof(payload)));
            CHECK(directoryHasOnly(downloads, "Clot-History-20261226-120000.csv"));
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);

            // A same-name export collides: returns the distinct collision code,
            // preserves the existing bytes/inode, and leaves no temp sibling.
            struct stat beforeCollision;
            CHECK(lstat(path, &beforeCollision) == 0);
            CHECK(clot_history_export(path, replacement, sizeof(replacement)) == CLOT_HISTORY_ERR_EXISTS);
            struct stat afterCollision;
            CHECK(lstat(path, &afterCollision) == 0 && S_ISREG(afterCollision.st_mode));
            CHECK(afterCollision.st_ino == beforeCollision.st_ino);
            CHECK(afterCollision.st_size == beforeCollision.st_size);
            CHECK((afterCollision.st_mode & 0777) == 0600);
            CHECK(fileEquals(path, payload, sizeof(payload)));
            CHECK(directoryHasOnly(downloads, "Clot-History-20261226-120000.csv"));
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);

            // Collision with a symlink leaves the symlink and its target intact.
            char target[PATH_MAX];
            char linkPath[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), downloads, "existing-target.txt"));
            CHECK(writeRawFile(target, (const uint8_t *)"TARGET", 6));
            CHECK(joinPath(linkPath, sizeof(linkPath), downloads, "Clot-History-20261226-120001.csv"));
            CHECK(symlink(target, linkPath) == 0);
            CHECK(clot_history_export(linkPath, replacement, sizeof(replacement)) == CLOT_HISTORY_ERR_EXISTS);
            CHECK(lstat(linkPath, &status) == 0 && S_ISLNK(status.st_mode));
            CHECK(fileEquals(target, (const uint8_t *)"TARGET", 6));
            CHECK(directoryEntryCount(downloads) == 3);

            // Collision with a directory leaves the directory in place.
            char dirDest[PATH_MAX];
            CHECK(joinPath(dirDest, sizeof(dirDest), downloads, "Clot-History-20261226-120002.csv"));
            CHECK(mkdir(dirDest, 0700) == 0);
            CHECK(clot_history_export(dirDest, replacement, sizeof(replacement)) == CLOT_HISTORY_ERR_EXISTS);
            CHECK(lstat(dirDest, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(directoryEntryCount(downloads) == 4);
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);

            // Zero-length export is allowed once; a second attempt collides.
            char emptyExport[PATH_MAX];
            CHECK(joinPath(emptyExport, sizeof(emptyExport), downloads, "empty.csv"));
            CHECK(clot_history_export(emptyExport, NULL, 0) == CLOT_HISTORY_OK);
            CHECK(lstat(emptyExport, &status) == 0 && S_ISREG(status.st_mode) && status.st_size == 0);
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(clot_history_export(emptyExport, payload, sizeof(payload)) == CLOT_HISTORY_ERR_EXISTS);
            CHECK(lstat(emptyExport, &status) == 0 && status.st_size == 0);

            // Invalid export arguments fail without changing the directory.
            int entriesBeforeInvalid = directoryEntryCount(downloads);
            CHECK(clot_history_export(NULL, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_export("", payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_export(path, NULL, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_export(path, payload, (size_t)INT64_MAX) == CLOT_HISTORY_ERR_ARGUMENT);
            char badName[PATH_MAX];
            int badLength = snprintf(badName, sizeof(badName), "%s/", downloads);
            CHECK(badLength > 0 && (size_t)badLength < sizeof(badName));
            CHECK(clot_history_export(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), downloads, "."));
            CHECK(clot_history_export(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), downloads, ".."));
            CHECK(clot_history_export(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            char tooLong[PATH_MAX + 16];
            memset(tooLong, 'x', PATH_MAX + 8);
            tooLong[PATH_MAX + 8] = '\0';
            CHECK(clot_history_export(tooLong, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(directoryEntryCount(downloads) == entriesBeforeInvalid);
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);

            // Missing parent directory (including a Downloads-like directory) is
            // never created by export.
            char missingDownloads[PATH_MAX];
            char missingExport[PATH_MAX];
            CHECK(joinPath(missingDownloads, sizeof(missingDownloads), root, "MissingDownloads"));
            CHECK(joinPath(missingExport, sizeof(missingExport), missingDownloads,
                           "Clot-History-20261226-120003.csv"));
            CHECK(clot_history_export(missingExport, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(lstat(missingDownloads, &status) != 0 && errno == ENOENT);

            // Parent path is a regular file: refused and untouched.
            char blocker[PATH_MAX];
            char blockedExport[PATH_MAX];
            CHECK(joinPath(blocker, sizeof(blocker), root, "export-blocker"));
            CHECK(writeRawFile(blocker, (const uint8_t *)"block", 5));
            CHECK(joinPath(blockedExport, sizeof(blockedExport), blocker, "out.csv"));
            CHECK(clot_history_export(blockedExport, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(fileEquals(blocker, (const uint8_t *)"block", 5));

            // Symlinked parent directory is refused and its target is untouched.
            char realDir[PATH_MAX];
            char linkDir[PATH_MAX];
            char viaLink[PATH_MAX];
            CHECK(joinPath(realDir, sizeof(realDir), root, "export-real"));
            CHECK(mkdir(realDir, 0700) == 0);
            CHECK(chmod(realDir, 0755) == 0);
            CHECK(joinPath(linkDir, sizeof(linkDir), root, "export-link"));
            CHECK(symlink(realDir, linkDir) == 0);
            CHECK(joinPath(viaLink, sizeof(viaLink), linkDir, "out.csv"));
            CHECK(clot_history_export(viaLink, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(lstat(viaLink, &status) != 0 && errno == ENOENT);
            CHECK(directoryEntryCount(realDir) == 0);
            CHECK(lstat(linkDir, &status) == 0 && S_ISLNK(status.st_mode));
            CHECK(lstat(realDir, &status) == 0 && (status.st_mode & 0777) == 0755);

            // Unwritable parent fails without creating anything and keeps mode.
            char readOnlyDir[PATH_MAX];
            char readOnlyExport[PATH_MAX];
            CHECK(joinPath(readOnlyDir, sizeof(readOnlyDir), root, "export-readonly"));
            CHECK(mkdir(readOnlyDir, 0700) == 0);
            CHECK(chmod(readOnlyDir, 0500) == 0);
            CHECK(joinPath(readOnlyExport, sizeof(readOnlyExport), readOnlyDir, "out.csv"));
            int64_t deniedExport = CLOT_HISTORY_OK;
            if (geteuid() != 0) {
                deniedExport = clot_history_export(readOnlyExport, payload, sizeof(payload));
            }
            CHECK(chmod(readOnlyDir, 0700) == 0);
            if (geteuid() != 0) {
                CHECK(deniedExport == CLOT_HISTORY_ERR_WRITE);
                CHECK(lstat(readOnlyExport, &status) != 0 && errno == ENOENT);
                CHECK(directoryEntryCount(readOnlyDir) == 0);
                CHECK(lstat(readOnlyDir, &status) == 0 && (status.st_mode & 0777) == 0700);
            }

            // Normal store save and clear inside a Downloads-like existing
            // directory never change that directory's permissions either.
            char storeFile[PATH_MAX];
            CHECK(joinPath(storeFile, sizeof(storeFile), downloads, "store.bin"));
            CHECK(clot_history_save(storeFile, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            CHECK(lstat(storeFile, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);
            CHECK(clot_history_clear(storeFile) == CLOT_HISTORY_OK);
            CHECK(lstat(storeFile, &status) != 0 && errno == ENOENT);
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);

            // clear removes only its file and never changes the parent mode.
            char clearMe[PATH_MAX];
            CHECK(joinPath(clearMe, sizeof(clearMe), downloads, "clear-me.csv"));
            CHECK(writeRawFile(clearMe, payload, sizeof(payload)));
            CHECK(chmod(downloads, 0755) == 0);
            CHECK(clot_history_clear(clearMe) == CLOT_HISTORY_OK);
            CHECK(lstat(clearMe, &status) != 0 && errno == ENOENT);
            CHECK(lstat(downloads, &status) == 0 && (status.st_mode & 0777) == 0755);
        }

        // 12. History parent symlink handling: a symlink at the app-directory
        //     component is refused by read, save and clear without touching the
        //     link target, while a normal ancestor symlink (the macOS /var
        //     compatibility shape, exercised explicitly here) still works.
        {
            uint8_t payload[20];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(0x30 + i);
            uint8_t original[11];
            for (size_t i = 0; i < sizeof(original); i++) original[i] = (uint8_t)(0x90 + i);

            char targetDir[PATH_MAX];
            char targetFile[PATH_MAX];
            char appLink[PATH_MAX];
            char viaLink[PATH_MAX];
            CHECK(joinPath(targetDir, sizeof(targetDir), root, "app-target"));
            CHECK(mkdir(targetDir, 0700) == 0);
            CHECK(chmod(targetDir, 0755) == 0);
            CHECK(joinPath(targetFile, sizeof(targetFile), targetDir, "history.bin"));
            CHECK(writeRawFile(targetFile, original, sizeof(original)));
            CHECK(joinPath(appLink, sizeof(appLink), root, "app-dir-link"));
            CHECK(symlink(targetDir, appLink) == 0);
            CHECK(joinPath(viaLink, sizeof(viaLink), appLink, "history.bin"));

            // Read fails closed and leaves the output buffer and target untouched.
            uint8_t out[32];
            memset(out, 0x55, sizeof(out));
            CHECK(clot_history_read(viaLink, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            bool untouched = true;
            for (size_t i = 0; i < sizeof(out); i++) {
                if (out[i] != 0x55) untouched = false;
            }
            CHECK(untouched);
            CHECK(fileEquals(targetFile, original, sizeof(original)));

            // Save refuses the symlinked app directory: no replacement, no temp,
            // no chmod on the target directory.
            CHECK(clot_history_save(viaLink, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(fileEquals(targetFile, original, sizeof(original)));
            struct stat status;
            CHECK(lstat(targetDir, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK((status.st_mode & 0777) == 0755);
            CHECK(directoryHasOnly(targetDir, "history.bin"));
            CHECK(lstat(appLink, &status) == 0 && S_ISLNK(status.st_mode));

            // Clear refuses the symlinked app directory and leaves target file.
            CHECK(clot_history_clear(viaLink) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(targetFile, &status) == 0 && S_ISREG(status.st_mode));
            CHECK(fileEquals(targetFile, original, sizeof(original)));
            CHECK(directoryHasOnly(targetDir, "history.bin"));

            // Dangling app-directory symlink: save must not create the target
            // directory or file; read and clear fail closed.
            char danglingTarget[PATH_MAX];
            char danglingLink[PATH_MAX];
            char danglingPath[PATH_MAX];
            CHECK(joinPath(danglingTarget, sizeof(danglingTarget), root, "dangling-target"));
            CHECK(joinPath(danglingLink, sizeof(danglingLink), root, "dangling-app-link"));
            CHECK(symlink(danglingTarget, danglingLink) == 0);
            CHECK(joinPath(danglingPath, sizeof(danglingPath), danglingLink, "history.bin"));
            CHECK(clot_history_save(danglingPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_DIRECTORY);
            CHECK(lstat(danglingTarget, &status) != 0 && errno == ENOENT);
            CHECK(clot_history_read(danglingPath, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            CHECK(clot_history_clear(danglingPath) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(danglingTarget, &status) != 0 && errno == ENOENT);

            // An ancestor symlink above the final app directory still resolves,
            // preserving normal macOS paths like /var -> /private/var.
            char realBase[PATH_MAX];
            char subDir[PATH_MAX];
            char ancestorLink[PATH_MAX];
            char ancestorPath[PATH_MAX];
            CHECK(joinPath(realBase, sizeof(realBase), root, "ancestor-real"));
            CHECK(mkdir(realBase, 0700) == 0);
            CHECK(joinPath(subDir, sizeof(subDir), realBase, "sub"));
            CHECK(mkdir(subDir, 0700) == 0);
            CHECK(joinPath(ancestorLink, sizeof(ancestorLink), root, "ancestor-link"));
            CHECK(symlink(realBase, ancestorLink) == 0);
            CHECK(joinPath(ancestorPath, sizeof(ancestorPath), ancestorLink, "sub/history.bin"));
            CHECK(clot_history_save(ancestorPath, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            memset(out, 0, sizeof(out));
            CHECK(clot_history_read(ancestorPath, out, sizeof(out)) == (int64_t)sizeof(payload));
            CHECK(memcmp(out, payload, sizeof(payload)) == 0);
            CHECK(clot_history_clear(ancestorPath) == CLOT_HISTORY_OK);
            CHECK(lstat(ancestorPath, &status) != 0 && errno == ENOENT);
        }


        // 13. Detailed read classification distinguishes missing, unreadable,
        //     symlink, oversize, non-regular and invalid input, while legacy
        //     clot_history_read keeps its original codes.
        {
            char directory[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "detailed-read"));
            CHECK(mkdir(directory, 0700) == 0);
            struct stat status;
            uint8_t out[64];
            memset(out, 0x4D, sizeof(out));

            char missing[PATH_MAX];
            char missingParent[PATH_MAX];
            CHECK(joinPath(missing, sizeof(missing), directory, "missing.bin"));
            CHECK(clot_history_read_detailed(missing, out, sizeof(out)) == CLOT_HISTORY_READ_MISSING);
            CHECK(out[0] == 0x4D);
            CHECK(joinPath(missingParent, sizeof(missingParent), directory, "no-such-dir/history.bin"));
            CHECK(clot_history_read_detailed(missingParent, out, sizeof(out)) == CLOT_HISTORY_READ_MISSING);

            // Legacy codes are unchanged for missing and symlinks.
            CHECK(clot_history_read(missing, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);

            char target[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), directory, "target.bin"));
            uint8_t payload[24];
            for (size_t i = 0; i < sizeof(payload); i++) payload[i] = (uint8_t)(0x60 + i);
            CHECK(writeRawFile(target, payload, sizeof(payload)));

            // Unreadable regular file (permission denied). Skipped for root.
            if (geteuid() != 0) {
                CHECK(chmod(target, 0000) == 0);
                int64_t denied = clot_history_read_detailed(target, out, sizeof(out));
                CHECK(chmod(target, 0600) == 0);
                CHECK(denied == CLOT_HISTORY_READ_UNREADABLE);
                CHECK(out[0] == 0x4D);
            }

            // A symlinked leaf and symlinked app directory classify as symlink.
            char link[PATH_MAX];
            CHECK(joinPath(link, sizeof(link), directory, "link.bin"));
            CHECK(symlink(target, link) == 0);
            CHECK(clot_history_read_detailed(link, out, sizeof(out)) == CLOT_HISTORY_READ_SYMLINK);
            CHECK(clot_history_read(link, out, sizeof(out)) == CLOT_HISTORY_ERR_OPEN);
            char linkDirParent[PATH_MAX];
            char linkDirFile[PATH_MAX];
            char realDirForLink[PATH_MAX];
            CHECK(joinPath(realDirForLink, sizeof(realDirForLink), directory, "real-app-dir"));
            CHECK(mkdir(realDirForLink, 0700) == 0);
            CHECK(joinPath(linkDirParent, sizeof(linkDirParent), directory, "app-dir-link"));
            CHECK(symlink(realDirForLink, linkDirParent) == 0);
            CHECK(joinPath(linkDirFile, sizeof(linkDirFile), linkDirParent, "history.bin"));
            CHECK(clot_history_read_detailed(linkDirFile, out, sizeof(out)) == CLOT_HISTORY_READ_SYMLINK);

            // Directory/FIFO classify as not regular (-4); Blood maps that to unreadable.
            char subdir[PATH_MAX];
            CHECK(joinPath(subdir, sizeof(subdir), directory, "dir.bin"));
            CHECK(mkdir(subdir, 0700) == 0);
            CHECK(clot_history_read_detailed(subdir, out, sizeof(out)) == CLOT_HISTORY_ERR_NOT_REGULAR);
            char fifo[PATH_MAX];
            CHECK(joinPath(fifo, sizeof(fifo), directory, "fifo.bin"));
            CHECK(mkfifo(fifo, 0600) == 0);
            CHECK(clot_history_read_detailed(fifo, out, sizeof(out)) == CLOT_HISTORY_ERR_NOT_REGULAR);

            // Oversize is rejected without truncating into a smaller cap.
            uint8_t tiny[4] = {0x33, 0x33, 0x33, 0x33};
            CHECK(clot_history_read_detailed(target, tiny, sizeof(tiny)) == CLOT_HISTORY_ERR_TOO_LARGE);
            CHECK(tiny[0] == 0x33);
            char bigPath[PATH_MAX];
            CHECK(joinPath(bigPath, sizeof(bigPath), directory, "big.bin"));
            CHECK(clot_history_save(bigPath, payload, sizeof(payload)) == CLOT_HISTORY_OK);
            uint8_t bigOut[64];
            CHECK(clot_history_read_detailed(bigPath, bigOut, sizeof(bigOut)) == (int64_t)sizeof(payload));
            CHECK(memcmp(bigOut, payload, sizeof(payload)) == 0);

            // Empty file reads as zero bytes; Blood classifies empty bytes as malformed.
            char emptyPath[PATH_MAX];
            CHECK(joinPath(emptyPath, sizeof(emptyPath), directory, "empty.bin"));
            CHECK(clot_history_save(emptyPath, NULL, 0) == CLOT_HISTORY_OK);
            CHECK(clot_history_read_detailed(emptyPath, out, sizeof(out)) == 0);

            CHECK(clot_history_read_detailed(NULL, out, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read_detailed(target, NULL, sizeof(out)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_read_detailed(target, out, 0) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(lstat(link, &status) == 0 && S_ISLNK(status.st_mode));
        }

        // 14. Upgrade save preserves a valid v1 original as a private atomic
        //     no-clobber backup before replacing it with v2, and fails safely
        //     on backup collisions or unsafe original entries.
        {
            // Valid empty legacy v1 store: CLOTHIST, version 1, reserved 0,
            // zero records and a correct CRC-32/ISO-HDLC (synthetic fixture).
            static const uint8_t v1Store[32] = {
                0x43, 0x4C, 0x4F, 0x54, 0x48, 0x49, 0x53, 0x54,
                0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x6E, 0x34, 0x8D, 0x47,
            };
            const uint32_t v1Crc = 0x478D346Eu;
            // A different well-formed legacy v1 store (one battery record,
            // stored CRC 0x2615D3C7) used for change-detection coverage.
            static const uint8_t otherV1[60] = {
                0x43, 0x4c, 0x4f, 0x54, 0x48, 0x49, 0x53, 0x54, 0x01, 0x00, 0x00, 0x00,
                0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1c, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0xc7, 0xd3, 0x15, 0x26, 0x2a, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x32, 0x28, 0x3c, 0x01, 0x00, 0xfa, 0x20, 0xe6,
                0x75, 0x0b, 0x00, 0x00, 0x00, 0xc4, 0xbb, 0x21, 0x76, 0x0b, 0x00, 0x00,
            };
            uint8_t v2Payload[40];
            for (size_t i = 0; i < sizeof(v2Payload); i++) v2Payload[i] = (uint8_t)(0xC0 + i);
            uint8_t v2Next[18];
            for (size_t i = 0; i < sizeof(v2Next); i++) v2Next[i] = (uint8_t)(0x10 + i);

            char directory[PATH_MAX];
            char history[PATH_MAX];
            char backup[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "upgrade"));
            CHECK(mkdir(directory, 0700) == 0);
            CHECK(joinPath(history, sizeof(history), directory, "history.bin"));
            CHECK(joinPath(backup, sizeof(backup), directory, "history.v1.bin"));
            CHECK(writeRawFile(history, v1Store, sizeof(v1Store)));
            struct stat status;

            // First v2 save creates the exact private backup, then replaces the store.
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_OK);
            CHECK(fileEquals(history, v2Payload, sizeof(v2Payload)));
            CHECK(lstat(history, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(lstat(backup, &status) == 0 && S_ISREG(status.st_mode));
            CHECK((status.st_mode & 0777) == 0600);
            CHECK(status.st_size == (off_t)sizeof(v1Store));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));
            struct stat backupBefore;
            CHECK(lstat(backup, &backupBefore) == 0);
            CHECK(directoryEntryCount(directory) == 2);

            // Ordinary v2 saves leave the backup untouched.
            CHECK(clot_history_save(history, v2Next, sizeof(v2Next)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(history, v2Next, sizeof(v2Next)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));
            CHECK(lstat(backup, &status) == 0 && status.st_ino == backupBefore.st_ino);

            // Restoring a v1 original with an identical existing backup succeeds
            // without rewriting the backup.
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, v1Store, sizeof(v1Store)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_OK);
            CHECK(fileEquals(history, v2Payload, sizeof(v2Payload)));
            CHECK(lstat(backup, &status) == 0 && status.st_ino == backupBefore.st_ino);
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));

            // An existing identical backup is accepted only when it is a
            // private 0600 regular file with one link owned by the same user:
            // overly permissive mode and extra hard links are rejected safely.
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, v1Store, sizeof(v1Store)));
            CHECK(chmod(backup, 0644) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));
            CHECK(chmod(backup, 0600) == 0);
            char backupHardlink[PATH_MAX];
            CHECK(joinPath(backupHardlink, sizeof(backupHardlink), directory, "history.v1.hard"));
            CHECK(link(backup, backupHardlink) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(lstat(backup, &status) == 0 && status.st_nlink == 2);
            CHECK(unlink(backupHardlink) == 0);
            CHECK(lstat(backup, &status) == 0 && status.st_nlink == 1);

            // The stored v1 CRC carried from restore must match the reread
            // original: an expected-CRC mismatch or a different well-formed v1
            // file fails closed without backing up or replacing either file.
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc ^ 1u) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, otherV1, sizeof(otherV1)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, otherV1, sizeof(otherV1)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));

            // A different existing regular backup collides: fail safely, leave
            // both files untouched and leave no temporary sibling behind.
            uint8_t otherBackup[9];
            memcpy(otherBackup, (const uint8_t *)"OTHER-BK", 9);
            CHECK(unlink(backup) == 0);
            CHECK(writeRawFile(backup, otherBackup, sizeof(otherBackup)));
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, v1Store, sizeof(v1Store)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(fileEquals(backup, otherBackup, sizeof(otherBackup)));
            CHECK(directoryEntryCount(directory) == 2);

            // A symlink at the backup path is refused and its target untouched.
            char target[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), root, "upgrade-backup-target"));
            CHECK(writeRawFile(target, (const uint8_t *)"TARGET", 6));
            CHECK(unlink(backup) == 0);
            CHECK(symlink(target, backup) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(fileEquals(target, (const uint8_t *)"TARGET", 6));
            CHECK(lstat(backup, &status) == 0 && S_ISLNK(status.st_mode));
            CHECK(unlink(backup) == 0);

            // A directory at the backup path is a collision.
            CHECK(mkdir(backup, 0700) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(lstat(backup, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(rmdir(backup) == 0);

            // An unwritable app folder cannot secure the backup: fail safely.
            if (geteuid() != 0) {
                CHECK(chmod(directory, 0500) == 0);
                int64_t denied = clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc);
                CHECK(chmod(directory, 0700) == 0);
                CHECK(denied == CLOT_HISTORY_ERR_BACKUP);
                CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
                CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
                CHECK(directoryHasOnly(directory, "history.bin"));
            }

            // Unsafe or changed original entries fail safely without a backup:
            // symlink original, directory original, non-v1 bytes and truncated bytes.
            char originalTarget[PATH_MAX];
            CHECK(joinPath(originalTarget, sizeof(originalTarget), root, "upgrade-original-target"));
            CHECK(writeRawFile(originalTarget, v1Store, sizeof(v1Store)));
            char originalLink[PATH_MAX];
            CHECK(joinPath(originalLink, sizeof(originalLink), root, "upgrade-original-link"));
            CHECK(symlink(originalTarget, originalLink) == 0);
            CHECK(clot_history_upgrade_save(originalLink, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(originalTarget, v1Store, sizeof(v1Store)));
            CHECK(lstat(originalLink, &status) == 0 && S_ISLNK(status.st_mode));
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));

            uint8_t notV1[32];
            memcpy(notV1, v1Store, sizeof(notV1));
            notV1[8] = 2; // version 2 header is not a v1 original
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, notV1, sizeof(notV1)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, notV1, sizeof(notV1)));
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);

            uint8_t truncated[16];
            memset(truncated, 0, sizeof(truncated));
            memcpy(truncated, v1Store, 10);
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, truncated, sizeof(truncated)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, truncated, sizeof(truncated)));
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);

            // A v1 header with a corrupted CRC is not a valid original.
            uint8_t badCrc[32];
            memcpy(badCrc, v1Store, sizeof(badCrc));
            badCrc[31] = (uint8_t)(badCrc[31] ^ 0x01u);
            CHECK(unlink(history) == 0);
            CHECK(writeRawFile(history, badCrc, sizeof(badCrc)));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, badCrc, sizeof(badCrc)));
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);

            // A directory at the original path is refused, not replaced.
            CHECK(unlink(history) == 0);
            CHECK(mkdir(history, 0700) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(lstat(history, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(rmdir(history) == 0);

            // A vanished original fails closed: no replacement file and no
            // backup are created.
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(lstat(history, &status) != 0 && errno == ENOENT);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(directoryEntryCount(directory) == 0);

            // A missing app folder also fails closed for a legacy upgrade: it
            // is not created and no file or backup appears.
            char nestedParent[PATH_MAX];
            char nestedHistory[PATH_MAX];
            char nestedBackup[PATH_MAX];
            CHECK(joinPath(nestedParent, sizeof(nestedParent), root, "upgrade-new"));
            CHECK(joinPath(nestedHistory, sizeof(nestedHistory), nestedParent, "history.bin"));
            CHECK(joinPath(nestedBackup, sizeof(nestedBackup), nestedParent, "history.v1.bin"));
            CHECK(clot_history_upgrade_save(nestedHistory, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(lstat(nestedParent, &status) != 0 && errno == ENOENT);
            CHECK(lstat(nestedHistory, &status) != 0 && errno == ENOENT);
            CHECK(lstat(nestedBackup, &status) != 0 && errno == ENOENT);

            // Invalid arguments never touch anything.
            CHECK(clot_history_upgrade_save(NULL, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_upgrade_save("", v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_upgrade_save(history, NULL, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_upgrade_save(history, v2Payload, (size_t)INT64_MAX, v1Crc) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(lstat(history, &status) != 0 && errno == ENOENT);
            CHECK(lstat(nestedParent, &status) != 0 && errno == ENOENT);
        }

        // 15. Clear History accounts for the app-created v1 backup sibling:
        //     removes both entries, unlinks backup symlinks without touching
        //     targets, reports failures and stays idempotent.
        {
            char directory[PATH_MAX];
            char history[PATH_MAX];
            char backup[PATH_MAX];
            char keep[PATH_MAX];
            CHECK(joinPath(directory, sizeof(directory), root, "clear-backup"));
            CHECK(mkdir(directory, 0700) == 0);
            CHECK(joinPath(history, sizeof(history), directory, "history.bin"));
            CHECK(joinPath(backup, sizeof(backup), directory, "history.v1.bin"));
            CHECK(joinPath(keep, sizeof(keep), directory, "keep.txt"));
            uint8_t payload[12];
            memset(payload, 0x5E, sizeof(payload));
            CHECK(writeRawFile(history, payload, sizeof(payload)));
            CHECK(writeRawFile(backup, payload, sizeof(payload)));
            CHECK(writeRawFile(keep, (const uint8_t *)"keep me", 7));
            struct stat status;

            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            CHECK(lstat(history, &status) != 0 && errno == ENOENT);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(fileEquals(keep, (const uint8_t *)"keep me", 7));
            CHECK(directoryHasOnly(directory, "keep.txt"));
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);

            // Backup-only cleanup still works.
            CHECK(writeRawFile(backup, payload, sizeof(payload)));
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(fileEquals(keep, (const uint8_t *)"keep me", 7));

            // A symlink at the backup path is removed as an entry; its target is intact.
            char target[PATH_MAX];
            CHECK(joinPath(target, sizeof(target), directory, "backup-target.txt"));
            CHECK(writeRawFile(target, (const uint8_t *)"TARGET", 6));
            CHECK(symlink(target, backup) == 0);
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(fileEquals(target, (const uint8_t *)"TARGET", 6));

            // Backup directory cannot be unlinked: Clear stops before the
            // main file and preserves it, reporting failure. Retrying after
            // the obstruction is gone completes cleanly.
            CHECK(mkdir(backup, 0700) == 0);
            CHECK(writeRawFile(history, payload, sizeof(payload)));
            CHECK(clot_history_clear(history) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(backup, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(fileEquals(history, payload, sizeof(payload)));
            CHECK(rmdir(backup) == 0);
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
            CHECK(lstat(history, &status) != 0 && errno == ENOENT);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(directoryEntryCount(directory) == 2); // keep.txt and backup-target.txt

            // If the backup can be removed but the main entry cannot (for
            // example a directory at history.bin), report failure after the
            // backup is gone and keep the obstruction; a later clear finishes.
            CHECK(mkdir(history, 0700) == 0);
            CHECK(writeRawFile(backup, payload, sizeof(payload)));
            CHECK(clot_history_clear(history) == CLOT_HISTORY_ERR_CLEAR);
            CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
            CHECK(lstat(history, &status) == 0 && S_ISDIR(status.st_mode));
            CHECK(rmdir(history) == 0);
            CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
        }

        // 16. Guarded save happy paths: detailed-read baselines for an
        //     existing file, a missing parent and an empty parent save
        //     atomically; zero-length is allowed; only one path is tracked.
        {
            uint8_t first[24], second[17], finalPayload[11], attempt[8];
            fillPattern(first, sizeof(first), 0x11, 1);
            fillPattern(second, sizeof(second), 0x80, 1);
            fillPattern(finalPayload, sizeof(finalPayload), 0xF0, (uint8_t)-1);
            fillPattern(attempt, sizeof(attempt), 0x77, 2);

            char dir[PATH_MAX], path[PATH_MAX];
            struct stat before, after;
            CHECK(setupBaselineFile(root, "guarded-happy", first, sizeof(first),
                                    dir, sizeof(dir), path, sizeof(path)));
            CHECK(lstat(path, &before) == 0);
            CHECK(clot_history_save_checked(path, second, sizeof(second)) == CLOT_HISTORY_OK);
            CHECK(lstat(path, &after) == 0 && S_ISREG(after.st_mode));
            CHECK(after.st_ino != before.st_ino);
            CHECK((after.st_mode & 0777) == 0600 && after.st_size == (off_t)sizeof(second));
            CHECK(fileEquals(path, second, sizeof(second)) && directoryHasOnly(dir, "history.bin"));
            CHECK(clot_history_save_checked(path, finalPayload, sizeof(finalPayload)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, finalPayload, sizeof(finalPayload)));
            CHECK(clot_history_save_checked(path, NULL, 0) == CLOT_HISTORY_OK);
            CHECK(lstat(path, &after) == 0 && after.st_size == 0 && (after.st_mode & 0777) == 0600);
            CHECK(directoryHasOnly(dir, "history.bin"));
            CHECK(establishPresentBaseline(path, NULL, 0));
            CHECK(clot_history_save_checked(path, second, sizeof(second)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, second, sizeof(second)) && directoryHasOnly(dir, "history.bin"));

            char missingParent[PATH_MAX], missingPath[PATH_MAX];
            CHECK(joinPath(missingParent, sizeof(missingParent), root, "guarded-missing"));
            CHECK(joinPath(missingPath, sizeof(missingPath), missingParent, "history.bin"));
            CHECK(establishMissingBaseline(missingPath));
            CHECK(lstat(missingParent, &after) != 0 && errno == ENOENT);
            CHECK(clot_history_save_checked(missingPath, first, sizeof(first)) == CLOT_HISTORY_OK);
            CHECK(lstat(missingParent, &after) == 0 && S_ISDIR(after.st_mode));
            CHECK((after.st_mode & 0777) == 0700);
            CHECK(lstat(missingPath, &after) == 0 && S_ISREG(after.st_mode));
            CHECK((after.st_mode & 0777) == 0600 && fileEquals(missingPath, first, sizeof(first)));
            CHECK(directoryHasOnly(missingParent, "history.bin"));
            CHECK(clot_history_save_checked(missingPath, second, sizeof(second)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(missingPath, second, sizeof(second)));

            char emptyDir[PATH_MAX], emptyPath[PATH_MAX];
            CHECK(makeDir(emptyDir, sizeof(emptyDir), root, "guarded-empty"));
            CHECK(joinPath(emptyPath, sizeof(emptyPath), emptyDir, "history.bin"));
            CHECK(establishMissingBaseline(emptyPath));
            CHECK(clot_history_save_checked(emptyPath, first, sizeof(first)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(emptyPath, first, sizeof(first)) && directoryHasOnly(emptyDir, "history.bin"));

            // Single tracked path: observing B replaces A's baseline.
            char singleDir[PATH_MAX], pathA[PATH_MAX], pathB[PATH_MAX];
            CHECK(makeDir(singleDir, sizeof(singleDir), root, "guarded-single"));
            CHECK(joinPath(pathA, sizeof(pathA), singleDir, "historyA.bin"));
            CHECK(joinPath(pathB, sizeof(pathB), singleDir, "historyB.bin"));
            CHECK(writeRawFile(pathA, first, sizeof(first)));
            CHECK(writeRawFile(pathB, second, sizeof(second)));
            CHECK(establishPresentBaseline(pathA, first, sizeof(first)));
            CHECK(establishPresentBaseline(pathB, second, sizeof(second)));
            CHECK(clot_history_save_checked(pathA, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_UNTRACKED);
            CHECK(fileEquals(pathA, first, sizeof(first)));
            CHECK(clot_history_save_checked(pathB, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(pathB, attempt, sizeof(attempt)));
            CHECK(directoryEntryCount(singleDir) == 2);
        }

        // 17. Present-baseline conflicts: replacement, removal, in-place edit
        //     (mtime metadata), mode change, hard links, symlink and directory
        //     are refused and preserved; restored metadata revives the baseline.
        {
            uint8_t original[20], edited[20], attempt[9];
            fillPattern(original, sizeof(original), 0x30, 1);
            fillPattern(edited, sizeof(edited), 0xA0, 1);
            fillPattern(attempt, sizeof(attempt), 0x50, 1);

            // (a) Atomic replacement by another regular file.
            {
                char dir[PATH_MAX], path[PATH_MAX], other[PATH_MAX];
                struct stat before, replaced;
                CHECK(setupBaselineFile(root, "guarded-replace", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(joinPath(other, sizeof(other), dir, "other.tmp"));
                CHECK(lstat(path, &before) == 0);
                CHECK(writeRawFile(other, edited, sizeof(edited)));
                CHECK(rename(other, path) == 0);
                CHECK(lstat(path, &replaced) == 0 && replaced.st_ino != before.st_ino);
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), edited, sizeof(edited)));
                CHECK(lstat(path, &replaced) == 0 && replaced.st_ino != before.st_ino);
                CHECK(directoryHasOnly(dir, "history.bin"));
            }
            // (b) Removal of the original.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-removed", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(unlink(path) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(path, &status) != 0 && errno == ENOENT);
                CHECK(directoryEntryCount(dir) == 0);
            }
            // (c) Same inode/size in-place edit with changed mtime.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat before, after;
                struct timespec moved;
                CHECK(setupBaselineFile(root, "guarded-inplace", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(lstat(path, &before) == 0);
                memcpy(edited, original, sizeof(edited));
                edited[sizeof(edited) - 1] ^= 0x7F;
                CHECK(overwriteRawFile(path, edited, sizeof(edited)));
                moved = before.st_mtimespec;
                moved.tv_sec += 5;
                CHECK(setFileMtime(path, moved));
                CHECK(lstat(path, &after) == 0 && after.st_ino == before.st_ino);
                CHECK(after.st_size == before.st_size);
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), edited, sizeof(edited)));
                CHECK(lstat(path, &after) == 0 && after.st_mtimespec.tv_sec == moved.tv_sec);
                CHECK(directoryHasOnly(dir, "history.bin"));
            }
            // (d) Mode change conflicts; restoring 0600 lets the baseline save.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-mode", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(chmod(path, 0644) == 0);
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), original, sizeof(original)));
                CHECK(lstat(path, &status) == 0 && (status.st_mode & 0777) == 0644);
                CHECK(chmod(path, 0600) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
            }
            // (e) Hard link added after baseline; removing it restores baseline.
            {
                char dir[PATH_MAX], path[PATH_MAX], hard[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-hardlink", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(joinPath(hard, sizeof(hard), dir, "history.hard"));
                CHECK(link(path, hard) == 0);
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), original, sizeof(original)));
                CHECK(lstat(path, &status) == 0 && status.st_nlink == 2);
                CHECK(fileEquals(hard, original, sizeof(original)) && directoryEntryCount(dir) == 2);
                CHECK(unlink(hard) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
            }
            // (f) File already hard-linked at read time is rejected until re-read.
            {
                char dir[PATH_MAX], path[PATH_MAX], hard[PATH_MAX];
                CHECK(makeDir(dir, sizeof(dir), root, "guarded-hardlink-read"));
                CHECK(joinPath(path, sizeof(path), dir, "history.bin"));
                CHECK(joinPath(hard, sizeof(hard), dir, "history.hard"));
                CHECK(writeRawFile(path, original, sizeof(original)));
                CHECK(link(path, hard) == 0);
                CHECK(establishPresentBaseline(path, original, sizeof(original)));
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), original, sizeof(original)));
                CHECK(unlink(hard) == 0);
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), original, sizeof(original)));
                CHECK(establishPresentBaseline(path, original, sizeof(original)));
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
            }
            // (g) Symlink planted at tracked path and (h) directory planted there.
            {
                char dir[PATH_MAX], path[PATH_MAX], target[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-symlink", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(joinPath(target, sizeof(target), dir, "target.txt"));
                CHECK(writeRawFile(target, (const uint8_t *)"TARGET", 6));
                CHECK(unlink(path) == 0 && symlink(target, path) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(path, &status) == 0 && S_ISLNK(status.st_mode));
                CHECK(fileEquals(target, (const uint8_t *)"TARGET", 6));
                CHECK(directoryEntryCount(dir) == 2);
            }
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-dir", original, sizeof(original),
                                        dir, sizeof(dir), path, sizeof(path)));
                CHECK(unlink(path) == 0 && mkdir(path, 0700) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(path, &status) == 0 && S_ISDIR(status.st_mode));
                CHECK(directoryHasOnly(dir, "history.bin"));
            }
        }

        // 18. Missing-baseline conflicts: a regular file, symlink, directory
        //     or symlinked parent appearing after the missing observation is
        //     refused and left untouched (expected-absent uses RENAME_EXCL).
        {
            uint8_t outsider[14], attempt[7];
            fillPattern(outsider, sizeof(outsider), 0x40, 1);
            fillPattern(attempt, sizeof(attempt), 0x60, 1);

            // (a) Regular file appears.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                CHECK(setupMissingFile(root, "guarded-missing-file",
                                       dir, sizeof(dir), path, sizeof(path)));
                CHECK(writeRawFile(path, outsider, sizeof(outsider)));
                CHECK(conflictPreserves(path, attempt, sizeof(attempt), outsider, sizeof(outsider)));
                CHECK(directoryHasOnly(dir, "history.bin"));
            }
            // (b) Symlink appears.
            {
                char dir[PATH_MAX], path[PATH_MAX], target[PATH_MAX];
                struct stat status;
                CHECK(setupMissingFile(root, "guarded-missing-link",
                                       dir, sizeof(dir), path, sizeof(path)));
                CHECK(joinPath(target, sizeof(target), dir, "target.txt"));
                CHECK(writeRawFile(target, (const uint8_t *)"TARGET", 6));
                CHECK(symlink(target, path) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(path, &status) == 0 && S_ISLNK(status.st_mode));
                CHECK(fileEquals(target, (const uint8_t *)"TARGET", 6));
                CHECK(directoryEntryCount(dir) == 2);
            }
            // (c) Directory appears.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(setupMissingFile(root, "guarded-missing-dir",
                                       dir, sizeof(dir), path, sizeof(path)));
                CHECK(mkdir(path, 0700) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(path, &status) == 0 && S_ISDIR(status.st_mode));
                CHECK(directoryHasOnly(dir, "history.bin"));
            }
            // (d) Symlink appears at parent; its target stays empty.
            {
                char base[PATH_MAX], targetDir[PATH_MAX], linkParent[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(makeDir(base, sizeof(base), root, "guarded-missing-parentlink"));
                CHECK(joinPath(targetDir, sizeof(targetDir), base, "target"));
                CHECK(mkdir(targetDir, 0700) == 0);
                CHECK(joinPath(linkParent, sizeof(linkParent), base, "App"));
                CHECK(joinPath(path, sizeof(path), linkParent, "history.bin"));
                CHECK(establishMissingBaseline(path));
                CHECK(symlink(targetDir, linkParent) == 0);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
                CHECK(lstat(linkParent, &status) == 0 && S_ISLNK(status.st_mode));
                CHECK(lstat(targetDir, &status) == 0 && S_ISDIR(status.st_mode));
                CHECK(directoryEntryCount(targetDir) == 0);
            }
        }

        // 19. Failed guarded save (read-only parent) retains the baseline.
        {
            char dir[PATH_MAX], path[PATH_MAX];
            uint8_t original[16], attempt[16];
            fillPattern(original, sizeof(original), 0x20, 1);
            fillPattern(attempt, sizeof(attempt), 0xB0, 1);
            CHECK(setupBaselineFile(root, "guarded-retain-save", original, sizeof(original),
                                    dir, sizeof(dir), path, sizeof(path)));
            if (geteuid() != 0) {
                memcpy(preserveDir, dir, strlen(dir) + 1);
                CHECK(chmod(dir, 0500) == 0);
                int64_t denied = clot_history_save_checked(path, attempt, sizeof(attempt));
                int restore = chmod(dir, 0700);
                preserveDir[0] = '\0';
                CHECK(restore == 0 && denied == CLOT_HISTORY_ERR_WRITE);
                // A temporarily inaccessible parent must not latch a permanent conflict.
                memcpy(preserveDir, dir, strlen(dir) + 1);
                CHECK(chmod(dir, 0000) == 0);
                denied = clot_history_save_checked(path, attempt, sizeof(attempt));
                restore = chmod(dir, 0700);
                preserveDir[0] = '\0';
                CHECK(restore == 0 && (denied == CLOT_HISTORY_ERR_DIRECTORY ||
                                       denied == CLOT_HISTORY_ERR_READ));
                CHECK(fileEquals(path, original, sizeof(original)) && directoryHasOnly(dir, "history.bin"));
            }
            CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
        }

        // 20. Clear failures retain tracking (invalid args, backup obstacle,
        //     read-only main unlink); Clear success records absent, refuses a
        //     new file appearing after Clear, then allows creation after removal.
        {
            uint8_t original[12], outsider[12], attempt[9];
            fillPattern(original, sizeof(original), 0x44, 1);
            fillPattern(outsider, sizeof(outsider), 0x99, 1);
            fillPattern(attempt, sizeof(attempt), 0x10, 1);

            // (a) Failed clears retain baseline.
            {
                char dir[PATH_MAX], history[PATH_MAX], backup[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-clear-fail", original, sizeof(original),
                                        dir, sizeof(dir), history, sizeof(history)));
                CHECK(joinPath(backup, sizeof(backup), dir, "history.v1.bin"));
                CHECK(mkdir(backup, 0700) == 0);
                CHECK(clot_history_clear(NULL) == CLOT_HISTORY_ERR_ARGUMENT);
                CHECK(clot_history_clear("") == CLOT_HISTORY_ERR_ARGUMENT);
                CHECK(clot_history_clear(history) == CLOT_HISTORY_ERR_CLEAR);
                CHECK(lstat(backup, &status) == 0 && S_ISDIR(status.st_mode));
                CHECK(fileEquals(history, original, sizeof(original)));
                CHECK(rmdir(backup) == 0);
                CHECK(clot_history_save_checked(history, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(history, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));

                char deniedDir[PATH_MAX], deniedHistory[PATH_MAX];
                CHECK(setupBaselineFile(root, "guarded-clear-denied", original, sizeof(original),
                                        deniedDir, sizeof(deniedDir), deniedHistory, sizeof(deniedHistory)));
                if (geteuid() != 0) {
                    memcpy(preserveDir, deniedDir, strlen(deniedDir) + 1);
                    CHECK(chmod(deniedDir, 0500) == 0);
                    int64_t deniedClear = clot_history_clear(deniedHistory);
                    int restore = chmod(deniedDir, 0700);
                    preserveDir[0] = '\0';
                    CHECK(restore == 0 && deniedClear == CLOT_HISTORY_ERR_CLEAR);
                    CHECK(fileEquals(deniedHistory, original, sizeof(original)));
                    CHECK(directoryHasOnly(deniedDir, "history.bin"));
                }
                CHECK(clot_history_save_checked(deniedHistory, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(deniedHistory, attempt, sizeof(attempt)));
                CHECK(directoryHasOnly(deniedDir, "history.bin"));
            }
            // (b) Successful Clear records absent; new file conflicts.
            {
                char dir[PATH_MAX], history[PATH_MAX], backup[PATH_MAX];
                struct stat status;
                CHECK(setupBaselineFile(root, "guarded-clear-success", original, sizeof(original),
                                        dir, sizeof(dir), history, sizeof(history)));
                CHECK(joinPath(backup, sizeof(backup), dir, "history.v1.bin"));
                CHECK(writeRawFile(backup, original, sizeof(original)));
                CHECK(clot_history_clear(history) == CLOT_HISTORY_OK);
                CHECK(lstat(history, &status) != 0 && errno == ENOENT);
                CHECK(lstat(backup, &status) != 0 && errno == ENOENT);
                CHECK(writeRawFile(history, outsider, sizeof(outsider)));
                CHECK(conflictPreserves(history, attempt, sizeof(attempt), outsider, sizeof(outsider)));
                CHECK(directoryHasOnly(dir, "history.bin"));
                CHECK(unlink(history) == 0);
                CHECK(clot_history_save_checked(history, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(fileEquals(history, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
            }
            // (c) Clear missing parent reports success and records absent.
            {
                char dir[PATH_MAX], path[PATH_MAX];
                struct stat status;
                CHECK(joinPath(dir, sizeof(dir), root, "guarded-clear-missing"));
                CHECK(joinPath(path, sizeof(path), dir, "history.bin"));
                CHECK(clot_history_clear(path) == CLOT_HISTORY_OK);
                CHECK(lstat(dir, &status) != 0 && errno == ENOENT);
                CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
                CHECK(lstat(dir, &status) == 0 && S_ISDIR(status.st_mode) && (status.st_mode & 0777) == 0700);
                CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));
            }
        }

        // 21. Upgrade records the new v2 baseline on success and retains it on
        //     failure; v1 backup/CRC validation and backup contents stay intact.
        {
            static const uint8_t v1Store[32] = {
                0x43, 0x4C, 0x4F, 0x54, 0x48, 0x49, 0x53, 0x54,
                0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x6E, 0x34, 0x8D, 0x47,
            };
            const uint32_t v1Crc = 0x478D346Eu;
            uint8_t v2Payload[24], v2Next[12];
            fillPattern(v2Payload, sizeof(v2Payload), 0xC0, 1);
            fillPattern(v2Next, sizeof(v2Next), 0x70, 1);
            char dir[PATH_MAX], history[PATH_MAX], backup[PATH_MAX];
            CHECK(setupBaselineFile(root, "guarded-upgrade", v1Store, sizeof(v1Store),
                                    dir, sizeof(dir), history, sizeof(history)));
            CHECK(joinPath(backup, sizeof(backup), dir, "history.v1.bin"));
            CHECK(writeRawFile(backup, (const uint8_t *)"OTHER", 5));
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v1Store, sizeof(v1Store)));
            CHECK(fileEquals(backup, (const uint8_t *)"OTHER", 5));
            CHECK(unlink(backup) == 0);
            CHECK(clot_history_upgrade_save(history, v2Payload, sizeof(v2Payload), v1Crc) == CLOT_HISTORY_OK);
            CHECK(fileEquals(history, v2Payload, sizeof(v2Payload)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)));
            CHECK(clot_history_upgrade_save(history, v2Next, sizeof(v2Next), v1Crc) == CLOT_HISTORY_ERR_BACKUP);
            CHECK(fileEquals(history, v2Payload, sizeof(v2Payload)));
            CHECK(clot_history_save_checked(history, v2Next, sizeof(v2Next)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(history, v2Next, sizeof(v2Next)));
            CHECK(fileEquals(backup, v1Store, sizeof(v1Store)) && directoryEntryCount(dir) == 2);
        }

        // 22. Raw save stays unguarded and records the replacement baseline;
        //     legacy raw read does not create tracking.
        {
            uint8_t original[12], outsider[12], rawNext[10], attempt[8];
            fillPattern(original, sizeof(original), 0x21, 1);
            fillPattern(outsider, sizeof(outsider), 0x31, 1);
            fillPattern(rawNext, sizeof(rawNext), 0x41, 1);
            fillPattern(attempt, sizeof(attempt), 0x51, 1);
            uint8_t out[64];

            char dir[PATH_MAX], path[PATH_MAX];
            CHECK(setupBaselineFile(root, "guarded-raw", original, sizeof(original),
                                    dir, sizeof(dir), path, sizeof(path)));
            CHECK(unlink(path) == 0 && writeRawFile(path, outsider, sizeof(outsider)));
            CHECK(clot_history_save(path, rawNext, sizeof(rawNext)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, rawNext, sizeof(rawNext)));
            CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));

            char readDir[PATH_MAX], readPath[PATH_MAX];
            CHECK(makeDir(readDir, sizeof(readDir), root, "guarded-raw-read"));
            CHECK(joinPath(readPath, sizeof(readPath), readDir, "history.bin"));
            CHECK(writeRawFile(readPath, original, sizeof(original)));
            CHECK(clot_history_read(readPath, out, sizeof(out)) == (int64_t)sizeof(original));
            CHECK(memcmp(out, original, sizeof(original)) == 0);
            CHECK(clot_history_save_checked(readPath, rawNext, sizeof(rawNext)) == CLOT_HISTORY_ERR_UNTRACKED);
            CHECK(fileEquals(readPath, original, sizeof(original)));
            CHECK(directoryHasOnly(readDir, "history.bin"));
        }

        // 23. Metadata-only guard: nanosecond mtime change conflicts (and
        //     restoring it revives the baseline); same-size rewrite with mtime
        //     restored is explicitly not detected because no bytes are read.
        {
            uint8_t original[16], edited[16], attempt[8];
            fillPattern(original, sizeof(original), 0x55, 1);
            fillPattern(attempt, sizeof(attempt), 0x15, 1);
            char dir[PATH_MAX], path[PATH_MAX];
            struct stat baseline, status;
            CHECK(setupBaselineFile(root, "guarded-mtime", original, sizeof(original),
                                    dir, sizeof(dir), path, sizeof(path)));
            CHECK(lstat(path, &baseline) == 0);
            struct timespec moved = baseline.st_mtimespec;
            moved.tv_sec += 10;
            moved.tv_nsec = moved.tv_nsec == 0 ? 1 : 0;
            CHECK(setFileMtime(path, moved));
            CHECK(conflictPreserves(path, attempt, sizeof(attempt), original, sizeof(original)));
            CHECK(lstat(path, &status) == 0 && status.st_mtimespec.tv_sec == moved.tv_sec);
            CHECK(status.st_mtimespec.tv_nsec == moved.tv_nsec);
            CHECK(setFileMtime(path, baseline.st_mtimespec));
            CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));

            char spoofDir[PATH_MAX], spoofPath[PATH_MAX];
            uint8_t base16[16];
            fillPattern(base16, sizeof(base16), 0x35, 1);
            CHECK(setupBaselineFile(root, "guarded-meta-spoof", base16, sizeof(base16),
                                    spoofDir, sizeof(spoofDir), spoofPath, sizeof(spoofPath)));
            CHECK(lstat(spoofPath, &baseline) == 0);
            memcpy(edited, base16, sizeof(edited));
            edited[sizeof(edited) - 1] ^= 0x7F;
            CHECK(overwriteRawFile(spoofPath, edited, sizeof(edited)));
            CHECK(setFileMtime(spoofPath, baseline.st_mtimespec));
            CHECK(lstat(spoofPath, &status) == 0 && status.st_ino == baseline.st_ino &&
                  status.st_size == baseline.st_size);
            CHECK(status.st_mtimespec.tv_sec == baseline.st_mtimespec.tv_sec &&
                  status.st_mtimespec.tv_nsec == baseline.st_mtimespec.tv_nsec);
            CHECK(clot_history_save_checked(spoofPath, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(spoofPath, attempt, sizeof(attempt)) && directoryHasOnly(spoofDir, "history.bin"));
        }

        // 24. Detailed-read re-observation updates tracking; failed non-missing
        //     detailed read retains the previous baseline.
        {
            uint8_t original[14], attempt[8];
            fillPattern(original, sizeof(original), 0x66, 1);
            fillPattern(attempt, sizeof(attempt), 0x16, 1);
            char dir[PATH_MAX], path[PATH_MAX];
            struct stat status;

            CHECK(setupBaselineFile(root, "guarded-reread", original, sizeof(original),
                                    dir, sizeof(dir), path, sizeof(path)));
            CHECK(unlink(path) == 0);
            CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_ERR_CONFLICT);
            CHECK(lstat(path, &status) != 0 && errno == ENOENT);
            CHECK(establishMissingBaseline(path));
            CHECK(clot_history_save_checked(path, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(path, attempt, sizeof(attempt)) && directoryHasOnly(dir, "history.bin"));

            char failDir[PATH_MAX], failPath[PATH_MAX];
            CHECK(setupBaselineFile(root, "guarded-reread-fail", original, sizeof(original),
                                    failDir, sizeof(failDir), failPath, sizeof(failPath)));
            uint8_t out[32];
            CHECK(unlink(failPath) == 0 && mkdir(failPath, 0700) == 0);
            CHECK(clot_history_read_detailed(failPath, out, sizeof(out)) == CLOT_HISTORY_ERR_NOT_REGULAR);
            CHECK(rmdir(failPath) == 0);
            CHECK(writeRawFile(failPath, original, sizeof(original)));
            CHECK(conflictPreserves(failPath, attempt, sizeof(attempt), original, sizeof(original)));
            CHECK(establishPresentBaseline(failPath, original, sizeof(original)));
            CHECK(clot_history_save_checked(failPath, attempt, sizeof(attempt)) == CLOT_HISTORY_OK);
            CHECK(fileEquals(failPath, attempt, sizeof(attempt)) && directoryHasOnly(failDir, "history.bin"));
        }

        // 25. Untracked and failed-read paths fail closed; invalid arguments
        //     return argument errors without changing a tracked file.
        {
            uint8_t payload[8], original[10];
            fillPattern(payload, sizeof(payload), 0x2A, 1);
            fillPattern(original, sizeof(original), 0x3A, 1);
            uint8_t out[32];
            char untrackedParent[PATH_MAX], untrackedPath[PATH_MAX];
            struct stat status;
            CHECK(joinPath(untrackedParent, sizeof(untrackedParent), root, "guarded-untracked"));
            CHECK(joinPath(untrackedPath, sizeof(untrackedPath), untrackedParent, "history.bin"));
            CHECK(clot_history_save_checked(untrackedPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_UNTRACKED);
            CHECK(lstat(untrackedParent, &status) != 0 && errno == ENOENT);
            CHECK(lstat(untrackedPath, &status) != 0 && errno == ENOENT);

            char linkDir[PATH_MAX], linkTarget[PATH_MAX], linkPath[PATH_MAX];
            CHECK(makeDir(linkDir, sizeof(linkDir), root, "guarded-failed-read"));
            CHECK(joinPath(linkTarget, sizeof(linkTarget), linkDir, "target.txt"));
            CHECK(joinPath(linkPath, sizeof(linkPath), linkDir, "history.bin"));
            CHECK(writeRawFile(linkTarget, (const uint8_t *)"TARGET", 6));
            CHECK(symlink(linkTarget, linkPath) == 0);
            CHECK(clot_history_read_detailed(linkPath, out, sizeof(out)) == CLOT_HISTORY_READ_SYMLINK);
            CHECK(clot_history_save_checked(linkPath, payload, sizeof(payload)) == CLOT_HISTORY_ERR_UNTRACKED);
            CHECK(lstat(linkPath, &status) == 0 && S_ISLNK(status.st_mode));
            CHECK(fileEquals(linkTarget, (const uint8_t *)"TARGET", 6));

            char dir[PATH_MAX], path[PATH_MAX];
            CHECK(setupBaselineFile(root, "guarded-args", original, sizeof(original),
                                    dir, sizeof(dir), path, sizeof(path)));
            CHECK(clot_history_save_checked(NULL, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save_checked("", payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save_checked(path, NULL, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save_checked(path, payload, (size_t)INT64_MAX) == CLOT_HISTORY_ERR_ARGUMENT);
            char badName[PATH_MAX];
            int badLength = snprintf(badName, sizeof(badName), "%s/", path);
            CHECK(badLength > 0 && (size_t)badLength < sizeof(badName));
            CHECK(clot_history_save_checked(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), dir, "."));
            CHECK(clot_history_save_checked(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(joinPath(badName, sizeof(badName), dir, ".."));
            CHECK(clot_history_save_checked(badName, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            char tooLong[PATH_MAX + 16];
            memset(tooLong, 'g', PATH_MAX + 8);
            tooLong[PATH_MAX + 8] = '\0';
            CHECK(clot_history_save_checked(tooLong, payload, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(clot_history_save_checked(untrackedPath, NULL, sizeof(payload)) == CLOT_HISTORY_ERR_ARGUMENT);
            CHECK(fileEquals(path, original, sizeof(original)) && directoryHasOnly(dir, "history.bin"));
        }

cleanup:
        // Best-effort: restore write permission if a failed check returned
        // while the read-only-parent test held it at 0500.
        if (preserveDir[0] != '\0') (void)chmod(preserveDir, 0700);
        if (root[0] != '\0') {
            NSString *rootPath = [NSString stringWithUTF8String:root];
            NSError *removeError = nil;
            BOOL removed = rootPath != nil &&
                [[NSFileManager defaultManager] removeItemAtPath:rootPath error:&removeError];
            if (!removed) {
                const char *reason = removeError != nil
                    ? removeError.localizedDescription.UTF8String : NULL;
                fprintf(stderr, "history_file_test: FAIL could not remove temp directory %s: %s\n",
                        root, reason != NULL ? reason : "unknown error");
                failed = true;
            }
        }
        if (!failed) {
            puts("offline history file bridge passed");
            exitStatus = EXIT_SUCCESS;
        }
    }
    return exitStatus;
}
