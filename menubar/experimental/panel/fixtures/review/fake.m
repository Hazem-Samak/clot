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
    CheckFaults = 16  // five faults at each of five checks
};
static int scenario, inlineReview, registers, checks, cancels, snapshots;
static int picks, confirmations, clients, live, writes;
static bool interrupted;

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "Review fixture failed at %d (scenario %d, popover %d)\n", \
            __LINE__, scenario, inlineReview); \
    exit(1); \
} } while (0)

void fixture_begin(int test, int fromPopover) {
    scenario = test;
    inlineReview = fromPopover;
    registers = checks = cancels = snapshots = 0;
    picks = confirmations = clients = live = writes = 0;
    interrupted = false;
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
    CHECK(registers == 1 && checks >= 1 && !cancels);
    snapshots++;
    return scenario != SourceAtEntry && !(scenario == LostPower && snapshots == 5);
}
uint64_t fixture_clock(int id) {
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
    CHECK(token == 42 && !cancels && checks < 5);
    int step = checks++;
    int expected = step == 0 ? 1 : 0;
    if (scenario >= CheckFaults && (scenario - CheckFaults) / 5 == step) {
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
    if (writes) return (scenario == BadReadback || scenario == BadReadbackCancelError) ? 80 : 85;
    if (confirmations && scenario == ChangedSetting) return 90;
    if (confirmations && scenario == SourceDuringRead) interrupted = true;
    return 80;
}
- (BOOL)setMCLLimit:(uint8_t)value error:(NSError **)error {
    CHECK(!interrupted && checks == 5 && !cancels && snapshots == 5);
    CHECK(value == 85 && confirmations == 1 && clients == 3 - inlineReview);
    CHECK(++writes == 1);
    *error = nil;
    return YES;
}
@end

void fixture_finish(uint8_t code) {
    CHECK(!live && registers == 1);
    bool ambiguous = scenario == BadReadback || scenario == BadReadbackCancelError;
    CHECK(code == (ambiguous ? 1 : 0));
    if (scenario == RegisterError || scenario == InvalidToken) {
        CHECK(!checks && !cancels && !clients && !snapshots && !writes && !confirmations);
        return;
    }
    CHECK(cancels == 1);
    if (scenario >= CheckFaults) {
        int step = (scenario - CheckFaults) / 5;
        CHECK(checks == step + 1 && confirmations == (step >= 3));
    }
    if (scenario == SourceAtEntry) CHECK(snapshots == 1 && !clients && !confirmations);
    if (scenario == SourceDuringReview) CHECK(checks == 4 && interrupted);
    if (scenario == SourceDuringRead) CHECK(checks == 5 && interrupted);
    if (scenario == DeclinedPicker && !inlineReview) CHECK(picks == 1 && !confirmations);
    if (scenario == LateDuringCheck) CHECK(checks == 5);
    if (scenario == LostPower) CHECK(snapshots == 5);
    if (scenario == Success || ambiguous || scenario == CancelError || (scenario == DeclinedPicker && inlineReview)) {
        CHECK(writes == 1 && clients == 4 - inlineReview);
    } else {
        CHECK(!writes);
    }
}
