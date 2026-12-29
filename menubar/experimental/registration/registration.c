// ClotRegistration transport: one fixed read-only /usr/bin/pmset snapshot.
//
// No caller arguments, environment, files, paths, command name or injected
// stdin/stdout/stderr are used. The command is fixed, its environment is an
// explicit two-entry vector, its cwd is /, stdin/stderr are /dev/null and its
// stdout is a private bounded pipe. The query runs in its own process group
// with default signal dispositions and an empty signal mask. This file
// produces no output to the caller's stdout/stderr. On success it returns
// 1..4095 captured bytes; on timeout, overflow, spawn failure, read failure,
// nonzero exit or signal it returns -1. Cleanup kills the owned query process
// group and reaps the direct child within a bounded grace period, with EINTR
// handled throughout.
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
#define REG_DEADLINE_NS 1500000000ULL /* 1.5 s snapshot deadline before cleanup */
#define REG_REAP_GRACE_NS 250000000ULL /* bounded cleanup reap grace */
#define REG_REAP_POLLS 128             /* fallback bound if the clock fails */
#define REG_REAP_POLL_NS 2000000L

_Static_assert(REG_CAP == 4096u, "buffer cap is fixed");

static uint64_t reg_now_ns(void) {
    return (uint64_t)clock_gettime_nsec_np(CLOCK_MONOTONIC);
}

static int set_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags < 0) return -1;
    return fcntl(fd, F_SETFD, flags | FD_CLOEXEC) == 0 ? 0 : -1;
}

// Kill only our own unreaped query and, when its verified isolated process
// group is still attached, that group. A matching pgid is required before the
// negative kill so a failed group setup cannot target an unrelated group.
static int reg_kill_owned(pid_t child, int group_owned, int exited) {
    if (child <= 1) return 0;
    int ok = 1;
    if (group_owned && child != getpgrp()) {
        // POSIX_SPAWN_SETSID created an isolated session. The leader may
        // already be a zombie, but we still own its PID until waitpid.
        pid_t pg = getpgid(child);
        if (pg == child || (pg < 0 && errno == ESRCH)) {
            // Darwin can return EPERM for a group containing just the
            // already-exited leader. Only the leader's status is observable;
            // signalling any remaining members is best effort in this case.
            if (kill(-child, SIGKILL) < 0 && errno != ESRCH &&
                !(exited && pg < 0 && errno == EPERM)) ok = 0;
        } else {
            ok = 0;
        }
    } else {
        ok = 0;
    }
    if (!exited && kill(child, SIGKILL) < 0 && errno != ESRCH) ok = 0;
    return ok;
}

// Reap the direct child within a fixed bound. SIGKILL should make this
// immediate; the bound protects the caller if the kernel delays the exit.
static int reg_reap_bounded(pid_t child, int *status_out) {
    uint64_t start = reg_now_ns();
    uint64_t deadline = 0;
    int have_deadline = 0;
    if (start != 0 && start <= UINT64_MAX - REG_REAP_GRACE_NS) {
        deadline = start + REG_REAP_GRACE_NS;
        have_deadline = 1;
    }
    for (int attempt = 0; attempt < REG_REAP_POLLS; attempt++) {
        int status = 0;
        pid_t w = waitpid(child, &status, WNOHANG);
        if (w == child) {
            if (status_out) *status_out = status;
            return 1;
        }
        if (w < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        long sleep_ns = REG_REAP_POLL_NS;
        if (have_deadline) {
            uint64_t now = reg_now_ns();
            if (now != 0 && now >= start) {
                if (now >= deadline) return 0;
                uint64_t remain = deadline - now;
                if (remain < (uint64_t)sleep_ns) sleep_ns = (long)remain;
            }
        }
        struct timespec ts;
        ts.tv_sec = 0;
        ts.tv_nsec = sleep_ns;
        (void)nanosleep(&ts, NULL);
    }
    return 0;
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
    int child_group_owned = 0;
    int child_reaped = 0;
    int child_status = 0;
    int cleanup_ok = 1;
    int64_t result = -1;
    uint64_t start = 0;
    uint64_t deadline = 0;
    uint64_t end = 0;
    size_t total = 0;
    int overflow = 0;
    int io_ok = 1;
    int saw_eof = 0;
    int exited = 0;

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

    sigset_t sig_defaults;
    sigset_t sig_empty;
    if (sigfillset(&sig_defaults) != 0 || sigemptyset(&sig_empty) != 0) goto cleanup;
    if (sigdelset(&sig_defaults, SIGKILL) != 0 || sigdelset(&sig_defaults, SIGSTOP) != 0) goto cleanup;
    if (posix_spawnattr_setsigdefault(&attr, &sig_defaults) != 0) goto cleanup;
    if (posix_spawnattr_setsigmask(&attr, &sig_empty) != 0) goto cleanup;
    // A new session also prevents unrelated processes joining this group.
    if (posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID |
                                       POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK) != 0) goto cleanup;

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
    // Verify the isolated group before using a group kill later. The child is
    // unreaped until cleanup, so its PID/PGID cannot be reused by an unrelated
    // process group while we own it.
    if (getpgid(child) != child || getsid(child) != child || child == getpgrp()) goto cleanup;
    child_group_owned = 1;

    (void)close(pipes[1]);
    pipes[1] = -1;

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

    // Wait for the direct child to exit without reaping it yet, so any
    // descendants still in its group remain attributable to this spawn and
    // can be killed before the leader's PID/PGID is released.
    if (io_ok && saw_eof) {
        for (;;) {
            uint64_t t = reg_now_ns();
            if (t == 0 || t < start || t >= deadline) break;
            siginfo_t info;
            memset(&info, 0, sizeof info);
            int wr = waitid(P_PID, (id_t)child, &info, WEXITED | WNOHANG | WNOWAIT);
            if (wr == 0) {
                if (info.si_pid == child) {
                    exited = 1;
                    break;
                }
            } else if (errno != EINTR) {
                if (errno == ECHILD) child = 0;
                break;
            }
            uint64_t after = reg_now_ns();
            if (after == 0 || after < start || after >= deadline) break;
            uint64_t remain = deadline - after;
            long sleep_ns = remain < REG_REAP_POLL_NS ? (long)remain : REG_REAP_POLL_NS;
            struct timespec ts;
            ts.tv_sec = 0;
            ts.tv_nsec = sleep_ns;
            (void)nanosleep(&ts, NULL);
        }
        end = reg_now_ns();
    }

cleanup:
    if (pipes[1] >= 0) {
        if (close(pipes[1]) != 0) cleanup_ok = 0;
        pipes[1] = -1;
    }
    if (child > 1) {
        if (!reg_kill_owned(child, child_group_owned, exited)) cleanup_ok = 0;
        // Close the read end before waiting so a blocked writer can observe
        // EPIPE/SIGPIPE if it is somehow still running.
        if (pipes[0] >= 0) {
            if (close(pipes[0]) != 0) cleanup_ok = 0;
            pipes[0] = -1;
        }
        child_reaped = reg_reap_bounded(child, &child_status);
        child = 0;
    }
    if (pipes[0] >= 0) {
        if (close(pipes[0]) != 0) cleanup_ok = 0;
        pipes[0] = -1;
    }
    if (attr_ready) (void)posix_spawnattr_destroy(&attr);
    if (actions_ready) (void)posix_spawn_file_actions_destroy(&actions);
    if (cleanup_ok && child_reaped && io_ok && saw_eof && exited && total > 0u &&
        total <= REG_MAX_OUTPUT && end >= start && end < deadline &&
        WIFEXITED(child_status) && WEXITSTATUS(child_status) == 0) {
        result = (int64_t)total;
        memcpy(bytes, captured, total);
    }
    return result;
}
