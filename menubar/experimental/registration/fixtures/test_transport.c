// Ordinary-user C unit test for the production registration transport with
// a fixture fake command substituted for /usr/bin/pmset in registration_fixture.c.
// Verifies waitpid/poll EINTR handling under a real interval signal and strict
// buffer/argument refusals. Never runs /usr/bin/pmset or any power operation.
#define _DARWIN_C_SOURCE 1
#include <assert.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#include "registration_fixture.c"

static volatile sig_atomic_t ticks = 0;
static void on_alarm(int sig) { (void)sig; ticks++; }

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

    // SIGALRM every 20 ms without SA_RESTART interrupts poll/nanosleep/waitpid
    // while the fake command sleeps 300 ms before emitting two strict rows.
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
    printf("C transport unit: EINTR success (%ld signal ticks), fixed buffer/args refusals: ok\n", (long)ticks);
    return 0;
}
