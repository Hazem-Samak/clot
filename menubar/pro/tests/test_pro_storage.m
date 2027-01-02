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
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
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

static int g_test_lock_hook_fd = -1;

static void test_lock_hook(int32_t stage) {
    if (stage == 1 && g_test_lock_hook_fd >= 0) {
        char token = 'H';
        ssize_t wrote = write(g_test_lock_hook_fd, &token, 1u);
        (void)wrote;
    }
}

static int g_pause_hook_ready_fd = -1;
static int g_pause_hook_go_fd = -1;

// Deterministically pause a contender inside the pre-.discharge.lock hook
// (stage 2) until the orchestrating process retires the marker and releases
// the lock, then resumes it with a pipe token (no sleeps).
static void pause_discharge_lock_hook(int32_t stage) {
    if (stage == 2 && g_pause_hook_ready_fd >= 0 && g_pause_hook_go_fd >= 0) {
        char token = 'H';
        ssize_t wrote = write(g_pause_hook_ready_fd, &token, 1u);
        (void)wrote;
        char resume = 0;
        while (read(g_pause_hook_go_fd, &resume, 1u) < 0 && errno == EINTR) {}
    }
}

// Multi-purpose deterministic hook for lock-order races:
//   stage 5 token: reports if .control.lock was acquired when it must not be.
//   stage 5 plant: creates an abandoned discharge marker under the locks.
//   stage 3/4 pause: stops before the .discharge.lock acquisition until resumed.
static int32_t g_pause_stage = 0;
static int g_pause_stage_ready_fd = -1;
static int g_pause_stage_go_fd = -1;
static int g_control_token_fd = -1;
static char g_plant_discharge_marker_path[PATH_MAX];
static char g_plant_rollback_marker_path[PATH_MAX];

static void multi_stage_lock_hook(int32_t stage) {
    if (stage == 5 && g_control_token_fd >= 0) {
        char token = 'C';
        ssize_t wrote = write(g_control_token_fd, &token, 1u);
        (void)wrote;
    }
    if (stage == 5 && g_plant_discharge_marker_path[0] != '\0') {
        int fd = open(g_plant_discharge_marker_path,
                      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            (void)fchmod(fd, 0600);
            (void)fsync(fd);
            (void)close(fd);
        }
    }
    if (stage == 6 && g_plant_rollback_marker_path[0] != '\0') {
        // Plant an unexpected valid marker under .storage.lock right before
        // rollback recreation attempts its exclusive create.
        int fd = open(g_plant_rollback_marker_path,
                      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            (void)fchmod(fd, 0600);
            (void)fsync(fd);
            (void)close(fd);
        }
    }
    if (stage == g_pause_stage && g_pause_stage_ready_fd >= 0 &&
        g_pause_stage_go_fd >= 0) {
        char token = 'H';
        ssize_t wrote = write(g_pause_stage_ready_fd, &token, 1u);
        (void)wrote;
        char resume = 0;
        while (read(g_pause_stage_go_fd, &resume, 1u) < 0 && errno == EINTR) {}
    }
}

// Mutate the discharge obligation marker at clear's stage-5 hook (after
// .control.lock acquisition, before .storage.lock) to reproduce an external
// removal or replacement between adopt() and recovery_clear().
static char g_stage5_discharge_path[PATH_MAX];
static bool g_stage5_discharge_replace = false;

static void mutate_discharge_stage5_hook(int32_t stage) {
    if (stage == 5 && g_stage5_discharge_path[0] != '\0') {
        (void)unlink(g_stage5_discharge_path);
        if (g_stage5_discharge_replace) {
            int fd = open(g_stage5_discharge_path,
                          O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                          0600);
            if (fd >= 0) {
                (void)fchmod(fd, 0600);
                (void)fsync(fd);
                (void)close(fd);
            }
        }
    }
}

// One-shot stage-1 hook used by the discharge publication lock-replacement
// regression: after Process A validates .discharge.lock but before it acquires
// .storage.lock, replace the lock file and run a synchronous child that adopts
// the replacement and completes a verified release (retiring both markers).
static char g_replace_discharge_lock_path[PATH_MAX];
static char g_replace_discharge_app_dir[PATH_MAX];
static bool g_replace_discharge_stage1_armed = false;
static bool g_replace_discharge_stage1_ran = false;
static int32_t g_replace_discharge_outcome[4] = { -99, -99, -99, -99 };

static void replace_discharge_stage1_hook(int32_t stage) {
    if (stage != 1 || !g_replace_discharge_stage1_armed ||
        g_replace_discharge_stage1_ran ||
        g_replace_discharge_lock_path[0] == '\0') {
        return;
    }
    g_replace_discharge_stage1_ran = true;
    (void)unlink(g_replace_discharge_lock_path);
    int fd = open(g_replace_discharge_lock_path,
                  O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd >= 0) {
        (void)fchmod(fd, 0600);
        (void)fsync(fd);
        (void)close(fd);
    }
    int result_pipe[2];
    if (pipe(result_pipe) != 0) return;
    pid_t pid = fork();
    if (pid < 0) {
        (void)close(result_pipe[0]);
        (void)close(result_pipe[1]);
        return;
    }
    if (pid == 0) {
        (void)close(result_pipe[0]);
        clot_pro_storage_set_test_dir(g_replace_discharge_app_dir);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        int32_t prov_b = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_RELEASE, &prov_b);
        int32_t clear_rc = begin_rc == 0
            ? clot_pro_recovery_discharge_clear() : -99;
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : -99;
        int32_t outcome[4] = { adopt_rc, begin_rc, clear_rc, end_rc };
        ssize_t wrote = write(result_pipe[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(result_pipe[1]);
    int32_t outcome[4] = { -98, -98, -98, -98 };
    ssize_t got = read(result_pipe[0], outcome, sizeof(outcome));
    (void)close(result_pipe[0]);
    int status = 0;
    if (waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
        WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(outcome)) {
        memcpy(g_replace_discharge_outcome, outcome, sizeof(outcome));
    }
}

// Arm a one-shot directory-identity fstat failure at the exact rollback
// recreation boundary (stage 6 runs inside storage_marker_restore_named()
// immediately before openat) so storage_marker_valid() fails right after the
// exclusive create.
static void fail_restore_fstat_hook(int32_t stage) {
    if (stage == 6) {
        clot_pro_storage_set_test_fail_dir_fstat(1);
    }
}

// Arm one-shot marker fstat/fstatat failures at the rollback recreation
// boundary so both identity lookups fail after the exclusive create.
static void fail_restore_marker_stat_hook(int32_t stage) {
    if (stage == 6) {
        clot_pro_storage_set_test_fail_marker_fstat(1);
        clot_pro_storage_set_test_fail_marker_fstatat(1);
    }
}

// Replace a newly created marker with an external marker M2 at stage 7,
// between close(fd) and the named fstatat lookup.
static char g_replace_marker_path[PATH_MAX];
static int g_replace_marker_skip = 0;
static struct stat g_replace_marker_created;
static bool g_replace_marker_created_valid = false;

static void replace_after_create_hook(int32_t stage) {
    if ((stage == 7 || stage == 8) && g_replace_marker_path[0] != '\0') {
        if (stage == 7 && g_replace_marker_skip > 0) {
            g_replace_marker_skip--;
            return;
        }
        (void)unlink(g_replace_marker_path);
        int fd = open(g_replace_marker_path,
                      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            (void)fchmod(fd, 0600);
            (void)fsync(fd);
            (void)close(fd);
            if (lstat(g_replace_marker_path, &g_replace_marker_created) == 0) {
                g_replace_marker_created_valid = true;
            } else {
                g_replace_marker_created_valid = false;
            }
        }
    }
}

// Replace the observed marker with an external marker at stage 1, inside
// storage_marker_clear_named_expected after the observed identity was captured
// and before .storage.lock is acquired.
static void replace_at_storage_lock_hook(int32_t stage) {
    if (stage == 1 && g_replace_marker_path[0] != '\0') {
        (void)unlink(g_replace_marker_path);
        int fd = open(g_replace_marker_path,
                      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            (void)fchmod(fd, 0600);
            (void)fsync(fd);
            (void)close(fd);
            if (lstat(g_replace_marker_path, &g_replace_marker_created) == 0) {
                g_replace_marker_created_valid = true;
            } else {
                g_replace_marker_created_valid = false;
            }
        }
    }
}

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

// Probe discharge lock ownership from a forked child. The child discards its
// inherited lock descriptors (without unlocking the parent's flocks) before
// calling adopt (requires a marker) or mark (fails with -31 when the parent
// still holds .discharge.lock even if the marker is absent).
static int32_t probe_child_discharge(const char *app, bool adopt) {
    int results[2];
    if (pipe(results) != 0) return -999;
    pid_t pid = fork();
    if (pid < 0) {
        (void)close(results[0]);
        (void)close(results[1]);
        return -999;
    }
    if (pid == 0) {
        (void)close(results[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t rc = adopt ? clot_pro_recovery_discharge_adopt()
                           : clot_pro_recovery_discharge_mark();
        ssize_t wrote = write(results[1], &rc, sizeof(rc));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t rc = -999;
    ssize_t got = read(results[0], &rc, sizeof(rc));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    if (waitpid(pid, &status, 0) != pid || !WIFEXITED(status) ||
        WEXITSTATUS(status) != 0 || got != (ssize_t)sizeof(rc)) {
        return -999;
    }
    return rc;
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

static void test_recovery_discharge_marker(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "discharge"), "join discharge");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "discharge marker missing app dir is positively absent");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "discharge marker clear missing app dir is idempotent");
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "discharge marker mark creates app dir and marker");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.discharge.pending"),
          "join discharge marker");
    struct stat st;
    CHECK(stat(marker, &st) == 0 && S_ISREG(st.st_mode), "discharge marker regular");
    CHECK((st.st_mode & 0777) == 0600, "discharge marker mode is 0600");
    CHECK(st.st_size == 0 && st.st_nlink == 1, "discharge marker zero-byte single link");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1, "discharge marker pending after mark");
    CHECK(clot_pro_recovery_discharge_mark() == 0, "discharge mark idempotent");
    CHECK(clot_pro_recovery_discharge_clear() == 0, "discharge clear removes marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0, "discharge marker absent after clear");
    CHECK(lstat(marker, &st) != 0 && errno == ENOENT, "discharge marker file removed");
    CHECK(clot_pro_recovery_discharge_clear() == 0, "discharge clear absent idempotent");

    // Non-zero-byte and permissive discharge markers fail closed.
    const uint8_t byte = 1;
    CHECK(write_bytes(marker, &byte, 1u, 0600), "write non-zero discharge marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "non-zero discharge marker is pending");
    CHECK(clot_pro_recovery_discharge_mark() < 0,
          "discharge mark refuses non-zero marker");
    CHECK(clot_pro_recovery_discharge_clear() < 0,
          "discharge clear refuses non-zero marker");
    CHECK(write_bytes(marker, &byte, 0u, 0644), "write permissive discharge marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "permissive discharge marker is pending");
    CHECK(clot_pro_recovery_discharge_clear() < 0,
          "discharge clear refuses permissive marker");
    CHECK(clot_pro_recovery_discharge_mark() < 0,
          "discharge mark refuses permissive marker");
    CHECK(unlink(marker) == 0, "cleanup discharge marker");
}

static void test_recovery_clear_fsync_rollback(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "fsync"), "join fsync");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "fsync test mark creates marker");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"), "join fsync marker");

    // Inject a parent-directory fsync failure after unlink. Clear must fail
    // and immediately recreate the hardened marker before releasing the lock.
    clot_pro_storage_set_test_fail_dir_fsync(1);
    CHECK(clot_pro_recovery_clear() < 0, "clear fails on injected dir fsync failure");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "pending marker visible after fsync failure rollback");
    struct stat st;
    CHECK(stat(marker, &st) == 0 && S_ISREG(st.st_mode), "rolled-back marker exists");
    CHECK((st.st_mode & 0777) == 0600, "rolled-back marker mode is 0600");
    CHECK(st.st_size == 0 && st.st_nlink == 1, "rolled-back marker zero-byte single link");

    // Discharge marker clear uses the same rollback path.
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_clear() == 0, "clean clear after clearing seam");
    CHECK(clot_pro_recovery_is_pending() == 0, "marker absent after clean clear");
    CHECK(clot_pro_recovery_discharge_mark() == 0, "mark discharge for fsync rollback");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    CHECK(clot_pro_recovery_discharge_clear() < 0,
          "discharge clear fails on injected dir fsync failure");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "discharge marker visible after fsync rollback");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_discharge_clear() == 0, "discharge clear recovers after seam reset");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "discharge marker absent after clean clear");

    // The private serialization lock exists as a 0600 regular file.
    char lockpath[PATH_MAX];
    CHECK(join_path(lockpath, sizeof(lockpath), app, ".storage.lock"), "join storage lock");
    CHECK(stat(lockpath, &st) == 0 && S_ISREG(st.st_mode), "storage lock regular");
    CHECK((st.st_mode & 0777) == 0600 && st.st_uid == getuid(), "storage lock is private");
}

static void test_recovery_transaction_ownership(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "txowner"), "join txowner");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(0, &provisional) == 0,
          "parent transaction begins exclusively");
    CHECK(provisional == 0, "non-discharge transaction reports no provisional marker");
    CHECK(clot_pro_recovery_is_pending() == 1, "parent transaction marker pending");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join txowner marker");

    int results[2];
    CHECK(pipe(results) == 0, "create transaction result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork transaction contender");
    if (pid == 0) {
        (void)close(results[0]);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(0, &child_provisional);
        int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
        int32_t outcome[3] = { begin_rc, child_provisional, end_rc };
        ssize_t wrote = write(results[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t outcome[3] = { 0, 0, 0 };
    ssize_t got = read(results[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "transaction contender exited cleanly");
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "second process begin_tx refuses existing transaction marker");
    CHECK(outcome[1] == 0, "refused begin_tx leaves provisional output 0");
    CHECK(outcome[2] < 0, "second process cannot end parent transaction");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "parent marker survives child attempt to clear");
    struct stat st;
    CHECK(stat(marker, &st) == 0 && S_ISREG(st.st_mode),
          "parent marker still on disk after contention");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0, "parent transaction clears own marker");
    CHECK(clot_pro_recovery_is_pending() == 0, "marker absent after parent end_tx");
    CHECK(lstat(marker, &st) != 0 && errno == ENOENT, "parent marker file removed");

    // A crashing transaction leaves recovery.pending visible to the next start.
    pid = fork();
    CHECK(pid >= 0, "fork crashing transaction");
    if (pid == 0) {
        int32_t child_provisional = -1;
        if (clot_pro_recovery_begin_tx(0, &child_provisional) == 0) _exit(0);
        _exit(2);
    }
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "crashing transaction child began cleanly");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "crashing transaction leaves marker pending");
    CHECK(clot_pro_recovery_state() == 1,
          "next start observes crashed transaction marker");
    CHECK(clot_pro_recovery_clear() == 0,
          "explicit acknowledgment clear removes crashed transaction marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "crashed transaction marker gone after explicit clear");
}

static void test_recovery_transaction_discharge_markers(const char *root) {
    // Definite pre-mutation refusal retires the transaction's provisional
    // discharge marker so restart sees no false SMC obligation.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "txprovisional"), "join txprovisional");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(1, &provisional) == 0,
          "discharge transaction begins");
    CHECK(provisional == 1, "new discharge marker is provisional");
    CHECK(clot_pro_recovery_is_pending() == 1, "transaction marker exists");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "provisional discharge marker exists");
    CHECK(clot_pro_recovery_end_tx(1, 1) == 0,
          "definite refusal ends transaction clearing provisional discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "transaction marker cleared after refusal");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "provisional discharge marker cleared after refusal");

    // A pre-existing discharge obligation is preserved and never cleared as a
    // provisional marker. Ordinary and new-discharge transactions are refused.
    char pre[PATH_MAX];
    CHECK(join_path(pre, sizeof(pre), root, "txpreexisting"), "join txpreexisting");
    clot_pro_storage_set_test_dir(pre);
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "create pre-existing discharge obligation marker");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) ==
          CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "ordinary transaction refused while discharge obligation exists");
    CHECK(provisional == 0, "refused ordinary transaction reports no provisional");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "refused ordinary transaction leaves no transient marker");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) ==
          CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "new discharge transaction refused while discharge obligation exists");
    CHECK(provisional == 0, "refused new discharge reports no provisional");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "refused new discharge leaves no transient marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "refused transactions leave discharge obligation intact");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_UPDATE, &provisional) == 0,
          "update transaction begins with existing discharge marker");
    CHECK(provisional == 0, "pre-existing discharge marker is not provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "transaction clears transient marker preserving existing obligation");
    CHECK(clot_pro_recovery_is_pending() == 0, "transient marker gone");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "pre-existing discharge obligation preserved");

    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE, &provisional) == 0,
          "release transaction begins with existing discharge marker");
    CHECK(provisional == 0, "existing marker remains non-provisional for release");
    CHECK(clot_pro_recovery_end_tx(1, 1) < 0,
          "transaction cannot clear a pre-existing discharge obligation as provisional");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "pre-existing discharge obligation survives refusal cleanup request");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "transaction marker remains when cleanup request conflicts");
    CHECK(clot_pro_recovery_clear() == 0, "explicit clear removes transient marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "confirmed release clear removes discharge obligation");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "discharge obligation gone after explicit release clear");

    // Parent-directory fsync failure after end_tx unlink rolls back the marker.
    char fsync_app[PATH_MAX];
    CHECK(join_path(fsync_app, sizeof(fsync_app), root, "txfsync"), "join txfsync");
    clot_pro_storage_set_test_dir(fsync_app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(0, &provisional) == 0, "fsync tx begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    CHECK(clot_pro_recovery_end_tx(1, 0) == CLOT_PRO_STORAGE_ERR_RESTORED,
          "end_tx returns RESTORED (-10) when clear fsync rolls back marker");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "end_tx fsync failure recreates recovery.pending");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_clear() == 0, "cleanup after end_tx rollback");
}

static void test_control_lock_live_transaction(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "controllock"), "join controllock");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "live owner begins discharge transaction");
    CHECK(provisional == 1, "live owner discharge marker provisional");
    CHECK(clot_pro_recovery_is_pending() == 1, "live owner recovery marker exists");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "live owner discharge marker exists");
    char lockpath[PATH_MAX];
    CHECK(join_path(lockpath, sizeof(lockpath), app, ".control.lock"),
          "join control lock");
    struct stat st;
    CHECK(stat(lockpath, &st) == 0 && S_ISREG(st.st_mode) &&
          (st.st_mode & 0777) == 0600 && st.st_uid == getuid() && st.st_nlink == 1,
          "control lock is a hardened 0600 regular single-link file");

    int results[2];
    CHECK(pipe(results) == 0, "create control lock result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork clear contender against live transaction");
    if (pid == 0) {
        (void)close(results[0]);
        int32_t clear_rc = clot_pro_recovery_clear();
        int32_t discharge_rc = clot_pro_recovery_discharge_clear();
        int32_t outcome[2] = { clear_rc, discharge_rc };
        ssize_t wrote = write(results[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t outcome[2] = { 0, 0 };
    ssize_t got = read(results[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "clear contender exited cleanly");
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "live transaction refuses recovery_clear with -30");
    CHECK(outcome[1] == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "live transaction refuses discharge_clear with -30");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "live owner recovery marker survives refusal");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "live owner discharge marker survives refusal");
    CHECK(clot_pro_recovery_end_tx(1, 1) == 0, "live owner ends own transaction");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "owner transaction clears both markers");

    // Simulated crash: owner begins a transaction and exits without end_tx.
    // The kernel releases its flock, so a surviving process can clear.
    char crash_app[PATH_MAX];
    CHECK(join_path(crash_app, sizeof(crash_app), root, "controlcrash"),
          "join controlcrash");
    clot_pro_storage_set_test_dir(crash_app);
    int ready[2];
    CHECK(pipe(ready) == 0, "create crash ready pipe");
    pid = fork();
    CHECK(pid >= 0, "fork crashing owner");
    if (pid == 0) {
        (void)close(ready[0]);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_NEW, &child_provisional);
        ssize_t wrote = write(ready[1], &begin_rc, sizeof(begin_rc));
        (void)wrote;
        (void)close(ready[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    int32_t begin_rc = -999;
    ssize_t got_begin = read(ready[0], &begin_rc, sizeof(begin_rc));
    (void)got_begin;
    (void)close(ready[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "crashing owner exited");
    CHECK(begin_rc == 0, "crashing owner began transaction");
    CHECK(clot_pro_recovery_is_pending() == 1, "crash leaves recovery marker pending");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "crash leaves discharge marker pending");
    CHECK(clot_pro_recovery_state() == 1,
          "surviving process observes crashed recovery marker");
    CHECK(clot_pro_recovery_clear() == 0,
          "surviving process acquires control lock and clears after crash");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "surviving process clears discharge marker after crash");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "markers absent after crash recovery clear");
}

static void test_discharge_obligation_refusal_race(const char *root) {
    // Both processes predate the discharge marker: the contender is forked
    // before Process A completes its SMC discharge write.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "dischargerace"),
          "join dischargerace");
    clot_pro_storage_set_test_dir(app);
    int go[2];
    int result[2];
    CHECK(pipe(go) == 0, "create discharge race go pipe");
    CHECK(pipe(result) == 0, "create discharge race result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork discharge race contender");
    if (pid == 0) {
        (void)close(go[1]);
        (void)close(result[0]);
        char token = 0;
        ssize_t got_token = read(go[0], &token, 1u);
        (void)got_token;
        int32_t ordinary_provisional = -1;
        int32_t ordinary_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_ORDINARY, &ordinary_provisional);
        int32_t new_provisional = -1;
        int32_t new_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_NEW, &new_provisional);
        int32_t outcome[6] = {
            ordinary_rc,
            ordinary_provisional,
            new_rc,
            new_provisional,
            clot_pro_recovery_is_pending(),
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(go[0]);
    (void)close(result[1]);

    // Process A completes an SMC discharge write and leaves the durable
    // discharge obligation marker on disk.
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "process A begins new discharge transaction");
    CHECK(provisional == 1, "process A discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A finishes discharge write leaving obligation marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "process A clears transient recovery marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "process A leaves discharge obligation marker");

    char token = 1;
    ssize_t sent = write(go[1], &token, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t outcome[6] = { 0, 0, 0, 0, 0, 0 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "discharge race contender exited cleanly");
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "ordinary PowerUI write refused with -31 by durable obligation");
    CHECK(outcome[1] == 0, "refused ordinary write reports no provisional");
    CHECK(outcome[2] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "new SMC discharge refused with -31 while obligation exists");
    CHECK(outcome[3] == 0, "refused new discharge reports no provisional");
    CHECK(outcome[4] == 0, "refused transactions leave no transient marker");
    CHECK(outcome[5] == 1, "discharge obligation remains intact");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "parent still sees intact discharge obligation");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup clears discharge obligation after race");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "cleanup leaves no transient marker");
}

static void test_foreign_preflight_conflict_release_race(const char *root) {
    // Process A owns an SMC discharge obligation. Already-running Process B
    // attempts an ordinary write and is refused with -31. That refusal must
    // not publish a shared recovery.pending marker (which would later block
    // Process A's discharge release with -30) or recreate a foreign obligation.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "foreignpreflight"),
          "join foreignpreflight");
    clot_pro_storage_set_test_dir(app);
    int go[2];
    int result[2];
    CHECK(pipe(go) == 0, "create foreign preflight go pipe");
    CHECK(pipe(result) == 0, "create foreign preflight result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork foreign preflight contender");
    if (pid == 0) {
        (void)close(go[1]);
        (void)close(result[0]);
        char token = 0;
        ssize_t got_first = read(go[0], &token, 1u);
        (void)got_first;
        int32_t ordinary_provisional = -1;
        int32_t ordinary_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_ORDINARY, &ordinary_provisional);
        int32_t outcome[4] = {
            ordinary_rc,
            ordinary_provisional,
            clot_pro_recovery_is_pending(),
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        ssize_t got_second = read(go[0], &token, 1u);
        (void)got_second;
        // Refresh after Process A releases: read-only marker checks observe
        // both markers absent and create neither.
        int32_t after[2] = {
            clot_pro_recovery_is_pending(),
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote_after = write(result[1], after, sizeof(after));
        (void)wrote_after;
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(go[0]);
    (void)close(result[1]);

    // Process A completes an SMC discharge write leaving only the durable
    // discharge obligation marker (no transient recovery.pending).
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "process A begins new SMC discharge transaction");
    CHECK(provisional == 1, "process A discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A finishes discharge write leaving obligation marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "process A leaves no transient recovery marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "process A leaves discharge obligation marker");

    // Process B (already running) attempts an ordinary write and is refused.
    char token = 1;
    ssize_t sent_first = write(go[1], &token, 1u);
    (void)sent_first;
    int32_t outcome[4] = { 0, 0, 0, 0 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "process B ordinary write refused with -31");
    CHECK(outcome[1] == 0, "process B refused write reports no provisional");
    CHECK(outcome[2] == 0,
          "refused process B does not publish a shared recovery marker");
    CHECK(outcome[3] == 1,
          "process B leaves Process A's discharge obligation intact");

    // Process A reaches target and performs the verified discharge release.
    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "process A release transaction succeeds after refused contender");
    CHECK(release_provisional == 0,
          "process A release preserves existing discharge marker as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "process A clears discharge obligation during release");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A release transaction clears recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after verified release");

    // Process B refreshes after release and recreates neither marker.
    ssize_t sent_second = write(go[1], &token, 1u);
    (void)sent_second;
    int32_t after[2] = { 1, 1 };
    ssize_t got_after = read(result[0], after, sizeof(after));
    (void)got_after;
    (void)close(go[1]);
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "foreign preflight contender exited cleanly");
    CHECK(after[0] == 0 && after[1] == 0,
          "refreshed process B observes no recovery or discharge markers");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "refreshed process B recreates neither marker");
}

static void test_discharge_lock_ownership_startup(const char *root) {
    // Live-owner startup: Process A leaves an active discharge obligation and
    // keeps .discharge.lock held across end_tx. A second process starting up
    // must classify it LIVE_FOREIGN (2), write no recovery.pending, and refuse
    // discharge transactions/clears without blocking Process A's release.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "livedischarge"),
          "join livedischarge");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "live owner begins discharge transaction");
    CHECK(provisional == 1, "live owner discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner finishes discharge write keeping obligation and lock");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "live owner cleared transient recovery marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "live owner keeps discharge obligation marker");
    char lockpath[PATH_MAX];
    CHECK(join_path(lockpath, sizeof(lockpath), app, ".discharge.lock"),
          "join discharge lock");
    struct stat st;
    CHECK(stat(lockpath, &st) == 0 && S_ISREG(st.st_mode) &&
          (st.st_mode & 0777) == 0600 && st.st_uid == getuid() && st.st_nlink == 1,
          "discharge lock is a hardened 0600 regular single-link file");

    int results[2];
    CHECK(pipe(results) == 0, "create live startup result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork live startup contender");
    if (pid == 0) {
        (void)close(results[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t state_rc = clot_pro_recovery_discharge_state();
        int32_t recovery_state_rc = clot_pro_recovery_state();
        int32_t after_state_recovery = clot_pro_recovery_is_pending();
        int32_t after_state_discharge = clot_pro_recovery_discharge_is_pending();
        int32_t release_provisional = -1;
        int32_t release_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_RELEASE, &release_provisional);
        int32_t clear_rc = clot_pro_recovery_discharge_clear();
        int32_t after_attempt_recovery = clot_pro_recovery_is_pending();
        int32_t after_attempt_discharge = clot_pro_recovery_discharge_is_pending();
        int32_t outcome[9] = {
            state_rc, recovery_state_rc,
            after_state_recovery, after_state_discharge,
            release_rc, release_provisional, clear_rc,
            after_attempt_recovery, after_attempt_discharge,
        };
        ssize_t wrote = write(results[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t outcome[9] = { 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    ssize_t got = read(results[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "live startup contender exited cleanly");
    CHECK(outcome[0] == 2, "live discharge classified LIVE_FOREIGN");
    CHECK(outcome[1] == 0, "no transient recovery marker classified absent");
    CHECK(outcome[2] == 0, "live startup writes no recovery.pending");
    CHECK(outcome[3] == 1, "live discharge obligation remains present");
    CHECK(outcome[4] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "foreign live discharge lock refuses release tx with -31");
    CHECK(outcome[5] == 0, "refused foreign release reports no provisional");
    CHECK(outcome[6] == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "foreign live discharge lock refuses discharge_clear with -30");
    CHECK(outcome[7] == 0 && outcome[8] == 1,
          "foreign startup attempts leave markers unchanged");

    // Process A still holds its own lock and can release cleanly.
    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "live owner release transaction succeeds after foreign startup");
    CHECK(release_provisional == 0,
          "live owner release preserves existing marker as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "live owner clears discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner clears recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after live owner release");

    // Crashed-owner startup: Process A activates discharge and exits without
    // releasing. The kernel drops .discharge.lock so Process B sees ABANDONED
    // and can take over crash recovery.
    char crash_app[PATH_MAX];
    CHECK(join_path(crash_app, sizeof(crash_app), root, "crasheddischarge"),
          "join crasheddischarge");
    clot_pro_storage_set_test_dir(crash_app);
    int ready[2];
    CHECK(pipe(ready) == 0, "create crashed discharge ready pipe");
    pid = fork();
    CHECK(pid >= 0, "fork crashing discharge owner");
    if (pid == 0) {
        (void)close(ready[0]);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_NEW, &child_provisional);
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : begin_rc;
        int32_t outcome_child[2] = { begin_rc, end_rc };
        ssize_t wrote = write(ready[1], outcome_child, sizeof(outcome_child));
        (void)wrote;
        (void)close(ready[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    int32_t child_outcome[2] = { -999, -999 };
    ssize_t got_begin = read(ready[0], child_outcome, sizeof(child_outcome));
    (void)got_begin;
    (void)close(ready[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "crashing discharge owner exited");
    CHECK(child_outcome[0] == 0 && child_outcome[1] == 0,
          "crashing owner left active discharge obligation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "crash leaves only discharge obligation marker");

    // Process B startup classification and crash recovery takeover.
    clot_pro_storage_set_test_dir(crash_app);
    CHECK(clot_pro_recovery_discharge_state() == 1,
          "crashed discharge owner classified ABANDONED");
    CHECK(clot_pro_recovery_state() == 0,
          "crashed discharge owner left no transient recovery marker");
    int32_t takeover_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &takeover_provisional) == 0,
          "surviving process acquires crashed discharge lock");
    CHECK(takeover_provisional == 0,
          "crashed discharge marker preserved as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "surviving process clears crashed discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "surviving process clears takeover recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "markers absent after crashed-owner recovery");

    // Live control-lock holder classification for the transient marker.
    char tx_app[PATH_MAX];
    CHECK(join_path(tx_app, sizeof(tx_app), root, "liverecoverystate"),
          "join liverecoverystate");
    clot_pro_storage_set_test_dir(tx_app);
    int32_t tx_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &tx_provisional) == 0,
          "live transaction begins for recovery state probe");
    int tx_results[2];
    CHECK(pipe(tx_results) == 0, "create recovery state probe pipe");
    pid = fork();
    CHECK(pid >= 0, "fork recovery state probe");
    if (pid == 0) {
        (void)close(tx_results[0]);
        clot_pro_storage_set_test_dir(tx_app);
        int32_t recovery_rc = clot_pro_recovery_state();
        int32_t discharge_rc = clot_pro_recovery_discharge_state();
        int32_t clear_rc = clot_pro_recovery_clear();
        int32_t outcome_probe[3] = { recovery_rc, discharge_rc, clear_rc };
        ssize_t wrote = write(tx_results[1], outcome_probe, sizeof(outcome_probe));
        (void)wrote;
        (void)close(tx_results[1]);
        _exit(0);
    }
    (void)close(tx_results[1]);
    int32_t probe_outcome[3] = { 0, 0, 0 };
    ssize_t got_probe = read(tx_results[0], probe_outcome, sizeof(probe_outcome));
    (void)got_probe;
    (void)close(tx_results[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "recovery state probe exited cleanly");
    CHECK(probe_outcome[0] == 2,
          "live transaction recovery marker classified LIVE_FOREIGN");
    CHECK(probe_outcome[1] == 0,
          "no discharge marker classified absent during ordinary tx");
    CHECK(probe_outcome[2] == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "live transaction refuses foreign recovery_clear with -30");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "live transaction marker survives foreign probe");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live transaction clears own marker after probe");
}

static void test_discharge_adopt_revalidates_after_retire(const char *root) {
    // Finding #1: Process B pauses right before acquiring .discharge.lock
    // while Process A retires recovery.discharge.pending and releases the
    // lock. B must re-check the marker under the locks and return NONE without
    // resurrecting the marker or retaining .discharge.lock.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "adoptretire"), "join adoptretire");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "retire owner begins discharge transaction");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "retire owner keeps obligation and .discharge.lock");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "retire owner discharge marker present before race");

    int ready[2];
    int go[2];
    int result[2];
    int done[2];
    int hold[2];
    CHECK(pipe(ready) == 0, "create adopt retire ready pipe");
    CHECK(pipe(go) == 0, "create adopt retire go pipe");
    CHECK(pipe(result) == 0, "create adopt retire result pipe");
    CHECK(pipe(done) == 0, "create adopt retire done pipe");
    CHECK(pipe(hold) == 0, "create adopt retire hold pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork paused adopt contender");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(result[0]);
        (void)close(done[0]);
        (void)close(hold[1]);
        clot_pro_storage_set_test_dir(app);
        g_pause_hook_ready_fd = ready[1];
        g_pause_hook_go_fd = go[0];
        clot_pro_storage_set_test_lock_hook(pause_discharge_lock_hook);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        int32_t outcome[3] = {
            adopt_rc,
            clot_pro_recovery_is_pending(),
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        char done_token = 'D';
        ssize_t wrote_done = write(done[1], &done_token, 1u);
        (void)wrote_done;
        (void)close(done[1]);
        // Stay alive until the parent proves the temporary .discharge.lock
        // descriptor was already released before process exit.
        char hold_token = 0;
        while (read(hold[0], &hold_token, 1u) < 0 && errno == EINTR) {}
        (void)close(hold[0]);
        (void)close(ready[1]);
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(result[1]);
    (void)close(done[1]);
    (void)close(hold[0]);

    char token = 0;
    ssize_t got_ready = read(ready[0], &token, 1u);
    (void)got_ready;
    (void)close(ready[0]);
    CHECK(got_ready == 1 && token == 'H',
          "adopt contender paused right before .discharge.lock");

    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "retire owner begins release transaction");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "retire owner clears discharge obligation and releases lock");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "retire owner ends release transaction");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "retire owner leaves both markers absent");

    char resume = 1;
    ssize_t sent = write(go[1], &resume, 1u);
    (void)sent;
    (void)close(go[1]);

    int32_t outcome[3] = { -1, 1, 1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    char done_token = 0;
    ssize_t got_done = read(done[0], &done_token, 1u);
    (void)got_done;
    (void)close(done[0]);
    CHECK(got_done == 1 && done_token == 'D',
          "paused adopt contender returned from adopt");
    CHECK(outcome[0] == CLOT_PRO_DISCHARGE_NONE,
          "resumed adopt rechecks under lock and returns NONE");
    CHECK(outcome[1] == 0 && outcome[2] == 0,
          "resumed adopt resurrects neither marker");

    // The contender is still alive waiting on hold_pipe. A fresh discharge
    // transaction must succeed, proving the contender closed the temporary
    // .discharge.lock descriptor before process exit.
    int32_t fresh_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &fresh_provisional) == 0,
          "resumed adopt contender released .discharge.lock before exit");
    CHECK(fresh_provisional == 1,
          "fresh discharge marker provisional after retired adopt");
    CHECK(clot_pro_recovery_end_tx(1, 1) == 0,
          "cleanup clears fresh provisional markers after adopt retire test");
    (void)close(hold[1]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "paused adopt contender exited cleanly");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after adopt retire cleanup");
}

static void test_two_crash_recovery_contenders_exclusive_adopt(const char *root) {
    // Finding #2: a crashed discharge owner leaves recovery.discharge.pending.
    // Two simultaneous contenders both call adopt: strictly one wins with
    // ABANDONED (retaining .discharge.lock) and the other sees LIVE_FOREIGN.
    // The winner releases and clears; the loser recreates neither marker.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "adoptcrash"), "join adoptcrash");
    clot_pro_storage_set_test_dir(app);
    int a_ready[2];
    CHECK(pipe(a_ready) == 0, "create crash owner ready pipe");
    pid_t a_pid = fork();
    CHECK(a_pid >= 0, "fork crashing discharge owner for adopt test");
    if (a_pid == 0) {
        (void)close(a_ready[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_NEW, &child_provisional);
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : begin_rc;
        int32_t outcome_a[2] = { begin_rc, end_rc };
        ssize_t wrote = write(a_ready[1], outcome_a, sizeof(outcome_a));
        (void)wrote;
        (void)close(a_ready[1]);
        _exit(0);
    }
    (void)close(a_ready[1]);
    int32_t outcome_a[2] = { -999, -999 };
    ssize_t got_a = read(a_ready[0], outcome_a, sizeof(outcome_a));
    (void)got_a;
    (void)close(a_ready[0]);
    int status = 0;
    CHECK(waitpid(a_pid, &status, 0) == a_pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "crashing discharge owner exited");
    CHECK(outcome_a[0] == 0 && outcome_a[1] == 0,
          "crashing owner left active discharge obligation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "crash leaves only discharge obligation marker");

    int cleanup_go[2];
    CHECK(pipe(cleanup_go) == 0, "create adopt winner cleanup pipe");
    int go_pipes[2][2];
    int result_pipes[2][2];
    pid_t pids[2] = { -1, -1 };
    for (int i = 0; i < 2; i++) {
        CHECK(pipe(go_pipes[i]) == 0, "create adopt contender go pipe");
        CHECK(pipe(result_pipes[i]) == 0, "create adopt contender result pipe");
        pid_t pid = fork();
        CHECK(pid >= 0, "fork simultaneous adopt contender");
        pids[i] = pid;
        if (pid == 0) {
            (void)close(cleanup_go[1]);
            (void)close(go_pipes[i][1]);
            (void)close(result_pipes[i][0]);
            clot_pro_storage_set_test_dir(app);
            char token = 0;
            ssize_t got_go = read(go_pipes[i][0], &token, 1u);
            (void)got_go;
            (void)close(go_pipes[i][0]);
            int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
            ssize_t wrote_rc = write(result_pipes[i][1], &adopt_rc, sizeof(adopt_rc));
            (void)wrote_rc;
            int32_t after[5] = { 0, 0, 0, 0, 0 };
            if (adopt_rc == CLOT_PRO_DISCHARGE_ABANDONED) {
                char cleanup_token = 0;
                ssize_t got_cleanup = read(cleanup_go[0], &cleanup_token, 1u);
                (void)got_cleanup;
                int32_t release_provisional = -1;
                int32_t clear_recovery = clot_pro_recovery_clear();
                int32_t begin_release = clot_pro_recovery_begin_tx(
                    CLOT_PRO_TX_DISCHARGE_RELEASE, &release_provisional);
                int32_t clear_discharge = begin_release == 0
                    ? clot_pro_recovery_discharge_clear() : -999;
                int32_t end_release = begin_release == 0
                    ? clot_pro_recovery_end_tx(1, 0) : -999;
                after[0] = clear_recovery;
                after[1] = begin_release;
                after[2] = release_provisional;
                after[3] = clear_discharge;
                after[4] = end_release;
            }
            ssize_t wrote_after = write(result_pipes[i][1], after, sizeof(after));
            (void)wrote_after;
            (void)close(cleanup_go[0]);
            (void)close(result_pipes[i][1]);
            _exit(0);
        }
        (void)close(go_pipes[i][0]);
        (void)close(result_pipes[i][1]);
    }
    (void)close(cleanup_go[0]);

    char go_token = 1;
    for (int i = 0; i < 2; i++) {
        ssize_t sent = write(go_pipes[i][1], &go_token, 1u);
        (void)sent;
        (void)close(go_pipes[i][1]);
    }
    int32_t adopt_results[2] = { -1, -1 };
    for (int i = 0; i < 2; i++) {
        ssize_t got = read(result_pipes[i][0], &adopt_results[i], sizeof(int32_t));
        (void)got;
    }
    CHECK((adopt_results[0] == CLOT_PRO_DISCHARGE_ABANDONED &&
           adopt_results[1] == CLOT_PRO_DISCHARGE_LIVE_FOREIGN) ||
          (adopt_results[1] == CLOT_PRO_DISCHARGE_ABANDONED &&
           adopt_results[0] == CLOT_PRO_DISCHARGE_LIVE_FOREIGN),
          "strictly one crash contender adopts and the other sees LIVE_FOREIGN");

    char cleanup_token = 1;
    ssize_t sent_cleanup = write(cleanup_go[1], &cleanup_token, 1u);
    (void)sent_cleanup;
    (void)close(cleanup_go[1]);
    int32_t after[2][5] = { { 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0 } };
    for (int i = 0; i < 2; i++) {
        ssize_t got_after = read(result_pipes[i][0], after[i], sizeof(after[i]));
        (void)got_after;
        (void)close(result_pipes[i][0]);
    }
    for (int i = 0; i < 2; i++) {
        int child_status = 0;
        CHECK(waitpid(pids[i], &child_status, 0) == pids[i] &&
              WIFEXITED(child_status) && WEXITSTATUS(child_status) == 0,
              "simultaneous adopt contender exited cleanly");
    }
    int winner = adopt_results[0] == CLOT_PRO_DISCHARGE_ABANDONED ? 0 : 1;
    int loser = 1 - winner;
    CHECK(after[winner][0] == 0 && after[winner][1] == 0 &&
          after[winner][2] == 0 && after[winner][3] == 0 &&
          after[winner][4] == 0,
          "adopted winner clears recovery and runs verified discharge release");
    CHECK(after[loser][0] == 0 && after[loser][1] == 0 &&
          after[loser][2] == 0 && after[loser][3] == 0 &&
          after[loser][4] == 0,
          "LIVE_FOREIGN loser performs no marker mutation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "loser never recreates either marker after winner release");
}

static void test_running_contender_adopts_after_owner_crash(const char *root) {
    // Finding #3: already-running Process B starts while Process A holds live
    // .discharge.lock and sees LIVE_FOREIGN. Process A crashes without
    // releasing; B's acknowledgment path clears recovery.pending and adopts
    // the abandoned discharge lock, then completes verified release.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "adoptrunning"),
          "join adoptrunning");
    clot_pro_storage_set_test_dir(app);
    int a_ready[2];
    int a_crash[2];
    CHECK(pipe(a_ready) == 0, "create live owner ready pipe");
    CHECK(pipe(a_crash) == 0, "create live owner crash pipe");
    pid_t a_pid = fork();
    CHECK(a_pid >= 0, "fork live discharge owner");
    if (a_pid == 0) {
        (void)close(a_ready[0]);
        (void)close(a_crash[1]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_NEW, &child_provisional);
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : begin_rc;
        int32_t outcome_a[2] = { begin_rc, end_rc };
        ssize_t wrote = write(a_ready[1], outcome_a, sizeof(outcome_a));
        (void)wrote;
        (void)close(a_ready[1]);
        char token = 0;
        while (read(a_crash[0], &token, 1u) < 0 && errno == EINTR) {}
        (void)close(a_crash[0]);
        _exit(0);
    }
    (void)close(a_ready[1]);
    (void)close(a_crash[0]);
    int32_t outcome_a[2] = { -999, -999 };
    ssize_t got_a = read(a_ready[0], outcome_a, sizeof(outcome_a));
    (void)got_a;
    (void)close(a_ready[0]);
    CHECK(outcome_a[0] == 0 && outcome_a[1] == 0,
          "live discharge owner holds obligation and .discharge.lock");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "live discharge owner leaves obligation marker");

    int b_go1[2];
    int b_res1[2];
    int b_go2[2];
    int b_res2[2];
    CHECK(pipe(b_go1) == 0, "create contender first go pipe");
    CHECK(pipe(b_res1) == 0, "create contender first result pipe");
    CHECK(pipe(b_go2) == 0, "create contender second go pipe");
    CHECK(pipe(b_res2) == 0, "create contender second result pipe");
    pid_t b_pid = fork();
    CHECK(b_pid >= 0, "fork running discharge contender");
    if (b_pid == 0) {
        (void)close(b_go1[1]);
        (void)close(b_res1[0]);
        (void)close(b_go2[1]);
        (void)close(b_res2[0]);
        clot_pro_storage_set_test_dir(app);
        char token = 0;
        ssize_t got_go1 = read(b_go1[0], &token, 1u);
        (void)got_go1;
        (void)close(b_go1[0]);
        int32_t first_adopt = clot_pro_recovery_discharge_adopt();
        ssize_t wrote_first = write(b_res1[1], &first_adopt, sizeof(first_adopt));
        (void)wrote_first;
        (void)close(b_res1[1]);
        token = 0;
        ssize_t got_go2 = read(b_go2[0], &token, 1u);
        (void)got_go2;
        (void)close(b_go2[0]);
        int32_t clear_recovery = clot_pro_recovery_clear();
        int32_t adopted = clot_pro_recovery_discharge_adopt();
        int32_t release_provisional = -1;
        int32_t begin_release = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_RELEASE, &release_provisional);
        int32_t clear_discharge = begin_release == 0
            ? clot_pro_recovery_discharge_clear() : -999;
        int32_t end_release = begin_release == 0
            ? clot_pro_recovery_end_tx(1, 0) : -999;
        int32_t after[6] = {
            clear_recovery,
            adopted,
            begin_release,
            release_provisional,
            clear_discharge,
            end_release,
        };
        ssize_t wrote_after = write(b_res2[1], after, sizeof(after));
        (void)wrote_after;
        (void)close(b_res2[1]);
        _exit(0);
    }
    (void)close(b_go1[0]);
    (void)close(b_res1[1]);
    (void)close(b_go2[0]);
    (void)close(b_res2[1]);

    char go_token = 1;
    ssize_t sent_go1 = write(b_go1[1], &go_token, 1u);
    (void)sent_go1;
    (void)close(b_go1[1]);
    int32_t first_adopt = -1;
    ssize_t got_first = read(b_res1[0], &first_adopt, sizeof(first_adopt));
    (void)got_first;
    (void)close(b_res1[0]);
    CHECK(first_adopt == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "running contender sees LIVE_FOREIGN while owner is alive");

    char crash_token = 1;
    ssize_t sent_crash = write(a_crash[1], &crash_token, 1u);
    (void)sent_crash;
    (void)close(a_crash[1]);
    int status = 0;
    CHECK(waitpid(a_pid, &status, 0) == a_pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "live owner crashed and exited");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "owner crash leaves discharge obligation without live lock");

    ssize_t sent_go2 = write(b_go2[1], &go_token, 1u);
    (void)sent_go2;
    (void)close(b_go2[1]);
    int32_t after[6] = { -1, -1, -1, -1, -1, -1 };
    ssize_t got_after = read(b_res2[0], after, sizeof(after));
    (void)got_after;
    (void)close(b_res2[0]);
    status = 0;
    CHECK(waitpid(b_pid, &status, 0) == b_pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "running contender exited cleanly");
    CHECK(after[0] == 0, "acknowledgment clears recovery.pending");
    CHECK(after[1] == CLOT_PRO_DISCHARGE_ABANDONED,
          "running contender adopts abandoned discharge obligation");
    CHECK(after[2] == 0 && after[3] == 0,
          "adopted contender begins verified release transaction");
    CHECK(after[4] == 0 && after[5] == 0,
          "adopted contender clears discharge obligation and transient marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after running contender crash recovery");
}

static void test_damaged_discharge_lock_adopt_fails_closed(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "damagedlock"), "join damagedlock");
    clot_pro_storage_set_test_dir(app);
    char lockpath[PATH_MAX];
    CHECK(join_path(lockpath, sizeof(lockpath), app, ".discharge.lock"),
          "join damaged discharge lock");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.discharge.pending"),
          "join damaged discharge marker");
    const uint8_t byte = 1;

    // Create the app directory and prove absent-marker behavior first.
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "damaged lock test creates app dir and discharge marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "damaged lock test clears discharge marker");
    CHECK(write_bytes(lockpath, &byte, 0u, 0644),
          "write damaged permissive .discharge.lock");
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_NONE,
          "absent marker with damaged lock returns NONE without touching lock");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "absent marker stays absent after damaged lock adopt");
    CHECK(clot_pro_recovery_discharge_state() == CLOT_PRO_DISCHARGE_NONE,
          "absent marker state with damaged lock returns NONE");

    // Marker present + damaged .discharge.lock: adoption must fail closed with
    // distinct ERROR (-1), release any descriptor, and never claim ownership.
    // The damaged lock also refuses discharge_mark, so plant the valid marker
    // directly to isolate the adoption/state classification.
    CHECK(write_bytes(marker, &byte, 0u, 0600),
          "plant valid discharge marker alongside damaged lock");
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_ERROR,
          "damaged .discharge.lock with marker returns ERROR (-1)");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "damaged lock adopt leaves discharge marker present");
    CHECK(clot_pro_recovery_discharge_state() == CLOT_PRO_DISCHARGE_ERROR,
          "damaged .discharge.lock state returns ERROR (-1)");

    // Repairing the lock restores normal classification: a separate process
    // can adopt ABANDONED, proving the failed call retained no lock fd.
    CHECK(write_bytes(lockpath, &byte, 0u, 0600),
          "repair .discharge.lock to private 0600");
    int result[2];
    CHECK(pipe(result) == 0, "create damaged lock repair result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork damaged lock repair contender");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_adopt = clot_pro_recovery_discharge_adopt();
        int32_t child_outcome[2] = {
            child_adopt,
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote = write(result[1], child_outcome, sizeof(child_outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t repaired[2] = { -999, -999 };
    ssize_t got = read(result[0], repaired, sizeof(repaired));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "repaired lock contender exited cleanly");
    CHECK(repaired[0] == CLOT_PRO_DISCHARGE_ABANDONED,
          "repaired .discharge.lock allows normal ABANDONED adopt");
    CHECK(repaired[1] == 1, "repaired adopt preserves discharge marker");

    CHECK(clot_pro_recovery_discharge_state() == CLOT_PRO_DISCHARGE_ABANDONED,
          "repaired lock classifies marker ABANDONED");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "repaired storage clears discharge marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "discharge marker absent after repaired clear");

    // Damaged lock again with no marker: normal adopt returns NONE (0) and
    // manufactures no obligation.
    CHECK(write_bytes(lockpath, &byte, 0u, 0644),
          "write damaged .discharge.lock for absent case");
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_NONE,
          "damaged lock with no marker still returns NONE");
    struct stat st;
    CHECK(stat(marker, &st) != 0 && errno == ENOENT,
          "damaged lock adopt manufactures no discharge marker");

    // A damaged .storage.lock also returns ERROR (-1) and releases the
    // temporarily acquired .discharge.lock descriptor.
    char storage_app[PATH_MAX];
    CHECK(join_path(storage_app, sizeof(storage_app), root, "damagedstorage"),
          "join damagedstorage");
    clot_pro_storage_set_test_dir(storage_app);
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "damaged storage test creates discharge marker");
    char storage_lock[PATH_MAX];
    CHECK(join_path(storage_lock, sizeof(storage_lock), storage_app, ".storage.lock"),
          "join damaged storage lock");
    CHECK(write_bytes(storage_lock, &byte, 0u, 0644),
          "write damaged permissive .storage.lock");
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_ERROR,
          "damaged .storage.lock returns ERROR (-1)");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "damaged storage lock leaves discharge marker present");
    CHECK(write_bytes(storage_lock, &byte, 0u, 0600),
          "repair .storage.lock to private 0600");
    CHECK(pipe(result) == 0, "create damaged storage repair result pipe");
    pid = fork();
    CHECK(pid >= 0, "fork damaged storage repair contender");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(storage_app);
        int32_t child_adopt = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result[1], &child_adopt, sizeof(child_adopt));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t storage_repaired = -999;
    ssize_t got_storage = read(result[0], &storage_repaired,
                               sizeof(storage_repaired));
    (void)got_storage;
    (void)close(result[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "damaged storage repair contender exited cleanly");
    CHECK(storage_repaired == CLOT_PRO_DISCHARGE_ABANDONED,
          "damaged storage lock failure released temporary .discharge.lock");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup clears discharge marker after storage repair");

    // A damaged .control.lock makes recovery_state fail closed with ERROR (-1).
    char control_app[PATH_MAX];
    CHECK(join_path(control_app, sizeof(control_app), root, "damagedcontrol"),
          "join damagedcontrol");
    clot_pro_storage_set_test_dir(control_app);
    CHECK(clot_pro_recovery_mark() == 0,
          "damaged control test creates recovery marker");
    char control_lock[PATH_MAX];
    CHECK(join_path(control_lock, sizeof(control_lock), control_app, ".control.lock"),
          "join damaged control lock");
    CHECK(write_bytes(control_lock, &byte, 0u, 0644),
          "write damaged permissive .control.lock");
    CHECK(clot_pro_recovery_state() == CLOT_PRO_RECOVERY_ERROR,
          "damaged .control.lock makes recovery_state return ERROR (-1)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "damaged control lock leaves recovery marker present");
    CHECK(write_bytes(control_lock, &byte, 0u, 0600),
          "repair .control.lock to private 0600");
    CHECK(clot_pro_recovery_state() == 1,
          "repaired .control.lock classifies recovery marker present");
    CHECK(clot_pro_recovery_clear() == 0,
          "cleanup clears recovery marker after control repair");
}

static void test_startup_probes_avoid_blocking_live_discharge_release(const char *root) {
    // Finding #2: Process A holds .discharge.lock with no recovery.pending.
    // Process B runs startup (adopt + recovery_state) while paused before
    // .discharge.lock; A's urgent release must complete with 0, never -30.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "startupprobe"), "join startupprobe");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "live owner begins active discharge");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner leaves discharge obligation without recovery.pending");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "live owner holds .discharge.lock with only discharge marker");

    int ready[2];
    int go[2];
    int result[2];
    CHECK(pipe(ready) == 0, "create startup probe ready pipe");
    CHECK(pipe(go) == 0, "create startup probe go pipe");
    CHECK(pipe(result) == 0, "create startup probe result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork startup probe contender");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        g_pause_hook_ready_fd = ready[1];
        g_pause_hook_go_fd = go[0];
        clot_pro_storage_set_test_lock_hook(pause_discharge_lock_hook);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        int32_t recovery_rc = clot_pro_recovery_state();
        int32_t outcome[2] = { adopt_rc, recovery_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(ready[1]);
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(result[1]);

    char token = 0;
    ssize_t got_ready = read(ready[0], &token, 1u);
    (void)got_ready;
    (void)close(ready[0]);
    CHECK(got_ready == 1 && token == 'H',
          "startup contender paused before .discharge.lock probe");

    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "live owner urgent release begin_tx succeeds while startup probe paused");
    CHECK(release_provisional == 0,
          "live owner release preserves discharge marker as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "live owner clears discharge obligation while startup probe paused");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner ends release while startup probe paused");

    char resume = 1;
    ssize_t sent = write(go[1], &resume, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "startup probe contender exited cleanly");
    CHECK(outcome[0] == CLOT_PRO_DISCHARGE_NONE,
          "resumed startup adopt rechecks under lock and returns NONE");
    CHECK(outcome[1] == 0,
          "startup recovery_state returns absent after live owner release");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after startup release race");

    // Lock-free absence: with no markers, probes must not attempt to acquire
    // a held .control.lock or .discharge.lock.
    char probe_app[PATH_MAX];
    CHECK(join_path(probe_app, sizeof(probe_app), root, "probeabsent"),
          "join probeabsent");
    clot_pro_storage_set_test_dir(probe_app);
    CHECK(clot_pro_recovery_mark() == 0, "probeabsent creates app directory");
    CHECK(clot_pro_recovery_clear() == 0, "probeabsent clears recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "probeabsent has no durable markers");

    char controlpath[PATH_MAX];
    CHECK(join_path(controlpath, sizeof(controlpath), probe_app, ".control.lock"),
          "join probeabsent control lock");
    const uint8_t byte = 1;
    CHECK(write_bytes(controlpath, &byte, 0u, 0600),
          "create valid .control.lock for held-lock probe");
    int control_fd = open(controlpath, O_RDWR | O_CLOEXEC);
    CHECK(control_fd >= 0, "open held .control.lock");
    CHECK(control_fd >= 0 && flock(control_fd, LOCK_EX | LOCK_NB) == 0,
          "hold .control.lock exclusively");
    CHECK(clot_pro_recovery_state() == 0,
          "recovery_state returns absent without touching held .control.lock");
    if (control_fd >= 0) {
        (void)flock(control_fd, LOCK_UN);
        (void)close(control_fd);
    }

    char lockpath[PATH_MAX];
    CHECK(join_path(lockpath, sizeof(lockpath), probe_app, ".discharge.lock"),
          "join probeabsent discharge lock");
    CHECK(write_bytes(lockpath, &byte, 0u, 0600),
          "create valid .discharge.lock for held-lock probe");
    int discharge_fd = open(lockpath, O_RDWR | O_CLOEXEC);
    CHECK(discharge_fd >= 0, "open held .discharge.lock");
    CHECK(discharge_fd >= 0 && flock(discharge_fd, LOCK_EX | LOCK_NB) == 0,
          "hold .discharge.lock exclusively");
    CHECK(clot_pro_recovery_discharge_state() == CLOT_PRO_DISCHARGE_NONE,
          "discharge_state returns NONE without touching held .discharge.lock");
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_NONE,
          "discharge_adopt returns NONE without touching held .discharge.lock");
    if (discharge_fd >= 0) {
        (void)flock(discharge_fd, LOCK_UN);
        (void)close(discharge_fd);
    }
}

static void test_storage_lock_hardening(const char *root) {
    // Hard-linked .storage.lock to a permissive file is rejected untouched.
    char hard_app[PATH_MAX];
    CHECK(join_path(hard_app, sizeof(hard_app), root, "lockhard"), "join lockhard");
    CHECK(mkdir(hard_app, 0700) == 0, "create lockhard dir");
    char hard_target[PATH_MAX];
    char hard_lock[PATH_MAX];
    CHECK(join_path(hard_target, sizeof(hard_target), hard_app, "target"),
          "join lockhard target");
    CHECK(join_path(hard_lock, sizeof(hard_lock), hard_app, ".storage.lock"),
          "join lockhard lock");
    const uint8_t target_data[] = "target-contents";
    CHECK(write_bytes(hard_target, target_data, sizeof(target_data) - 1u, 0644),
          "write permissive lock target");
    CHECK(link(hard_target, hard_lock) == 0, "hard-link storage lock to target");
    struct stat st;
    CHECK(lstat(hard_target, &st) == 0 && (st.st_mode & 0777) == 0644 &&
          st.st_nlink == 2, "hard-linked target starts permissive");
    clot_pro_storage_set_test_dir(hard_app);
    CHECK(clot_pro_recovery_mark() < 0, "hard-linked lock is rejected");
    CHECK(lstat(hard_target, &st) == 0 && (st.st_mode & 0777) == 0644 &&
          st.st_nlink == 2, "rejected hard-link leaves target mode untouched");
    uint8_t target_after[64];
    CHECK(read_whole(hard_target, target_after, sizeof(target_after)) ==
          (int64_t)(sizeof(target_data) - 1u) &&
          memcmp(target_after, target_data, sizeof(target_data) - 1u) == 0,
          "rejected hard-link target bytes untouched");

    // Existing wrong-mode lock is rejected without chmod'ing it.
    char mode_app[PATH_MAX];
    CHECK(join_path(mode_app, sizeof(mode_app), root, "lockmode"), "join lockmode");
    CHECK(mkdir(mode_app, 0700) == 0, "create lockmode dir");
    char mode_lock[PATH_MAX];
    CHECK(join_path(mode_lock, sizeof(mode_lock), mode_app, ".storage.lock"),
          "join lockmode lock");
    const uint8_t zero = 0;
    CHECK(write_bytes(mode_lock, &zero, 0u, 0644), "write 0644 storage lock");
    clot_pro_storage_set_test_dir(mode_app);
    CHECK(clot_pro_recovery_mark() < 0, "wrong-mode lock is rejected");
    CHECK(lstat(mode_lock, &st) == 0 && (st.st_mode & 0777) == 0644,
          "rejected wrong-mode lock remains 0644");

    // Replacing the named lock entry while another process holds the opened
    // inode forces the post-flock identity check to retry against the new inode.
    // A test-only hook fires deterministically right before flock (no sleeps).
    char race_app[PATH_MAX];
    CHECK(join_path(race_app, sizeof(race_app), root, "lockrace"), "join lockrace");
    CHECK(mkdir(race_app, 0700) == 0, "create lockrace dir");
    clot_pro_storage_set_test_dir(race_app);
    char race_lock[PATH_MAX];
    char race_new[PATH_MAX];
    char race_marker[PATH_MAX];
    CHECK(join_path(race_lock, sizeof(race_lock), race_app, ".storage.lock"),
          "join lockrace lock");
    CHECK(join_path(race_new, sizeof(race_new), race_app, "replacement.lock"),
          "join lockrace replacement");
    CHECK(join_path(race_marker, sizeof(race_marker), race_app, "recovery.pending"),
          "join lockrace marker");
    int old_fd = open(race_lock, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    CHECK(old_fd >= 0, "create original lock file");
    if (old_fd < 0) return;
    CHECK(fchmod(old_fd, 0600) == 0, "original lock mode 0600");
    CHECK(flock(old_fd, LOCK_EX) == 0, "hold original lock file flock");
    int hook_pipe[2];
    int result_pipe[2];
    CHECK(pipe(hook_pipe) == 0, "create lock hook pipe");
    CHECK(pipe(result_pipe) == 0, "create lock result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork lock replacement contender");
    if (pid == 0) {
        (void)close(old_fd);
        (void)close(hook_pipe[0]);
        (void)close(result_pipe[0]);
        g_test_lock_hook_fd = hook_pipe[1];
        clot_pro_storage_set_test_lock_hook(test_lock_hook);
        int32_t mark_rc = clot_pro_recovery_mark();
        ssize_t wrote = write(result_pipe[1], &mark_rc, sizeof(mark_rc));
        (void)wrote;
        (void)close(hook_pipe[1]);
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(hook_pipe[1]);
    (void)close(result_pipe[1]);
    char token = 0;
    ssize_t got_token = read(hook_pipe[0], &token, 1u);
    CHECK(got_token == 1 && token == 'H',
          "child reached pre-flock hook after opening original lock inode");

    int new_fd = open(race_new, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    CHECK(new_fd >= 0, "create replacement lock file");
    if (new_fd >= 0) {
        CHECK(fchmod(new_fd, 0600) == 0, "replacement lock mode 0600");
        CHECK(flock(new_fd, LOCK_EX) == 0, "hold replacement lock flock");
        CHECK(rename(race_new, race_lock) == 0,
              "atomically replace named storage lock inode");
    }
    CHECK(flock(old_fd, LOCK_UN) == 0, "release original lock flock");
    CHECK(close(old_fd) == 0, "close original lock fd");

    char retry_token = 0;
    ssize_t got_retry = read(hook_pipe[0], &retry_token, 1u);
    CHECK(got_retry == 1 && retry_token == 'H',
          "child retried after post-flock inode mismatch");
    struct stat marker_st;
    CHECK(lstat(race_marker, &marker_st) != 0 && errno == ENOENT,
          "marker absent while child blocks on replacement lock");
    if (new_fd >= 0) {
        CHECK(flock(new_fd, LOCK_UN) == 0, "release replacement lock flock");
        CHECK(close(new_fd) == 0, "close replacement lock fd");
    }
    (void)close(hook_pipe[0]);

    int32_t child_mark = -999;
    ssize_t got_mark = read(result_pipe[0], &child_mark, sizeof(child_mark));
    (void)got_mark;
    (void)close(result_pipe[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "lock replacement contender exited cleanly");
    CHECK(child_mark == 0,
          "post-flock identity mismatch retries and locks replacement inode");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "transaction marker created after lock replacement retry");
    CHECK(clot_pro_recovery_state() == 1,
          "parent observes marker created by lock race contender");
    CHECK(clot_pro_recovery_clear() == 0, "cleanup marker after lock race");
}

static void test_history_existing_concurrent_race(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "histrace"), "join histrace");
    clot_pro_storage_set_test_dir(app);
    const char *path = clot_pro_storage_history_path();
    uint8_t buf[128];
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) ==
          CLOT_PRO_STORAGE_READ_MISSING, "histrace initial missing");
    const uint8_t initial[] = "existing-baseline";
    CHECK(clot_pro_history_save_checked(path, initial, sizeof(initial) - 1u) == 0,
          "histrace seed save");
    int64_t baseline_len = (int64_t)(sizeof(initial) - 1u);
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == baseline_len,
          "histrace seed read establishes shared baseline");

    int ready[2];
    int go[2];
    int result[2];
    CHECK(pipe(ready) == 0, "create histrace ready pipe");
    CHECK(pipe(go) == 0, "create histrace go pipe");
    CHECK(pipe(result) == 0, "create histrace result pipe");
    const uint8_t parent_payload[] = "parent-existing-winner";
    const uint8_t child_payload[] = "child-existing-winner!";
    const size_t parent_len = sizeof(parent_payload) - 1u;
    const size_t child_len = sizeof(child_payload) - 1u;
    pid_t pid = fork();
    CHECK(pid >= 0, "fork existing history contender");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(result[0]);
        uint8_t child_buf[128];
        int64_t child_read = clot_pro_history_read_detailed(path, child_buf,
                                                            sizeof(child_buf));
        ssize_t ready_wrote = write(ready[1], &child_read, sizeof(child_read));
        (void)ready_wrote;
        (void)close(ready[1]);
        char token = 0;
        ssize_t got_token = read(go[0], &token, 1u);
        (void)got_token;
        int64_t child_rc = clot_pro_history_save_checked(path, child_payload,
                                                         child_len);
        int64_t outcome[2] = { child_read, child_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(result[1]);
    int64_t child_baseline = -999;
    ssize_t ready_read = read(ready[0], &child_baseline, sizeof(child_baseline));
    (void)ready_read;
    (void)close(ready[0]);
    CHECK(child_baseline == baseline_len,
          "child establishes shared pre-race baseline before go signal");
    char token = 1;
    ssize_t sent = write(go[1], &token, 1u);
    (void)sent;
    int64_t parent_rc = clot_pro_history_save_checked(path, parent_payload,
                                                       parent_len);
    (void)close(go[1]);
    int64_t outcome[2] = { -1, -999 };
    ssize_t received = read(result[0], outcome, sizeof(outcome));
    (void)received;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "existing history contender exited cleanly");
    CHECK(outcome[0] == baseline_len,
          "both processes read the same existing history baseline");
    CHECK((parent_rc == 0 && outcome[1] == CLOT_PRO_STORAGE_ERR_CONFLICT) ||
          (parent_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && outcome[1] == 0),
          "existing-file race has exactly one winner and one conflict");
    uint8_t after[128];
    int64_t got_len = read_whole(path, after, sizeof(after));
    if (parent_rc == 0) {
        CHECK(got_len == (int64_t)parent_len &&
              memcmp(after, parent_payload, parent_len) == 0,
              "existing-file race preserves parent winner bytes");
    } else {
        CHECK(got_len == (int64_t)child_len &&
              memcmp(after, child_payload, child_len) == 0,
              "existing-file race preserves child winner bytes");
    }
}

static void test_concurrent_writers_serialized(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "concurrent"), "join concurrent");
    clot_pro_storage_set_test_dir(app);
    const char *path = clot_pro_storage_history_path();
    uint8_t buf[64];
    CHECK(clot_pro_history_read_detailed(path, buf, sizeof(buf)) == CLOT_PRO_STORAGE_READ_MISSING,
          "concurrent initial missing baseline");

    int go[2];
    int result[2];
    CHECK(pipe(go) == 0, "create go pipe");
    CHECK(pipe(result) == 0, "create result pipe");
    const uint8_t parent_payload[] = "parent-writer-data";
    const uint8_t child_payload[] = "child-writer-data!";
    const size_t parent_len = sizeof(parent_payload) - 1u;
    const size_t child_len = sizeof(child_payload) - 1u;
    pid_t pid = fork();
    CHECK(pid >= 0, "fork concurrent writer");
    if (pid == 0) {
        (void)close(go[1]);
        (void)close(result[0]);
        char token = 0;
        ssize_t got = read(go[0], &token, 1u);
        (void)got;
        int64_t child_rc = clot_pro_history_save_checked(path, child_payload, child_len);
        ssize_t wrote = write(result[1], &child_rc, sizeof(child_rc));
        (void)wrote;
        (void)close(go[0]);
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(go[0]);
    (void)close(result[1]);
    char token = 1;
    ssize_t sent = write(go[1], &token, 1u);
    (void)sent;
    int64_t parent_rc = clot_pro_history_save_checked(path, parent_payload, parent_len);
    (void)close(go[1]);
    int64_t child_rc = -999;
    ssize_t received = read(result[0], &child_rc, sizeof(child_rc));
    (void)received;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0,
          "concurrent child exited cleanly");
    if (!((parent_rc == 0 && child_rc == CLOT_PRO_STORAGE_ERR_CONFLICT) ||
          (parent_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && child_rc == 0))) {
        fprintf(stderr, "concurrent-writer detail: parent_rc=%lld child_rc=%lld\n",
                (long long)parent_rc, (long long)child_rc);
    }
    CHECK((parent_rc == 0 && child_rc == CLOT_PRO_STORAGE_ERR_CONFLICT) ||
          (parent_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && child_rc == 0),
          "exactly one cooperating writer wins and the other conflicts");
    uint8_t after[64];
    int64_t got_len = read_whole(path, after, sizeof(after));
    if (parent_rc == 0) {
        CHECK(got_len == (int64_t)parent_len &&
              memcmp(after, parent_payload, parent_len) == 0,
              "parent winner data preserved without clobber");
    } else {
        CHECK(got_len == (int64_t)child_len &&
              memcmp(after, child_payload, child_len) == 0,
              "child winner data preserved without clobber");
    }
}

static uint32_t test_crc32_update(uint32_t crc, const uint8_t *bytes, size_t len) {
    uint32_t state = crc;
    for (size_t i = 0; i < len; i++) {
        state ^= (uint32_t)bytes[i];
        for (int bit = 0; bit < 8; bit++) {
            uint32_t mask = (state & 1u) != 0u ? 0xEDB88320u : 0u;
            state = (state >> 1u) ^ mask;
        }
    }
    return state;
}

static void test_fix_history_crc(uint8_t *bytes, size_t len) {
    if (len < 24u) return;
    uint32_t state = test_crc32_update(0xFFFFFFFFu, bytes, 20u);
    if (len > 24u) state = test_crc32_update(state, bytes + 24u, len - 24u);
    uint32_t crc = state ^ 0xFFFFFFFFu;
    bytes[20] = (uint8_t)(crc & 0xFFu);
    bytes[21] = (uint8_t)((crc >> 8u) & 0xFFu);
    bytes[22] = (uint8_t)((crc >> 16u) & 0xFFu);
    bytes[23] = (uint8_t)((crc >> 24u) & 0xFFu);
}

static void test_damaged_history_preserved(const char *root) {
    // Corrupted CRC, unsupported version (with a valid CRC) and truncated
    // payloads must be preserved byte-for-byte across load attempts until an
    // explicit Clear History resets the stored file. The Blood runtime layer
    // pauses saves on these decode failures (covered by pro_runtime_tests).
    const uint8_t base[24] = {
        'C', 'L', 'O', 'T', 'P', 'H', '0', '1',
        1u, 0u, 0u, 0u, 0u, 0u, 0u, 0u,
        0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u,
    };
    uint8_t fixtures[3][24];
    memset(fixtures, 0, sizeof(fixtures));
    memcpy(fixtures[0], base, 24u);
    test_fix_history_crc(fixtures[0], 24u);
    fixtures[0][23] ^= 0xFFu;  // corrupted CRC
    memcpy(fixtures[1], base, 24u);
    fixtures[1][8] = 2u;  // unsupported version with valid CRC
    test_fix_history_crc(fixtures[1], 24u);
    memcpy(fixtures[2], base, 10u);  // truncated payload
    const size_t lengths[3] = { 24u, 24u, 10u };
    const char *names[3] = { "badcrc", "badversion", "truncated" };

    for (int i = 0; i < 3; i++) {
        char app[PATH_MAX];
        CHECK(snprintf(app, sizeof(app), "%s/damaged-%s", root, names[i]) > 0,
              "build damaged fixture path");
        CHECK(mkdir(app, 0700) == 0, "create damaged fixture dir");
        char path[PATH_MAX];
        CHECK(join_path(path, sizeof(path), app, "history.bin"), "join damaged history");
        CHECK(write_bytes(path, fixtures[i], lengths[i], 0600), "write damaged fixture");
        clot_pro_storage_set_test_dir(app);
        uint8_t readbuf[64];
        int64_t loaded = clot_pro_history_read_detailed(path, readbuf, sizeof(readbuf));
        CHECK(loaded == (int64_t)lengths[i], "damaged fixture read length preserved");
        CHECK(memcmp(readbuf, fixtures[i], lengths[i]) == 0,
              "damaged fixture bytes returned untouched");
        uint8_t disk[64];
        int64_t disk_len = read_whole(path, disk, sizeof(disk));
        CHECK(disk_len == (int64_t)lengths[i] &&
              memcmp(disk, fixtures[i], lengths[i]) == 0,
              "damaged fixture preserved byte-for-byte on disk after load");
        // Repeated load/read attempts still never rewrite the file.
        CHECK(clot_pro_history_read_detailed(path, readbuf, sizeof(readbuf)) ==
              (int64_t)lengths[i], "damaged fixture reload length");
        disk_len = read_whole(path, disk, sizeof(disk));
        CHECK(disk_len == (int64_t)lengths[i] &&
              memcmp(disk, fixtures[i], lengths[i]) == 0,
              "damaged fixture unchanged after repeated load");
        // Explicit Clear History removes the protected file and permits saving.
        CHECK(clot_pro_history_clear(path) == 0, "explicit clear removes damaged fixture");
        struct stat st;
        CHECK(lstat(path, &st) != 0 && errno == ENOENT, "damaged fixture unlinked");
        const uint8_t fresh[] = "fresh-history";
        CHECK(clot_pro_history_save_checked(path, fresh, sizeof(fresh) - 1u) == 0,
              "save resumes only after explicit clear");
        CHECK(read_whole(path, disk, sizeof(disk)) == (int64_t)(sizeof(fresh) - 1u) &&
              memcmp(disk, fresh, sizeof(fresh) - 1u) == 0,
              "post-clear history contains fresh data");
    }
}

static void test_ordinary_contender_respects_live_discharge_lock(const char *root) {
    // Active discharge already running: an ordinary write contender must be
    // refused at the lock-free preliminary check without touching
    // .control.lock, and the live owner's release must still succeed.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "ordinarylive"),
          "join ordinarylive");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "live owner begins discharge for ordinary contender test");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner keeps discharge obligation and .discharge.lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "live owner holds only discharge marker");

    int result[2];
    int control[2];
    CHECK(pipe(result) == 0, "create ordinary contender result pipe");
    CHECK(pipe(control) == 0, "create ordinary contender control hook pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork ordinary contender against live discharge");
    if (pid == 0) {
        (void)close(result[0]);
        (void)close(control[0]);
        clot_pro_storage_set_test_dir(app);
        g_control_token_fd = control[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_ORDINARY, &child_provisional);
        int32_t outcome[2] = { begin_rc, child_provisional };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        (void)close(control[1]);
        _exit(0);
    }
    (void)close(result[1]);
    (void)close(control[1]);
    int32_t outcome[2] = { 0, 0 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "ordinary contender exited cleanly");
    char token = 0;
    ssize_t got_token = read(control[0], &token, 1u);
    (void)close(control[0]);
    CHECK(got_token == 0,
          "ordinary contender never reached .control.lock hook");
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "ordinary contender refused with -31");
    CHECK(outcome[1] == 0, "refused ordinary contender reports no provisional");

    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "live owner release succeeds after ordinary contender");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "live owner clears discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner ends release transaction");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after live owner release");

    // Raced past the lock-free preliminary check: the ordinary contender
    // pauses before .discharge.lock while the owner starts a full discharge.
    // After resuming it must still never acquire .control.lock.
    char race_app[PATH_MAX];
    CHECK(join_path(race_app, sizeof(race_app), root, "ordinaryraced"),
          "join ordinaryraced");
    clot_pro_storage_set_test_dir(race_app);
    int ready[2];
    int go[2];
    int race_result[2];
    int race_control[2];
    CHECK(pipe(ready) == 0, "create raced ordinary ready pipe");
    CHECK(pipe(go) == 0, "create raced ordinary go pipe");
    CHECK(pipe(race_result) == 0, "create raced ordinary result pipe");
    CHECK(pipe(race_control) == 0, "create raced ordinary control pipe");
    pid_t race_pid = fork();
    CHECK(race_pid >= 0, "fork raced ordinary contender");
    if (race_pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(race_result[0]);
        (void)close(race_control[0]);
        clot_pro_storage_set_test_dir(race_app);
        g_pause_stage = 3;
        g_pause_stage_ready_fd = ready[1];
        g_pause_stage_go_fd = go[0];
        g_control_token_fd = race_control[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t child_provisional = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_ORDINARY, &child_provisional);
        int32_t race_outcome[2] = { begin_rc, child_provisional };
        ssize_t wrote = write(race_result[1], race_outcome, sizeof(race_outcome));
        (void)wrote;
        (void)close(race_result[1]);
        (void)close(race_control[1]);
        (void)close(ready[1]);
        (void)close(go[0]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(race_result[1]);
    (void)close(race_control[1]);
    char ready_token = 0;
    ssize_t got_ready = read(ready[0], &ready_token, 1u);
    (void)close(ready[0]);
    CHECK(got_ready == 1 && ready_token == 'H',
          "ordinary contender paused right before .discharge.lock");

    int32_t owner_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &owner_provisional) == 0,
          "owner begins discharge while ordinary contender paused");
    CHECK(owner_provisional == 1, "owner discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "owner leaves discharge lock held with discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "owner holds only discharge marker during race");

    char resume = 1;
    ssize_t sent = write(go[1], &resume, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t race_outcome[2] = { 0, 0 };
    ssize_t got_race = read(race_result[0], race_outcome, sizeof(race_outcome));
    (void)got_race;
    (void)close(race_result[0]);
    status = 0;
    CHECK(waitpid(race_pid, &status, 0) == race_pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "raced ordinary contender exited cleanly");
    char race_token = 0;
    ssize_t got_race_token = read(race_control[0], &race_token, 1u);
    (void)close(race_control[0]);
    CHECK(got_race_token == 0,
          "raced ordinary contender never reached .control.lock hook");
    CHECK(race_outcome[0] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "raced ordinary contender refused with -31");
    CHECK(race_outcome[1] == 0,
          "raced ordinary contender reports no provisional");

    int32_t release_after_race = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_after_race) == 0,
          "owner release succeeds after raced ordinary contender");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "owner clears discharge marker after raced contender");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "owner ends release after raced contender");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after raced ordinary cleanup");

    // Under-lock revalidation is preserved: a discharge marker planted after
    // .control.lock acquisition but before .storage.lock still refuses the
    // ordinary transaction with -31.
    char reval_app[PATH_MAX];
    CHECK(join_path(reval_app, sizeof(reval_app), root, "ordinaryreval"),
          "join ordinaryreval");
    clot_pro_storage_set_test_dir(reval_app);
    CHECK(clot_pro_recovery_mark() == 0, "reval creates app dir and marker");
    CHECK(clot_pro_recovery_clear() == 0, "reval clears seed marker");
    char reval_marker[PATH_MAX];
    CHECK(join_path(reval_marker, sizeof(reval_marker), reval_app,
                    "recovery.discharge.pending"),
          "join reval discharge marker");
    int written = snprintf(g_plant_discharge_marker_path,
                           sizeof(g_plant_discharge_marker_path), "%s",
                           reval_marker);
    CHECK(written > 0 &&
          (size_t)written < sizeof(g_plant_discharge_marker_path),
          "store plant marker path");
    clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
    int32_t reval_provisional = -1;
    int32_t reval_rc = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_ORDINARY, &reval_provisional);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_plant_discharge_marker_path[0] = '\0';
    CHECK(reval_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "under-lock revalidation refuses planted discharge marker with -31");
    CHECK(reval_provisional == 0,
          "revalidated ordinary refusal reports no provisional");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "revalidated ordinary refusal creates no recovery marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "planted discharge marker remains visible");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup planted discharge marker");
}

static void test_acknowledgment_contender_respects_live_discharge_lock(const char *root) {
    // Live discharge with recovery.pending absent: Pro ack order adopts first
    // (LIVE_FOREIGN) and skips clear; a direct clear returns 0 via the
    // lock-free absence check without touching .control.lock.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "acklive"), "join acklive");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "live owner begins discharge for ack contender test");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner leaves discharge obligation and lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "live owner has only discharge marker before ack contender");

    int result[2];
    int control[2];
    CHECK(pipe(result) == 0, "create ack contender result pipe");
    CHECK(pipe(control) == 0, "create ack contender control pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork ack contender against live discharge");
    if (pid == 0) {
        (void)close(result[0]);
        (void)close(control[0]);
        clot_pro_storage_set_test_dir(app);
        g_control_token_fd = control[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        int32_t clear_rc = clot_pro_recovery_clear();
        int32_t outcome[2] = { adopt_rc, clear_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        (void)close(control[1]);
        _exit(0);
    }
    (void)close(result[1]);
    (void)close(control[1]);
    int32_t outcome[2] = { 0, 0 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "ack contender exited cleanly");
    char token = 0;
    ssize_t got_token = read(control[0], &token, 1u);
    (void)close(control[0]);
    CHECK(got_token == 0, "ack contender never reached .control.lock hook");
    CHECK(outcome[0] == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "ack contender adoption sees LIVE_FOREIGN");
    CHECK(outcome[1] == 0,
          "ack contender direct clear returns 0 without locks");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "ack contender leaves live markers unchanged");

    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "live owner release succeeds after ack contender");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "live owner clears discharge obligation after ack contender");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner ends release after ack contender");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after ack contender release");

    // Live discharge with a stale recovery.pending also present: a contender
    // that already observed the stale marker is refused with -30 by the live
    // .discharge.lock without touching .control.lock, and the owner can still
    // release.
    char stale_app[PATH_MAX];
    CHECK(join_path(stale_app, sizeof(stale_app), root, "ackstale"),
          "join ackstale");
    clot_pro_storage_set_test_dir(stale_app);
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "owner creates discharge obligation before stale ack race");
    CHECK(clot_pro_recovery_mark() == 0,
          "owner plants stale recovery marker before stale ack race");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "both markers present before stale ack race");

    int ready[2];
    int go[2];
    int stale_result[2];
    int stale_control[2];
    CHECK(pipe(ready) == 0, "create stale ack ready pipe");
    CHECK(pipe(go) == 0, "create stale ack go pipe");
    CHECK(pipe(stale_result) == 0, "create stale ack result pipe");
    CHECK(pipe(stale_control) == 0, "create stale ack control pipe");
    pid_t stale_pid = fork();
    CHECK(stale_pid >= 0, "fork stale ack contender");
    if (stale_pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(stale_result[0]);
        (void)close(stale_control[0]);
        clot_pro_storage_set_test_dir(stale_app);
        int32_t observed = clot_pro_recovery_state();
        ssize_t wrote_observed = write(ready[1], &observed, sizeof(observed));
        (void)wrote_observed;
        (void)close(ready[1]);
        char token = 0;
        while (read(go[0], &token, 1u) < 0 && errno == EINTR) {}
        (void)close(go[0]);
        g_control_token_fd = stale_control[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t clear_rc = clot_pro_recovery_clear();
        clot_pro_storage_set_test_lock_hook(NULL);
        ssize_t wrote = write(stale_result[1], &clear_rc, sizeof(clear_rc));
        (void)wrote;
        (void)close(stale_result[1]);
        (void)close(stale_control[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(stale_result[1]);
    (void)close(stale_control[1]);
    int32_t stale_observed = -1;
    ssize_t got_ready = read(ready[0], &stale_observed,
                             sizeof(stale_observed));
    (void)close(ready[0]);
    CHECK(got_ready == (ssize_t)sizeof(stale_observed) &&
          stale_observed == 1,
          "stale ack contender observes stale recovery marker");

    int32_t stale_adopt_rc = clot_pro_recovery_discharge_adopt();
    CHECK(stale_adopt_rc == CLOT_PRO_DISCHARGE_ABANDONED,
          "owner adopts discharge obligation holding live .discharge.lock");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "both markers present while owner holds live discharge lock");

    char resume = 1;
    ssize_t sent = write(go[1], &resume, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t stale_clear_rc = 0;
    ssize_t got_clear = read(stale_result[0], &stale_clear_rc,
                             sizeof(stale_clear_rc));
    (void)got_clear;
    (void)close(stale_result[0]);
    status = 0;
    CHECK(waitpid(stale_pid, &status, 0) == stale_pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "stale ack contender exited cleanly");
    char stale_token = 0;
    ssize_t got_stale_token = read(stale_control[0], &stale_token, 1u);
    (void)close(stale_control[0]);
    CHECK(got_stale_token == 0,
          "stale ack contender never reached .control.lock hook");
    CHECK(stale_clear_rc == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "stale ack contender refused with -30 by live discharge lock");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "stale ack contender leaves both markers intact");

    CHECK(clot_pro_recovery_clear() == 0,
          "live owner clears stale recovery marker");
    int32_t stale_release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &stale_release_provisional) == 0,
          "live owner release succeeds after stale ack contender");
    CHECK(stale_release_provisional == 0,
          "live owner release preserves discharge marker as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "live owner clears discharge marker after stale ack contender");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "live owner ends release after stale ack contender");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after stale ack cleanup");
}

static void test_stale_observer_cannot_resurrect_acknowledged_marker(const char *root) {
    // Two processes observe the same recovery.pending. Process A acknowledges
    // and starts a discharge; stale observer B cannot republish the marker
    // (even direct mark is refused with -31) and never touches .control.lock,
    // so A's verified release still succeeds.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "staleobserver"),
          "join staleobserver");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "seed recovery marker for stale observer");
    CHECK(clot_pro_recovery_state() == 1,
          "process A observes recovery marker present");

    int ready[2];
    int go[2];
    int result[2];
    int hold[2];
    CHECK(pipe(ready) == 0, "create stale observer ready pipe");
    CHECK(pipe(go) == 0, "create stale observer go pipe");
    CHECK(pipe(result) == 0, "create stale observer result pipe");
    CHECK(pipe(hold) == 0, "create stale observer hold pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork stale recovery observer");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(result[0]);
        (void)close(hold[1]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        ssize_t wrote_ready = write(ready[1], &observed, sizeof(observed));
        (void)wrote_ready;
        (void)close(ready[1]);
        char token = 0;
        ssize_t got_go = read(go[0], &token, 1u);
        (void)got_go;
        (void)close(go[0]);
        int32_t mark_rc = clot_pro_recovery_mark();
        int32_t clear_rc = clot_pro_recovery_clear();
        int32_t state_rc = clot_pro_recovery_state();
        int32_t outcome[5] = {
            mark_rc,
            clear_rc,
            state_rc,
            clot_pro_recovery_is_pending(),
            clot_pro_recovery_discharge_is_pending(),
        };
        ssize_t wrote_result = write(result[1], outcome, sizeof(outcome));
        (void)wrote_result;
        (void)close(result[1]);
        char hold_token = 0;
        while (read(hold[0], &hold_token, 1u) < 0 && errno == EINTR) {}
        (void)close(hold[0]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(result[1]);
    (void)close(hold[0]);
    int32_t observed = -1;
    ssize_t got_ready = read(ready[0], &observed, sizeof(observed));
    (void)got_ready;
    (void)close(ready[0]);
    CHECK(observed == 1, "process B also observes recovery marker present");

    CHECK(clot_pro_recovery_clear() == 0,
          "process A acknowledges recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery marker absent after process A acknowledgment");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0,
          "process A begins SMC discharge transaction");
    CHECK(provisional == 1, "process A discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A leaves active discharge obligation and lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "process A holds only discharge marker after acknowledgment");

    char token = 1;
    ssize_t sent = write(go[1], &token, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t outcome[5] = { 0, 0, 0, 0, 0 };
    ssize_t got_result = read(result[0], outcome, sizeof(outcome));
    (void)got_result;
    (void)close(result[0]);
    CHECK(outcome[0] == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "stale observer direct mark refused with -31");
    CHECK(outcome[1] == 0, "stale observer clear is a lock-free no-op");
    CHECK(outcome[2] == 0, "stale observer state sees recovery marker absent");
    CHECK(outcome[3] == 0,
          "stale observer leaves recovery.pending absent");
    CHECK(outcome[4] == 1,
          "stale observer leaves discharge obligation intact");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery marker stays absent after stale observer reconcile");

    // Process A releases while B is still alive, proving B holds no
    // .control.lock descriptor. Both markers retire cleanly.
    int32_t release_provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &release_provisional) == 0,
          "process A release begins while stale observer alive");
    CHECK(release_provisional == 0,
          "process A release preserves discharge marker as non-provisional");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "process A clears discharge obligation after stale observer");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A ends release after stale observer");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "both markers absent after verified release");

    char hold_token = 1;
    ssize_t sent_hold = write(hold[1], &hold_token, 1u);
    (void)sent_hold;
    (void)close(hold[1]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "stale recovery observer exited cleanly");
}

static void test_delayed_acknowledgment_vs_newer_uncertain_write(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "delayedack"), "join delayedack");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "seed M1 for delayed ack");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join delayed ack marker");

    int ready[2];
    int go_first[2];
    int go_second[2];
    int result[2];
    CHECK(pipe(ready) == 0, "create delayed ack ready pipe");
    CHECK(pipe(go_first) == 0, "create delayed ack first go pipe");
    CHECK(pipe(go_second) == 0, "create delayed ack second go pipe");
    CHECK(pipe(result) == 0, "create delayed ack result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork delayed ack contender");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go_first[1]);
        (void)close(go_second[1]);
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        if (observed != 1) _exit(3);
        g_pause_stage = 4;
        g_pause_stage_ready_fd = ready[1];
        g_pause_stage_go_fd = go_first[0];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t clear_rc = clot_pro_recovery_clear();
        clot_pro_storage_set_test_lock_hook(NULL);
        (void)close(ready[1]);
        ssize_t wrote = write(result[1], &clear_rc, sizeof(clear_rc));
        (void)wrote;
        char resume = 0;
        while (read(go_second[0], &resume, 1u) < 0 && errno == EINTR) {}
        (void)close(go_second[0]);
        int32_t second_rc = clot_pro_recovery_clear();
        ssize_t wrote_second = write(result[1], &second_rc, sizeof(second_rc));
        (void)wrote_second;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go_first[0]);
    (void)close(go_second[0]);
    (void)close(result[1]);

    char token = 0;
    ssize_t got_ready = read(ready[0], &token, 1u);
    (void)close(ready[0]);
    CHECK(got_ready == 1 && token == 'H',
          "process B paused at stage 4 after observing M1");

    CHECK(clot_pro_recovery_clear() == 0,
          "process A clears M1 while B paused at stage 4");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "process A begins ordinary transaction creating M2");
    CHECK(provisional == 0, "M2 ordinary transaction is not provisional");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "process A retains M2 before releasing control lock");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "M2 exists after process A retention");

    char resume = 1;
    ssize_t sent = write(go_first[1], &resume, 1u);
    (void)sent;
    (void)close(go_first[1]);
    int32_t clear_rc = 0;
    ssize_t got_first = read(result[0], &clear_rc, sizeof(clear_rc));
    (void)got_first;
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "delayed acknowledgment of M1 refused with -30 for newer M2");
    struct stat after;
    CHECK(stat(marker, &after) == 0 &&
          after.st_dev == m2.st_dev && after.st_ino == m2.st_ino,
          "M2 remains present with exact same device and inode");

    char resume_second = 1;
    ssize_t sent_second = write(go_second[1], &resume_second, 1u);
    (void)sent_second;
    (void)close(go_second[1]);
    int32_t second_rc = 0;
    ssize_t got_second = read(result[0], &second_rc, sizeof(second_rc));
    (void)got_second;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "delayed ack contender exited cleanly");
    CHECK(second_rc == 0,
          "process B clears M2 after observing its replaced identity");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M2 absent after process B deliberate second clear");
}

static void test_stale_startup_observer_vs_replaced_marker(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "stalereplaced"),
          "join stalereplaced");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0,
          "seed M1 for stale startup observer");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join stale replaced marker");

    int ready[2];
    int go_first[2];
    int go_second[2];
    int result[2];
    int control_token[2];
    CHECK(pipe(ready) == 0, "create stale replaced ready pipe");
    CHECK(pipe(go_first) == 0, "create stale replaced first go pipe");
    CHECK(pipe(go_second) == 0, "create stale replaced second go pipe");
    CHECK(pipe(result) == 0, "create stale replaced result pipe");
    CHECK(pipe(control_token) == 0, "create stale replaced control token pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork stale startup observer");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go_first[1]);
        (void)close(go_second[1]);
        (void)close(result[0]);
        (void)close(control_token[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t state_rc = clot_pro_recovery_state();
        ssize_t wrote_ready = write(ready[1], &state_rc, sizeof(state_rc));
        (void)wrote_ready;
        (void)close(ready[1]);
        char token = 0;
        while (read(go_first[0], &token, 1u) < 0 && errno == EINTR) {}
        (void)close(go_first[0]);
        g_control_token_fd = control_token[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t clear_rc = clot_pro_recovery_clear();
        clot_pro_storage_set_test_lock_hook(NULL);
        (void)close(control_token[1]);
        ssize_t wrote_result = write(result[1], &clear_rc, sizeof(clear_rc));
        (void)wrote_result;
        char resume = 0;
        while (read(go_second[0], &resume, 1u) < 0 && errno == EINTR) {}
        (void)close(go_second[0]);
        int32_t second_rc = clot_pro_recovery_clear();
        ssize_t wrote_second = write(result[1], &second_rc, sizeof(second_rc));
        (void)wrote_second;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go_first[0]);
    (void)close(go_second[0]);
    (void)close(result[1]);
    (void)close(control_token[1]);

    int32_t state_rc = -1;
    ssize_t got_ready = read(ready[0], &state_rc, sizeof(state_rc));
    (void)close(ready[0]);
    CHECK(got_ready == (ssize_t)sizeof(state_rc) && state_rc == 1,
          "process B observes recovery marker and records M1");

    CHECK(clot_pro_recovery_clear() == 0,
          "process A clears M1 before replacement");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "process A begins ordinary transaction creating M2");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "process A retains M2 replacement");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "M2 exists after process A replacement");

    char resume = 1;
    ssize_t sent = write(go_first[1], &resume, 1u);
    (void)sent;
    (void)close(go_first[1]);
    int32_t clear_rc = 0;
    ssize_t got_result = read(result[0], &clear_rc, sizeof(clear_rc));
    (void)got_result;
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "stale observer clear refused with -30 before touching locks");
    char control_seen = 0;
    ssize_t control_bytes = read(control_token[0], &control_seen, 1u);
    (void)close(control_token[0]);
    CHECK(control_bytes == 0,
          "stale observer clear never reached stage-5 control lock hook");
    struct stat after;
    CHECK(stat(marker, &after) == 0 &&
          after.st_dev == m2.st_dev && after.st_ino == m2.st_ino,
          "M2 stays intact after stale observer refusal");

    char resume_second = 1;
    ssize_t sent_second = write(go_second[1], &resume_second, 1u);
    (void)sent_second;
    (void)close(go_second[1]);
    int32_t second_rc = 0;
    ssize_t got_second = read(result[0], &second_rc, sizeof(second_rc));
    (void)got_second;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "stale startup observer exited cleanly");
    CHECK(second_rc == 0,
          "stale observer deliberate clear succeeds after observing M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery marker absent after stale observer second clear");
}

static void test_suspended_contender_cannot_clear_unobserved_newer_marker(const char *root) {
    // Process B is forked while Process A holds .control.lock with M1 and is
    // suspended by state()==2 without recording M1. Process A finishes M1,
    // creates newer M2 and retains it. Process B's first clear must refuse
    // with -30 without touching .control.lock and leave M2 intact; a second
    // deliberate clear after recording M2 succeeds.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "suspendednewer"),
          "join suspendednewer");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "process A begins first ordinary transaction M1");
    CHECK(provisional == 0, "first ordinary transaction is not provisional");

    int ready[2];
    int go_first[2];
    int go_second[2];
    int result[2];
    int control[2];
    CHECK(pipe(ready) == 0, "create suspended contender ready pipe");
    CHECK(pipe(go_first) == 0, "create suspended contender first go pipe");
    CHECK(pipe(go_second) == 0, "create suspended contender second go pipe");
    CHECK(pipe(result) == 0, "create suspended contender result pipe");
    CHECK(pipe(control) == 0, "create suspended contender control pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork suspended contender");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go_first[1]);
        (void)close(go_second[1]);
        (void)close(result[0]);
        (void)close(control[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t state_rc = clot_pro_recovery_state();
        ssize_t wrote_ready = write(ready[1], &state_rc, sizeof(state_rc));
        (void)wrote_ready;
        (void)close(ready[1]);
        char token = 0;
        while (read(go_first[0], &token, 1u) < 0 && errno == EINTR) {}
        (void)close(go_first[0]);
        g_control_token_fd = control[1];
        clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
        int32_t first_rc = clot_pro_recovery_clear();
        clot_pro_storage_set_test_lock_hook(NULL);
        (void)close(control[1]);
        ssize_t wrote_first = write(result[1], &first_rc, sizeof(first_rc));
        (void)wrote_first;
        char resume = 0;
        while (read(go_second[0], &resume, 1u) < 0 && errno == EINTR) {}
        (void)close(go_second[0]);
        int32_t second_rc = clot_pro_recovery_clear();
        ssize_t wrote_second = write(result[1], &second_rc, sizeof(second_rc));
        (void)wrote_second;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go_first[0]);
    (void)close(go_second[0]);
    (void)close(result[1]);
    (void)close(control[1]);

    int32_t state_rc = -1;
    ssize_t got_ready = read(ready[0], &state_rc, sizeof(state_rc));
    (void)close(ready[0]);
    CHECK(got_ready == (ssize_t)sizeof(state_rc) && state_rc == 2,
          "process B suspended by state()==2 without recording M1");

    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "process A completes M1 transaction cleanly");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M1 removed after process A completes");

    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "process A begins second ordinary transaction M2");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "process A retains M2 after second transaction");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join suspended newer marker");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "M2 exists after process A retention");

    char token = 1;
    ssize_t sent_first = write(go_first[1], &token, 1u);
    (void)sent_first;
    (void)close(go_first[1]);
    int32_t first_rc = 0;
    ssize_t got_first = read(result[0], &first_rc, sizeof(first_rc));
    (void)got_first;
    CHECK(first_rc == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "suspended contender first clear refused with -30 for unobserved M2");
    char control_seen = 0;
    ssize_t control_bytes = read(control[0], &control_seen, 1u);
    (void)close(control[0]);
    CHECK(control_bytes == 0,
          "suspended contender first clear never reached stage-5 control lock hook");
    struct stat after;
    CHECK(stat(marker, &after) == 0 &&
          after.st_dev == m2.st_dev && after.st_ino == m2.st_ino,
          "M2 remains present with exact same device and inode");

    char resume_second = 1;
    ssize_t sent_second = write(go_second[1], &resume_second, 1u);
    (void)sent_second;
    (void)close(go_second[1]);
    int32_t second_rc = 0;
    ssize_t got_second = read(result[0], &second_rc, sizeof(second_rc));
    (void)got_second;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "suspended contender exited cleanly");
    CHECK(second_rc == 0,
          "suspended contender second deliberate clear removes M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery marker absent after suspended contender second clear");
}

static void test_retained_transaction_marker_verification(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "retainedverify"),
          "join retainedverify");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "retention verification transaction begins");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "end_tx(0, 0) succeeds when marker is retained");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "retained marker remains on disk");
    CHECK(clot_pro_recovery_clear() == 0,
          "clear retained marker before external removal case");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "marker absent before external removal case");

    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "second retention verification transaction begins");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join externally removed marker");
    CHECK(unlink(marker) == 0,
          "externally remove marker before end_tx(0, 0)");
    CHECK(clot_pro_recovery_end_tx(0, 0) == -9,
          "end_tx(0, 0) returns -9 when retained marker vanished");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery marker stays absent after failed retention verification");
}

static void test_original_writer_does_not_resurrect_acknowledged_marker(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "writerack"), "join writerack");
    clot_pro_storage_set_test_dir(app);
    int ready[2];
    int go[2];
    int result[2];
    CHECK(pipe(ready) == 0, "create writer ack ready pipe");
    CHECK(pipe(go) == 0, "create writer ack go pipe");
    CHECK(pipe(result) == 0, "create writer ack result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork writer ack acknowledger");
    if (pid == 0) {
        (void)close(ready[0]);
        (void)close(go[1]);
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        char ready_token = 'R';
        ssize_t wrote_ready = write(ready[1], &ready_token, 1u);
        (void)wrote_ready;
        (void)close(ready[1]);
        char token = 0;
        while (read(go[0], &token, 1u) < 0 && errno == EINTR) {}
        (void)close(go[0]);
        int32_t observed = clot_pro_recovery_state();
        if (observed != 1) _exit(3);
        int32_t clear_rc = clot_pro_recovery_clear();
        int32_t outcome[2] = {
            clear_rc,
            clot_pro_recovery_is_pending(),
        };
        ssize_t wrote_result = write(result[1], outcome, sizeof(outcome));
        (void)wrote_result;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(ready[1]);
    (void)close(go[0]);
    (void)close(result[1]);

    char ready_token = 0;
    ssize_t got_ready = read(ready[0], &ready_token, 1u);
    (void)close(ready[0]);
    CHECK(got_ready == 1 && ready_token == 'R',
          "acknowledging process ready before writer transaction");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "original writer begins uncertain ordinary write");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "original writer verifies retained marker before releasing control lock");
    char token = 1;
    ssize_t sent = write(go[1], &token, 1u);
    (void)sent;
    (void)close(go[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got_result = read(result[0], outcome, sizeof(outcome));
    (void)got_result;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "writer ack acknowledger exited cleanly");
    CHECK(outcome[0] == 0,
          "acknowledging process clears retained recovery marker");
    CHECK(outcome[1] == 0,
          "acknowledging process observes marker absent immediately");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery.pending remains absent after original writer stopped publishing");
    CHECK(clot_pro_recovery_clear() == 0,
          "original writer clear is lock-free no-op once marker acknowledged");
}

static void test_malformed_discharge_marker_adopt_case(const char *root,
                                                       const char *name,
                                                       int kind) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, name),
          "join malformed discharge app");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0,
          "malformed discharge case seeds valid recovery.pending");
    char recovery[PATH_MAX];
    CHECK(join_path(recovery, sizeof(recovery), app, "recovery.pending"),
          "join malformed case recovery marker");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.discharge.pending"),
          "join malformed discharge marker");
    struct stat recovery_before;
    CHECK(lstat(recovery, &recovery_before) == 0,
          "malformed discharge case records recovery marker identity");
    const uint8_t byte = 1;
    if (kind == 0) {
        CHECK(write_bytes(marker, &byte, 1u, 0600),
              "write non-zero discharge marker");
    } else if (kind == 1) {
        CHECK(write_bytes(marker, &byte, 0u, 0644),
              "write permissive discharge marker");
    } else {
        char target[PATH_MAX];
        CHECK(join_path(target, sizeof(target), app, "discharge-target"),
              "join discharge symlink target");
        CHECK(write_bytes(target, &byte, 0u, 0600),
              "write discharge symlink target");
        CHECK(symlink(target, marker) == 0,
              "create discharge marker symlink");
    }
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_ERROR,
          "malformed discharge marker adoption returns ERROR (-1)");

    // The failed adoption must release its temporary .discharge.lock fd:
    // a forked child sees the malformed marker ERROR (-1), not LIVE_FOREIGN.
    int result[2];
    CHECK(pipe(result) == 0, "create malformed adopt child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork malformed adopt child");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_adopt = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result[1], &child_adopt, sizeof(child_adopt));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t child_adopt = -999;
    ssize_t got = read(result[0], &child_adopt, sizeof(child_adopt));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "malformed adopt child exited cleanly");
    CHECK(child_adopt == CLOT_PRO_DISCHARGE_ERROR,
          "failed malformed adopt retained no .discharge.lock");

    // Both recovery.pending and the malformed discharge marker stay untouched.
    struct stat recovery_after;
    CHECK(lstat(recovery, &recovery_after) == 0 &&
          recovery_after.st_dev == recovery_before.st_dev &&
          recovery_after.st_ino == recovery_before.st_ino &&
          recovery_after.st_size == 0 &&
          (recovery_after.st_mode & 0777) == 0600,
          "failed malformed adopt leaves recovery.pending untouched");
    struct stat malformed_after;
    CHECK(lstat(marker, &malformed_after) == 0,
          "failed malformed adopt leaves discharge marker entry in place");
    if (kind == 0) {
        CHECK(S_ISREG(malformed_after.st_mode) &&
              malformed_after.st_size == 1 &&
              (malformed_after.st_mode & 0777) == 0600,
              "non-zero discharge marker remains untouched");
    } else if (kind == 1) {
        CHECK(S_ISREG(malformed_after.st_mode) &&
              malformed_after.st_size == 0 &&
              (malformed_after.st_mode & 0777) == 0644,
              "permissive discharge marker remains untouched");
    } else {
        CHECK(S_ISLNK(malformed_after.st_mode),
              "symlinked discharge marker remains untouched");
    }

    // Repairing the entry lets adoption proceed without lock contention.
    CHECK(unlink(marker) == 0,
          "remove malformed discharge marker for repair");
    CHECK(write_bytes(marker, &byte, 0u, 0600),
          "repair discharge marker to hardened zero-byte 0600");
    CHECK(pipe(result) == 0, "create repaired adopt child pipe");
    pid = fork();
    CHECK(pid >= 0, "fork repaired adopt child");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_repair = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result[1], &child_repair, sizeof(child_repair));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t child_repair = -999;
    ssize_t got_repair = read(result[0], &child_repair, sizeof(child_repair));
    (void)got_repair;
    (void)close(result[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "repaired adopt child exited cleanly");
    CHECK(child_repair == CLOT_PRO_DISCHARGE_ABANDONED,
          "repaired discharge marker adopts without contention");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "malformed case cleanup clears repaired discharge marker");
    CHECK(clot_pro_recovery_clear() == 0,
          "malformed case cleanup clears recovery marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "malformed case leaves both markers absent after cleanup");
}

static void test_malformed_discharge_marker_adopt_fails_closed(const char *root) {
    test_malformed_discharge_marker_adopt_case(root, "malformednonzero", 0);
    test_malformed_discharge_marker_adopt_case(root, "malformedpermissive", 1);
    test_malformed_discharge_marker_adopt_case(root, "malformedsymlink", 2);
}

static void test_fsync_rollback_restored_code_and_mark_preserves_identity(
    const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "restoredidentity"),
          "join restoredidentity");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restored rollback transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_RESTORED,
          "end_tx fsync rollback returns verified RESTORED (-10)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "restored marker present after -10");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join restored identity marker");

    // Process B acknowledges restored M1, then creates and retains a new M2.
    int result[2];
    CHECK(pipe(result) == 0, "create restored identity child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork restored identity process B");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        int32_t clear_rc = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t child_provisional = -1;
        int32_t begin_rc = clear_rc == 0
            ? clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY,
                                         &child_provisional)
            : -99;
        int32_t retain_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(0, 0) : -99;
        int32_t outcome[4] = { observed, clear_rc, begin_rc, retain_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[4] = { -1, -1, -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "restored identity process B exited cleanly");
    CHECK(outcome[0] == 1, "process B observes restored M1");
    CHECK(outcome[1] == 0, "process B clears restored M1");
    CHECK(outcome[2] == 0 && outcome[3] == 0,
          "process B creates and retains M2");

    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "M2 exists after process B retention");

    // Validating a pre-existing M2 via mark() must not replace process A's
    // recorded M1 identity.
    CHECK(clot_pro_recovery_mark() == 0,
          "process A mark validates pre-existing M2");
    int control[2];
    CHECK(pipe(control) == 0, "create restored identity control token pipe");
    g_control_token_fd = control[1];
    clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
    int32_t first_clear = clot_pro_recovery_clear();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_control_token_fd = -1;
    (void)close(control[1]);
    char control_seen = 0;
    ssize_t control_bytes = read(control[0], &control_seen, 1u);
    (void)close(control[0]);
    CHECK(first_clear == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "process A first clear of M2 refused with -30 for recorded M1 identity");
    CHECK(control_bytes == 0,
          "process A refused clear never touched .control.lock");
    struct stat after;
    CHECK(stat(marker, &after) == 0 &&
          after.st_dev == m2.st_dev && after.st_ino == m2.st_ino,
          "M2 remains intact with exact device and inode after refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "process A second deliberate clear removes M2 after observing it");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M2 absent after process A second clear");

    // No-M2 case: restored -10 marker acknowledged by process B; process A
    // observes absence and never recreates M1.
    char ack_app[PATH_MAX];
    CHECK(join_path(ack_app, sizeof(ack_app), root, "restoredack"),
          "join restoredack");
    clot_pro_storage_set_test_dir(ack_app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restored ack transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_RESTORED,
          "restored ack end_tx returns RESTORED (-10)");
    CHECK(pipe(result) == 0, "create restored ack child pipe");
    pid = fork();
    CHECK(pid >= 0, "fork restored ack process B");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(ack_app);
        int32_t observed = clot_pro_recovery_state();
        int32_t clear_rc = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t ack_outcome[2] = { observed, clear_rc };
        ssize_t wrote = write(result[1], ack_outcome, sizeof(ack_outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t ack_outcome[2] = { -1, -1 };
    ssize_t got_ack = read(result[0], ack_outcome, sizeof(ack_outcome));
    (void)got_ack;
    (void)close(result[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "restored ack process B exited cleanly");
    CHECK(ack_outcome[0] == 1,
          "process B observes restored marker in no-M2 case");
    CHECK(ack_outcome[1] == 0, "process B acknowledges restored marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "restored marker absent after process B acknowledgment");
    CHECK(clot_pro_recovery_state() == 0,
          "process A observes acknowledged marker absent");
    CHECK(clot_pro_recovery_clear() == 0,
          "process A clear is lock-free no-op after acknowledgment");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "process A never recreates acknowledged M1");
}

static void test_recovery_restored_marker_durability_sync(const char *root) {
    // One-shot parent-directory fsync failure: the unlink fsync fails once,
    // then the rollback restore's own file fsync and parent-directory fsync
    // both succeed, so the restored marker is verified durable (-10).
    char oneshot[PATH_MAX];
    CHECK(join_path(oneshot, sizeof(oneshot), root, "durabilityoneshot"),
          "join durabilityoneshot");
    clot_pro_storage_set_test_dir(oneshot);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "one-shot durability transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_RESTORED,
          "one-shot dir fsync failure returns verified RESTORED (-10)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "one-shot restored marker present after -10");
    CHECK(clot_pro_recovery_clear() == 0,
          "one-shot restored marker clears cleanly");

    // Persistent parent-directory fsync failure: restore succeeds on disk but
    // its own dir fsync also fails, so end_tx reports UNSYNCED (-11).
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "durabilitypersistent"),
          "join durabilitypersistent");
    clot_pro_storage_set_test_dir(app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "persistent durability transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "persistent dir fsync failure returns UNSYNCED (-11)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "persistent restored marker present after -11");

    // Outcome 1: while the dir fsync seam persistently fails, sync retries
    // stay UNSYNCED.
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "sync_observed returns UNSYNCED while dir fsync fails persistently");

    // Outcome 2: once dir fsync recovers with M1 still present, sync succeeds
    // and M1 stays present and clearable.
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed succeeds after dir fsync recovers");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "M1 remains present after successful sync");
    CHECK(clot_pro_recovery_clear() == 0,
          "M1 clearable after successful sync");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M1 absent after clear");

    // Outcome 3: process B acknowledges M1 before retry. sync_observed must
    // return 0 without touching locks and never recreate the marker.
    char ack_app[PATH_MAX];
    CHECK(join_path(ack_app, sizeof(ack_app), root, "durabilityack"),
          "join durabilityack");
    clot_pro_storage_set_test_dir(ack_app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "ack durability transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "ack durability end_tx returns UNSYNCED (-11)");
    int result[2];
    CHECK(pipe(result) == 0, "create ack durability child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork ack durability process B");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(ack_app);
        int32_t observed = clot_pro_recovery_state();
        int32_t clear_rc = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t outcome[2] = { observed, clear_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "ack durability process B exited cleanly");
    CHECK(outcome[0] == 1 && outcome[1] == 0,
          "process B observes and acknowledges M1");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M1 absent after process B acknowledgment");

    int control[2];
    CHECK(pipe(control) == 0, "create ack durability control token pipe");
    g_control_token_fd = control[1];
    clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
    int32_t sync_rc = clot_pro_recovery_sync_observed();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_control_token_fd = -1;
    (void)close(control[1]);
    char control_seen = 0;
    ssize_t control_bytes = read(control[0], &control_seen, 1u);
    (void)close(control[0]);
    CHECK(sync_rc == 0,
          "sync_observed is lock-free no-op when M1 already acknowledged");
    CHECK(control_bytes == 0,
          "sync_observed never touched .control.lock for absent marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "sync_observed never recreates acknowledged M1");

    // Outcome 4: process B acknowledges M1 and leaves a newer M2. sync_observed
    // must return 0 without touching locks or adopting M2, leaving process A's
    // recorded observation on M1 so its first clear still refuses with -30.
    char m2_app[PATH_MAX];
    CHECK(join_path(m2_app, sizeof(m2_app), root, "durabilitym2"),
          "join durabilitym2");
    clot_pro_storage_set_test_dir(m2_app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "M2 durability transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "M2 durability end_tx returns UNSYNCED (-11)");
    int m2_result[2];
    CHECK(pipe(m2_result) == 0, "create M2 durability child pipe");
    pid = fork();
    CHECK(pid >= 0, "fork M2 durability process B");
    if (pid == 0) {
        (void)close(m2_result[0]);
        clot_pro_storage_set_test_dir(m2_app);
        int32_t observed = clot_pro_recovery_state();
        int32_t clear_rc = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t child_provisional = -1;
        int32_t begin_rc = clear_rc == 0
            ? clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY,
                                         &child_provisional)
            : -99;
        int32_t retain_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(0, 0) : -99;
        int32_t m2_outcome[4] = { observed, clear_rc, begin_rc, retain_rc };
        ssize_t wrote = write(m2_result[1], m2_outcome, sizeof(m2_outcome));
        (void)wrote;
        (void)close(m2_result[1]);
        _exit(0);
    }
    (void)close(m2_result[1]);
    int32_t m2_outcome[4] = { -1, -1, -1, -1 };
    ssize_t got_m2 = read(m2_result[0], m2_outcome, sizeof(m2_outcome));
    (void)got_m2;
    (void)close(m2_result[0]);
    status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0, "M2 durability process B exited cleanly");
    CHECK(m2_outcome[0] == 1 && m2_outcome[1] == 0 &&
          m2_outcome[2] == 0 && m2_outcome[3] == 0,
          "process B acknowledges M1 and retains newer M2");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), m2_app, "recovery.pending"),
          "join M2 durability marker");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "M2 exists before process A sync retry");

    int m2_control[2];
    CHECK(pipe(m2_control) == 0, "create M2 durability control token pipe");
    g_control_token_fd = m2_control[1];
    clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
    sync_rc = clot_pro_recovery_sync_observed();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_control_token_fd = -1;
    (void)close(m2_control[1]);
    char m2_control_seen = 0;
    ssize_t m2_control_bytes = read(m2_control[0], &m2_control_seen, 1u);
    (void)close(m2_control[0]);
    CHECK(sync_rc == 0,
          "sync_observed is lock-free no-op for replacement M2");
    CHECK(m2_control_bytes == 0,
          "sync_observed never touched .control.lock for replacement M2");
    struct stat after_sync;
    CHECK(stat(marker, &after_sync) == 0 &&
          after_sync.st_dev == m2.st_dev && after_sync.st_ino == m2.st_ino,
          "M2 stays intact after process A sync retry");

    int32_t first_clear = clot_pro_recovery_clear();
    CHECK(first_clear == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "process A first clear of M2 still refuses with -30 for recorded M1");
    struct stat after_refusal;
    CHECK(stat(marker, &after_refusal) == 0 &&
          after_refusal.st_dev == m2.st_dev && after_refusal.st_ino == m2.st_ino,
          "M2 preserved after process A first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "process A second deliberate clear removes M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M2 absent after process A second clear");
}

static void test_acknowledgment_rollback_lost_rearms_publication(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "rollbacklost"),
          "join rollbacklost");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "rollback lost seeds M1 marker");
    CHECK(clot_pro_recovery_state() == 1, "rollback lost observes M1 marker");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join rollback lost marker");
    struct stat m1;
    CHECK(stat(marker, &m1) == 0, "rollback lost M1 exists");

    // Unlink succeeds, the post-unlink parent fsync fails, and rollback
    // recreation also fails: the marker is missing on disk and clear must
    // report ROLLBACK_LOST (-12) rather than an ordinary refusal.
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_fail_restore_create(1);
    int32_t clear_rc = clot_pro_recovery_clear();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_restore_create(0);
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "failed acknowledgment rollback returns ROLLBACK_LOST (-12)");
    CHECK(clear_rc == -12,
          "ROLLBACK_LOST code keeps the documented -12 value");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "rollback loss leaves recovery.pending absent");
    struct stat gone;
    CHECK(stat(marker, &gone) != 0 && errno == ENOENT,
          "rollback loss marker is missing on disk");

    // Surface retry calls recovery_mark(), recreating the marker and recording
    // its identity while keeping recovery suspension latched.
    CHECK(clot_pro_recovery_mark() == 0,
          "surface publication retry recreates marker after -12");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "retried publication restores recovery.pending");

    // A restarted process still sees the recovered marker and can clear it.
    int result[2];
    CHECK(pipe(result) == 0, "create rollback lost child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork rollback lost restart process");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        int32_t child_clear = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t outcome[2] = { observed, child_clear };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "rollback lost restart process exited cleanly");
    CHECK(outcome[0] == 1,
          "restarted process observes recovered marker for restart protection");
    CHECK(outcome[1] == 0,
          "restarted process clears recovered marker cleanly");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovered marker absent after restarted process clear");
}

static void test_sync_observed_dir_fstat_failure_preserves_retry(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "syncfstat"),
          "join syncfstat");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "sync fstat transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "sync fstat rollback returns UNSYNCED (-11)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "sync fstat restored marker present after -11");

    clot_pro_storage_set_test_fail_dir_fstat(1);
    int32_t sync_rc = clot_pro_recovery_sync_observed();
    CHECK(sync_rc == -9,
          "sync_observed returns -9 on dir fstat lookup failure (never 0)");
    CHECK(sync_rc < 0,
          "sync_observed dir fstat failure stays negative");

    clot_pro_storage_set_test_fail_dir_fstat(0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed succeeds after fstat and fsync recover");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "marker remains present after recovered durability sync");
    CHECK(clot_pro_recovery_clear() == 0,
          "marker clearable after recovered durability sync");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "marker absent after recovered sync clear");

    // A directory identity lookup failure in clear also fails closed with -9
    // instead of treating the directory as a conflict (-30).
    CHECK(clot_pro_recovery_mark() == 0, "clear fstat test marks marker");
    CHECK(clot_pro_recovery_state() == 1, "clear fstat test observes marker");
    clot_pro_storage_set_test_fail_dir_fstat(1);
    CHECK(clot_pro_recovery_clear() == -9,
          "clear returns -9 on dir fstat lookup failure (not -30)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "clear fstat lookup failure leaves marker present");
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(clot_pro_recovery_clear() == 0,
          "clear succeeds after dir fstat lookup recovers");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "marker absent after recovered clear");
}

static void test_repeated_acknowledgment_after_rollback_loss(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "rollbacklostrepeat"),
          "join rollbacklostrepeat");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "repeat rollback lost seeds M1 marker");
    CHECK(clot_pro_recovery_state() == 1, "repeat rollback lost observes M1");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join repeat rollback lost marker");

    // First acknowledgment loses the marker: unlink succeeds, the post-unlink
    // parent fsync fails and rollback recreation fails -> ROLLBACK_LOST (-12).
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_fail_restore_create(1);
    int32_t clear_rc = clot_pro_recovery_clear();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_restore_create(0);
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "first rollback lost acknowledgment returns -12");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "first rollback loss leaves marker absent");

    // A second acknowledgment before any republication must never treat the
    // locally lost marker as absent: it must keep reporting ROLLBACK_LOST -12.
    int32_t repeat_rc = clot_pro_recovery_clear();
    CHECK(repeat_rc == CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "second acknowledgment after rollback loss still returns -12");
    CHECK(repeat_rc != 0,
          "second acknowledgment never clears on ENOENT after rollback loss");
    struct stat gone;
    CHECK(stat(marker, &gone) != 0 && errno == ENOENT,
          "second acknowledgment never recreates the lost marker");

    // Immediate republication through recovery_mark() restores the marker and
    // clears the local rollback-loss latch.
    CHECK(clot_pro_recovery_mark() == 0,
          "immediate republication restores marker after -12");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "republication restores recovery.pending on disk");

    int result[2];
    CHECK(pipe(result) == 0, "create repeat rollback child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork repeat rollback restart process");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_outcome[2] = { clot_pro_recovery_state(), -1 };
        ssize_t wrote = write(result[1], child_outcome, sizeof(child_outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "repeat rollback restart process exited cleanly");
    CHECK(outcome[0] == 1,
          "restarted process observes restored marker after repeated -12");

    CHECK(clot_pro_recovery_clear() == 0,
          "deliberate clear succeeds after republication");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "republicated marker absent after deliberate clear");
}

static void test_rollback_eexist_sync_failure_pending_target(const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "rollbackeexist"),
          "join rollbackeexist");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "EEXIST test seeds M1 marker");
    CHECK(clot_pro_recovery_state() == 1, "EEXIST test observes M1");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join EEXIST test marker");

    // Plant a valid unexpected replacement marker M2 under .storage.lock right
    // before rollback recreation attempts its exclusive create.
    strncpy(g_plant_rollback_marker_path, marker,
            sizeof(g_plant_rollback_marker_path) - 1u);
    g_plant_rollback_marker_path[sizeof(g_plant_rollback_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(multi_stage_lock_hook);
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    int32_t clear_rc = clot_pro_recovery_clear();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_plant_rollback_marker_path[0] = '\0';
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "EEXIST rollback with failed dir fsync returns UNSYNCED (-11)");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0, "planted M2 exists after -11");

    // The pending sync target (M2) keeps the durability retry armed even while
    // M2 does not match the recorded acknowledgment identity (M1).
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "sync_observed retries pending M2 target while fsync fails");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed durably syncs pending M2 target after recovery");

    // Syncing M2 must not adopt it into the acknowledgment observation: the
    // first clear still refuses with -30 and preserves M2's exact identity.
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "first clear after pending M2 sync refuses with -30");
    struct stat after_refusal;
    CHECK(stat(marker, &after_refusal) == 0 &&
          after_refusal.st_dev == m2.st_dev &&
          after_refusal.st_ino == m2.st_ino,
          "M2 identity preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "M2 absent after second deliberate clear");
}

static void test_restored_marker_record_fstat_failure_unsynced_retry(
    const char *root) {
    // Subcase A: another process acknowledges the unrecorded restored marker
    // before the retry. The retry must return 0 without recreating it.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "restorerecordack"),
          "join restorerecordack");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "record ack fstat transaction begins");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join record ack marker");

    // Rollback recreation creates the marker but post-creation validation
    // fails because directory identity fstat fails right after openat in
    // restore_named. The marker exists on disk, so callers must receive
    // UNSYNCED (-11), never ROLLBACK_LOST (-12).
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_fstat_hook);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "restored marker without recorded identity returns -11");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "unrecorded restored marker never conflates with rollback loss");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "unrecorded restored marker remains on disk");

    int result[2];
    CHECK(pipe(result) == 0, "create record ack child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork record ack process B");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        int32_t child_clear = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t outcome[2] = { observed, child_clear };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "record ack process B exited cleanly");
    CHECK(outcome[0] == 1 && outcome[1] == 0,
          "process B observes and acknowledges unrecorded restored marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "unrecorded restored marker absent after process B acknowledgment");

    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed is no-op when unrecorded marker acknowledged");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "sync_observed never recreates acknowledged unrecorded marker");

    // Subcase B: the marker stays on disk. The retry verifies file+dir sync
    // and returns 0 while keeping the marker un-adopted (clear -30 then 0).
    char keep[PATH_MAX];
    CHECK(join_path(keep, sizeof(keep), root, "restorerecordkeep"),
          "join restorerecordkeep");
    clot_pro_storage_set_test_dir(keep);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "record keep transaction begins");
    char keep_marker[PATH_MAX];
    CHECK(join_path(keep_marker, sizeof(keep_marker), keep, "recovery.pending"),
          "join record keep marker");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_fstat_hook);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "kept unrecorded restored marker returns -11");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "kept unrecorded restored marker remains on disk");
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed verifies file and dir sync for kept marker");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "kept marker still present after sync_observed");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "kept unrecorded marker stays un-adopted after sync (-30)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "kept unrecorded marker preserved after -30");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes kept unrecorded marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "kept unrecorded marker absent after deliberate clear");

    // Existing-marker mark validation must also require both file and directory
    // fsync before reporting success.
    char mark_app[PATH_MAX];
    CHECK(join_path(mark_app, sizeof(mark_app), root, "existingmarksync"),
          "join existingmarksync");
    clot_pro_storage_set_test_dir(mark_app);
    CHECK(clot_pro_recovery_mark() == 0, "existing mark seeds marker");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    CHECK(clot_pro_recovery_mark() < 0,
          "existing-marker mark fails without directory fsync");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_mark() == 0,
          "existing-marker mark succeeds after dir fsync recovers");
}

static void test_mark_unsynced_preserves_marker_after_rollback_loss(
    const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "markunsynced"),
          "join markunsynced");
    clot_pro_storage_set_test_dir(app);
    CHECK(clot_pro_recovery_mark() == 0, "unsynced mark seeds M1 marker");
    CHECK(clot_pro_recovery_state() == 1, "unsynced mark observes M1 marker");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join unsynced mark marker");

    // Persistent directory fsync failure plus one-shot rollback recreation
    // failure: clear unlinks M1 and cannot restore it, reporting -12.
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    clot_pro_storage_set_test_fail_restore_create(1);
    int32_t clear_rc = clot_pro_recovery_clear();
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "persistent fsync rollback loss returns ROLLBACK_LOST (-12)");
    CHECK(clear_rc == -12, "rollback loss code keeps -12 value");
    struct stat absent;
    CHECK(stat(marker, &absent) != 0 && errno == ENOENT,
          "rollback loss leaves marker absent before republication");

    // Immediate republication while the directory fsync seam still fails must
    // create the marker, preserve it on disk, and report UNSYNCED (-11).
    int32_t mark_rc = clot_pro_recovery_mark();
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unsynced republication returns UNSYNCED (-11)");
    CHECK(mark_rc != CLOT_PRO_STORAGE_ERR_WRITE,
          "unsynced republication never reports write failure (-7)");
    struct stat created;
    CHECK(stat(marker, &created) == 0,
          "unsynced republication preserves marker on disk");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "unsynced marker is pending on disk");

    // A fresh process observes the preserved marker for restart protection
    // even while the parent's persistent dir fsync seam is still active.
    int result[2];
    CHECK(pipe(result) == 0, "create unsynced mark child pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork unsynced mark restart process");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t pending = clot_pro_recovery_is_pending();
        int32_t observed = clot_pro_recovery_state();
        int32_t outcome[2] = { pending, observed };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "unsynced mark restart process exited cleanly");
    CHECK(outcome[0] == 1,
          "restarted process sees preserved unsynced marker pending");
    CHECK(outcome[1] == 1,
          "restarted process observes preserved unsynced marker");

    // Durability retry stays UNSYNCED while dir fsync fails persistently.
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "sync_observed remains UNSYNCED under persistent dir fsync failure");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed succeeds after dir fsync recovers");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "preserved marker remains after successful sync");
    CHECK(clot_pro_recovery_clear() == 0,
          "preserved unsynced marker clears after durability sync");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "preserved marker absent after final clear");
    clot_pro_storage_set_test_fail_restore_create(0);
}

static void test_restore_valid_fstat_failure_unsynced_retry(
    const char *root) {
    // Subcase A: post-creation storage_marker_valid() directory fstat failure
    // leaves the exclusively created marker on disk and reports UNSYNCED
    // (-11), never ROLLBACK_LOST (-12). Another process may then acknowledge
    // it before this process retries durability sync.
    char ack_app[PATH_MAX];
    CHECK(join_path(ack_app, sizeof(ack_app), root, "restorevalidfstatack"),
          "join restorevalidfstatack");
    clot_pro_storage_set_test_dir(ack_app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restore valid fstat ack transaction begins");
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), ack_app, "recovery.pending"),
          "join restore valid fstat ack marker");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_fstat_hook);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "post-creation valid fstat failure returns UNSYNCED (-11)");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "post-creation valid fstat failure never reports -12");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "post-creation valid fstat failure keeps marker on disk");

    int result[2];
    CHECK(pipe(result) == 0, "create restore valid fstat ack pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork restore valid fstat ack process");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(ack_app);
        int32_t observed = clot_pro_recovery_state();
        int32_t clear_rc = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t outcome[2] = { observed, clear_rc };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "restore valid fstat ack child exited cleanly");
    CHECK(outcome[0] == 1 && outcome[1] == 0,
          "child observes and acknowledges post-creation fstat marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "acknowledged marker absent before parent sync retry");
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "parent sync_observed returns 0 when child acknowledged marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "parent sync_observed never recreates acknowledged marker");

    // Subcase B: marker stays on disk. The parent retry syncs it durably
    // without adopting it into the recorded observation identity.
    char keep_app[PATH_MAX];
    CHECK(join_path(keep_app, sizeof(keep_app), root, "restorevalidfstatkeep"),
          "join restorevalidfstatkeep");
    clot_pro_storage_set_test_dir(keep_app);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restore valid fstat keep transaction begins");
    char keep_marker[PATH_MAX];
    CHECK(join_path(keep_marker, sizeof(keep_marker), keep_app,
                    "recovery.pending"),
          "join restore valid fstat keep marker");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_fstat_hook);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "kept post-creation fstat failure returns UNSYNCED (-11)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "kept post-creation fstat marker remains on disk");
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed durably syncs kept post-creation fstat marker");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "kept post-creation fstat marker remains after sync");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "kept post-creation fstat marker stays un-adopted (-30)");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes kept post-creation fstat marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "kept post-creation fstat marker absent after clear");
}


static void test_mark_and_restore_unknown_marker_identity(const char *root) {
    // Test A: mark() where both fstat(fd) and fstatat() fail after exclusive
    // creation must return UNSYNCED (-11), never misclassify the real marker
    // against a zero stat, and never adopt an observation identity.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "markunknown"),
          "join markunknown");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join markunknown marker");
    clot_pro_storage_set_test_fail_marker_fstat(1);
    clot_pro_storage_set_test_fail_marker_fstatat(1);
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    int32_t mark_rc = clot_pro_recovery_mark();
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unknown identity mark returns UNSYNCED (-11)");
    CHECK(mark_rc == -11, "unknown identity mark keeps -11 value");
    struct stat on_disk;
    CHECK(stat(marker, &on_disk) == 0,
          "unknown identity mark keeps marker on disk");
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unknown identity sync_observed returns -11 while dir fsync fails");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "unknown identity sync_observed verifies durability after recovery");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "unknown identity marker remains after sync");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "unknown identity marker is not adopted (first clear -30)");
    struct stat preserved;
    CHECK(stat(marker, &preserved) == 0 &&
          preserved.st_dev == on_disk.st_dev &&
          preserved.st_ino == on_disk.st_ino,
          "unknown identity marker preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes unknown identity marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "unknown identity marker absent after second clear");

    // Test B: rollback restore where both fstat(fd) and fstatat() fail must
    // return UNSYNCED (-11), never ROLLBACK_LOST (-12).
    char restore[PATH_MAX];
    CHECK(join_path(restore, sizeof(restore), root, "restoreunknown"),
          "join restoreunknown");
    clot_pro_storage_set_test_dir(restore);
    char rmarker[PATH_MAX];
    CHECK(join_path(rmarker, sizeof(rmarker), restore, "recovery.pending"),
          "join restoreunknown marker");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restore unknown transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_marker_stat_hook);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_marker_fstat(0);
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unknown identity rollback restore returns UNSYNCED (-11)");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_ROLLBACK_LOST,
          "unknown identity rollback restore never reports -12");
    struct stat restored;
    CHECK(stat(rmarker, &restored) == 0,
          "unknown identity rollback restore keeps marker on disk");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unknown identity rollback sync returns -11 under dir fsync failure");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "unknown identity rollback sync succeeds after recovery");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "unknown identity rollback marker remains after sync");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "unknown identity rollback marker is not adopted (-30)");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes unknown identity rollback marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "unknown identity rollback marker absent after second clear");

    // Test B2: if another process acknowledges the restored marker before this
    // process retries, sync_observed returns 0 and never resurrects it.
    char ack[PATH_MAX];
    CHECK(join_path(ack, sizeof(ack), root, "restoreunknownack"),
          "join restoreunknownack");
    clot_pro_storage_set_test_dir(ack);
    char amarker[PATH_MAX];
    CHECK(join_path(amarker, sizeof(amarker), ack, "recovery.pending"),
          "join restoreunknownack marker");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "restore unknown ack transaction begins");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    clot_pro_storage_set_test_lock_hook(fail_restore_marker_stat_hook);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_marker_fstat(0);
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "restore unknown ack returns UNSYNCED (-11)");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "restore unknown ack marker present before child clear");

    int result[2];
    CHECK(pipe(result) == 0, "create restore unknown ack pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork restore unknown ack process");
    if (pid == 0) {
        (void)close(result[0]);
        clot_pro_storage_set_test_dir(ack);
        int32_t observed = clot_pro_recovery_state();
        int32_t cleared = (observed == 1) ? clot_pro_recovery_clear() : -99;
        int32_t outcome[2] = { observed, cleared };
        ssize_t wrote = write(result[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result[1]);
        _exit(0);
    }
    (void)close(result[1]);
    int32_t outcome[2] = { -1, -1 };
    ssize_t got = read(result[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(result[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0,
          "restore unknown ack child exited cleanly");
    CHECK(outcome[0] == 1 && outcome[1] == 0,
          "child observes and acknowledges unknown identity marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "unknown identity marker absent after child clear");
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "parent sync_observed is no-op when child already cleared marker");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "parent sync_observed never resurrects child-cleared marker");
}

static void test_mark_external_replacement_after_create(const char *root) {
    // Durable external replacement M2 between close(fd) and fstatat() must not
    // be adopted as this process's observation identity.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "markreplace"),
          "join markreplace");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join markreplace marker");
    strncpy(g_replace_marker_path, marker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    int32_t mark_rc = clot_pro_recovery_mark();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(mark_rc == 0,
          "durable external replacement mark reports success");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0,
          "durable external replacement M2 exists on disk");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "mark does not adopt external replacement M2 (first clear -30)");
    struct stat preserved;
    CHECK(stat(marker, &preserved) == 0 &&
          preserved.st_dev == m2.st_dev &&
          preserved.st_ino == m2.st_ino,
          "external replacement M2 preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes external replacement M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "external replacement M2 absent after second clear");

    // Under persistent dir fsync failure the replacement M2 itself must be
    // synced before mark succeeds; it must never report durability from the
    // original unlinked fd.
    char unsynced[PATH_MAX];
    CHECK(join_path(unsynced, sizeof(unsynced), root, "markreplaceunsynced"),
          "join markreplaceunsynced");
    clot_pro_storage_set_test_dir(unsynced);
    char umarker[PATH_MAX];
    CHECK(join_path(umarker, sizeof(umarker), unsynced, "recovery.pending"),
          "join markreplaceunsynced marker");
    strncpy(g_replace_marker_path, umarker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    mark_rc = clot_pro_recovery_mark();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unsynced external replacement mark returns UNSYNCED (-11)");
    struct stat um2;
    CHECK(stat(umarker, &um2) == 0,
          "unsynced external replacement M2 exists on disk");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "sync_observed returns -11 until replacement M2 is synced");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "sync_observed syncs replacement M2 after dir fsync recovers");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "replacement M2 remains after durability sync");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "synced replacement M2 is still not adopted (-30)");
    struct stat upreserved;
    CHECK(stat(umarker, &upreserved) == 0 &&
          upreserved.st_dev == um2.st_dev &&
          upreserved.st_ino == um2.st_ino,
          "replacement M2 preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes synced replacement M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "synced replacement M2 absent after second clear");
}

static void test_restore_external_replacement_after_create(const char *root) {
    // Clear rollback restore replaced by durable external M2: M2 must not be
    // adopted into the recorded observation identity.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "clearreplace"),
          "join clearreplace");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join clearreplace marker");
    CHECK(clot_pro_recovery_mark() == 0, "clear replace seeds M1 marker");
    CHECK(clot_pro_recovery_state() == 1, "clear replace observes M1 marker");
    strncpy(g_replace_marker_path, marker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    clot_pro_storage_set_test_fail_dir_fsync(1);
    int32_t clear_rc = clot_pro_recovery_clear();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_RESTORED,
          "durable replacement rollback restore returns RESTORED (-10)");
    struct stat m2;
    CHECK(stat(marker, &m2) == 0,
          "clear replace external M2 exists on disk");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "clear restore does not adopt external M2 (first clear -30)");
    struct stat preserved;
    CHECK(stat(marker, &preserved) == 0 &&
          preserved.st_dev == m2.st_dev &&
          preserved.st_ino == m2.st_ino,
          "clear replace M2 preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes clear replace M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "clear replace M2 absent after second clear");

    // end_tx rollback restore replaced by external M2 under persistent dir
    // fsync failure must require M2's own file+dir sync and never adopt M2.
    char tx[PATH_MAX];
    CHECK(join_path(tx, sizeof(tx), root, "txreplace"),
          "join txreplace");
    clot_pro_storage_set_test_dir(tx);
    char tmarker[PATH_MAX];
    CHECK(join_path(tmarker, sizeof(tmarker), tx, "recovery.pending"),
          "join txreplace marker");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional) == 0,
          "tx replace transaction begins");
    strncpy(g_replace_marker_path, tmarker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "unsynced replacement end_tx rollback returns UNSYNCED (-11)");
    struct stat tm2;
    CHECK(stat(tmarker, &tm2) == 0,
          "tx replace external M2 exists on disk");
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    CHECK(clot_pro_recovery_sync_observed() == CLOT_PRO_STORAGE_ERR_UNSYNCED,
          "tx replace sync returns -11 until M2 itself is synced");
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(clot_pro_recovery_sync_observed() == 0,
          "tx replace sync succeeds after M2 dir fsync recovers");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "tx replace M2 remains after durability sync");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "tx replace M2 is not adopted after sync (first clear -30)");
    struct stat tpreserved;
    CHECK(stat(tmarker, &tpreserved) == 0 &&
          tpreserved.st_dev == tm2.st_dev &&
          tpreserved.st_ino == tm2.st_ino,
          "tx replace M2 preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes tx replace M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "tx replace M2 absent after second clear");
}

static void test_tx_create_external_replacement_and_cleanup(const char *root) {
    // Ordinary transaction: an external stage-7 replacement of recovery.pending
    // must return -30 without adopting or unlinking the replacement M2.
    char ordinary[PATH_MAX];
    CHECK(join_path(ordinary, sizeof(ordinary), root, "txcreateordinary"),
          "join txcreateordinary");
    clot_pro_storage_set_test_dir(ordinary);
    char marker[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), ordinary, "recovery.pending"),
          "join txcreateordinary marker");
    g_replace_marker_skip = 0;
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, marker, sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    int32_t provisional = -1;
    int32_t rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CONFLICT && rc == -30,
          "ordinary stage-7 replacement returns CONFLICT (-30)");
    CHECK(provisional == 0,
          "refused ordinary replacement reports no provisional discharge");
    CHECK(g_replace_marker_created_valid,
          "ordinary stage-7 replacement created external M2");
    struct stat m2;
    CHECK(lstat(marker, &m2) == 0 && S_ISREG(m2.st_mode),
          "ordinary replacement M2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          m2.st_dev == g_replace_marker_created.st_dev &&
          m2.st_ino == g_replace_marker_created.st_ino,
          "ordinary replacement M2 keeps exact dev/ino");
    char control[PATH_MAX];
    CHECK(join_path(control, sizeof(control), ordinary, ".control.lock"),
          "join txcreateordinary control lock");
    int control_fd = open(control, O_RDWR | O_CLOEXEC);
    CHECK(control_fd >= 0 && flock(control_fd, LOCK_EX | LOCK_NB) == 0,
          "ordinary stage-7 replacement releases .control.lock");
    if (control_fd >= 0) {
        (void)flock(control_fd, LOCK_UN);
        (void)close(control_fd);
    }
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "ordinary replacement M2 not observed (first clear -30)");
    struct stat preserved;
    CHECK(lstat(marker, &preserved) == 0 &&
          preserved.st_dev == m2.st_dev &&
          preserved.st_ino == m2.st_ino,
          "ordinary replacement M2 preserved after first clear refusal");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes ordinary replacement M2");
    struct stat absent;
    CHECK(lstat(marker, &absent) != 0 && errno == ENOENT,
          "ordinary replacement M2 absent after second clear");

    // Provisional-discharge transaction, subcase A: the 2nd create
    // (recovery.discharge.pending) is externally replaced at stage 7.
    // begin_tx returns -31, removes only its own proven-owned recovery.pending,
    // releases both locks, and preserves external D2.
    char da[PATH_MAX];
    CHECK(join_path(da, sizeof(da), root, "txcreatedischargea"),
          "join txcreatedischargea");
    clot_pro_storage_set_test_dir(da);
    char da_marker[PATH_MAX];
    CHECK(join_path(da_marker, sizeof(da_marker), da, "recovery.pending"),
          "join txcreatedischargea marker");
    char da_discharge[PATH_MAX];
    CHECK(join_path(da_discharge, sizeof(da_discharge), da,
                    "recovery.discharge.pending"),
          "join txcreatedischargea discharge");
    g_replace_marker_skip = 1;
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, da_discharge,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    provisional = -1;
    rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    g_replace_marker_skip = 0;
    CHECK(rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && rc == -31,
          "discharge stage-7 discharge-marker replacement returns -31");
    CHECK(provisional == 0,
          "refused discharge replacement reports no provisional discharge");
    struct stat da_m;
    CHECK(lstat(da_marker, &da_m) != 0 && errno == ENOENT,
          "discharge replacement cleans proven-owned recovery.pending");
    CHECK(g_replace_marker_created_valid,
          "discharge stage-7 replacement created external D2");
    struct stat d2;
    CHECK(lstat(da_discharge, &d2) == 0 && S_ISREG(d2.st_mode),
          "discharge replacement D2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          d2.st_dev == g_replace_marker_created.st_dev &&
          d2.st_ino == g_replace_marker_created.st_ino,
          "discharge replacement D2 keeps exact dev/ino");
    char da_control[PATH_MAX];
    CHECK(join_path(da_control, sizeof(da_control), da, ".control.lock"),
          "join txcreatedischargea control lock");
    char da_dlock[PATH_MAX];
    CHECK(join_path(da_dlock, sizeof(da_dlock), da, ".discharge.lock"),
          "join txcreatedischargea discharge lock");
    int da_control_fd = open(da_control, O_RDWR | O_CLOEXEC);
    CHECK(da_control_fd >= 0 && flock(da_control_fd, LOCK_EX | LOCK_NB) == 0,
          "discharge stage-7 replacement releases .control.lock");
    if (da_control_fd >= 0) {
        (void)flock(da_control_fd, LOCK_UN);
        (void)close(da_control_fd);
    }
    int da_dlock_fd = open(da_dlock, O_RDWR | O_CLOEXEC);
    CHECK(da_dlock_fd >= 0 && flock(da_dlock_fd, LOCK_EX | LOCK_NB) == 0,
          "discharge stage-7 replacement releases .discharge.lock");
    if (da_dlock_fd >= 0) {
        (void)flock(da_dlock_fd, LOCK_UN);
        (void)close(da_dlock_fd);
    }

    // Subcase B: the 1st create (recovery.pending) is externally replaced.
    char db[PATH_MAX];
    CHECK(join_path(db, sizeof(db), root, "txcreatedischargeb"),
          "join txcreatedischargeb");
    clot_pro_storage_set_test_dir(db);
    char db_marker[PATH_MAX];
    CHECK(join_path(db_marker, sizeof(db_marker), db, "recovery.pending"),
          "join txcreatedischargeb marker");
    char db_discharge[PATH_MAX];
    CHECK(join_path(db_discharge, sizeof(db_discharge), db,
                    "recovery.discharge.pending"),
          "join txcreatedischargeb discharge");
    g_replace_marker_skip = 0;
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, db_marker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    provisional = -1;
    rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CONFLICT && rc == -30,
          "discharge stage-7 pending-marker replacement returns -30");
    CHECK(provisional == 0,
          "refused discharge pending replacement reports no provisional");
    struct stat db_d;
    CHECK(lstat(db_discharge, &db_d) != 0 && errno == ENOENT,
          "discharge pending replacement creates no discharge marker");
    CHECK(g_replace_marker_created_valid,
          "discharge pending replacement created external M2");
    struct stat db_m2;
    CHECK(lstat(db_marker, &db_m2) == 0 && S_ISREG(db_m2.st_mode),
          "discharge pending replacement M2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          db_m2.st_dev == g_replace_marker_created.st_dev &&
          db_m2.st_ino == g_replace_marker_created.st_ino,
          "discharge pending replacement M2 keeps exact dev/ino");
    char db_control[PATH_MAX];
    CHECK(join_path(db_control, sizeof(db_control), db, ".control.lock"),
          "join txcreatedischargeb control lock");
    char db_dlock[PATH_MAX];
    CHECK(join_path(db_dlock, sizeof(db_dlock), db, ".discharge.lock"),
          "join txcreatedischargeb discharge lock");
    int db_control_fd = open(db_control, O_RDWR | O_CLOEXEC);
    CHECK(db_control_fd >= 0 && flock(db_control_fd, LOCK_EX | LOCK_NB) == 0,
          "discharge pending replacement releases .control.lock");
    if (db_control_fd >= 0) {
        (void)flock(db_control_fd, LOCK_UN);
        (void)close(db_control_fd);
    }
    int db_dlock_fd = open(db_dlock, O_RDWR | O_CLOEXEC);
    CHECK(db_dlock_fd >= 0 && flock(db_dlock_fd, LOCK_EX | LOCK_NB) == 0,
          "discharge pending replacement releases .discharge.lock");
    if (db_dlock_fd >= 0) {
        (void)flock(db_dlock_fd, LOCK_UN);
        (void)close(db_dlock_fd);
    }

    // Directory fsync failure after marker creation cleans up only the
    // proven-owned M1 and reports WRITE (-7).
    char fsync_app[PATH_MAX];
    CHECK(join_path(fsync_app, sizeof(fsync_app), root, "txcreatefsync"),
          "join txcreatefsync");
    clot_pro_storage_set_test_dir(fsync_app);
    char fsync_marker[PATH_MAX];
    CHECK(join_path(fsync_marker, sizeof(fsync_marker), fsync_app,
                    "recovery.pending"),
          "join txcreatefsync marker");
    clot_pro_storage_set_test_fail_dir_fsync(1);
    provisional = -1;
    rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &provisional);
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(rc == CLOT_PRO_STORAGE_ERR_WRITE && rc == -7,
          "dir fsync failure in create marker returns WRITE (-7)");
    CHECK(provisional == 0,
          "failed create marker reports no provisional discharge");
    struct stat fsync_absent;
    CHECK(lstat(fsync_marker, &fsync_absent) != 0 && errno == ENOENT,
          "dir fsync failure cleans up own recovery.pending marker");
    char fsync_control[PATH_MAX];
    CHECK(join_path(fsync_control, sizeof(fsync_control), fsync_app,
                    ".control.lock"),
          "join txcreatefsync control lock");
    int fsync_control_fd = open(fsync_control, O_RDWR | O_CLOEXEC);
    CHECK(fsync_control_fd >= 0 &&
          flock(fsync_control_fd, LOCK_EX | LOCK_NB) == 0,
          "dir fsync failure releases .control.lock");
    if (fsync_control_fd >= 0) {
        (void)flock(fsync_control_fd, LOCK_UN);
        (void)close(fsync_control_fd);
    }
}


static void test_begin_tx_cross_marker_revalidation(const char *root) {
    // Finding 1: replace recovery.pending M1 with external M2 during the
    // second create (recovery.discharge.pending). begin_tx must refuse with
    // -30, clean up only its proven-owned provisional discharge marker,
    // release locks, preserve M2, and never adopt M2.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "txrevalidatenew"),
          "join txrevalidatenew");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join txrevalidatenew marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join txrevalidatenew discharge");
    g_replace_marker_skip = 1;
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, marker, sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    int32_t provisional = -1;
    int32_t rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                            &provisional);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    g_replace_marker_skip = 0;
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CONFLICT && rc == -30,
          "cross-marker pending replacement during DISCHARGE_NEW returns -30");
    CHECK(provisional == 0,
          "refused cross-marker DISCHARGE_NEW reports no provisional");
    struct stat absent;
    CHECK(lstat(discharge, &absent) != 0 && errno == ENOENT,
          "proven-owned provisional discharge marker cleaned up");
    CHECK(g_replace_marker_created_valid,
          "cross-marker stage-7 created external M2");
    struct stat m2;
    CHECK(lstat(marker, &m2) == 0 && S_ISREG(m2.st_mode),
          "external M2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          m2.st_dev == g_replace_marker_created.st_dev &&
          m2.st_ino == g_replace_marker_created.st_ino,
          "external M2 keeps exact dev/ino");
    char control[PATH_MAX];
    char dlock[PATH_MAX];
    CHECK(join_path(control, sizeof(control), app, ".control.lock"),
          "join txrevalidatenew control lock");
    CHECK(join_path(dlock, sizeof(dlock), app, ".discharge.lock"),
          "join txrevalidatenew discharge lock");
    int control_fd = open(control, O_RDWR | O_CLOEXEC);
    CHECK(control_fd >= 0 && flock(control_fd, LOCK_EX | LOCK_NB) == 0,
          "cross-marker DISCHARGE_NEW releases .control.lock");
    if (control_fd >= 0) {
        (void)flock(control_fd, LOCK_UN);
        (void)close(control_fd);
    }
    int dlock_fd = open(dlock, O_RDWR | O_CLOEXEC);
    CHECK(dlock_fd >= 0 && flock(dlock_fd, LOCK_EX | LOCK_NB) == 0,
          "cross-marker DISCHARGE_NEW releases .discharge.lock");
    if (dlock_fd >= 0) {
        (void)flock(dlock_fd, LOCK_UN);
        (void)close(dlock_fd);
    }
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "cross-marker M2 not adopted (first clear returns -30)");
    CHECK(clot_pro_recovery_clear() == 0,
          "second deliberate clear removes cross-marker M2");

    // Reverse cross-marker replacement for UPDATE and RELEASE: existing
    // recovery.discharge.pending D1 is replaced with D2 during
    // recovery.pending creation. begin_tx must refuse with -31, clean up only
    // its proven-owned recovery.pending, and preserve external D2.
    for (int index = 0; index < 2; index++) {
        int32_t mode = index == 0 ? CLOT_PRO_TX_DISCHARGE_UPDATE
                                  : CLOT_PRO_TX_DISCHARGE_RELEASE;
        char rev[PATH_MAX];
        char name[64];
        int named = snprintf(name, sizeof(name), "txrevalidateb%d", index);
        CHECK(named > 0 && (size_t)named < sizeof(name),
              "format reverse cross-marker app name");
        CHECK(join_path(rev, sizeof(rev), root, name),
              "join reverse cross-marker app");
        clot_pro_storage_set_test_dir(rev);
        char rmarker[PATH_MAX];
        char rdischarge[PATH_MAX];
        CHECK(join_path(rmarker, sizeof(rmarker), rev, "recovery.pending"),
              "join reverse cross-marker marker");
        CHECK(join_path(rdischarge, sizeof(rdischarge), rev,
                        "recovery.discharge.pending"),
              "join reverse cross-marker discharge");
        CHECK(clot_pro_recovery_discharge_mark() == 0,
              "seed existing discharge marker D1");
        struct stat d1;
        CHECK(lstat(rdischarge, &d1) == 0 && S_ISREG(d1.st_mode),
              "existing D1 present before begin_tx");
        g_replace_marker_skip = 0;
        g_replace_marker_created_valid = false;
        strncpy(g_replace_marker_path, rdischarge,
                sizeof(g_replace_marker_path) - 1u);
        g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
        clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
        provisional = -1;
        rc = clot_pro_recovery_begin_tx(mode, &provisional);
        clot_pro_storage_set_test_lock_hook(NULL);
        g_replace_marker_path[0] = '\0';
        CHECK(rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && rc == -31,
              "replaced existing discharge marker during begin_tx returns -31");
        CHECK(provisional == 0,
              "refused reverse cross-marker begin_tx reports no provisional");
        CHECK(lstat(rmarker, &absent) != 0 && errno == ENOENT,
              "reverse cross-marker cleans proven-owned recovery.pending");
        CHECK(g_replace_marker_created_valid,
              "reverse cross-marker created external D2");
        struct stat d2;
        CHECK(lstat(rdischarge, &d2) == 0 && S_ISREG(d2.st_mode),
              "external D2 remains on disk");
        CHECK(g_replace_marker_created_valid &&
              d2.st_dev == g_replace_marker_created.st_dev &&
              d2.st_ino == g_replace_marker_created.st_ino,
              "external D2 keeps exact dev/ino");
        char rcontrol[PATH_MAX];
        char rdlock[PATH_MAX];
        CHECK(join_path(rcontrol, sizeof(rcontrol), rev, ".control.lock"),
              "join reverse cross-marker control lock");
        CHECK(join_path(rdlock, sizeof(rdlock), rev, ".discharge.lock"),
              "join reverse cross-marker discharge lock");
        int rcontrol_fd = open(rcontrol, O_RDWR | O_CLOEXEC);
        CHECK(rcontrol_fd >= 0 &&
              flock(rcontrol_fd, LOCK_EX | LOCK_NB) == 0,
              "reverse cross-marker releases .control.lock");
        if (rcontrol_fd >= 0) {
            (void)flock(rcontrol_fd, LOCK_UN);
            (void)close(rcontrol_fd);
        }
        int rdlock_fd = open(rdlock, O_RDWR | O_CLOEXEC);
        CHECK(rdlock_fd >= 0 && flock(rdlock_fd, LOCK_EX | LOCK_NB) == 0,
              "reverse cross-marker releases .discharge.lock");
        if (rdlock_fd >= 0) {
            (void)flock(rdlock_fd, LOCK_UN);
            (void)close(rdlock_fd);
        }
        CHECK(clot_pro_recovery_discharge_clear() == 0,
              "cleanup clears reverse cross-marker D2");
    }
}

static void test_discharge_clear_binds_to_tx_identity(const char *root) {
    // Finding 2: external replacement of recovery.discharge.pending between
    // begin_tx(DISCHARGE_RELEASE) and discharge_clear must return -30, keep
    // D2 intact, keep .discharge.lock held, and retain recovery.pending.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "dischargeclearid"),
          "join dischargeclearid");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join dischargeclearid marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join dischargeclearid discharge");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "start active discharge transaction");
    CHECK(provisional == 1, "active discharge marker provisional");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "confirm active discharge keeping obligation and lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "active discharge leaves only discharge obligation");
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &provisional) == 0,
          "release transaction begins with captured discharge identity");
    CHECK(provisional == 0, "release captures existing discharge as non-provisional");
    struct stat pending_inode;
    CHECK(lstat(marker, &pending_inode) == 0 && S_ISREG(pending_inode.st_mode),
          "release transaction creates recovery.pending");
    struct stat d1;
    CHECK(lstat(discharge, &d1) == 0 && S_ISREG(d1.st_mode),
          "release transaction observes D1 on disk");
    CHECK(unlink(discharge) == 0,
          "external writer removes D1 during release transaction");
    const uint8_t empty = 0;
    CHECK(write_bytes(discharge, &empty, 0u, 0600),
          "external writer creates replacement D2");
    struct stat d2;
    CHECK(lstat(discharge, &d2) == 0 && S_ISREG(d2.st_mode) &&
          (d2.st_mode & 0777) == 0600 && d2.st_size == 0 &&
          d2.st_nlink == 1 && d2.st_dev == d1.st_dev &&
          d2.st_ino != d1.st_ino,
          "external D2 is a distinct valid marker identity");
    int32_t clear_rc = clot_pro_recovery_discharge_clear();
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && clear_rc == -30,
          "transaction discharge_clear refuses externally replaced D2 with -30");
    struct stat d2_after;
    CHECK(lstat(discharge, &d2_after) == 0 &&
          d2_after.st_dev == d2.st_dev && d2_after.st_ino == d2.st_ino,
          "external D2 preserved after bound clear refusal");
    int32_t adopt_rc = probe_child_discharge(app, true);
    CHECK(adopt_rc == CLOT_PRO_DISCHARGE_LIVE_FOREIGN && adopt_rc == 2,
          "bound clear refusal keeps .discharge.lock held");
    int32_t end_rc = clot_pro_recovery_end_tx(0, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && end_rc == -31,
          "end_tx(0, 0) after bound clear refusal returns -31");
    struct stat pending_after;
    struct stat d2_kept;
    CHECK(lstat(marker, &pending_after) == 0 &&
          pending_after.st_dev == pending_inode.st_dev &&
          pending_after.st_ino == pending_inode.st_ino,
          "recovery.pending retained with exact inode after clear refusal");
    CHECK(lstat(discharge, &d2_kept) == 0 &&
          d2_kept.st_dev == d2.st_dev && d2_kept.st_ino == d2.st_ino,
          "external D2 retained after end_tx refusal");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup clears retained D2 outside transaction");
    CHECK(clot_pro_recovery_clear() == 0,
          "cleanup clears retained recovery.pending");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "bound clear test cleanup leaves no markers");

    // Standalone clear (outside a transaction) also binds to the marker
    // identity observed before .storage.lock acquisition. An external
    // replacement is preserved and returns -30.
    char standalone[PATH_MAX];
    CHECK(join_path(standalone, sizeof(standalone), root,
                    "dischargeclearstandalone"),
          "join dischargeclearstandalone");
    clot_pro_storage_set_test_dir(standalone);
    char sdischarge[PATH_MAX];
    CHECK(join_path(sdischarge, sizeof(sdischarge), standalone,
                    "recovery.discharge.pending"),
          "join dischargeclearstandalone discharge");
    CHECK(clot_pro_recovery_discharge_mark() == 0,
          "standalone test seeds D1");
    struct stat sd1;
    CHECK(lstat(sdischarge, &sd1) == 0 && S_ISREG(sd1.st_mode),
          "standalone D1 present before clear");
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, sdischarge,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_at_storage_lock_hook);
    int32_t standalone_rc = clot_pro_recovery_discharge_clear();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(standalone_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && standalone_rc == -30,
          "standalone discharge_clear refuses replaced D2 with -30");
    CHECK(g_replace_marker_created_valid,
          "standalone stage-1 replacement created external D2");
    struct stat sd2;
    CHECK(lstat(sdischarge, &sd2) == 0 && S_ISREG(sd2.st_mode),
          "standalone external D2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          sd2.st_dev == g_replace_marker_created.st_dev &&
          sd2.st_ino == g_replace_marker_created.st_ino,
          "standalone external D2 keeps exact dev/ino");
    int32_t standalone_adopt = probe_child_discharge(standalone, true);
    CHECK(standalone_adopt == CLOT_PRO_DISCHARGE_ABANDONED &&
          standalone_adopt == 1,
          "standalone clear refusal releases .discharge.lock (D2 abandoned)");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "standalone cleanup clears D2 after deliberate retry");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "standalone cleanup leaves discharge marker absent");
}

static void test_end_tx_retains_missing_or_replaced_discharge(const char *root) {
    // Finding 3 subcase A: missing discharge marker between DISCHARGE_NEW and
    // end_tx(1, 0) returns -31, leaves recovery.pending on disk, releases
    // .control.lock and keeps .discharge.lock held.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "endtxmissing"),
          "join endtxmissing");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join endtxmissing marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join endtxmissing discharge");
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "missing-obligation discharge transaction begins");
    CHECK(provisional == 1, "missing-obligation discharge marker provisional");
    struct stat pending_inode;
    CHECK(lstat(marker, &pending_inode) == 0 && S_ISREG(pending_inode.st_mode),
          "missing-obligation recovery.pending present before end_tx");
    CHECK(unlink(discharge) == 0,
          "externally remove provisional discharge obligation before end_tx");
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && end_rc == -31,
          "end_tx(1, 0) with missing discharge obligation returns -31");
    struct stat pending_after;
    CHECK(lstat(marker, &pending_after) == 0 &&
          pending_after.st_dev == pending_inode.st_dev &&
          pending_after.st_ino == pending_inode.st_ino,
          "recovery.pending not unlinked when discharge obligation missing");
    char control[PATH_MAX];
    CHECK(join_path(control, sizeof(control), app, ".control.lock"),
          "join missing-obligation control lock");
    int control_fd = open(control, O_RDWR | O_CLOEXEC);
    CHECK(control_fd >= 0 && flock(control_fd, LOCK_EX | LOCK_NB) == 0,
          "missing-obligation end_tx releases .control.lock");
    if (control_fd >= 0) {
        (void)flock(control_fd, LOCK_UN);
        (void)close(control_fd);
    }
    int32_t mark_rc = probe_child_discharge(app, false);
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && mark_rc == -31,
          "missing-obligation end_tx keeps .discharge.lock held");
    CHECK(clot_pro_recovery_clear() ==
              CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "clear refuses while owned discharge obligation marker is missing");
    CHECK(clot_pro_recovery_is_pending() == 1,
          "recovery.pending retained while owned discharge marker missing");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup releases retained .discharge.lock with marker absent");
    CHECK(clot_pro_recovery_clear() == 0,
          "cleanup clears retained recovery.pending after lock release");

    // Finding 3 subcase B: replaced discharge marker between DISCHARGE_NEW and
    // end_tx(1, 0) returns -31 and preserves both recovery.pending and D2.
    char app2[PATH_MAX];
    CHECK(join_path(app2, sizeof(app2), root, "endtxreplaced"),
          "join endtxreplaced");
    clot_pro_storage_set_test_dir(app2);
    char marker2[PATH_MAX];
    char discharge2[PATH_MAX];
    CHECK(join_path(marker2, sizeof(marker2), app2, "recovery.pending"),
          "join endtxreplaced marker");
    CHECK(join_path(discharge2, sizeof(discharge2), app2,
                    "recovery.discharge.pending"),
          "join endtxreplaced discharge");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "replaced-obligation discharge transaction begins");
    CHECK(provisional == 1, "replaced-obligation discharge marker provisional");
    struct stat pending2;
    CHECK(lstat(marker2, &pending2) == 0 && S_ISREG(pending2.st_mode),
          "replaced-obligation recovery.pending present before end_tx");
    struct stat d1;
    CHECK(lstat(discharge2, &d1) == 0 && S_ISREG(d1.st_mode),
          "replaced-obligation D1 present before replacement");
    CHECK(unlink(discharge2) == 0,
          "external writer removes D1 before end_tx");
    const uint8_t empty = 0;
    CHECK(write_bytes(discharge2, &empty, 0u, 0600),
          "external writer creates replacement D2 before end_tx");
    struct stat d2;
    CHECK(lstat(discharge2, &d2) == 0 && S_ISREG(d2.st_mode) &&
          (d2.st_mode & 0777) == 0600 && d2.st_size == 0 &&
          d2.st_nlink == 1 && d2.st_dev == d1.st_dev &&
          d2.st_ino != d1.st_ino,
          "replacement D2 is a distinct valid marker identity");
    end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION && end_rc == -31,
          "end_tx(1, 0) with replaced discharge obligation returns -31");
    struct stat pending2_after;
    struct stat d2_after;
    CHECK(lstat(marker2, &pending2_after) == 0 &&
          pending2_after.st_dev == pending2.st_dev &&
          pending2_after.st_ino == pending2.st_ino,
          "recovery.pending retained with exact inode when discharge replaced");
    CHECK(lstat(discharge2, &d2_after) == 0 &&
          d2_after.st_dev == d2.st_dev && d2_after.st_ino == d2.st_ino,
          "external D2 retained after replaced-obligation end_tx");
    char control2[PATH_MAX];
    CHECK(join_path(control2, sizeof(control2), app2, ".control.lock"),
          "join replaced-obligation control lock");
    int control2_fd = open(control2, O_RDWR | O_CLOEXEC);
    CHECK(control2_fd >= 0 && flock(control2_fd, LOCK_EX | LOCK_NB) == 0,
          "replaced-obligation end_tx releases .control.lock");
    if (control2_fd >= 0) {
        (void)flock(control2_fd, LOCK_UN);
        (void)close(control2_fd);
    }
    int32_t adopt_rc = probe_child_discharge(app2, true);
    CHECK(adopt_rc == CLOT_PRO_DISCHARGE_LIVE_FOREIGN && adopt_rc == 2,
          "replaced-obligation end_tx keeps .discharge.lock held");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "cleanup clears retained replacement D2");
    CHECK(clot_pro_recovery_clear() == 0,
          "cleanup clears retained recovery.pending after replaced obligation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "end_tx obligation test cleanup leaves no markers");
}

static void test_unverified_discharge_marker_preserves_recovery_pending(
    const char *root) {
    // A locally known discharge obligation whose provisional marker vanished
    // before end_tx(1, 0) returns -31 must keep recovery.pending on disk. If
    // recovery_discharge_mark() then fails, a restarted process must still
    // observe the pending recovery marker.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "unverifieddischarge"),
          "join unverifieddischarge");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join unverifieddischarge marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join unverifieddischarge discharge");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "unverified discharge transaction begins");
    CHECK(provisional == 1, "unverified discharge marker provisional");
    struct stat pending_before;
    CHECK(lstat(marker, &pending_before) == 0 &&
          S_ISREG(pending_before.st_mode),
          "recovery.pending present before marker loss");
    CHECK(unlink(discharge) == 0,
          "remove provisional discharge marker before end_tx");
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          end_rc == -31,
          "end_tx(1, 0) with vanished discharge marker returns -31");
    struct stat pending_after_end;
    CHECK(lstat(marker, &pending_after_end) == 0 &&
          pending_after_end.st_dev == pending_before.st_dev &&
          pending_after_end.st_ino == pending_before.st_ino,
          "recovery.pending retained after -31 end_tx");

    clot_pro_storage_set_test_fail_dir_fsync(1);
    int32_t mark_rc = clot_pro_recovery_discharge_mark();
    clot_pro_storage_set_test_fail_dir_fsync(0);
    CHECK(mark_rc != 0,
          "recovery_discharge_mark fails with injected dir fsync failure");
    struct stat pending_after_mark;
    CHECK(lstat(marker, &pending_after_mark) == 0 &&
          pending_after_mark.st_dev == pending_before.st_dev &&
          pending_after_mark.st_ino == pending_before.st_ino,
          "recovery.pending untouched after failed discharge marker mark");

    // Simulate process exit dropping retained lock descriptors without
    // touching any durable marker files, then verify a restarted process sees
    // the still-pending recovery marker.
    clot_pro_storage_set_test_dir(app);
    int results[2];
    CHECK(pipe(results) == 0, "create unverified restart result pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork unverified restart process");
    if (pid == 0) {
        (void)close(results[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t observed = clot_pro_recovery_state();
        ssize_t wrote = write(results[1], &observed, sizeof(observed));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t observed = -1;
    ssize_t got = read(results[0], &observed, sizeof(observed));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    CHECK(pid > 0 && waitpid(pid, &status, 0) == pid &&
          WIFEXITED(status) && WEXITSTATUS(status) == 0 &&
          got == (ssize_t)sizeof(observed),
          "unverified restart child exited cleanly");
    CHECK(observed == 1,
          "restarted process observes recovery.pending after failed republish");
    struct stat pending_final;
    CHECK(lstat(marker, &pending_final) == 0 &&
          pending_final.st_dev == pending_before.st_dev &&
          pending_final.st_ino == pending_before.st_ino,
          "recovery.pending retains exact identity through restart probe");
}

static void test_end_tx_revalidates_pending_after_provisional_retire(
    const char *root) {
    // Finding 2: an external replacement of recovery.pending during the
    // provisional discharge marker unlink/fsync window must be detected by
    // the post-retire revalidation and preserved (never unlinked).
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "endtxstage8"),
          "join endtxstage8");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join endtxstage8 marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join endtxstage8 discharge");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "stage-8 discharge transaction begins");
    CHECK(provisional == 1, "stage-8 discharge marker provisional");
    struct stat m1;
    CHECK(lstat(marker, &m1) == 0 && S_ISREG(m1.st_mode),
          "stage-8 M1 present before end_tx");

    g_replace_marker_skip = 0;
    g_replace_marker_created_valid = false;
    strncpy(g_replace_marker_path, marker,
            sizeof(g_replace_marker_path) - 1u);
    g_replace_marker_path[sizeof(g_replace_marker_path) - 1u] = '\0';
    clot_pro_storage_set_test_lock_hook(replace_after_create_hook);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 1);
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_marker_path[0] = '\0';
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_CONFLICT && end_rc == -30,
          "end_tx(1, 1) after stage-8 pending replacement returns -30");

    struct stat discharge_absent;
    CHECK(lstat(discharge, &discharge_absent) != 0 && errno == ENOENT,
          "provisional recovery.discharge.pending retired before refusal");
    char dlock[PATH_MAX];
    CHECK(join_path(dlock, sizeof(dlock), app, ".discharge.lock"),
          "join endtxstage8 discharge lock");
    int dlock_fd = open(dlock, O_RDWR | O_CLOEXEC);
    CHECK(dlock_fd >= 0 && flock(dlock_fd, LOCK_EX | LOCK_NB) == 0,
          "stage-8 refusal releases .discharge.lock");
    if (dlock_fd >= 0) {
        (void)flock(dlock_fd, LOCK_UN);
        (void)close(dlock_fd);
    }
    CHECK(g_replace_marker_created_valid,
          "stage-8 replacement created external M2");
    struct stat m2;
    CHECK(lstat(marker, &m2) == 0 && S_ISREG(m2.st_mode),
          "stage-8 external M2 remains on disk");
    CHECK(g_replace_marker_created_valid &&
          m2.st_dev == g_replace_marker_created.st_dev &&
          m2.st_ino == g_replace_marker_created.st_ino,
          "stage-8 external M2 keeps exact dev/ino");
    CHECK(clot_pro_recovery_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "stage-8 external M2 not adopted (first clear returns -30)");
    CHECK(clot_pro_recovery_clear() == 0,
          "stage-8 second deliberate clear removes external M2");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "stage-8 cleanup leaves recovery.pending absent");
}

static void test_discharge_lock_replacement_split_brain(const char *root) {
    // Finding 3: replacing .discharge.lock while Process A still holds the
    // stale descriptor must prevent Process A from acting on the old inode
    // while Process B exclusively owns the replacement lock and marker.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "dischargelockreplace"),
          "join dischargelockreplace");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    char dlock[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join dischargelockreplace marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join dischargelockreplace discharge");
    CHECK(join_path(dlock, sizeof(dlock), app, ".discharge.lock"),
          "join dischargelockreplace discharge lock");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0,
          "split-brain activation transaction begins");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "split-brain activation retains obligation and lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "split-brain activation leaves only discharge obligation");
    struct stat old_lock;
    CHECK(lstat(dlock, &old_lock) == 0 && S_ISREG(old_lock.st_mode),
          "split-brain original .discharge.lock present");
    CHECK(unlink(dlock) == 0,
          "external unlink of Process A .discharge.lock");
    const uint8_t empty = 0;
    CHECK(write_bytes(dlock, &empty, 0u, 0600),
          "external creation of replacement .discharge.lock");
    struct stat new_lock;
    CHECK(lstat(dlock, &new_lock) == 0 && S_ISREG(new_lock.st_mode) &&
          (new_lock.st_mode & 0777) == 0600 && new_lock.st_ino != old_lock.st_ino,
          "replacement .discharge.lock is a distinct hardened inode");
    struct stat marker_before;
    CHECK(lstat(discharge, &marker_before) == 0 &&
          S_ISREG(marker_before.st_mode),
          "split-brain discharge marker present before contender");

    int ready_pipe[2];
    int go_pipe[2];
    int result_pipe[2];
    CHECK(pipe(ready_pipe) == 0 && pipe(go_pipe) == 0 &&
          pipe(result_pipe) == 0,
          "create split-brain process pipes");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork split-brain Process B");
    if (pid == 0) {
        (void)close(ready_pipe[0]);
        (void)close(go_pipe[1]);
        (void)close(result_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(ready_pipe[1], &adopt_rc, sizeof(adopt_rc));
        (void)wrote;
        char token = 0;
        while (read(go_pipe[0], &token, 1u) < 0 && errno == EINTR) {}
        int32_t prov_b = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_DISCHARGE_RELEASE, &prov_b);
        int32_t clear_rc = begin_rc == 0
            ? clot_pro_recovery_discharge_clear() : -99;
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : -99;
        int32_t outcome[4] = { adopt_rc, begin_rc, clear_rc, end_rc };
        wrote = write(result_pipe[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(ready_pipe[1]);
    (void)close(go_pipe[0]);
    (void)close(result_pipe[1]);
    int32_t adopt_ready = -1;
    ssize_t got_ready = read(ready_pipe[0], &adopt_ready, sizeof(adopt_ready));
    CHECK(got_ready == (ssize_t)sizeof(adopt_ready) &&
          adopt_ready == CLOT_PRO_DISCHARGE_ABANDONED && adopt_ready == 1,
          "split-brain Process B adopts replacement lock");

    // Process A still holds the stale unlinked descriptor; every ownership
    // check must fail closed or classify Process B as the live owner.
    int32_t prov_a = -1;
    int32_t begin_a = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &prov_a);
    CHECK(begin_a == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          begin_a == -31,
          "stale owner begin_tx refuses split-brain release with -31");
    int32_t clear_a = clot_pro_recovery_discharge_clear();
    CHECK(clear_a == CLOT_PRO_STORAGE_ERR_CONFLICT && clear_a == -30,
          "stale owner discharge_clear refuses with -30");
    int32_t adopt_a = clot_pro_recovery_discharge_adopt();
    CHECK(adopt_a == CLOT_PRO_DISCHARGE_LIVE_FOREIGN && adopt_a == 2,
          "stale owner adopt classifies replacement holder as LIVE_FOREIGN");
    struct stat marker_after_a;
    CHECK(lstat(discharge, &marker_after_a) == 0 &&
          marker_after_a.st_dev == marker_before.st_dev &&
          marker_after_a.st_ino == marker_before.st_ino,
          "stale owner refusals preserve Process B discharge marker");

    char token = 'G';
    ssize_t wrote_go = write(go_pipe[1], &token, 1u);
    (void)wrote_go;
    (void)close(go_pipe[1]);
    int32_t outcome[4] = { -1, -1, -1, -1 };
    ssize_t got_outcome = read(result_pipe[0], outcome, sizeof(outcome));
    (void)close(result_pipe[0]);
    int status = 0;
    CHECK(pid > 0 && waitpid(pid, &status, 0) == pid &&
          WIFEXITED(status) && WEXITSTATUS(status) == 0 &&
          got_outcome == (ssize_t)sizeof(outcome),
          "split-brain Process B exited cleanly with results");
    CHECK(outcome[0] == CLOT_PRO_DISCHARGE_ABANDONED &&
          outcome[1] == 0 && outcome[2] == 0 && outcome[3] == 0,
          "Process B completes clean release transaction on replacement lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "split-brain cleanup leaves no markers");

    // The former owner must never resurrect the discharge marker retired by
    // Process B. Its retained lock was proven replaced, so publication refuses
    // with \u2013\u2013 CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST (-32).
    int32_t mark_lost = clot_pro_recovery_discharge_mark();
    CHECK(mark_lost == CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST && mark_lost == -32,
          "stale owner discharge_mark fails with -32 after replacement retired");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0,
          "stale owner did not resurrect retired discharge marker");
    struct stat retired;
    CHECK(lstat(discharge, &retired) != 0 && errno == ENOENT,
          "retired discharge marker stays absent after -32 mark");
    int32_t repeat_mark = clot_pro_recovery_discharge_mark();
    CHECK(repeat_mark == CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST &&
          repeat_mark == -32,
          "repeated stale owner discharge_mark still refuses with -32");
    CHECK(lstat(discharge, &retired) != 0 && errno == ENOENT,
          "repeated -32 mark leaves retired discharge marker absent");

    // A fresh process must not be blocked by any phantom discharge marker.
    int ord_pipe[2];
    CHECK(pipe(ord_pipe) == 0, "create split-brain ordinary tx pipe");
    pid_t ord_pid = fork();
    CHECK(ord_pid >= 0, "fork split-brain ordinary tx child");
    if (ord_pid == 0) {
        (void)close(ord_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t prov = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_ORDINARY, &prov);
        int32_t end_rc = begin_rc == 0 ? clot_pro_recovery_end_tx(1, 0) : -99;
        int32_t pair[2] = { begin_rc, end_rc };
        ssize_t wrote = write(ord_pipe[1], pair, sizeof(pair));
        (void)wrote;
        (void)close(ord_pipe[1]);
        _exit(0);
    }
    (void)close(ord_pipe[1]);
    int32_t pair[2] = { -99, -99 };
    ssize_t got_pair = read(ord_pipe[0], pair, sizeof(pair));
    (void)close(ord_pipe[0]);
    int ord_status = 0;
    CHECK(ord_pid > 0 && waitpid(ord_pid, &ord_status, 0) == ord_pid &&
          WIFEXITED(ord_status) && WEXITSTATUS(ord_status) == 0 &&
          got_pair == (ssize_t)sizeof(pair),
          "split-brain ordinary tx child exited cleanly");
    CHECK(pair[0] == 0 && pair[1] == 0,
          "fresh process ordinary transaction is not blocked by phantom discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "split-brain ordinary tx leaves no markers");
}

static void test_replaced_tx_locks_fail_closed_in_end_tx_and_clear(
    const char *root) {
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "replacedtxlocks"),
          "join replacedtxlocks");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    char control_lock[PATH_MAX];
    char discharge_lock[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join replacedtxlocks marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join replacedtxlocks discharge");
    CHECK(join_path(control_lock, sizeof(control_lock), app, ".control.lock"),
          "join replacedtxlocks control lock");
    CHECK(join_path(discharge_lock, sizeof(discharge_lock), app,
                    ".discharge.lock"),
          "join replacedtxlocks discharge lock");

    // 1. Replaced .discharge.lock during a NEW discharge transaction causes
    // end_tx(1, 1) to fail closed with -31 while preserving both markers.
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "NEW tx starts for replaced discharge lock check");
    CHECK(unlink(discharge_lock) == 0, "unlink discharge lock during NEW tx");
    int repl_fd = open(discharge_lock, O_WRONLY | O_CREAT | O_EXCL, 0600);
    CHECK(repl_fd >= 0 && close(repl_fd) == 0,
          "replace discharge lock during NEW tx");
    CHECK(clot_pro_recovery_end_tx(1, 1) ==
              CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "end_tx(1, 1) refuses with -31 when .discharge.lock was replaced");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "both markers preserved after end_tx(1, 1) discharge-lock loss");

    // Clean up case 1 cleanly via adopt + discharge_clear + state + clear.
    CHECK(clot_pro_recovery_discharge_adopt() == CLOT_PRO_DISCHARGE_ABANDONED,
          "adopt cleans up case 1");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "discharge clear cleans up case 1");
    CHECK(clot_pro_recovery_state() == 1, "observe marker for case 1 cleanup");
    CHECK(clot_pro_recovery_clear() == 0, "clear marker for case 1 cleanup");

    // 2. Replaced .control.lock during a live discharge transaction causes
    // discharge_clear() and end_tx(1, 0) to fail closed with -30 while
    // preserving both markers.
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "NEW tx starts for replaced control lock check");
    CHECK(unlink(control_lock) == 0, "unlink control lock during live tx");
    int ctrl_fd = open(control_lock, O_WRONLY | O_CREAT | O_EXCL, 0600);
    CHECK(ctrl_fd >= 0 && close(ctrl_fd) == 0,
          "replace control lock during live tx");
    CHECK(clot_pro_recovery_discharge_clear() == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "discharge_clear refuses with -30 when live .control.lock was replaced");
    CHECK(clot_pro_recovery_end_tx(1, 0) == CLOT_PRO_STORAGE_ERR_CONFLICT,
          "end_tx(1, 0) refuses with -30 when live .control.lock was replaced");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "both markers preserved after .control.lock replacement");

    // Clean up case 2 cleanly.
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "discharge clear cleans up case 2 after tx ended");
    CHECK(clot_pro_recovery_state() == 1, "observe marker for case 2 cleanup");
    CHECK(clot_pro_recovery_clear() == 0, "clear marker for case 2 cleanup");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "replaced tx locks test leaves no markers");
}

static void test_owned_discharge_missing_or_replaced_blocks_recovery_clear(
    const char *root) {
    // Finding 1: after adopt() (which records the exact validated discharge
    // obligation identity), an external removal or replacement of
    // recovery.discharge.pending between adopt() and recovery_clear()'s
    // .storage.lock critical section must refuse acknowledgment with -31 and
    // preserve recovery.pending for restart recovery.
    const char *names[2] = { "clearownedmissing", "clearownedreplaced" };
    for (int variant = 0; variant < 2; variant++) {
        char app[PATH_MAX];
        CHECK(join_path(app, sizeof(app), root, names[variant]),
              "join clearowned app");
        clot_pro_storage_set_test_dir(app);
        char marker[PATH_MAX];
        char discharge[PATH_MAX];
        CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
              "join clearowned marker");
        CHECK(join_path(discharge, sizeof(discharge), app,
                        "recovery.discharge.pending"),
              "join clearowned discharge");

        int32_t provisional = -1;
        CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                         &provisional) == 0 &&
              provisional == 1,
              "clearowned NEW tx creates both markers");
        CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
              "clearowned retain-only end_tx keeps both markers");
        struct stat marker_before;
        CHECK(lstat(marker, &marker_before) == 0 &&
              S_ISREG(marker_before.st_mode),
              "clearowned initial recovery.pending present");
        struct stat discharge_before;
        CHECK(lstat(discharge, &discharge_before) == 0 &&
              S_ISREG(discharge_before.st_mode),
              "clearowned initial discharge marker present");

        // Simulate restart: drop the process-lifetime lock and observations
        // while leaving both durable markers on disk.
        clot_pro_storage_set_test_dir(app);
        CHECK(clot_pro_recovery_discharge_adopt() ==
                  CLOT_PRO_DISCHARGE_ABANDONED,
              "clearowned adopt returns ABANDONED after restart");
        CHECK(clot_pro_recovery_state() == 1,
              "clearowned state observes recovery.pending");

        g_stage5_discharge_replace = (variant == 1);
        snprintf(g_stage5_discharge_path, sizeof(g_stage5_discharge_path),
                 "%s", discharge);
        clot_pro_storage_set_test_lock_hook(mutate_discharge_stage5_hook);
        int32_t clear_rc = clot_pro_recovery_clear();
        clot_pro_storage_set_test_lock_hook(NULL);
        g_stage5_discharge_path[0] = '\0';
        g_stage5_discharge_replace = false;
        CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
              clear_rc == -31,
              "clear refuses with -31 when owned discharge marker vanishes at stage 5");
        struct stat marker_after;
        CHECK(lstat(marker, &marker_after) == 0 &&
              marker_after.st_dev == marker_before.st_dev &&
              marker_after.st_ino == marker_before.st_ino,
              "recovery.pending preserved with exact identity after -31 clear");
        if (variant == 1) {
            struct stat replacement;
            CHECK(lstat(discharge, &replacement) == 0 &&
                  replacement.st_dev == discharge_before.st_dev &&
                  replacement.st_ino != discharge_before.st_ino,
                  "external replacement discharge marker preserved after -31 clear");
        } else {
            struct stat removed;
            CHECK(lstat(discharge, &removed) != 0 && errno == ENOENT,
                  "removed discharge marker stays absent after -31 clear");
        }

        // Simulate restart and confirm recovery.pending is still visible to a
        // fresh process (child) after the refused acknowledgment.
        clot_pro_storage_set_test_dir(app);
        int results[2];
        CHECK(pipe(results) == 0, "create clearowned restart pipe");
        pid_t pid = fork();
        CHECK(pid >= 0, "fork clearowned restart child");
        if (pid == 0) {
            (void)close(results[0]);
            clot_pro_storage_set_test_dir(app);
            int32_t observed = clot_pro_recovery_state();
            ssize_t wrote = write(results[1], &observed, sizeof(observed));
            (void)wrote;
            (void)close(results[1]);
            _exit(0);
        }
        (void)close(results[1]);
        int32_t observed = -1;
        ssize_t got = read(results[0], &observed, sizeof(observed));
        (void)got;
        (void)close(results[0]);
        int status = 0;
        CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
              WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(observed),
              "clearowned restart child exited cleanly");
        CHECK(observed == 1,
              "restarted process still observes recovery.pending after -31 clear");

        // Cleanup remaining markers with the restarted (lock-free) state.
        CHECK(clot_pro_recovery_discharge_clear() == 0,
              "cleanup clears discharge marker after refused clear");
        CHECK(clot_pro_recovery_state() == 1,
              "cleanup observes remaining recovery.pending");
        CHECK(clot_pro_recovery_clear() == 0,
              "cleanup clears recovery.pending after obligation check removed");
    }
}

static void test_retained_discharge_missing_app_dir_fails_closed(
    const char *root) {
    // Finding 1: a renamed-away app directory must not bypass retained
    // discharge ownership during recovery_clear() or discharge_mark().
    char app[PATH_MAX];
    char moved[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "missingappdir"),
          "join missingappdir app");
    CHECK(join_path(moved, sizeof(moved), root, "missingappdir-moved"),
          "join missingappdir moved");
    clot_pro_storage_set_test_dir(app);
    char marker[PATH_MAX];
    char discharge[PATH_MAX];
    CHECK(join_path(marker, sizeof(marker), app, "recovery.pending"),
          "join missingappdir marker");
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join missingappdir discharge");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "missingappdir NEW tx creates both markers");
    CHECK(clot_pro_recovery_end_tx(0, 0) == 0,
          "missingappdir retain-only end_tx keeps both markers");
    struct stat marker_before;
    CHECK(lstat(marker, &marker_before) == 0 && S_ISREG(marker_before.st_mode),
          "missingappdir recovery.pending present before restart");

    // Simulate restart: drop the process-lifetime lock and observations while
    // leaving both durable markers on disk.
    clot_pro_storage_set_test_dir(app);
    int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
    CHECK(adopt_rc == CLOT_PRO_DISCHARGE_ABANDONED && adopt_rc == 1,
          "missingappdir adopt returns ABANDONED after restart");
    CHECK(clot_pro_recovery_state() == 1,
          "missingappdir state observes recovery.pending");

    CHECK(rename(app, moved) == 0, "missingappdir rename app dir away");
    struct stat absent;
    int32_t clear_rc = clot_pro_recovery_clear();
    CHECK(clear_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          clear_rc == -31,
          "recovery clear fails closed with -31 when retained app dir vanished");
    CHECK(lstat(app, &absent) != 0 && errno == ENOENT,
          "recovery clear did not recreate vanished app directory");
    int32_t mark_rc = clot_pro_recovery_discharge_mark();
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          mark_rc == -31,
          "discharge mark fails closed with -31 when retained app dir vanished");
    CHECK(lstat(app, &absent) != 0 && errno == ENOENT,
          "discharge mark did not recreate vanished app directory");
    CHECK(clot_pro_recovery_discharge_clear() == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "discharge clear fails closed with -31 when retained app dir vanished");
    int32_t repeat_clear = clot_pro_recovery_clear();
    CHECK(repeat_clear == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          repeat_clear == -31,
          "repeated recovery clear still fails closed with -31");

    int32_t release_prov_probe = -1;
    int32_t begin_rc = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &release_prov_probe);
    CHECK(begin_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          begin_rc == -31 && release_prov_probe == 0,
          "begin_tx fails closed with -31 when retained app dir vanished");
    CHECK(lstat(app, &absent) != 0 && errno == ENOENT,
          "begin_tx did not recreate vanished app directory");
    int32_t recovery_mark_rc = clot_pro_recovery_mark();
    CHECK(recovery_mark_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          recovery_mark_rc == -31,
          "recovery mark fails closed with -31 when retained app dir vanished");
    CHECK(lstat(app, &absent) != 0 && errno == ENOENT,
          "recovery mark did not recreate vanished app directory");
    int32_t recovery_state_rc = clot_pro_recovery_state();
    CHECK(recovery_state_rc == CLOT_PRO_RECOVERY_ERROR &&
          recovery_state_rc == -1,
          "recovery state returns ERROR when retained app dir vanished");
    int32_t discharge_state_rc = clot_pro_recovery_discharge_state();
    CHECK(discharge_state_rc == CLOT_PRO_DISCHARGE_ERROR &&
          discharge_state_rc == -1,
          "discharge state returns ERROR when retained app dir vanished");
    int32_t discharge_adopt_rc = clot_pro_recovery_discharge_adopt();
    CHECK(discharge_adopt_rc == CLOT_PRO_DISCHARGE_ERROR &&
          discharge_adopt_rc == -1,
          "discharge adopt returns ERROR when retained app dir vanished");
    CHECK(lstat(app, &absent) != 0 && errno == ENOENT,
          "probing recovery paths did not recreate vanished app directory");

    CHECK(rename(moved, app) == 0, "missingappdir restore app dir");
    int32_t restored_mark = clot_pro_recovery_discharge_mark();
    CHECK(restored_mark == 0,
          "discharge mark succeeds after restore with ownership preserved (not -32)");
    CHECK(clot_pro_recovery_clear() == 0,
          "recovery clear succeeds after app dir restored");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "recovery.pending cleared after app dir restored");
    struct stat discharge_after;
    CHECK(lstat(discharge, &discharge_after) == 0 &&
          S_ISREG(discharge_after.st_mode),
          "recovery.discharge.pending remains intact after restored clear");
    int32_t release_prov = -1;
    int32_t release_begin = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &release_prov);
    int32_t release_clear = release_begin == 0
        ? clot_pro_recovery_discharge_clear() : -99;
    int32_t release_end = release_begin == 0
        ? clot_pro_recovery_end_tx(1, 0) : -99;
    CHECK(release_begin == 0 && release_prov == 0 &&
          release_clear == 0 && release_end == 0,
          "complete DISCHARGE_RELEASE succeeds after restored app dir");
    CHECK(clot_pro_recovery_discharge_is_pending() == 0 &&
          clot_pro_recovery_is_pending() == 0,
          "missingappdir cleanup leaves no markers");
}

static void test_discharge_mark_lock_replacement_during_publication(
    const char *root) {
    // Finding 2: Process A validates .discharge.lock, then pauses before
    // .storage.lock while Process B replaces the lock, adopts the replacement
    // and completes a verified release. Process A must revalidate ownership
    // under .storage.lock and refuse with -32 without resurrecting the retired
    // recovery.discharge.pending marker.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "replacemarkpub"),
          "join replacemarkpub app");
    clot_pro_storage_set_test_dir(app);
    char discharge[PATH_MAX];
    char dlock[PATH_MAX];
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join replacemarkpub discharge");
    CHECK(join_path(dlock, sizeof(dlock), app, ".discharge.lock"),
          "join replacemarkpub discharge lock");

    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "replacemarkpub NEW tx begins");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "replacemarkpub activation retains discharge obligation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "replacemarkpub only discharge obligation marker remains");

    snprintf(g_replace_discharge_lock_path,
             sizeof(g_replace_discharge_lock_path), "%s", dlock);
    snprintf(g_replace_discharge_app_dir,
             sizeof(g_replace_discharge_app_dir), "%s", app);
    for (int i = 0; i < 4; i++) {
        g_replace_discharge_outcome[i] = -99;
    }
    g_replace_discharge_stage1_ran = false;
    g_replace_discharge_stage1_armed = true;
    clot_pro_storage_set_test_lock_hook(replace_discharge_stage1_hook);
    int32_t mark_rc = clot_pro_recovery_discharge_mark();
    clot_pro_storage_set_test_lock_hook(NULL);
    g_replace_discharge_stage1_armed = false;
    g_replace_discharge_lock_path[0] = '\0';
    g_replace_discharge_app_dir[0] = '\0';

    CHECK(g_replace_discharge_stage1_ran,
          "replacemarkpub stage-1 hook fired");
    CHECK(g_replace_discharge_outcome[0] == CLOT_PRO_DISCHARGE_ABANDONED &&
          g_replace_discharge_outcome[1] == 0 &&
          g_replace_discharge_outcome[2] == 0 &&
          g_replace_discharge_outcome[3] == 0,
          "Process B adopts replacement lock and completes verified release");
    CHECK(mark_rc == CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST &&
          mark_rc == -32,
          "stale owner discharge_mark refuses with -32 after under-lock revalidation");
    struct stat retired;
    CHECK(lstat(discharge, &retired) != 0 && errno == ENOENT,
          "retired discharge marker remains absent after refused publication");
    int32_t repeat_mark = clot_pro_recovery_discharge_mark();
    CHECK(repeat_mark == CLOT_PRO_STORAGE_ERR_DISCHARGE_LOST &&
          repeat_mark == -32,
          "repeated stale owner discharge_mark still refuses with -32");
    CHECK(lstat(discharge, &retired) != 0 && errno == ENOENT,
          "repeated -32 mark leaves retired discharge marker absent");

    // A fresh process's ordinary transaction succeeds cleanly afterward.
    int ord_pipe[2];
    CHECK(pipe(ord_pipe) == 0, "create replacemarkpub ordinary tx pipe");
    pid_t ord_pid = fork();
    CHECK(ord_pid >= 0, "fork replacemarkpub ordinary tx child");
    if (ord_pid == 0) {
        (void)close(ord_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t prov = -1;
        int32_t begin_rc = clot_pro_recovery_begin_tx(
            CLOT_PRO_TX_ORDINARY, &prov);
        int32_t end_rc = begin_rc == 0
            ? clot_pro_recovery_end_tx(1, 0) : -99;
        int32_t pair[2] = { begin_rc, end_rc };
        ssize_t wrote = write(ord_pipe[1], pair, sizeof(pair));
        (void)wrote;
        (void)close(ord_pipe[1]);
        _exit(0);
    }
    (void)close(ord_pipe[1]);
    int32_t pair[2] = { -99, -99 };
    ssize_t got_pair = read(ord_pipe[0], pair, sizeof(pair));
    (void)close(ord_pipe[0]);
    int ord_status = 0;
    CHECK(ord_pid > 0 && waitpid(ord_pid, &ord_status, 0) == ord_pid &&
          WIFEXITED(ord_status) && WEXITSTATUS(ord_status) == 0 &&
          got_pair == (ssize_t)sizeof(pair),
          "replacemarkpub ordinary tx child exited cleanly");
    CHECK(pair[0] == 0 && pair[1] == 0,
          "fresh process ordinary transaction succeeds after refused publication");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "replacemarkpub leaves no markers");
}

static void test_transient_lock_metadata_failure_preserves_discharge_lock(
    const char *root) {
    // Finding 2: transient metadata failures while validating the retained
    // .discharge.lock must fail closed without releasing the live kernel
    // flock, so a concurrent process still classifies this process as the
    // live foreign owner until the obligation is legitimately released.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "transientlockfstat"),
          "join transientlockfstat");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 &&
          provisional == 1,
          "transient fstat NEW tx begins");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "transient fstat NEW tx retains discharge lock");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "transient fstat obligation marker retained");

    clot_pro_storage_set_test_fail_dir_fstat(1);
    int32_t mark_rc = clot_pro_recovery_discharge_mark();
    CHECK(mark_rc != 0 && mark_rc < 0,
          "discharge_mark fails closed on transient dir fstat failure");

    clot_pro_storage_set_test_fail_dir_fstat(1);
    int32_t state_rc = clot_pro_recovery_discharge_state();
    CHECK(state_rc == CLOT_PRO_DISCHARGE_ERROR,
          "discharge_state returns ERROR on transient dir fstat failure");

    clot_pro_storage_set_test_fail_dir_fstat(1);
    int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
    CHECK(adopt_rc == CLOT_PRO_DISCHARGE_ERROR,
          "discharge_adopt returns ERROR on transient dir fstat failure");

    int results[2];
    CHECK(pipe(results) == 0, "create transient fstat foreign pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork transient fstat foreign process");
    if (pid == 0) {
        (void)close(results[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t child_state = clot_pro_recovery_discharge_state();
        int32_t child_adopt = clot_pro_recovery_discharge_adopt();
        int32_t outcome[2] = { child_state, child_adopt };
        ssize_t wrote = write(results[1], outcome, sizeof(outcome));
        (void)wrote;
        (void)close(results[1]);
        _exit(0);
    }
    (void)close(results[1]);
    int32_t outcome[2] = { -99, -99 };
    ssize_t got = read(results[0], outcome, sizeof(outcome));
    (void)got;
    (void)close(results[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(outcome),
          "transient fstat foreign child exited cleanly");
    CHECK(outcome[0] == CLOT_PRO_DISCHARGE_LIVE_FOREIGN &&
          outcome[1] == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "foreign process still classifies live owner after transient metadata failure");

    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &provisional) == 0 &&
          provisional == 0,
          "transient fstat owner starts release transaction");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "transient fstat owner clears discharge marker");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "transient fstat owner completes clean release");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "transient fstat release leaves no markers");
}

static void test_failsafe_discharge_release_storage_failure(
    const char *root) {
    // Disk-full / directory-fsync failure at release preflight must keep the
    // durable discharge obligation marker and .discharge.lock intact so the
    // surface can still stop hardware discharge fail-safe and recover later.
    char app[PATH_MAX];
    CHECK(join_path(app, sizeof(app), root, "failsafedischarge"),
          "join failsafedischarge");
    clot_pro_storage_set_test_dir(app);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW, &provisional) == 0 &&
          provisional == 1,
          "failsafe NEW tx establishes discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "failsafe NEW tx retains discharge obligation after clean end_tx");
    CHECK(clot_pro_recovery_is_pending() == 0,
          "failsafe transient marker cleared after NEW tx");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "failsafe discharge obligation marker present on disk");
    char discharge[PATH_MAX];
    CHECK(join_path(discharge, sizeof(discharge), app,
                    "recovery.discharge.pending"),
          "join failsafe discharge marker");
    struct stat before;
    CHECK(lstat(discharge, &before) == 0 && S_ISREG(before.st_mode),
          "failsafe discharge marker file exists");

    clot_pro_storage_set_test_fail_dir_fsync(-1);
    provisional = -1;
    int32_t begin_rc = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &provisional);
    CHECK(begin_rc < 0 && begin_rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          begin_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "failsafe release preflight fails with local storage error under -1 fsync");
    CHECK(provisional == 0,
          "failed failsafe release preflight reports no provisional marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "failsafe discharge marker remains on disk after failed preflight");
    struct stat after;
    CHECK(lstat(discharge, &after) == 0 && after.st_dev == before.st_dev &&
          after.st_ino == before.st_ino,
          "failsafe discharge marker identity preserved after failed preflight");

    // The retained .discharge.lock is still held by this process: a child
    // contender classifies the live owner as foreign.
    int result_pipe[2];
    CHECK(pipe(result_pipe) == 0, "failsafe lock probe pipe");
    pid_t pid = fork();
    CHECK(pid >= 0, "fork failsafe lock probe child");
    if (pid == 0) {
        (void)close(result_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result_pipe[1], &adopt_rc, sizeof(adopt_rc));
        (void)wrote;
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(result_pipe[1]);
    int32_t adopt_rc = -99;
    ssize_t got = read(result_pipe[0], &adopt_rc, sizeof(adopt_rc));
    (void)close(result_pipe[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(adopt_rc),
          "failsafe lock probe child exited cleanly");
    CHECK(adopt_rc == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "failsafe failed preflight retains .discharge.lock ownership");

    int32_t clear_rc = clot_pro_recovery_discharge_clear();
    CHECK(clear_rc < 0,
          "failsafe discharge clear fails under persistent -1 fsync");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "failsafe discharge marker restored on disk for restart protection");

    clot_pro_storage_set_test_fail_dir_fsync(0);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &provisional) == 0 && provisional == 0,
          "failsafe verified release transaction begins after storage recovers");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "failsafe verified discharge clear succeeds after storage recovers");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "failsafe verified release completes cleanly after storage recovers");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "failsafe release leaves no durable markers after recovery");
}

static int g_marker_check_hook_calls = 0;
static void fail_second_marker_check_hook(int32_t stage) {
    if (stage == 9) {
        g_marker_check_hook_calls++;
        if (g_marker_check_hook_calls == 2) {
            clot_pro_storage_set_test_fail_marker_fstatat(1);
        }
    }
}

static int32_t probe_child_adopt(const char *app) {
    int result_pipe[2];
    if (pipe(result_pipe) != 0) return -99;
    pid_t pid = fork();
    if (pid < 0) {
        (void)close(result_pipe[0]);
        (void)close(result_pipe[1]);
        return -98;
    }
    if (pid == 0) {
        (void)close(result_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result_pipe[1], &adopt_rc, sizeof(adopt_rc));
        (void)wrote;
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(result_pipe[1]);
    int32_t adopt_rc = -99;
    ssize_t got = read(result_pipe[0], &adopt_rc, sizeof(adopt_rc));
    (void)close(result_pipe[0]);
    int status = 0;
    if (!(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(adopt_rc))) {
        return -98;
    }
    return adopt_rc;
}

static int g_stage9_check_calls = 0;
static int g_stage9_target = 0;
static int g_stage9_kind = 0;

static void stage9_fail_marker_check_hook(int32_t stage) {
    if (stage != 9) return;
    g_stage9_check_calls++;
    if (g_stage9_check_calls == g_stage9_target) {
        if (g_stage9_kind == 1) {
            clot_pro_storage_set_test_fail_marker_fstatat(1);
        } else if (g_stage9_kind == 2) {
            clot_pro_storage_set_test_fail_dir_fstat(1);
        }
    }
}

static void arm_stage9_failure(int target, int kind) {
    g_stage9_check_calls = 0;
    g_stage9_target = target;
    g_stage9_kind = kind;
    clot_pro_storage_set_test_lock_hook(stage9_fail_marker_check_hook);
}

static void disarm_stage9_failure(void) {
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    g_stage9_check_calls = 0;
    g_stage9_target = 0;
    g_stage9_kind = 0;
}

static void test_stage9_marker_check_failures_are_local_errors(
    const char *root) {
    // Case 1: begin_tx final recovery marker revalidation fstatat EIO must
    // return -9, never -30/-31, and preserve the existing discharge marker.
    char app1[PATH_MAX];
    CHECK(join_path(app1, sizeof(app1), root, "stage9beginfstatat"),
          "join stage9 begin fstatat");
    clot_pro_storage_set_test_dir(app1);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "stage9 begin fstatat seeds discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "stage9 begin fstatat retains discharge obligation");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "stage9 begin fstatat seed leaves discharge marker only");
    char marker1[PATH_MAX];
    char discharge1[PATH_MAX];
    CHECK(join_path(marker1, sizeof(marker1), app1, "recovery.pending") &&
          join_path(discharge1, sizeof(discharge1), app1,
                    "recovery.discharge.pending"),
          "join stage9 begin fstatat markers");
    struct stat d1_before;
    struct stat d1_after;
    CHECK(lstat(discharge1, &d1_before) == 0,
          "stage9 begin fstatat discharge marker exists");
    arm_stage9_failure(1, 1);
    provisional = -1;
    int32_t rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                            &provisional);
    disarm_stage9_failure();
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CLEAR && rc == -9,
          "begin_tx final marker fstatat EIO returns CLEAR (-9)");
    CHECK(rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "begin_tx final marker fstatat EIO never returns -30/-31");
    CHECK(provisional == 0,
          "begin_tx final marker fstatat EIO reports no provisional");
    CHECK(lstat(discharge1, &d1_after) == 0 &&
          d1_after.st_dev == d1_before.st_dev &&
          d1_after.st_ino == d1_before.st_ino,
          "begin_tx final marker fstatat EIO preserves discharge marker");
    struct stat gone1;
    CHECK(lstat(marker1, &gone1) != 0 && errno == ENOENT,
          "begin_tx final marker fstatat EIO cleans owned recovery marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "stage9 begin fstatat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "stage9 begin fstatat cleanup leaves no markers");

    // Case 2: begin_tx final discharge marker revalidation dir fstat EIO must
    // return -9, never -31, and preserve the existing discharge marker.
    char app2[PATH_MAX];
    CHECK(join_path(app2, sizeof(app2), root, "stage9begindirfstat"),
          "join stage9 begin dir fstat");
    clot_pro_storage_set_test_dir(app2);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "stage9 begin dir fstat seeds discharge obligation");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "stage9 begin dir fstat retains discharge obligation");
    char marker2[PATH_MAX];
    char discharge2[PATH_MAX];
    CHECK(join_path(marker2, sizeof(marker2), app2, "recovery.pending") &&
          join_path(discharge2, sizeof(discharge2), app2,
                    "recovery.discharge.pending"),
          "join stage9 begin dir fstat markers");
    struct stat d2_before;
    struct stat d2_after;
    CHECK(lstat(discharge2, &d2_before) == 0,
          "stage9 begin dir fstat discharge marker exists");
    arm_stage9_failure(2, 2);
    provisional = -1;
    rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                    &provisional);
    disarm_stage9_failure();
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CLEAR && rc == -9,
          "begin_tx final discharge marker dir fstat EIO returns CLEAR (-9)");
    CHECK(rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "begin_tx final discharge marker dir fstat EIO never returns -30/-31");
    CHECK(provisional == 0,
          "begin_tx final discharge marker dir fstat EIO reports no provisional");
    CHECK(lstat(discharge2, &d2_after) == 0 &&
          d2_after.st_dev == d2_before.st_dev &&
          d2_after.st_ino == d2_before.st_ino,
          "begin_tx final discharge marker dir fstat EIO preserves discharge marker");
    struct stat gone2;
    CHECK(lstat(marker2, &gone2) != 0 && errno == ENOENT,
          "begin_tx final discharge marker dir fstat EIO cleans recovery marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "stage9 begin dir fstat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "stage9 begin dir fstat cleanup leaves no markers");

    // Case 3: end_tx(0, 0) retention marker check fstatat EIO returns -9 and
    // preserves both markers.
    char app3[PATH_MAX];
    CHECK(join_path(app3, sizeof(app3), root, "stage9endretainfstatat"),
          "join stage9 end retain fstatat");
    clot_pro_storage_set_test_dir(app3);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "stage9 end retain fstatat NEW tx begins");
    arm_stage9_failure(1, 1);
    rc = clot_pro_recovery_end_tx(0, 0);
    disarm_stage9_failure();
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CLEAR && rc == -9,
          "end_tx retention marker fstatat EIO returns CLEAR (-9)");
    CHECK(rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "end_tx retention marker fstatat EIO never returns -30/-31");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "end_tx retention marker fstatat EIO preserves both markers");
    CHECK(clot_pro_recovery_clear() == 0,
          "stage9 end retain fstatat cleanup clears recovery marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "stage9 end retain fstatat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "stage9 end retain fstatat cleanup leaves no markers");

    // Case 4: end_tx(1, 0) recovery marker check dir fstat EIO returns -9 and
    // preserves both markers.
    char app4[PATH_MAX];
    CHECK(join_path(app4, sizeof(app4), root, "stage9endcleardirfstat"),
          "join stage9 end clear dir fstat");
    clot_pro_storage_set_test_dir(app4);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "stage9 end clear dir fstat NEW tx begins");
    arm_stage9_failure(1, 2);
    rc = clot_pro_recovery_end_tx(1, 0);
    disarm_stage9_failure();
    CHECK(rc == CLOT_PRO_STORAGE_ERR_CLEAR && rc == -9,
          "end_tx clear marker dir fstat EIO returns CLEAR (-9)");
    CHECK(rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "end_tx clear marker dir fstat EIO never returns -30/-31");
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "end_tx clear marker dir fstat EIO preserves both markers");
    CHECK(clot_pro_recovery_clear() == 0,
          "stage9 end clear dir fstat cleanup clears recovery marker");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "stage9 end clear dir fstat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "stage9 end clear dir fstat cleanup leaves no markers");

    // Case 5: end_tx(1, 0) retained-discharge recheck fstatat and dir fstat
    // EIO both return -9, never -31, and preserve both markers.
    const char *names[2] = {
        "stage9enddischargefstatat",
        "stage9enddischargedirfstat"
    };
    for (int variant = 0; variant < 2; variant++) {
        char app5[PATH_MAX];
        CHECK(join_path(app5, sizeof(app5), root, names[variant]),
              "join stage9 end discharge recheck");
        clot_pro_storage_set_test_dir(app5);
        provisional = -1;
        CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                         &provisional) == 0 && provisional == 1,
              "stage9 end discharge recheck NEW tx begins");
        arm_stage9_failure(2, variant == 0 ? 1 : 2);
        rc = clot_pro_recovery_end_tx(1, 0);
        disarm_stage9_failure();
        CHECK(rc == CLOT_PRO_STORAGE_ERR_CLEAR && rc == -9,
              "end_tx discharge recheck EIO returns CLEAR (-9)");
        CHECK(rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
              rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
              "end_tx discharge recheck EIO never returns -30/-31");
        CHECK(clot_pro_recovery_is_pending() == 1 &&
              clot_pro_recovery_discharge_is_pending() == 1,
              "end_tx discharge recheck EIO preserves both markers");
        CHECK(clot_pro_recovery_clear() == 0,
              "stage9 end discharge recheck cleanup clears recovery marker");
        CHECK(clot_pro_recovery_discharge_clear() == 0,
              "stage9 end discharge recheck cleanup clears discharge marker");
        CHECK(clot_pro_recovery_is_pending() == 0 &&
              clot_pro_recovery_discharge_is_pending() == 0,
              "stage9 end discharge recheck cleanup leaves no markers");
    }
}

static void test_inconclusive_marker_metadata_failures_are_local_errors(
    const char *root) {
    // Subcase A: end_tx(1, 0) marker identity check fails with a transient
    // fstatat EIO. Must report local storage error -9 (never -30/-31) and
    // preserve both markers and the retained .discharge.lock.
    char app_a[PATH_MAX];
    CHECK(join_path(app_a, sizeof(app_a), root, "inconclusiveendtx"),
          "join inconclusiveendtx");
    clot_pro_storage_set_test_dir(app_a);
    int32_t provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "inconclusive end_tx NEW tx begins");
    char recovery_a[PATH_MAX];
    char discharge_a[PATH_MAX];
    CHECK(join_path(recovery_a, sizeof(recovery_a), app_a,
                    "recovery.pending") &&
          join_path(discharge_a, sizeof(discharge_a), app_a,
                    "recovery.discharge.pending"),
          "join inconclusive end_tx markers");
    struct stat recovery_before;
    struct stat discharge_before;
    CHECK(lstat(recovery_a, &recovery_before) == 0 &&
          lstat(discharge_a, &discharge_before) == 0,
          "inconclusive end_tx markers created");
    clot_pro_storage_set_test_fail_marker_fstatat(1);
    int32_t end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_CLEAR,
          "end_tx marker fstatat EIO returns CLEAR (-9)");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          end_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "end_tx marker fstatat EIO never returns -30/-31");
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    struct stat recovery_after;
    struct stat discharge_after;
    CHECK(lstat(recovery_a, &recovery_after) == 0 &&
          recovery_after.st_dev == recovery_before.st_dev &&
          recovery_after.st_ino == recovery_before.st_ino,
          "end_tx marker fstatat EIO preserves recovery.pending");
    CHECK(lstat(discharge_a, &discharge_after) == 0 &&
          discharge_after.st_dev == discharge_before.st_dev &&
          discharge_after.st_ino == discharge_before.st_ino,
          "end_tx marker fstatat EIO preserves discharge marker");
    CHECK(probe_child_adopt(app_a) == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "end_tx marker fstatat EIO retains .discharge.lock");
    CHECK(clot_pro_recovery_clear() == 0,
          "inconclusive end_tx cleanup clears recovery.pending");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "inconclusive end_tx cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "inconclusive end_tx cleanup leaves no markers");

    // Subcase B: fail the second marker stat inside end_tx(1, 0), the retained
    // discharge obligation recheck. Must return -9, never -31.
    char app_b[PATH_MAX];
    CHECK(join_path(app_b, sizeof(app_b), root, "inconclusivedischargecheck"),
          "join inconclusivedischargecheck");
    clot_pro_storage_set_test_dir(app_b);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "inconclusive discharge recheck NEW tx begins");
    char recovery_b[PATH_MAX];
    char discharge_b[PATH_MAX];
    CHECK(join_path(recovery_b, sizeof(recovery_b), app_b,
                    "recovery.pending") &&
          join_path(discharge_b, sizeof(discharge_b), app_b,
                    "recovery.discharge.pending"),
          "join inconclusive discharge recheck markers");
    g_marker_check_hook_calls = 0;
    clot_pro_storage_set_test_lock_hook(fail_second_marker_check_hook);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    clot_pro_storage_set_test_lock_hook(NULL);
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_CLEAR,
          "end_tx discharge marker recheck EIO returns CLEAR (-9)");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION &&
          end_rc != CLOT_PRO_STORAGE_ERR_CONFLICT,
          "end_tx discharge marker recheck EIO never returns -30/-31");
    CHECK(lstat(recovery_b, &recovery_after) == 0 &&
          lstat(discharge_b, &discharge_after) == 0,
          "end_tx discharge marker recheck EIO preserves both markers");
    CHECK(probe_child_adopt(app_b) == CLOT_PRO_DISCHARGE_LIVE_FOREIGN,
          "end_tx discharge marker recheck EIO retains .discharge.lock");
    CHECK(clot_pro_recovery_clear() == 0,
          "discharge recheck cleanup clears recovery.pending");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "discharge recheck cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "discharge recheck cleanup leaves no markers");

    // Subcase C: end_tx(1, 0) parent-directory fstat EIO is inconclusive and
    // must return -9, never -30.
    char app_c[PATH_MAX];
    CHECK(join_path(app_c, sizeof(app_c), root, "inconclusivedirfstat"),
          "join inconclusivedirfstat");
    clot_pro_storage_set_test_dir(app_c);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "inconclusive dir fstat NEW tx begins");
    clot_pro_storage_set_test_fail_dir_fstat(1);
    end_rc = clot_pro_recovery_end_tx(1, 0);
    CHECK(end_rc == CLOT_PRO_STORAGE_ERR_CLEAR,
          "end_tx dir fstat EIO returns CLEAR (-9)");
    CHECK(end_rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          end_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "end_tx dir fstat EIO never returns -30/-31");
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(clot_pro_recovery_is_pending() == 1 &&
          clot_pro_recovery_discharge_is_pending() == 1,
          "end_tx dir fstat EIO preserves both markers");
    CHECK(clot_pro_recovery_clear() == 0,
          "dir fstat cleanup clears recovery.pending");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "dir fstat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "dir fstat cleanup leaves no markers");

    // Subcase D: begin_tx preflight for a retained discharge obligation with a
    // transient fstatat EIO must return a local storage error (< 0, never
    // -30/-31) and preserve the discharge marker.
    char app_d[PATH_MAX];
    CHECK(join_path(app_d, sizeof(app_d), root, "inconclusivebeginfstatat"),
          "join inconclusivebeginfstatat");
    clot_pro_storage_set_test_dir(app_d);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "inconclusive begin fstatat NEW tx begins");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "inconclusive begin fstatat NEW tx retains discharge obligation");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1,
          "inconclusive begin fstatat discharge marker retained");
    clot_pro_storage_set_test_fail_marker_fstatat(1);
    provisional = -1;
    int32_t begin_rc = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &provisional);
    clot_pro_storage_set_test_fail_marker_fstatat(0);
    CHECK(begin_rc < 0 && begin_rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          begin_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "begin_tx fstatat EIO returns local storage error not -30/-31");
    CHECK(provisional == 0,
          "failed begin_tx fstatat preflight reports no provisional marker");
    CHECK(clot_pro_recovery_discharge_is_pending() == 1 &&
          clot_pro_recovery_is_pending() == 0,
          "begin_tx fstatat EIO preserves discharge marker only");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &provisional) == 0 && provisional == 0,
          "begin_tx recovers after fstatat EIO clears");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "begin_tx fstatat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "begin_tx fstatat cleanup completes transaction");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "begin_tx fstatat cleanup leaves no markers");

    // Subcase E: begin_tx preflight for a retained discharge obligation with a
    // transient parent-directory fstat EIO must return a local storage error
    // (< 0, never -30/-31) and preserve the discharge marker.
    char app_e[PATH_MAX];
    CHECK(join_path(app_e, sizeof(app_e), root, "inconclusivebegindirfstat"),
          "join inconclusivebegindirfstat");
    clot_pro_storage_set_test_dir(app_e);
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                     &provisional) == 0 && provisional == 1,
          "inconclusive begin dir fstat NEW tx begins");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "inconclusive begin dir fstat NEW tx retains discharge obligation");
    clot_pro_storage_set_test_fail_dir_fstat(1);
    provisional = -1;
    begin_rc = clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                          &provisional);
    clot_pro_storage_set_test_fail_dir_fstat(0);
    CHECK(begin_rc < 0 && begin_rc != CLOT_PRO_STORAGE_ERR_CONFLICT &&
          begin_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION,
          "begin_tx dir fstat EIO returns local storage error not -30/-31");
    CHECK(provisional == 0 && clot_pro_recovery_discharge_is_pending() == 1 &&
          clot_pro_recovery_is_pending() == 0,
          "begin_tx dir fstat EIO preserves discharge marker only");
    provisional = -1;
    CHECK(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                     &provisional) == 0 && provisional == 0,
          "begin_tx recovers after dir fstat EIO clears");
    CHECK(clot_pro_recovery_discharge_clear() == 0,
          "begin_tx dir fstat cleanup clears discharge marker");
    CHECK(clot_pro_recovery_end_tx(1, 0) == 0,
          "begin_tx dir fstat cleanup completes transaction");
    CHECK(clot_pro_recovery_is_pending() == 0 &&
          clot_pro_recovery_discharge_is_pending() == 0,
          "begin_tx dir fstat cleanup leaves no markers");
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
        test_recovery_discharge_marker(root);
        test_recovery_clear_fsync_rollback(root);
        test_recovery_transaction_ownership(root);
        test_recovery_transaction_discharge_markers(root);
        test_control_lock_live_transaction(root);
        test_discharge_obligation_refusal_race(root);
        test_foreign_preflight_conflict_release_race(root);
        test_discharge_lock_ownership_startup(root);
        test_discharge_adopt_revalidates_after_retire(root);
        test_two_crash_recovery_contenders_exclusive_adopt(root);
        test_running_contender_adopts_after_owner_crash(root);
        test_damaged_discharge_lock_adopt_fails_closed(root);
        test_startup_probes_avoid_blocking_live_discharge_release(root);
        test_ordinary_contender_respects_live_discharge_lock(root);
        test_acknowledgment_contender_respects_live_discharge_lock(root);
        test_stale_observer_cannot_resurrect_acknowledged_marker(root);
        test_delayed_acknowledgment_vs_newer_uncertain_write(root);
        test_stale_startup_observer_vs_replaced_marker(root);
        test_suspended_contender_cannot_clear_unobserved_newer_marker(root);
        test_retained_transaction_marker_verification(root);
        test_original_writer_does_not_resurrect_acknowledged_marker(root);
        test_fsync_rollback_restored_code_and_mark_preserves_identity(root);
        test_recovery_restored_marker_durability_sync(root);
        test_acknowledgment_rollback_lost_rearms_publication(root);
        test_repeated_acknowledgment_after_rollback_loss(root);
        test_rollback_eexist_sync_failure_pending_target(root);
        test_sync_observed_dir_fstat_failure_preserves_retry(root);
        test_restored_marker_record_fstat_failure_unsynced_retry(root);
        test_mark_unsynced_preserves_marker_after_rollback_loss(root);
        test_restore_valid_fstat_failure_unsynced_retry(root);
        test_mark_and_restore_unknown_marker_identity(root);
        test_mark_external_replacement_after_create(root);
        test_restore_external_replacement_after_create(root);
        test_tx_create_external_replacement_and_cleanup(root);
        test_begin_tx_cross_marker_revalidation(root);
        test_discharge_clear_binds_to_tx_identity(root);
        test_end_tx_retains_missing_or_replaced_discharge(root);
        test_unverified_discharge_marker_preserves_recovery_pending(root);
        test_end_tx_revalidates_pending_after_provisional_retire(root);
        test_discharge_lock_replacement_split_brain(root);
        test_replaced_tx_locks_fail_closed_in_end_tx_and_clear(root);
        test_owned_discharge_missing_or_replaced_blocks_recovery_clear(root);
        test_retained_discharge_missing_app_dir_fails_closed(root);
        test_discharge_mark_lock_replacement_during_publication(root);
        test_transient_lock_metadata_failure_preserves_discharge_lock(root);
        test_failsafe_discharge_release_storage_failure(root);
        test_inconclusive_marker_metadata_failures_are_local_errors(root);
        test_stage9_marker_check_failures_are_local_errors(root);
        test_malformed_discharge_marker_adopt_fails_closed(root);
        test_storage_lock_hardening(root);
        test_history_existing_concurrent_race(root);
        test_concurrent_writers_serialized(root);
        test_damaged_history_preserved(root);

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
