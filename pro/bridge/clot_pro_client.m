// Clot Pro app-side helper client implementation.

#import "clot_pro_client.h"
#import "clot_powerui.h"

#import <CoreFoundation/CoreFoundation.h>
#import <ServiceManagement/ServiceManagement.h>
#import <xpc/xpc.h>
#include <limits.h>
#include <pthread.h>
#include <string.h>
#include <time.h>

#define CLOT_PRO_RECONNECT_BACKOFF_MS 5000ull

// Internal transport result: the request never reached
// xpc_connection_send_message_with_reply, so no mutation could occur.
// Distinct from post-submission transport failures, which are uncertain
// for mutating operations.
#define CLOT_PRO_SEND_NOT_SUBMITTED (-407)

typedef struct {
    ClotProTransportOps ops;
    int connected;
    int handshake_done;
    int version;
    int goldengate;
    int tahoe;
    int preferences;
    int magsafe_led;
    int has_attempted;
    uint64_t last_attempt_ms;
    uint64_t generation;
} ClotProClient;

static ClotProClient g_client;
static int g_client_ready = 0;
static ClotProNotifyFn g_notify_fn = NULL;
static void *g_notify_ctx = NULL;
static pthread_mutex_t g_client_lock = PTHREAD_MUTEX_INITIALIZER;

// ---------------------------------------------------------------------------
// Production XPC transport and SMAppService management
// ---------------------------------------------------------------------------

static xpc_connection_t g_xpc_conn = NULL;
static uint64_t g_xpc_gen = 0;
static int g_xpc_invalidated = 0;
static pthread_mutex_t g_xpc_lock = PTHREAD_MUTEX_INITIALIZER;

int clot_pro_xpc_generation_matches(uint64_t event_gen,
                                    uint64_t current_gen) {
    return event_gen == current_gen ? 1 : 0;
}

static xpc_object_t clot_pro_xpc_from_dict(NSDictionary *dict) {
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    if (!message) {
        return NULL;
    }
    for (id key in dict) {
        if (![key isKindOfClass:[NSString class]]) {
            continue;
        }
        const char *name = [(NSString *)key UTF8String];
        if (!name) {
            continue;
        }
        id value = dict[key];
        if ([value isKindOfClass:[NSString class]]) {
            xpc_dictionary_set_string(message, name,
                                      [(NSString *)value UTF8String]);
        } else if ([value isKindOfClass:[NSNumber class]]) {
            xpc_dictionary_set_int64(message, name,
                                     [(NSNumber *)value longLongValue]);
        }
    }
    return message;
}

void clot_pro_xpc_into_dict(xpc_object_t message, NSMutableDictionary *out) {
    if (!out || !message || xpc_get_type(message) != XPC_TYPE_DICTIONARY) {
        return;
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
            out[name] = string ? string : [NSNull null];
        } else if (type == XPC_TYPE_INT64) {
            out[name] = @(xpc_int64_get_value(value));
        } else if (type == XPC_TYPE_UINT64) {
            out[name] = @(xpc_uint64_get_value(value));
        } else if (type == XPC_TYPE_BOOL) {
            out[name] = @(xpc_bool_get_value(value));
        } else if (type == XPC_TYPE_DOUBLE) {
            out[name] = @(xpc_double_get_value(value));
        } else {
            // Preserve the key as a non-NSNumber/non-NSString sentinel so
            // exact reply decoding rejects the reply instead of treating the
            // field as absent.
            out[name] = [NSNull null];
        }
        return true;
    });
}

static int clot_pro_prod_connect(void *ctx) {
    (void)ctx;
    pthread_mutex_lock(&g_xpc_lock);
    if (g_xpc_conn && !g_xpc_invalidated) {
        pthread_mutex_unlock(&g_xpc_lock);
        return 0;
    }
    xpc_connection_t old = g_xpc_conn;
    g_xpc_conn = NULL;
    g_xpc_gen += 1;
    g_xpc_invalidated = 0;
    pthread_mutex_unlock(&g_xpc_lock);
    if (old) {
        xpc_connection_cancel(old);
    }

    xpc_connection_t connection = xpc_connection_create_mach_service(
        CLOT_PRO_HELPER_SERVICE_NAME, NULL,
        XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
    if (!connection) {
        return CLOT_PRO_ERR_CONNECT;
    }

    pthread_mutex_lock(&g_xpc_lock);
    uint64_t gen = ++g_xpc_gen;
    g_xpc_conn = connection;
    g_xpc_invalidated = 0;
    xpc_connection_set_event_handler(connection, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) {
            pthread_mutex_lock(&g_xpc_lock);
            if (clot_pro_xpc_generation_matches(gen, g_xpc_gen)) {
                g_xpc_invalidated = 1;
            }
            pthread_mutex_unlock(&g_xpc_lock);
        }
    });
    xpc_connection_resume(connection);
    pthread_mutex_unlock(&g_xpc_lock);
    return 0;
}

static void clot_pro_prod_disconnect(void *ctx) {
    (void)ctx;
    pthread_mutex_lock(&g_xpc_lock);
    xpc_connection_t old = g_xpc_conn;
    g_xpc_conn = NULL;
    g_xpc_gen += 1;
    g_xpc_invalidated = 0;
    pthread_mutex_unlock(&g_xpc_lock);
    if (old) {
        xpc_connection_cancel(old);
    }
}

static int clot_pro_prod_is_connected(void *ctx) {
    (void)ctx;
    pthread_mutex_lock(&g_xpc_lock);
    int connected = (g_xpc_conn && !g_xpc_invalidated) ? 1 : 0;
    pthread_mutex_unlock(&g_xpc_lock);
    return connected;
}

static int clot_pro_prod_send_request(void *ctx, NSDictionary *request,
                                      NSMutableDictionary *reply) {
    (void)ctx;
    pthread_mutex_lock(&g_xpc_lock);
    if (!g_xpc_conn || g_xpc_invalidated) {
        pthread_mutex_unlock(&g_xpc_lock);
        return CLOT_PRO_SEND_NOT_SUBMITTED;
    }
    xpc_connection_t connection = g_xpc_conn;
    uint64_t gen = g_xpc_gen;
    pthread_mutex_unlock(&g_xpc_lock);

    xpc_object_t message = clot_pro_xpc_from_dict(request);
    if (!message) {
        return CLOT_PRO_SEND_NOT_SUBMITTED;
    }
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    if (!semaphore) {
        return CLOT_PRO_SEND_NOT_SUBMITTED;
    }
    __block NSMutableDictionary *response = nil;
    xpc_connection_send_message_with_reply(
        connection, message,
        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0),
        ^(xpc_object_t object) {
            xpc_type_t type = xpc_get_type(object);
            if (type == XPC_TYPE_DICTIONARY) {
                NSMutableDictionary *dict = [NSMutableDictionary dictionary];
                clot_pro_xpc_into_dict(object, dict);
                response = dict;
            } else if (type == XPC_TYPE_ERROR) {
                pthread_mutex_lock(&g_xpc_lock);
                if (clot_pro_xpc_generation_matches(gen, g_xpc_gen)) {
                    g_xpc_invalidated = 1;
                }
                pthread_mutex_unlock(&g_xpc_lock);
            }
            dispatch_semaphore_signal(semaphore);
        });
    long waited = dispatch_semaphore_wait(
        semaphore, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    if (waited != 0) {
        return CLOT_PRO_ERR_TIMEOUT;
    }
    if (!response) {
        return CLOT_PRO_ERR_TRANSPORT;
    }
    [reply removeAllObjects];
    [reply addEntriesFromDictionary:response];
    return 0;
}

static SMAppService *clot_pro_daemon_service(void) {
    return [SMAppService
        daemonServiceWithPlistName:@"local.clot.pro.helper.plist"];
}

static int clot_pro_map_sm_status(SMAppServiceStatus status) {
    switch (status) {
    case SMAppServiceStatusNotRegistered:
        return CLOT_PRO_HELPER_STATUS_NOT_REGISTERED;
    case SMAppServiceStatusEnabled:
        return CLOT_PRO_HELPER_STATUS_ENABLED;
    case SMAppServiceStatusRequiresApproval:
        return CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL;
    case SMAppServiceStatusNotFound:
        return CLOT_PRO_HELPER_STATUS_NOT_FOUND;
    default:
        return CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    }
}

int clot_pro_resolve_helper_status(int bundle_status, int legacy_status) {
    if (bundle_status == CLOT_PRO_HELPER_STATUS_ENABLED) {
        return CLOT_PRO_HELPER_STATUS_ENABLED;
    }
    if (bundle_status == CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL) {
        return CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL;
    }
    if (bundle_status == CLOT_PRO_HELPER_STATUS_NOT_REGISTERED) {
        return CLOT_PRO_HELPER_STATUS_NOT_REGISTERED;
    }
    if (bundle_status == CLOT_PRO_HELPER_STATUS_NOT_FOUND) {
        if (legacy_status == CLOT_PRO_HELPER_STATUS_ENABLED) {
            return CLOT_PRO_HELPER_STATUS_ENABLED;
        }
        if (legacy_status == CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL) {
            return CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL;
        }
        return CLOT_PRO_HELPER_STATUS_NOT_FOUND;
    }
    return CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
}

int clot_pro_is_legacy_helper_status(int bundle_status, int legacy_status) {
    if (bundle_status != CLOT_PRO_HELPER_STATUS_NOT_FOUND) {
        return 0;
    }
    if (legacy_status == CLOT_PRO_HELPER_STATUS_ENABLED ||
        legacy_status == CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL) {
        return 1;
    }
    return 0;
}

static int clot_pro_prod_helper_status(void *ctx) {
    (void)ctx;
    SMAppService *service = clot_pro_daemon_service();
    if (!service) {
        return CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    }
    int bundle_status = clot_pro_map_sm_status(service.status);
    int legacy_status = CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    if (bundle_status == CLOT_PRO_HELPER_STATUS_NOT_FOUND) {
        NSURL *legacyURL = [NSURL
            fileURLWithPath:@"/Library/LaunchDaemons/local.clot.pro.helper.plist"];
        legacy_status =
            clot_pro_map_sm_status([SMAppService statusForLegacyURL:legacyURL]);
    }
    return clot_pro_resolve_helper_status(bundle_status, legacy_status);
}

static int clot_pro_prod_helper_is_legacy(void *ctx) {
    (void)ctx;
    SMAppService *service = clot_pro_daemon_service();
    if (!service) {
        return 0;
    }
    int bundle_status = clot_pro_map_sm_status(service.status);
    int legacy_status = CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    if (bundle_status == CLOT_PRO_HELPER_STATUS_NOT_FOUND) {
        NSURL *legacyURL = [NSURL
            fileURLWithPath:@"/Library/LaunchDaemons/local.clot.pro.helper.plist"];
        legacy_status =
            clot_pro_map_sm_status([SMAppService statusForLegacyURL:legacyURL]);
    }
    return clot_pro_is_legacy_helper_status(bundle_status, legacy_status);
}

static int clot_pro_prod_helper_register(void *ctx) {
    (void)ctx;
    SMAppService *service = clot_pro_daemon_service();
    if (!service) {
        return -1;
    }
    NSError *error = nil;
    BOOL ok = [service registerAndReturnError:&error];
    if (!ok || error) {
        return -1;
    }
    return 0;
}

static int clot_pro_prod_helper_unregister(void *ctx) {
    (void)ctx;
    SMAppService *service = clot_pro_daemon_service();
    if (!service) {
        return -1;
    }
    NSError *error = nil;
    BOOL ok = [service unregisterAndReturnError:&error];
    if (!ok || error) {
        return -1;
    }
    return 0;
}

static ClotProTransportOps clot_pro_production_ops(void) {
    ClotProTransportOps ops;
    memset(&ops, 0, sizeof(ops));
    ops.ctx = NULL;
    ops.send_request = clot_pro_prod_send_request;
    ops.connect = clot_pro_prod_connect;
    ops.disconnect = clot_pro_prod_disconnect;
    ops.is_connected = clot_pro_prod_is_connected;
    ops.helper_status = clot_pro_prod_helper_status;
    ops.helper_register = clot_pro_prod_helper_register;
    ops.helper_unregister = clot_pro_prod_helper_unregister;
    ops.now_ms = NULL;
    ops.helper_is_legacy = clot_pro_prod_helper_is_legacy;
    return ops;
}

// ---------------------------------------------------------------------------
// Client state and handshake
// ---------------------------------------------------------------------------

static void clot_pro_client_reset_state(ClotProClient *client) {
    memset(client, 0, sizeof(*client));
}

static void clot_pro_client_ensure_init_locked(void) {
    if (g_client_ready) {
        return;
    }
    g_client_ready = 1;
    clot_pro_client_reset_state(&g_client);
    g_client.ops = clot_pro_production_ops();
}

void clot_pro_client_install_ops(const ClotProTransportOps *ops) {
    pthread_mutex_lock(&g_client_lock);
    g_client_ready = 1;
    clot_pro_client_reset_state(&g_client);
    if (ops) {
        g_client.ops = *ops;
    } else {
        g_client.ops = clot_pro_production_ops();
    }
    pthread_mutex_unlock(&g_client_lock);
}

void clot_pro_client_set_notification_handler(ClotProNotifyFn fn, void *ctx) {
    pthread_mutex_lock(&g_client_lock);
    g_notify_fn = fn;
    g_notify_ctx = ctx;
    pthread_mutex_unlock(&g_client_lock);
}

static uint64_t clot_pro_client_now_ms(ClotProClient *client) {
    if (client->ops.now_ms) {
        return client->ops.now_ms(client->ops.ctx);
    }
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ull +
           (uint64_t)(ts.tv_nsec / 1000000l);
}

static void clot_pro_client_post_notification(const char *name) {
    if (!name) {
        return;
    }
    if (g_notify_fn) {
        g_notify_fn(g_notify_ctx, name);
        return;
    }
    CFStringRef cf_name = CFStringCreateWithCString(
        kCFAllocatorDefault, name, kCFStringEncodingUTF8);
    if (!cf_name) {
        return;
    }
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(), cf_name, NULL, NULL, true);
    CFRelease(cf_name);
}

static void clot_pro_client_mark_disconnected(ClotProClient *client,
                                              uint64_t now) {
    if (client->connected && client->ops.disconnect) {
        client->ops.disconnect(client->ops.ctx);
    }
    client->connected = 0;
    client->handshake_done = 0;
    client->version = 0;
    client->goldengate = 0;
    client->tahoe = 0;
    client->preferences = 0;
    client->magsafe_led = 0;
    client->has_attempted = 1;
    client->last_attempt_ms = now;
}

static int clot_pro_client_send_raw(ClotProClient *client,
                                    NSDictionary *request,
                                    NSMutableDictionary *reply,
                                    int *out_submitted) {
    if (out_submitted) {
        *out_submitted = 0;
    }
    if (!client->ops.send_request) {
        return CLOT_PRO_ERR_TRANSPORT;
    }
    [reply removeAllObjects];
    int rc = client->ops.send_request(client->ops.ctx, request, reply);
    if (rc != 0) {
        uint64_t now = clot_pro_client_now_ms(client);
        clot_pro_client_mark_disconnected(client, now);
        if (rc == CLOT_PRO_SEND_NOT_SUBMITTED) {
            // The request was never handed to the transport, so no remote
            // mutation could have occurred.
            return CLOT_PRO_ERR_TRANSPORT;
        }
        if (out_submitted) {
            *out_submitted = 1;
        }
        if (rc == CLOT_PRO_ERR_TIMEOUT) {
            return CLOT_PRO_ERR_TIMEOUT;
        }
        if (rc == CLOT_PRO_ERR_UNCERTAIN) {
            return CLOT_PRO_ERR_UNCERTAIN;
        }
        return CLOT_PRO_ERR_TRANSPORT;
    }
    if (out_submitted) {
        *out_submitted = 1;
    }
    return CLOT_PRO_OK;
}

// Exact integer decoding for XPC replies: reject non-numbers, booleans,
// floats, unsigned values above INT_MAX and values outside the int range
// instead of silently truncating via intValue.
static int clot_pro_dict_exact_int(NSDictionary *dict, NSString *key,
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
        long long raw = number.longLongValue;
        if (raw < (long long)INT_MIN || raw > (long long)INT_MAX) {
            return 0;
        }
        *out_value = (int)raw;
        return 1;
    }
    case 'B':
    case 'f':
    case 'd':
    default:
        return 0;
    }
}

// Helper error codes are zero (success) or negative. Returns 1 only when
// the reply carries a cleanly decoded valid helper error code.
static int clot_pro_client_decode_error(NSDictionary *reply,
                                        int *out_error) {
    int value = 0;
    if (!clot_pro_dict_exact_int(reply, @CLOT_XPC_KEY_ERROR, &value)) {
        return 0;
    }
    if (value > 0) {
        return 0;
    }
    *out_error = value;
    return 1;
}

static int clot_pro_reply_flag(NSDictionary *reply, NSString *key,
                               int *out_value) {
    int value = 0;
    if (!clot_pro_dict_exact_int(reply, key, &value)) {
        return 0;
    }
    if (value != 0 && value != 1) {
        return 0;
    }
    *out_value = value;
    return 1;
}

// Explicit allowlist of helper protocol error codes defined in
// clot_helper_protocol.h. Any other negative value from a mutating helper
// request is contradictory metadata and must be reported as uncertain.
static int clot_pro_helper_error_known(int error) {
    switch (error) {
    case CLOT_HELPER_OK:
    case CLOT_HELPER_ERR_INVALID_REQUEST:
    case CLOT_HELPER_ERR_UNKNOWN_OP:
    case CLOT_HELPER_ERR_UNSUPPORTED:
    case CLOT_HELPER_ERR_INVALID_ARGUMENT:
    case CLOT_HELPER_ERR_TRANSPORT:
    case CLOT_HELPER_ERR_PEER_INVALID:
    case CLOT_HELPER_ERR_SMC:
    case CLOT_HELPER_ERR_PREFERENCES:
    case CLOT_HELPER_ERR_SLEEP:
    case CLOT_HELPER_ERR_PARTIAL_MUTATION:
    case CLOT_HELPER_ERR_UNCERTAIN:
    case CLOT_HELPER_ERR_RESTORE_FAILED:
    case CLOT_HELPER_ERR_BUSY:
        return 1;
    default:
        return 0;
    }
}

static int clot_pro_op_is_mutating(id op_value) {
    if (![op_value isKindOfClass:[NSString class]]) {
        return 0;
    }
    NSString *op = (NSString *)op_value;
    return [op isEqualToString:@CLOT_XPC_OP_APPLY_GOLDENGATE] ||
           [op isEqualToString:@CLOT_XPC_OP_APPLY_TAHOE] ||
           [op isEqualToString:@CLOT_XPC_OP_APPLY_PREFERENCES] ||
           [op isEqualToString:@CLOT_XPC_OP_SET_MAGSAFE_LED] ||
           [op isEqualToString:@CLOT_XPC_OP_SET_SLEEP_POLICY] ||
           [op isEqualToString:@CLOT_XPC_OP_RELEASE_DISCHARGE] ||
           [op isEqualToString:@CLOT_XPC_OP_RESET];
}

static int clot_pro_client_ensure_connected(ClotProClient *client) {
    uint64_t now = clot_pro_client_now_ms(client);
    if (client->connected) {
        if (client->ops.is_connected &&
            !client->ops.is_connected(client->ops.ctx)) {
            clot_pro_client_mark_disconnected(client, now);
        } else {
            return CLOT_PRO_OK;
        }
    }
    if (client->has_attempted) {
        if (now >= client->last_attempt_ms &&
            (now - client->last_attempt_ms) <
                CLOT_PRO_RECONNECT_BACKOFF_MS) {
            return CLOT_PRO_ERR_RECONNECT_BACKOFF;
        }
        if (now < client->last_attempt_ms) {
            client->last_attempt_ms = now;
        }
    }
    client->has_attempted = 1;
    client->last_attempt_ms = now;

    if (client->ops.connect) {
        int connect_rc = client->ops.connect(client->ops.ctx);
        if (connect_rc != 0) {
            return connect_rc < 0 ? connect_rc : CLOT_PRO_ERR_CONNECT;
        }
    }

    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int handshake_rc = clot_pro_client_send_raw(
        client, @{@CLOT_XPC_KEY_OP : @CLOT_XPC_OP_HANDSHAKE}, reply, NULL);
    if (handshake_rc != CLOT_PRO_OK) {
        return CLOT_PRO_ERR_HANDSHAKE;
    }
    int error = 0;
    if (!clot_pro_client_decode_error(reply, &error) || error != 0) {
        clot_pro_client_mark_disconnected(client, now);
        return CLOT_PRO_ERR_HANDSHAKE;
    }
    int version = 0;
    if (!clot_pro_dict_exact_int(reply, @CLOT_XPC_KEY_VERSION, &version) ||
        version != CLOT_PRO_HELPER_VERSION) {
        clot_pro_client_mark_disconnected(client, now);
        return CLOT_PRO_ERR_HANDSHAKE;
    }
    int goldengate = 0;
    int tahoe = 0;
    int preferences = 0;
    int magsafe_led = 0;
    if (!clot_pro_reply_flag(reply, @CLOT_XPC_KEY_GOLDENGATE, &goldengate) ||
        !clot_pro_reply_flag(reply, @CLOT_XPC_KEY_TAHOE, &tahoe) ||
        !clot_pro_reply_flag(reply, @CLOT_XPC_KEY_PREFERENCES,
                             &preferences) ||
        !clot_pro_reply_flag(reply, @CLOT_XPC_KEY_MAGSAFE_LED,
                             &magsafe_led)) {
        clot_pro_client_mark_disconnected(client, now);
        return CLOT_PRO_ERR_HANDSHAKE;
    }
    client->version = version;
    client->goldengate = goldengate;
    client->tahoe = tahoe;
    client->preferences = preferences;
    client->magsafe_led = magsafe_led;
    client->connected = 1;
    client->handshake_done = 1;
    client->generation += 1;
    return CLOT_PRO_OK;
}

static int32_t clot_pro_client_send_op(ClotProClient *client,
                                       NSDictionary *request,
                                       NSMutableDictionary *reply) {
    int rc = clot_pro_client_ensure_connected(client);
    if (rc != CLOT_PRO_OK) {
        return rc;
    }
    int mutating = clot_pro_op_is_mutating(request[@CLOT_XPC_KEY_OP]);
    int submitted = 0;
    rc = clot_pro_client_send_raw(client, request, reply, &submitted);
    if (rc != CLOT_PRO_OK) {
        if (mutating && submitted) {
            return CLOT_PRO_ERR_UNCERTAIN;
        }
        return rc;
    }
    int helper_error = 0;
    if (!clot_pro_client_decode_error(reply, &helper_error)) {
        // Malformed/missing/out-of-range error field after submission.
        return mutating ? CLOT_PRO_ERR_UNCERTAIN : CLOT_PRO_ERR_TRANSPORT;
    }
    if (mutating) {
        int mutated = 0;
        if (reply[@CLOT_XPC_KEY_MUTATED] != nil) {
            if (!clot_pro_reply_flag(reply, @CLOT_XPC_KEY_MUTATED,
                                     &mutated)) {
                return CLOT_PRO_ERR_UNCERTAIN;
            }
        } else {
            mutated = (helper_error == CLOT_HELPER_ERR_PARTIAL_MUTATION ||
                       helper_error == CLOT_HELPER_ERR_UNCERTAIN ||
                       helper_error == CLOT_HELPER_ERR_RESTORE_FAILED)
                          ? 1
                          : 0;
        }
        if (mutated == 1 && helper_error != CLOT_HELPER_OK) {
            if (helper_error == CLOT_HELPER_ERR_PARTIAL_MUTATION) {
                return CLOT_PRO_ERR_PARTIAL_MUTATION;
            }
            if (helper_error == CLOT_HELPER_ERR_RESTORE_FAILED) {
                return CLOT_PRO_ERR_RESTORE_FAILED;
            }
            // Contradictory reply (e.g. a normal refusal code with
            // mutated=1): a write may have happened, so never report a
            // pre-mutation failure.
            return CLOT_PRO_ERR_UNCERTAIN;
        }
        if (helper_error < 0 &&
            !clot_pro_helper_error_known(helper_error)) {
            return CLOT_PRO_ERR_UNCERTAIN;
        }
    }
    return helper_error;
}

// ---------------------------------------------------------------------------
// C ABI
// ---------------------------------------------------------------------------

int32_t clot_pro_helper_status(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    if (!g_client.ops.helper_status) {
        pthread_mutex_unlock(&g_client_lock);
        return CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    }
    int status = g_client.ops.helper_status(g_client.ops.ctx);
    pthread_mutex_unlock(&g_client_lock);
    if (status < 0 || status > 3) {
        return CLOT_PRO_HELPER_STATUS_UNSUPPORTED;
    }
    return (int32_t)status;
}

int32_t clot_pro_helper_is_legacy(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    if (!g_client.ops.helper_is_legacy) {
        pthread_mutex_unlock(&g_client_lock);
        return 0;
    }
    int is_legacy = g_client.ops.helper_is_legacy(g_client.ops.ctx);
    pthread_mutex_unlock(&g_client_lock);
    return is_legacy != 0 ? 1 : 0;
}

int32_t clot_pro_helper_register(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    if (!g_client.ops.helper_register) {
        pthread_mutex_unlock(&g_client_lock);
        return -1;
    }
    int rc = g_client.ops.helper_register(g_client.ops.ctx);
    pthread_mutex_unlock(&g_client_lock);
    if (rc != 0) {
        return rc < 0 ? rc : -1;
    }
    return 0;
}

int32_t clot_pro_helper_unregister(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    if (!g_client.ops.helper_unregister) {
        pthread_mutex_unlock(&g_client_lock);
        return -1;
    }
    int rc = g_client.ops.helper_unregister(g_client.ops.ctx);
    pthread_mutex_unlock(&g_client_lock);
    if (rc != 0) {
        return rc < 0 ? rc : -1;
    }
    return 0;
}

int32_t clot_pro_probe_caps(int32_t *macos_major, int32_t *powerui,
                            int32_t *goldengate, int32_t *tahoe,
                            int32_t *preferences, int32_t *magsafe_led,
                            int32_t *helper_connected) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    int32_t major = clot_powerui_macos_major();
    int32_t pui_supported = 0;
    int32_t pui_enabled = 0;
    int32_t pui_limit = 0;
    int32_t probe_rc =
        clot_powerui_probe(&pui_supported, &pui_enabled, &pui_limit);
    int32_t powerui_ok =
        (probe_rc == CLOT_POWERUI_OK && pui_supported != 0) ? 1 : 0;

    int32_t connected = 0;
    int32_t gg = 0;
    int32_t th = 0;
    int32_t pr = 0;
    int32_t led = 0;
    if (clot_pro_client_ensure_connected(&g_client) == CLOT_PRO_OK) {
        connected = 1;
        gg = g_client.goldengate;
        th = g_client.tahoe;
        pr = g_client.preferences;
        led = g_client.magsafe_led;
    }
    pthread_mutex_unlock(&g_client_lock);
    if (macos_major) {
        *macos_major = major;
    }
    if (powerui) {
        *powerui = powerui_ok;
    }
    if (goldengate) {
        *goldengate = gg;
    }
    if (tahoe) {
        *tahoe = th;
    }
    if (preferences) {
        *preferences = pr;
    }
    if (magsafe_led) {
        *magsafe_led = led;
    }
    if (helper_connected) {
        *helper_connected = connected;
    }
    return CLOT_PRO_OK;
}

int32_t clot_pro_apply_backend(int32_t backend_kind, int32_t intent_kind,
                               int32_t target, int32_t current_soc,
                               int32_t sailing_lower) {
    if (backend_kind == CLOT_BACKEND_POWERUI) {
        return clot_powerui_apply_intent(intent_kind, target, current_soc);
    }
    if (backend_kind != CLOT_BACKEND_GOLDENGATE_SMC &&
        backend_kind != CLOT_BACKEND_TAHOE_SMC &&
        backend_kind != CLOT_BACKEND_PREFERENCES) {
        return CLOT_PRO_ERR_INVALID_ARGUMENT;
    }
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    request[@CLOT_XPC_KEY_INTENT] = @(intent_kind);
    request[@CLOT_XPC_KEY_TARGET] = @(target);
    request[@CLOT_XPC_KEY_CURRENT_SOC] = @(current_soc);
    if (backend_kind == CLOT_BACKEND_GOLDENGATE_SMC) {
        request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_APPLY_GOLDENGATE;
        request[@CLOT_XPC_KEY_SAILING_LOWER] = @(sailing_lower);
    } else if (backend_kind == CLOT_BACKEND_TAHOE_SMC) {
        request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_APPLY_TAHOE;
    } else {
        request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_APPLY_PREFERENCES;
    }
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int32_t rc = clot_pro_client_send_op(&g_client, request, reply);
    if (rc == CLOT_PRO_OK && backend_kind == CLOT_BACKEND_PREFERENCES) {
        // RE report 6.2: the notification post is app-side, after the
        // helper's preferences write and verified readback succeed.
        clot_pro_client_post_notification(CLOT_PRO_MCL_NOTIFICATION);
    }
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}

int32_t clot_pro_set_magsafe_led(int32_t mode) {
    if (mode < CLOT_LED_AUTO || mode > CLOT_LED_OFF) {
        return CLOT_PRO_ERR_INVALID_ARGUMENT;
    }
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_SET_MAGSAFE_LED;
    request[@CLOT_XPC_KEY_LED_MODE] = @(mode);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int32_t rc = clot_pro_client_send_op(&g_client, request, reply);
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}

int32_t clot_pro_set_sleep_policy(int32_t allow_sleep, int32_t prevent_idle) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_SET_SLEEP_POLICY;
    request[@CLOT_XPC_KEY_ALLOW_SLEEP] = @(allow_sleep != 0 ? 1 : 0);
    request[@CLOT_XPC_KEY_PREVENT_IDLE] = @(prevent_idle != 0 ? 1 : 0);
    // Keep Awake until Limit holds the idle-sleep assertion only; the
    // bridge never asks the helper for a system-sleep assertion.
    request[@CLOT_XPC_KEY_PREVENT_SYSTEM] = @0;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int32_t rc = clot_pro_client_send_op(&g_client, request, reply);
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}

int32_t clot_pro_helper_reset(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_RESET;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int32_t rc = clot_pro_client_send_op(&g_client, request, reply);
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}

int32_t clot_pro_client_reconnect(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    ClotProTransportOps ops = g_client.ops;
    if (ops.disconnect) {
        ops.disconnect(ops.ctx);
    }
    uint64_t generation = g_client.generation;
    memset(&g_client, 0, sizeof(g_client));
    g_client.ops = ops;
    g_client.generation = generation;
    int32_t rc = clot_pro_client_ensure_connected(&g_client);
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}

int32_t clot_pro_client_is_connected(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    pthread_mutex_lock(&g_xpc_lock);
    int xpc_invalidated = g_xpc_invalidated;
    pthread_mutex_unlock(&g_xpc_lock);
    int connected = 0;
    if (g_client.connected && !xpc_invalidated) {
        if (!g_client.ops.is_connected ||
            g_client.ops.is_connected(g_client.ops.ctx)) {
            connected = 1;
        }
    }
    pthread_mutex_unlock(&g_client_lock);
    return connected;
}

uint64_t clot_pro_client_generation(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    uint64_t generation = g_client.generation;
    pthread_mutex_unlock(&g_client_lock);
    return generation;
}

int32_t clot_pro_release_discharge(void) {
    pthread_mutex_lock(&g_client_lock);
    clot_pro_client_ensure_init_locked();
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    request[@CLOT_XPC_KEY_OP] = @CLOT_XPC_OP_RELEASE_DISCHARGE;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    int32_t rc = clot_pro_client_send_op(&g_client, request, reply);
    pthread_mutex_unlock(&g_client_lock);
    return rc;
}
