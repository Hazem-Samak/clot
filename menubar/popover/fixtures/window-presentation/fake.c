#include <stdbool.h>
#include <stdint.h>

#define MAX_EVENTS 16
static uint64_t codes[MAX_EVENTS];
static uint64_t arg0s[MAX_EVENTS];
static uint64_t arg1s[MAX_EVENTS];
static uint64_t count;
static bool reduce_motion_result;
static uint64_t null_calls;

static void record(uint64_t code, uint64_t a, uint64_t b) {
    if (count < MAX_EVENTS) {
        codes[count] = code;
        arg0s[count] = a;
        arg1s[count] = b;
    }
    count += 1u;
}

void clot_fixture_reset(void) {
    for (uint64_t i = 0u; i < MAX_EVENTS; i += 1u) {
        codes[i] = 0u;
        arg0s[i] = 0u;
        arg1s[i] = 0u;
    }
    count = 0u;
    reduce_motion_result = false;
    null_calls = 0u;
}

void clot_fixture_set_reduce_motion(bool value) { reduce_motion_result = value; }
uint64_t clot_fixture_event_count(void) { return count; }
uint64_t clot_fixture_event(uint64_t index) { return index < MAX_EVENTS ? codes[index] : 0u; }
uint64_t clot_fixture_arg0(uint64_t index) { return index < MAX_EVENTS ? arg0s[index] : 0u; }
uint64_t clot_fixture_arg1(uint64_t index) { return index < MAX_EVENTS ? arg1s[index] : 0u; }
uint64_t clot_fixture_null_calls(void) { return null_calls; }

uint64_t clot_fixture_workspace_cls(void) {
    record(1u, 0u, 0u);
    return 0x51u;
}

uint64_t clot_fixture_shared_workspace(uint64_t cls) {
    if (cls == 0u) null_calls += 1u;
    record(2u, cls, 0u);
    return 0x52u;
}

bool clot_fixture_reduce_motion(uint64_t workspace) {
    if (workspace == 0u) null_calls += 1u;
    record(3u, workspace, 0u);
    return reduce_motion_result;
}

void clot_fixture_animate(uint64_t pop, bool flag) {
    if (pop == 0u) null_calls += 1u;
    record(4u, pop, flag ? 1u : 0u);
}

void clot_fixture_dismiss(uint64_t pop) {
    if (pop == 0u) null_calls += 1u;
    record(5u, pop, 0u);
}

void clot_fixture_activate(uint64_t app, bool flag) {
    if (app == 0u) null_calls += 1u;
    record(6u, app, flag ? 1u : 0u);
}

void clot_fixture_window_animation(uint64_t window, int64_t behavior) {
    if (window == 0u) null_calls += 1u;
    record(7u, window, (uint64_t)behavior);
}

void clot_fixture_raise_window(uint64_t window, uint64_t sender) {
    if (window == 0u || sender == 0u) null_calls += 1u;
    record(8u, window, sender);
}
