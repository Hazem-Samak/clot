// Clot PowerUI backend implementation.
//
// The live PowerUI.framework is only loaded by the production operations
// below when macOS >= 26 and no test ops are installed. Offline tests
// install ClotPowerUIOps and never touch the private framework.

#import "clot_powerui.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <limits.h>
#import <objc/runtime.h>
#include <string.h>

// Typed view of the private PowerUISmartChargeClient selectors. The
// production loader verifies the runtime method signatures before use.
@interface ClotPowerUIClientProxy : NSObject
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray *)availableChargeLimitsWithError:(NSError **)error;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error;
- (void)enableMCL;
- (BOOL)enableMCLWithError:(NSError **)error;
@end

static void *g_powerui_handle = NULL;
static Class g_powerui_class = Nil;
static id g_powerui_client = nil;
static int g_powerui_load_state = 0; // 0 unloaded, 1 loaded, -1 failed

static ClotPowerUIOps g_ops;
static int g_has_ops = 0;
static int32_t g_macos_override = 0;

// ---------------------------------------------------------------------------
// Runtime version and signature checks
// ---------------------------------------------------------------------------

int32_t clot_powerui_macos_major(void) {
    if (g_macos_override > 0) {
        return g_macos_override;
    }
    NSOperatingSystemVersion version =
        NSProcessInfo.processInfo.operatingSystemVersion;
    return (int32_t)version.majorVersion;
}

void clot_powerui_install_ops(const ClotPowerUIOps *ops) {
    if (ops) {
        g_ops = *ops;
        g_has_ops = 1;
    } else {
        memset(&g_ops, 0, sizeof(g_ops));
        g_has_ops = 0;
    }
}

void clot_powerui_set_macos_major_override(int32_t major) {
    g_macos_override = major > 0 ? major : 0;
}

static int powerui_check_method(Class cls, const char *name,
                                unsigned int expected_args,
                                BOOL class_method, BOOL object_return) {
    SEL sel = sel_registerName(name);
    Method method = class_method ? class_getClassMethod(cls, sel)
                                 : class_getInstanceMethod(cls, sel);
    if (!method) {
        return 0;
    }
    if (method_getNumberOfArguments(method) != expected_args) {
        return 0;
    }
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding || encoding[0] == '\0' || encoding[0] == 'v') {
        return 0;
    }
    if (object_return && encoding[0] != '@') {
        return 0;
    }
    return 1;
}

static int powerui_verify_class(Class cls) {
    if (!cls) {
        return 0;
    }
    // alloc (class method, object return)
    if (!powerui_check_method(cls, "alloc", 2, YES, YES)) {
        return 0;
    }
    // initWithClientName: (self, _cmd, name)
    if (!powerui_check_method(cls, "initWithClientName:", 3, NO, YES)) {
        return 0;
    }
    // isMCLSupported (self, _cmd)
    if (!powerui_check_method(cls, "isMCLSupported", 2, NO, NO)) {
        return 0;
    }
    // availableChargeLimitsWithError: (self, _cmd, error)
    if (!powerui_check_method(cls, "availableChargeLimitsWithError:", 3, NO,
                              YES)) {
        return 0;
    }
    // isMCLCurrentlyEnabled: (self, _cmd, error)
    if (!powerui_check_method(cls, "isMCLCurrentlyEnabled:", 3, NO, NO)) {
        return 0;
    }
    // getMCLLimitWithError: (self, _cmd, error)
    if (!powerui_check_method(cls, "getMCLLimitWithError:", 3, NO, NO)) {
        return 0;
    }
    // setMCLLimit:error: (self, _cmd, limit, error)
    if (!powerui_check_method(cls, "setMCLLimit:error:", 4, NO, NO)) {
        return 0;
    }
    // Optional enableMCL / enableMCLWithError:.
    Method enable = class_getInstanceMethod(cls, sel_registerName("enableMCL"));
    if (enable && method_getNumberOfArguments(enable) != 2) {
        return 0;
    }
    Method enable_error = class_getInstanceMethod(
        cls, sel_registerName("enableMCLWithError:"));
    if (enable_error && method_getNumberOfArguments(enable_error) != 3) {
        return 0;
    }
    return 1;
}

static int powerui_ensure_loaded(void) {
    if (g_powerui_load_state > 0) {
        return CLOT_POWERUI_OK;
    }
    if (g_powerui_load_state < 0) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    g_powerui_load_state = -1;
    if (clot_powerui_macos_major() < 26) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    void *handle = dlopen(
        "/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI",
        RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    Class cls = objc_getClass("PowerUISmartChargeClient");
    if (!cls) {
        cls = NSClassFromString(@"PowerUISmartChargeClient");
    }
    if (!cls || !powerui_verify_class(cls)) {
        dlclose(handle);
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    id allocated = [cls alloc];
    ClotPowerUIClientProxy *client =
        [(ClotPowerUIClientProxy *)allocated initWithClientName:@"Clot"];
    if (!client) {
        dlclose(handle);
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    g_powerui_handle = handle;
    g_powerui_class = cls;
    g_powerui_client = client;
    g_powerui_load_state = 1;
    return CLOT_POWERUI_OK;
}

// ---------------------------------------------------------------------------
// Production PowerUI operations
// ---------------------------------------------------------------------------

static int powerui_prod_is_supported(void *ctx) {
    (void)ctx;
    if (powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    return [client isMCLSupported] ? 1 : 0;
}

static int powerui_prod_is_enabled(void *ctx, int *out_enabled) {
    (void)ctx;
    if (!out_enabled || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    NSError *error = nil;
    NSUInteger enabled = [client isMCLCurrentlyEnabled:&error];
    if (error) {
        return -1;
    }
    *out_enabled = (enabled == 1u) ? 1 : 0;
    return 0;
}

static int powerui_prod_get_limit(void *ctx, int *out_limit) {
    (void)ctx;
    if (!out_limit || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    NSError *error = nil;
    uint8_t limit = [client getMCLLimitWithError:&error];
    if (error) {
        return -1;
    }
    *out_limit = (int)limit;
    return 0;
}

static int powerui_prod_set_limit(void *ctx, int limit) {
    (void)ctx;
    if (limit < 0 || limit > 255 || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    NSError *error = nil;
    BOOL ok = [client setMCLLimit:(uint8_t)limit error:&error];
    if (!ok || error) {
        return -1;
    }
    return 0;
}

static int powerui_prod_enable(void *ctx) {
    (void)ctx;
    if (powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    if ([client respondsToSelector:@selector(enableMCL)]) {
        [client enableMCL];
        return 0;
    }
    if ([client respondsToSelector:@selector(enableMCLWithError:)]) {
        NSError *error = nil;
        BOOL ok = [client enableMCLWithError:&error];
        if (!ok || error) {
            return -1;
        }
        return 0;
    }
    return 0;
}

static int powerui_prod_get_limit_fresh(void *ctx, int *out_limit) {
    (void)ctx;
    if (!out_limit || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    Class cls = g_powerui_class;
    if (!cls) {
        return -1;
    }
    id allocated = [cls alloc];
    ClotPowerUIClientProxy *fresh =
        [(ClotPowerUIClientProxy *)allocated initWithClientName:@"Clot"];
    if (!fresh) {
        return -1;
    }
    NSError *error = nil;
    uint8_t limit = [fresh getMCLLimitWithError:&error];
    if (error) {
        return -1;
    }
    *out_limit = (int)limit;
    return 0;
}

static int powerui_prod_available_limits(void *ctx, int *out_min,
                                         int *out_max) {
    (void)ctx;
    if (powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *client =
        (ClotPowerUIClientProxy *)g_powerui_client;
    NSError *error = nil;
    NSArray *limits = [client availableChargeLimitsWithError:&error];
    if (error || !limits || ![limits isKindOfClass:[NSArray class]] ||
        limits.count == 0) {
        return -1;
    }
    int minimum = INT_MAX;
    int maximum = INT_MIN;
    for (id item in limits) {
        if (![item isKindOfClass:[NSNumber class]]) {
            continue;
        }
        int value = [(NSNumber *)item intValue];
        if (value < minimum) {
            minimum = value;
        }
        if (value > maximum) {
            maximum = value;
        }
    }
    if (minimum == INT_MAX) {
        return -1;
    }
    if (out_min) {
        *out_min = minimum;
    }
    if (out_max) {
        *out_max = maximum;
    }
    return 0;
}

// ---------------------------------------------------------------------------
// Operations resolution and C ABI
// ---------------------------------------------------------------------------

static int32_t powerui_resolve_ops(ClotPowerUIOps *out) {
    if (!out) {
        return CLOT_POWERUI_ERR_INVALID_ARGUMENT;
    }
    if (clot_powerui_macos_major() < 26) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    if (g_has_ops) {
        *out = g_ops;
        return CLOT_POWERUI_OK;
    }
    int rc = powerui_ensure_loaded();
    if (rc != CLOT_POWERUI_OK) {
        return rc;
    }
    out->ctx = NULL;
    out->is_supported = powerui_prod_is_supported;
    out->is_enabled = powerui_prod_is_enabled;
    out->get_limit = powerui_prod_get_limit;
    out->set_limit = powerui_prod_set_limit;
    out->enable = powerui_prod_enable;
    out->get_limit_fresh = powerui_prod_get_limit_fresh;
    out->available_limits = powerui_prod_available_limits;
    return CLOT_POWERUI_OK;
}

int32_t clot_powerui_probe(int32_t *out_supported, int32_t *out_enabled,
                           int32_t *out_limit) {
    if (out_supported) {
        *out_supported = 0;
    }
    if (out_enabled) {
        *out_enabled = 0;
    }
    if (out_limit) {
        *out_limit = 0;
    }
    ClotPowerUIOps ops;
    int32_t rc = powerui_resolve_ops(&ops);
    if (rc != CLOT_POWERUI_OK) {
        return rc;
    }
    if (!ops.is_supported || !ops.is_enabled || !ops.get_limit) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    int supported = ops.is_supported(ops.ctx);
    if (supported < 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    if (out_supported) {
        *out_supported = supported ? 1 : 0;
    }
    if (!supported) {
        return CLOT_POWERUI_OK;
    }
    int enabled = 0;
    if (ops.is_enabled(ops.ctx, &enabled) != 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    int limit = 0;
    if (ops.get_limit(ops.ctx, &limit) != 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    if (out_enabled) {
        *out_enabled = enabled ? 1 : 0;
    }
    if (out_limit) {
        *out_limit = limit;
    }
    return CLOT_POWERUI_OK;
}

int32_t clot_powerui_apply_intent(int32_t intent_kind, int32_t target,
                                  int32_t current_soc) {
    ClotPowerUIOps ops;
    int32_t rc = powerui_resolve_ops(&ops);
    if (rc != CLOT_POWERUI_OK) {
        return rc;
    }
    if (!ops.is_supported || !ops.is_enabled || !ops.set_limit ||
        (!ops.get_limit_fresh && !ops.get_limit)) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }

    int effective = 0;
    switch (intent_kind) {
    case CLOT_INTENT_CHARGE:
    case CLOT_INTENT_DISCHARGE:
        if (target < 80 || target > 100) {
            return CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE;
        }
        effective = target;
        break;
    case CLOT_INTENT_HOLD:
        effective = target > 0 ? target : current_soc;
        if (effective < 80 || effective > 100) {
            return CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE;
        }
        break;
    case CLOT_INTENT_OFF:
        // RE report: off writes MCL 100%.
        effective = 100;
        break;
    default:
        return CLOT_POWERUI_ERR_INVALID_ARGUMENT;
    }

    int supported = ops.is_supported(ops.ctx);
    if (supported < 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    if (supported == 0) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }

    int enabled = 0;
    if (ops.is_enabled(ops.ctx, &enabled) != 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    if (!enabled && ops.enable) {
        if (ops.enable(ops.ctx) != 0) {
            return CLOT_POWERUI_ERR_ENABLE;
        }
    }
    if (ops.set_limit(ops.ctx, effective) != 0) {
        return CLOT_POWERUI_ERR_SET_LIMIT;
    }

    // Verify readback with a fresh client when available.
    int readback = -1;
    if (ops.get_limit_fresh) {
        if (ops.get_limit_fresh(ops.ctx, &readback) != 0) {
            return CLOT_POWERUI_ERR_READBACK;
        }
    } else {
        if (ops.get_limit(ops.ctx, &readback) != 0) {
            return CLOT_POWERUI_ERR_READBACK;
        }
    }
    if (readback != effective) {
        return CLOT_POWERUI_ERR_READBACK;
    }
    return CLOT_POWERUI_OK;
}
