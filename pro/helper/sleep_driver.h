// Clot Pro helper sleep assertion driver.
//
// Tracks held IOPM assertions and releases them on helper reset. All
// assertion creation/release goes through the injectable ClotSleepOps
// vtable so offline tests never create live assertions.
#ifndef CLOT_SLEEP_DRIVER_H
#define CLOT_SLEEP_DRIVER_H

#include <stdint.h>

enum {
    CLOT_SLEEP_OK = 0,
    CLOT_SLEEP_ERR_CREATE = -300,
    CLOT_SLEEP_ERR_INVALID_ARGUMENT = -301,
};

enum {
    CLOT_SLEEP_ASSERTION_IDLE = 0,
    CLOT_SLEEP_ASSERTION_SYSTEM = 1,
};

typedef struct {
    void *ctx;
    // kind is CLOT_SLEEP_ASSERTION_IDLE or CLOT_SLEEP_ASSERTION_SYSTEM.
    int (*create_assertion)(void *ctx, int kind, uint32_t *out_id);
    void (*release_assertion)(void *ctx, uint32_t id);
} ClotSleepOps;

typedef struct {
    ClotSleepOps ops;
    int idle_held;
    uint32_t idle_id;
    int system_held;
    uint32_t system_id;
} ClotSleepContext;

void clot_sleep_init(ClotSleepContext *ctx, ClotSleepOps ops);
void clot_sleep_init_production(ClotSleepContext *ctx);

// allow_sleep != 0 releases all held assertions. allow_sleep == 0 holds the
// system sleep assertion when prevent_system != 0 and the idle sleep
// assertion when prevent_idle != 0. Releasing an assertion that is not held
// is a no-op. If acquiring a later assertion fails, any assertion newly
// acquired in the same call is released so nothing leaks.
int clot_sleep_set_policy(ClotSleepContext *ctx, int allow_sleep,
                          int prevent_idle, int prevent_system);
int clot_sleep_restore_all(ClotSleepContext *ctx);

int clot_sleep_idle_held(const ClotSleepContext *ctx);
int clot_sleep_system_held(const ClotSleepContext *ctx);

#endif // CLOT_SLEEP_DRIVER_H
