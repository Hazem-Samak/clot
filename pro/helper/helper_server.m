#import "helper_server.h"

#import <Security/Security.h>

#include <string.h>

// ---------------------------------------------------------------------------
// Peer verification
// ---------------------------------------------------------------------------

int clot_helper_peer_identifier_allowed(const char *identifier,
                                        const char *client_team,
                                        const char *helper_team) {
    if (!identifier) {
        return 0;
    }
    if (strcmp(identifier, CLOT_PRO_HELPER_APP_BUNDLE_ID) != 0) {
        return 0;
    }
    if (client_team && helper_team && client_team[0] != '\0' &&
        helper_team[0] != '\0') {
        if (strcmp(client_team, helper_team) != 0) {
            return 0;
        }
    }
    return 1;
}

int clot_helper_verify_peer_audit_token(const audit_token_t *token) {
    if (!token) {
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
    CFTypeRef team_value = CFDictionaryGetValue(info, kSecCodeInfoTeamIdentifier);
    if (team_value && CFGetTypeID(team_value) == CFStringGetTypeID()) {
        client_team = (__bridge NSString *)team_value;
    }

    NSString *helper_team = nil;
    SecCodeRef self_code = NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &self_code) == errSecSuccess &&
        self_code) {
        CFDictionaryRef self_info = NULL;
        if (SecCodeCopySigningInformation(self_code, kSecCSSigningInformation,
                                          &self_info) == errSecSuccess &&
            self_info) {
            CFTypeRef self_team =
                CFDictionaryGetValue(self_info, kSecCodeInfoTeamIdentifier);
            if (self_team && CFGetTypeID(self_team) == CFStringGetTypeID()) {
                helper_team = (__bridge NSString *)self_team;
            }
            CFRelease(self_info);
        }
        CFRelease(self_code);
    }

    BOOL allowed = clot_helper_peer_identifier_allowed(
                       identifier.UTF8String, client_team.UTF8String,
                       helper_team.UTF8String)
                       ? YES
                       : NO;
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
    *out_value = [(NSNumber *)value intValue];
    return 1;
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
    return CLOT_HELPER_ERR_SMC;
}

static int clot_helper_map_prefs_error(int prefs_rc) {
    if (prefs_rc == CLOT_PREFS_OK) {
        return CLOT_HELPER_OK;
    }
    if (prefs_rc == CLOT_PREFS_ERR_INVALID_ARGUMENT) {
        return CLOT_HELPER_ERR_INVALID_ARGUMENT;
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
    uint8_t bytes[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t size = 0;
    uint32_t type = 0;
    int led =
        clot_smc_read_raw(&ctx->smc, CLOT_SMC_KEY('A', 'C', 'L', 'C'), bytes,
                          &size, &type) == CLOT_SMC_OK
            ? 1
            : 0;
    clot_smc_close(&ctx->smc);

    int enabled = 0;
    int limit = 0;
    int feature = 0;
    int prefs_ok =
        clot_prefs_read_mcl(&ctx->prefs, &enabled, &limit, &feature) ==
                CLOT_PREFS_OK
            ? 1
            : 0;

    reply[@CLOT_XPC_KEY_VERSION] = @(CLOT_PRO_HELPER_VERSION);
    reply[@CLOT_XPC_KEY_GOLDENGATE] = @(goldengate);
    reply[@CLOT_XPC_KEY_TAHOE] = @(tahoe);
    reply[@CLOT_XPC_KEY_PREFERENCES] = @(prefs_ok);
    reply[@CLOT_XPC_KEY_MAGSAFE_LED] = @(led);
    return CLOT_HELPER_OK;
}

static int clot_helper_handle_apply_goldengate(ClotHelperContext *ctx,
                                               NSDictionary *request) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    int sailing_lower = 0;
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_TARGET, &target);
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_CURRENT_SOC,
                               &current_soc);
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_SAILING_LOWER,
                               &sailing_lower);
    int smc_rc = clot_smc_apply_goldengate(&ctx->smc, intent, target,
                                           current_soc, sailing_lower);
    clot_smc_close(&ctx->smc);
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_apply_tahoe(ClotHelperContext *ctx,
                                          NSDictionary *request) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_TARGET, &target);
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_CURRENT_SOC,
                               &current_soc);
    // The helper's own macOS major governs the macOS 27 restriction; the
    // client cannot override it.
    int smc_rc = clot_smc_apply_tahoe(&ctx->smc, ctx->macos_major, intent,
                                      target, current_soc);
    clot_smc_close(&ctx->smc);
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_apply_preferences(ClotHelperContext *ctx,
                                                NSDictionary *request) {
    int intent = 0;
    int target = 0;
    int current_soc = 0;
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_INTENT, &intent)) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_TARGET, &target);
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_CURRENT_SOC,
                               &current_soc);
    int prefs_rc = clot_prefs_apply_mcl(&ctx->prefs, intent, target,
                                        current_soc);
    return clot_helper_map_prefs_error(prefs_rc);
}

static int clot_helper_handle_read_preferences(ClotHelperContext *ctx,
                                               NSMutableDictionary *reply) {
    int enabled = 0;
    int limit = 0;
    int feature = 0;
    int prefs_rc = clot_prefs_read_mcl(&ctx->prefs, &enabled, &limit, &feature);
    if (prefs_rc != CLOT_PREFS_OK) {
        return clot_helper_map_prefs_error(prefs_rc);
    }
    reply[@CLOT_XPC_KEY_ENABLED] = @(enabled);
    reply[@CLOT_XPC_KEY_LIMIT] = @(limit);
    reply[@CLOT_XPC_KEY_FEATURE_STATE] = @(feature);
    return CLOT_HELPER_OK;
}

static int clot_helper_handle_set_led(ClotHelperContext *ctx,
                                      NSDictionary *request) {
    int mode = 0;
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_LED_MODE, &mode)) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    int smc_rc = clot_smc_set_magsafe_led(&ctx->smc, mode);
    clot_smc_close(&ctx->smc);
    return clot_helper_map_smc_error(smc_rc);
}

static int clot_helper_handle_set_sleep(ClotHelperContext *ctx,
                                        NSDictionary *request) {
    int allow_sleep = 0;
    int prevent_idle = 0;
    if (!clot_helper_dict_int(request, @CLOT_XPC_KEY_ALLOW_SLEEP,
                              &allow_sleep)) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    (void)clot_helper_dict_int(request, @CLOT_XPC_KEY_PREVENT_IDLE,
                               &prevent_idle);
    int sleep_rc =
        clot_sleep_set_policy(&ctx->sleep, allow_sleep, prevent_idle);
    if (sleep_rc != CLOT_SLEEP_OK) {
        return CLOT_HELPER_ERR_SLEEP;
    }
    return CLOT_HELPER_OK;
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
    int rc = CLOT_HELPER_ERR_UNKNOWN_OP;
    if ([op isEqualToString:@CLOT_XPC_OP_HANDSHAKE]) {
        rc = clot_helper_handle_handshake(ctx, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_GOLDENGATE]) {
        rc = clot_helper_handle_apply_goldengate(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_TAHOE]) {
        rc = clot_helper_handle_apply_tahoe(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_APPLY_PREFERENCES]) {
        rc = clot_helper_handle_apply_preferences(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_READ_PREFERENCES]) {
        rc = clot_helper_handle_read_preferences(ctx, reply);
    } else if ([op isEqualToString:@CLOT_XPC_OP_SET_MAGSAFE_LED]) {
        rc = clot_helper_handle_set_led(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_SET_SLEEP_POLICY]) {
        rc = clot_helper_handle_set_sleep(ctx, request);
    } else if ([op isEqualToString:@CLOT_XPC_OP_RESET]) {
        rc = clot_helper_reset(ctx);
    }
    reply[@CLOT_XPC_KEY_ERROR] = @(rc);
    return rc;
}

int clot_helper_reset(ClotHelperContext *ctx) {
    if (!ctx) {
        return CLOT_HELPER_ERR_INVALID_REQUEST;
    }
    int smc_rc = clot_smc_restore_all(&ctx->smc);
    clot_smc_close(&ctx->smc);
    int sleep_rc = clot_sleep_restore_all(&ctx->sleep);
    if (ctx->post_notification) {
        ctx->post_notification(ctx->post_notification_ctx,
                               CLOT_PRO_HELPER_RESET_NOTIFICATION);
    }
    if (smc_rc != CLOT_SMC_OK) {
        return CLOT_HELPER_ERR_SMC;
    }
    if (sleep_rc != CLOT_SLEEP_OK) {
        return CLOT_HELPER_ERR_SLEEP;
    }
    return CLOT_HELPER_OK;
}
