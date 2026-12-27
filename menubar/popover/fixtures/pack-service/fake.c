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

void fixture_reset(uint32_t scenario) {
    mode = scenario;
    calls = 0;
}

void *fixture_match(const char *name) {
    assert(strcmp(name, "AppleSmartBatteryPack") == 0 && !pending);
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
