// All state belongs to this fixture process. There is no connection to a
// notification server, power source, settings store or charging service.
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    Success, RegisterError, InvalidToken, Declined, ChangedSetting, BadReadback,
    Expired, CancelError, SourceDuringReview, SourceDuringRead, SourceAtEntry,
    LateAtSetter, LateDuringCheck, DeclinedPicker, LostPower, BadReadbackCancelError,
    CheckFaults = 16,  // five faults at each check; AC has one extra check
    WaitInterrupted = 46, ShortWait, SleepDuringWait, SourceDuringWait, HoldDeadline,
    LockDenied, PowerFirst, PowerSecond, PowerBeforeConfirm, PowerAfterConfirm,
    PowerFinal, SleepAtSetter, StaleFinal, StaleFirst, WrongStart, MissingClock
};
static int scenario, inlineReview, registers, checks, cancels, snapshots;
static int picks, confirmations, clients, live, writes;
static bool interrupted, locked;
static int waits;

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "Review fixture failed at %d (scenario %d, popover %d)\n", \
            __LINE__, scenario, inlineReview); \
    exit(1); \
} } while (0)

void fixture_begin(int test, int fromPopover) {
    CHECK(!locked);
    waits = 0;
    scenario = test;
    inlineReview = fromPopover;
    registers = checks = cancels = snapshots = 0;
    picks = confirmations = clients = live = writes = 0;
    interrupted = false;
}

int fixture_lock(void) {
    CHECK(!locked && !registers);
    if (inlineReview == 2 && scenario == LockDenied) return -1;
    locked = true;
    return 98;
}
void fixture_unlock(int fd) {
    CHECK(fd == 98 && locked && !live);
    locked = false;
}
uint32_t fixture_wait(uint32_t seconds) {
    CHECK(locked && inlineReview == 2 && checks == 2 && !cancels && !confirmations);
    CHECK(seconds == 10 && ++waits == 1 && snapshots == 1 && !live && clients == 1);
    if (scenario == SourceDuringWait) interrupted = true;
    return scenario == WaitInterrupted;
}
int fixture_ac(void) {
    CHECK(locked && inlineReview == 2 && registers == 1 && checks >= 1 && !cancels);
    snapshots++;
    if (scenario >= PowerFirst && scenario <= PowerFinal && scenario == PowerFirst - 1 + snapshots) return 0;
    return scenario != SourceAtEntry && !(scenario == LostPower && snapshots == 5);
}
int fixture_parent(void) { return 7; }
int fixture_pick(void) {
    CHECK(!inlineReview && ++picks == 1);
    return scenario != DeclinedPicker;
}
int fixture_confirm(void) {
    CHECK(++confirmations == 1 && !writes && !live);
    if (scenario == SourceDuringReview) interrupted = true;
    return scenario != Declined;
}
int fixture_battery(void) {
    CHECK(locked && inlineReview != 2 && registers == 1 && checks >= 1 && !cancels);
    snapshots++;
    return scenario != SourceAtEntry && !(scenario == LostPower && snapshots == 5);
}
uint64_t fixture_clock(int id) {
    if (inlineReview == 2) {
        CHECK(id == 6 || id == 8);
        if (scenario == MissingClock && id == 8) return 0;
        if (scenario == SleepAtSetter && clients == 3 && id == 8) return 1;
        if (scenario == StaleFinal && snapshots == 5) return 20000000001ULL;
        if (scenario == StaleFirst && snapshots >= 1 && !waits) return 10000000001ULL;
        if (waits && scenario == ShortWait) return 9900000001ULL;
        if (waits && scenario == SleepDuringWait && id == 8) return 1;
        if (waits && scenario == HoldDeadline) return 30000000001ULL;
        if ((scenario == Expired && confirmations) ||
            (scenario == LateAtSetter && clients == 3) ||
            (scenario == LateDuringCheck && checks == 6)) return 60000000001ULL;
        return waits ? 10000000001ULL : 1;
    }
    CHECK(id == 6);
    if (scenario == LateAtSetter && clients == 3 - inlineReview) return 60000000001ULL;
    if (scenario == LateDuringCheck && checks == 5) return 60000000001ULL;
    return scenario == Expired && confirmations ? 60000000001ULL : 1;
}

uint32_t fixture_register(const char *key, int *token) {
    CHECK(!strcmp(key, "com.apple.system.powersources.source"));
    CHECK(++registers == 1 && !snapshots && !clients && !checks);
    if (scenario == RegisterError) return 1;
    if (scenario != InvalidToken) *token = 42;
    return 0;
}
uint32_t fixture_check(int token, int *out) {
    CHECK(token == 42 && !cancels && checks < 5 + (inlineReview == 2));
    int step = checks++;
    int expected = step == 0 ? 1 : 0;
    if (scenario >= CheckFaults && scenario < WaitInterrupted && (scenario - CheckFaults) / 5 == step) {
        switch ((scenario - CheckFaults) % 5) {
            case 0: return 1;
            case 1: *out = !expected; return 0;
            case 2: return 0; // forgot to fill the out parameter
            case 3: *out = 2; return 0;
            case 4: *out = expected; return 1;
        }
    }
    *out = interrupted ? 1 : expected;
    return 0;
}
uint32_t fixture_cancel(int token) {
    CHECK(token == 42 && ++cancels == 1 && !live);
    return scenario == CancelError || scenario == BadReadbackCancelError;
}

void *fixture_load(const char *path, int mode) {
    CHECK(!strcmp(path, "fixture") && mode == 6);
    return &clients;
}

@interface ClotFixtureReview : NSObject
@end

@implementation ClotFixtureReview
- (instancetype)initWithClientName:(NSString *)name {
    CHECK([name isEqualToString:@"ClotLimitPanel"] && !live);
    self = [super init];
    if (self) { clients++; live++; }
    return self;
}
- (void)dealloc { live--; }
- (BOOL)isMCLSupported { return YES; }
- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    *error = nil;
    return @[@80, @85, @90, @95, @100];
}
- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error { *error = nil; return 1; }
- (uint8_t)getMCLLimitWithError:(NSError **)error {
    *error = nil;
    if (scenario == WrongStart && clients == 1) return 85;
    if (writes) return (scenario == BadReadback || scenario == BadReadbackCancelError) ? 80 : 85;
    if (confirmations && scenario == ChangedSetting) return 90;
    if (confirmations && scenario == SourceDuringRead) interrupted = true;
    return 80;
}
- (BOOL)setMCLLimit:(uint8_t)value error:(NSError **)error {
    CHECK(locked && !interrupted && checks == 5 + (inlineReview == 2) && !cancels && snapshots == 5);
    CHECK(value == 85 && confirmations == 1 && clients == 3 - (inlineReview == 1));
    CHECK(++writes == 1);
    *error = nil;
    return YES;
}
@end

void fixture_finish(uint8_t code) {
    CHECK(!live && !locked);
    if (inlineReview == 2 && scenario == LockDenied) {
        CHECK(!registers && !writes && !confirmations && !clients && !snapshots && !code);
        return;
    }
    CHECK(registers == 1);
    int ac = inlineReview == 2;
    bool ambiguous = scenario == BadReadback || scenario == BadReadbackCancelError;
    CHECK(code == (ambiguous ? 1 : 0));
    if (scenario == RegisterError || scenario == InvalidToken) {
        CHECK(!checks && !cancels && !clients && !snapshots && !writes && !confirmations);
        return;
    }
    CHECK(cancels == 1);
    if (scenario >= CheckFaults && scenario < WaitInterrupted) {
        int step = (scenario - CheckFaults) / 5;
        CHECK(checks == step + 1 && confirmations == (step >= 3 + ac));
    }
    if (scenario == SourceAtEntry) CHECK(snapshots == 1 && clients == ac && !confirmations);
    if (scenario == SourceDuringReview) CHECK(checks == 4 + ac && interrupted);
    if (scenario == SourceDuringRead) CHECK(checks == 5 + ac && interrupted);
    if (scenario == DeclinedPicker && !inlineReview) CHECK(picks == 1 && !confirmations);
    if (scenario == LateDuringCheck) CHECK(checks == 5 + ac);
    if (scenario == LostPower) CHECK(snapshots == 5);
    if (scenario == Success || ambiguous || scenario == CancelError || (scenario == DeclinedPicker && inlineReview)) {
        CHECK(writes == 1 && clients == 4 - (inlineReview == 1));
    } else {
        CHECK(!writes);
    }
}
