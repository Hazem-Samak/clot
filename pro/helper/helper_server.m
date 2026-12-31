#import "helper_server.h"

#import <Security/Security.h>

#include <bsm/libbsm.h>
#include <limits.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// ---------------------------------------------------------------------------
// Peer verification
// ---------------------------------------------------------------------------

int clot_helper_peer_authorized(const char *identifier,
                                const char *client_team,
                                const char *helper_team, int helper_is_adhoc,
                                int code_valid, const char *client_path,
                                const char *helper_path) {
    if (!code_valid) {
        return 0;
    }
    if (!identifier) {
        return 0;
    }
    if (strcmp(identifier, CLOT_PRO_HELPER_APP_BUNDLE_ID) != 0) {
        return 0;
    }
    int helper_has_team =
        (helper_team && helper_team[0] != '\0') ? 1 : 0;
    if (!helper_is_adhoc) {
        // Signed helper: require a non-empty helper Team ID and an identical
        // non-empty client Team ID. Missing teams fail closed.
        if (!helper_has_team) {
            return 0;
        }
        if (!client_team || client_team[0] == '\0') {
            return 0;
        }
        return strcmp(client_team, helper_team) == 0 ? 1 : 0;
    }
    // Ad-hoc helper (local development build): contradictory ad-hoc state
    // with a Team ID fails closed. Otherwise require the exact sibling app
    // executable inside the same non-empty bundle prefix.
    if (helper_has_team) {
        return 0;
    }
    if (!client_path || !helper_path || client_path[0] == '\0' ||
        helper_path[0] == '\0') {
        return 0;
    }
    static const char *const helper_suffix = "/Contents/MacOS/ClotProHelper";
    static const char *const client_suffix = "/Contents/MacOS/Clot";
    size_t helper_len = strlen(helper_path);
    size_t helper_suffix_len = strlen(helper_suffix);
    if (helper_len <= helper_suffix_len) {
        return 0;
    }
    if (strcmp(helper_path + helper_len - helper_suffix_len, helper_suffix) !=
        0) {
        return 0;
    }
    size_t prefix_len = helper_len - helper_suffix_len;
    if (prefix_len == 0 || helper_path[0] != '/') {
        return 0;
    }
    size_t client_suffix_len = strlen(client_suffix);
    if (strlen(client_path) != prefix_len + client_suffix_len) {
        return 0;
    }
    if (strncmp(client_path, helper_path, prefix_len) != 0) {
        return 0;
    }
    if (strcmp(client_path + prefix_len, client_suffix) != 0) {
        return 0;
    }
    return 1;
}

static int clot_helper_team_string_valid(const char *team) {
    if (!team || team[0] == '\0') {
        return 0;
    }
    const char *p = team;
    while (*p) {
        char c = *p;
        int ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                 (c >= '0' && c <= '9');
        if (!ok) {
            return 0;
        }
        p += 1;
    }
    return 1;
}

int clot_helper_verify_peer_audit_token(const audit_token_t *token) {
    if (!token) {
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }

    // Determine our own signing identity first: it selects the validation
    // policy. Any lookup failure fails closed; never default to ad-hoc.
    NSString *helper_team = nil;
    int helper_is_adhoc = 0;
    SecCodeRef self_code = NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &self_code) != errSecSuccess ||
        !self_code) {
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }
    CFDictionaryRef self_info = NULL;
    if (SecCodeCopySigningInformation(self_code, kSecCSSigningInformation,
                                      &self_info) != errSecSuccess ||
        !self_info) {
        CFRelease(self_code);
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }
    CFTypeRef self_flags = CFDictionaryGetValue(self_info, kSecCodeInfoFlags);
    if (!self_flags || CFGetTypeID(self_flags) != CFNumberGetTypeID()) {
        CFRelease(self_info);
        CFRelease(self_code);
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }
    long long self_flags_value = 0;
    if (!CFNumberGetValue((CFNumberRef)self_flags, kCFNumberLongLongType,
                          &self_flags_value)) {
        CFRelease(self_info);
        CFRelease(self_code);
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }
    helper_is_adhoc =
        (((uint64_t)self_flags_value & (uint64_t)kSecCodeSignatureAdhoc) != 0)
            ? 1
            : 0;
    CFTypeRef self_team =
        CFDictionaryGetValue(self_info, kSecCodeInfoTeamIdentifier);
    if (self_team) {
        if (CFGetTypeID(self_team) != CFStringGetTypeID()) {
            CFRelease(self_info);
            CFRelease(self_code);
            NSLog(@"HELPER CONNECTION IS INVALID");
            return 0;
        }
        helper_team = [(__bridge NSString *)self_team copy];
    }
    CFRelease(self_info);
    CFRelease(self_code);

    const char *helper_team_c = helper_team ? helper_team.UTF8String : "";
    if (!helper_team_c) {
        helper_team_c = "";
    }
    if (helper_is_adhoc) {
        // Ad-hoc helper must not carry a Team ID; contradictory state fails.
        if (helper_team_c[0] != '\0') {
            NSLog(@"HELPER CONNECTION IS INVALID");
            return 0;
        }
    } else if (!clot_helper_team_string_valid(helper_team_c)) {
        // Signed helper requires a valid non-empty Team ID.
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }

    NSData *token_data =
        [NSData dataWithBytes:token length:sizeof(audit_token_t)];
    NSDictionary *attributes = @{
        (__bridge NSString *)kSecGuestAttributeAudit : token_data
    };
    SecCodeRef code = NULL;
    OSStatus status = SecCodeCopyGuestWithAttributes(
        NULL, (__bridge CFDictionaryRef)attributes, kSecCSDefaultFlags, &code);
    if (status != errSecSuccess || !code) {
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }

    int code_valid = 0;
    if (!helper_is_adhoc) {
        char requirement_text[512];
        int written = snprintf(
            requirement_text, sizeof(requirement_text),
            "identifier \"%s\" and anchor apple generic and certificate "
            "leaf[subject.OU] = \"%s\"",
            CLOT_PRO_HELPER_APP_BUNDLE_ID, helper_team_c);
        if (written > 0 && (size_t)written < sizeof(requirement_text)) {
            CFStringRef requirement_string = CFStringCreateWithCString(
                kCFAllocatorDefault, requirement_text, kCFStringEncodingUTF8);
            if (requirement_string) {
                SecRequirementRef requirement = NULL;
                if (SecRequirementCreateWithString(requirement_string,
                                                   kSecCSDefaultFlags,
                                                   &requirement) ==
                        errSecSuccess &&
                    requirement) {
                    code_valid =
                        (SecCodeCheckValidity(code, kSecCSDefaultFlags,
                                              requirement) == errSecSuccess)
                            ? 1
                            : 0;
                    CFRelease(requirement);
                }
                CFRelease(requirement_string);
            }
        }
    } else {
        // Ad-hoc helper: validate the code signature itself (no requirement)
        // and additionally require exact sibling bundle identity below.
        code_valid =
            (SecCodeCheckValidity(code, kSecCSDefaultFlags, NULL) ==
             errSecSuccess)
                ? 1
                : 0;
    }

    CFDictionaryRef info = NULL;
    status =
        SecCodeCopySigningInformation(code, kSecCSSigningInformation, &info);
    CFRelease(code);
    if (status != errSecSuccess || !info) {
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }

    NSString *identifier = nil;
    NSString *client_team = nil;
    CFTypeRef id_value = CFDictionaryGetValue(info, kSecCodeInfoIdentifier);
    if (id_value && CFGetTypeID(id_value) == CFStringGetTypeID()) {
        identifier = (__bridge NSString *)id_value;
    }
    CFTypeRef team_value =
        CFDictionaryGetValue(info, kSecCodeInfoTeamIdentifier);
    if (team_value && CFGetTypeID(team_value) == CFStringGetTypeID()) {
        client_team = (__bridge NSString *)team_value;
    }

    char client_real[PATH_MAX];
    char helper_real[PATH_MAX];
    const char *client_path = NULL;
    const char *helper_path = NULL;
    if (helper_is_adhoc) {
        char path_buffer[PATH_MAX];
        pid_t peer_pid = audit_token_to_pid(*token);
        if (peer_pid > 0 &&
            proc_pidpath(peer_pid, path_buffer, sizeof(path_buffer)) > 0 &&
            realpath(path_buffer, client_real)) {
            client_path = client_real;
        }
        if (proc_pidpath(getpid(), path_buffer, sizeof(path_buffer)) > 0 &&
            realpath(path_buffer, helper_real)) {
            helper_path = helper_real;
        }
    }

    const char *identifier_c = identifier ? identifier.UTF8String : NULL;
    const char *client_team_c = client_team ? client_team.UTF8String : NULL;
    int allowed = clot_helper_peer_authorized(
        identifier_c, client_team_c, helper_team_c, helper_is_adhoc,
        code_valid, client_path, helper_path);
    CFRelease(info);
    if (!allowed) {
        NSLog(@"HELPER CONNECTION IS INVALID");
        return 0;
    }
    return 1;
}

// ---------------------------------------------------------------------------
// Production Darwin notification
// ---------------------------------------------------------------------------

static void clot_helper_prod_post_notification(void *ctx,
                                               const char *notification) {
    (void)ctx;
    if (!notification) {
        return;
    }
    CFStringRef name = CFStringCreateWithCString(kCFAllocatorDefault,
                                                 notification,
                                                 kCFStringEncodingUTF8);
    if (!name) {
        return;
    }
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(), name, NULL, NULL, true);
    CFRelease(name);
}

// ---------------------------------------------------------------------------
// Context setup
// ---------------------------------------------------------------------------

void clot_helper_context_init(ClotHelperContext *ctx) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
}

void clot_helper_context_init_with_ops(ClotHelperContext *ctx,
                                       ClotSmcOps smc_ops,
                                       ClotPrefsOps prefs_ops,
                                       ClotSleepOps sleep_ops,
                                       int macos_major) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    clot_smc_init(&ctx->smc, smc_ops);
    clot_prefs_init(&ctx->prefs, prefs_ops);
    clot_sleep_init(&ctx->sleep, sleep_ops);
    ctx->macos_major = macos_major;
}

void clot_helper_context_init_production(ClotHelperContext *ctx) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    clot_smc_init_production(&ctx->smc);
    clot_prefs_init_production(&ctx->prefs);
    clot_sleep_init_production(&ctx->sleep);
    ctx->macos_major = (int)NSProcessInfo.processInfo.operatingSystemVersion
                           .majorVersion;
    ctx->verify_peer = NULL;
    ctx->post_notification = clot_helper_prod_post_notification;
}

// ---------------------------------------------------------------------------
// XPC conversion
// ---------------------------------------------------------------------------

NSDictionary *clot_helper_dict_from_xpc(xpc_object_t message) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    if (!message || xpc_get_type(message) != XPC_TYPE_DICTIONARY) {
        return dict;
    }
    xpc_dictionary_apply(message, ^bool(const char *key, xpc_object_t value) {
        if (!key) {
            return true;
        }
        NSString *name = [NSString stringWithUTF8String:key];
        if (!name) {
            return true;
        }
        xpc_type_t type = xpc_get_type(value);
        if (type == XPC_TYPE_STRING) {
            const char *text = xpc_string_get_string_ptr(value);
            NSString *string =
                text ? [NSString stringWithUTF8String:text] : nil;
            dict[name] = string ? string : [NSNull null];
        } else if (type == XPC_TYPE_INT64) {
            dict[name] = @(xpc_int64_get_value(value));
        } else if (type == XPC_TYPE_UINT64) {
            dict[name] = @(xpc_uint64_get_value(value));
        } else if (type == XPC_TYPE_BOOL) {
            dict[name] = @(xpc_bool_get_value(value));
        } else if (type == XPC_TYPE_DOUBLE) {
            dict[name] = @(xpc_double_get_value(value));
        } else {
            // Preserve the key as a non-NSNumber/non-NSString sentinel so
            // validation rejects the request instead of treating the field
            // as absent and falling back to a default.
            dict[name] = [NSNull null];
        }
        return true;
    });
    return dict;
}

// ---------------------------------------------------------------------------
// Dictionary helpers
// ---------------------------------------------------------------------------

static int clot_helper_dict_int(NSDictionary *dict, NSString *key,
                                int *out_value) {
    if (!dict || !key || !out_value) {
        return 0;
    }
    id value = dict[key];
    if (!value || ![value isKindOfClass:[NSNumber class]]) {
        return 0;
    }
    NSNumber *number = (NSNumber *)value;
    CFNumberRef cf_number = (__bridge CFNumberRef)number;
    if (CFGetTypeID(cf_number) == CFBooleanGetTypeID()) {
        return 0;
    }
    if (CFNumberIsFloatType(cf_number)) {
        return 0;
    }
    const char *objc_type = [number objCType];
    if (!objc_type || objc_type[0] == '\0') {
        return 0;
    }
    switch (objc_type[0]) {
    case 'C':
    case 'I':
    case 'S':
    case 'L':
    case 'Q': {
        unsigned long long wide_unsigned = number.unsignedLongLongValue;
        if (wide_unsigned > (unsigned long long)INT_MAX) {
            return 0;
        }
        *out_value = (int)wide_unsigned;
        return 1;
    }
    case 'c':
    case 'i':
    case 's':
    case 'l':
    case 'q': {
        long long wide_signed = number.longLongValue;
        if (wide_signed < (long long)INT_MIN ||
            wide_signed > (long long)INT_MAX) {
            return 0;
        }
        *out_value = (int)wide_signed;
        return 1;
    }
    case 'B':
    case 'f':
    case 'd':
    default:
        return 0;
    }
}

static int clot_helper_dict_optional_int(NSDictionary *dict, NSString *key,
                                         int default_value, int *out_value) {
    id value = dict[key];
    if (!value) {
        *out_value = default_value;
        return 1;
    }
    return clot_helper_dict_int(dict, key, out_value);
}

static int clot_helper_map_smc_error(int smc_rc) {
    if (smc_rc == CLOT_SMC_OK) {
        return CLOT_HELPER_OK;
    }
    if (smc_rc == CLOT_SMC_ERR_UNSUPPORTED_MACOS) {
        return CLOT_HELPER_ERR_UNSUPPORTED;
    }
    if (smc_rc == CLOT_SMC_ERR_INVALID_ARGUMENT ||
        smc_rc == CLOT_SMC_ERR_UNSUPPORTED_INTENT) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (smc_rc == CLOT_SMC_ERR_PARTIAL_MUTATION) {
        return CLOT_HELPER_ERR_PARTIAL_MUTATION;
    }
    if (smc_rc == CLOT_SMC_ERR_UNCERTAIN) {
        return CLOT_HELPER_ERR_UNCERTAIN;
    }
    if (smc_rc == CLOT_SMC_ERR_RESTORE_FAILED) {
        return CLOT_HELPER_ERR_RESTORE_FAILED;
    }
    return CLOT_HELPER_ERR_SMC;
}

static int clot_helper_intent_valid(int intent) {
    return intent == CLOT_INTENT_CHARGE || intent == CLOT_INTENT_HOLD ||
           intent == CLOT_INTENT_DISCHARGE || intent == CLOT_INTENT_OFF;
}

static int clot_helper_range_valid(int value, int min_value, int max_value) {
    return value >= min_value && value <= max_value;
}

// Field-specific protocol domain validation shared by all apply handlers.
// Runs before any driver call so invalid requests never mutate state.
static int clot_helper_validate_apply_fields(int intent, int target,
                                             int current_soc) {
    if (!clot_helper_intent_valid(intent)) {
        return 0;
    }
    if (!clot_helper_range_valid(current_soc, 0, 100)) {
        return 0;
    }
    switch (intent) {
    case CLOT_INTENT_CHARGE:
        return clot_helper_range_valid(target, 1, 100) ? 1 : 0;
    case CLOT_INTENT_HOLD:
        if (!clot_helper_range_valid(target, 0, 100)) {
            return 0;
        }
        if (target == 0 && !clot_helper_range_valid(current_soc, 1, 100)) {
            return 0;
        }
        return 1;
    case CLOT_INTENT_DISCHARGE:
        return clot_helper_range_valid(target, 0, 100) ? 1 : 0;
    case CLOT_INTENT_OFF:
        return clot_helper_range_valid(target, 0, 100) ? 1 : 0;
    default:
        return 0;
    }
}

static int clot_helper_map_prefs_error(int prefs_rc) {
    if (prefs_rc == CLOT_PREFS_OK) {
        return CLOT_HELPER_OK;
    }
    if (prefs_rc == CLOT_PREFS_ERR_INVALID_ARGUMENT) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (prefs_rc == CLOT_PREFS_ERR_PARTIAL_MUTATION) {
        return CLOT_HELPER_ERR_PARTIAL_MUTATION;
    }
    if (prefs_rc == CLOT_PREFS_ERR_UNCERTAIN) {
        return CLOT_HELPER_ERR_UNCERTAIN;
    }
    return CLOT_HELPER_ERR_PREFERENCES;
}

// ---------------------------------------------------------------------------
// Request dispatch
// ---------------------------------------------------------------------------

static int clot_helper_handle_handshake(ClotHelperContext *ctx,
                                        NSMutableDictionary *reply) {
    int goldengate = clot_smc_probe_goldengate(&ctx->smc);
    int tahoe = clot_smc_probe_tahoe(&ctx->smc, ctx->macos_major);
    int led = clot_smc_probe_magsafe_led(&ctx->smc);
    clot_smc_close(&ctx->smc);

    int prefs_ok = clot_prefs_probe(&ctx->prefs);

    reply[@CLOT_XPC_KEY_VERSION] = @(CLOT_PRO_HELPER_VERSION);
    reply[@CLOT_XPC_KEY_GOLDENGATE] = @(goldengate);
    reply[@CLOT_XPC_KEY_TAHOE] = @(tahoe);
    reply[@CLOT_XPC_KEY_PREFERENCES] = @(prefs_ok);
    reply[@CLOT_XPC_KEY_MAGSAFE_LED] = @(led);
    return CLOT_HELPER_OK;
}

static int clot_helper_smc_mutated(int smc_rc) {
    return (smc_rc == CLOT_SMC_ERR_PARTIAL_MUTATION ||
            smc_rc == CLOT_SMC_ERR_UNCERTAIN)
               ? 1
               : 0;
}

static int clot_helper_handle_apply_goldengate(ClotHelperContext *ctx,
                                               NSDictionary *request,
                                               NSMutableDictionary *reply) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    int sailing_lower = 0;
    if (!request[@CLOT_XPC_KEY_INTENT]) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_TARGET, 0,
                                       &target) ||
        !clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_CURRENT_SOC, 0,
                                       &current_soc) ||
        !clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_SAILING_LOWER,
                                       0, &sailing_lower)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_validate_apply_fields(intent, target, current_soc) ||
        !clot_helper_range_valid(sailing_lower, 0, 100)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    int smc_rc = clot_smc_apply_goldengate(&ctx->smc, intent, target,
                                           current_soc, sailing_lower);
    clot_smc_close(&ctx->smc);
    if (reply) {
        reply[@CLOT_XPC_KEY_MUTATED] = @(clot_helper_smc_mutated(smc_rc));
    }
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_apply_tahoe(ClotHelperContext *ctx,
                                          NSDictionary *request,
                                          NSMutableDictionary *reply) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    if (!request[@CLOT_XPC_KEY_INTENT]) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_TARGET, 0,
                                       &target) ||
        !clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_CURRENT_SOC, 0,
                                       &current_soc)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    // Tahoe does not resolve HOLD target 0 via current_soc, so only CHARGE
    // requires a non-zero target.
    if (!clot_helper_intent_valid(intent) ||
        !clot_helper_range_valid(current_soc, 0, 100)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (intent == CLOT_INTENT_CHARGE) {
        if (!clot_helper_range_valid(target, 1, 100)) {
            return CLOT_HELPER_ERR_INVALID_ARGUMENT;
        }
    } else if (!clot_helper_range_valid(target, 0, 100)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    // The helper's own macOS major governs the macOS 27 restriction; the
    // client cannot override it.
    int smc_rc = clot_smc_apply_tahoe(&ctx->smc, ctx->macos_major, intent,
                                      target, current_soc);
    clot_smc_close(&ctx->smc);
    if (reply) {
        reply[@CLOT_XPC_KEY_MUTATED] = @(clot_helper_smc_mutated(smc_rc));
    }
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_release_discharge(ClotHelperContext *ctx,
                                                NSMutableDictionary *reply) {
    int smc_rc = clot_smc_release_discharge(&ctx->smc);
    clot_smc_close(&ctx->smc);
    if (smc_rc == CLOT_SMC_ERR_RESTORE_FAILED) {
        ctx->discharge_restore_failed = 1;
    }
    if (smc_rc == CLOT_SMC_OK) {
        // A verified retry unlocks the same helper without clearing any
        // unrelated captured-key restoration obligation.
        ctx->discharge_restore_failed = 0;
    }
    if (reply) {
        reply[@CLOT_XPC_KEY_MUTATED] = @(clot_helper_smc_mutated(smc_rc));
        if (ctx->restore_failed || ctx->discharge_restore_failed) {
            reply[@CLOT_XPC_KEY_RESTORE_FAILED] = @1;
        }
    }
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_prefs_mutated(int prefs_rc) {
    return (prefs_rc == CLOT_PREFS_ERR_PARTIAL_MUTATION ||
            prefs_rc == CLOT_PREFS_ERR_UNCERTAIN)
               ? 1
               : 0;
}

static int clot_helper_handle_apply_preferences(ClotHelperContext *ctx,
                                                NSDictionary *request,
                                                NSMutableDictionary *reply) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    if (!request[@CLOT_XPC_KEY_INTENT]) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_TARGET, 0,
                                       &target) ||
        !clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_CURRENT_SOC, 0,
                                       &current_soc)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_intent_valid(intent) ||
        !clot_helper_range_valid(current_soc, 0, 100)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (intent == CLOT_INTENT_CHARGE || intent == CLOT_INTENT_DISCHARGE) {
        // Preferences discharge writes the target as the charge limit; 0 is
        // not a valid MCL limit value.
        if (!clot_helper_range_valid(target, 1, 100)) {
            return CLOT_HELPER_ERR_INVALID_ARGUMENT;
        }
    } else if (intent == CLOT_INTENT_HOLD) {
        if (!clot_helper_range_valid(target, 0, 100)) {
            return CLOT_HELPER_ERR_INVALID_ARGUMENT;
        }
        if (target == 0 &&
            !clot_helper_range_valid(current_soc, 1, 100)) {
            return CLOT_HELPER_ERR_INVALID_ARGUMENT;
        }
    } else if (!clot_helper_range_valid(target, 0, 100)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    int prefs_rc = clot_prefs_apply_mcl(&ctx->prefs, intent, target,
                                        current_soc);
    if (reply) {
        reply[@CLOT_XPC_KEY_MUTATED] = @(clot_helper_prefs_mutated(prefs_rc));
    }
    return clot_helper_map_prefs_error(prefs_rc);
}

static int clot_helper_handle_read_preferences(ClotHelperContext *ctx,
                                               NSMutableDictionary *reply) {
    if (!clot_prefs_probe(&ctx->prefs)) {
        return CLOT_HELPER_ERR_PREFERENCES;
    }
    int enabled = 0;
    int limit = 0;
    int feature = 0;
    int enabled_present = 0;
    int limit_present = 0;
    int feature_present = 0;
    int prefs_rc = clot_prefs_read_mcl_ex(
        &ctx->prefs, &enabled, &limit, &feature, &enabled_present,
        &limit_present, &feature_present);
    if (prefs_rc != CLOT_PREFS_OK) {
        return clot_helper_map_prefs_error(prefs_rc);
    }
    reply[@CLOT_XPC_KEY_ENABLED] = @(enabled_present ? enabled : 0);
    reply[@CLOT_XPC_KEY_LIMIT] = @(limit_present ? limit : 0);
    reply[@CLOT_XPC_KEY_FEATURE_STATE] = @(feature_present ? feature : 0);
    return CLOT_HELPER_OK;
}

static int clot_helper_handle_set_led(ClotHelperContext *ctx,
                                      NSDictionary *request) {
    int mode = 0;
    if (!request[@CLOT_XPC_KEY_LED_MODE]) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_LED_MODE, &mode)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (mode != CLOT_LED_AUTO && mode != CLOT_LED_GREEN &&
        mode != CLOT_LED_AMBER && mode != CLOT_LED_OFF) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    int smc_rc = clot_smc_set_magsafe_led(&ctx->smc, mode);
    clot_smc_close(&ctx->smc);
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_set_sleep(ClotHelperContext *ctx,
                                        NSDictionary *request) {
    int allow_sleep = 0;
    int prevent_idle = 0;
    int prevent_system = 0;
    if (!request[@CLOT_XPC_KEY_ALLOW_SLEEP]) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_ALLOW_SLEEP,
                              &allow_sleep)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if (!clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_PREVENT_IDLE, 0,
                                       &prevent_idle) ||
        !clot_helper_dict_optional_int(request, @CLOT_XPC_KEY_PREVENT_SYSTEM,
                                       0, &prevent_system)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    if ((allow_sleep != 0 && allow_sleep != 1) ||
        (prevent_idle != 0 && prevent_idle != 1) ||
        (prevent_system != 0 && prevent_system != 1)) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
    }
    int sleep_rc = clot_sleep_set_policy(&ctx->sleep, allow_sleep,
                                         prevent_idle, prevent_system);
    if (sleep_rc != CLOT_SLEEP_OK) {
        return CLOT_HELPER_ERR_SLEEP;
    }
    return CLOT_HELPER_OK;
}

static int clot_helper_op_is_normal_write(NSString *op) {
    return [op isEqualToString:@CLOT_XPC_OP_APPLY_GOLDENGATE] ||
           [op isEqualToString:@CLOT_XPC_OP_APPLY_TAHOE] ||
           [op isEqualToString:@CLOT_XPC_OP_APPLY_PREFERENCES] ||
           [op isEqualToString:@CLOT_XPC_OP_SET_MAGSAFE_LED] ||
           [op isEqualToString:@CLOT_XPC_OP_SET_SLEEP_POLICY];
}

int clot_helper_handle_request(ClotHelperContext *ctx, NSDictionary *request,
                               NSMutableDictionary *reply) {
    if (!ctx || !request || !reply) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    [reply removeAllObjects];
    if (ctx->verify_peer && !ctx->verify_peer(ctx->verify_peer_ctx)) {
        reply[@CLOT_XPC_KEY_ERROR] = @(CLOT_HELPER_ERR_PEER_INVALID);
        reply[@CLOT_XPC_KEY_MESSAGE] = @(CLOT_HELPER_PEER_INVALID_MESSAGE);
        return CLOT_HELPER_ERR_PEER_INVALID;
    }
    id op_value = request[@CLOT_XPC_KEY_OP];
    if (![op_value isKindOfClass:[NSString class]]) {
        reply[@CLOT_XPC_KEY_ERROR] = @(CLOT_HELPER_ERR_INVALID_REQUEST);
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    NSString *op = (NSString *)op_value;
    if ((ctx->restore_failed || ctx->discharge_restore_failed) &&
        clot_helper_op_is_normal_write(op)) {
        reply[@CLOT_XPC_KEY_ERROR] = @(CLOT_HELPER_ERR_RESTORE_FAILED);
        reply[@CLOT_XPC_KEY_RESTORE_FAILED] = @1;
        return CLOT_HELPER_ERR_RESTORE_FAILED;
    }
    int rc = CLOT_HELPER_ERR_UNKNOWN_OP;
    if ([op isEqualToString:@CLOT_XPC_OP_HANDSHAKE]) {
        rc = clot_helper_handle_handshake(ctx, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_GOLDENGATE]) {
        rc = clot_helper_handle_apply_goldengate(ctx, request, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_TAHOE]) {
        rc = clot_helper_handle_apply_tahoe(ctx, request, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_PREFERENCES]) {
        rc = clot_helper_handle_apply_preferences(ctx, request, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_READ_PREFERENCES]) {
        rc = clot_helper_handle_read_preferences(ctx, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_SET_MAGSAFE_LED]) {
        rc = clot_helper_handle_set_led(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_SET_SLEEP_POLICY]) {
        rc = clot_helper_handle_set_sleep(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_RELEASE_DISCHARGE]) {
        rc = clot_helper_handle_release_discharge(ctx, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_RESET]) {
        rc = clot_helper_reset(ctx);
        reply[@CLOT_XPC_KEY_RESTORE_FAILED] =
            @((ctx->restore_failed || ctx->discharge_restore_failed) ? 1 : 0);
    }
    reply[@CLOT_XPC_KEY_ERROR] = @(rc);
    return rc;
}

int clot_helper_reset(ClotHelperContext *ctx) {
    if (!ctx) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    int restore_rc = clot_smc_restore_all(&ctx->smc);
    ctx->restore_failed = (restore_rc != CLOT_SMC_OK) ? 1 : 0;
    int smc_rc = restore_rc;
    if (restore_rc == CLOT_SMC_OK && ctx->discharge_restore_failed) {
        // A discharge-restore block must only clear after independent
        // hardware verification proves the discharge keys are released.
        int dis_rc = clot_smc_release_discharge(&ctx->smc);
        if (dis_rc == CLOT_SMC_OK) {
            ctx->discharge_restore_failed = 0;
        } else {
            smc_rc = dis_rc;
        }
    }
    clot_smc_close(&ctx->smc);
    int sleep_rc = clot_sleep_restore_all(&ctx->sleep);
    if (ctx->post_notification) {
        ctx->post_notification(ctx->post_notification_ctx,
                               CLOT_PRO_HELPER_RESET_NOTIFICATION);
    }
    if (smc_rc != CLOT_SMC_OK) {
        return clot_helper_map_smc_error(smc_rc);
    }
    if (sleep_rc != CLOT_SLEEP_OK) {
        return CLOT_HELPER_ERR_SLEEP;
    }
    return CLOT_HELPER_OK;
}
