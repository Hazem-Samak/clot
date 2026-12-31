#import "prefs_driver.h"

#include <string.h>

static CFStringRef clot_prefs_domain_string(void) {
    // Must stay identical to CLOT_PRO_MCL_DOMAIN.
    return CFSTR("com.apple.smartcharging.topoffprotection");
}

static CFStringRef clot_prefs_key_string(const char *key) {
    if (!key) {
        return NULL;
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, key,
                                     kCFStringEncodingUTF8);
}

// ---------------------------------------------------------------------------
// Production CFPreferences transport (runs as root in the helper)
// ---------------------------------------------------------------------------

static CFPropertyListRef clot_prefs_prod_read(void *ctx, const char *domain,
                                              const char *key) {
    (void)ctx;
    if (!clot_prefs_domain_is_locked(domain)) {
        return NULL;
    }
    CFStringRef key_ref = clot_prefs_key_string(key);
    if (!key_ref) {
        return NULL;
    }
    CFPropertyListRef value = CFPreferencesCopyValue(
        key_ref, clot_prefs_domain_string(), kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost);
    CFRelease(key_ref);
    return value;
}

static int clot_prefs_prod_write(void *ctx, const char *domain,
                                 const char *key, CFPropertyListRef value) {
    (void)ctx;
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    CFStringRef key_ref = clot_prefs_key_string(key);
    if (!key_ref) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    CFPreferencesSetValue(key_ref, value, clot_prefs_domain_string(),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFRelease(key_ref);
    return CLOT_PREFS_OK;
}

static int clot_prefs_prod_remove(void *ctx, const char *domain,
                                  const char *key) {
    (void)ctx;
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    CFStringRef key_ref = clot_prefs_key_string(key);
    if (!key_ref) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    CFPreferencesSetValue(key_ref, NULL, clot_prefs_domain_string(),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFRelease(key_ref);
    return CLOT_PREFS_OK;
}

static int clot_prefs_prod_synchronize(void *ctx, const char *domain) {
    (void)ctx;
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    Boolean ok = CFPreferencesSynchronize(
        clot_prefs_domain_string(), kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost);
    return ok ? CLOT_PREFS_OK : CLOT_PREFS_ERR_SYNCHRONIZE;
}

// ---------------------------------------------------------------------------
// Context setup
// ---------------------------------------------------------------------------

void clot_prefs_init(ClotPrefsContext *ctx, ClotPrefsOps ops) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops = ops;
}

void clot_prefs_init_production(ClotPrefsContext *ctx) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops.ctx = NULL;
    ctx->ops.read_key = clot_prefs_prod_read;
    ctx->ops.write_key = clot_prefs_prod_write;
    ctx->ops.remove_key = clot_prefs_prod_remove;
    ctx->ops.synchronize = clot_prefs_prod_synchronize;
}

int clot_prefs_domain_is_locked(const char *domain) {
    if (!domain) {
        return 0;
    }
    return strcmp(domain, CLOT_PRO_MCL_DOMAIN) == 0 ? 1 : 0;
}

// ---------------------------------------------------------------------------
// Locked-domain accessors
// ---------------------------------------------------------------------------

int clot_prefs_read_key_locked(ClotPrefsContext *ctx, const char *domain,
                               const char *key, CFPropertyListRef *out_value) {
    if (!ctx || !key || !out_value) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    if (!ctx->ops.read_key) {
        return CLOT_PREFS_ERR_READ;
    }
    *out_value = ctx->ops.read_key(ctx->ops.ctx, domain, key);
    return CLOT_PREFS_OK;
}

int clot_prefs_write_key_locked(ClotPrefsContext *ctx, const char *domain,
                                const char *key, CFPropertyListRef value) {
    if (!ctx || !key || !value) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    if (!ctx->ops.write_key) {
        return CLOT_PREFS_ERR_WRITE;
    }
    int rc = ctx->ops.write_key(ctx->ops.ctx, domain, key, value);
    if (rc != 0) {
        return rc < 0 ? rc : CLOT_PREFS_ERR_WRITE;
    }
    return CLOT_PREFS_OK;
}

int clot_prefs_remove_key_locked(ClotPrefsContext *ctx, const char *domain,
                                 const char *key) {
    if (!ctx || !key) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    if (!ctx->ops.remove_key) {
        return CLOT_PREFS_ERR_WRITE;
    }
    int rc = ctx->ops.remove_key(ctx->ops.ctx, domain, key);
    if (rc != 0) {
        return rc < 0 ? rc : CLOT_PREFS_ERR_WRITE;
    }
    return CLOT_PREFS_OK;
}

int clot_prefs_synchronize_locked(ClotPrefsContext *ctx, const char *domain) {
    if (!ctx) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    if (!ctx->ops.synchronize) {
        return CLOT_PREFS_ERR_SYNCHRONIZE;
    }
    int rc = ctx->ops.synchronize(ctx->ops.ctx, domain);
    if (rc != 0) {
        return rc < 0 ? rc : CLOT_PREFS_ERR_SYNCHRONIZE;
    }
    return CLOT_PREFS_OK;
}

// ---------------------------------------------------------------------------
// MCL read / apply
// ---------------------------------------------------------------------------

static int clot_prefs_value_to_int(CFPropertyListRef value, int *out_value) {
    if (!value || !out_value) {
        return CLOT_PREFS_ERR_TYPE;
    }
    CFTypeID type = CFGetTypeID(value);
    if (type == CFNumberGetTypeID()) {
        int number = 0;
        if (!CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &number)) {
            return CLOT_PREFS_ERR_TYPE;
        }
        *out_value = number;
        return CLOT_PREFS_OK;
    }
    if (type == CFBooleanGetTypeID()) {
        *out_value = CFBooleanGetValue((CFBooleanRef)value) ? 1 : 0;
        return CLOT_PREFS_OK;
    }
    return CLOT_PREFS_ERR_TYPE;
}

static int clot_prefs_read_int_key(ClotPrefsContext *ctx, const char *key,
                                   int *out_value, int *out_present) {
    if (!out_value) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    CFPropertyListRef value = NULL;
    int rc = clot_prefs_read_key_locked(ctx, CLOT_PRO_MCL_DOMAIN, key, &value);
    if (rc != CLOT_PREFS_OK) {
        return rc;
    }
    if (!value) {
        *out_value = 0;
        if (out_present) {
            *out_present = 0;
        }
        return CLOT_PREFS_OK;
    }
    if (out_present) {
        *out_present = 1;
    }
    rc = clot_prefs_value_to_int(value, out_value);
    CFRelease(value);
    return rc;
}

int clot_prefs_read_mcl_ex(ClotPrefsContext *ctx, int *out_enabled,
                           int *out_limit, int *out_feature_state,
                           int *out_enabled_present,
                           int *out_limit_present,
                           int *out_feature_present) {
    if (!ctx) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    int enabled = 0;
    int limit = 0;
    int feature = 0;
    int enabled_present = 0;
    int limit_present = 0;
    int feature_present = 0;
    int rc = clot_prefs_read_int_key(ctx, "isManuallyChargeLimited",
                                     &enabled, &enabled_present);
    if (rc != CLOT_PREFS_OK) {
        return rc;
    }
    rc = clot_prefs_read_int_key(ctx, "mclLimitValue", &limit,
                                 &limit_present);
    if (rc != CLOT_PREFS_OK) {
        return rc;
    }
    rc = clot_prefs_read_int_key(ctx, "MCLFeatureState", &feature,
                                 &feature_present);
    if (rc != CLOT_PREFS_OK) {
        return rc;
    }
    if (out_enabled) {
        *out_enabled = enabled != 0 ? 1 : 0;
    }
    if (out_limit) {
        *out_limit = limit;
    }
    if (out_feature_state) {
        *out_feature_state = feature;
    }
    if (out_enabled_present) {
        *out_enabled_present = enabled_present;
    }
    if (out_limit_present) {
        *out_limit_present = limit_present;
    }
    if (out_feature_present) {
        *out_feature_present = feature_present;
    }
    return CLOT_PREFS_OK;
}

int clot_prefs_read_mcl(ClotPrefsContext *ctx, int *out_enabled,
                        int *out_limit, int *out_feature_state) {
    if (!ctx) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    int enabled = 0;
    int limit = 0;
    int feature = 0;
    int enabled_present = 0;
    int limit_present = 0;
    int feature_present = 0;
    int rc = clot_prefs_read_mcl_ex(ctx, &enabled, &limit, &feature,
                                    &enabled_present, &limit_present,
                                    &feature_present);
    if (rc != CLOT_PREFS_OK) {
        return rc;
    }
    if (!enabled_present || !limit_present || !feature_present) {
        return CLOT_PREFS_ERR_MISSING;
    }
    if (out_enabled) {
        *out_enabled = enabled;
    }
    if (out_limit) {
        *out_limit = limit;
    }
    if (out_feature_state) {
        *out_feature_state = feature;
    }
    return CLOT_PREFS_OK;
}

int clot_prefs_probe(ClotPrefsContext *ctx) {
    if (!ctx) {
        return 0;
    }
    static const char *const keys[3] = {
        "isManuallyChargeLimited",
        "mclLimitValue",
        "MCLFeatureState",
    };
    int present_count = 0;
    size_t i = 0;
    while (i < 3) {
        CFPropertyListRef value = NULL;
        int rc = clot_prefs_read_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                            keys[i], &value);
        if (rc != CLOT_PREFS_OK) {
            return 0;
        }
        if (value) {
            int decoded = 0;
            int type_rc = clot_prefs_value_to_int(value, &decoded);
            CFRelease(value);
            if (type_rc != CLOT_PREFS_OK) {
                return 0;
            }
            present_count += 1;
        }
        i += 1;
    }
    return present_count > 0 ? 1 : 0;
}

static CFPropertyListRef clot_prefs_make_int(int value) {
    return CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &value);
}

int clot_prefs_apply_mcl(ClotPrefsContext *ctx, int intent, int target,
                         int current_soc) {
    if (!ctx) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (!ctx->ops.read_key || !ctx->ops.write_key || !ctx->ops.remove_key ||
        !ctx->ops.synchronize) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (intent != CLOT_INTENT_CHARGE && intent != CLOT_INTENT_HOLD &&
        intent != CLOT_INTENT_DISCHARGE && intent != CLOT_INTENT_OFF) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (current_soc < 0 || current_soc > 100) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (target < 0 || target > 100) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if ((intent == CLOT_INTENT_CHARGE ||
         intent == CLOT_INTENT_DISCHARGE) &&
        target < 1) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }
    if (intent == CLOT_INTENT_HOLD && target == 0 && current_soc < 1) {
        return CLOT_PREFS_ERR_INVALID_ARGUMENT;
    }

    int rc = CLOT_PREFS_OK;
    int is_off = 0;
    int effective = 0;
    int mutated = 0;

    if (intent == CLOT_INTENT_OFF) {
        is_off = 1;
        // RE report 6.7: off disables the defaults charge limit rather than
        // restoring a previously saved Apple value.
        rc = clot_prefs_remove_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                          "isManuallyChargeLimited");
        if (rc != CLOT_PREFS_OK) {
            return rc;
        }
        mutated = 1;
        CFPropertyListRef state = clot_prefs_make_int(0);
        if (!state) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
        rc = clot_prefs_write_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                         "MCLFeatureState", state);
        CFRelease(state);
        if (rc != CLOT_PREFS_OK) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
    } else {
        effective = target;
        if (intent == CLOT_INTENT_HOLD && effective <= 0) {
            effective = current_soc;
        }
        if (effective < 1 || effective > 100) {
            return CLOT_PREFS_ERR_INVALID_ARGUMENT;
        }
        rc = clot_prefs_write_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                         "isManuallyChargeLimited",
                                         kCFBooleanTrue);
        if (rc != CLOT_PREFS_OK) {
            return rc;
        }
        mutated = 1;
        CFPropertyListRef limit_value = clot_prefs_make_int(effective);
        if (!limit_value) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
        rc = clot_prefs_write_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                         "mclLimitValue", limit_value);
        CFRelease(limit_value);
        if (rc != CLOT_PREFS_OK) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
        CFPropertyListRef state = clot_prefs_make_int(1);
        if (!state) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
        rc = clot_prefs_write_key_locked(ctx, CLOT_PRO_MCL_DOMAIN,
                                         "MCLFeatureState", state);
        CFRelease(state);
        if (rc != CLOT_PREFS_OK) {
            return CLOT_PREFS_ERR_PARTIAL_MUTATION;
        }
    }
    if (!mutated) {
        return CLOT_PREFS_ERR_PARTIAL_MUTATION;
    }

    rc = clot_prefs_synchronize_locked(ctx, CLOT_PRO_MCL_DOMAIN);
    if (rc != CLOT_PREFS_OK) {
        return CLOT_PREFS_ERR_UNCERTAIN;
    }

    // RE report 6.4: readback is retried up to three attempts.
    int attempt = 0;
    while (attempt < 3) {
        int enabled = 0;
        int limit = 0;
        int feature = 0;
        int enabled_present = 0;
        int limit_present = 0;
        int feature_present = 0;
        int read_rc = clot_prefs_read_mcl_ex(
            ctx, &enabled, &limit, &feature, &enabled_present, &limit_present,
            &feature_present);
        if (read_rc == CLOT_PREFS_OK) {
            if (is_off) {
                // Off requires isManuallyChargeLimited absent/false and an
                // explicit MCLFeatureState == 0 (present, not all-NULL).
                int enabled_ok = (!enabled_present || enabled == 0) ? 1 : 0;
                int feature_ok =
                    (feature_present && feature == 0) ? 1 : 0;
                if (enabled_ok && feature_ok) {
                    return CLOT_PREFS_OK;
                }
            } else if (enabled_present && enabled == 1 && limit_present &&
                       limit == effective && feature_present && feature == 1) {
                return CLOT_PREFS_OK;
            }
        }
        attempt += 1;
    }
    return CLOT_PREFS_ERR_UNCERTAIN;
}
