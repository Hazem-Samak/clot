// Clot PowerUI backend implementation.
//
// The live PowerUI.framework is only loaded by the production operations
// below when macOS >= 26 and no test ops are installed. Offline tests
// install ClotPowerUIOps and never touch the private framework.

#import "clot_powerui.h"

#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <limits.h>
#import <objc/message.h>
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

// Compare the decomposed Objective-C types (return type and each argument
// type) exactly, matching menubar/experimental/panel/powerui.blood.
static int powerui_method_matches(Method method, const char *result,
                                  const char *const args[],
                                  unsigned int arg_count) {
    if (!method || !result || !args) {
        return 0;
    }
    if (method_getNumberOfArguments(method) != arg_count) {
        return 0;
    }
    if (!method_getTypeEncoding(method)) {
        return 0;
    }
    char ret[64];
    ret[0] = '\0';
    method_getReturnType(method, ret, sizeof(ret));
    if (strcmp(ret, result) != 0) {
        return 0;
    }
    unsigned int i = 0;
    while (i < arg_count) {
        char arg[64];
        arg[0] = '\0';
        method_getArgumentType(method, i, arg, sizeof(arg));
        if (strcmp(arg, args[i]) != 0) {
            return 0;
        }
        i += 1;
    }
    return 1;
}

static int powerui_check_required(Class cls, const char *name,
                                  BOOL class_method, const char *result,
                                  const char *const args[],
                                  unsigned int arg_count) {
    SEL sel = sel_registerName(name);
    if (!sel) {
        return 0;
    }
    Method method = class_method ? class_getClassMethod(cls, sel)
                                 : class_getInstanceMethod(cls, sel);
    return powerui_method_matches(method, result, args, arg_count);
}

static int powerui_check_enable_methods(Class cls) {
    SEL enable_sel = sel_registerName("enableMCL");
    Method enable = class_getInstanceMethod(cls, enable_sel);
    if (enable) {
        static const char *const args[] = {"@", ":"};
        if (!powerui_method_matches(enable, "v", args, 2) &&
            !powerui_method_matches(enable, "B", args, 2)) {
            return 0;
        }
    }
    SEL enable_error_sel = sel_registerName("enableMCLWithError:");
    Method enable_error = class_getInstanceMethod(cls, enable_error_sel);
    if (enable_error) {
        static const char *const args[] = {"@", ":", "^@"};
        if (!powerui_method_matches(enable_error, "B", args, 3)) {
            return 0;
        }
    }
    return 1;
}

int clot_powerui_verify_class(Class cls) {
    if (!cls) {
        return 0;
    }
    static const char *const args_alloc[] = {"@", ":"};
    if (!powerui_check_required(cls, "alloc", YES, "@", args_alloc, 2)) {
        return 0;
    }
    static const char *const args_init[] = {"@", ":", "@"};
    if (!powerui_check_required(cls, "initWithClientName:", NO, "@",
                                args_init, 3)) {
        return 0;
    }
    static const char *const args_self[] = {"@", ":"};
    if (!powerui_check_required(cls, "isMCLSupported", NO, "B", args_self,
                                2)) {
        return 0;
    }
    static const char *const args_error[] = {"@", ":", "^@"};
    if (!powerui_check_required(cls, "availableChargeLimitsWithError:", NO,
                                "@", args_error, 3)) {
        return 0;
    }
    if (!powerui_check_required(cls, "isMCLCurrentlyEnabled:", NO, "Q",
                                args_error, 3)) {
        return 0;
    }
    if (!powerui_check_required(cls, "getMCLLimitWithError:", NO, "C",
                                args_error, 3)) {
        return 0;
    }
    static const char *const args_set[] = {"@", ":", "C", "^@"};
    if (!powerui_check_required(cls, "setMCLLimit:error:", NO, "B",
                                args_set, 4)) {
        return 0;
    }
    if (!powerui_check_enable_methods(cls)) {
        return 0;
    }
    return 1;
}

int32_t clot_powerui_enable_client(id client) {
    if (!client) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    Class cls = object_getClass(client);
    if (!cls) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    static const char *const args_error[] = {"@", ":", "^@"};
    SEL enable_error_sel = sel_registerName("enableMCLWithError:");
    Method enable_error = class_getInstanceMethod(cls, enable_error_sel);
    if (enable_error) {
        if (!powerui_method_matches(enable_error, "B", args_error, 3)) {
            return CLOT_POWERUI_ERR_UNSUPPORTED;
        }
        NSError *error = nil;
        BOOL ok = [(ClotPowerUIClientProxy *)client
            enableMCLWithError:&error];
        if (!ok || error) {
            return CLOT_POWERUI_ERR_ENABLE;
        }
        return CLOT_POWERUI_OK;
    }
    static const char *const args_self[] = {"@", ":"};
    SEL enable_sel = sel_registerName("enableMCL");
    Method enable = class_getInstanceMethod(cls, enable_sel);
    if (!enable) {
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    if (powerui_method_matches(enable, "B", args_self, 2)) {
        // Exact BOOL-returning ABI: propagate NO as an enable failure.
        BOOL ok = ((BOOL (*)(id, SEL))objc_msgSend)(client, enable_sel);
        if (!ok) {
            return CLOT_POWERUI_ERR_ENABLE;
        }
        return CLOT_POWERUI_OK;
    }
    if (powerui_method_matches(enable, "v", args_self, 2)) {
        // Exact void-returning ABI.
        ((void (*)(id, SEL))objc_msgSend)(client, enable_sel);
        return CLOT_POWERUI_OK;
    }
    return CLOT_POWERUI_ERR_UNSUPPORTED;
}

static ClotPowerUIClientProxy *powerui_create_client(Class cls) {
    if (!cls) {
        return nil;
    }
    id allocated = [cls alloc];
    if (!allocated) {
        return nil;
    }
    return [(ClotPowerUIClientProxy *)allocated initWithClientName:@"Clot"];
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
    if (!cls || !clot_powerui_verify_class(cls)) {
        dlclose(handle);
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    ClotPowerUIClientProxy *client = powerui_create_client(cls);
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

static int powerui_read_enabled(ClotPowerUIClientProxy *client,
                                int *out_enabled) {
    if (!client || !out_enabled) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    NSError *error = nil;
    NSUInteger enabled = [client isMCLCurrentlyEnabled:&error];
    if (error) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    if (enabled > 1u) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    *out_enabled = (enabled == 1u) ? 1 : 0;
    return 0;
}

static int powerui_prod_is_enabled(void *ctx, int *out_enabled) {
    (void)ctx;
    if (!out_enabled || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    return powerui_read_enabled((ClotPowerUIClientProxy *)g_powerui_client,
                                out_enabled);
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
        return CLOT_POWERUI_ERR_UNSUPPORTED;
    }
    return clot_powerui_enable_client(g_powerui_client);
}

static int powerui_prod_get_limit_fresh(void *ctx, int *out_limit) {
    (void)ctx;
    if (!out_limit || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *fresh = powerui_create_client(g_powerui_class);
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

static int powerui_prod_is_enabled_fresh(void *ctx, int *out_enabled) {
    (void)ctx;
    if (!out_enabled || powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    ClotPowerUIClientProxy *fresh = powerui_create_client(g_powerui_class);
    if (!fresh) {
        return -1;
    }
    return powerui_read_enabled(fresh, out_enabled);
}

static int powerui_read_offered_limits(ClotPowerUIClientProxy *client,
                                       NSArray **out_limits) {
    if (!client || !out_limits) {
        return -1;
    }
    NSError *error = nil;
    NSArray *limits = [client availableChargeLimitsWithError:&error];
    if (error || !limits || ![limits isKindOfClass:[NSArray class]] ||
        limits.count == 0) {
        return -1;
    }
    // Validate every element is an integer CFNumber, never a float.
    for (id item in limits) {
        if (![item isKindOfClass:[NSNumber class]]) {
            return -1;
        }
        NSNumber *number = (NSNumber *)item;
        if (CFNumberIsFloatType((__bridge CFNumberRef)number)) {
            return -1;
        }
    }
    *out_limits = limits;
    return 0;
}

static int powerui_prod_available_limits(void *ctx, int *out_min,
                                         int *out_max) {
    (void)ctx;
    if (powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    NSArray *limits = nil;
    if (powerui_read_offered_limits((ClotPowerUIClientProxy *)g_powerui_client,
                                    &limits) != 0) {
        return -1;
    }
    int minimum = INT_MAX;
    int maximum = INT_MIN;
    for (id item in limits) {
        NSNumber *number = (NSNumber *)item;
        long long value = [number longLongValue];
        if (value < INT_MIN || value > INT_MAX) {
            return -1;
        }
        int int_value = (int)value;
        if (int_value < minimum) {
            minimum = int_value;
        }
        if (int_value > maximum) {
            maximum = int_value;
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

static int powerui_prod_is_limit_offered(void *ctx, int limit) {
    (void)ctx;
    if (powerui_ensure_loaded() != CLOT_POWERUI_OK) {
        return -1;
    }
    NSArray *limits = nil;
    if (powerui_read_offered_limits((ClotPowerUIClientProxy *)g_powerui_client,
                                    &limits) != 0) {
        return -1;
    }
    for (id item in limits) {
        NSNumber *number = (NSNumber *)item;
        long long value = [number longLongValue];
        if (value < INT_MIN || value > INT_MAX) {
            return -1;
        }
        if ((int)value == limit) {
            return 1;
        }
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
    out->is_limit_offered = powerui_prod_is_limit_offered;
    out->is_enabled_fresh = powerui_prod_is_enabled_fresh;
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
    int enabled_rc = ops.is_enabled(ops.ctx, &enabled);
    if (enabled_rc != 0) {
        return enabled_rc < 0 ? enabled_rc : CLOT_POWERUI_ERR_PROBE;
    }
    if (enabled != 0 && enabled != 1) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    int limit = 0;
    if (ops.get_limit(ops.ctx, &limit) != 0) {
        return CLOT_POWERUI_ERR_PROBE;
    }
    if (out_enabled) {
        *out_enabled = enabled;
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
        (!ops.get_limit_fresh && !ops.get_limit) ||
        (!ops.is_enabled_fresh && !ops.is_enabled)) {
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

    // Exact membership in the offered limits: never accept arbitrary
    // integers that macOS did not offer.
    if (ops.is_limit_offered) {
        int offered = ops.is_limit_offered(ops.ctx, effective);
        if (offered < 0) {
            return CLOT_POWERUI_ERR_PROBE;
        }
        if (offered == 0) {
            return CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE;
        }
    }

    int enabled = 0;
    int enabled_rc = ops.is_enabled(ops.ctx, &enabled);
    if (enabled_rc != 0) {
        return enabled_rc < 0 ? enabled_rc : CLOT_POWERUI_ERR_PROBE;
    }
    if (enabled != 0 && enabled != 1) {
        return CLOT_POWERUI_ERR_UNAVAILABLE;
    }
    int did_enable = 0;
    if (!enabled) {
        if (!ops.enable) {
            return CLOT_POWERUI_ERR_ENABLE;
        }
        int enable_rc = ops.enable(ops.ctx);
        if (enable_rc != 0) {
            return enable_rc < 0 ? enable_rc : CLOT_POWERUI_ERR_ENABLE;
        }
        // MCL state was mutated disabled -> enabled.
        did_enable = 1;
    }
    // When MCL was already enabled, capture the pre-write limit so a failed
    // setter can be confirmed as a pre-mutation refusal only when a fresh
    // readback proves the prior state is unchanged.
    int prior_limit = 0;
    int have_prior_limit = 0;
    if (!did_enable) {
        int prior_rc = ops.get_limit
                           ? ops.get_limit(ops.ctx, &prior_limit)
                           : (ops.get_limit_fresh
                                  ? ops.get_limit_fresh(ops.ctx, &prior_limit)
                                  : -1);
        if (prior_rc == 0) {
            have_prior_limit = 1;
        }
    }
    if (ops.set_limit(ops.ctx, effective) != 0) {
        if (did_enable) {
            // After a successful enable, a failed limit write is a partial
            // mutation and must never be reported as a pre-mutation refusal.
            return CLOT_POWERUI_ERR_PARTIAL_MUTATION;
        }
        if (!have_prior_limit) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
        // Confirming a pre-mutation refusal requires unconditional fresh
        // readback. Cached readers are never an acceptable substitute.
        if (!ops.get_limit_fresh || !ops.is_enabled_fresh) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
        int fresh_limit = 0;
        int fresh_limit_rc = ops.get_limit_fresh(ops.ctx, &fresh_limit);
        if (fresh_limit_rc != 0) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
        int fresh_enabled = 0;
        int fresh_enabled_rc =
            ops.is_enabled_fresh(ops.ctx, &fresh_enabled);
        if (fresh_enabled_rc != 0 || fresh_enabled != 1) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
        if (fresh_limit != prior_limit) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
        return CLOT_POWERUI_ERR_SET_LIMIT;
    }

    // A write has been attempted. Any fresh readback failure or
    // disagreement is an uncertain mutation, never a pre-mutation refusal.
    // Confirming the post-write state requires unconditional fresh
    // readback; cached readers are never an acceptable substitute.
    if (!ops.get_limit_fresh || !ops.is_enabled_fresh) {
        return CLOT_POWERUI_ERR_UNCERTAIN;
    }
    int readback = -1;
    int readback_rc = ops.get_limit_fresh(ops.ctx, &readback);
    if (readback_rc != 0) {
        return CLOT_POWERUI_ERR_UNCERTAIN;
    }
    int readback_enabled = 0;
    int readback_enabled_rc =
        ops.is_enabled_fresh(ops.ctx, &readback_enabled);
    if (readback_enabled_rc != 0) {
        return CLOT_POWERUI_ERR_UNCERTAIN;
    }
    if (readback_enabled != 0 && readback_enabled != 1) {
        return CLOT_POWERUI_ERR_UNCERTAIN;
    }

    if (intent_kind == CLOT_INTENT_OFF) {
        if (readback != 100 && readback_enabled != 0) {
            return CLOT_POWERUI_ERR_UNCERTAIN;
        }
    } else if (readback_enabled != 1 || readback != effective) {
        return CLOT_POWERUI_ERR_UNCERTAIN;
    }
    return CLOT_POWERUI_OK;
}
