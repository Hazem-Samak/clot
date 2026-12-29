// ClotRegistration transport: one fixed read-only /usr/bin/pmset snapshot.
//
// No caller arguments, environment, files, paths, command name or injected
// stdin/stdout/stderr are used. The command is fixed, its environment is an
// explicit two-entry vector, its cwd is /, stdin/stderr are /dev/null and its
// stdout is a private bounded pipe. This file produces no output to the
// caller's stdout/stderr. On success it returns 1..4095 captured bytes; on
// timeout, overflow, spawn failure, read failure, nonzero exit or signal it
// returns -1. The child is ALWAYS reaped, with EINTR handled throughout.
//
// Blood performs all content parsing, owner validation/discarding (owner is
// never returned or retained), two-snapshot confirmation and exit-code policy.
// No PowerUI, SMC, IOKit, CFPreferences, Authorization, network or service API
// is referenced.

#define _DARWIN_C_SOURCE 1
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define REGISTRATION_PMSET_PATH "/usr/bin/pmset"

#define REG_CAP 4096u
#define REG_MAX_OUTPUT (REG_CAP - 1u)
#define REG_DEADLINE_NS 1500000000ULL /* 1.5 s hard snapshot deadline */

_Static_assert(REG_CAP == 4096u, "buffer cap is fixed");

static uint64_t reg_now_ns(void) {
    return (uint64_t)clock_gettime_nsec_np(CLOCK_MONOTONIC);
}

static int set_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags < 0) return -1;
    return fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0 ? 0 : -1;
}

// SIGKILL + EINTR-safe blocking reap. Only ever called for the child returned
// by our own posix_spawn; timeout, overflow, I/O error and partial wait paths
// all funnel here with child > 1. Once reaped the caller sets child = 0.
static void reg_reap_killed(pid_t child) {
    if (child <= 1) return;
    (void)kill(child, SIGKILL);
    for (;;) {
        int status = 0;
        pid_t w = waitpid(child, &status, 0);
        if (w < 0 && errno == EINTR) continue;
        break;
    }
}

int64_t registration_copy(uint8_t *bytes, uint64_t cap) {
    if (!bytes || cap != REG_CAP) return -1;
    uid_t real_uid = getuid();
    if (real_uid == 0 || real_uid != geteuid()) return -1;

    // Without normal SIGCHLD handling a child can be reaped automatically
    // and its PID reused while we are still collecting its output.
    struct sigaction action;
    if (sigaction(SIGCHLD, NULL, &action) != 0 ||
        action.sa_handler != SIG_DFL || (action.sa_flags & SA_NOCLDWAIT)) return -1;

    uint8_t captured[REG_CAP];
    memset(captured, 0, sizeof captured);

    int pipes[2] = {-1, -1};
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    int actions_ready = 0;
    int attr_ready = 0;
    pid_t child = 0;
    int64_t result = -1;
    uint64_t start = 0;
    uint64_t deadline = 0;

    if (pipe(pipes) != 0) return -1;
    if (pipes[0] < 3 || pipes[1] < 3) goto cleanup;
    if (set_cloexec(pipes[0]) != 0 || set_cloexec(pipes[1]) != 0) goto cleanup;

    start = reg_now_ns();
    if (start == 0 || start > UINT64_MAX - REG_DEADLINE_NS) goto cleanup;
    deadline = start + REG_DEADLINE_NS;

    if (posix_spawn_file_actions_init(&actions) != 0) goto cleanup;
    actions_ready = 1;
    if (posix_spawnattr_init(&attr) != 0) goto cleanup;
    attr_ready = 1;
    if (posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT) != 0) goto cleanup;

    // Fixed child execution context: cwd /, stdin /dev/null, stderr /dev/null,
    // stdout the pipe write end; only the write end is inherited (dup2 clears
    // close-on-exec on stdout; addclose removes the original descriptor).
    if (posix_spawn_file_actions_addchdir_np(&actions, "/") != 0) goto cleanup;
    if (posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) != 0) goto cleanup;
    if (posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) != 0) goto cleanup;
    if (posix_spawn_file_actions_adddup2(&actions, pipes[1], STDOUT_FILENO) != 0) goto cleanup;
    if (posix_spawn_file_actions_addclose(&actions, pipes[1]) != 0) goto cleanup;

    char *const argv[] = {(char *)REGISTRATION_PMSET_PATH, (char *)"-g", (char *)"battlimit", NULL};
    char *const envp[] = {(char *)"PATH=/usr/bin:/bin", (char *)"LC_ALL=C", NULL};
    int spawn_error = posix_spawn(&child, argv[0], &actions, &attr, argv, envp);
    if (spawn_error != 0 || child <= 1) {
        child = 0;
        goto cleanup;
    }

    (void)close(pipes[1]);
    pipes[1] = -1;

    size_t total = 0;
    int overflow = 0;
    int io_ok = 1;
    int saw_eof = 0;

    // Read stdout through the bounded pipe until EOF, overflow, error or the
    // monotonic deadline. Never retain more than REG_MAX_OUTPUT bytes.
    for (;;) {
        uint64_t t = reg_now_ns();
        if (t == 0 || t < start || t >= deadline) {
            if (t != 0 && t < start) io_ok = 0;
            break;
        }
        uint64_t remain = deadline - t;
        uint64_t ms = (remain + 999999ULL) / 1000000ULL;
        if (ms == 0) ms = 1;
        if (ms > (uint64_t)INT_MAX) ms = (uint64_t)INT_MAX;
        struct pollfd pfd;
        pfd.fd = pipes[0];
        pfd.events = POLLIN;
        pfd.revents = 0;
        int events = poll(&pfd, 1, (int)ms);
        if (events < 0) {
            if (errno == EINTR) continue;
            io_ok = 0;
            break;
        }
        if (events == 0) break; /* deadline slice expiring; loop checks deadline */
        if (pfd.revents & POLLNVAL) {
            io_ok = 0;
            break;
        }
        if (!(pfd.revents & (POLLIN | POLLHUP | POLLERR))) continue;

        size_t room = REG_CAP - total;
        if (room == 0) {
            overflow = 1;
            break;
        }
        uint8_t chunk[1024];
        size_t want = room < sizeof chunk ? room : sizeof chunk;
        ssize_t count = read(pipes[0], chunk, want);
        if (count < 0) {
            if (errno == EINTR) continue;
            io_ok = 0;
            break;
        }
        if (count == 0) {
            saw_eof = 1;
            break;
        }
        memcpy(captured + total, chunk, (size_t)count);
        total += (size_t)count;
        if (total > REG_MAX_OUTPUT) {
            overflow = 1;
            break;
        }
    }

    if (overflow) io_ok = 0;

    if (io_ok && saw_eof) {
        int reaped = 0;
        int exit_ok = 0;
        for (;;) {
            int status = 0;
            pid_t waited = waitpid(child, &status, WNOHANG);
            if (waited == child) {
                child = 0;
                reaped = 1;
                if (WIFEXITED(status) && WEXITSTATUS(status) == 0) exit_ok = 1;
                break;
            }
            if (waited < 0) {
                if (errno == EINTR) continue;
                if (errno == ECHILD) child = 0;
                break;
            }
            // Still running: wait in short slices up to the same deadline.
            uint64_t t = reg_now_ns();
            if (t == 0 || t < start || t >= deadline) break;
            uint64_t remain = deadline - t;
            long sleep_ns = remain < 2000000ULL ? (long)remain : 2000000L;
            struct timespec ts;
            ts.tv_sec = 0;
            ts.tv_nsec = sleep_ns;
            (void)nanosleep(&ts, NULL);
        }
        uint64_t end = reg_now_ns();
        if (reaped && exit_ok && total > 0 && total <= REG_MAX_OUTPUT && end >= start && end < deadline) {
            result = (int64_t)total;
            memcpy(bytes, captured, total);
        }
    }

cleanup:
    if (child > 1) {
        reg_reap_killed(child);
        child = 0;
    }
    if (pipes[1] >= 0) (void)close(pipes[1]);
    if (attr_ready) (void)posix_spawnattr_destroy(&attr);
    if (actions_ready) (void)posix_spawn_file_actions_destroy(&actions);
    if (pipes[0] >= 0) {
        if (close(pipes[0]) != 0 && result >= 0) result = -1;
    }
    return result;
}
