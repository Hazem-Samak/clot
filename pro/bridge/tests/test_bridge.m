// Offline tests for the Clot app-side bridge (PowerUI + Pro helper client).
// The PowerUI framework is mocked through ClotPowerUIOps and the helper
// client connects in-process to clot_helper_handle_request through an
// in-memory transport. No live system state is touched.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <xpc/xpc.h>

#include <stddef.h>
#include <stdio.h>
#include <string.h>

#import "../clot_powerui.h"
#import "../clot_pro_client.h"
#import "../../helper/clot_helper_protocol.h"
#import "../../helper/helper_server.h"

static int g_checks = 0;
static int g_failures = 0;

// Transport test injection state (single-threaded offline tests).
static NSMutableDictionary *g_custom_reply = nil;
static NSDictionary *g_last_request = nil;

#define CHECK(cond)                                                           \
    do {                                                                      \
        g_checks += 1;                                                        \
        if (!(cond)) {                                                        \
            g_failures += 1;                                                  \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
        }                                                                     \
    } while (0)

#define CHECK_INT(actual, expected)                                           \
    do {                                                                      \
        long long _actual = (long long)(actual);                              \
        long long _expected = (long long)(expected);                          \
        g_checks += 1;                                                        \
        if (_actual != _expected) {                                           \
            g_failures += 1;                                                  \
            fprintf(stderr, "FAIL %s:%d: %s = %lld, expected %s = %lld\n",    \
                    __FILE__, __LINE__, #actual, _actual, #expected,          \
                    _expected);                                               \
        }                                                                     \
    } while (0)

#define FAKE_TYPE_UI8 0x75693820u
#define FAKE_TYPE_UI32 0x75693332u
#define FAKE_TYPE_HEX 0x6865785fu
#define FAKE_SMC_MAX_KEYS 24
#define FAKE_SMC_MAX_LOG 256

// ---------------------------------------------------------------------------
// Fake PowerUI
// ---------------------------------------------------------------------------

typedef struct {
    int supported;
    int enabled;
    int limit;
    int enable_count;
    int set_count;
    int last_set;
    int fresh_count;
    int fresh_enabled_count;
    int use_readback_override;
    int readback_limit;
    int fail_set;
    int enable_rc;
    int fail_fresh_read;
    int use_enabled_readback_override;
    int readback_enabled;
    int fail_fresh_enabled_read;
    int offered[8];
    int offered_count;
} FakePowerUI;

static int fake_pui_supported(void *ctx) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    return st->supported;
}

static int fake_pui_enabled(void *ctx, int *out_enabled) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    if (!out_enabled) {
        return -1;
    }
    *out_enabled = st->enabled;
    return 0;
}

static int fake_pui_get_limit(void *ctx, int *out_limit) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    if (!out_limit) {
        return -1;
    }
    *out_limit = st->limit;
    return 0;
}

static int fake_pui_set_limit(void *ctx, int limit) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    st->set_count += 1;
    st->last_set = limit;
    if (st->fail_set) {
        return -1;
    }
    st->limit = limit;
    return 0;
}

static int fake_pui_enable(void *ctx) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    st->enable_count += 1;
    if (st->enable_rc != 0) {
        return st->enable_rc;
    }
    st->enabled = 1;
    return 0;
}

static int fake_pui_get_limit_fresh(void *ctx, int *out_limit) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    st->fresh_count += 1;
    if (st->fail_fresh_read || !out_limit) {
        return -1;
    }
    *out_limit = st->use_readback_override ? st->readback_limit : st->limit;
    return 0;
}

static int fake_pui_is_enabled_fresh(void *ctx, int *out_enabled) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    st->fresh_enabled_count += 1;
    if (st->fail_fresh_enabled_read || !out_enabled) {
        return -1;
    }
    *out_enabled = st->use_enabled_readback_override ? st->readback_enabled
                                                     : st->enabled;
    return 0;
}

static int fake_pui_is_limit_offered(void *ctx, int limit) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    int i = 0;
    while (i < st->offered_count) {
        if (st->offered[i] == limit) {
            return 1;
        }
        i += 1;
    }
    return 0;
}

static void fake_pui_offer_defaults(FakePowerUI *st) {
    static const int defaults[] = {80, 85, 90, 95, 100};
    int i = 0;
    while (i < 5) {
        st->offered[i] = defaults[i];
        i += 1;
    }
    st->offered_count = 5;
}

static ClotPowerUIOps fake_powerui_ops(FakePowerUI *st) {
    ClotPowerUIOps ops;
    memset(&ops, 0, sizeof(ops));
    ops.ctx = st;
    ops.is_supported = fake_pui_supported;
    ops.is_enabled = fake_pui_enabled;
    ops.get_limit = fake_pui_get_limit;
    ops.set_limit = fake_pui_set_limit;
    ops.enable = fake_pui_enable;
    ops.get_limit_fresh = fake_pui_get_limit_fresh;
    ops.available_limits = NULL;
    ops.is_limit_offered = fake_pui_is_limit_offered;
    ops.is_enabled_fresh = fake_pui_is_enabled_fresh;
    return ops;
}

// ---------------------------------------------------------------------------
// Fake AppleSMC / Preferences / sleep (in-process helper world)
// ---------------------------------------------------------------------------

typedef struct {
    uint32_t key;
    uint32_t size;
    uint32_t type;
    uint8_t bytes[32];
    int present;
} FakeSmcKey;

typedef struct {
    FakeSmcKey keys[FAKE_SMC_MAX_KEYS];
    int key_count;
    int open_count;
    int close_count;
    int call_count;
    int fail_writes;
    int fail_reads;
    int read_bytes_not_found_key_set;
    uint32_t read_bytes_not_found_key;
    int transport_fail_key_set;
    uint32_t transport_fail_key;
    uint32_t write_log[FAKE_SMC_MAX_LOG];
    int write_log_count;
} FakeSmcState;

static uint32_t fake_key(const char *fourcc) {
    const unsigned char *s = (const unsigned char *)fourcc;
    return ((uint32_t)s[0] << 24) | ((uint32_t)s[1] << 16) |
           ((uint32_t)s[2] << 8) | (uint32_t)s[3];
}

static FakeSmcKey *fake_smc_find(FakeSmcState *st, uint32_t key) {
    int i = 0;
    while (i < st->key_count) {
        if (st->keys[i].present && st->keys[i].key == key) {
            return &st->keys[i];
        }
        i += 1;
    }
    return NULL;
}

static void fake_smc_add(FakeSmcState *st, const char *fourcc, uint32_t size,
                         uint32_t type, uint32_t value) {
    FakeSmcKey *k = &st->keys[st->key_count];
    st->key_count += 1;
    memset(k, 0, sizeof(*k));
    k->key = fake_key(fourcc);
    k->size = size;
    k->type = type;
    k->present = 1;
    uint32_t v = value;
    uint32_t i = 0;
    while (i < size && i < 4) {
        k->bytes[i] = (uint8_t)(v >> (8 * i));
        i += 1;
    }
}

static int fake_smc_byte(FakeSmcState *st, const char *fourcc) {
    FakeSmcKey *k = fake_smc_find(st, fake_key(fourcc));
    if (!k || k->size != 1) {
        return -1;
    }
    return (int)k->bytes[0];
}

static int fake_smc_open(void *ctx) {
    FakeSmcState *st = (FakeSmcState *)ctx;
    st->open_count += 1;
    return 0;
}

static void fake_smc_close(void *ctx) {
    FakeSmcState *st = (FakeSmcState *)ctx;
    st->close_count += 1;
}

static int fake_smc_call(void *ctx, uint32_t selector, const void *input,
                         size_t input_size, void *output, size_t *output_size) {
    FakeSmcState *st = (FakeSmcState *)ctx;
    st->call_count += 1;
    if (selector != CLOT_SMC_SELECTOR || input_size != CLOT_SMC_KEY_DATA_SIZE ||
        !input || !output || !output_size ||
        *output_size < CLOT_SMC_KEY_DATA_SIZE) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    const ClotSmcKeyData *request = (const ClotSmcKeyData *)input;
    ClotSmcKeyData *reply = (ClotSmcKeyData *)output;
    memset(reply, 0, sizeof(*reply));
    reply->key = request->key;
    *output_size = CLOT_SMC_KEY_DATA_SIZE;

    if (st->transport_fail_key_set &&
        request->key == st->transport_fail_key) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    FakeSmcKey *k = fake_smc_find(st, request->key);
    if (!k) {
        reply->result = 0x84;
        return 0;
    }
    if (st->fail_reads) {
        reply->result = 0x85;
        return 0;
    }
    if (request->data8 == CLOT_SMC_CMD_READ_KEY_INFO) {
        reply->key_info.data_size = k->size;
        reply->key_info.data_type = k->type;
        reply->result = 0;
        return 0;
    }
    if (request->data8 == CLOT_SMC_CMD_READ_BYTES) {
        if (st->read_bytes_not_found_key_set &&
            request->key == st->read_bytes_not_found_key) {
            reply->result = 0x84;
            return 0;
        }
        if (request->key_info.data_size != k->size) {
            reply->result = 0x85;
            return 0;
        }
        reply->key_info.data_size = k->size;
        reply->key_info.data_type = k->type;
        memcpy(reply->bytes, k->bytes, k->size);
        reply->result = 0;
        return 0;
    }
    if (request->data8 == CLOT_SMC_CMD_WRITE_BYTES) {
        if (st->fail_writes) {
            reply->result = 0x86;
            return 0;
        }
        if (request->key_info.data_size != k->size) {
            reply->result = 0x87;
            return 0;
        }
        memcpy(k->bytes, request->bytes, k->size);
        if (st->write_log_count < FAKE_SMC_MAX_LOG) {
            st->write_log[st->write_log_count] = request->key;
            st->write_log_count += 1;
        }
        reply->result = 0;
        return 0;
    }
    reply->result = 0x88;
    return 0;
}

static ClotSmcOps fake_smc_ops(FakeSmcState *st) {
    ClotSmcOps ops;
    ops.ctx = st;
    ops.open = fake_smc_open;
    ops.close = fake_smc_close;
    ops.call_struct = fake_smc_call;
    return ops;
}

typedef struct {
    void *dict; // bridged NSMutableDictionary
    int read_count;
    int write_count;
    int remove_count;
    int sync_count;
    int stale_reads;
} FakePrefsState;

static CFPropertyListRef fake_prefs_read(void *ctx, const char *domain,
                                         const char *key) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->read_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        return NULL;
    }
    if (st->stale_reads > 0) {
        st->stale_reads -= 1;
        if (strcmp(key, "mclLimitValue") == 0) {
            return CFBridgingRetain(@999);
        }
        if (strcmp(key, "MCLFeatureState") == 0) {
            return CFBridgingRetain(@0);
        }
        return CFBridgingRetain(@NO);
    }
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    id value = dict[[NSString stringWithUTF8String:key]];
    if (!value) {
        return NULL;
    }
    return CFBridgingRetain(value);
}

static int fake_prefs_write(void *ctx, const char *domain, const char *key,
                            CFPropertyListRef value) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->write_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    id obj = (__bridge id)value;
    if (!obj) {
        return CLOT_PREFS_ERR_WRITE;
    }
    dict[[NSString stringWithUTF8String:key]] = obj;
    return CLOT_PREFS_OK;
}

static int fake_prefs_remove(void *ctx, const char *domain, const char *key) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->remove_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        return CLOT_PREFS_ERR_DOMAIN;
    }
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    [dict removeObjectForKey:[NSString stringWithUTF8String:key]];
    return CLOT_PREFS_OK;
}

static int fake_prefs_synchronize(void *ctx, const char *domain) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->sync_count += 1;
    return clot_prefs_domain_is_locked(domain) ? CLOT_PREFS_OK
                                               : CLOT_PREFS_ERR_DOMAIN;
}

static ClotPrefsOps fake_prefs_ops(FakePrefsState *st) {
    ClotPrefsOps ops;
    ops.ctx = st;
    ops.read_key = fake_prefs_read;
    ops.write_key = fake_prefs_write;
    ops.remove_key = fake_prefs_remove;
    ops.synchronize = fake_prefs_synchronize;
    return ops;
}

static int fake_prefs_int(FakePrefsState *st, const char *key) {
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    id value = dict[[NSString stringWithUTF8String:key]];
    if (!value) {
        return -1;
    }
    return [value intValue];
}

typedef struct {
    int create_count;
    int release_count;
    uint32_t next_id;
    int active_count;
} FakeSleepState;

static int fake_sleep_create(void *ctx, int kind, uint32_t *out_id) {
    (void)kind;
    FakeSleepState *st = (FakeSleepState *)ctx;
    if (!out_id) {
        return CLOT_SLEEP_ERR_CREATE;
    }
    st->create_count += 1;
    st->next_id += 1;
    *out_id = st->next_id;
    st->active_count += 1;
    return CLOT_SLEEP_OK;
}

static void fake_sleep_release(void *ctx, uint32_t id) {
    (void)id;
    FakeSleepState *st = (FakeSleepState *)ctx;
    st->release_count += 1;
    if (st->active_count > 0) {
        st->active_count -= 1;
    }
}

static ClotSleepOps fake_sleep_ops(FakeSleepState *st) {
    ClotSleepOps ops;
    ops.ctx = st;
    ops.create_assertion = fake_sleep_create;
    ops.release_assertion = fake_sleep_release;
    return ops;
}

typedef struct {
    int count;
    char last[128];
} NotifyRecorder;

static void fake_notify(void *ctx, const char *notification) {
    NotifyRecorder *rec = (NotifyRecorder *)ctx;
    rec->count += 1;
    snprintf(rec->last, sizeof(rec->last), "%s",
             notification ? notification : "");
}

typedef struct {
    int allow;
    int calls;
} VerifyState;

static int fake_verify(void *ctx) {
    VerifyState *state = (VerifyState *)ctx;
    state->calls += 1;
    return state->allow;
}

// ---------------------------------------------------------------------------
// In-memory client -> helper transport
// ---------------------------------------------------------------------------

typedef struct {
    ClotHelperContext *helper;
    int connected;
    int connect_count;
    int disconnect_count;
    int send_count;
    int fail_next_send;
    int deliver_then_timeout_next;
    int fail_connect;
    int next_send_rc;
    int use_custom_reply;
    int capture_request;
    int helper_status_value;
    int register_count;
    int unregister_count;
    uint64_t now_ms;
} FakeTransport;

static int fake_transport_send(void *ctx, NSDictionary *request,
                               NSMutableDictionary *reply) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->send_count += 1;
    if (t->capture_request) {
        g_last_request = [request copy];
    }
    if (!t->connected) {
        return CLOT_PRO_ERR_TRANSPORT;
    }
    if (t->deliver_then_timeout_next) {
        t->deliver_then_timeout_next = 0;
        clot_helper_handle_request(t->helper, request, reply);
        return CLOT_PRO_ERR_TIMEOUT;
    }
    if (t->fail_next_send > 0) {
        t->fail_next_send -= 1;
        return CLOT_PRO_ERR_TRANSPORT;
    }
    if (t->next_send_rc != 0) {
        int rc = t->next_send_rc;
        t->next_send_rc = 0;
        return rc;
    }
    if (t->use_custom_reply && g_custom_reply) {
        [reply removeAllObjects];
        [reply addEntriesFromDictionary:g_custom_reply];
        return 0;
    }
    clot_helper_handle_request(t->helper, request, reply);
    return 0;
}

static int fake_transport_connect(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->connect_count += 1;
    if (t->fail_connect) {
        return CLOT_PRO_ERR_CONNECT;
    }
    t->connected = 1;
    return 0;
}

static void fake_transport_disconnect(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->disconnect_count += 1;
    t->connected = 0;
}

static int fake_transport_is_connected(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    return t->connected;
}

static int fake_transport_status(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    return t->helper_status_value;
}

static int fake_transport_register(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->register_count += 1;
    t->helper_status_value = 1;
    return 0;
}

static int fake_transport_unregister(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->unregister_count += 1;
    t->helper_status_value = 0;
    return 0;
}

static uint64_t fake_transport_now(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    return t->now_ms;
}

static ClotProTransportOps fake_transport_ops(FakeTransport *t) {
    ClotProTransportOps ops;
    memset(&ops, 0, sizeof(ops));
    ops.ctx = t;
    ops.send_request = fake_transport_send;
    ops.connect = fake_transport_connect;
    ops.disconnect = fake_transport_disconnect;
    ops.is_connected = fake_transport_is_connected;
    ops.helper_status = fake_transport_status;
    ops.helper_register = fake_transport_register;
    ops.helper_unregister = fake_transport_unregister;
    ops.now_ms = fake_transport_now;
    return ops;
}

// ---------------------------------------------------------------------------
// PowerUI runtime signature verification fixtures
// ---------------------------------------------------------------------------

@interface FakePowerUIRequiredClient : NSObject
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray *)availableChargeLimitsWithError:(NSError **)error;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error;
@end

@implementation FakePowerUIRequiredClient
- (instancetype)initWithClientName:(NSString *)name {
    (void)name;
    return [super init];
}
- (BOOL)isMCLSupported {
    return YES;
}
- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    (void)error;
    return @[];
}
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error {
    (void)error;
    return 1;
}
- (uint8_t)getMCLLimitWithError:(NSError **)error {
    (void)error;
    return 100;
}
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error {
    (void)limit;
    (void)error;
    return YES;
}
@end

@interface FakePowerUIBoolEnableNOClient : NSObject
- (BOOL)enableMCL;
@end

@implementation FakePowerUIBoolEnableNOClient
- (BOOL)enableMCL {
    return NO;
}
@end

@interface FakePowerUIBoolEnableYESClient : NSObject
- (BOOL)enableMCL;
@end

@implementation FakePowerUIBoolEnableYESClient
- (BOOL)enableMCL {
    return YES;
}
@end

@interface FakePowerUIVoidEnableClient : NSObject
- (void)enableMCL;
@end

@implementation FakePowerUIVoidEnableClient
- (void)enableMCL {
}
@end

@interface FakePowerUIErrorEnableNOClient : NSObject
- (BOOL)enableMCLWithError:(NSError **)error;
@end

@implementation FakePowerUIErrorEnableNOClient
- (BOOL)enableMCLWithError:(NSError **)error {
    if (error) {
        *error = [NSError errorWithDomain:@"ClotBridgeTest" code:1
                                  userInfo:nil];
    }
    return NO;
}
@end

@interface FakePowerUIErrorEnableYESClient : NSObject
- (BOOL)enableMCLWithError:(NSError **)error;
@end

@implementation FakePowerUIErrorEnableYESClient
- (BOOL)enableMCLWithError:(NSError **)error {
    (void)error;
    return YES;
}
@end

static int g_dynamic_class_counter = 0;

static Class make_powerui_variant(const char *tag) {
    g_dynamic_class_counter += 1;
    char name[128];
    snprintf(name, sizeof(name), "ClotBridgeTest_%s_%d", tag,
             g_dynamic_class_counter);
    return objc_allocateClassPair([FakePowerUIRequiredClient class], name, 0);
}

static void add_powerui_method(Class cls, const char *selector_name,
                               const char *types) {
    SEL sel = sel_registerName(selector_name);
    Method base_method =
        class_getInstanceMethod([FakePowerUIRequiredClient class], sel);
    IMP imp = NULL;
    if (base_method) {
        imp = method_getImplementation(base_method);
    } else {
        Method any = class_getInstanceMethod(
            [FakePowerUIRequiredClient class], @selector(isMCLSupported));
        imp = method_getImplementation(any);
    }
    class_addMethod(cls, sel, imp, types);
}

static void register_powerui_variant(Class cls) {
    if (cls) {
        objc_registerClassPair(cls);
    }
}

static void test_powerui_signatures(void) {
    CHECK_INT(clot_powerui_verify_class(Nil), 0);
    // Required selectors only, no enable selectors: valid (optional).
    CHECK_INT(clot_powerui_verify_class([FakePowerUIRequiredClient class]), 1);

    // Valid optional enable signatures.
    Class valid_void_enable = make_powerui_variant("valid_void_enable");
    add_powerui_method(valid_void_enable, "enableMCL", "v@:");
    register_powerui_variant(valid_void_enable);
    CHECK_INT(clot_powerui_verify_class(valid_void_enable), 1);

    Class valid_bool_enable = make_powerui_variant("valid_bool_enable");
    add_powerui_method(valid_bool_enable, "enableMCL", "B@:");
    register_powerui_variant(valid_bool_enable);
    CHECK_INT(clot_powerui_verify_class(valid_bool_enable), 1);

    Class valid_error_enable = make_powerui_variant("valid_error_enable");
    add_powerui_method(valid_error_enable, "enableMCLWithError:", "B@:^@");
    register_powerui_variant(valid_error_enable);
    CHECK_INT(clot_powerui_verify_class(valid_error_enable), 1);

    // Wrong return type: int instead of BOOL for isMCLSupported.
    Class wrong_supported = make_powerui_variant("wrong_supported");
    add_powerui_method(wrong_supported, "isMCLSupported", "i@:");
    register_powerui_variant(wrong_supported);
    CHECK_INT(clot_powerui_verify_class(wrong_supported), 0);

    // Wrong return type: BOOL instead of NSUInteger for isMCLCurrentlyEnabled.
    Class wrong_enabled = make_powerui_variant("wrong_enabled");
    add_powerui_method(wrong_enabled, "isMCLCurrentlyEnabled:", "B@:^@");
    register_powerui_variant(wrong_enabled);
    CHECK_INT(clot_powerui_verify_class(wrong_enabled), 0);

    // Wrong return type: int instead of uint8_t for getMCLLimitWithError.
    Class wrong_get_limit = make_powerui_variant("wrong_get_limit");
    add_powerui_method(wrong_get_limit, "getMCLLimitWithError:", "i@:^@");
    register_powerui_variant(wrong_get_limit);
    CHECK_INT(clot_powerui_verify_class(wrong_get_limit), 0);

    // Wrong argument type: NSError * instead of NSError ** for available limits.
    Class wrong_available_arg = make_powerui_variant("wrong_available_arg");
    add_powerui_method(wrong_available_arg,
                       "availableChargeLimitsWithError:", "@@:@");
    register_powerui_variant(wrong_available_arg);
    CHECK_INT(clot_powerui_verify_class(wrong_available_arg), 0);

    // Wrong argument type: int instead of uint8_t for setMCLLimit:error:.
    Class wrong_set_arg = make_powerui_variant("wrong_set_arg");
    add_powerui_method(wrong_set_arg, "setMCLLimit:error:", "B@:i^@");
    register_powerui_variant(wrong_set_arg);
    CHECK_INT(clot_powerui_verify_class(wrong_set_arg), 0);

    // Wrong return type for setMCLLimit:error:.
    Class wrong_set_ret = make_powerui_variant("wrong_set_ret");
    add_powerui_method(wrong_set_ret, "setMCLLimit:error:", "i@:C^@");
    register_powerui_variant(wrong_set_ret);
    CHECK_INT(clot_powerui_verify_class(wrong_set_ret), 0);

    // Invalid optional enableMCL return type: int.
    Class wrong_enable_ret = make_powerui_variant("wrong_enable_ret");
    add_powerui_method(wrong_enable_ret, "enableMCL", "i@:");
    register_powerui_variant(wrong_enable_ret);
    CHECK_INT(clot_powerui_verify_class(wrong_enable_ret), 0);

    // Invalid optional enableMCLWithError: argument type.
    Class wrong_enable_arg = make_powerui_variant("wrong_enable_arg");
    add_powerui_method(wrong_enable_arg, "enableMCLWithError:", "B@:@");
    register_powerui_variant(wrong_enable_arg);
    CHECK_INT(clot_powerui_verify_class(wrong_enable_arg), 0);
}

static void test_powerui_enable_invocation(void) {
    @autoreleasepool {
        CHECK_INT(CLOT_POWERUI_ERR_PARTIAL_MUTATION, -20);
        // H5: exact enableMCL invocation matching the verified ABI.
        FakePowerUIBoolEnableNOClient *no_client =
            [[FakePowerUIBoolEnableNOClient alloc] init];
        CHECK_INT(clot_powerui_enable_client(no_client),
                  CLOT_POWERUI_ERR_ENABLE);
        FakePowerUIBoolEnableYESClient *yes_client =
            [[FakePowerUIBoolEnableYESClient alloc] init];
        CHECK_INT(clot_powerui_enable_client(yes_client), CLOT_POWERUI_OK);
        FakePowerUIVoidEnableClient *void_client =
            [[FakePowerUIVoidEnableClient alloc] init];
        CHECK_INT(clot_powerui_enable_client(void_client), CLOT_POWERUI_OK);
        FakePowerUIErrorEnableNOClient *error_no =
            [[FakePowerUIErrorEnableNOClient alloc] init];
        CHECK_INT(clot_powerui_enable_client(error_no),
                  CLOT_POWERUI_ERR_ENABLE);
        FakePowerUIErrorEnableYESClient *error_yes =
            [[FakePowerUIErrorEnableYESClient alloc] init];
        CHECK_INT(clot_powerui_enable_client(error_yes), CLOT_POWERUI_OK);
        CHECK_INT(clot_powerui_enable_client(nil),
                  CLOT_POWERUI_ERR_UNSUPPORTED);

        // A runtime-verified class whose BOOL enableMCL returns NO.
        Class bool_no = make_powerui_variant("bool_no_enable");
        Method no_method = class_getInstanceMethod(
            [FakePowerUIBoolEnableNOClient class], @selector(enableMCL));
        class_addMethod(bool_no, @selector(enableMCL),
                        method_getImplementation(no_method), "B@:");
        register_powerui_variant(bool_no);
        CHECK_INT(clot_powerui_verify_class(bool_no), 1);
        id bool_no_client = [[bool_no alloc] init];
        CHECK_INT(clot_powerui_enable_client(bool_no_client),
                  CLOT_POWERUI_ERR_ENABLE);

        // enableMCLWithError: is preferred over enableMCL when both exist.
        Class both = make_powerui_variant("both_enable");
        Method err_method = class_getInstanceMethod(
            [FakePowerUIErrorEnableYESClient class],
            @selector(enableMCLWithError:));
        class_addMethod(both, @selector(enableMCLWithError:),
                        method_getImplementation(err_method), "B@:^@");
        class_addMethod(both, @selector(enableMCL),
                        method_getImplementation(no_method), "B@:");
        register_powerui_variant(both);
        CHECK_INT(clot_powerui_verify_class(both), 1);
        id both_client = [[both alloc] init];
        CHECK_INT(clot_powerui_enable_client(both_client), CLOT_POWERUI_OK);

        // Wrong enableMCL return type is refused without invocation.
        Class wrong_ret = make_powerui_variant("wrong_enable_invocation");
        add_powerui_method(wrong_ret, "enableMCL", "i@:");
        register_powerui_variant(wrong_ret);
        id wrong_client = [[wrong_ret alloc] init];
        CHECK_INT(clot_powerui_enable_client(wrong_client),
                  CLOT_POWERUI_ERR_UNSUPPORTED);
    }
}

// ---------------------------------------------------------------------------
// PowerUI tests
// ---------------------------------------------------------------------------

static void test_powerui(void) {
    FakePowerUI pui;
    memset(&pui, 0, sizeof(pui));
    pui.supported = 1;
    pui.enabled = 0;
    pui.limit = 100;
    fake_pui_offer_defaults(&pui);
    ClotPowerUIOps ops = fake_powerui_ops(&pui);
    clot_powerui_install_ops(&ops);

    // macOS < 26 is unsupported regardless of the framework.
    clot_powerui_set_macos_major_override(25);
    CHECK_INT(clot_powerui_macos_major(), 25);
    int32_t supported = -1;
    int32_t enabled = -1;
    int32_t limit = -1;
    CHECK_INT(clot_powerui_probe(&supported, &enabled, &limit),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    CHECK_INT(supported, 0);
    CHECK_INT(enabled, 0);
    CHECK_INT(limit, 0);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    CHECK_INT(pui.set_count, 0);
    CHECK_INT(pui.enable_count, 0);

    // macOS 26+ probes runtime support.
    clot_powerui_set_macos_major_override(26);
    CHECK_INT(clot_powerui_macos_major(), 26);
    CHECK_INT(clot_powerui_probe(&supported, &enabled, &limit),
              CLOT_POWERUI_OK);
    CHECK_INT(supported, 1);
    CHECK_INT(enabled, 0);
    CHECK_INT(limit, 100);

    // Only 0/1 are valid enabled states; >=2 fails closed.
    pui.enabled = 2;
    CHECK_INT(clot_powerui_probe(&supported, &enabled, &limit),
              CLOT_POWERUI_ERR_UNAVAILABLE);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNAVAILABLE);
    CHECK_INT(pui.set_count, 0);
    CHECK_INT(pui.enable_count, 0);
    pui.enabled = 0;

    // Charge 85 enables MCL, sets 85 and verifies limit + enabled with a
    // fresh client.
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.enable_count, 1);
    CHECK_INT(pui.set_count, 1);
    CHECK_INT(pui.last_set, 85);
    CHECK_INT(pui.fresh_count, 1);
    CHECK_INT(pui.fresh_enabled_count, 1);

    // Unoffered limits (e.g. 83 when only 80/85/90/95/100 are offered) are
    // refused before any write.
    int sets_before = pui.set_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 83, 60),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(pui.set_count, sets_before);

    // Hold with no target resolves current SoC; below 80 or unoffered is
    // refused before any write.
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_HOLD, 0, 75),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_HOLD, 0, 82),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(pui.set_count, sets_before);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_HOLD, 0, 85),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 85);

    // 80..100 is accepted; outside is refused before any write.
    sets_before = pui.set_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 79, 60),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 101, 60),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_DISCHARGE, 79, 90),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 0, 60),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(pui.set_count, sets_before);

    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 80, 60),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 80);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 100, 60),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 100);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_DISCHARGE, 90, 95),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 90);

    // Off maps to 100%.
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_OFF, 0, 50),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 100);

    // Readback limit mismatch after a write is uncertain, never a generic
    // pre-mutation refusal.
    pui.use_readback_override = 1;
    pui.readback_limit = 50;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.use_readback_override = 0;

    // Disabled-MCL fresh readback after a write is uncertain.
    pui.use_enabled_readback_override = 1;
    pui.readback_enabled = 0;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.use_enabled_readback_override = 0;

    // Fresh readback failures are uncertain.
    pui.fail_fresh_read = 1;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.fail_fresh_read = 0;
    pui.fail_fresh_enabled_read = 1;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.fail_fresh_enabled_read = 0;

    // Off accepts either limit == 100 or disabled on the fresh readback.
    pui.use_enabled_readback_override = 1;
    pui.readback_enabled = 0;
    pui.use_readback_override = 1;
    pui.readback_limit = 95;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_OFF, 0, 50),
              CLOT_POWERUI_OK);
    pui.use_enabled_readback_override = 0;
    pui.use_readback_override = 0;

    // Missing enable callback refuses before set_limit (never reports OK).
    pui.enabled = 0;
    ClotPowerUIOps no_enable_ops = fake_powerui_ops(&pui);
    no_enable_ops.enable = NULL;
    clot_powerui_install_ops(&no_enable_ops);
    sets_before = pui.set_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_ENABLE);
    CHECK_INT(pui.set_count, sets_before);

    // Enable error is reported before set_limit.
    pui.enable_rc = CLOT_POWERUI_ERR_ENABLE;
    ClotPowerUIOps enable_fail_ops = fake_powerui_ops(&pui);
    clot_powerui_install_ops(&enable_fail_ops);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_ENABLE);
    CHECK_INT(pui.set_count, sets_before);

    // C4: enable succeeds (disabled -> enabled) then set_limit fails:
    // partial mutation (-20), never a pre-mutation refusal like -7.
    pui.enabled = 0;
    pui.enable_rc = 0;
    pui.fail_set = 1;
    int enable_before = pui.enable_count;
    sets_before = pui.set_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_PARTIAL_MUTATION);
    CHECK_INT(pui.enable_count, enable_before + 1);
    CHECK_INT(pui.set_count, sets_before + 1);
    CHECK_INT(pui.enabled, 1);
    pui.fail_set = 0;
    // Already-enabled set_limit failure stays a pre-mutation SET_LIMIT only
    // when a fresh readback confirms the prior enabled/limit state unchanged.
    pui.enabled = 1;
    pui.limit = 85;
    pui.fail_set = 1;
    sets_before = pui.set_count;
    int fresh_before = pui.fresh_count;
    int fresh_enabled_before = pui.fresh_enabled_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_SET_LIMIT);
    CHECK_INT(pui.set_count, sets_before + 1);
    CHECK_INT(pui.fresh_count, fresh_before + 1);
    CHECK_INT(pui.fresh_enabled_count, fresh_enabled_before + 1);

    // Already-enabled setter failure with a failed fresh readback is
    // uncertain, never a confirmed pre-mutation refusal.
    pui.fail_fresh_read = 1;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.fail_fresh_read = 0;

    pui.fail_fresh_enabled_read = 1;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.fail_fresh_enabled_read = 0;

    // Already-enabled setter failure where fresh readback shows a changed
    // limit or disabled state is uncertain.
    pui.use_readback_override = 1;
    pui.readback_limit = 80;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.use_readback_override = 0;

    pui.use_enabled_readback_override = 1;
    pui.readback_enabled = 0;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    pui.use_enabled_readback_override = 0;

    // C4b: setter failure requires unconditional fresh readback. Missing
    // fresh callbacks are uncertain instead of falling back to cached
    // readers that could falsely confirm a pre-mutation refusal.
    pui.enabled = 1;
    pui.limit = 85;
    pui.fail_set = 1;
    ClotPowerUIOps no_fresh_limit_ops = fake_powerui_ops(&pui);
    no_fresh_limit_ops.get_limit_fresh = NULL;
    clot_powerui_install_ops(&no_fresh_limit_ops);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    ClotPowerUIOps no_fresh_enabled_ops = fake_powerui_ops(&pui);
    no_fresh_enabled_ops.is_enabled_fresh = NULL;
    clot_powerui_install_ops(&no_fresh_enabled_ops);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    clot_powerui_install_ops(&ops);

    // C4b: a successful set_limit also requires unconditional fresh
    // readback. Missing fresh callbacks are uncertain instead of falling
    // back to cached readers.
    CHECK_INT(CLOT_POWERUI_ERR_UNCERTAIN, -21);
    pui.enabled = 1;
    pui.limit = 85;
    pui.fail_set = 0;
    no_fresh_limit_ops = fake_powerui_ops(&pui);
    no_fresh_limit_ops.get_limit_fresh = NULL;
    clot_powerui_install_ops(&no_fresh_limit_ops);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    no_fresh_enabled_ops = fake_powerui_ops(&pui);
    no_fresh_enabled_ops.is_enabled_fresh = NULL;
    clot_powerui_install_ops(&no_fresh_enabled_ops);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 90, 60),
              CLOT_POWERUI_ERR_UNCERTAIN);
    clot_powerui_install_ops(&ops);

    pui.fail_set = 0;
    pui.enabled = 0;
    pui.limit = 100;
    sets_before = pui.set_count;

    // Missing enableMCL selector in production returns -1 (unsupported),
    // never 0; verify that a negative enable result propagates.
    pui.enable_rc = CLOT_POWERUI_ERR_UNSUPPORTED;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    CHECK_INT(pui.set_count, sets_before);
    pui.enable_rc = 0;
    pui.enabled = 1;
    clot_powerui_install_ops(&ops);

    // Unsupported runtime reports supported=0 and refuses apply.
    pui.supported = 0;
    supported = -1;
    CHECK_INT(clot_powerui_probe(&supported, &enabled, &limit),
              CLOT_POWERUI_OK);
    CHECK_INT(supported, 0);
    sets_before = pui.set_count;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    CHECK_INT(pui.set_count, sets_before);
    pui.supported = 1;

    // Invalid intent.
    CHECK_INT(clot_powerui_apply_intent(99, 85, 60),
              CLOT_POWERUI_ERR_INVALID_ARGUMENT);

    // With production ops restored but macOS < 26, no framework is loaded.
    clot_powerui_install_ops(NULL);
    clot_powerui_set_macos_major_override(25);
    CHECK_INT(clot_powerui_probe(&supported, &enabled, &limit),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_UNSUPPORTED);
    clot_powerui_set_macos_major_override(0);
}

// ---------------------------------------------------------------------------
// End-to-end client -> helper tests
// ---------------------------------------------------------------------------

static void test_client_end_to_end(void) {
    CHECK_INT(CLOT_PRO_ERR_UNCERTAIN, -21);
    CHECK_INT(CLOT_PRO_ERR_PARTIAL_MUTATION, -20);
    CHECK_INT(CLOT_PRO_ERR_RESTORE_FAILED, -22);
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "bfD0", 1, FAKE_TYPE_UI8, 100);
    fake_smc_add(&smc, "bfE0", 1, FAKE_TYPE_UI8, 50);
    fake_smc_add(&smc, "bfF0", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "ACLC", 1, FAKE_TYPE_UI8, 0x02);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;

    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));

    NotifyRecorder helper_notify;
    memset(&helper_notify, 0, sizeof(helper_notify));

    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;
    helper.post_notification = fake_notify;
    helper.post_notification_ctx = &helper_notify;

    FakeTransport transport;
    memset(&transport, 0, sizeof(transport));
    transport.helper = &helper;
    transport.now_ms = 1000;
    transport.helper_status_value = 0;
    ClotProTransportOps tops = fake_transport_ops(&transport);
    clot_pro_client_install_ops(&tops);

    NotifyRecorder client_notify;
    memset(&client_notify, 0, sizeof(client_notify));
    clot_pro_client_set_notification_handler(fake_notify, &client_notify);

    FakePowerUI pui;
    memset(&pui, 0, sizeof(pui));
    pui.supported = 1;
    pui.enabled = 0;
    pui.limit = 100;
    fake_pui_offer_defaults(&pui);
    ClotPowerUIOps pops = fake_powerui_ops(&pui);
    clot_powerui_install_ops(&pops);
    clot_powerui_set_macos_major_override(26);

    // SMAppService status / register / unregister (user-triggered only).
    CHECK_INT(clot_pro_helper_status(),
              CLOT_PRO_HELPER_STATUS_NOT_REGISTERED);
    CHECK_INT(clot_pro_helper_register(), 0);
    CHECK_INT(transport.register_count, 1);
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_ENABLED);
    CHECK_INT(clot_pro_helper_unregister(), 0);
    CHECK_INT(transport.unregister_count, 1);
    CHECK_INT(clot_pro_helper_status(),
              CLOT_PRO_HELPER_STATUS_NOT_REGISTERED);

    // Capability probe triggers connect + version handshake.
    CHECK_INT(clot_pro_client_is_connected(), 0);
    CHECK_INT(clot_pro_client_generation(), 0);
    int32_t major = -1;
    int32_t pui_cap = -1;
    int32_t gg_cap = -1;
    int32_t th_cap = -1;
    int32_t prefs_cap = -1;
    int32_t led_cap = -1;
    int32_t connected = -1;
    CHECK_INT(clot_pro_probe_caps(&major, &pui_cap, &gg_cap, &th_cap,
                                  &prefs_cap, &led_cap, &connected),
              CLOT_PRO_OK);
    CHECK_INT(major, 26);
    CHECK_INT(pui_cap, 1);
    CHECK_INT(gg_cap, 1);
    CHECK_INT(th_cap, 1);
    CHECK_INT(prefs_cap, 1);
    CHECK_INT(led_cap, 1);
    CHECK_INT(connected, 1);
    CHECK_INT(transport.connect_count, 1);
    CHECK_INT(transport.send_count, 1);
    CHECK_INT(verify.calls, 1);
    CHECK_INT(clot_pro_client_is_connected(), 1);
    CHECK_INT(clot_pro_client_generation(), 1);
    // Native transport invalidation is visible immediately without waiting
    // for the cached client flag to turn false.
    transport.connected = 0;
    CHECK_INT(clot_pro_client_is_connected(), 0);
    transport.connected = 1;
    CHECK_INT(clot_pro_client_is_connected(), 1);
    // Probing again while connected keeps the same generation.
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(clot_pro_client_generation(), 1);
    CHECK_INT(transport.send_count, 1);

    // PowerUI backend runs locally without touching the helper.
    int helper_sends_before = transport.send_count;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_POWERUI, CLOT_INTENT_CHARGE,
                                     85, 60, 0),
              CLOT_PRO_OK);
    CHECK_INT(pui.last_set, 85);
    CHECK_INT(transport.send_count, helper_sends_before);

    // GoldenGate dispatch.
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 85, 70, 75),
              CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 85);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 75);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 0);

    // Tahoe on macOS 26 allows hold; on macOS 27 only discharge.
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_HOLD, 80, 80, 0),
              CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 1);
    helper.macos_major = 27;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_CHARGE, 80, 80, 0),
              CLOT_HELPER_ERR_UNSUPPORTED);
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_DISCHARGE, 70, 90, 0),
              CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);

    // Preferences success posts the app-side Darwin notification exactly once.
    CHECK_INT(client_notify.count, 0);
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_PREFERENCES,
                                     CLOT_INTENT_HOLD, 78, 78, 0),
              CLOT_PRO_OK);
    CHECK_INT(fake_prefs_int(&prefs, "mclLimitValue"), 78);
    CHECK_INT(client_notify.count, 1);
    CHECK(strcmp(client_notify.last,
                 "com.apple.smartcharging.defaultschanged") == 0);

    // Preferences failure (readback mismatch) is uncertain (-21), posts no
    // notification, and never falls back to another backend.
    prefs.stale_reads = 100;
    int sends_before_prefs_fail = transport.send_count;
    int smc_limit_before = fake_smc_byte(&smc, "bfD0");
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_PREFERENCES,
                                     CLOT_INTENT_CHARGE, 85, 80, 0),
              CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT(CLOT_PRO_ERR_UNCERTAIN, CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT(client_notify.count, 1);
    CHECK_INT(transport.send_count, sends_before_prefs_fail + 1);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), smc_limit_before);
    prefs.stale_reads = 0;

    // MagSafe LED dispatch.
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_GREEN), CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x03);

    // Sleep policy hold and release: Keep Awake holds idle sleep only.
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_OK);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 0);
    CHECK_INT(clot_sleep_idle_held(&helper.sleep), 1);
    CHECK_INT(clot_pro_set_sleep_policy(1, 0), CLOT_PRO_OK);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 0);
    CHECK_INT(clot_sleep_idle_held(&helper.sleep), 0);

    // Reset restores SMC, releases sleep and posts the helper notification.
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_OK);
    CHECK_INT(clot_pro_helper_reset(), CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 50);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x02);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 0);
    CHECK_INT(clot_sleep_idle_held(&helper.sleep), 0);
    CHECK_INT(helper_notify.count, 1);
    CHECK(strcmp(helper_notify.last, "local.clot.pro.helper.reset") == 0);
    // Preferences are not restored by helper reset (RE 6.7): the failed
    // readback attempt above still wrote 85, and reset leaves it untouched.
    CHECK_INT(fake_prefs_int(&prefs, "mclLimitValue"), 85);

    // Disconnect / 5-second reconnect backoff / reconnect.
    int connects_before = transport.connect_count;
    int sends_before = transport.send_count;
    transport.fail_next_send = 1;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(transport.connected, 0);
    CHECK_INT(transport.disconnect_count, 1);
    CHECK_INT(transport.connect_count, connects_before);

    // Within 5 seconds the client stays in backoff without reconnecting.
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER),
              CLOT_PRO_ERR_RECONNECT_BACKOFF);
    CHECK_INT(transport.connect_count, connects_before);
    CHECK_INT(transport.send_count, sends_before + 1);
    transport.now_ms = 1000 + 4999;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER),
              CLOT_PRO_ERR_RECONNECT_BACKOFF);
    CHECK_INT(transport.connect_count, connects_before);

    // After 5 seconds the client reconnects, re-handshakes and applies.
    CHECK_INT(clot_pro_client_is_connected(), 0);
    CHECK_INT(clot_pro_client_generation(), 1);
    transport.now_ms = 1000 + 5000;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER), CLOT_PRO_OK);
    CHECK_INT(transport.connect_count, connects_before + 1);
    CHECK_INT(transport.connected, 1);
    CHECK_INT(clot_pro_client_is_connected(), 1);
    CHECK_INT(clot_pro_client_generation(), 2);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x04);
    // Reconnect performed handshake + set_magsafe_led.
    CHECK_INT(transport.send_count, sends_before + 3);

    // Capability probe after reconnect still reports the helper connected.
    CHECK_INT(clot_pro_probe_caps(&major, &pui_cap, &gg_cap, &th_cap,
                                  &prefs_cap, &led_cap, &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 1);
    CHECK_INT(gg_cap, 1);

    // Invalid backend / LED arguments.
    CHECK_INT(clot_pro_apply_backend(99, CLOT_INTENT_CHARGE, 85, 60, 0),
              CLOT_PRO_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_pro_set_magsafe_led(99), CLOT_PRO_ERR_INVALID_ARGUMENT);

    clot_pro_client_set_notification_handler(NULL, NULL);
    clot_pro_client_install_ops(NULL);
    clot_powerui_install_ops(NULL);
    clot_powerui_set_macos_major_override(0);
}

static void expect_handshake_rejected(FakeTransport *transport,
                                     NSDictionary *reply) {
    g_custom_reply = [reply mutableCopy];
    transport->use_custom_reply = 1;
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_ERR_HANDSHAKE);
    int32_t connected = -1;
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 0);
    transport->use_custom_reply = 0;
    g_custom_reply = nil;
}

static void test_client_robustness(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "bfD0", 1, FAKE_TYPE_UI8, 100);
    fake_smc_add(&smc, "bfE0", 1, FAKE_TYPE_UI8, 50);
    fake_smc_add(&smc, "bfF0", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "ACLC", 1, FAKE_TYPE_UI8, 0x02);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;

    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));

    NotifyRecorder helper_notify;
    memset(&helper_notify, 0, sizeof(helper_notify));

    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;
    helper.post_notification = fake_notify;
    helper.post_notification_ctx = &helper_notify;

    FakeTransport transport;
    memset(&transport, 0, sizeof(transport));
    transport.helper = &helper;
    transport.now_ms = 1000;
    transport.helper_status_value = 0;
    ClotProTransportOps tops = fake_transport_ops(&transport);
    clot_pro_client_install_ops(&tops);

    NotifyRecorder client_notify;
    memset(&client_notify, 0, sizeof(client_notify));
    clot_pro_client_set_notification_handler(fake_notify, &client_notify);

    FakePowerUI pui;
    memset(&pui, 0, sizeof(pui));
    pui.supported = 1;
    pui.enabled = 1;
    pui.limit = 100;
    fake_pui_offer_defaults(&pui);
    ClotPowerUIOps pops = fake_powerui_ops(&pui);
    clot_powerui_install_ops(&pops);
    clot_powerui_set_macos_major_override(26);

    // M9: helper registration status is exact SMAppService status and is
    // independent from live XPC connection health.
    transport.helper_status_value = 0;
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_NOT_REGISTERED);
    transport.helper_status_value = 1;
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_ENABLED);
    transport.helper_status_value = 2;
    CHECK_INT(clot_pro_helper_status(),
              CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL);
    transport.helper_status_value = 3;
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_NOT_FOUND);
    transport.helper_status_value = 9;
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_UNSUPPORTED);

    // Status "not registered" does not hide a live helper handshake.
    transport.helper_status_value = 0;
    int32_t major = -1;
    int32_t pui_cap = -1;
    int32_t gg_cap = -1;
    int32_t th_cap = -1;
    int32_t prefs_cap = -1;
    int32_t led_cap = -1;
    int32_t connected = -1;
    CHECK_INT(clot_pro_probe_caps(&major, &pui_cap, &gg_cap, &th_cap,
                                  &prefs_cap, &led_cap, &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 1);
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_NOT_REGISTERED);

    // Status "enabled" does not imply live connectivity. The probe triggers
    // a reconnect attempt once the 5-second backoff expires.
    transport.helper_status_value = 1;
    transport.connected = 0;
    transport.fail_connect = 1;
    clot_pro_client_install_ops(&tops);
    int connects_before = transport.connect_count;
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 0);
    CHECK_INT(clot_pro_helper_status(), CLOT_PRO_HELPER_STATUS_ENABLED);
    CHECK_INT(transport.connect_count, connects_before + 1);
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 0);
    CHECK_INT(transport.connect_count, connects_before + 1);
    transport.now_ms = 1000 + 5000;
    transport.fail_connect = 0;
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 1);
    CHECK_INT(transport.connect_count, connects_before + 2);
    transport.helper_status_value = 0;

    // H3: strict protocol version 2 and exact integer/capability decoding.
    CHECK_INT(CLOT_PRO_HELPER_VERSION, 2);
    // Version 1 is rejected.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @1, @"goldengate" : @1,
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});
    // Missing version is rejected.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"goldengate" : @1, @"tahoe" : @1,
          @"preferences" : @1, @"magsafe_led" : @1});
    // 64-bit value whose low 32 bits equal 2 must not truncate to 2.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @(0x100000002LL),
          @"goldengate" : @1, @"tahoe" : @1, @"preferences" : @1,
          @"magsafe_led" : @1});
    // Float version is rejected even when numerically equal to 2.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2.0, @"goldengate" : @1,
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});
    // Missing capability flag.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2, @"goldengate" : @1,
          @"tahoe" : @1, @"preferences" : @1});
    // Capability flag outside {0,1}.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2, @"goldengate" : @2,
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});
    // Float capability flag.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2, @"goldengate" : @1,
          @"tahoe" : @(1.5), @"preferences" : @1, @"magsafe_led" : @1});
    // String capability flag.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2, @"goldengate" : @"1",
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});
    // 64-bit capability value whose low 32 bits equal 1 must not truncate.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @0, @"version" : @2,
          @"goldengate" : @(0x100000001LL), @"tahoe" : @1,
          @"preferences" : @1, @"magsafe_led" : @1});
    // Malformed and out-of-range error fields are rejected.
    expect_handshake_rejected(
        &transport,
        @{@"error" : @(0.5), @"version" : @2, @"goldengate" : @1,
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});
    expect_handshake_rejected(
        &transport,
        @{@"error" : @(0x100000000LL), @"version" : @2,
          @"goldengate" : @1, @"tahoe" : @1, @"preferences" : @1,
          @"magsafe_led" : @1});
    expect_handshake_rejected(
        &transport,
        @{@"error" : @1, @"version" : @2, @"goldengate" : @1,
          @"tahoe" : @1, @"preferences" : @1, @"magsafe_led" : @1});

    // Version 2 handshake with exact integer fields is accepted.
    g_custom_reply = [@{@"error" : @0, @"version" : @2,
                        @"goldengate" : @1, @"tahoe" : @1,
                        @"preferences" : @1, @"magsafe_led" : @1}
        mutableCopy];
    transport.use_custom_reply = 1;
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    CHECK_INT(clot_pro_client_is_connected(), 1);
    transport.use_custom_reply = 0;
    g_custom_reply = nil;

    // Reconnect with the real in-process helper.
    transport.use_custom_reply = 0;
    g_custom_reply = nil;
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    CHECK_INT(transport.connected, 1);

    // H12 / M7: sleep policy sends prevent_system = 0 for Keep Awake idle
    // sleep only.
    transport.capture_request = 1;
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_OK);
    transport.capture_request = 0;
    CHECK(g_last_request != nil);
    CHECK([g_last_request[@"op"] isEqualToString:@"set_sleep_policy"]);
    CHECK(g_last_request[@"prevent_system"] != nil);
    CHECK_INT([g_last_request[@"allow_sleep"] intValue], 0);
    CHECK_INT([g_last_request[@"prevent_idle"] intValue], 1);
    CHECK_INT([g_last_request[@"prevent_system"] intValue], 0);
    CHECK_INT(clot_sleep_idle_held(&helper.sleep), 1);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 0);
    CHECK_INT(clot_pro_set_sleep_policy(1, 0), CLOT_PRO_OK);
    CHECK_INT(clot_sleep_idle_held(&helper.sleep), 0);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 0);

    // H12: release_discharge op and reconnect are exposed on the C ABI.
    g_custom_reply = [@{@"error" : @0} mutableCopy];
    transport.use_custom_reply = 1;
    transport.capture_request = 1;
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_OK);
    transport.capture_request = 0;
    CHECK(g_last_request != nil);
    CHECK([g_last_request[@"op"] isEqualToString:@CLOT_XPC_OP_RELEASE_DISCHARGE]);

    // C4: preserve exact helper partial/uncertain/restore/busy error codes.
    NSArray *helper_errors = @[
        @(CLOT_HELPER_ERR_PARTIAL_MUTATION), @(CLOT_HELPER_ERR_UNCERTAIN),
        @(CLOT_HELPER_ERR_RESTORE_FAILED), @(CLOT_HELPER_ERR_BUSY)
    ];
    for (NSNumber *code in helper_errors) {
        g_custom_reply = [@{@"error" : code} mutableCopy];
        CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO), [code intValue]);
        CHECK_INT(clot_pro_release_discharge(), [code intValue]);
        CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                         CLOT_INTENT_CHARGE, 85, 70, 75),
                  [code intValue]);
    }
    transport.use_custom_reply = 0;
    g_custom_reply = nil;

    // C4: a timeout on a mutating op is uncertain (-21), never generic
    // transport failure.
    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(transport.connected, 0);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 85, 70, 75),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_helper_reset(), CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    // C4: malformed/missing/out-of-range error fields on mutating ops are
    // post-submission uncertainty (-21), never success or fallback.
    transport.use_custom_reply = 1;
    g_custom_reply = [@{} mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @"0"} mutableCopy];
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @(1.5)} mutableCopy];
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 85, 70, 75),
              CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @(0x100000001LL)} mutableCopy];
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @1} mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);

    // C4a: unknown helper error codes and contradictory mutated metadata
    // must never surface as pre-mutation refusals.
    g_custom_reply = [@{@"error" : @(-999)} mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @(CLOT_HELPER_ERR_SMC),
                        @"mutated" : @1}
        mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_PREFERENCES,
                                     CLOT_INTENT_CHARGE, 85, 70, 0),
              CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @0, @"mutated" : @"yes"}
        mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    g_custom_reply = [@{@"error" : @0, @"mutated" : @2} mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    // Contradictory partial/restore replies remain their exact codes only
    // when consistent with mutated=1.
    g_custom_reply = [@{@"error" : @(CLOT_HELPER_ERR_PARTIAL_MUTATION),
                        @"mutated" : @1}
        mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_PARTIAL_MUTATION);
    g_custom_reply = [@{@"error" : @(CLOT_HELPER_ERR_RESTORE_FAILED),
                        @"mutated" : @1}
        mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_RESTORE_FAILED);
    // A defined pre-mutation refusal with mutated=0 is preserved.
    g_custom_reply = [@{@"error" : @(CLOT_HELPER_ERR_INVALID_ARGUMENT),
                        @"mutated" : @0}
        mutableCopy];
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    transport.use_custom_reply = 0;
    g_custom_reply = nil;

    // H12: reconnect explicitly tears down, clears backoff and handshakes.
    transport.next_send_rc = CLOT_PRO_ERR_TIMEOUT;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AUTO),
              CLOT_PRO_ERR_UNCERTAIN);
    connects_before = transport.connect_count;
    int disconnects_before = transport.disconnect_count;
    int sends_before = transport.send_count;
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    CHECK_INT(transport.connect_count, connects_before + 1);
    CHECK_INT(transport.disconnect_count, disconnects_before + 1);
    CHECK_INT(transport.send_count, sends_before + 1);
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, NULL, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(connected, 1);

    // H12: a stale connection generation cannot invalidate a fresh one.
    CHECK_INT(clot_pro_xpc_generation_matches(1, 1), 1);
    CHECK_INT(clot_pro_xpc_generation_matches(1, 2), 0);
    CHECK_INT(clot_pro_xpc_generation_matches(7, 6), 0);

    clot_pro_client_set_notification_handler(NULL, NULL);
    clot_pro_client_install_ops(NULL);
    clot_powerui_install_ops(NULL);
    clot_powerui_set_macos_major_override(0);
    g_custom_reply = nil;
    g_last_request = nil;
}

static void test_helper_replacement_release_discharge(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "bfD0", 1, FAKE_TYPE_UI8, 100);
    fake_smc_add(&smc, "bfE0", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "bfF0", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_UI8, 0);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    NotifyRecorder helper_notify;
    memset(&helper_notify, 0, sizeof(helper_notify));
    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext helper1;
    clot_helper_context_init_with_ops(&helper1, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    helper1.verify_peer = fake_verify;
    helper1.verify_peer_ctx = &verify;
    helper1.post_notification = fake_notify;
    helper1.post_notification_ctx = &helper_notify;

    FakeTransport transport;
    memset(&transport, 0, sizeof(transport));
    transport.helper = &helper1;
    transport.now_ms = 1000;
    transport.helper_status_value = 0;
    ClotProTransportOps tops = fake_transport_ops(&transport);
    clot_pro_client_install_ops(&tops);

    NotifyRecorder client_notify;
    memset(&client_notify, 0, sizeof(client_notify));
    clot_pro_client_set_notification_handler(fake_notify, &client_notify);

    // Helper #1 connects and captures/writes CH0I=1, CHIE=1, then the
    // transport times out before the reply reaches the client.
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    uint64_t gen1 = clot_pro_client_generation();
    CHECK_INT(gen1, 1);
    CHECK_INT(clot_pro_client_is_connected(), 1);

    transport.deliver_then_timeout_next = 1;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_DISCHARGE, 30, 80, 0),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(CLOT_PRO_ERR_UNCERTAIN, -21);
    CHECK_INT(clot_pro_client_is_connected(), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(helper1.smc.reset_count, 2);

    // Helper #1's disconnect reset fails; hardware discharge stays latched.
    smc.fail_writes = 1;
    CHECK_INT(clot_helper_reset(&helper1),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    smc.fail_writes = 0;

    // Replacement Helper #2 with an empty reset table sees active hardware.
    ClotHelperContext helper2;
    clot_helper_context_init_with_ops(&helper2, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    helper2.verify_peer = fake_verify;
    helper2.verify_peer_ctx = &verify;
    helper2.post_notification = fake_notify;
    helper2.post_notification_ctx = &helper_notify;
    CHECK_INT(helper2.smc.reset_count, 0);
    transport.helper = &helper2;

    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    uint64_t gen2 = clot_pro_client_generation();
    CHECK(gen2 > gen1);
    CHECK_INT(clot_pro_client_is_connected(), 1);

    int writes_before = smc.write_log_count;
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_ERR_RESTORE_FAILED);
    CHECK_INT(CLOT_PRO_ERR_RESTORE_FAILED, -22);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(helper2.discharge_restore_failed, 1);
    CHECK_INT(helper2.restore_failed, 0);

    // Conflicting CHARGE and re-applied DISCHARGE writes on Helper #2 are
    // rejected with -22 and issue zero SMC writes, proving Helper #2 cannot
    // recapture the active state.
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 80, 50, 0),
              CLOT_PRO_ERR_RESTORE_FAILED);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 0);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 0);
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_DISCHARGE, 30, 80, 0),
              CLOT_PRO_ERR_RESTORE_FAILED);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(helper2.smc.reset_count, 0);

    // Hardware discharge cleared externally: the SAME Helper #2 (no
    // reconnect/replacement) confirms release read-only with zero writes.
    FakeSmcKey *ch0i = fake_smc_find(&smc, fake_key("CH0I"));
    FakeSmcKey *chie = fake_smc_find(&smc, fake_key("CHIE"));
    CHECK(ch0i != NULL);
    CHECK(chie != NULL);
    if (ch0i) {
        ch0i->bytes[0] = 0;
    }
    if (chie) {
        chie->bytes[0] = 0;
    }

    int writes_before_release2 = smc.write_log_count;
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_OK);
    CHECK_INT(smc.write_log_count, writes_before_release2);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT(helper2.discharge_restore_failed, 0);
    CHECK_INT(helper2.restore_failed, 0);
    CHECK_INT(clot_pro_client_generation(), gen2);
    CHECK_INT(clot_pro_client_is_connected(), 1);

    // The SAME Helper #2 immediately accepts a subsequent normal write.
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 80, 50, 0),
              CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 80);
    CHECK(smc.write_log_count > writes_before_release2);

    clot_pro_client_set_notification_handler(NULL, NULL);
    clot_pro_client_install_ops(NULL);
    clot_powerui_set_macos_major_override(0);
}

static void test_m4_chie_only_tahoe_flow(void) {
    // M4 (Mac16,12) on macOS 27 exposes only CHIE (hex_, 1 byte); CH0I,
    // CH0B, CH0C and CHTE are absent (0x84).
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_HEX, 0x00);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    NotifyRecorder helper_notify;
    memset(&helper_notify, 0, sizeof(helper_notify));
    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;
    helper.post_notification = fake_notify;
    helper.post_notification_ctx = &helper_notify;

    FakeTransport transport;
    memset(&transport, 0, sizeof(transport));
    transport.helper = &helper;
    transport.now_ms = 1000;
    transport.helper_status_value = 0;
    ClotProTransportOps tops = fake_transport_ops(&transport);
    clot_pro_client_install_ops(&tops);

    NotifyRecorder client_notify;
    memset(&client_notify, 0, sizeof(client_notify));
    clot_pro_client_set_notification_handler(fake_notify, &client_notify);
    clot_powerui_set_macos_major_override(27);

    // Connect + handshake advertises Tahoe support via CHIE alone.
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);
    CHECK_INT(verify.calls, 1);
    CHECK_INT(clot_pro_client_is_connected(), 1);
    int32_t th_cap = -1;
    int32_t connected = -1;
    CHECK_INT(clot_pro_probe_caps(NULL, NULL, NULL, &th_cap, NULL, NULL,
                                  &connected),
              CLOT_PRO_OK);
    CHECK_INT(th_cap, 1);
    CHECK_INT(connected, 1);

    // Non-discharge intents remain rejected on macOS 27 with zero writes.
    int writes_before = smc.write_log_count;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_CHARGE, 80, 80, 0),
              CLOT_HELPER_ERR_UNSUPPORTED);
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_HOLD, 80, 80, 0),
              CLOT_HELPER_ERR_UNSUPPORTED);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(helper.smc.reset_count, 0);

    // Tahoe discharge writes only the present CHIE key and captures it.
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_TAHOE_SMC,
                                     CLOT_INTENT_DISCHARGE, 30, 85, 0),
              CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), -1);
    CHECK_INT(helper.smc.reset_count, 1);
    CHECK_INT(smc.write_log_count, writes_before + 1);
    CHECK(smc.write_log[smc.write_log_count - 1] == fake_key("CHIE"));

    // Release restores the captured CHIE value and verifies readback.
    CHECK_INT(clot_pro_release_discharge(), CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT(helper.smc.reset_count, 0);

    clot_pro_client_set_notification_handler(NULL, NULL);
    clot_pro_client_install_ops(NULL);
    clot_powerui_set_macos_major_override(0);
}

static void check_bridge_tahoe_fails_zero_writes(FakeSmcState *smc,
                                                 int macos_major,
                                                 int intent, int target,
                                                 int current_soc) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;
    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), macos_major);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    CHECK_INT(clot_helper_handle_request(&helper, @{@"op": @"handshake"},
                                          reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"tahoe"] intValue], 0);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &helper,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(intent),
                    @"target": @(target),
                    @"current_soc": @(current_soc)},
                  reply),
              CLOT_HELPER_ERR_SMC);
    CHECK_INT([reply[@"mutated"] intValue], 0);
    CHECK_INT(smc->write_log_count, 0);
    CHECK_INT(helper.smc.reset_count, 0);
}

static void test_tahoe_invalid_metadata_zero_writes(void) {
    // macOS 27: valid CH0I + invalid 4-byte CHIE.
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 4, FAKE_TYPE_UI32, 0);
    check_bridge_tahoe_fails_zero_writes(&smc, 27, CLOT_INTENT_DISCHARGE,
                                         70, 90);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);

    // macOS 27: invalid 4-byte CH0I + valid CHIE.
    FakeSmcState smc2;
    memset(&smc2, 0, sizeof(smc2));
    fake_smc_add(&smc2, "CH0I", 4, FAKE_TYPE_UI32, 0);
    fake_smc_add(&smc2, "CHIE", 1, FAKE_TYPE_UI8, 0);
    check_bridge_tahoe_fails_zero_writes(&smc2, 27, CLOT_INTENT_DISCHARGE,
                                         70, 90);
    CHECK_INT(fake_smc_byte(&smc2, "CHIE"), 0);

    // macOS 26: valid charge keys + CH0I, invalid 4-byte CHIE.
    FakeSmcState smc26;
    memset(&smc26, 0, sizeof(smc26));
    fake_smc_add(&smc26, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc26, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc26, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc26, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc26, "CHIE", 4, FAKE_TYPE_UI32, 0);
    check_bridge_tahoe_fails_zero_writes(&smc26, 26, CLOT_INTENT_HOLD, 80,
                                         80);
    CHECK_INT(fake_smc_byte(&smc26, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&smc26, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&smc26, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&smc26, "CH0I"), 0);

    // Contradictory READ_BYTES 0x84 after valid READ_KEY_INFO on CHIE.
    FakeSmcState rb;
    memset(&rb, 0, sizeof(rb));
    fake_smc_add(&rb, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&rb, "CHIE", 1, FAKE_TYPE_HEX, 0);
    rb.read_bytes_not_found_key_set = 1;
    rb.read_bytes_not_found_key = fake_key("CHIE");
    check_bridge_tahoe_fails_zero_writes(&rb, 27, CLOT_INTENT_DISCHARGE, 70,
                                         90);
    CHECK_INT(fake_smc_byte(&rb, "CH0I"), 0);

    // Transport error on CH0I or CHIE.
    const char *transport_keys[2] = {"CH0I", "CHIE"};
    int ti = 0;
    while (ti < 2) {
        FakeSmcState tr;
        memset(&tr, 0, sizeof(tr));
        fake_smc_add(&tr, "CH0I", 1, FAKE_TYPE_UI8, 0);
        fake_smc_add(&tr, "CHIE", 1, FAKE_TYPE_UI8, 0);
        tr.transport_fail_key_set = 1;
        tr.transport_fail_key = fake_key(transport_keys[ti]);
        check_bridge_tahoe_fails_zero_writes(
            &tr, 27, CLOT_INTENT_DISCHARGE, 70, 90);
        ti += 1;
    }

    // Valid CH0I+CHIE Macs still succeed cleanly through the helper.
    FakeSmcState ok;
    memset(&ok, 0, sizeof(ok));
    fake_smc_add(&ok, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&ok, "CHIE", 1, FAKE_TYPE_HEX, 0);
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;
    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(&ok),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    CHECK_INT(clot_helper_handle_request(&helper, @{@"op": @"handshake"},
                                          reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"tahoe"] intValue], 1);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &helper,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_DISCHARGE),
                    @"target": @30,
                    @"current_soc": @85},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&ok, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&ok, "CHIE"), 1);
    CHECK_INT(ok.write_log_count, 2);
    CHECK_INT(helper.smc.reset_count, 2);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &helper, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&ok, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&ok, "CHIE"), 0);
    CHECK_INT(helper.smc.reset_count, 0);
}

static void test_client_xpc_conversion(void) {
    // Direct conversion: unsupported XPC value types become [NSNull null],
    // never an absent key.
    xpc_object_t raw = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_int64(raw, "error", CLOT_HELPER_ERR_SMC);
    xpc_object_t mutated_array = xpc_array_create(NULL, 0);
    xpc_dictionary_set_value(raw, "mutated", mutated_array);
    NSMutableDictionary *converted = [NSMutableDictionary dictionary];
    clot_pro_xpc_into_dict(raw, converted);
    CHECK(converted[@"mutated"] != nil);
    CHECK([converted[@"mutated"] isKindOfClass:[NSNull class]]);
    CHECK_INT([converted[@"error"] intValue], CLOT_HELPER_ERR_SMC);

    // NULL and non-dictionary messages are ignored cleanly.
    clot_pro_xpc_into_dict(NULL, converted);
    xpc_object_t not_dict = xpc_array_create(NULL, 0);
    clot_pro_xpc_into_dict(not_dict, converted);

    // Invalid UTF-8 string values become [NSNull null].
    xpc_object_t bad_str = xpc_dictionary_create(NULL, NULL, 0);
    const char bad_utf8[] = {(char)0xFF, (char)0xFE, 0};
    xpc_dictionary_set_string(bad_str, "error", bad_utf8);
    NSMutableDictionary *bad_str_dict = [NSMutableDictionary dictionary];
    clot_pro_xpc_into_dict(bad_str, bad_str_dict);
    CHECK([bad_str_dict[@"error"] isKindOfClass:[NSNull class]]);

    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add(&smc, "bfD0", 1, FAKE_TYPE_UI8, 100);
    fake_smc_add(&smc, "bfE0", 1, FAKE_TYPE_UI8, 50);
    fake_smc_add(&smc, "bfF0", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "ACLC", 1, FAKE_TYPE_UI8, 0x02);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));

    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;
    ClotHelperContext helper;
    clot_helper_context_init_with_ops(&helper, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    helper.verify_peer = fake_verify;
    helper.verify_peer_ctx = &verify;

    FakeTransport transport;
    memset(&transport, 0, sizeof(transport));
    transport.helper = &helper;
    transport.now_ms = 1000;
    transport.helper_status_value = 0;
    ClotProTransportOps tops = fake_transport_ops(&transport);
    clot_pro_client_install_ops(&tops);
    NotifyRecorder client_notify;
    memset(&client_notify, 0, sizeof(client_notify));
    clot_pro_client_set_notification_handler(fake_notify, &client_notify);
    CHECK_INT(clot_pro_client_reconnect(), CLOT_PRO_OK);

    // error=-7 with array-valued mutated: conversion preserves mutated as
    // [NSNull null], so the mutating reply is uncertain (-21) rather than an
    // ordinary refusal that permits fallback.
    xpc_object_t reply_xpc = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_int64(reply_xpc, "error", CLOT_HELPER_ERR_SMC);
    xpc_object_t mutated_array_value = xpc_array_create(NULL, 0);
    xpc_dictionary_set_value(reply_xpc, "mutated", mutated_array_value);
    NSMutableDictionary *reply_dict = [NSMutableDictionary dictionary];
    clot_pro_xpc_into_dict(reply_xpc, reply_dict);
    g_custom_reply = reply_dict;
    transport.use_custom_reply = 1;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_GOLDENGATE_SMC,
                                     CLOT_INTENT_CHARGE, 85, 70, 75),
              CLOT_PRO_ERR_UNCERTAIN);
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_GREEN),
              CLOT_PRO_ERR_UNCERTAIN);

    // Data-valued version field on handshake is rejected.
    xpc_object_t bad_version_xpc = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_int64(bad_version_xpc, "error", 0);
    xpc_dictionary_set_data(bad_version_xpc, "version", "2", 1);
    xpc_dictionary_set_int64(bad_version_xpc, "goldengate", 1);
    xpc_dictionary_set_int64(bad_version_xpc, "tahoe", 1);
    xpc_dictionary_set_int64(bad_version_xpc, "preferences", 1);
    xpc_dictionary_set_int64(bad_version_xpc, "magsafe_led", 1);
    NSMutableDictionary *bad_version_dict =
        [NSMutableDictionary dictionary];
    clot_pro_xpc_into_dict(bad_version_xpc, bad_version_dict);
    expect_handshake_rejected(&transport, bad_version_dict);

    // Data-valued error field on handshake is rejected.
    xpc_object_t bad_error_xpc = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_data(bad_error_xpc, "error", "0", 1);
    xpc_dictionary_set_int64(bad_error_xpc, "version", 2);
    xpc_dictionary_set_int64(bad_error_xpc, "goldengate", 1);
    xpc_dictionary_set_int64(bad_error_xpc, "tahoe", 1);
    xpc_dictionary_set_int64(bad_error_xpc, "preferences", 1);
    xpc_dictionary_set_int64(bad_error_xpc, "magsafe_led", 1);
    NSMutableDictionary *bad_error_dict =
        [NSMutableDictionary dictionary];
    clot_pro_xpc_into_dict(bad_error_xpc, bad_error_dict);
    expect_handshake_rejected(&transport, bad_error_dict);

    transport.use_custom_reply = 0;
    g_custom_reply = nil;
    clot_pro_client_set_notification_handler(NULL, NULL);
    clot_pro_client_install_ops(NULL);
    clot_powerui_set_macos_major_override(0);
}

static void test_helper_status_resolution(void) {
    // Bundle-level statuses win regardless of legacy status.
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_ENABLED,
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND),
              CLOT_PRO_HELPER_STATUS_ENABLED);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_ENABLED,
                  CLOT_PRO_HELPER_STATUS_ENABLED),
              CLOT_PRO_HELPER_STATUS_ENABLED);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL,
                  CLOT_PRO_HELPER_STATUS_ENABLED),
              CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_REGISTERED,
                  CLOT_PRO_HELPER_STATUS_ENABLED),
              CLOT_PRO_HELPER_STATUS_NOT_REGISTERED);

    // Legacy fallback only applies when the bundle reports NOT_FOUND.
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_ENABLED),
              CLOT_PRO_HELPER_STATUS_ENABLED);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL),
              CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND),
              CLOT_PRO_HELPER_STATUS_NOT_FOUND);
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_NOT_REGISTERED),
              CLOT_PRO_HELPER_STATUS_NOT_FOUND);

    // Unsupported bundle status is never upgraded by a legacy status.
    CHECK_INT(clot_pro_resolve_helper_status(
                  CLOT_PRO_HELPER_STATUS_UNSUPPORTED,
                  CLOT_PRO_HELPER_STATUS_ENABLED),
              CLOT_PRO_HELPER_STATUS_UNSUPPORTED);

    // Legacy LaunchDaemon origin is reported only when the bundle status is
    // NOT_FOUND and the legacy plist itself is enabled or requires approval.
    CHECK_INT(clot_pro_is_legacy_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_ENABLED), 1);
    CHECK_INT(clot_pro_is_legacy_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL), 1);
    CHECK_INT(clot_pro_is_legacy_helper_status(
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND,
                  CLOT_PRO_HELPER_STATUS_NOT_FOUND), 0);
    CHECK_INT(clot_pro_is_legacy_helper_status(
                  CLOT_PRO_HELPER_STATUS_ENABLED,
                  CLOT_PRO_HELPER_STATUS_ENABLED), 0);
    CHECK_INT(clot_pro_is_legacy_helper_status(
                  CLOT_PRO_HELPER_STATUS_UNSUPPORTED,
                  CLOT_PRO_HELPER_STATUS_ENABLED), 0);
}

int main(void) {
    @autoreleasepool {
        test_powerui_signatures();
        test_powerui_enable_invocation();
        test_powerui();
        test_client_end_to_end();
        test_client_robustness();
        test_helper_replacement_release_discharge();
        test_m4_chie_only_tahoe_flow();
        test_tahoe_invalid_metadata_zero_writes();
        test_client_xpc_conversion();
        test_helper_status_resolution();
    }
    printf("bridge tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
