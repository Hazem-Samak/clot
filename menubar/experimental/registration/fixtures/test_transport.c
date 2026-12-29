// Ordinary-user C unit test for the production registration transport with
// a fixture fake command substituted for /usr/bin/pmset in registration_fixture.c.
// Verifies waitpid/poll EINTR handling under real interval signals, process
// group/signal isolation, bounded grandchild cleanup and strict buffer/argument
// refusals. Never runs /usr/bin/pmset or any power operation.
#define _DARWIN_C_SOURCE 1
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#include "registration_fixture.c"

static volatile sig_atomic_t ticks = 0;
static void on_alarm(int sig) { (void)sig; ticks++; }

static int fake_fixture_dir(char *out, size_t cap) {
    const char *path = REGISTRATION_PMSET_PATH;
    const char *slash = strrchr(path, '/');
    if (!slash || slash == path) return 0;
    size_t len = (size_t)(slash - path);
    if (len + 1u > cap) return 0;
    memcpy(out, path, len);
    out[len] = 0;
    return 1;
}

static int write_fixture_scenario(const char *dir, const char *name) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof path, "%s/scenario", dir);
    if (n <= 0 || (size_t)n >= sizeof path) return 0;
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) return 0;
    size_t len = strlen(name);
    ssize_t w = write(fd, name, len);
    (void)close(fd);
    return w == (ssize_t)len;
}

static pid_t read_one_pid(const char *dir, const char *name) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof path, "%s/%s", dir, name);
    if (n <= 0 || (size_t)n >= sizeof path) return -1;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    char buf[64];
    ssize_t count = read(fd, buf, sizeof buf - 1);
    (void)close(fd);
    if (count <= 0) return -1;
    buf[count] = 0;
    char *end = NULL;
    long value = strtol(buf, &end, 10);
    if (end == buf || value <= 1) return -1;
    return (pid_t)value;
}

static int pid_gone(pid_t pid, long ms) {
    for (long waited = 0;; waited += 10) {
        errno = 0;
        if (kill(pid, 0) != 0 && errno == ESRCH) return 1;
        if (waited >= ms) return 0;
        struct timespec ts;
        ts.tv_sec = 0;
        ts.tv_nsec = 10000000L;
        (void)nanosleep(&ts, NULL);
    }
}

int main(void) {
    assert(getuid() != 0 && getuid() == geteuid());
    uint8_t buf[4096];
    memset(buf, 0, sizeof buf);
    assert(registration_copy(NULL, 4096) == -1);
    assert(registration_copy(buf, 4095) == -1);
    assert(registration_copy(buf, 4097) == -1);

    struct sigaction ignore = { .sa_handler = SIG_IGN }, saved;
    assert(sigaction(SIGCHLD, &ignore, &saved) == 0);
    assert(registration_copy(buf, sizeof buf) == -1);
    assert(sigaction(SIGCHLD, &saved, NULL) == 0);

    char fixture_dir[PATH_MAX];
    assert(fake_fixture_dir(fixture_dir, sizeof fixture_dir));

    // SIGALRM every 20 ms without SA_RESTART interrupts poll/nanosleep/waitpid
    // while the fake command sleeps 300 ms. Parent SIGPIPE/SIGUSR1 are ignored
    // and SIGUSR1/SIGTERM are blocked; the fixture rejects the query unless the
    // transport resets defaults/mask and puts the direct child in its own group.
    struct sigaction old_pipe, old_usr;
    assert(sigaction(SIGPIPE, &ignore, &old_pipe) == 0);
    assert(sigaction(SIGUSR1, &ignore, &old_usr) == 0);
    sigset_t hostile_mask, old_mask;
    assert(sigemptyset(&hostile_mask) == 0);
    assert(sigaddset(&hostile_mask, SIGUSR1) == 0);
    assert(sigaddset(&hostile_mask, SIGTERM) == 0);
    assert(sigprocmask(SIG_BLOCK, &hostile_mask, &old_mask) == 0);

    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_alarm;
    sigemptyset(&sa.sa_mask);
    assert(sigaction(SIGALRM, &sa, NULL) == 0);
    struct itimerval it;
    memset(&it, 0, sizeof it);
    it.it_value.tv_usec = 20000;
    it.it_interval.tv_usec = 20000;
    assert(setitimer(ITIMER_REAL, &it, NULL) == 0);
    int64_t n = registration_copy(buf, 4096);
    memset(&it, 0, sizeof it);
    assert(setitimer(ITIMER_REAL, &it, NULL) == 0);
    assert(n > 0 && n < 4096);
    assert(ticks > 0);
    char text[4096];
    memcpy(text, buf, (size_t)n);
    text[n] = 0;
    assert(strstr(text, "Battery level limits:") != NULL);
    assert(strstr(text, "chargeSocLimitSoc = 85;") != NULL);

    // Successful direct child exits while a grandchild closes stdout and stays
    // alive; cleanup must kill that grandchild too and still return the
    // captured output. This also exercises the pgid guard with a zombie leader.
    char stale[PATH_MAX];
    int stale_n = snprintf(stale, sizeof stale, "%s/grandchild.pid", fixture_dir);
    assert(stale_n > 0 && (size_t)stale_n < sizeof stale);
    (void)unlink(stale);
    assert(write_fixture_scenario(fixture_dir, "grandchild-close"));
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    int64_t g = registration_copy(buf, 4096);
    uint64_t t1 = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    assert(g > 0 && g < 4096);
    assert(t1 >= t0 && t1 - t0 < 1500000000ULL);
    pid_t grandchild = read_one_pid(fixture_dir, "grandchild.pid");
    assert(grandchild > 1);
    assert(pid_gone(grandchild, 1500));

    assert(sigprocmask(SIG_SETMASK, &old_mask, NULL) == 0);
    assert(sigaction(SIGPIPE, &old_pipe, NULL) == 0);
    assert(sigaction(SIGUSR1, &old_usr, NULL) == 0);
    printf("C transport unit: EINTR success (%ld ticks), group/signal isolation, grandchild cleanup, fixed buffer/args refusals: ok\n",
           (long)ticks);
    return 0;
}
