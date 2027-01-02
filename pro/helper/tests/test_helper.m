// Offline tests for the Clot Pro privileged helper.
// All SMC, Preferences, sleep, peer verification and Darwin notification
// operations use in-memory fakes. No live system state is touched.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include "../../../menubar/pro/pro_storage.h"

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
#define FAKE_TYPE_HEX 0x6865785fu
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
    int fail_reads;
    int fail_write_key_set;
    uint32_t fail_write_key;
    int corrupt_write_key_set;
    uint32_t corrupt_write_key;
    int corrupt_type_key_set;
    uint32_t corrupt_type_key;
    uint32_t corrupt_type_value;
    int fail_open;
    int aclc_auto_readback_set;
    uint8_t aclc_auto_readback_byte;
    int fail_read_after_write_key_set;
    uint32_t fail_read_after_write_key;
    int read_bytes_not_found_key_set;
    uint32_t read_bytes_not_found_key;
    int transport_fail_key_set;
    uint32_t transport_fail_key;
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
    if (st->fail_open) {
        return CLOT_SMC_ERR_OPEN;
    }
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
    if (st->fail_read_after_write_key_set &&
        request->key == st->fail_read_after_write_key &&
        st->write_log_count > 0 &&
        (request->data8 == CLOT_SMC_CMD_READ_KEY_INFO ||
         request->data8 == CLOT_SMC_CMD_READ_BYTES)) {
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
        if (st->fail_writes ||
            (st->fail_write_key_set && request->key == st->fail_write_key)) {
            reply->result = 0x86;
            return 0;
        }
        if (request->key_info.data_size != k->size) {
            reply->result = 0x87;
            return 0;
        }
        memcpy(k->bytes, request->bytes, k->size);
        if (st->aclc_auto_readback_set &&
            request->key == fake_key("ACLC") && k->size == 1 &&
            k->bytes[0] == 0x00) {
            k->bytes[0] = st->aclc_auto_readback_byte;
        }
        if (st->corrupt_write_key_set &&
            request->key == st->corrupt_write_key && k->size > 0) {
            k->bytes[0] = (uint8_t)(k->bytes[0] ^ 0xFFu);
        }
        if (st->corrupt_type_key_set &&
            request->key == st->corrupt_type_key) {
            k->type = st->corrupt_type_value;
        }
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
    int force_null_reads;
    int fail_write_key_set;
    char fail_write_key[64];
    int fail_synchronize;
} FakePrefsState;

static CFPropertyListRef fake_prefs_read(void *ctx, const char *domain,
                                         const char *key) {
    FakePrefsState *st = (FakePrefsState *)ctx;
    st->read_count += 1;
    if (!clot_prefs_domain_is_locked(domain)) {
        st->domain_violation = 1;
        return NULL;
    }
    if (st->force_null_reads) {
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
    if (st->fail_write_key_set &&
        strcmp(key, st->fail_write_key) == 0) {
        return CLOT_PREFS_ERR_WRITE;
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
    if (st->fail_synchronize) {
        return CLOT_PREFS_ERR_SYNCHRONIZE;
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
    int fail_create_at_call;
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
    if (st->fail_create_at_call > 0 &&
        st->create_count == st->fail_create_at_call) {
        return CLOT_SLEEP_ERR_CREATE;
    }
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

    // Restrictive CHARGE limit must be cleared by INTENT_OFF when another
    // backend takes over the limit.
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 60, 50, 0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 60);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 0);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_OFF, 0, 50, 0),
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
    int writes_before_invalid = st.write_log_count;
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_DISCHARGE, -1, 90, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_DISCHARGE, 101, 90, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_HOLD, 0, 0, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_HOLD, -1, 80, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 80, -1, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 80, 101, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_OFF, -1, 0, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_OFF, 101, 0, 0),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 80, 80, -1),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(st.write_log_count, writes_before_invalid);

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

    // Out-of-domain Tahoe arguments are rejected before any write.
    int writes_before_invalid = st.write_log_count;
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_CHARGE, 0, 80),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_CHARGE, 101, 80),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, -1, 90),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, 101, 90),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, 70, -1),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, 70, 101),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(st.write_log_count, writes_before_invalid);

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
    // Invalid domains are rejected even on macOS 27, before the macOS
    // restriction is applied.
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_CHARGE, 0, 80),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_CHARGE, 101, 80),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, -1, 90),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, 101, 90),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, 70, -1),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, 70, 101),
              CLOT_SMC_ERR_INVALID_ARGUMENT);
    CHECK_INT(st27.write_log_count, writes_before);
    CHECK_INT(st27.call_count, calls_before);

    CHECK_INT(clot_smc_apply_tahoe(&ctx27, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_OK);
    CHECK_INT(st27.write_log_count, writes_before + 2);
    CHECK(st27.write_log[st27.write_log_count - 2] == fake_key("CH0I"));
    CHECK(st27.write_log[st27.write_log_count - 1] == fake_key("CHIE"));
    CHECK_INT(fake_smc_byte(&st27, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&st27, "CHIE"), 1);

    // macOS 27 probe fails when both discharge keys are missing.
    FakeSmcState st26_missing;
    memset(&st26_missing, 0, sizeof(st26_missing));
    fake_smc_add_tahoe(&st26_missing, 1);
    st26_missing.keys[3].present = 0; // CH0I
    st26_missing.keys[4].present = 0; // CHIE
    ClotSmcContext ctx_missing;
    clot_smc_init(&ctx_missing, fake_smc_ops(&st26_missing));
    CHECK_INT(clot_smc_probe_tahoe(&ctx_missing, 27), 0);
}

static void test_tahoe_hold_release_readback(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_tahoe(&st, 1);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_probe_tahoe(&ctx, 26), 1);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_HOLD, 70, 70),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);

    int writes_before_release = st.write_log_count;
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_OFF, 0, 70),
              CLOT_SMC_OK);
    CHECK(st.write_log_count > writes_before_release);
    CHECK_INT(fake_smc_byte(&st, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);
}

static void test_tahoe_m4_chie_only(void) {
    // M4 (Mac16,12) on macOS 27 exposes only CHIE (hex_, 1 byte); CH0I,
    // CH0B, CH0C and CHTE are absent (0x84).
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add(&st, "CHIE", 1, FAKE_TYPE_HEX, 0x00);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));

    CHECK_INT(clot_smc_probe_tahoe(&ctx, 27), 1);

    int writes_before = st.write_log_count;
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 27, CLOT_INTENT_CHARGE, 80, 80),
              CLOT_SMC_ERR_UNSUPPORTED_MACOS);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 27, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_ERR_UNSUPPORTED_MACOS);
    CHECK_INT(st.write_log_count, writes_before);
    CHECK_INT(ctx.reset_count, 0);

    CHECK_INT(clot_smc_apply_tahoe(&ctx, 27, CLOT_INTENT_DISCHARGE, 30, 85),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 1);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), -1);
    CHECK_INT(ctx.reset_count, 1);
    CHECK(ctx.reset_entries[0].key == fake_key("CHIE"));
    CHECK_INT(st.write_log_count, writes_before + 1);
    CHECK(st.write_log[st.write_log_count - 1] == fake_key("CHIE"));
    int ch0i_writes = 0;
    int i = 0;
    while (i < st.write_log_count) {
        if (st.write_log[i] == fake_key("CH0I")) {
            ch0i_writes += 1;
        }
        i += 1;
    }
    CHECK_INT(ch0i_writes, 0);

    CHECK_INT(clot_smc_release_discharge(&ctx), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);
    CHECK_INT(ctx.reset_count, 0);

    // Replacement helper (empty reset table) on CHIE-only hardware with
    // active discharge: read-only check refuses confirmation with zero writes.
    FakeSmcState active;
    memset(&active, 0, sizeof(active));
    fake_smc_add(&active, "CHIE", 1, FAKE_TYPE_HEX, 1);
    ClotSmcContext actx;
    clot_smc_init(&actx, fake_smc_ops(&active));
    CHECK_INT(clot_smc_release_discharge(&actx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(active.write_log_count, 0);
    CHECK(active.call_count > 0);

    // Replacement helper (empty reset table) on CHIE-only hardware confirmed
    // inactive: read-only verification succeeds with zero writes.
    FakeSmcState inactive;
    memset(&inactive, 0, sizeof(inactive));
    fake_smc_add(&inactive, "CHIE", 1, FAKE_TYPE_HEX, 0);
    ClotSmcContext ictx;
    clot_smc_init(&ictx, fake_smc_ops(&inactive));
    CHECK_INT(clot_smc_release_discharge(&ictx), CLOT_SMC_OK);
    CHECK_INT(inactive.write_log_count, 0);
    CHECK(inactive.call_count > 0);

    // Neither discharge key present: probe fails and apply fails closed.
    FakeSmcState none;
    memset(&none, 0, sizeof(none));
    fake_smc_add(&none, "ACLC", 1, FAKE_TYPE_UI8, 0);
    ClotSmcContext nctx;
    clot_smc_init(&nctx, fake_smc_ops(&none));
    CHECK_INT(clot_smc_probe_tahoe(&nctx, 27), 0);
    int none_writes_before = none.write_log_count;
    CHECK_INT(clot_smc_apply_tahoe(&nctx, 27, CLOT_INTENT_DISCHARGE, 30, 85),
              CLOT_SMC_ERR_KEY_NOT_FOUND);
    CHECK_INT(none.write_log_count, none_writes_before);
    CHECK_INT(nctx.reset_count, 0);

    // CH0I read error (0x85, not 0x84) during presence check fails closed
    // before any write.
    FakeSmcState read_err;
    memset(&read_err, 0, sizeof(read_err));
    fake_smc_add(&read_err, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&read_err, "CHIE", 1, FAKE_TYPE_HEX, 0);
    read_err.fail_reads = 1;
    ClotSmcContext rctx;
    clot_smc_init(&rctx, fake_smc_ops(&read_err));
    int read_err_writes_before = read_err.write_log_count;
    CHECK_INT(clot_smc_apply_tahoe(&rctx, 27, CLOT_INTENT_DISCHARGE, 30, 85),
              CLOT_SMC_ERR_RESULT);
    CHECK_INT(read_err.write_log_count, read_err_writes_before);
    CHECK_INT(rctx.reset_count, 0);

    // M4 on macOS 26 with charge keys present probes supported and writes the
    // charge keys plus the only present discharge key (CHIE).
    FakeSmcState st26;
    memset(&st26, 0, sizeof(st26));
    fake_smc_add(&st26, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CHIE", 1, FAKE_TYPE_HEX, 0);
    ClotSmcContext ctx26;
    clot_smc_init(&ctx26, fake_smc_ops(&st26));
    CHECK_INT(clot_smc_probe_tahoe(&ctx26, 26), 1);
    CHECK_INT(clot_smc_apply_tahoe(&ctx26, 26, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st26, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&st26, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&st26, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&st26, "CHIE"), 1);
    CHECK_INT(ctx26.reset_count, 4);
}

static void test_tahoe_invalid_metadata_preflight(void) {
    // macOS 27: valid 1-byte CH0I + invalid 4-byte CHIE must fail closed
    // with zero writes; CH0I must never be mutated before CHIE validation.
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add(&st, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st, "CHIE", 4, FAKE_TYPE_UI32, 0);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));
    CHECK_INT(clot_smc_probe_tahoe(&ctx, 27), 0);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_ERR_UNSUPPORTED_SIZE);
    CHECK_INT(st.write_log_count, 0);
    CHECK_INT(ctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);

    // macOS 27: invalid 4-byte CH0I + valid 1-byte CHIE.
    FakeSmcState st2;
    memset(&st2, 0, sizeof(st2));
    fake_smc_add(&st2, "CH0I", 4, FAKE_TYPE_UI32, 0);
    fake_smc_add(&st2, "CHIE", 1, FAKE_TYPE_UI8, 0);
    ClotSmcContext ctx2;
    clot_smc_init(&ctx2, fake_smc_ops(&st2));
    CHECK_INT(clot_smc_probe_tahoe(&ctx2, 27), 0);
    CHECK_INT(clot_smc_apply_tahoe(&ctx2, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_ERR_UNSUPPORTED_SIZE);
    CHECK_INT(st2.write_log_count, 0);
    CHECK_INT(ctx2.reset_count, 0);
    CHECK_INT(fake_smc_byte(&st2, "CHIE"), 0);

    // macOS 26: valid CH0B/CH0C/CHTE/CH0I + invalid 4-byte CHIE must fail
    // before any of the charge keys or CH0I are written.
    FakeSmcState st26;
    memset(&st26, 0, sizeof(st26));
    fake_smc_add(&st26, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CH0C", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CHTE", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&st26, "CHIE", 4, FAKE_TYPE_UI32, 0);
    ClotSmcContext ctx26;
    clot_smc_init(&ctx26, fake_smc_ops(&st26));
    CHECK_INT(clot_smc_probe_tahoe(&ctx26, 26), 0);
    CHECK_INT(clot_smc_apply_tahoe(&ctx26, 26, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_ERR_UNSUPPORTED_SIZE);
    CHECK_INT(st26.write_log_count, 0);
    CHECK_INT(ctx26.reset_count, 0);
    CHECK_INT(fake_smc_byte(&st26, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&st26, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&st26, "CHTE"), 0);
    CHECK_INT(fake_smc_byte(&st26, "CH0I"), 0);

    // Contradictory READ_BYTES 0x84 after valid READ_KEY_INFO on CHIE is a
    // failure, never an absent key, with zero writes.
    FakeSmcState rb;
    memset(&rb, 0, sizeof(rb));
    fake_smc_add(&rb, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&rb, "CHIE", 1, FAKE_TYPE_HEX, 0);
    rb.read_bytes_not_found_key_set = 1;
    rb.read_bytes_not_found_key = fake_key("CHIE");
    ClotSmcContext rbctx;
    clot_smc_init(&rbctx, fake_smc_ops(&rb));
    CHECK_INT(clot_smc_probe_tahoe(&rbctx, 27), 0);
    CHECK_INT(clot_smc_apply_tahoe(&rbctx, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_ERR_RESULT);
    CHECK_INT(rb.write_log_count, 0);
    CHECK_INT(rbctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&rb, "CH0I"), 0);

    // Transport error on CH0I or CHIE fails closed with zero writes.
    const char *transport_keys[2] = {"CH0I", "CHIE"};
    int ti = 0;
    while (ti < 2) {
        FakeSmcState tr;
        memset(&tr, 0, sizeof(tr));
        fake_smc_add(&tr, "CH0I", 1, FAKE_TYPE_UI8, 0);
        fake_smc_add(&tr, "CHIE", 1, FAKE_TYPE_UI8, 0);
        tr.transport_fail_key_set = 1;
        tr.transport_fail_key = fake_key(transport_keys[ti]);
        ClotSmcContext trctx;
        clot_smc_init(&trctx, fake_smc_ops(&tr));
        CHECK_INT(clot_smc_probe_tahoe(&trctx, 27), 0);
        CHECK_INT(
            clot_smc_apply_tahoe(&trctx, 27, CLOT_INTENT_DISCHARGE, 70, 90),
            CLOT_SMC_ERR_TRANSPORT);
        CHECK_INT(tr.write_log_count, 0);
        CHECK_INT(trctx.reset_count, 0);
        ti += 1;
    }

    // Open failure fails closed with zero writes.
    FakeSmcState op;
    memset(&op, 0, sizeof(op));
    fake_smc_add(&op, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&op, "CHIE", 1, FAKE_TYPE_UI8, 0);
    op.fail_open = 1;
    ClotSmcContext opctx;
    clot_smc_init(&opctx, fake_smc_ops(&op));
    CHECK_INT(clot_smc_probe_tahoe(&opctx, 27), 0);
    CHECK_INT(clot_smc_apply_tahoe(&opctx, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_ERR_OPEN);
    CHECK_INT(op.write_log_count, 0);
    CHECK_INT(opctx.reset_count, 0);

    // Valid CHIE-only M4 and valid CH0I+CHIE Macs still succeed cleanly.
    FakeSmcState ok_chie;
    memset(&ok_chie, 0, sizeof(ok_chie));
    fake_smc_add(&ok_chie, "CHIE", 1, FAKE_TYPE_HEX, 0);
    ClotSmcContext okc_ctx;
    clot_smc_init(&okc_ctx, fake_smc_ops(&ok_chie));
    CHECK_INT(clot_smc_probe_tahoe(&okc_ctx, 27), 1);
    CHECK_INT(
        clot_smc_apply_tahoe(&okc_ctx, 27, CLOT_INTENT_DISCHARGE, 30, 85),
        CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&ok_chie, "CHIE"), 1);
    CHECK_INT(ok_chie.write_log_count, 1);
    CHECK_INT(okc_ctx.reset_count, 1);

    FakeSmcState ok_both;
    memset(&ok_both, 0, sizeof(ok_both));
    fake_smc_add(&ok_both, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&ok_both, "CHIE", 1, FAKE_TYPE_HEX, 0);
    ClotSmcContext okb_ctx;
    clot_smc_init(&okb_ctx, fake_smc_ops(&ok_both));
    CHECK_INT(clot_smc_probe_tahoe(&okb_ctx, 27), 1);
    CHECK_INT(
        clot_smc_apply_tahoe(&okb_ctx, 27, CLOT_INTENT_DISCHARGE, 30, 85),
        CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&ok_both, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&ok_both, "CHIE"), 1);
    CHECK_INT(ok_both.write_log_count, 2);
    CHECK_INT(okb_ctx.reset_count, 2);
}

static void test_helper_m4_chie_only(void) {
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
    NotifyRecorder notify;
    memset(&notify, 0, sizeof(notify));
    VerifyState verify;
    verify.allow = 1;
    verify.calls = 0;

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    ctx.verify_peer = fake_verify;
    ctx.verify_peer_ctx = &verify;
    ctx.post_notification = fake_notify;
    ctx.post_notification_ctx = &notify;

    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"tahoe"] intValue], 1);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);

    int writes_before = smc.write_log_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @80},
                  reply),
              CLOT_HELPER_ERR_UNSUPPORTED);
    CHECK_INT(smc.write_log_count, writes_before);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_DISCHARGE),
                    @"target": @30,
                    @"current_soc": @85},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), -1);
    CHECK_INT(ctx.smc.reset_count, 1);
    CHECK_INT(smc.write_log_count, writes_before + 1);
    CHECK(smc.write_log[smc.write_log_count - 1] == fake_key("CHIE"));

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT(ctx.smc.reset_count, 0);

    // Replacement helper (empty reset table) on CHIE-only active hardware.
    FakeSmcState active_smc;
    memset(&active_smc, 0, sizeof(active_smc));
    fake_smc_add(&active_smc, "CHIE", 1, FAKE_TYPE_HEX, 1);
    ClotHelperContext rctx;
    clot_helper_context_init_with_ops(&rctx, fake_smc_ops(&active_smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    rctx.verify_peer = fake_verify;
    rctx.verify_peer_ctx = &verify;
    rctx.post_notification = fake_notify;
    rctx.post_notification_ctx = &notify;
    CHECK_INT(rctx.smc.reset_count, 0);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &rctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT(rctx.discharge_restore_failed, 1);
    CHECK_INT(active_smc.write_log_count, 0);

    FakeSmcKey *active_chie = fake_smc_find(&active_smc, fake_key("CHIE"));
    CHECK(active_chie != NULL);
    if (active_chie) {
        active_chie->bytes[0] = 0;
    }
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &rctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT(rctx.discharge_restore_failed, 0);
    CHECK_INT(active_smc.write_log_count, 0);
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

    // Auto readback accepts the active hardware LED state (Auto, Off, Green,
    // Amber) that AppleSMC substitutes for 0x00, and rejects any other byte
    // or a readback failure.
    const uint8_t auto_states[] = {0x00, 0x01, 0x03, 0x04};
    size_t ai = 0;
    while (ai < sizeof(auto_states) / sizeof(auto_states[0])) {
        FakeSmcState auto_st;
        memset(&auto_st, 0, sizeof(auto_st));
        fake_smc_add(&auto_st, "ACLC", 1, FAKE_TYPE_UI8, 0x03);
        auto_st.aclc_auto_readback_set = 1;
        auto_st.aclc_auto_readback_byte = auto_states[ai];
        ClotSmcContext auto_ctx;
        clot_smc_init(&auto_ctx, fake_smc_ops(&auto_st));
        CHECK_INT(clot_smc_set_magsafe_led(&auto_ctx, CLOT_LED_AUTO),
                  CLOT_SMC_OK);
        CHECK_INT(fake_smc_byte(&auto_st, "ACLC"), auto_states[ai]);
        CHECK_INT(auto_ctx.reset_count, 1);
        CHECK_INT(auto_st.write_log_count, 1);
        CHECK(auto_st.write_log[0] == fake_key("ACLC"));
        ai += 1;
    }

    FakeSmcState auto_invalid;
    memset(&auto_invalid, 0, sizeof(auto_invalid));
    fake_smc_add(&auto_invalid, "ACLC", 1, FAKE_TYPE_UI8, 0x03);
    auto_invalid.aclc_auto_readback_set = 1;
    auto_invalid.aclc_auto_readback_byte = 0xFF;
    ClotSmcContext invalid_ctx;
    clot_smc_init(&invalid_ctx, fake_smc_ops(&auto_invalid));
    CHECK_INT(clot_smc_set_magsafe_led(&invalid_ctx, CLOT_LED_AUTO),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(fake_smc_byte(&auto_invalid, "ACLC"), 0xFF);
    CHECK_INT(invalid_ctx.reset_count, 1);

    FakeSmcState auto_read_fail;
    memset(&auto_read_fail, 0, sizeof(auto_read_fail));
    fake_smc_add(&auto_read_fail, "ACLC", 1, FAKE_TYPE_UI8, 0x03);
    auto_read_fail.fail_read_after_write_key_set = 1;
    auto_read_fail.fail_read_after_write_key = fake_key("ACLC");
    ClotSmcContext readfail_ctx;
    clot_smc_init(&readfail_ctx, fake_smc_ops(&auto_read_fail));
    CHECK_INT(clot_smc_set_magsafe_led(&readfail_ctx, CLOT_LED_AUTO),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(readfail_ctx.reset_count, 1);

    // Explicit colors still require exact readback verification.
    const int explicit_modes[] = {CLOT_LED_GREEN, CLOT_LED_AMBER,
                                  CLOT_LED_OFF};
    const uint8_t explicit_bytes[] = {0x03, 0x04, 0x01};
    size_t ei = 0;
    while (ei < sizeof(explicit_modes) / sizeof(explicit_modes[0])) {
        FakeSmcState exact;
        memset(&exact, 0, sizeof(exact));
        fake_smc_add(&exact, "ACLC", 1, FAKE_TYPE_UI8, 0x00);
        ClotSmcContext exact_ctx;
        clot_smc_init(&exact_ctx, fake_smc_ops(&exact));
        CHECK_INT(clot_smc_set_magsafe_led(&exact_ctx, explicit_modes[ei]),
                  CLOT_SMC_OK);
        CHECK_INT(fake_smc_byte(&exact, "ACLC"), explicit_bytes[ei]);

        FakeSmcState mismatch;
        memset(&mismatch, 0, sizeof(mismatch));
        fake_smc_add(&mismatch, "ACLC", 1, FAKE_TYPE_UI8, 0x00);
        mismatch.corrupt_write_key_set = 1;
        mismatch.corrupt_write_key = fake_key("ACLC");
        ClotSmcContext mismatch_ctx;
        clot_smc_init(&mismatch_ctx, fake_smc_ops(&mismatch));
        CHECK_INT(clot_smc_set_magsafe_led(&mismatch_ctx, explicit_modes[ei]),
                  CLOT_SMC_ERR_UNCERTAIN);
        CHECK_INT(mismatch_ctx.reset_count, 1);
        ei += 1;
    }

    // Reset restores ACLC to system Auto (0x00) rather than the stale
    // captured color, and accepts the active hardware readback AppleSMC
    // reports (Amber 0x04 or Green 0x03).
    const uint8_t reset_states[] = {0x04, 0x03};
    size_t ri = 0;
    while (ri < sizeof(reset_states) / sizeof(reset_states[0])) {
        FakeSmcState reset_st;
        memset(&reset_st, 0, sizeof(reset_st));
        fake_smc_add(&reset_st, "ACLC", 1, FAKE_TYPE_UI8, 0x03);
        ClotSmcContext reset_ctx;
        clot_smc_init(&reset_ctx, fake_smc_ops(&reset_st));
        CHECK_INT(clot_smc_set_magsafe_led(&reset_ctx, CLOT_LED_AMBER),
                  CLOT_SMC_OK);
        CHECK_INT(reset_ctx.reset_count, 1);
        reset_st.aclc_auto_readback_set = 1;
        reset_st.aclc_auto_readback_byte = reset_states[ri];
        CHECK_INT(clot_smc_restore_all(&reset_ctx), CLOT_SMC_OK);
        CHECK_INT(fake_smc_byte(&reset_st, "ACLC"), reset_states[ri]);
        CHECK_INT(reset_ctx.reset_count, 0);
        ri += 1;
    }

    FakeSmcState reset_invalid;
    memset(&reset_invalid, 0, sizeof(reset_invalid));
    fake_smc_add(&reset_invalid, "ACLC", 1, FAKE_TYPE_UI8, 0x03);
    ClotSmcContext reset_invalid_ctx;
    clot_smc_init(&reset_invalid_ctx, fake_smc_ops(&reset_invalid));
    CHECK_INT(clot_smc_set_magsafe_led(&reset_invalid_ctx, CLOT_LED_GREEN),
              CLOT_SMC_OK);
    reset_invalid.aclc_auto_readback_set = 1;
    reset_invalid.aclc_auto_readback_byte = 0xFF;
    CHECK_INT(clot_smc_restore_all(&reset_invalid_ctx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(reset_invalid_ctx.reset_count, 1);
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

    // Out-of-range values are rejected before any write; no silent clamping.
    int writes_before_invalid = st.write_count;
    int removes_before_invalid = st.remove_count;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_DISCHARGE, 150, 90),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, -5, 90),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 0, 90),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_DISCHARGE, 0, 90),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_HOLD, 0, 0),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_HOLD, -1, 50),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 80, -1),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 80, 101),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_OFF, -1, 0),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_OFF, 101, 0),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);
    CHECK_INT(st.write_count, writes_before_invalid);
    CHECK_INT(st.remove_count, removes_before_invalid);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 78);

    // Off removes isManuallyChargeLimited and sets MCLFeatureState = 0.
    int removes_before = st.remove_count;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_OFF, 0, 0),
              CLOT_PREFS_OK);
    CHECK_INT(st.remove_count, removes_before + 1);
    CHECK_INT(fake_prefs_has(&st, "isManuallyChargeLimited"), 0);
    CHECK_INT(fake_prefs_int(&st, "MCLFeatureState"), 0);
    // Off removes isManuallyChargeLimited: strict read_mcl reports missing,
    // while presence-aware read reports explicit MCLFeatureState == 0.
    CHECK_INT(clot_prefs_read_mcl(&ctx, &enabled, &limit, &feature),
              CLOT_PREFS_ERR_MISSING);
    int enabled_present = -1;
    int limit_present = -1;
    int feature_present = -1;
    CHECK_INT(clot_prefs_read_mcl_ex(&ctx, &enabled, &limit, &feature,
                                     &enabled_present, &limit_present,
                                     &feature_present),
              CLOT_PREFS_OK);
    CHECK_INT(enabled_present, 0);
    CHECK_INT(limit_present, 1);
    CHECK_INT(feature_present, 1);
    CHECK_INT(feature, 0);
    CHECK_INT(clot_prefs_probe(&ctx), 1);

    // Retry-then-pass: first readback attempt (3 reads) is stale, the second
    // attempt sees the written values.
    st.stale_reads = 3;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 85, 80),
              CLOT_PREFS_OK);
    CHECK_INT(st.stale_reads, 0);
    CHECK_INT(fake_prefs_int(&st, "mclLimitValue"), 85);
    CHECK_INT(fake_prefs_int(&st, "isManuallyChargeLimited"), 1);

    // Fail after three readback attempts (9 reads): uncertain.
    st.stale_reads = 100;
    CHECK_INT(clot_prefs_apply_mcl(&ctx, CLOT_INTENT_CHARGE, 85, 80),
              CLOT_PREFS_ERR_UNCERTAIN);
    CHECK_INT(st.stale_reads, 91);

    // Invalid intent.
    CHECK_INT(clot_prefs_apply_mcl(&ctx, 99, 80, 80),
              CLOT_PREFS_ERR_INVALID_ARGUMENT);

    // Missing keys are distinguished from valid zero values.
    NSMutableDictionary *empty = [NSMutableDictionary dictionary];
    FakePrefsState empty_st;
    memset(&empty_st, 0, sizeof(empty_st));
    empty_st.dict = (__bridge void *)empty;
    ClotPrefsContext empty_ctx;
    clot_prefs_init(&empty_ctx, fake_prefs_ops(&empty_st));
    CHECK_INT(clot_prefs_read_mcl(&empty_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_ERR_MISSING);
    CHECK_INT(clot_prefs_read_mcl_ex(&empty_ctx, &enabled, &limit, &feature,
                                     &enabled_present, &limit_present,
                                     &feature_present),
              CLOT_PREFS_OK);
    CHECK_INT(enabled_present, 0);
    CHECK_INT(limit_present, 0);
    CHECK_INT(feature_present, 0);
    CHECK_INT(clot_prefs_probe(&empty_ctx), 0);

    // A single present zero-valued key is valid and probes available.
    empty[@"MCLFeatureState"] = @0;
    CHECK_INT(clot_prefs_probe(&empty_ctx), 1);
    CHECK_INT(clot_prefs_read_mcl(&empty_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_ERR_MISSING);
    CHECK_INT(clot_prefs_read_mcl_ex(&empty_ctx, &enabled, &limit, &feature,
                                     &enabled_present, &limit_present,
                                     &feature_present),
              CLOT_PREFS_OK);
    CHECK_INT(feature_present, 1);
    CHECK_INT(feature, 0);

    // All three keys present as valid zeros decodes without MISSING.
    NSMutableDictionary *zeros = [NSMutableDictionary dictionary];
    zeros[@"isManuallyChargeLimited"] = @NO;
    zeros[@"mclLimitValue"] = @0;
    zeros[@"MCLFeatureState"] = @0;
    FakePrefsState zeros_st;
    memset(&zeros_st, 0, sizeof(zeros_st));
    zeros_st.dict = (__bridge void *)zeros;
    ClotPrefsContext zeros_ctx;
    clot_prefs_init(&zeros_ctx, fake_prefs_ops(&zeros_st));
    CHECK_INT(clot_prefs_read_mcl(&zeros_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_OK);
    CHECK_INT(enabled, 0);
    CHECK_INT(limit, 0);
    CHECK_INT(feature, 0);
    CHECK_INT(clot_prefs_probe(&zeros_ctx), 1);

    // Wrong type fails both strict read and probe.
    empty[@"mclLimitValue"] = @"not-a-number";
    CHECK_INT(clot_prefs_read_mcl(&empty_ctx, &enabled, &limit, &feature),
              CLOT_PREFS_ERR_TYPE);
    CHECK_INT(clot_prefs_probe(&empty_ctx), 0);

    // Off readback must not accept an all-NULL read as success.
    NSMutableDictionary *off_dict = [NSMutableDictionary dictionary];
    FakePrefsState off_st;
    memset(&off_st, 0, sizeof(off_st));
    off_st.dict = (__bridge void *)off_dict;
    off_st.force_null_reads = 1;
    ClotPrefsContext off_ctx;
    clot_prefs_init(&off_ctx, fake_prefs_ops(&off_st));
    CHECK_INT(clot_prefs_apply_mcl(&off_ctx, CLOT_INTENT_OFF, 0, 0),
              CLOT_PREFS_ERR_UNCERTAIN);

    // Failure of a later key write after an earlier mutation is
    // PARTIAL_MUTATION.
    NSMutableDictionary *pm_dict = [NSMutableDictionary dictionary];
    FakePrefsState pm_st;
    memset(&pm_st, 0, sizeof(pm_st));
    pm_st.dict = (__bridge void *)pm_dict;
    pm_st.fail_write_key_set = 1;
    snprintf(pm_st.fail_write_key, sizeof(pm_st.fail_write_key),
             "mclLimitValue");
    ClotPrefsContext pm_ctx;
    clot_prefs_init(&pm_ctx, fake_prefs_ops(&pm_st));
    CHECK_INT(clot_prefs_apply_mcl(&pm_ctx, CLOT_INTENT_CHARGE, 80, 50),
              CLOT_PREFS_ERR_PARTIAL_MUTATION);
    CHECK_INT(fake_prefs_int(&pm_st, "isManuallyChargeLimited"), 1);
    CHECK_INT(fake_prefs_has(&pm_st, "mclLimitValue"), 0);

    // Off path: failure after removing isManuallyChargeLimited is
    // PARTIAL_MUTATION.
    NSMutableDictionary *offpm_dict = [NSMutableDictionary dictionary];
    offpm_dict[@"isManuallyChargeLimited"] = @YES;
    FakePrefsState offpm_st;
    memset(&offpm_st, 0, sizeof(offpm_st));
    offpm_st.dict = (__bridge void *)offpm_dict;
    offpm_st.fail_write_key_set = 1;
    snprintf(offpm_st.fail_write_key, sizeof(offpm_st.fail_write_key),
             "MCLFeatureState");
    ClotPrefsContext offpm_ctx;
    clot_prefs_init(&offpm_ctx, fake_prefs_ops(&offpm_st));
    CHECK_INT(clot_prefs_apply_mcl(&offpm_ctx, CLOT_INTENT_OFF, 0, 0),
              CLOT_PREFS_ERR_PARTIAL_MUTATION);
    CHECK_INT(fake_prefs_has(&offpm_st, "isManuallyChargeLimited"), 0);

    // Failure of the first write is reported directly, not as partial.
    NSMutableDictionary *fw_dict = [NSMutableDictionary dictionary];
    FakePrefsState fw_st;
    memset(&fw_st, 0, sizeof(fw_st));
    fw_st.dict = (__bridge void *)fw_dict;
    fw_st.fail_write_key_set = 1;
    snprintf(fw_st.fail_write_key, sizeof(fw_st.fail_write_key),
             "isManuallyChargeLimited");
    ClotPrefsContext fw_ctx;
    clot_prefs_init(&fw_ctx, fake_prefs_ops(&fw_st));
    CHECK_INT(clot_prefs_apply_mcl(&fw_ctx, CLOT_INTENT_CHARGE, 80, 50),
              CLOT_PREFS_ERR_WRITE);
    CHECK_INT(fake_prefs_has(&fw_st, "isManuallyChargeLimited"), 0);
    CHECK_INT(fake_prefs_has(&fw_st, "mclLimitValue"), 0);

    // Synchronize failure after writes is UNCERTAIN.
    NSMutableDictionary *sync_dict = [NSMutableDictionary dictionary];
    FakePrefsState sync_st;
    memset(&sync_st, 0, sizeof(sync_st));
    sync_st.dict = (__bridge void *)sync_dict;
    sync_st.fail_synchronize = 1;
    ClotPrefsContext sync_ctx;
    clot_prefs_init(&sync_ctx, fake_prefs_ops(&sync_st));
    CHECK_INT(clot_prefs_apply_mcl(&sync_ctx, CLOT_INTENT_CHARGE, 80, 50),
              CLOT_PREFS_ERR_UNCERTAIN);
    CHECK_INT(fake_prefs_int(&sync_st, "mclLimitValue"), 80);
    CHECK_INT(fake_prefs_int(&sync_st, "MCLFeatureState"), 1);
}

static void test_sleep_driver(void) {
    FakeSleepState st;
    memset(&st, 0, sizeof(st));
    ClotSleepContext ctx;
    clot_sleep_init(&ctx, fake_sleep_ops(&st));

    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);

    // Idle-only mode holds only the idle assertion, never system sleep.
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1, 0), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);
    CHECK_INT(clot_sleep_idle_held(&ctx), 1);
    CHECK_INT(st.create_count, 1);
    CHECK_INT(st.active_count, 1);

    // Re-applying does not create duplicate assertions.
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1, 0), CLOT_SLEEP_OK);
    CHECK_INT(st.create_count, 1);

    // Switching to system-only releases the idle assertion.
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 0, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(st.release_count, 1);
    CHECK_INT(st.active_count, 1);

    // Both assertions.
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx), 1);
    CHECK_INT(st.create_count, 3);
    CHECK_INT(st.active_count, 2);

    CHECK_INT(clot_sleep_restore_all(&ctx), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);
    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(st.release_count, 3);
    CHECK_INT(st.active_count, 0);

    CHECK_INT(clot_sleep_restore_all(&ctx), CLOT_SLEEP_OK);
    CHECK_INT(st.release_count, 3);

    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_set_policy(&ctx, 1, 0, 0), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_idle_held(&ctx), 0);
    CHECK_INT(clot_sleep_system_held(&ctx), 0);
    CHECK_INT(st.active_count, 0);

    // Rollback: second assertion creation fails; newly acquired system
    // assertion must be released immediately.
    FakeSleepState rollback;
    memset(&rollback, 0, sizeof(rollback));
    rollback.fail_create_at_call = 2;
    ClotSleepContext rctx;
    clot_sleep_init(&rctx, fake_sleep_ops(&rollback));
    CHECK_INT(clot_sleep_set_policy(&rctx, 0, 1, 1),
              CLOT_SLEEP_ERR_CREATE);
    CHECK_INT(clot_sleep_system_held(&rctx), 0);
    CHECK_INT(clot_sleep_idle_held(&rctx), 0);
    CHECK_INT(rollback.active_count, 0);
    CHECK_INT(rollback.release_count, 1);

    // Binary flags must be exactly 0 or 1 before any assertion is touched.
    int creates_before_invalid = st.create_count;
    int releases_before_invalid = st.release_count;
    CHECK_INT(clot_sleep_set_policy(&ctx, -1, 0, 0),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 2, 0, 0),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, -1, 0),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 2, 0),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 0, -1),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 0, 2),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(clot_sleep_set_policy(&ctx, 0, 1, 2),
              CLOT_SLEEP_ERR_INVALID_ARGUMENT);
    CHECK_INT(st.create_count, creates_before_invalid);
    CHECK_INT(st.release_count, releases_before_invalid);

    // Rollback does not release an assertion that was already held before
    // this call.
    FakeSleepState preexisting;
    memset(&preexisting, 0, sizeof(preexisting));
    ClotSleepContext pctx;
    clot_sleep_init(&pctx, fake_sleep_ops(&preexisting));
    CHECK_INT(clot_sleep_set_policy(&pctx, 0, 0, 1), CLOT_SLEEP_OK);
    CHECK_INT(clot_sleep_system_held(&pctx), 1);
    preexisting.fail_create_at_call = preexisting.create_count + 1;
    CHECK_INT(clot_sleep_set_policy(&pctx, 0, 1, 1),
              CLOT_SLEEP_ERR_CREATE);
    CHECK_INT(clot_sleep_system_held(&pctx), 1);
    CHECK_INT(clot_sleep_idle_held(&pctx), 0);
    CHECK_INT(preexisting.release_count, 0);
    CHECK_INT(preexisting.active_count, 1);
}

static void test_peer_validation(void) {
    const char *app = CLOT_PRO_HELPER_APP_BUNDLE_ID;
    const char *helper_path =
        "/Applications/Clot Pro.app/Contents/MacOS/ClotProHelper";
    const char *client_path =
        "/Applications/Clot Pro.app/Contents/MacOS/Clot";

    // Team-signed helper (helper_is_adhoc == 0): client Team ID must be
    // present and identical.
    CHECK_INT(clot_helper_peer_authorized(app, "TEAM1", "TEAM1", 0, 1,
                                          NULL, NULL),
              1);
    CHECK_INT(clot_helper_peer_authorized(app, "TEAM2", "TEAM1", 0, 1,
                                          NULL, NULL),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, NULL, "TEAM1", 0, 1, NULL,
                                          NULL),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "TEAM1", 0, 1, NULL,
                                          NULL),
              0);
    // Signed helper with missing/empty helper Team ID must fail closed even
    // when a matching sibling path is supplied (never downgrade to ad-hoc).
    CHECK_INT(clot_helper_peer_authorized(app, "TEAM1", NULL, 0, 1,
                                          client_path, helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "TEAM1", "", 0, 1,
                                          client_path, helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 0, 1, client_path,
                                          helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, NULL, NULL, 0, 1, client_path,
                                          helper_path),
              0);
    // Invalid signature always fails.
    CHECK_INT(clot_helper_peer_authorized(app, "TEAM1", "TEAM1", 0, 0,
                                          NULL, NULL),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 0, client_path,
                                          helper_path),
              0);

    // Ad-hoc helper (helper_is_adhoc == 1, empty team): exact sibling
    // executable inside the same bundle.
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, client_path,
                                          helper_path),
              1);
    CHECK_INT(clot_helper_peer_authorized(app, NULL, NULL, 1, 1, client_path,
                                          helper_path),
              1);
    // Contradictory ad-hoc state with a helper Team ID fails closed.
    CHECK_INT(clot_helper_peer_authorized(app, "", "TEAM1", 1, 1,
                                          client_path, helper_path),
              0);
    // Rejects ad-hoc binary with matching identifier elsewhere.
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, "/tmp/evil",
                                          helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(
                  app, "", "", 1, 1,
                  "/Applications/Other.app/Contents/MacOS/Clot",
                  helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, "",
                                          helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, client_path,
                                          ""),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, NULL, NULL),
              0);
    CHECK_INT(clot_helper_peer_authorized(app, "", "", 1, 1, client_path,
                                          "/Contents/MacOS/ClotProHelper"),
              0);
    // Identifier mismatch fails for both modes.
    CHECK_INT(clot_helper_peer_authorized("com.evil.app", "TEAM1", "TEAM1",
                                          0, 1, NULL, NULL),
              0);
    CHECK_INT(clot_helper_peer_authorized("com.evil.app", "", "", 1, 1,
                                          client_path, helper_path),
              0);
    CHECK_INT(clot_helper_peer_authorized(NULL, "TEAM1", "TEAM1", 0, 1,
                                          NULL, NULL),
              0);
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

    // Sleep policy dispatch: idle-only when prevent_system is omitted.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"set_sleep_policy",
                    @"allow_sleep": @0,
                    @"prevent_idle": @1},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(clot_sleep_system_held(&ctx.sleep), 0);
    CHECK_INT(clot_sleep_idle_held(&ctx.sleep), 1);

    // Explicit prevent_system adds the system assertion.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"set_sleep_policy",
                    @"allow_sleep": @0,
                    @"prevent_idle": @1,
                    @"prevent_system": @1},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(clot_sleep_system_held(&ctx.sleep), 1);
    CHECK_INT(clot_sleep_idle_held(&ctx.sleep), 1);

    // Reset restores SMC, releases sleep and posts the Darwin notification.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT([reply[@"restore_failed"] intValue], 0);
    CHECK_INT(ctx.restore_failed, 0);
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
    // Floating-point and out-of-int-range NSNumber arguments are rejected.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"apply_goldengate", @"intent": @85.5},
                  reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(5000000000LL)},
                  reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"apply_tahoe", @"intent": @85.0},
                  reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
}

static void test_protocol_constants(void) {
    CHECK_INT(CLOT_PRO_HELPER_VERSION, 2);
    CHECK_INT(CLOT_HELPER_ERR_PARTIAL_MUTATION, -20);
    CHECK_INT(CLOT_HELPER_ERR_UNCERTAIN, -21);
    CHECK_INT(CLOT_HELPER_ERR_RESTORE_FAILED, -22);
    CHECK_INT(CLOT_HELPER_ERR_BUSY, -23);
    CHECK(strcmp(CLOT_XPC_OP_RELEASE_DISCHARGE, "release_discharge") == 0);
    CHECK(strcmp(CLOT_XPC_KEY_MUTATED, "mutated") == 0);
    CHECK(strcmp(CLOT_XPC_KEY_PREVENT_SYSTEM, "prevent_system") == 0);
    CHECK(strcmp(CLOT_XPC_KEY_RESTORE_FAILED, "restore_failed") == 0);
}

static void test_smc_key_format_validation(void) {
    uint32_t ui8 = fake_key("ui8 ");
    uint32_t ui16 = fake_key("ui16");
    uint32_t ui32 = fake_key("ui32");
    uint32_t hex = fake_key("hex_");
    uint32_t flag = fake_key("flag");

    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui16, 2), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), hex, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), hex, 2), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui32, 4), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), flag, 1), 0);
    // Contradictory (type, size) pairs are rejected.
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui8, 2), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui16, 1), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfE0"), ui8, 2), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfE0"), ui16, 1), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfE0"), ui16, 2), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfF0"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfF0"), hex, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfF0"), flag, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfF0"), ui8, 2), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfF0"), ui16, 1), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CH0B"), flag, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CH0I"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHIE"), hex, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("ACLC"), flag, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("ACLC"), ui8, 2), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("BCLM"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("BUIC"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), ui8, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), hex, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), flag, 1), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), ui32, 4), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), hex, 4), 1);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), ui8, 4), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("CHTE"), ui16, 2), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("ABCD"), ui8, 1), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), 0, 1), 0);
    CHECK_INT(clot_smc_key_format_valid(fake_key("bfD0"), ui8, 0), 0);

    // Probe rejects wrong per-key type/size combinations.
    FakeSmcState bad_gg;
    memset(&bad_gg, 0, sizeof(bad_gg));
    fake_smc_add(&bad_gg, "bfD0", 4, ui8, 100);
    fake_smc_add(&bad_gg, "bfE0", 1, ui8, 50);
    fake_smc_add(&bad_gg, "bfF0", 1, ui8, 0);
    ClotSmcContext gg_ctx;
    clot_smc_init(&gg_ctx, fake_smc_ops(&bad_gg));
    CHECK_INT(clot_smc_probe_goldengate(&gg_ctx), 0);

    FakeSmcState bad_tahoe;
    memset(&bad_tahoe, 0, sizeof(bad_tahoe));
    fake_smc_add(&bad_tahoe, "CH0B", 1, ui8, 0);
    fake_smc_add(&bad_tahoe, "CH0C", 1, ui8, 0);
    fake_smc_add(&bad_tahoe, "CHTE", 2, ui16, 0);
    fake_smc_add(&bad_tahoe, "CH0I", 1, ui8, 0);
    fake_smc_add(&bad_tahoe, "CHIE", 1, ui8, 0);
    ClotSmcContext bt_ctx;
    clot_smc_init(&bt_ctx, fake_smc_ops(&bad_tahoe));
    CHECK_INT(clot_smc_probe_tahoe(&bt_ctx, 26), 0);

    FakeSmcState good_chte4;
    memset(&good_chte4, 0, sizeof(good_chte4));
    fake_smc_add(&good_chte4, "CH0B", 1, ui8, 0);
    fake_smc_add(&good_chte4, "CH0C", 1, ui8, 0);
    fake_smc_add(&good_chte4, "CHTE", 4, ui32, 0);
    fake_smc_add(&good_chte4, "CH0I", 1, ui8, 0);
    fake_smc_add(&good_chte4, "CHIE", 1, ui8, 0);
    ClotSmcContext c4_ctx;
    clot_smc_init(&c4_ctx, fake_smc_ops(&good_chte4));
    CHECK_INT(clot_smc_probe_tahoe(&c4_ctx, 26), 1);
    CHECK_INT(clot_smc_apply_tahoe(&c4_ctx, 26, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_OK);

    // ACLC probe validates format, not just nonempty read.
    FakeSmcState led_ok;
    memset(&led_ok, 0, sizeof(led_ok));
    fake_smc_add(&led_ok, "ACLC", 1, flag, 0);
    ClotSmcContext lok_ctx;
    clot_smc_init(&lok_ctx, fake_smc_ops(&led_ok));
    CHECK_INT(clot_smc_probe_magsafe_led(&lok_ctx), 1);

    FakeSmcState led_bad;
    memset(&led_bad, 0, sizeof(led_bad));
    fake_smc_add(&led_bad, "ACLC", 2, ui8, 0);
    ClotSmcContext lbad_ctx;
    clot_smc_init(&lbad_ctx, fake_smc_ops(&led_bad));
    CHECK_INT(clot_smc_probe_magsafe_led(&lbad_ctx), 0);
    CHECK_INT(clot_smc_set_magsafe_led(&lbad_ctx, CLOT_LED_GREEN),
              CLOT_SMC_ERR_UNSUPPORTED_SIZE);
    CHECK_INT(led_bad.write_log_count, 0);

    // Readback data-type mismatch is an uncertain mutation and keeps the
    // captured entry.
    FakeSmcState type_bad;
    memset(&type_bad, 0, sizeof(type_bad));
    fake_smc_add_goldengate(&type_bad);
    type_bad.corrupt_type_key_set = 1;
    type_bad.corrupt_type_key = fake_key("bfD0");
    type_bad.corrupt_type_value = ui32;
    ClotSmcContext tb_ctx;
    clot_smc_init(&tb_ctx, fake_smc_ops(&type_bad));
    CHECK_INT(clot_smc_apply_goldengate(&tb_ctx, CLOT_INTENT_CHARGE, 90, 80,
                                        70),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(tb_ctx.reset_count, 1);
    CHECK(tb_ctx.reset_entries[0].key == fake_key("bfD0"));
    CHECK_INT(tb_ctx.reset_entries[0].data_type, ui8);

    // Restore verification also requires the captured data type.
    FakeSmcState restore_type;
    memset(&restore_type, 0, sizeof(restore_type));
    fake_smc_add_goldengate(&restore_type);
    ClotSmcContext rt_ctx;
    clot_smc_init(&rt_ctx, fake_smc_ops(&restore_type));
    CHECK_INT(clot_smc_apply_goldengate(&rt_ctx, CLOT_INTENT_CHARGE, 90, 80,
                                        70),
              CLOT_SMC_OK);
    CHECK_INT(rt_ctx.reset_count, 3);
    FakeSmcKey *rt_bfd0 = fake_smc_find(&restore_type, fake_key("bfD0"));
    CHECK(rt_bfd0 != NULL);
    if (rt_bfd0) {
        rt_bfd0->type = ui32;
    }
    CHECK_INT(clot_smc_restore_all(&rt_ctx), CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(rt_ctx.reset_count, 1);
    CHECK(rt_ctx.reset_entries[0].key == fake_key("bfD0"));
    CHECK_INT(rt_ctx.reset_entries[0].data_type, ui8);
}

static void test_smc_partial_and_uncertain_mutations(void) {
    // GoldenGate: second key fails pre-transport format validation after the
    // first succeeded; the first key is rolled back and the result is
    // PARTIAL_MUTATION.
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_goldengate(&st);
    FakeSmcKey *st_bfe0 = fake_smc_find(&st, fake_key("bfE0"));
    CHECK(st_bfe0 != NULL);
    if (st_bfe0) {
        st_bfe0->type = fake_key("ui16");
    }
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_ERR_PARTIAL_MUTATION);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 50);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);
    CHECK_INT(ctx.reset_count, 0);

    // Tahoe: a write returning an SMC status error is uncertain, rolls back
    // earlier keys, and retains the uncertain key's captured entry.
    FakeSmcState tahoe;
    memset(&tahoe, 0, sizeof(tahoe));
    fake_smc_add_tahoe(&tahoe, 1);
    tahoe.fail_write_key_set = 1;
    tahoe.fail_write_key = fake_key("CH0C");
    ClotSmcContext tctx;
    clot_smc_init(&tctx, fake_smc_ops(&tahoe));
    CHECK_INT(clot_smc_apply_tahoe(&tctx, 26, CLOT_INTENT_HOLD, 80, 80),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(fake_smc_byte(&tahoe, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&tahoe, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&tahoe, "CHTE"), 0);
    CHECK_INT(tctx.reset_count, 1);
    CHECK(tctx.reset_entries[0].key == fake_key("CH0C"));
    CHECK_INT(tctx.reset_entries[0].bytes[0], 0);

    // GoldenGate: status-error write failure retains the captured original
    // bytes so recovery can restore the key later.
    FakeSmcState failst;
    memset(&failst, 0, sizeof(failst));
    fake_smc_add_goldengate(&failst);
    failst.fail_write_key_set = 1;
    failst.fail_write_key = fake_key("bfE0");
    ClotSmcContext fctx;
    clot_smc_init(&fctx, fake_smc_ops(&failst));
    CHECK_INT(clot_smc_apply_goldengate(&fctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(fake_smc_byte(&failst, "bfD0"), 100);
    CHECK_INT(fctx.reset_count, 1);
    CHECK(fctx.reset_entries[0].key == fake_key("bfE0"));
    CHECK_INT(fctx.reset_entries[0].bytes[0], 50);
    CHECK_INT(fctx.reset_entries[0].data_type, FAKE_TYPE_UI8);
    failst.fail_write_key_set = 0;
    CHECK_INT(clot_smc_restore_all(&fctx), CLOT_SMC_OK);
    CHECK_INT(fctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&failst, "bfE0"), 50);

    // Write succeeds at transport but readback disagrees: UNCERTAIN.
    FakeSmcState unc;
    memset(&unc, 0, sizeof(unc));
    fake_smc_add_goldengate(&unc);
    unc.corrupt_write_key_set = 1;
    unc.corrupt_write_key = fake_key("bfD0");
    ClotSmcContext uctx;
    clot_smc_init(&uctx, fake_smc_ops(&unc));
    CHECK_INT(clot_smc_apply_goldengate(&uctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(uctx.reset_count, 1);

    // UNCERTAIN on a later key rolls back earlier verified keys and keeps the
    // uncertain key's reset entry.
    FakeSmcState unc2;
    memset(&unc2, 0, sizeof(unc2));
    fake_smc_add_goldengate(&unc2);
    unc2.corrupt_write_key_set = 1;
    unc2.corrupt_write_key = fake_key("bfE0");
    ClotSmcContext u2ctx;
    clot_smc_init(&u2ctx, fake_smc_ops(&unc2));
    CHECK_INT(clot_smc_apply_goldengate(&u2ctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(fake_smc_byte(&unc2, "bfD0"), 100);
    CHECK_INT(u2ctx.reset_count, 1);
}

static void test_smc_restore_failure_retention(void) {
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_goldengate(&st);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));
    CHECK_INT(clot_smc_apply_goldengate(&ctx, CLOT_INTENT_CHARGE, 90, 80, 70),
              CLOT_SMC_OK);
    CHECK_INT(ctx.reset_count, 3);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 90);

    // Write failure retains every entry with original bytes intact.
    st.fail_writes = 1;
    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(ctx.reset_count, 3);
    st.fail_writes = 0;

    // Readback mismatch on one restore retains only that unverified entry.
    st.corrupt_write_key_set = 1;
    st.corrupt_write_key = fake_key("bfD0");
    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(ctx.reset_count, 1);
    CHECK(ctx.reset_entries[0].key == fake_key("bfD0"));
    CHECK_INT(ctx.reset_entries[0].size, 1);
    CHECK_INT(ctx.reset_entries[0].data_type, FAKE_TYPE_UI8);
    CHECK_INT(ctx.reset_entries[0].bytes[0], 100);
    st.corrupt_write_key_set = 0;

    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_OK);
    CHECK_INT(ctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&st, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&st, "bfE0"), 50);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 0);
}

static void test_smc_release_discharge(void) {
    // macOS 27 Tahoe discharge release restores captured keys only; an
    // uncaptured bfF0 stays untouched.
    FakeSmcState st;
    memset(&st, 0, sizeof(st));
    fake_smc_add_tahoe(&st, 0);
    fake_smc_add(&st, "bfF0", 1, FAKE_TYPE_UI8, 1);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&st));
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 27, CLOT_INTENT_DISCHARGE, 70, 90),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 1);
    CHECK_INT(ctx.reset_count, 2);
    CHECK_INT(clot_smc_release_discharge(&ctx), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&st, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&st, "CHIE"), 0);
    CHECK_INT(fake_smc_byte(&st, "bfF0"), 1);
    CHECK_INT(ctx.reset_count, 0);

    // GoldenGate-only run: captured bfF0 is restored, uncaptured Tahoe
    // discharge keys stay untouched and are never written.
    FakeSmcState gg;
    memset(&gg, 0, sizeof(gg));
    fake_smc_add_goldengate(&gg);
    fake_smc_add(&gg, "CH0I", 1, FAKE_TYPE_UI8, 1);
    fake_smc_add(&gg, "CHIE", 1, FAKE_TYPE_UI8, 1);
    ClotSmcContext gctx;
    clot_smc_init(&gctx, fake_smc_ops(&gg));
    CHECK_INT(clot_smc_apply_goldengate(&gctx, CLOT_INTENT_DISCHARGE, 0, 90,
                                        0),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&gg, "bfF0"), 1);
    int gg_writes_before = gg.write_log_count;
    CHECK_INT(clot_smc_release_discharge(&gctx), CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&gg, "bfF0"), 0);
    CHECK_INT(fake_smc_byte(&gg, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&gg, "CHIE"), 1);
    CHECK_INT(gg.write_log_count, gg_writes_before + 1);
    CHECK(gg.write_log[gg.write_log_count - 1] == fake_key("bfF0"));
    CHECK_INT(gctx.reset_count, 2);
    int found_bfF0 = 0;
    size_t i = 0;
    while (i < gctx.reset_count) {
        if (gctx.reset_entries[i].key == fake_key("bfF0")) {
            found_bfF0 = 1;
        }
        i += 1;
    }
    CHECK_INT(found_bfF0, 0);

    // Present but uncaptured discharge keys: a replacement helper with an
    // empty reset table must read the hardware and refuse to confirm release
    // while discharge is still active, with zero writes.
    FakeSmcState nc;
    memset(&nc, 0, sizeof(nc));
    fake_smc_add(&nc, "CH0I", 1, FAKE_TYPE_UI8, 1);
    fake_smc_add(&nc, "CHIE", 1, FAKE_TYPE_UI8, 1);
    ClotSmcContext nctx;
    clot_smc_init(&nctx, fake_smc_ops(&nc));
    CHECK_INT(clot_smc_release_discharge(&nctx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(fake_smc_byte(&nc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&nc, "CHIE"), 1);
    CHECK_INT(nc.write_log_count, 0);
    CHECK(nc.call_count > 0);
    CHECK_INT(nctx.reset_count, 0);
}

static void test_smc_release_discharge_empty_reset(void) {
    // Hardware confirmed inactive: CH0I=0, CHIE=0 and read-only verification
    // succeeds with zero writes.
    FakeSmcState inactive;
    memset(&inactive, 0, sizeof(inactive));
    fake_smc_add(&inactive, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&inactive, "CHIE", 1, FAKE_TYPE_UI8, 0);
    ClotSmcContext ictx;
    clot_smc_init(&ictx, fake_smc_ops(&inactive));
    CHECK_INT(clot_smc_release_discharge(&ictx), CLOT_SMC_OK);
    CHECK_INT(inactive.write_log_count, 0);
    CHECK(inactive.call_count > 0);
    CHECK_INT(ictx.reset_count, 0);

    // GoldenGate bfF0=0 only: Tahoe keys absent (0x84) are skipped, bfF0=0
    // confirms inactive with zero writes.
    FakeSmcState bff0_zero;
    memset(&bff0_zero, 0, sizeof(bff0_zero));
    fake_smc_add(&bff0_zero, "bfF0", 1, FAKE_TYPE_UI8, 0);
    ClotSmcContext zctx;
    clot_smc_init(&zctx, fake_smc_ops(&bff0_zero));
    CHECK_INT(clot_smc_release_discharge(&zctx), CLOT_SMC_OK);
    CHECK_INT(bff0_zero.write_log_count, 0);
    CHECK(bff0_zero.call_count > 0);

    // GoldenGate bfF0=1 only: uncaptured discharge still active.
    FakeSmcState bff0_active;
    memset(&bff0_active, 0, sizeof(bff0_active));
    fake_smc_add(&bff0_active, "bfF0", 1, FAKE_TYPE_UI8, 1);
    ClotSmcContext actx;
    clot_smc_init(&actx, fake_smc_ops(&bff0_active));
    CHECK_INT(clot_smc_release_discharge(&actx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(bff0_active.write_log_count, 0);
    CHECK(bff0_active.call_count > 0);

    // No discharge keys present at all (0x84 for all three): cannot establish
    // restoration evidence.
    FakeSmcState none;
    memset(&none, 0, sizeof(none));
    fake_smc_add(&none, "bfD0", 1, FAKE_TYPE_UI8, 100);
    ClotSmcContext none_ctx;
    clot_smc_init(&none_ctx, fake_smc_ops(&none));
    CHECK_INT(clot_smc_release_discharge(&none_ctx),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(none.write_log_count, 0);
    CHECK(none.call_count > 0);

    // Read/SMC error on an empty reset table is uncertain, never success.
    FakeSmcState read_err;
    memset(&read_err, 0, sizeof(read_err));
    fake_smc_add(&read_err, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&read_err, "CHIE", 1, FAKE_TYPE_UI8, 0);
    read_err.fail_reads = 1;
    ClotSmcContext ectx;
    clot_smc_init(&ectx, fake_smc_ops(&read_err));
    CHECK_INT(clot_smc_release_discharge(&ectx),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(read_err.write_log_count, 0);
    CHECK(read_err.call_count > 0);

    // Unexpected key metadata on an empty reset table is uncertain.
    FakeSmcState bad_format;
    memset(&bad_format, 0, sizeof(bad_format));
    fake_smc_add(&bad_format, "CH0I", 2, FAKE_TYPE_UI8, 0);
    ClotSmcContext fctx;
    clot_smc_init(&fctx, fake_smc_ops(&bad_format));
    CHECK_INT(clot_smc_release_discharge(&fctx),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(bad_format.write_log_count, 0);

    // Open failure on an empty reset table is uncertain, never the raw open
    // error.
    FakeSmcState open_fail;
    memset(&open_fail, 0, sizeof(open_fail));
    fake_smc_add(&open_fail, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&open_fail, "CHIE", 1, FAKE_TYPE_UI8, 0);
    open_fail.fail_open = 1;
    ClotSmcContext ofctx;
    clot_smc_init(&ofctx, fake_smc_ops(&open_fail));
    CHECK_INT(clot_smc_release_discharge(&ofctx),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(open_fail.write_log_count, 0);

    // 0x84 on READ_BYTES after READ_KEY_INFO succeeded is a contradictory
    // response, not an absent key: read_raw reports RESULT and release
    // verification reports UNCERTAIN instead of skipping the present key.
    FakeSmcState read_bytes_absent;
    memset(&read_bytes_absent, 0, sizeof(read_bytes_absent));
    fake_smc_add(&read_bytes_absent, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&read_bytes_absent, "CHIE", 1, FAKE_TYPE_UI8, 0);
    read_bytes_absent.read_bytes_not_found_key_set = 1;
    read_bytes_absent.read_bytes_not_found_key = fake_key("CH0I");
    ClotSmcContext rbctx;
    clot_smc_init(&rbctx, fake_smc_ops(&read_bytes_absent));
    uint8_t rb_buf[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t rb_size = 0;
    uint32_t rb_type = 0;
    CHECK_INT(clot_smc_read_raw(&rbctx, fake_key("CH0I"), rb_buf,
                                &rb_size, &rb_type),
              CLOT_SMC_ERR_RESULT);
    clot_smc_close(&rbctx);
    ClotSmcContext rbctx2;
    clot_smc_init(&rbctx2, fake_smc_ops(&read_bytes_absent));
    CHECK_INT(clot_smc_release_discharge(&rbctx2),
              CLOT_SMC_ERR_UNCERTAIN);
    CHECK_INT(read_bytes_absent.write_log_count, 0);

    // Positive evidence of active discharge takes priority over a subsequent
    // key read/format failure.
    FakeSmcState mixed;
    memset(&mixed, 0, sizeof(mixed));
    fake_smc_add(&mixed, "CH0I", 1, FAKE_TYPE_UI8, 1);
    fake_smc_add(&mixed, "CHIE", 2, FAKE_TYPE_UI8, 0);
    ClotSmcContext mctx;
    clot_smc_init(&mctx, fake_smc_ops(&mixed));
    CHECK_INT(clot_smc_release_discharge(&mctx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(mixed.write_log_count, 0);

    // Same priority when the later key fails READ_BYTES after key info.
    FakeSmcState mixed_read;
    memset(&mixed_read, 0, sizeof(mixed_read));
    fake_smc_add(&mixed_read, "CH0I", 1, FAKE_TYPE_UI8, 1);
    fake_smc_add(&mixed_read, "CHIE", 1, FAKE_TYPE_UI8, 0);
    mixed_read.read_bytes_not_found_key_set = 1;
    mixed_read.read_bytes_not_found_key = fake_key("CHIE");
    ClotSmcContext mrctx;
    clot_smc_init(&mrctx, fake_smc_ops(&mixed_read));
    CHECK_INT(clot_smc_release_discharge(&mrctx),
              CLOT_SMC_ERR_RESTORE_FAILED);
    CHECK_INT(mixed_read.write_log_count, 0);
}

static void test_helper_replacement_release_discharge(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_goldengate(&smc);
    fake_smc_add_tahoe(&smc, 1);
    FakeSmcKey *ch0i = fake_smc_find(&smc, fake_key("CH0I"));
    FakeSmcKey *chie = fake_smc_find(&smc, fake_key("CHIE"));
    CHECK(ch0i != NULL);
    CHECK(chie != NULL);
    if (ch0i) {
        ch0i->bytes[0] = 1;
    }
    if (chie) {
        chie->bytes[0] = 1;
    }

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    CHECK_INT(ctx.smc.reset_count, 0);

    // Replacement helper with an empty reset table sees active hardware
    // discharge: release must fail with -22 and set restore_failed.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.discharge_restore_failed, 1);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(smc.write_log_count, 0);

    // Subsequent normal writes are blocked with -22 and zero writes.
    int writes_before = smc.write_log_count;
    int prefs_writes_before = prefs.write_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50,
                    @"sailing_lower": @50},
                  reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(smc.write_log_count, writes_before);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_preferences",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50},
                  reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT(prefs.write_count, prefs_writes_before);
    CHECK_INT(smc.write_log_count, writes_before);

    // Reset on the replacement helper must not clear restore_failed while
    // hardware discharge keys remain non-zero.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"},
                                         reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.discharge_restore_failed, 1);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(smc.write_log_count, writes_before);

    // Once hardware discharge keys are independently read as zero, reset
    // clears the block without writing anything.
    if (ch0i) {
        ch0i->bytes[0] = 0;
    }
    if (chie) {
        chie->bytes[0] = 0;
    }
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"},
                                         reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"restore_failed"] intValue], 0);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(smc.write_log_count, writes_before);
}

static void test_helper_replacement_same_helper_recovery(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_goldengate(&smc);
    fake_smc_add_tahoe(&smc, 1);
    FakeSmcKey *ch0i = fake_smc_find(&smc, fake_key("CH0I"));
    FakeSmcKey *chie = fake_smc_find(&smc, fake_key("CHIE"));
    CHECK(ch0i != NULL);
    CHECK(chie != NULL);
    if (ch0i) {
        ch0i->bytes[0] = 1;
    }
    if (chie) {
        chie->bytes[0] = 1;
    }

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"isManuallyChargeLimited"] = @YES;
    dict[@"mclLimitValue"] = @80;
    dict[@"MCLFeatureState"] = @1;
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    CHECK_INT(ctx.smc.reset_count, 0);

    // Replacement Helper #2 sees active hardware discharge: release fails
    // with -22 and sets only the discharge-restore block.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.discharge_restore_failed, 1);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(smc.write_log_count, 0);

    // Normal write on the same helper is rejected with -22 and zero writes.
    int writes_before = smc.write_log_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50,
                    @"sailing_lower": @50},
                  reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(smc.write_log_count, writes_before);

    // Hardware clears; a verified retry on the SAME helper succeeds without
    // restore_failed=1 and then accepts a normal write.
    if (ch0i) {
        ch0i->bytes[0] = 0;
    }
    if (chie) {
        chie->bytes[0] = 0;
    }
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK([reply[@"restore_failed"] isEqual:@1] == NO);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(smc.write_log_count, writes_before);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50,
                    @"sailing_lower": @50},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 80);
    CHECK(smc.write_log_count > writes_before);
}

static void test_helper_preserves_unrelated_restore_failed(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_goldengate(&smc);
    fake_smc_add(&smc, "CH0B", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&smc, "CHIE", 1, FAKE_TYPE_UI8, 0);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Capture and mutate a non-discharge key (CH0B).
    uint8_t one = 1;
    CHECK_INT(clot_smc_write_raw(&ctx.smc, fake_key("CH0B"), &one, 1),
              CLOT_SMC_OK);
    clot_smc_close(&ctx.smc);
    CHECK_INT(ctx.smc.reset_count, 1);
    CHECK(ctx.smc.reset_entries[0].key == fake_key("CH0B"));

    // Reset restore of CH0B fails readback verification.
    smc.corrupt_write_key_set = 1;
    smc.corrupt_write_key = fake_key("CH0B");
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"},
                                         reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT(ctx.restore_failed, 1);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.smc.reset_count, 1);
    smc.corrupt_write_key_set = 0;

    // A verified release_discharge succeeds but must preserve the unrelated
    // restore_failed block and still reject normal writes.
    int writes_before = smc.write_log_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_OK);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.restore_failed, 1);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT(smc.write_log_count, writes_before);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50,
                    @"sailing_lower": @50},
                  reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(smc.write_log_count, writes_before);

    // Reset restores CH0B and clears the block.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"},
                                         reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"restore_failed"] intValue], 0);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT(ctx.smc.reset_count, 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 0);
}

static void test_helper_release_discharge_uncertain_and_priority(void) {
    // Open failure on an empty reset table maps to helper -21.
    FakeSmcState open_fail;
    memset(&open_fail, 0, sizeof(open_fail));
    fake_smc_add(&open_fail, "CH0I", 1, FAKE_TYPE_UI8, 0);
    fake_smc_add(&open_fail, "CHIE", 1, FAKE_TYPE_UI8, 0);
    open_fail.fail_open = 1;

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&open_fail),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT(CLOT_HELPER_ERR_UNCERTAIN, -21);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(ctx.discharge_restore_failed, 0);
    CHECK_INT(open_fail.write_log_count, 0);

    // Mixed active key + subsequent format failure returns RESTORE_FAILED and
    // sets discharge_restore_failed on the helper.
    FakeSmcState mixed;
    memset(&mixed, 0, sizeof(mixed));
    fake_smc_add(&mixed, "CH0I", 1, FAKE_TYPE_UI8, 1);
    fake_smc_add(&mixed, "CHIE", 2, FAKE_TYPE_UI8, 0);
    ClotHelperContext mctx;
    clot_helper_context_init_with_ops(&mctx, fake_smc_ops(&mixed),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 27);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &mctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(mctx.discharge_restore_failed, 1);
    CHECK_INT(mctx.restore_failed, 0);
    CHECK_INT(mixed.write_log_count, 0);
}

static void test_helper_mutation_and_restore_errors(void) {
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

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    ctx.post_notification = fake_notify;
    ctx.post_notification_ctx = &notify;
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Partial mutation (pre-transport validation failure after the first
    // key was written) maps to -20 with mutated=1.
    FakeSmcKey *smc_bfe0 = fake_smc_find(&smc, fake_key("bfE0"));
    CHECK(smc_bfe0 != NULL);
    if (smc_bfe0) {
        smc_bfe0->type = fake_key("ui16");
    }
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @85,
                    @"current_soc": @70,
                    @"sailing_lower": @75},
                  reply),
              CLOT_HELPER_ERR_PARTIAL_MUTATION);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_PARTIAL_MUTATION);
    CHECK_INT([reply[@"mutated"] intValue], 1);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 100);
    if (smc_bfe0) {
        smc_bfe0->type = FAKE_TYPE_UI8;
    }

    // Uncertain SMC mutation (readback mismatch) maps to -21 with mutated=1.
    smc.corrupt_write_key_set = 1;
    smc.corrupt_write_key = fake_key("bfD0");
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @85,
                    @"current_soc": @70,
                    @"sailing_lower": @75},
                  reply),
              CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"mutated"] intValue], 1);
    smc.corrupt_write_key_set = 0;
    CHECK_INT(clot_helper_reset(&ctx), CLOT_HELPER_OK);
    CHECK_INT(ctx.restore_failed, 0);

    // SMC status-error write failure is uncertain and maps to -21 with
    // mutated=1, with the captured entry retained for recovery.
    smc.fail_write_key_set = 1;
    smc.fail_write_key = fake_key("bfE0");
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @85,
                    @"current_soc": @70,
                    @"sailing_lower": @75},
                  reply),
              CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"mutated"] intValue], 1);
    CHECK_INT(ctx.smc.reset_count, 1);
    CHECK(ctx.smc.reset_entries[0].key == fake_key("bfE0"));
    smc.fail_write_key_set = 0;
    CHECK_INT(clot_helper_reset(&ctx), CLOT_HELPER_OK);
    CHECK_INT(ctx.smc.reset_count, 0);

    // Cause a restore failure, then verify normal writes are blocked until a
    // reset succeeds.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_tahoe",
                    @"intent": @(CLOT_INTENT_HOLD),
                    @"target": @80,
                    @"current_soc": @80},
                  reply),
              CLOT_HELPER_OK);
    smc.fail_writes = 1;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"}, reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(ctx.restore_failed, 1);
    CHECK_INT(ctx.smc.reset_count > 0, 1);

    int writes_before = smc.write_log_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_goldengate",
                    @"intent": @(CLOT_INTENT_OFF),
                    @"target": @0,
                    @"current_soc": @0,
                    @"sailing_lower": @0},
                  reply),
              CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_RESTORE_FAILED);
    CHECK_INT([reply[@"restore_failed"] intValue], 1);
    CHECK_INT(smc.write_log_count, writes_before);

    // Successful reset clears the block.
    smc.fail_writes = 0;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"reset"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"restore_failed"] intValue], 0);
    CHECK_INT(ctx.restore_failed, 0);
    CHECK_INT(ctx.smc.reset_count, 0);

    // release_discharge op works on macOS 27.
    ctx.macos_major = 27;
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
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx, @{@"op": @"release_discharge"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    CHECK_INT([reply[@"mutated"] intValue], 0);
}

static void test_preferences_probe_dispatch(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_goldengate(&smc);
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // All MCL keys absent: handshake must report preferences unavailable.
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"preferences"] intValue], 0);

    // A single valid zero-valued key makes preferences available.
    dict[@"MCLFeatureState"] = @0;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"preferences"] intValue], 1);

    // Wrong type fails closed.
    dict[@"mclLimitValue"] = @"bad";
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"handshake"}, reply),
              CLOT_HELPER_OK);
    CHECK_INT([reply[@"preferences"] intValue], 0);

    // read_preferences on all-missing returns preferences error.
    [dict removeAllObjects];
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, @{@"op": @"read_preferences"},
                                         reply),
              CLOT_HELPER_ERR_PREFERENCES);
}

static void test_helper_request_numeric_validation(void) {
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
    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Malformed/float/out-of-range optional fields must be rejected before
    // any SMC, preferences or sleep driver mutation.
    NSArray *bad_targets = @[
        @85.5, @"85", @(5000000000LL),
        @(0xFFFFFFFFFFFFFFFFULL), @YES
    ];
    for (id bad in bad_targets) {
        int writes_before = smc.write_log_count;
        int calls_before = smc.call_count;
        int prefs_writes_before = prefs.write_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"apply_goldengate",
                        @"intent" : @(CLOT_INTENT_CHARGE),
                        @"target" : bad,
                        @"current_soc" : @70,
                        @"sailing_lower" : @75},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT([reply[@"error"] intValue],
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"apply_goldengate",
                        @"intent" : @(CLOT_INTENT_CHARGE),
                        @"target" : @85,
                        @"current_soc" : bad,
                        @"sailing_lower" : @75},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"apply_goldengate",
                        @"intent" : @(CLOT_INTENT_CHARGE),
                        @"target" : @85,
                        @"current_soc" : @70,
                        @"sailing_lower" : bad},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"apply_tahoe",
                        @"intent" : @(CLOT_INTENT_HOLD),
                        @"target" : bad,
                        @"current_soc" : @80},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"apply_preferences",
                        @"intent" : @(CLOT_INTENT_CHARGE),
                        @"target" : @80,
                        @"current_soc" : bad},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(prefs.write_count, prefs_writes_before);
    }

    NSArray *bad_sleep_values = @[@1.0, @"1", @(5000000000LL), @YES];
    for (id bad in bad_sleep_values) {
        int creates_before = sleep.create_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_sleep_policy",
                        @"allow_sleep" : @0,
                        @"prevent_idle" : @1,
                        @"prevent_system" : bad},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(sleep.create_count, creates_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_sleep_policy",
                        @"allow_sleep" : @0,
                        @"prevent_idle" : bad,
                        @"prevent_system" : @0},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(sleep.create_count, creates_before);
    }
}

static void test_preferences_helper_error_mapping(void) {
    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    FakePrefsState prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.dict = (__bridge void *)dict;
    FakeSleepState sleep;
    memset(&sleep, 0, sizeof(sleep));
    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Partial preferences mutation maps to -20 with mutated=1.
    prefs.fail_write_key_set = 1;
    snprintf(prefs.fail_write_key, sizeof(prefs.fail_write_key),
             "mclLimitValue");
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_preferences",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50},
                  reply),
              CLOT_HELPER_ERR_PARTIAL_MUTATION);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_PARTIAL_MUTATION);
    CHECK_INT([reply[@"mutated"] intValue], 1);
    prefs.fail_write_key_set = 0;

    // Uncertain preferences mutation (synchronize failure) maps to -21 with
    // mutated=1.
    prefs.fail_synchronize = 1;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op": @"apply_preferences",
                    @"intent": @(CLOT_INTENT_CHARGE),
                    @"target": @80,
                    @"current_soc": @50},
                  reply),
              CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"error"] intValue], CLOT_HELPER_ERR_UNCERTAIN);
    CHECK_INT([reply[@"mutated"] intValue], 1);
    prefs.fail_synchronize = 0;
}

static void test_helper_domain_validation(void) {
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

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // set_sleep_policy binary flags: only 0/1 accepted; invalid values never
    // create or release an assertion.
    NSArray *bad_sleep_flags = @[@(-1), @2];
    for (NSNumber *bad in bad_sleep_flags) {
        int creates_before = sleep.create_count;
        int releases_before = sleep.release_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_sleep_policy",
                        @"allow_sleep" : bad,
                        @"prevent_idle" : @0,
                        @"prevent_system" : @0},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT([reply[@"error"] intValue],
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(sleep.create_count, creates_before);
        CHECK_INT(sleep.release_count, releases_before);

        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_sleep_policy",
                        @"allow_sleep" : @0,
                        @"prevent_idle" : bad,
                        @"prevent_system" : @0},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(sleep.create_count, creates_before);
        CHECK_INT(sleep.release_count, releases_before);

        // prevent_system=2 must never create a system sleep assertion.
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_sleep_policy",
                        @"allow_sleep" : @0,
                        @"prevent_idle" : @0,
                        @"prevent_system" : bad},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(sleep.create_count, creates_before);
        CHECK_INT(sleep.release_count, releases_before);
        CHECK_INT(clot_sleep_system_held(&ctx.sleep), 0);
        CHECK_INT(clot_sleep_idle_held(&ctx.sleep), 0);
    }

    // apply_preferences field-specific domains.
    NSArray *bad_prefs_requests = @[
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @0,
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @101,
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @(-1),
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @0,
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @101,
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_HOLD), @"target" : @0,
          @"current_soc" : @0},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_HOLD), @"target" : @(-1),
          @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @80,
          @"current_soc" : @(-1)},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @80,
          @"current_soc" : @101},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_OFF), @"target" : @(-1),
          @"current_soc" : @0},
        @{@"op" : @"apply_preferences",
          @"intent" : @(CLOT_INTENT_OFF), @"target" : @101,
          @"current_soc" : @0},
        @{@"op" : @"apply_preferences",
          @"intent" : @0, @"target" : @80, @"current_soc" : @50},
        @{@"op" : @"apply_preferences",
          @"intent" : @5, @"target" : @80, @"current_soc" : @50},
    ];
    for (NSDictionary *req in bad_prefs_requests) {
        int writes_before = prefs.write_count;
        int removes_before = prefs.remove_count;
        int sync_before = prefs.sync_count;
        int reads_before = prefs.read_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(&ctx, req, reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT([reply[@"error"] intValue],
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(prefs.write_count, writes_before);
        CHECK_INT(prefs.remove_count, removes_before);
        CHECK_INT(prefs.sync_count, sync_before);
        CHECK_INT(prefs.read_count, reads_before);
    }

    // apply_tahoe domains are validated before the macOS 27 restriction.
    NSArray *bad_tahoe_requests = @[
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @(-1),
          @"current_soc" : @90},
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @101,
          @"current_soc" : @90},
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @70,
          @"current_soc" : @(-1)},
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @70,
          @"current_soc" : @101},
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @0,
          @"current_soc" : @80},
        @{@"op" : @"apply_tahoe",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @101,
          @"current_soc" : @80},
    ];
    int majors[2] = {26, 27};
    for (int mi = 0; mi < 2; mi += 1) {
        ctx.macos_major = majors[mi];
        for (NSDictionary *req in bad_tahoe_requests) {
            int writes_before = smc.write_log_count;
            int calls_before = smc.call_count;
            [reply removeAllObjects];
            CHECK_INT(clot_helper_handle_request(&ctx, req, reply),
                      CLOT_HELPER_ERR_INVALID_ARGUMENT);
            CHECK_INT([reply[@"error"] intValue],
                      CLOT_HELPER_ERR_INVALID_ARGUMENT);
            CHECK_INT(smc.write_log_count, writes_before);
            CHECK_INT(smc.call_count, calls_before);
        }
    }
    ctx.macos_major = 26;

    // apply_goldengate domains.
    NSArray *bad_gg_requests = @[
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @(-1),
          @"current_soc" : @90, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @101,
          @"current_soc" : @90, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @0,
          @"current_soc" : @80, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @101,
          @"current_soc" : @80, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_HOLD), @"target" : @(-1),
          @"current_soc" : @80, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_HOLD), @"target" : @0,
          @"current_soc" : @0, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @85,
          @"current_soc" : @70, @"sailing_lower" : @(-1)},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @85,
          @"current_soc" : @70, @"sailing_lower" : @101},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @85,
          @"current_soc" : @(-1), @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_CHARGE), @"target" : @85,
          @"current_soc" : @101, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_OFF), @"target" : @(-1),
          @"current_soc" : @0, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @(CLOT_INTENT_OFF), @"target" : @101,
          @"current_soc" : @0, @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @0, @"target" : @80, @"current_soc" : @80,
          @"sailing_lower" : @0},
        @{@"op" : @"apply_goldengate",
          @"intent" : @5, @"target" : @80, @"current_soc" : @80,
          @"sailing_lower" : @0},
    ];
    for (NSDictionary *req in bad_gg_requests) {
        int writes_before = smc.write_log_count;
        int calls_before = smc.call_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(&ctx, req, reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT([reply[@"error"] intValue],
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);
    }

    // set_magsafe_led mode domain.
    NSArray *bad_led_modes = @[@(-1), @4];
    for (NSNumber *bad in bad_led_modes) {
        int writes_before = smc.write_log_count;
        int calls_before = smc.call_count;
        [reply removeAllObjects];
        CHECK_INT(clot_helper_handle_request(
                      &ctx,
                      @{@"op" : @"set_magsafe_led", @"led_mode" : bad},
                      reply),
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT([reply[@"error"] intValue],
                  CLOT_HELPER_ERR_INVALID_ARGUMENT);
        CHECK_INT(smc.write_log_count, writes_before);
        CHECK_INT(smc.call_count, calls_before);
    }

    // Valid zero defaults still pass.
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op" : @"apply_goldengate",
                    @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @0,
                    @"current_soc" : @80, @"sailing_lower" : @0},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 100);
    CHECK_INT(fake_smc_byte(&smc, "bfE0"), 5);
    CHECK_INT(fake_smc_byte(&smc, "bfF0"), 1);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op" : @"apply_goldengate",
                    @"intent" : @(CLOT_INTENT_HOLD), @"target" : @0,
                    @"current_soc" : @75, @"sailing_lower" : @0},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "bfD0"), 75);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op" : @"apply_preferences",
                    @"intent" : @(CLOT_INTENT_HOLD), @"target" : @0,
                    @"current_soc" : @78},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_prefs_int(&prefs, "mclLimitValue"), 78);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op" : @"apply_tahoe",
                    @"intent" : @(CLOT_INTENT_DISCHARGE), @"target" : @0,
                    @"current_soc" : @80},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);

    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(
                  &ctx,
                  @{@"op" : @"apply_tahoe",
                    @"intent" : @(CLOT_INTENT_OFF), @"target" : @0,
                    @"current_soc" : @0},
                  reply),
              CLOT_HELPER_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
}

static void test_helper_xpc_conversion(void) {
    // NULL and non-dictionary messages convert to an empty dictionary.
    CHECK_INT([clot_helper_dict_from_xpc(NULL) count], 0);
    xpc_object_t not_dict = xpc_array_create(NULL, 0);
    CHECK_INT([clot_helper_dict_from_xpc(not_dict) count], 0);

    // Supported scalar XPC types convert with their exact types.
    xpc_object_t good = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(good, "op", "apply_goldengate");
    xpc_dictionary_set_int64(good, "intent", CLOT_INTENT_CHARGE);
    xpc_dictionary_set_uint64(good, "u", 7);
    xpc_dictionary_set_bool(good, "b", true);
    xpc_dictionary_set_double(good, "d", 1.5);
    NSDictionary *good_dict = clot_helper_dict_from_xpc(good);
    CHECK([good_dict[@"op"] isEqualToString:@"apply_goldengate"]);
    CHECK_INT([good_dict[@"intent"] intValue], CLOT_INTENT_CHARGE);
    CHECK_INT([good_dict[@"u"] unsignedLongLongValue], 7);
    CHECK_INT([good_dict[@"b"] boolValue], 1);
    CHECK_INT((int)([good_dict[@"d"] doubleValue] * 2.0), 3);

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

    ClotHelperContext ctx;
    clot_helper_context_init_with_ops(&ctx, fake_smc_ops(&smc),
                                      fake_prefs_ops(&prefs),
                                      fake_sleep_ops(&sleep), 26);
    NSMutableDictionary *reply = [NSMutableDictionary dictionary];

    // Data-valued target must be rejected, never treated as absent (0).
    xpc_object_t msg = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(msg, "op", "apply_goldengate");
    xpc_dictionary_set_int64(msg, "intent", CLOT_INTENT_CHARGE);
    xpc_dictionary_set_data(msg, "target", "x", 1);
    xpc_dictionary_set_int64(msg, "current_soc", 70);
    xpc_dictionary_set_int64(msg, "sailing_lower", 75);
    NSDictionary *converted = clot_helper_dict_from_xpc(msg);
    CHECK(converted[@"target"] != nil);
    CHECK([converted[@"target"] isKindOfClass:[NSNull class]]);
    int writes_before = smc.write_log_count;
    int calls_before = smc.call_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(smc.call_count, calls_before);

    // Array-valued sailing_lower must be rejected with zero writes.
    msg = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(msg, "op", "apply_goldengate");
    xpc_dictionary_set_int64(msg, "intent", CLOT_INTENT_CHARGE);
    xpc_dictionary_set_int64(msg, "target", 85);
    xpc_dictionary_set_int64(msg, "current_soc", 70);
    xpc_object_t array_value = xpc_array_create(NULL, 0);
    xpc_dictionary_set_value(msg, "sailing_lower", array_value);
    converted = clot_helper_dict_from_xpc(msg);
    CHECK(converted[@"sailing_lower"] != nil);
    CHECK([converted[@"sailing_lower"] isKindOfClass:[NSNull class]]);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    CHECK_INT(smc.write_log_count, writes_before);
    CHECK_INT(smc.call_count, calls_before);

    // Dictionary-valued prevent_system must not create any assertion.
    msg = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(msg, "op", "set_sleep_policy");
    xpc_dictionary_set_int64(msg, "allow_sleep", 0);
    xpc_dictionary_set_int64(msg, "prevent_idle", 0);
    xpc_object_t dict_value = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_value(msg, "prevent_system", dict_value);
    converted = clot_helper_dict_from_xpc(msg);
    CHECK([converted[@"prevent_system"] isKindOfClass:[NSNull class]]);
    int creates_before = sleep.create_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    CHECK_INT(sleep.create_count, creates_before);

    // Data-valued current_soc on preferences must be rejected before writes.
    msg = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(msg, "op", "apply_preferences");
    xpc_dictionary_set_int64(msg, "intent", CLOT_INTENT_CHARGE);
    xpc_dictionary_set_int64(msg, "target", 80);
    xpc_dictionary_set_data(msg, "current_soc", "x", 1);
    converted = clot_helper_dict_from_xpc(msg);
    int prefs_writes_before = prefs.write_count;
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_ARGUMENT);
    CHECK_INT(prefs.write_count, prefs_writes_before);

    // Non-string op is rejected as an invalid request.
    msg = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_data(msg, "op", "x", 1);
    converted = clot_helper_dict_from_xpc(msg);
    CHECK([converted[@"op"] isKindOfClass:[NSNull class]]);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_REQUEST);

    // Invalid UTF-8 string values are preserved as [NSNull null].
    msg = xpc_dictionary_create(NULL, NULL, 0);
    const char bad_utf8[] = {(char)0xFF, (char)0xFE, 0};
    xpc_dictionary_set_string(msg, "op", bad_utf8);
    converted = clot_helper_dict_from_xpc(msg);
    CHECK([converted[@"op"] isKindOfClass:[NSNull class]]);
    [reply removeAllObjects];
    CHECK_INT(clot_helper_handle_request(&ctx, converted, reply),
              CLOT_HELPER_ERR_INVALID_REQUEST);
}

static void test_tahoe_failsafe_discharge_storage_integration(void) {
    // End-to-end offline regression: real mock Tahoe SMC keys (CHIE/CHTE and
    // companions via the injectable ClotSmcOps vtable) plus real pro_storage.m
    // in a disposable directory under $TMPDIR. Proves a full-disk/fsync
    // failure at release preflight never prevents the fail-safe hardware stop.
    const char *tmp = getenv("TMPDIR");
    if (tmp == NULL || tmp[0] != '/') tmp = "/tmp";
    char root[PATH_MAX];
    int n = snprintf(root, sizeof(root), "%s/clot-tahoe-failsafe.XXXXXX", tmp);
    CHECK(n > 0 && (size_t)n < sizeof(root));
    if (n <= 0 || (size_t)n >= sizeof(root)) return;
    char *app = mkdtemp(root);
    CHECK(app != NULL);
    if (app == NULL) return;
    clot_pro_storage_set_test_dir(app);

    FakeSmcState smc;
    memset(&smc, 0, sizeof(smc));
    fake_smc_add_tahoe(&smc, 1);
    ClotSmcContext ctx;
    clot_smc_init(&ctx, fake_smc_ops(&smc));

    // 1. Activate Tahoe SMC discharge with a durable obligation marker.
    int32_t provisional = -1;
    CHECK_INT(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_NEW,
                                         &provisional), 0);
    CHECK_INT(provisional, 1);
    CHECK_INT(clot_smc_apply_tahoe(&ctx, 26, CLOT_INTENT_DISCHARGE, 30, 60),
              CLOT_SMC_OK);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 1);
    CHECK_INT(clot_pro_recovery_end_tx(1, 0), 0);
    CHECK_INT(clot_pro_recovery_is_pending(), 0);
    CHECK_INT(clot_pro_recovery_discharge_is_pending(), 1);

    // 2. Persistent fsync failure (full disk) makes release preflight fail
    // with a local storage error, not a lock/discharge-obligation conflict.
    clot_pro_storage_set_test_fail_dir_fsync(-1);
    provisional = -1;
    int32_t begin_rc = clot_pro_recovery_begin_tx(
        CLOT_PRO_TX_DISCHARGE_RELEASE, &provisional);
    CHECK(begin_rc < 0);
    CHECK(begin_rc != CLOT_PRO_STORAGE_ERR_CONFLICT);
    CHECK(begin_rc != CLOT_PRO_STORAGE_ERR_DISCHARGE_OBLIGATION);
    CHECK_INT(provisional, 0);
    CHECK_INT(clot_pro_recovery_discharge_is_pending(), 1);

    // The retained .discharge.lock is still held: a child contender sees the
    // live foreign owner and writes nothing.
    int result_pipe[2];
    CHECK(pipe(result_pipe) == 0);
    pid_t pid = fork();
    CHECK(pid >= 0);
    if (pid == 0) {
        (void)close(result_pipe[0]);
        clot_pro_storage_set_test_dir(app);
        int32_t adopt_rc = clot_pro_recovery_discharge_adopt();
        ssize_t wrote = write(result_pipe[1], &adopt_rc, sizeof(adopt_rc));
        (void)wrote;
        (void)close(result_pipe[1]);
        _exit(0);
    }
    (void)close(result_pipe[1]);
    int32_t adopt_rc = -99;
    ssize_t got = read(result_pipe[0], &adopt_rc, sizeof(adopt_rc));
    (void)close(result_pipe[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) &&
          WEXITSTATUS(status) == 0 && got == (ssize_t)sizeof(adopt_rc));
    CHECK_INT(adopt_rc, CLOT_PRO_DISCHARGE_LIVE_FOREIGN);

    // 3. Fail-safe hardware release executes despite storage failure, and the
    // marker clear fails while preserving recovery.discharge.pending on disk.
    CHECK_INT(clot_smc_release_discharge(&ctx), CLOT_SMC_OK);
    // Tahoe discharge flags (CH0I/CHIE) are independently read back cleared.
    CHECK_INT(fake_smc_byte(&smc, "CH0I"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHIE"), 0);
    // Charge-inhibit keys are not discharge flags; they stay captured until
    // the helper's reset_all restores them.
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 1);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 1);
    CHECK_INT(ctx.reset_count, 3);
    CHECK(clot_pro_recovery_discharge_clear() < 0);
    CHECK_INT(clot_pro_recovery_discharge_is_pending(), 1);

    // 4. Storage recovers: a verified release transaction cleans up cleanly.
    clot_pro_storage_set_test_fail_dir_fsync(0);
    provisional = -1;
    CHECK_INT(clot_pro_recovery_begin_tx(CLOT_PRO_TX_DISCHARGE_RELEASE,
                                         &provisional), 0);
    CHECK_INT(provisional, 0);
    CHECK_INT(clot_pro_recovery_discharge_clear(), 0);
    CHECK_INT(clot_pro_recovery_end_tx(1, 0), 0);
    CHECK_INT(clot_pro_recovery_is_pending(), 0);
    CHECK_INT(clot_pro_recovery_discharge_is_pending(), 0);
    CHECK_INT(clot_smc_restore_all(&ctx), CLOT_SMC_OK);
    CHECK_INT(ctx.reset_count, 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0B"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CH0C"), 0);
    CHECK_INT(fake_smc_byte(&smc, "CHTE"), 0);

    clot_pro_storage_set_test_dir(NULL);
    const char *leaves[] = {
        ".storage.lock", ".control.lock", ".discharge.lock",
        "recovery.pending", "recovery.discharge.pending", "history.bin"
    };
    size_t li = 0;
    while (li < sizeof(leaves) / sizeof(leaves[0])) {
        char leaf[PATH_MAX];
        int ln = snprintf(leaf, sizeof(leaf), "%s/%s", app, leaves[li]);
        if (ln > 0 && (size_t)ln < sizeof(leaf)) {
            (void)unlink(leaf);
        }
        li += 1;
    }
    (void)rmdir(app);
}

int main(void) {
    @autoreleasepool {
        test_protocol_constants();
        test_smc_abi_layout();
        test_smc_allowlist();
        test_smc_reset_dictionary();
        test_smc_key_format_validation();
        test_goldengate_backend();
        test_tahoe_backend();
        test_tahoe_hold_release_readback();
        test_tahoe_m4_chie_only();
        test_tahoe_invalid_metadata_preflight();
        test_helper_m4_chie_only();
        test_smc_partial_and_uncertain_mutations();
        test_smc_restore_failure_retention();
        test_smc_release_discharge();
        test_smc_release_discharge_empty_reset();
        test_helper_replacement_release_discharge();
        test_helper_replacement_same_helper_recovery();
        test_helper_preserves_unrelated_restore_failed();
        test_helper_release_discharge_uncertain_and_priority();
        test_magsafe_led();
        test_preferences_driver();
        test_preferences_probe_dispatch();
        test_preferences_helper_error_mapping();
        test_sleep_driver();
        test_peer_validation();
        test_request_dispatch();
        test_helper_mutation_and_restore_errors();
        test_helper_request_numeric_validation();
        test_helper_domain_validation();
        test_helper_xpc_conversion();
        test_tahoe_failsafe_discharge_storage_integration();
    }
    printf("helper tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
