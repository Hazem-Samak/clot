// Offline tests for the hardened Pro storage bridge.
// All file operations happen inside a disposable directory under $TMPDIR;
// the real ~/Library/Application Support is never touched.
#import <Foundation/Foundation.h>

#include "../pro_storage.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(condition, message) do { \
    g_checks++; \
    if (!(condition)) { \
        g_failures++; \
        fprintf(stderr, "FAIL: %s (line %d)\n", message, __LINE__); \
    } \
} while (0)

static bool join_path(char *out, size_t cap, const char *a, const char *b) {
    int n = snprintf(out, cap, "%s/%s", a, b);
    return n > 0 && (size_t)n < cap;
}

static bool write_bytes(const char *path, const uint8_t *bytes, size_t len, mode_t mode) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode);
    if (fd < 0) return false;
    size_t written = 0;
    while (written < len) {
        ssize_t count = write(fd, bytes + written, len - written);
        if (count < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return false;
        }
        if (count == 0) {
            close(fd);
            return false;
        }
        written += (size_t)count;
    }
    bool ok = fchmod(fd, mode) == 0;
    if (close(fd) != 0) ok = false;
    return ok;
}

static int64_t read_whole(const char *path, uint8_t *out, size_t cap) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    size_t got = 0;
    while (got < cap) {
        ssize_t count = read(fd, out + got, cap - got);
        if (count < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return -1;
        }
        if (count == 0) break;
        got += (size_t)count;
    }
    if (close(fd) != 0) return -1;
    return (int64_t)got;
}

static void remove_tree(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return;
    if (S_ISDIR(st.st_mode)) {
        DIR *dir = opendir(path);
        if (dir != NULL) {
            struct dirent *entry = NULL;
            while ((entry = readdir(dir)) != NULL) {
                if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
                    continue;
                }
                char child[PATH_MAX];
                if (join_path(child, sizeof(child), path, entry->d_name)) {
                    remove_tree(child);
                }
            }
            closedir(dir);
        }
        (void)rmdir(path);
    } else {
        (void)unlink(path);
    }
}

static void test_history_round_trip_and_permissions(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "newapp"), "join newapp");
    clot_pro_storage_set_test_dir(app);
    const char *path = clot_pro_storage_history_path();
    CHECK(path != NULL && path[0] == '/', "history path is absolute");
    CHECK(strstr(path, "/history.bin") != NULL, "history path names history.bin");
    CHECK(strncmp(path, app, strlen(app)) == 0, "history path lives in test dir");

    struct stat st;
    CHECK(stat(app, &st) != 0 && errno == ENOENT, "read path does not create app dir");
    uint8_t buf[256];
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == CLOT_PRO_STORAGE_READ_MISSING,
          "missing history returns -20");

    const uint8_t payload[] = "hello-history";
    CHECK(clot_pro_history_save_checked(path, payload, sizeof(payload) - 1u) == 0,
          "checked save after missing baseline succeeds");
    CHECK(stat(app, &st) == 0 && S_ISDIR(st.st_mode), "app dir created");
    CHECK((st.st_mode & 0777) == 0700, "new app dir mode is 0700");
    CHECK(stat(path, &st) == 0 && S_ISREG(st.st_mode), "history file is regular");
    CHECK((st.st_mode & 0777) == 0600, "history file mode is 0600");
    CHECK(st.st_nlink == 1, "history file has one link");

    int64_t got = clot_pro_history_read_detailed(path, buf, sizeof(buf));
    CHECK(got == (int64_t)(sizeof(payload) - 1u), "read returns saved length");
    CHECK(memcmp(buf, payload, sizeof(payload) - 1u) == 0, "read returns saved bytes");

    // Atomic replace with a larger pattern.
    uint8_t pattern[4096];
    for (size_t i = 0; i < sizeof(pattern); i++) pattern[i] = (uint8_t)(i * 37u + 11u);
    CHECK(clot_pro_history_save_checked(path, pattern, sizeof(pattern)) == 0,
          "second checked save succeeds");
    uint8_t readback[4096];
    got = clot_pro_history_read_detailed(path, readback, sizeof(readback));
    CHECK(got == (int64_t)sizeof(pattern), "pattern read length");
    CHECK(memcmp(readback, pattern, sizeof(pattern)) == 0, "pattern read bytes");

    // Existing directories are never chmod'ed.
    char existing[PATH_MAX];
    CHECK(join_path(existing, sizeof(existing), root, "existing"), "join existing");
    CHECK(mkdir(existing, 0755) == 0, "create existing dir");
    CHECK(chmod(existing, 0755) == 0, "set existing dir 0755");
    clot_pro_storage_set_test_dir(existing);
    const char *existing_path = clot_pro_storage_history_path();
    CHECK(clot_pro_history_read_detailed(existing_path, buf, sizeof(buf)) ==
          CLOT_PRO_STORAGE_READ_MISSING, "existing dir missing history");
    CHECK(clot_pro_history_save_checked(existing_path, payload, sizeof(payload) - 1u) == 0,
          "save into existing dir");
    CHECK(stat(existing, &st) == 0 && (st.st_mode & 0777) == 0755,
          "existing dir mode is not changed");
}

static void test_history_conflict_and_clear(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "conflict"), "join conflict");
    clot_pro_storage_set_test_dir(app);
    const char *path = clot_pro_storage_history_path();
    uint8_t buf[64];
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == CLOT_PRO_STORAGE_READ_MISSING,
          "conflict initial missing");
    const uint8_t first[] = "AAAA";
    CHECK(clot_pro_history_save_checked(path, first, 4) == 0, "conflict initial save");
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == 4, "conflict initial read");

    // External modification changes size/metadata; checked save must refuse.
    const uint8_t external[] = "EXTERNAL-DATA";
    CHECK(write_bytes(path, external, sizeof(external) - 1u, 0600), "external overwrite");
    const uint8_t attempted[] = "CCCC";
    CHECK(clot_pro_history_save_checked(path, attempted, 4) == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "external modification returns conflict -30");
    uint8_t after[64];
    int64_t got = read_whole(path, after, sizeof(after));
    CHECK(got == (int64_t)(sizeof(external) - 1u), "external content length preserved");
    CHECK(memcmp(after, external, sizeof(external) - 1u) == 0,
          "external content preserved after conflict");

    // Clear resets tracking and removes history.bin; saving resumes cleanly.
    CHECK(clot_pro_history_clear(path) == 0, "clear after conflict succeeds");
    struct stat st;
    CHECK(lstat(path, &st) != 0 && errno == ENOENT, "clear removed history.bin");
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == CLOT_PRO_STORAGE_READ_MISSING,
          "cleared history missing");
    CHECK(clot_pro_history_save_checked(path, attempted, 4) == 0,
          "save resumes after clear");
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == 4, "post-clear read length");
    CHECK(memcmp(buf, attempted, 4) == 0, "post-clear read bytes");
    CHECK(clot_pro_history_clear(path) == 0, "clear idempotent");
    CHECK(clot_pro_history_clear(path) == 0, "clear missing entry idempotent");
}

static void test_history_symlinks_and_errors(const char *root) {
    char leafdir[PATH_MAX];
    char target[PATH_MAX];
    char linkpath[PATH_MAX];
    CHECK(join_path(leafdir, sizeof(leafdir), root, "leafdir"), "join leafdir");
    CHECK(join_path(target, sizeof(target), root, "target.txt"), "join target");
    CHECK(join_path(linkpath, sizeof(linkpath), leafdir, "history.bin"), "join leaf link");
    CHECK(mkdir(leafdir, 0700) == 0, "create leafdir");
    const uint8_t target_data[] = "TARGET";
    CHECK(write_bytes(target, target_data, sizeof(target_data) - 1u, 0600), "write target");
    CHECK(symlink(target, linkpath) == 0, "create leaf symlink");

    clot_pro_storage_set_test_dir(leafdir);
    const char *path = clot_pro_storage_history_path();
    uint8_t buf[64];
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) ==
          CLOT_PRO_STORAGE_READ_SYMLINK, "leaf symlink rejected -22");
    CHECK(clot_pro_history_clear(path) == 0, "clear unlinks symlink entry");
    struct stat st;
    CHECK(lstat(linkpath, &st) != 0 && errno == ENOENT, "leaf symlink removed");
    CHECK(read_whole(target, buf, sizeof(buf)) == (int64_t)(sizeof(target_data) - 1u) &&
          memcmp(buf, target_data, sizeof(target_data) - 1u) == 0,
          "symlink target untouched by clear");

    // App directory symlink is refused for history and recovery.
    char realdir[PATH_MAX];
    char linkdir[PATH_MAX];
    CHECK(join_path(realdir, sizeof(realdir), root, "realdir"), "join realdir");
    CHECK(join_path(linkdir, sizeof(linkdir), root, "linkdir"), "join linkdir");
    CHECK(mkdir(realdir, 0700) == 0, "create realdir");
    CHECK(symlink(realdir, linkdir) == 0, "create app dir symlink");
    clot_pro_storage_set_test_dir(linkdir);
    const char *symlink_path = clot_pro_storage_history_path();
    CHECK(strncmp(symlink_path, linkdir, strlen(linkdir)) == 0,
          "symlinked test dir used as configured");
    CHECK(clot_pro_history_read_detailed(symlink_path, buf, sizeof(buf)) ==
          CLOT_PRO_STORAGE_READ_SYMLINK, "app dir symlink rejected -22");
    CHECK(clot_pro_recovery_is_pending() == 1, "recovery fails closed on symlinked app dir");
    CHECK(clot_pro_recovery_mark() < 0, "recovery mark refuses symlinked app dir");
    CHECK(clot_pro_recovery_clear() < 0, "recovery clear refuses symlinked app dir");

    // Argument validation.
    CHECK(clot_pro_history_read_detailed(NULL, buf, sizeof(buf)) ==
          CLOT_PRO_STORAGE_ERR_ARGUMENT, "read rejects NULL path");
    CHECK(clot_pro_history_read_detailed(symlink_path, NULL, sizeof(buf)) ==
          CLOT_PRO_STORAGE_ERR_ARGUMENT, "read rejects NULL buffer");
    CHECK(clot_pro_history_read_detailed(symlink_path, buf, 0) ==
          CLOT_PRO_STORAGE_ERR_ARGUMENT, "read rejects zero capacity");
    CHECK(clot_pro_history_save_checked(NULL, buf, 1) ==
          CLOT_PRO_STORAGE_ERR_ARGUMENT, "save rejects NULL path");
    CHECK(clot_pro_history_clear(NULL) == CLOT_PRO_STORAGE_ERR_ARGUMENT,
          "clear rejects NULL path");
}

static void test_recovery_marker(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "recovery"), "join recovery");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_is_pending() == 0, "missing app dir is positively absent");
    CHECK(clot_pro_recovery_clear() == 0, "clear missing app dir is idempotent");
    CHECK(clot_pro_recovery_mark() == 0, "mark creates app dir and marker");
    struct stat st;
    CHECK(stat(app, &st) == 0 && S_ISDIR(st.st_mode) && (st.st_mode & 0777) == 0700,
          "recovery app dir is 0700");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"), "join marker");
    CHECK(stat(marker, &st) == 0 && S_ISREG(st.st_mode), "marker is regular");
    CHECK((st.st_mode & 0777) == 0600, "marker mode is 0600");
    CHECK(st.st_size == 0 && st.st_nlink == 1, "marker is zero-byte single link");
    CHECK(clot_pro_recovery_is_pending() == 1, "marker pending after mark");
    CHECK(clot_pro_recovery_mark() == 0, "mark verifies existing marker idempotently");
    CHECK(clot_pro_recovery_clear() == 0, "clear removes marker");
    CHECK(clot_pro_recovery_is_pending() == 0, "marker absent after clear");
    CHECK(lstat(marker, &st) != 0 && errno == ENOENT, "marker file removed");
    CHECK(clot_pro_recovery_clear() == 0, "clear absent marker idempotent");

    // Non-zero-byte file fails closed.
    char nonzero[PATH_MAX];
    CHECK(join_path(nonzero, sizeof(nonzero), root, "nonzero"), "join nonzero");
    CHECK(mkdir(nonzero, 0700) == 0, "create nonzero dir");
    char nz_marker[PATH_MAX];
    CHECK(join_path(nz_marker, sizeof(nz_marker), nonzero, "recovery.pending"),
          "join nonzero marker");
    const uint8_t byte = 1;
    CHECK(write_bytes(nz_marker, &byte, 1u, 0600), "write non-zero marker");
    clot_pro_storage_set_test_dir(nonzero);
    CHECK(clot_pro_recovery_is_pending() == 1, "non-zero marker is pending fail-closed");
    CHECK(clot_pro_recovery_clear() < 0, "clear refuses non-zero marker");
    CHECK(lstat(nz_marker, &st) == 0 && st.st_size == 1, "non-zero marker preserved");
    CHECK(clot_pro_recovery_mark() < 0, "mark refuses non-zero marker");

    // Wrong mode fails closed.
    char badmode[PATH_MAX];
    CHECK(join_path(badmode, sizeof(badmode), root, "badmode"), "join badmode");
    CHECK(mkdir(badmode, 0700) == 0, "create badmode dir");
    char bm_marker[PATH_MAX];
    CHECK(join_path(bm_marker, sizeof(bm_marker), badmode, "recovery.pending"),
          "join badmode marker");
    CHECK(write_bytes(bm_marker, &byte, 0u, 0644), "write permissive marker");
    clot_pro_storage_set_test_dir(badmode);
    CHECK(clot_pro_recovery_is_pending() == 1, "permissive marker is pending");
    CHECK(clot_pro_recovery_clear() < 0, "clear refuses permissive marker");
    CHECK(clot_pro_recovery_mark() < 0, "mark refuses permissive marker");

    // Symlink marker fails closed and is not unlinked.
    char symdir[PATH_MAX];
    char symtarget[PATH_MAX];
    char symmarker[PATH_MAX];
    CHECK(join_path(symdir, sizeof(symdir), root, "symmarker"), "join symmarker dir");
    CHECK(join_path(symtarget, sizeof(symtarget), root, "marker-target"), "join marker target");
    CHECK(join_path(symmarker, sizeof(symmarker), symdir, "recovery.pending"),
          "join symlink marker");
    CHECK(mkdir(symdir, 0700) == 0, "create symmarker dir");
    const uint8_t target_byte = 7;
    CHECK(write_bytes(symtarget, &target_byte, 1u, 0600), "write marker target");
    CHECK(symlink(symtarget, symmarker) == 0, "create marker symlink");
    clot_pro_storage_set_test_dir(symdir);
    CHECK(clot_pro_recovery_is_pending() == 1, "symlink marker is pending");
    CHECK(clot_pro_recovery_clear() < 0, "clear refuses symlink marker");
    CHECK(lstat(symmarker, &st) == 0 && S_ISLNK(st.st_mode), "symlink marker preserved");
    CHECK(clot_pro_recovery_mark() < 0, "mark refuses symlink marker");
}

int main(void) {
    @autoreleasepool {
        const char *tmp = getenv("TMPDIR");
        if (tmp == NULL || tmp[0] != '/') tmp = "/tmp";
        char root[PATH_MAX];
        int n = snprintf(root, sizeof(root), "%s/clot-pro-storage-test.XXXXXX", tmp);
        CHECK(n > 0 && (size_t)n < sizeof(root), "temp root template fits");
        if (n <= 0 || (size_t)n >= sizeof(root)) return 1;
        char *created = mkdtemp(root);
        CHECK(created != NULL, "mkdtemp succeeded under TMPDIR");
        if (created == NULL) return 1;

        test_history_round_trip_and_permissions(root);
        test_history_conflict_and_clear(root);
        test_history_symlinks_and_errors(root);
        test_recovery_marker(root);

        int64_t now = clot_pro_wall_clock_s();
        CHECK(now > 1000000000LL, "wall clock returns Unix epoch seconds");

        clot_pro_storage_set_test_dir(NULL);
        remove_tree(root);
    }
    if (g_failures != 0) {
        fprintf(stderr, "FAILED: %d of %d checks failed\n", g_failures, g_checks);
        return 1;
    }
    printf("Clot Pro storage offline tests: %d checks passed\n", g_checks);
    return 0;
}
