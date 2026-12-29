#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

static int64_t mask, permission;
static int seen;

void fixture_begin(int64_t enabled, int64_t status) {
    seen = 0;
    mask = enabled;
    permission = status;
}

bool fixture_stored(void) { return true; }
int64_t clot_alert_status(void) { return permission; }

static bool pending(int slot) {
    return (mask & (1 << slot)) && (permission == -1 || permission == -3);
}

void clot_plan_set(int64_t slot, bool enabled, int64_t weekday, int64_t hour,
                   int64_t minute, void *title, void *body) {
    assert(slot >= 0 && slot < 3 && !pending((int)slot));
    int bit = 1 << slot;
    assert(!(seen & bit));
    seen |= bit;
    assert(enabled == ((mask & bit) && (permission == 2 || permission == 3)));
    assert(weekday == 0 && minute == 0);
    if (enabled) {
        const int hours[] = {9, 13, 22};
        assert(hour == hours[slot] && title && body);
    } else {
        assert(!hour && !title && !body);
    }
}

void fixture_finish(void) {
    for (int i = 0; i < 3; i++) assert(!!(seen & (1 << i)) == !pending(i));
}
