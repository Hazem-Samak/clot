// Offline handles. Each successful Next transfers one reference, even when
// two results happen to have the same handle. Count references per object.
#include <assert.h>
#include <stdint.h>
#include <string.h>

enum scenario { ONE, NO_DICT, FAILED, NULL_ITER, EMPTY, INVALID, TWO, REPEATED };
enum handle { ITER = 1, FIRST, SECOND };
static uint32_t mode, refs[4], calls;
static unsigned char dict;
static int pending;

enum raw_scenario {
    RAW_VALID = 0,
    RAW_VALID_DESIGN_ONLY,
    RAW_VALID_FULL_ONLY,
    RAW_ROUND_HALF,
    RAW_MISSING_CURRENT,
    RAW_MISSING_MAX,
    RAW_FLOAT_CURRENT,
    RAW_WRONG_TYPE_MAX,
    RAW_ZERO_MAX,
    RAW_NEGATIVE_CURRENT,
    RAW_OVER_MAX,
    RAW_OVER_RANGE,
    RAW_MISSING_SCALE,
    RAW_PERCENT_SCALE,
    RAW_SCALE_TOO_BIG,
    RAW_DESIGN_MISMATCH,
    RAW_FULL_MISMATCH,
    RAW_NOT_INSTALLED,
    RAW_INSTALLED_WRONG_TYPE,
    RAW_INSTALLED_MISSING,
    RAW_DATA_MISSING,
    RAW_DATA_WRONG_TYPE,
    RAW_COUNT
};

// Synthetic CoreFoundation property handles. Their addresses are stable and
// unknown pointers are rejected by type lookup. Each copy increments a refcount
// and each release decrements it so fixture_raw_done catches leaks.
enum prop_role { PROP_DICT = 0, PROP_TRUE = 1, PROP_FALSE = 2, PROP_NUMBER = 3 };
static unsigned char props[4];
static uint32_t prop_refs[4];
static uint32_t raw_mode;

static int prop_index(const void *value) {
    const unsigned char *byte = (const unsigned char *)value;
    if (byte >= props && byte < props + 4) return (int)(byte - props);
    return -1;
}

void fixture_reset(uint32_t scenario) {
    mode = scenario;
    calls = 0;
}

void *fixture_match(const char *name) {
    assert((strcmp(name, "AppleSmartBatteryPack") == 0 ||
            strcmp(name, "AppleSmartBattery") == 0) && !pending);
    if (mode == NO_DICT) return NULL;
    pending = 1;
    return &dict;
}

int32_t IOServiceGetMatchingServices(uint32_t port, void *matching, uint32_t *iterator) {
    assert(port == 0 && matching == &dict && pending && iterator);
    pending = 0;
    if (mode == FAILED) return -1;
    *iterator = mode == NULL_ITER ? 0 : ITER;
    if (*iterator) refs[ITER]++;
    return 0;
}

uint32_t IOIteratorNext(uint32_t iterator) {
    assert(iterator == ITER && refs[ITER] == 1 && calls < 2);
    calls++;
    if (mode == EMPTY) return 0;
    if (calls == 1 || mode == REPEATED) {
        refs[FIRST]++;
        return FIRST;
    }
    if (mode == TWO) {
        refs[SECOND]++;
        return SECOND;
    }
    return 0;
}

int32_t IOIteratorIsValid(uint32_t iterator) {
    assert(iterator == ITER && refs[ITER] == 1);
    return mode != INVALID;
}

void fixture_release(uint32_t object) {
    assert(object >= ITER && object <= SECOND && refs[object] > 0);
    refs[object]--;
}

void fixture_done(void) {
    assert(!pending && !refs[ITER] && !refs[FIRST] && !refs[SECOND]);
    assert(calls == (mode == EMPTY ? 1u : mode == ONE || mode >= INVALID ? 2u : 0u));
}

void fixture_raw_reset(uint32_t scenario) {
    assert(scenario < RAW_COUNT);
    for (int i = 0; i < 4; i++) assert(prop_refs[i] == 0);
    raw_mode = scenario;
}

void fixture_raw_done(void) {
    for (int i = 0; i < 4; i++) assert(prop_refs[i] == 0);
}

void *fixture_copy_property(uint32_t service, const char *key) {
    assert(service == FIRST && key != NULL);
    int role = -1;
    if (strcmp(key, "BatteryInstalled") == 0) {
        if (raw_mode == RAW_NOT_INSTALLED) role = PROP_FALSE;
        else if (raw_mode == RAW_INSTALLED_WRONG_TYPE) role = PROP_NUMBER;
        else if (raw_mode == RAW_INSTALLED_MISSING) return NULL;
        else role = PROP_TRUE;
    } else if (strcmp(key, "BatteryData") == 0) {
        if (raw_mode == RAW_DATA_MISSING) return NULL;
        if (raw_mode == RAW_DATA_WRONG_TYPE) role = PROP_NUMBER;
        else role = PROP_DICT;
    } else {
        assert(0 && "unexpected registry property");
        return NULL;
    }
    assert(prop_refs[role] < 4);
    prop_refs[role]++;
    return &props[role];
}

uint64_t fixture_cf_get_type_id(const void *value) {
    int role = prop_index(value);
    assert(role >= 0);
    if (role == PROP_DICT) return 100;
    if (role == PROP_TRUE || role == PROP_FALSE) return 101;
    assert(role == PROP_NUMBER);
    return 102;
}

uint64_t fixture_cf_dictionary_type_id(void) { return 100; }
uint64_t fixture_cf_boolean_type_id(void) { return 101; }
uint64_t fixture_cf_number_type_id(void) { return 102; }

uint8_t fixture_cf_boolean_get_value(const void *value) {
    int role = prop_index(value);
    assert(role == PROP_TRUE || role == PROP_FALSE);
    return role == PROP_TRUE ? 1u : 0u;
}

void fixture_cf_release(const void *value) {
    int role = prop_index(value);
    assert(role >= 0 && prop_refs[role] > 0);
    prop_refs[role]--;
}

static int raw_key_value(const char *key, int64_t *out) {
    int64_t current = 3850;
    int64_t maximum = 5000;
    int64_t full = 4900;
    int64_t design = 5000;
    int has_current = 1;
    int has_max = 1;
    int has_full = 1;
    int has_design = 1;
    switch (raw_mode) {
    case RAW_VALID: break;
    case RAW_VALID_DESIGN_ONLY: has_full = 0; break;
    case RAW_VALID_FULL_ONLY: has_design = 0; break;
    case RAW_ROUND_HALF: current = 4125; full = 5000; design = 5000; break;
    case RAW_MISSING_CURRENT: has_current = 0; break;
    case RAW_MISSING_MAX: has_max = 0; break;
    case RAW_FLOAT_CURRENT: has_current = 0; break;
    case RAW_WRONG_TYPE_MAX: has_max = 0; break;
    case RAW_ZERO_MAX: maximum = 0; break;
    case RAW_NEGATIVE_CURRENT: current = -1; break;
    case RAW_OVER_MAX: current = 5001; break;
    case RAW_OVER_RANGE: current = 1000001; maximum = 1000001; full = 1000001; design = 1000001; break;
    case RAW_MISSING_SCALE: has_full = 0; has_design = 0; break;
    case RAW_PERCENT_SCALE: current = 80; maximum = 100; full = 5000; design = 5000; break;
    case RAW_SCALE_TOO_BIG: maximum = 50000; full = 5000; design = 5000; break;
    case RAW_DESIGN_MISMATCH: design = 100; break;
    case RAW_FULL_MISMATCH: full = 100; break;
    default: break;
    }
    if (strcmp(key, "AppleRawCurrentCapacity") == 0) {
        if (!has_current) return 0;
        *out = current;
        return 1;
    }
    if (strcmp(key, "AppleRawMaxCapacity") == 0) {
        if (!has_max) return 0;
        *out = maximum;
        return 1;
    }
    if (strcmp(key, "FullChargeCapacity") == 0) {
        if (!has_full) return 0;
        *out = full;
        return 1;
    }
    if (strcmp(key, "DesignCapacity") == 0) {
        if (!has_design) return 0;
        *out = design;
        return 1;
    }
    assert(0 && "unexpected BatteryData key");
    return 0;
}

uint8_t fixture_read_integer(void *data, const char *key, int64_t *out) {
    assert(data == &props[PROP_DICT] && key != NULL && out != NULL);
    assert(prop_refs[PROP_DICT] == 1);
    return (uint8_t)raw_key_value(key, out);
}
