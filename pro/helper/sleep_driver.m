#import "sleep_driver.h"

#import <IOKit/pwr_mgt/IOPMLib.h>

#include <string.h>

// ---------------------------------------------------------------------------
// Production IOPM assertions
// ---------------------------------------------------------------------------

static int clot_sleep_prod_create(void *ctx, int kind, uint32_t *out_id) {
    (void)ctx;
    if (!out_id) {
        return CLOT_SLEEP_ERR_CREATE;
    }
    CFStringRef type = kIOPMAssertionTypePreventSystemSleep;
    if (kind == CLOT_SLEEP_ASSERTION_IDLE) {
        type = kIOPMAssertionTypePreventUserIdleSystemSleep;
    }
    IOPMAssertionID assertion = 0;
    IOReturn result = IOPMAssertionCreateWithName(
        type, kIOPMAssertionLevelOn,
        CFSTR("Clot Pro active charging control"), &assertion);
    if (result != kIOReturnSuccess) {
        return CLOT_SLEEP_ERR_CREATE;
    }
    *out_id = (uint32_t)assertion;
    return CLOT_SLEEP_OK;
}

static void clot_sleep_prod_release(void *ctx, uint32_t id) {
    (void)ctx;
    if (id != 0) {
        IOPMAssertionRelease((IOPMAssertionID)id);
    }
}

// ---------------------------------------------------------------------------
// Context setup
// ---------------------------------------------------------------------------

void clot_sleep_init(ClotSleepContext *ctx, ClotSleepOps ops) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops = ops;
}

void clot_sleep_init_production(ClotSleepContext *ctx) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops.ctx = NULL;
    ctx->ops.create_assertion = clot_sleep_prod_create;
    ctx->ops.release_assertion = clot_sleep_prod_release;
}

// ---------------------------------------------------------------------------
// Policy and restore
// ---------------------------------------------------------------------------

int clot_sleep_restore_all(ClotSleepContext *ctx) {
    if (!ctx) {
        return CLOT_SLEEP_ERR_INVALID_ARGUMENT;
    }
    if (ctx->idle_held) {
        if (ctx->ops.release_assertion) {
            ctx->ops.release_assertion(ctx->ops.ctx, ctx->idle_id);
        }
        ctx->idle_held = 0;
        ctx->idle_id = 0;
    }
    if (ctx->system_held) {
        if (ctx->ops.release_assertion) {
            ctx->ops.release_assertion(ctx->ops.ctx, ctx->system_id);
        }
        ctx->system_held = 0;
        ctx->system_id = 0;
    }
    return CLOT_SLEEP_OK;
}

int clot_sleep_set_policy(ClotSleepContext *ctx, int allow_sleep,
                          int prevent_idle, int prevent_system) {
    if (!ctx) {
        return CLOT_SLEEP_ERR_INVALID_ARGUMENT;
    }
    if ((allow_sleep != 0 && allow_sleep != 1) ||
        (prevent_idle != 0 && prevent_idle != 1) ||
        (prevent_system != 0 && prevent_system != 1)) {
        return CLOT_SLEEP_ERR_INVALID_ARGUMENT;
    }
    if (allow_sleep != 0) {
        return clot_sleep_restore_all(ctx);
    }
    if ((prevent_idle != 0 || prevent_system != 0) &&
        !ctx->ops.create_assertion) {
        return CLOT_SLEEP_ERR_CREATE;
    }
    int acquired_system = 0;
    if (prevent_system != 0) {
        if (!ctx->system_held) {
            uint32_t id = 0;
            int rc = ctx->ops.create_assertion(
                ctx->ops.ctx, CLOT_SLEEP_ASSERTION_SYSTEM, &id);
            if (rc != CLOT_SLEEP_OK) {
                return rc < 0 ? rc : CLOT_SLEEP_ERR_CREATE;
            }
            ctx->system_id = id;
            ctx->system_held = 1;
            acquired_system = 1;
        }
    } else if (ctx->system_held) {
        if (ctx->ops.release_assertion) {
            ctx->ops.release_assertion(ctx->ops.ctx, ctx->system_id);
        }
        ctx->system_held = 0;
        ctx->system_id = 0;
    }
    if (prevent_idle != 0) {
        if (!ctx->idle_held) {
            uint32_t id = 0;
            int rc = ctx->ops.create_assertion(
                ctx->ops.ctx, CLOT_SLEEP_ASSERTION_IDLE, &id);
            if (rc != CLOT_SLEEP_OK) {
                if (acquired_system) {
                    if (ctx->ops.release_assertion) {
                        ctx->ops.release_assertion(ctx->ops.ctx,
                                                   ctx->system_id);
                    }
                    ctx->system_held = 0;
                    ctx->system_id = 0;
                }
                return rc < 0 ? rc : CLOT_SLEEP_ERR_CREATE;
            }
            ctx->idle_id = id;
            ctx->idle_held = 1;
        }
    } else if (ctx->idle_held) {
        if (ctx->ops.release_assertion) {
            ctx->ops.release_assertion(ctx->ops.ctx, ctx->idle_id);
        }
        ctx->idle_held = 0;
        ctx->idle_id = 0;
    }
    return CLOT_SLEEP_OK;
}

int clot_sleep_idle_held(const ClotSleepContext *ctx) {
    if (!ctx) {
        return 0;
    }
    return ctx->idle_held ? 1 : 0;
}

int clot_sleep_system_held(const ClotSleepContext *ctx) {
    if (!ctx) {
        return 0;
    }
    return ctx->system_held ? 1 : 0;
}
