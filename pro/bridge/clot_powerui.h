// Clot PowerUI backend (unprivileged; used by both Clot Basic and Clot Pro).
//
// Runtime capability probing: checks macOS >= 26, dlopens PowerUI.framework
// and verifies the ObjC method signatures before use. There is no hardware
// model or build-number hardcoding. Offline tests inject ClotPowerUIOps so
// the live framework is never loaded.
#ifndef CLOT_POWERUI_H
#define CLOT_POWERUI_H

#include <stdint.h>

#include "../helper/clot_helper_protocol.h"

enum {
    CLOT_POWERUI_OK = 0,
    CLOT_POWERUI_ERR_UNSUPPORTED = -1,
    CLOT_POWERUI_ERR_UNAVAILABLE = -2,
    CLOT_POWERUI_ERR_PROBE = -3,
    CLOT_POWERUI_ERR_INVALID_ARGUMENT = -4,
    CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE = -5,
    CLOT_POWERUI_ERR_ENABLE = -6,
    CLOT_POWERUI_ERR_SET_LIMIT = -7,
    CLOT_POWERUI_ERR_READBACK = -8,
};

// Injectable PowerUI operations. All functions return 0 on success (or
// 1/0 for is_supported) and a negative value on error. enable,
// get_limit_fresh and available_limits are optional and may be NULL.
typedef struct {
    void *ctx;
    int (*is_supported)(void *ctx);
    int (*is_enabled)(void *ctx, int *out_enabled);
    int (*get_limit)(void *ctx, int *out_limit);
    int (*set_limit)(void *ctx, int limit);
    int (*enable)(void *ctx);
    int (*get_limit_fresh)(void *ctx, int *out_limit);
    int (*available_limits)(void *ctx, int *out_min, int *out_max);
} ClotPowerUIOps;

// Test/integration hooks. install_ops(NULL) restores the production
// implementation. set_macos_major_override(0) restores the real OS version.
void clot_powerui_install_ops(const ClotPowerUIOps *ops);
void clot_powerui_set_macos_major_override(int32_t major);

// C ABI for Blood.
int32_t clot_powerui_macos_major(void);
int32_t clot_powerui_probe(int32_t *out_supported, int32_t *out_enabled,
                           int32_t *out_limit);
int32_t clot_powerui_apply_intent(int32_t intent_kind, int32_t target,
                                  int32_t current_soc);

#endif // CLOT_POWERUI_H
