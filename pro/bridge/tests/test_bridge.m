// Offline tests for the Clot app-side bridge (PowerUI + Pro helper client).
// The PowerUI framework is mocked through ClotPowerUIOps and the helper
// client connects in-process to clot_helper_handle_request through an
// in-memory transport. No live system state is touched.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

#include <stddef.h>
#include <stdio.h>
#include <string.h>

#import "../clot_powerui.h"
#import "../clot_pro_client.h"
#import "../../helper/clot_helper_protocol.h"
#import "../../helper/helper_server.h"

static int g_checks = 0;
static int g_failures = 0;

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
    int use_readback_override;
    int readback_limit;
    int fail_set;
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
    st->enabled = 1;
    return 0;
}

static int fake_pui_get_limit_fresh(void *ctx, int *out_limit) {
    FakePowerUI *st = (FakePowerUI *)ctx;
    st->fresh_count += 1;
    if (!out_limit) {
        return -1;
    }
    *out_limit = st->use_readback_override ? st->readback_limit : st->limit;
    return 0;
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

    FakeSmcKey *k = fake_smc_find(st, request->key);
    if (!k) {
        reply->result = 0x84;
        return 0;
    }
    if (request->data8 == CLOT_SMC_CMD_READ_KEY_INFO) {
        reply->key_info.data_size = k->size;
        reply->key_info.data_type = k->type;
        reply->result = 0;
        return 0;
    }
    if (request->data8 == CLOT_SMC_CMD_READ_BYTES) {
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
    int helper_status_value;
    int register_count;
    int unregister_count;
    uint64_t now_ms;
} FakeTransport;

static int fake_transport_send(void *ctx, NSDictionary *request,
                               NSMutableDictionary *reply) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->send_count += 1;
    if (!t->connected) {
        return CLOT_PRO_ERR_TRANSPORT;
    }
    if (t->fail_next_send > 0) {
        t->fail_next_send -= 1;
        return CLOT_PRO_ERR_TRANSPORT;
    }
    clot_helper_handle_request(t->helper, request, reply);
    return 0;
}

static int fake_transport_connect(void *ctx) {
    FakeTransport *t = (FakeTransport *)ctx;
    t->connect_count += 1;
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
// PowerUI tests
// ---------------------------------------------------------------------------

static void test_powerui(void) {
    FakePowerUI pui;
    memset(&pui, 0, sizeof(pui));
    pui.supported = 1;
    pui.enabled = 0;
    pui.limit = 100;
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

    // Charge 85 enables MCL, sets 85 and verifies with a fresh client.
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.enable_count, 1);
    CHECK_INT(pui.set_count, 1);
    CHECK_INT(pui.last_set, 85);
    CHECK_INT(pui.fresh_count, 1);

    // Hold with no target resolves current SoC; below 80 is refused.
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_HOLD, 0, 75),
              CLOT_POWERUI_ERR_TARGET_OUT_OF_RANGE);
    CHECK_INT(pui.set_count, 1);
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_HOLD, 0, 82),
              CLOT_POWERUI_OK);
    CHECK_INT(pui.last_set, 82);

    // 80..100 is accepted; outside is refused before any write.
    int sets_before = pui.set_count;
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

    // Readback mismatch fails closed.
    pui.use_readback_override = 1;
    pui.readback_limit = 50;
    CHECK_INT(clot_powerui_apply_intent(CLOT_INTENT_CHARGE, 85, 60),
              CLOT_POWERUI_ERR_READBACK);
    pui.use_readback_override = 0;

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

    // Preferences failure (readback mismatch) does not post the notification.
    prefs.stale_reads = 100;
    CHECK_INT(clot_pro_apply_backend(CLOT_BACKEND_PREFERENCES,
                                     CLOT_INTENT_CHARGE, 85, 80, 0),
              CLOT_HELPER_ERR_PREFERENCES);
    CHECK_INT(client_notify.count, 1);
    prefs.stale_reads = 0;

    // MagSafe LED dispatch.
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_GREEN), CLOT_PRO_OK);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x03);

    // Sleep policy hold and release.
    CHECK_INT(clot_pro_set_sleep_policy(0, 1), CLOT_PRO_OK);
    CHECK_INT(clot_sleep_system_held(&helper.sleep), 1);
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
              CLOT_PRO_ERR_TRANSPORT);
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
    transport.now_ms = 1000 + 5000;
    CHECK_INT(clot_pro_set_magsafe_led(CLOT_LED_AMBER), CLOT_PRO_OK);
    CHECK_INT(transport.connect_count, connects_before + 1);
    CHECK_INT(transport.connected, 1);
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

int main(void) {
    @autoreleasepool {
        test_powerui();
        test_client_end_to_end();
    }
    printf("bridge tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
