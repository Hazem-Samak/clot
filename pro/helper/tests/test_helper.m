// Offline tests for the Clot Pro privileged helper.
// All SMC, Preferences, sleep, peer verification and Darwin notification
// operations use in-memory fakes. No live system state is touched.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

#include <stddef.h>
#include <stdio.h>
#include <string.h>

#import "../clot_helper_protocol.h"
#import "../smc_driver.h"
#import "../prefs_driver.h"
#import "../sleep_driver.h"
#import "../helper_server.h"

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
#define FAKE_TYPE_UI32 0x75693332u
#define FAKE_SMC_MAX_KEYS 24
#define FAKE_SMC_MAX_LOG 256

// ---------------------------------------------------------------------------
// Fake AppleSMC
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
    uint32_t write_log[FAKE_SMC_MAX_LOG];
    int write_log_count;
    uint32_t last_selector;
    size_t last_input_size;
    size_t last_output_capacity;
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
    st->last_selector = selector;
    st->last_input_size = input_size;
    if (selector != CLOT_SMC_SELECTOR || input_size != CLOT_SMC_KEY_DATA_SIZE ||
        !input || !output || !output_size ||
        *output_size < CLOT_SMC_KEY_DATA_SIZE) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    st->last_output_capacity = *output_size;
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

static void fake_smc_add_goldengate(FakeSmcState *st) {
    fake_smc_add(st, "bfD0", 1, FAKE_TYPE_UI8, 100);
    fake_smc_add(st, "bfE0", 1, FAKE_TYPE_UI8, 50);
    fake_smc_add(st, "bfF0", 1, FAKE_TYPE_UI8, 0);
}

static void fake_smc_add_tahoe(FakeSmcState *st, int include_charge_keys) {
    if (include_charge_keys) {
        fake_smc_add(st, "CH0B", 1, FAKE_TYPE_UI8, 0);
        fake_smc_add(st, "CH0C", 1, FAKE_TYPE_UI8, 0);
        fake_smc_add(st, "CHTE", 1, FAKE_TYPE_UI8, 0);
    }
    fake_smc_add(st, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(st, "CHIE", 1, FAKE_TYPE_UI8, 0);
}

// ---------------------------------------------------------------------------
// Fake Preferences
// ---------------------------------------------------------------------------

typedef struct {
    void *dict; // bridged NSMutableDictionary
    int read_count;
    int write_count;
    int remove_count;
    int sync_count;
    int domain_violation;
    int stale_reads;
} FakePrefsState;

static CFPropertyListRef fake_prefs_read(void *ctx, const char *domain,
                                         const char *key) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->read_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        st->domain_violation = 1;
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
        st->domain_violation = 1;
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
        st->domain_violation = 1;
        return CLOT_PREFS_ERR_DOMAIN;
    }
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    [dict removeObjectForKey:[NSString stringWithUTF8String:key]];
    return CLOT_PREFS_OK;
}

static int fake_prefs_synchronize(void *ctx, const char *domain) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->sync_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        st->domain_violation = 1;
        return CLOT_PREFS_ERR_DOMAIN;
    }
    return CLOT_PREFS_OK;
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

static int fake_prefs_has(FakePrefsState *st, const char *key) {
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)st->dict;
    return dict[[NSString stringWithUTF8String:key]] != nil ? 1 : 0;
}

// ---------------------------------------------------------------------------
// Fake sleep assertions
// ---------------------------------------------------------------------------

typedef struct {
    int create_count;
    int release_count;
    uint32_t next_id;
    uint32_t active_ids[8];
    int active_count;
    int last_kind;
} FakeSleepState;

static int fake_sleep_create(void *ctx, int kind, uint32_t *out_id) {
    FakeSleepState *st = (FakeSleepState *)ctx;
    if (!out_id) {
        return CLOT_SLEEP_ERR_CREATE;
    }
    st->create_count += 1;
    st->last_kind = kind;
    st->next_id += 1;
    *out_id = st->next_id;
    if (st->active_count < 8) {
        st->active_ids[st->active_count] = st->next_id;
        st->active_count += 1;
    }
    return CLOT_SLEEP_OK;
}

static void fake_sleep_release(void *ctx, uint32_t id) {
    FakeSleepState *st = (FakeSleepState *)ctx;
    st->release_count += 1;
    int i = 0;
    while (i < st->active_count) {
        if (st->active_ids[i] == id) {
            int j = i;
            while (j + 1 < st->active_count) {
                st->active_ids[j] = st->active_ids[j + 1];
                j += 1;
            }
            st->active_count -= 1;
            break;
        }
        i += 1;
    }
}

static ClotSleepOps fake_sleep_ops(FakeSleepState *st) {
    ClotSleepOps ops;
    ops.ctx = st;
    ops.create_assertion = fake_sleep_create;
    ops.release_assertion = fake_sleep_release;
    return ops;
}

// ---------------------------------------------------------------------------
// Fake notification and peer verifier
// ---------------------------------------------------------------------------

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
// Tests
// ---------------------------------------------------------------------------

static void test_smc_abi_layout(void) {
    CHECK_INT(sizeof(ClotSmcVers), 6);
    CHECK_INT(sizeof(ClotSmcPLimitData), 16);
    CHECK_INT(sizeof(ClotSmcKeyInfo), 12);
    CHECK_INT(sizeof(ClotSmcKeyData), 80);
    CHECK_INT(offsetof(ClotSmcKeyData, key), 0);
    CHECK_INT(offsetof(ClotSmcKeyData, vers), 4);
    CHECK_INT(offsetof(ClotSmcKeyData, vers_pad), 10);
    CHECK_INT(offsetof(ClotSmcKeyData, p_limit_data), 12);
    CHECK_INT(offsetof(ClotSmcKeyData, key_info), 28);
    CHECK_INT(offsetof(ClotSmcKeyData, result), 40);
    CHECK_INT(offsetof(ClotSmcKeyData, status), 41);
    CHECK_INT(offsetof(ClotSmcKeyData, data8), 42);
    CHECK_INT(offsetof(ClotSmcKeyData, data8_pad), 43);
    CHECK_INT(offsetof(ClotSmcKeyData, data32), 44);
    CHECK_INT(offsetof(ClotSmcKeyData, bytes), 48);

    ClotSmcKeyData data;
    memset(&data, 0, sizeof(data));
    data.key = 0x11223344u;
    data.result = 0xAAu;
    data.status = 0xBBu;
    data.data8 = 0xCCu;
    data.data32 = 0x55667788u;
    data.bytes[0] = 0xDDu;
    const unsigned char *raw = (const unsigned char *)&data;
    CHECK_INT(raw[0], 0x44);
    CHECK_INT(raw[3], 0x11);
    CHECK_INT(raw[40], 0xAA);
    CHECK_INT(raw[41], 0xBB);
    CHECK_INT(raw[42], 0xCC);
    CHECK_INT(raw[43], 0x00);
    CHECK_INT(raw[44], 0x88);
    CHECK_INT(raw[48], 0xDD);
}

static void test_smc_allowlist(void) {
    const char *allowed[] = {"bfD0", "bfF0", "bfE0", "CH0B", "CH0C",
                             "CH0I", "CHIE", "CHTE", "ACLC", "BCLM", "BUIC"};
    size_t i = 0;
    while (i < sizeof(allowed) / sizeof(allowed[0])) {
        CHECK_INT(clot_smc_is_key_allowed(fake_key(allowed[i])), 1);
        i += 1;
    }
    CHECK_INT(clot_smc_is_key_allowed(fake_key("ABCD")), 0);
    CHECK_INT(clot_smc_is_key_allowed(fake_key("bfD1")), 0);
    CHECK_INT(clot_smc_is_key_allowed(fake_key("CH0D")), 0);

    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add(&st, "bfD0", 1, FAKE_TYPE_UI8, 80);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    uint8_t buffer[32];
    uint32_t size = 0;
    uint32_t type = 0;
    CHECK_INT(clot_smc_read_raw(&ctx, fake_key("ABCD"), buffer, &size, &type),
              CLOT_SMC_ERR_KEY_NOT_ALLOWED);
    CHECK_INT(st.call_count, 0);
    CHECK_INT(st.open_count, 0);

    uint8_t one = 1;
    CHECK_INT(clot_smc_write_raw(&ctx, fake_key("ABCD"), &one, 1),
              CLOT_SMC_ERR_KEY_NOT_ALLOWED);
    CHECK_INT(st.call_count, 0);
    CHECK_INT(st.open_count, 0);

    CHECK_INT(clot_smc_read_raw(&ctx, fake_key("bfD0"), buffer, &size, &type),
              CLOT_SMC_OK);
    CHECK_INT(size, 1);
    CHECK_INT(type, FAKE_TYPE_UI8);
    CHECK_INT(buffer[0], 80);
    CHECK_INT(st.call_count, 2);
    CHECK_INT(st.last_selector, CLOT_SMC_SELECTOR);
    CHECK_INT(st.last_input_size, 80);
    CHECK_INT(st.last_output_capacity, 80);
    clot_smc_close(&ctx);
    CHECK_INT(st.close_count, 1);
}

static void test_smc_reset_dictionary(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add(&st, "bfD0", 1, FAKE_TYPE_UI8, 80);
    fake_smc_add(&st, "bfE0", 1, FAKE_TYPE_UI8, 50);
    fake_smc_add(&st, "bfF0", 1, FAKE_TYPE_UI8, 0);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 90);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 70);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);
    CHECK_INT(ctx.reset_count, 3);

    // A second write to already-saved keys does not duplicate entries.
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_HOLD, 85, 80, 70),
              CLOT_SMC_OK);
    CHECK_INT(ctx.reset_count, 3);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 85);

    int log_before = st.write_log_count;
    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_OK);
    CHECK_INT(ctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 80);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 50);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);
    CHECK_INT(st.write_log_count, log_before + 3);
    CHECK(st.write_log[st.write_log_count - 3] == fake_key("bfF0"));
    CHECK(st.write_log[st.write_log_count - 2] == fake_key("bfE0"));
    CHECK(st.write_log[st.write_log_count - 1] == fake_key("bfD0"));

    // Restoring again is a no-op.
    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_OK);
    CHECK_INT(st.write_log_count, log_before + 3);

    // Capture failure fails closed before writing.
    uint8_t value = 1;
    CHECK_INT(clot_smc_write_raw(&ctx, fake_key("ACLC"), &value, 1),
              CLOT_SMC_ERR_CAPTURE_FAILED);
    CHECK_INT(ctx.reset_count, 0);
    CHECK_INT(st.fail_writes, 0);
}

static void test_goldengate_backend(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_goldengate(&st);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_probe_goldengate(&ctx), 1);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 85, 60, 75),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 85);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 75);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_HOLD, 0, 72, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 72);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 0);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_DISCHARGE, 0, 90, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 5);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 1);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_DISCHARGE, 70, 90, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 70);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 1);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_OFF, 0, 0, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 0);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);

    CHECK_INT(clot_smc_apply_goldengate(&ctx, 99, 80, 80, 0),
              CLOT_SMC_ERR_UNSUPPORTED_INTENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 0, 80, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 101, 80, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 80, 80, 101),
              CLOT_SMC_ERR_INVALID_ARGUMENT);

    FakeSmcState partial;
    memset(&partial, 0, sizeof(partial));
    fake_smc_add(&partial, "bfD0", 1, FAKE_TYPE_UI8, 100);
    ClotSmcContext pctx;
    clot_smc_init(&pctx, fake_smc_ops(&partial));
    CHECK_INT(clot_smc_probe_goldengate(&pctx), 0);
}

static void test_tahoe_backend(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_tahoe(&st, 1);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_probe_tahoe(&ctx, 26), 1);
    CHECK_INT(clot_smc_probe_tahoe(&ctx, 27), 1);

    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_CHARGE, 80, 80),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);

    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);

    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 1);

    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_OFF, 0, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);

    // macOS 27+: only discharge is supported and only discharge keys are
    // present.
    FakeSmcState st27;
    memset(&st27, 0, sizeof(st27));
    fake_smc_add_tahoe(&st27, 0);
    ClotSmcContext ctx27;
    clot_smc_init(&ctx27, fake_smc_ops(&st27));
    CHECK_INT(clot_smc_probe_tahoe(&ctx27, 27), 1);
    CHECK_INT(clot_smc_probe_tahoe(&ctx27, 26), 0);

    int writes_before = st27.write_log_count;
    int calls_before = st27.call_count;
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_CHARGE, 80, 80),
              CLOT_SMC_ERR_UNSUPPORTED_MACOS);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_ERR_UNSUPPORTED_MACOS);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_OFF, 0, 0),
              CLOT_SMC_ERR_UNSUPPORTED_MACOS);
    CHECK_INT(st27.write_log_count, writes_before);
    CHECK_INT(st27.call_count, calls_before);

    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_OK);
    CHECK_INT(st27.write_log_count, writes_before + 2);
    CHECK(st27.write_log[st27.write_log_count - 2] == fake_key("CH0I"));
    CHECK(st27.write_log[st27.write_log_count - 1] == fake_key("CHIE"));
    CHECK_INT(fake_smc_byte(&st27, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&st27, "CHIE"), 1);

    // macOS 27 probe fails when discharge keys are missing.
    FakeSmcState st26_missing;
    memset(&st26_missing, 0, sizeof(st26_missing));
    fake_smc_add_tahoe(&st26_missing, 1);
    st26_missing.keys[3].present = 0; // CH0I
    ClotSmcContext ctx_missing;
    clot_smc_init(&ctx_missing, fake_smc_ops(&st26_missing));
    CHECK_INT(clot_smc_probe_tahoe(&ctx_missing, 27), 0);
}

static void test_magsafe_led(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add(&st, "ACLC", 1, FAKE_TYPE_UI8, 0x02);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_set_magsafe_led(&ctx, CLOT_LED_AUTO), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "ACLC"), 0x00);
    CHECK_INT(clot_smc_set_magsafe_led(&ctx, CLOT_LED_GREEN), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "ACLC"), 0x03);
    CHECK_INT(clot_smc_set_magsafe_led(&ctx, CLOT_LED_AMBER), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "ACLC"), 0x04);
    CHECK_INT(clot_smc_set_magsafe_led(&ctx, CLOT_LED_OFF), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "ACLC"), 0x01);
    CHECK_INT(clot_smc_set_magsafe_led(&ctx, 99),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(ctx.reset_count, 1);

    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "ACLC"), 0x02);
    CHECK_INT(ctx.reset_count, 0);
}

static void test_preferences_driver(void) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState st;
    memset(&st, 0, sizeof(st));
    st.dict = (__bridge void *)dict;
    ClotPrefsContext ctx;
    clot_prefs_init(&ctx, fake_prefs_ops(&st));

    CHECK_INT(clot_prefs_domain_is_locked(CLOT_PRO_MCL_DOMAIN), 1);
    CHECK_INT(clot_prefs_domain_is_locked("com.apple.foo"), 0);
    CHECK_INT(clot_prefs_domain_is_locked(NULL), 0);

    CFPropertyListRef out = NULL;
    int reads_before = st.read_count;
    CHECK_INT(clot_prefs_read_key_locked(&ctx, "com.apple.foo",
                                         "isManuallyChargeLimited", &out),
              CLOT_PREFS_ERR_DOMAIN);
    CHECK_INT(st.read_count, reads_before);
    CHECK_INT(st.domain_violation, 0);

    int enabled = -1;
    int limit = -1;
    int feature = -1;
    CHECK_INT(clot_prefs_read_mcl(&ctx, &enabled, &limit, &feature),
              CLOT_PREFS_OK);
    CHECK_INT(enabled, 1);
    CHECK_INT(limit, 80);
    CHECK_INT(feature, 1);

    // Preferences accepts the full 1..100 range, unlike PowerUI's 80..100.
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 65, 60),
              CLOT_PREFS_OK);
    CHECK_INT(fake_prefs_int(&st, "isManuallyChargeLimited"), 1);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 65);
    CHECK_INT(fake_prefs_int(&st, "MCLFeatureState"), 1);
    CHECK_INT(st.sync_count >= 1, 1);

    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_HOLD, 0, 78),
              CLOT_PREFS_OK);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 78);

    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_DISCHARGE, 150, 90),
              CLOT_PREFS_OK);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 100);

    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, -5, 90),
              CLOT_PREFS_OK);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 1);

    // Off removes isManuallyChargeLimited and sets MCLFeatureState = 0.
    int removes_before = st.remove_count;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_OFF, 0, 0),
              CLOT_PREFS_OK);
    CHECK_INT(st.remove_count, removes_before + 1);
    CHECK_INT(fake_prefs_has(&st, "isManuallyChargeLimited"), 0);
    CHECK_INT(fake_prefs_int(&st, "MCLFeatureState"), 0);
    CHECK_INT(clot_prefs_read_mcl(&ctx, &enabled, &limit, &feature),
              CLOT_PREFS_OK);
    CHECK_INT(enabled, 0);
    CHECK_INT(feature, 0);

    // Retry-then-pass: first readback attempt (3 reads) is stale, the second
    // attempt sees the written values.
    st.stale_reads = 3;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 85, 80),
              CLOT_PREFS_OK);
    CHECK_INT(st.stale_reads, 0);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 85);
    CHECK_INT(fake_prefs_int(&st, "isManuallyChargeLimited"), 1);

    // Fail after three readback attempts (9 reads).
    st.stale_reads = 100;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 85, 80),
              CLOT_PREFS_ERR_READBACK_MISMATCH);
    CHECK_INT(st.stale_reads, 91);

    // Invalid intent.
    CHECK_INT(clot_prefs_apply_mcl(&ctx, 99, 80, 80),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);

    // Missing keys read as zero/false.
    NSMutableDictionary *empty = [NSMutableDictionary dictionary];
    FakePrefsState empty_st;
    memset(&empty_st, 0, sizeof(empty_st));
    empty_st.dict = (__bridge void *)empty;
    ClotPrefsContext empty_ctx;
    clot_prefs_init(&empty_ctx, fake_prefs_ops(&empty_st));
    CHECK_INT(clot_prefs_read_mcl(&empty_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_OK);
    CHECK_INT(enabled, 0);
    CHECK_INT(limit, 0);
    CHECK_INT(feature, 0);

    // Wrong type fails.
    empty[@"mclLimitValue"] = @"not-a-number";
    CHECK_INT(clot_prefs_read_mcl(&empty_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_ERR_TYPE);
}

static void test_sleep_driver(void) {
    FakeSleepState st;
    memset(&st, 0, sizeof(st));
    ClotSleepContext ctx;
    clot_sleep_init(&ctx, fake_sleep_ops(&st));

    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);

    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx), 1);
    CHECK_INT(st.create_count, 2);
    CHECK_INT(st.active_count, 2);

    // Re-applying does not create duplicate assertions.
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1), CLOT_SLEEP_OK);
    CHECK_INT(st.create_count, 2);

    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 0), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(st.release_count, 1);

    CHECK_INT(clot_sleep_restore_all(&ctx), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);
    CHECK_INT(st.release_count, 2);
    CHECK_INT(st.active_count, 0);

    CHECK_INT(clot_sleep_restore_all(&ctx), CLOT_SLEEP_OK);
    CHECK_INT(st.release_count, 2);

    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_set_policy(&ctx, 1, 0), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);
    CHECK_INT(st.active_count, 0);
}

static void test_peer_validation(void) {
    CHECK_INT(clot_helper_peer_identifier_allowed(
                  CLOT_PRO_HELPER_APP_BUNDLE_ID, NULL, NULL),
              1);
    CHECK_INT(clot_helper_peer_identifier_allowed(
                  CLOT_PRO_HELPER_APP_BUNDLE_ID, "TEAM1", "TEAM1"),
              1);
    CHECK_INT(clot_helper_peer_identifier_allowed(
                  CLOT_PRO_HELPER_APP_BUNDLE_ID, "TEAM1", "TEAM2"),
              0);
    CHECK_INT(clot_helper_peer_identifier_allowed(
                  CLOT_PRO_HELPER_APP_BUNDLE_ID, "TEAM1", NULL),
              1);
    CHECK_INT(clot_helper_peer_identifier_allowed("com.evil.app", NULL, NULL),
              0);
    CHECK_INT(clot_helper_peer_identifier_allowed(NULL, NULL, NULL), 0);
    CHECK_INT(clot_helper_verify_peer_audit_token(NULL), 0);
}

static void test_request_dispatch(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_goldengate(&smc);
    fake_smc_add_tahoe(&smc, 1);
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

    NotifyRecorder notify;
    memset(&notify, 0, sizeof(notify));

    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    ctx.verify_peer = fake_verify;
    ctx.verify_peer_ctx = &verify;
    ctx.post_notification = fake_notify;
    ctx.post_notification_ctx = &notify;

    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Peer rejection fails closed with the expected message.
    verify.allow = 0;
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_ERR_PEER_INVALID);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_PEER_INVALID);
    CHECK([reply[@"message"] isEqualToString:@"HELPER CONNECTION IS INVALID"]);
    CHECK_INT(verify.calls, 1);
    verify.allow = 1;

    // Handshake reports version and capabilities.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"version"] intValue], CLOT_PRO_HELPER_VERSION);
    CHECK_INT([reply[@"goldengate"] intValue], 1);
    CHECK_INT([reply[@"tahoe"] intValue], 1);
    CHECK_INT([reply[@"preferences"] intValue], 1);
    CHECK_INT([reply[@"magsafe_led"] intValue], 1);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT(verify.calls, 2);

    // GoldenGate dispatch.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @85,
                    @"current_soc": @70,
                    @"sailing_lower": @75},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 85);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 75);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 0);

    // Tahoe dispatch on macOS 26 allows hold.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_HOLD),
                    @"target": @80,
                    @"current_soc": @80},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);

    // Tahoe dispatch on macOS 27 rejects charge/hold/off and allows discharge.
    ctx.macos_major = 27;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @80},
                  reply),
              CLOT_HELPER_ERR_UNSUPPORTED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_UNSUPPORTED);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_DISCHARGE),
                    @"target": @70,
                    @"current_soc": @90},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);

    // Preferences dispatch and readback.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_preferences",
                    @"intent": @(CLOT_INTENT_HOLD),
                    @"target": @78,
                    @"current_soc": @78},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT(fake_prefs_int(&prefs, "mclLimitValue"), 78);
    CHECK_INT(fake_prefs_int(&prefs, "isManuallyChargeLimited"), 1);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"read_preferences"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"enabled"] intValue], 1);
    CHECK_INT([reply[@"limit"] intValue], 78);
    CHECK_INT([reply[@"feature_state"] intValue], 1);

    // MagSafe LED dispatch.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"set_magsafe_led", @"led_mode": @(CLOT_LED_GREEN)},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x03);

    // Sleep policy dispatch.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"set_sleep_policy",
                    @"allow_sleep": @0,
                    @"prevent_idle": @1},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(clot_sleep_system_held(&ctx.sleep), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx.sleep), 1);

    // Reset restores SMC, releases sleep and posts the Darwin notification.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 50);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT(fake_smc_byte(&smc, "ACLC"), 0x02);
    CHECK_INT(ctx.smc.reset_count, 0);
    CHECK_INT(clot_sleep_system_held(&ctx.sleep), 0);
    CHECK_INT(clot_sleep_idle_held(&ctx.sleep), 0);
    CHECK_INT(notify.count, 1);
    CHECK(strcmp(notify.last, "local.clot.pro.helper.reset") == 0);
    // Preferences are intentionally not restored by helper reset (RE 6.7).
    CHECK_INT(fake_prefs_int(&prefs, "mclLimitValue"), 78);

    // Unknown / malformed requests.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"bogus"}, reply),
              CLOT_HELPER_ERR_UNKNOWN_OP);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{}, reply),
              CLOT_HELPER_ERR_INVALID_REQUEST);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @123}, reply),
              CLOT_HELPER_ERR_INVALID_REQUEST);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"apply_goldengate", @"intent": @(99)},
                  reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
}

int main(void) {
    @autoreleasepool {
        test_smc_abi_layout();
        test_smc_allowlist();
        test_smc_reset_dictionary();
        test_goldengate_backend();
        test_tahoe_backend();
        test_magsafe_led();
        test_preferences_driver();
        test_sleep_driver();
        test_peer_validation();
        test_request_dispatch();
    }
    printf("helper tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
