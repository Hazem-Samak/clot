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

// Protocol constants added by the helper worker. Guarded fallbacks keep the
// bridge buildable independently; values must stay in sync with
// pro/helper/clot_helper_protocol.h.
#ifndef CLOT_HELPER_ERR_PARTIAL_MUTATION
#define CLOT_HELPER_ERR_PARTIAL_MUTATION -20
#endif
#ifndef CLOT_HELPER_ERR_UNCERTAIN
#define CLOT_HELPER_ERR_UNCERTAIN -21
#endif
#ifndef CLOT_HELPER_ERR_RESTORE_FAILED
#define CLOT_HELPER_ERR_RESTORE_FAILED -22
#endif
#ifndef CLOT_HELPER_ERR_BUSY
#define CLOT_HELPER_ERR_BUSY -23
#endif
#ifndef CLOT_XPC_OP_RELEASE_DISCHARGE
#define CLOT_XPC_OP_RELEASE_DISCHARGE "release_discharge"
#endif
#ifndef CLOT_XPC_KEY_MUTATED
#define CLOT_XPC_KEY_MUTATED "mutated"
#endif
#ifndef CLOT_XPC_KEY_PREVENT_SYSTEM
#define CLOT_XPC_KEY_PREVENT_SYSTEM "prevent_system"
#endif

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
    // MCL was enabled (disabled -> enabled mutation) and the subsequent
    // setMCLLimit write failed. The caller must halt/suspend instead of
    // treating this as a pre-mutation refusal or falling back.
    CLOT_POWERUI_ERR_PARTIAL_MUTATION = -20,
    // A write was attempted and the fresh post-write readback failed or
    // disagreed. The caller must not treat this as a pre-mutation refusal.
    CLOT_POWERUI_ERR_UNCERTAIN = -21,
};

// Injectable PowerUI operations. All functions return 0 on success (or
// 1/0 for is_supported / is_limit_offered) and a negative value on error.
// enable, get_limit_fresh, is_enabled_fresh, available_limits and
// is_limit_offered are optional and may be NULL.
typedef struct {
    void *ctx;
    int (*is_supported)(void *ctx);
    int (*is_enabled)(void *ctx, int *out_enabled);
    int (*get_limit)(void *ctx, int *out_limit);
    int (*set_limit)(void *ctx, int limit);
    int (*enable)(void *ctx);
    int (*get_limit_fresh)(void *ctx, int *out_limit);
    int (*available_limits)(void *ctx, int *out_min, int *out_max);
    // Exact membership in the limits currently offered by PowerUI.
    int (*is_limit_offered)(void *ctx, int limit);
    // Fresh client enabled-state readback used after a write.
    int (*is_enabled_fresh)(void *ctx, int *out_enabled);
} ClotPowerUIOps;

// Test/integration hooks. install_ops(NULL) restores the production
// implementation. set_macos_major_override(0) restores the real OS version.
void clot_powerui_install_ops(const ClotPowerUIOps *ops);
void clot_powerui_set_macos_major_override(int32_t major);

#include <objc/runtime.h>
// Pure runtime signature verification for PowerUISmartChargeClient.
// Returns 1 only when every required selector exists with the exact
// decomposed Objective-C return/argument type encodings and any optional
// enable selector that exists also has an exact valid signature.
int clot_powerui_verify_class(Class cls);

// Test/integration hook: invokes the exact verified enable path against a
// PowerUISmartChargeClient-compatible object without loading PowerUI.
// Production callers use clot_powerui_apply_intent.
int32_t clot_powerui_enable_client(id client);

// C ABI for Blood.
int32_t clot_powerui_macos_major(void);
int32_t clot_powerui_probe(int32_t *out_supported, int32_t *out_enabled,
                           int32_t *out_limit);
int32_t clot_powerui_apply_intent(int32_t intent_kind, int32_t target,
                                  int32_t current_soc);

#endif // CLOT_POWERUI_H
