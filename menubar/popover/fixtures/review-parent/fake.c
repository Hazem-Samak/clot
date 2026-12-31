// In-memory fixture world: tasks, marker, clock and delayed callbacks only.
// No filesystem, preferences, process, notification or hardware call.
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#define MAX_TASKS 64
#define TASK_BASE 1000u
#define MAX_LAUNCHES 16

typedef struct {
    bool used;
    bool running;
    bool released;
    int32_t code;
    int64_t reason;
} FakeTask;

typedef struct {
    bool fail;
    int32_t code;
    int64_t reason;
    bool running;
} LaunchConfig;

static FakeTask tasks[MAX_TASKS];
static uint64_t next_task_id;
static uint64_t fake_now;
static bool marker_present;
static bool marker_owned;
static bool clear_fail;
static bool pop_shown;
static LaunchConfig launches[2];
static int32_t launch_kinds[MAX_LAUNCHES];
static uint64_t launch_count;
static uint64_t schedule_count;
static uint64_t scheduled_task;
static uint64_t cancel_count;
static uint64_t update_count;
static uint64_t release_count;
static uint64_t clear1_calls;
static _Alignas(16) unsigned char platform_memory[4096];

static FakeTask *task(uint64_t id) {
    assert(id > TASK_BASE && id <= TASK_BASE + MAX_TASKS);
    FakeTask *t = &tasks[id - TASK_BASE - 1u];
    assert(t->used);
    return t;
}

void fixture_reset(void) {
    memset(tasks, 0, sizeof tasks);
    memset(launch_kinds, 0, sizeof launch_kinds);
    memset(platform_memory, 0, sizeof platform_memory);
    next_task_id = TASK_BASE + 1u;
    fake_now = 0u;
    marker_present = false;
    marker_owned = false;
    clear_fail = false;
    pop_shown = true;
    launches[0].fail = false;
    launches[0].code = 85;
    launches[0].reason = 1;
    launches[0].running = false;
    launches[1].fail = false;
    launches[1].code = 205;
    launches[1].reason = 1;
    launches[1].running = false;
    launch_count = 0u;
    schedule_count = 0u;
    scheduled_task = 0u;
    cancel_count = 0u;
    update_count = 0u;
    release_count = 0u;
    clear1_calls = 0u;
}

void fixture_set_now(uint64_t value) { fake_now = value; }
void fixture_set_marker(bool owned, bool present) {
    marker_owned = owned;
    marker_present = present;
}
void fixture_set_clear_fail(bool fail) { clear_fail = fail; }
bool fixture_marker_present(void) { return marker_present; }
bool fixture_marker_owned(void) { return marker_owned; }
void fixture_set_shown(bool value) { pop_shown = value; }

uint64_t fixture_task_new(int32_t code, int64_t reason, bool running) {
    assert(next_task_id <= TASK_BASE + MAX_TASKS);
    uint64_t id = next_task_id++;
    FakeTask *t = &tasks[id - TASK_BASE - 1u];
    t->used = true;
    t->running = running;
    t->released = false;
    t->code = code;
    t->reason = reason;
    return id;
}

void fixture_task_set(uint64_t id, bool running, int32_t code, int64_t reason) {
    FakeTask *t = task(id);
    assert(!t->released);
    t->running = running;
    t->code = code;
    t->reason = reason;
}

bool fixture_task_released(uint64_t id) {
    FakeTask *t = task(id);
    return t->released;
}

void fixture_set_launch(bool registration, bool fail, int32_t code, int64_t reason, bool running) {
    int kind = registration ? 1 : 0;
    launches[kind].fail = fail;
    launches[kind].code = code;
    launches[kind].reason = reason;
    launches[kind].running = running;
}

uint64_t fixture_launch_count(void) { return launch_count; }
int32_t fixture_launch_kind(uint64_t index) {
    assert(index < MAX_LAUNCHES);
    return index < launch_count ? launch_kinds[index] : -1;
}
uint64_t fixture_schedule_count(void) { return schedule_count; }
uint64_t fixture_scheduled_task(void) { return scheduled_task; }
uint64_t fixture_cancel_count(void) { return cancel_count; }
uint64_t fixture_update_count(void) { return update_count; }
uint64_t fixture_release_count(void) { return release_count; }
uint64_t fixture_clear1_calls(void) { return clear1_calls; }

uint64_t fixture_launch(bool registration) {
    int kind = registration ? 1 : 0;
    assert(launch_count < MAX_LAUNCHES);
    launch_kinds[launch_count++] = kind;
    if (launches[kind].fail) return 0u;
    return fixture_task_new(launches[kind].code, launches[kind].reason, launches[kind].running);
}

void *fixture_platform_ptr(void) { return platform_memory; }

uint64_t fixture_clock(int32_t id) {
    assert(id == 6);
    return fake_now;
}

void fixture_release(uint64_t id) {
    // Small raw Obj values are fixture argument containers, not tasks.
    if (id <= TASK_BASE) return;
    FakeTask *t = task(id);
    assert(!t->released);
    t->released = true;
    release_count += 1u;
}

uint64_t fixture_sel_register(const char *name) {
    assert(name != NULL && strcmp(name, "clotReadFinished:") == 0);
    return 7u;
}

uint64_t fixture_base_class(void) { return 0x10u; }
bool fixture_shown(uint64_t pop) {
    assert(pop != 0u);
    return pop_shown;
}
int64_t fixture_exit_reason(uint64_t id) { return task(id)->reason; }
bool fixture_task_running(uint64_t id) { return task(id)->running; }
int32_t fixture_termination_status(uint64_t id) { return task(id)->code; }

int32_t fixture_review_pending(void) { return marker_present ? 1 : 0; }
int32_t fixture_review_finish(int32_t clear) {
    if (clear == 1) {
        clear1_calls += 1u;
        bool was_owned = marker_owned;
        marker_owned = false;
        if (was_owned && marker_present && !clear_fail) {
            marker_present = false;
            return 1;
        }
        return 0;
    }
    marker_owned = false;
    return 0;
}

void fixture_cancel_timer(uint64_t cls, uint64_t target, uint64_t selector, uint64_t token) {
    assert(cls != 0u && target != 0u && selector == 7u && token != 0u);
    cancel_count += 1u;
}

void fixture_schedule(uint64_t target, uint64_t selector, uint64_t token, double seconds) {
    assert(target != 0u && selector == 7u && token != 0u);
    assert(seconds > 0.0 && seconds < 1.0);
    schedule_count += 1u;
    scheduled_task = token;
}

void fixture_update(void) { update_count += 1u; }
void fixture_noop(void) {}
