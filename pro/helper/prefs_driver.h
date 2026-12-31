// Clot Pro helper Preferences driver.
//
// Strictly locked to Apple's MCL domain
// com.apple.smartcharging.topoffprotection. All CFPreferences access goes
// through the injectable ClotPrefsOps vtable so offline tests use an
// in-memory dictionary and never touch live preferences.
#ifndef CLOT_PREFS_DRIVER_H
#define CLOT_PREFS_DRIVER_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

#include "clot_helper_protocol.h"

enum {
    CLOT_PREFS_OK = 0,
    CLOT_PREFS_ERR_DOMAIN = -200,
    CLOT_PREFS_ERR_INVALID_ARGUMENT = -201,
    CLOT_PREFS_ERR_TYPE = -202,
    CLOT_PREFS_ERR_WRITE = -203,
    CLOT_PREFS_ERR_SYNCHRONIZE = -204,
    CLOT_PREFS_ERR_READBACK_MISMATCH = -205,
    CLOT_PREFS_ERR_READ = -206,
    CLOT_PREFS_ERR_MISSING = -207,
    CLOT_PREFS_ERR_PARTIAL_MUTATION = -208,
    CLOT_PREFS_ERR_UNCERTAIN = -209,
};

// read_key returns a +1 retained property list value, or NULL when the key
// is absent. write_key borrows value. All return 0 on success or a
// negative error code.
typedef struct {
    void *ctx;
    CFPropertyListRef (*read_key)(void *ctx, const char *domain,
                                  const char *key);
    int (*write_key)(void *ctx, const char *domain, const char *key,
                     CFPropertyListRef value);
    int (*remove_key)(void *ctx, const char *domain, const char *key);
    int (*synchronize)(void *ctx, const char *domain);
} ClotPrefsOps;

typedef struct {
    ClotPrefsOps ops;
} ClotPrefsContext;

void clot_prefs_init(ClotPrefsContext *ctx, ClotPrefsOps ops);
void clot_prefs_init_production(ClotPrefsContext *ctx);

int clot_prefs_domain_is_locked(const char *domain);

// Locked-domain accessors. Any other domain returns CLOT_PREFS_ERR_DOMAIN
// before calling the injected operations.
int clot_prefs_read_key_locked(ClotPrefsContext *ctx, const char *domain,
                               const char *key, CFPropertyListRef *out_value);
int clot_prefs_write_key_locked(ClotPrefsContext *ctx, const char *domain,
                                const char *key, CFPropertyListRef value);
int clot_prefs_remove_key_locked(ClotPrefsContext *ctx, const char *domain,
                                 const char *key);
int clot_prefs_synchronize_locked(ClotPrefsContext *ctx, const char *domain);

// Reads isManuallyChargeLimited, mclLimitValue and MCLFeatureState. Missing
// keys are distinguished from valid zero values: the _ex form reports
// per-key presence, while clot_prefs_read_mcl returns CLOT_PREFS_ERR_MISSING
// when any key is absent and CLOT_PREFS_ERR_TYPE on corrupt values.
int clot_prefs_read_mcl(ClotPrefsContext *ctx, int *out_enabled,
                        int *out_limit, int *out_feature_state);
int clot_prefs_read_mcl_ex(ClotPrefsContext *ctx, int *out_enabled,
                           int *out_limit, int *out_feature_state,
                           int *out_enabled_present,
                           int *out_limit_present,
                           int *out_feature_present);

// Returns 1 only when at least one valid, properly typed MCL key is present
// and decodes without type errors. Never returns 1 when all three keys are
// absent, and fails closed on corrupt values.
int clot_prefs_probe(ClotPrefsContext *ctx);

// Applies the intent to the MCL domain and verifies the readback with up
// to three attempts. Off removes isManuallyChargeLimited and sets
// MCLFeatureState to 0. Charge/Hold/Discharge set the enabled flag, the
// clamped 1..100 limit and MCLFeatureState to 1. Failing a mutation after a
// prior key write returns CLOT_PREFS_ERR_PARTIAL_MUTATION; a synchronize
// failure after writes or an unverifiable readback returns
// CLOT_PREFS_ERR_UNCERTAIN.
int clot_prefs_apply_mcl(ClotPrefsContext *ctx, int intent, int target,
                         int current_soc);

#endif // CLOT_PREFS_DRIVER_H
