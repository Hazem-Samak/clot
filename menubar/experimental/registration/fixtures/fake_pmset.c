// Fixture-only fake of the fixed pmset command. NEVER part of production
// ClotRegistration and never invokes pmset, power, SMC, IOKit, network or any
// real command. Reads its scenario/counter from a private fixture log dir
// compiled into this test binary and emits synthetic rows or failure modes.
#define _DARWIN_C_SOURCE 1
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef FAKE_LOG_DIR
#error "FAKE_LOG_DIR fixture path required"
#endif

extern char **environ;

static const char *scenario_path(void) { return FAKE_LOG_DIR "/scenario"; }
static const char *count_path(void) { return FAKE_LOG_DIR "/count"; }
static const char *invocations_path(void) { return FAKE_LOG_DIR "/invocations.log"; }
static const char *hang_pid_path(void) { return FAKE_LOG_DIR "/hang.pid"; }
static const char *grandchild_pid_path(void) { return FAKE_LOG_DIR "/grandchild.pid"; }

static void read_scenario(char *out, size_t cap) {
    int fd = open(scenario_path(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) { snprintf(out, cap, "missing"); return; }
    char buf[128];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    (void)close(fd);
    if (n <= 0) { snprintf(out, cap, "missing"); return; }
    buf[n] = 0;
    size_t len = strlen(buf);
    while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r' || buf[len - 1] == ' ' || buf[len - 1] == '\t')) {
        buf[--len] = 0;
    }
    snprintf(out, cap, "%s", buf);
}

static int next_count(void) {
    int fd = open(count_path(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    char buf[32];
    ssize_t n = pread(fd, buf, sizeof buf - 1, 0);
    int count = 0;
    if (n > 0) {
        buf[n] = 0;
        count = atoi(buf);
    }
    if (count < 0 || count > 1000) count = 0;
    count += 1;
    char out[32];
    int len = snprintf(out, sizeof out, "%d\n", count);
    if (len > 0) {
        (void)pwrite(fd, out, (size_t)len, 0);
    }
    (void)close(fd);
    return count;
}

static void write_hang_pid(void) {
    int fd = open(hang_pid_path(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) return;
    char line[64];
    int n = snprintf(line, sizeof line, "%ld\n", (long)getpid());
    if (n > 0) {
        ssize_t w = write(fd, line, (size_t)n);
        (void)w;
    }
    (void)close(fd);
}

static void append_grandchild_pid(pid_t pid) {
    int fd = open(grandchild_pid_path(), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (fd < 0) return;
    char line[64];
    int n = snprintf(line, sizeof line, "%ld\n", (long)pid);
    if (n > 0) {
        ssize_t w = write(fd, line, (size_t)n);
        (void)w;
    }
    (void)close(fd);
}

static void isolation_flags(int *pgid_ok, int *sigdefault_ok, int *sigmask_ok) {
    *pgid_ok = (getpgrp() == getpid() && getsid(0) == getpid()) ? 1 : 0;
    struct sigaction pipe_action, usr_action;
    *sigdefault_ok = (sigaction(SIGPIPE, NULL, &pipe_action) == 0 &&
                      pipe_action.sa_handler == SIG_DFL &&
                      sigaction(SIGUSR1, NULL, &usr_action) == 0 &&
                      usr_action.sa_handler == SIG_DFL) ? 1 : 0;
    sigset_t mask;
    int mask_ok = 0;
    if (sigprocmask(SIG_SETMASK, NULL, &mask) == 0) {
        mask_ok = 1;
        for (int sig = 1; sig < NSIG; sig++) {
            if (sig == SIGKILL || sig == SIGSTOP) continue;
            if (sigismember(&mask, sig) == 1) { mask_ok = 0; break; }
        }
    }
    *sigmask_ok = mask_ok;
}

static void sleep_ms(long ms) {
    struct timespec req;
    req.tv_sec = ms / 1000;
    req.tv_nsec = (ms % 1000) * 1000000L;
    while (nanosleep(&req, &req) != 0 && errno == EINTR) {}
}

static void hang_forever(void) {
    write_hang_pid();
    for (int i = 0; i < 300; i++) sleep_ms(100); // 30 s; transport must kill sooner
}

static void hold_grandchild(int keep_stdout) {
    append_grandchild_pid(getpid());
    if (!keep_stdout) (void)close(STDOUT_FILENO);
    for (int i = 0; i < 300; i++) sleep_ms(100); // 30 s; cleanup must kill sooner
    _exit(0);
}

static void write_all(int fd, const char *text, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t w = write(fd, text + off, len - off);
        if (w < 0) {
            if (errno == EINTR) continue;
            return;
        }
        off += (size_t)w;
    }
}

static void out_none(void) {
    static const char line[] = "No battery level limits set\n";
    write_all(STDOUT_FILENO, line, sizeof line - 1);
}

static void out_corrupt(void) {
    static const char text[] = "Battery level limits:\n(\ngarbage\n)\n";
    write_all(STDOUT_FILENO, text, sizeof text - 1);
}

static void row(char *buf, size_t cap, const char *soc, const char *owner,
                int terminated, int drain, int eoc, int no_charge, const char *reason) {
    snprintf(buf, cap,
        "{\nTerminated = %d;\nchargeSocLimitDrain = %d;\nchargeSocLimitIsEOC = %d;\n"
        "chargeSocLimitNoChargeToFull = %d;\nchargeSocLimitOwner = %s;\n"
        "chargeSocLimitReason = %s;\nchargeSocLimitSoc = %s;\n}",
        terminated, drain, eoc, no_charge, owner, reason, soc);
}

static void out_manual(const char *soc1, const char *owner1, const char *soc2,
                       const char *owner2, int terminated, int drain, int eoc,
                       int no_charge, const char *reason) {
    char r1[512], r2[512], text[1536];
    row(r1, sizeof r1, soc1, owner1, terminated, drain, eoc, no_charge, reason);
    row(r2, sizeof r2, soc2, owner2, terminated, drain, eoc, no_charge, reason);
    snprintf(text, sizeof text, "Battery level limits:\n(\n%s,\n%s\n)\n", r1, r2);
    write_all(STDOUT_FILENO, text, strlen(text));
}

static void out_ok85(void) { out_manual("85", "103", "85", "104", 0, 1, 1, 0, "manualChargeLimit"); }
static void out_ok75(void) { out_manual("75", "103", "75", "104", 0, 1, 1, 0, "manualChargeLimit"); }
static void out_ok1(void) { out_manual("1", "103", "1", "104", 0, 1, 1, 0, "manualChargeLimit"); }
static void out_ok99(void) { out_manual("99", "103", "99", "104", 0, 1, 1, 0, "manualChargeLimit"); }

int main(int argc, char **argv) {
    char scenario[64];
    read_scenario(scenario, sizeof scenario);
    int count = next_count();

    // Record runtime arguments without trusting them for command selection.
    char args[128];
    args[0] = 0;
    size_t used = 0;
    for (int i = 0; i < argc && used + 16 < sizeof args; i++) {
        int n = snprintf(args + used, sizeof args - used, "%s%s", i ? "," : "",
                         strcmp(argv[i], FAKE_LOG_DIR "/pmset") == 0 ? "pmset" : argv[i]);
        if (n <= 0) break;
        used += (size_t)n;
        if (used >= sizeof args) break;
    }
    // Append invocation with the actual runtime argc/args string.
    {
        char cwd[PATH_MAX];
        if (!getcwd(cwd, sizeof cwd)) snprintf(cwd, sizeof cwd, "<none>");
        int env_count = 0, env_inject = 0, path_ok = 0, lc_ok = 0;
        for (char **e = environ; e && *e; e++) {
            env_count++;
            if (strstr(*e, "CLOT_REG_INJECT") || strstr(*e, "PMSET_ALT")) env_inject = 1;
            if (strcmp(*e, "PATH=/usr/bin:/bin") == 0) path_ok = 1;
            if (strcmp(*e, "LC_ALL=C") == 0) lc_ok = 1;
        }
        int pgid_ok = 0, sigdefault_ok = 0, sigmask_ok = 0;
        isolation_flags(&pgid_ok, &sigdefault_ok, &sigmask_ok);
        char stdin_byte = 0;
        ssize_t stdin_read = read(STDIN_FILENO, &stdin_byte, 1);
        int fd = open(invocations_path(), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
        if (fd >= 0) {
            char line[1024];
            int n = snprintf(line, sizeof line,
                "pid=%ld scenario=%s count=%d argc=%d cwd=%s stdin_read=%zd env_count=%d env_inject=%d env_path_ok=%d env_lc_ok=%d pgid_ok=%d sigdefault_ok=%d sigmask_ok=%d args=%s\n",
                (long)getpid(), scenario, count, argc, cwd, stdin_read, env_count,
                env_inject, path_ok, lc_ok, pgid_ok, sigdefault_ok, sigmask_ok, args);
            if (n > 0) write_all(fd, line, (size_t)n);
            (void)close(fd);
        }
        if (!pgid_ok || !sigdefault_ok || !sigmask_ok) {
            write_all(STDERR_FILENO, "isolation-failed\n", 17);
            return 97;
        }
    }
    // Reject wrong fixed argument vector if the transport ever changed it.
    if (argc != 3 || strcmp(argv[1], "-g") != 0 || strcmp(argv[2], "battlimit") != 0) {
        write_all(STDERR_FILENO, "bad-args\n", 9);
        return 97;
    }

    if (strcmp(scenario, "ok85") == 0) { out_ok85(); return 0; }
    if (strcmp(scenario, "ok75") == 0) { out_ok75(); return 0; }
    if (strcmp(scenario, "ok1") == 0) { out_ok1(); return 0; }
    if (strcmp(scenario, "ok99") == 0) { out_ok99(); return 0; }
    if (strcmp(scenario, "none") == 0) { out_none(); return 0; }
    if (strcmp(scenario, "ownerbig") == 0) {
        out_manual("85", "103", "85", "99", 0, 1, 1, 0, "manualChargeLimit");
        return 0;
    }
    if (strcmp(scenario, "mismatch") == 0) {
        if (count == 1) out_ok85(); else out_ok75();
        return 0;
    }
    if (strcmp(scenario, "none-manual") == 0) {
        if (count == 1) out_none(); else out_ok85();
        return 0;
    }
    if (strcmp(scenario, "fail") == 0) {
        out_ok85();
        return 1;
    }
    if (strcmp(scenario, "fail-second") == 0) {
        out_ok85();
        return count == 1 ? 0 : 1;
    }
    if (strcmp(scenario, "corrupt") == 0) { out_corrupt(); return 0; }
    if (strcmp(scenario, "corrupt-second") == 0) {
        if (count == 1) out_ok85(); else out_corrupt();
        return 0;
    }
    if (strcmp(scenario, "extra") == 0) {
        out_ok85();
        write_all(STDOUT_FILENO, "\n", 1);
        return 0;
    }
    if (strcmp(scenario, "ownerbad") == 0) {
        out_manual("85", "010", "85", "010", 0, 1, 1, 0, "manualChargeLimit");
        return 0;
    }
    if (strcmp(scenario, "ownerbad-second") == 0) {
        if (count == 1) out_ok85();
        else out_manual("85", "103", "85", "0x67", 0, 1, 1, 0, "manualChargeLimit");
        return 0;
    }
    if (strcmp(scenario, "rowflags") == 0) {
        out_manual("85", "103", "85", "104", 1, 1, 1, 0, "manualChargeLimit");
        return 0;
    }
    if (strcmp(scenario, "reason") == 0) {
        out_manual("85", "103", "85", "104", 0, 1, 1, 0, "override");
        return 0;
    }
    if (strcmp(scenario, "empty") == 0) return 0;
    if (strcmp(scenario, "huge") == 0) {
        char buf[512];
        memset(buf, 'A', sizeof buf);
        for (int i = 0; i < 10; i++) write_all(STDOUT_FILENO, buf, sizeof buf); // 5120 > 4096
        return 0;
    }
    if (strcmp(scenario, "stderr") == 0) {
        static const char marker[] = "fake-stderr-marker\n";
        write_all(STDERR_FILENO, marker, sizeof marker - 1);
        out_ok85();
        return 0;
    }
    if (strcmp(scenario, "slow300") == 0) { sleep_ms(300); out_ok85(); return 0; }
    if (strcmp(scenario, "slow1100") == 0) { sleep_ms(1100); out_ok85(); return 0; }
    if (strcmp(scenario, "timeout") == 0) { hang_forever(); return 0; }
    if (strcmp(scenario, "timeout-second") == 0) {
        if (count == 1) out_ok85(); else hang_forever();
        return 0;
    }
    if (strcmp(scenario, "close-hang") == 0) {
        (void)close(STDOUT_FILENO);
        hang_forever();
        return 0;
    }
    if (strcmp(scenario, "grandchild-close") == 0) {
        pid_t g = fork();
        if (g < 0) return 95;
        if (g == 0) hold_grandchild(0);
        out_ok85();
        return 0;
    }
    if (strcmp(scenario, "grandchild-hold") == 0) {
        pid_t g = fork();
        if (g < 0) return 95;
        if (g == 0) hold_grandchild(1);
        hang_forever();
        return 0;
    }
    write_all(STDERR_FILENO, "unknown-scenario\n", 17);
    return 98;
}
