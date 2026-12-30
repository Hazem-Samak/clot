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
    PowerFinal, SleepAtSetter, StaleFinal, StaleFirst, WrongStart, MissingClock,
    SleepAtEntryRead, SleepInConfirmation, SleepFinalRead, LostAwakeTime, AwakeAhead, ZeroStart,
    FullRegisterError, FullBadToken, FullAlias, FullInitialMissing, FullInitialError,
    FullStateError, FullStateMissing, FullStateUnknown, FullStateSet,
    FullAfterConfirmation, FullAtSetter, FullFinalError, FullPulse, FullCheckMissing,
    ExternalInitial, ExternalBeforeSet, ExternalReadback, FullDuringWrite,
    SourceDuringWrite, SleepDuringWrite, PostCheckFailed,
    SecondVerifyBadLimit, SecondVerifyUnsupported, SecondVerifyDisabled,
    SecondVerifyEnabledError, SecondVerifyOptions, SecondVerifyLimitError,
    SecondVerifyInitNil, FirstVerifyUnsupported, FirstVerifyDisabled,
    FirstVerifyEnabledError, FirstVerifyOptions, FirstVerifyLimitError,
    FirstVerifyInitNil, SetterRefused, SetterError
};
_Static_assert(SetterError == 103, "Update the scenario range in main.blood");
static int scenario, inlineReview, registers, checks, cancels, snapshots;
static int picks, confirmations, clients, live, writes, clientAttempts;
static bool interrupted, locked;
static int waits, fullRegistered, fullCancelled, fullChecks, fullStates;
static int notices, lastNotice;

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "Review fixture failed at %d (scenario %d, popover %d)\n", \
            __LINE__, scenario, inlineReview); \
    exit(1); \
} } while (0)

void fixture_begin(int test, int fromPopover) {
    CHECK(!locked);
    fullRegistered = fullCancelled = fullChecks = fullStates = 0;
    waits = 0;
    scenario = test;
    inlineReview = fromPopover;
    registers = checks = cancels = snapshots = 0;
    picks = confirmations = clients = live = writes = clientAttempts = 0;
    notices = 0;
    lastNotice = -1;
    interrupted = false;
}

static int WriterClientNumber(void) { return 3 - (inlineReview == 1); }
static int FirstVerifyClientNumber(void) { return 4 - (inlineReview == 1); }
static int SecondVerifyClientNumber(void) { return 5 - (inlineReview == 1); }

static void SetReviewError(NSError **error) {
    if (error != NULL) {
        *error = [NSError errorWithDomain:@"ClotFixtureReviewError" code:1 userInfo:nil];
    }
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
void fixture_notice(int kind) {
    CHECK(kind >= 0 && kind <= 3);
    notices++;
    lastNotice = kind;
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
    if (scenario == SleepDuringWrite && writes && id == 6) return 12000000001ULL;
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
    CHECK(id == 6 || id == 8);
    if (scenario == ZeroStart && id == 8 && !snapshots) return 0;
    if (scenario == LostAwakeTime && id == 8 && confirmations) return 0;
    if (scenario == AwakeAhead && id == 8 && confirmations) return 50000001ULL;
    if (id == 6 && ((scenario == SleepAtEntryRead && snapshots) ||
        (scenario == SleepInConfirmation && confirmations) ||
        (scenario == SleepFinalRead && clients == 3 - inlineReview))) return 50000001ULL;
    if (scenario == LateAtSetter && clients == 3 - inlineReview) return 60000000001ULL;
    if (scenario == LateDuringCheck && checks == 5) return 60000000001ULL;
    return scenario == Expired && confirmations ? 60000000001ULL : 1;
}

uint32_t fixture_register(const char *key, int *token) {
    if (!strcmp(key, "com.apple.system.powersources.chargingtofulloverride")) {
        CHECK(locked && checks == 1 && !clients && !snapshots && !fullRegistered);
        if (scenario == FullRegisterError) return 1;
        if (scenario == FullBadToken) return 0;
        if (scenario == FullAlias) { *token = 42; return 0; }
        *token = 74;
        fullRegistered++;
        return 0;
    }
    CHECK(!strcmp(key, "com.apple.system.powersources.source"));
    CHECK(++registers == 1 && !snapshots && !clients && !checks);
    if (scenario == RegisterError) return 1;
    if (scenario != InvalidToken) *token = 42;
    return 0;
}
uint32_t fixture_state(int token, uint64_t *out) {
    CHECK(token == 74 && fullRegistered && !fullCancelled && *out == UINT64_MAX);
    CHECK(fullChecks == fullStates+1);
    int step = fullStates++;
    if (scenario == FullStateError) return 1;
    if (scenario == FullStateMissing) return 0;
    *out = (scenario == FullStateUnknown) ? 27 :
        (scenario == FullStateSet || (scenario == FullAfterConfirmation && confirmations) ||
        (scenario == FullAtSetter && confirmations && clients == 3 - (inlineReview == 1)));
    if (scenario == FullFinalError && step == 4) return 1;
    return 0;
}
uint32_t fixture_check(int token, int *out) {
    if (token == 74) {
        CHECK(fullRegistered && !fullCancelled && !cancels && *out == -1);
        int step = fullChecks++;
        if (scenario == FullInitialMissing || (scenario == FullCheckMissing && step == 4)) return 0;
        if (scenario == FullInitialError) return 1;
        *out = !step || (scenario == FullPulse && confirmations) || (scenario == FullDuringWrite && writes);
        return 0;
    }
    CHECK(token == 42 && !cancels && checks < 6 + (inlineReview == 2));
    int step = checks++;
    if (writes && scenario == PostCheckFailed) return 1;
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
    if (token == 74) {
        CHECK(fullRegistered && ++fullCancelled == 1 && !live && locked);
        return 0;
    }
    CHECK(token == 42 && ++cancels == 1 && !live);
    return scenario == CancelError || scenario == BadReadbackCancelError;
}

void *fixture_load(const char *path, int mode) {
    CHECK(!strcmp(path, "fixture") && mode == 6);
    return &clients;
}

@interface ClotFixtureReview : NSObject {
    BOOL _fixtureCounted;
}
@end

@implementation ClotFixtureReview
- (instancetype)initWithClientName:(NSString *)name {
    clientAttempts++;
    CHECK([name isEqualToString:@"ClotLimitPanel"] && !live);
    if (writes && scenario == FirstVerifyInitNil && clientAttempts == FirstVerifyClientNumber()) return nil;
    if (writes && scenario == SecondVerifyInitNil && clientAttempts == SecondVerifyClientNumber()) return nil;
    self = [super init];
    if (self) { _fixtureCounted = YES; clients++; live++; }
    return self;
}
- (void)dealloc { if (_fixtureCounted) live--; }
- (BOOL)isMCLSupported {
    if (writes && clients == FirstVerifyClientNumber() && scenario == FirstVerifyUnsupported) return NO;
    if (writes && clients == SecondVerifyClientNumber() && scenario == SecondVerifyUnsupported) return NO;
    return YES;
}
- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    *error = nil;
    if (writes && clients == FirstVerifyClientNumber() && scenario == FirstVerifyOptions) {
        return @[@85, @80, @90, @95, @100];
    }
    if (writes && clients == SecondVerifyClientNumber() && scenario == SecondVerifyOptions) {
        return @[@80, @85, @90, @95, @99];
    }
    return @[@80, @85, @90, @95, @100];
}
- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error {
    *error = nil;
    if (writes && clients == FirstVerifyClientNumber()) {
        if (scenario == FirstVerifyDisabled) return 0;
        if (scenario == FirstVerifyEnabledError) { SetReviewError(error); return 1; }
    }
    if (writes && clients == SecondVerifyClientNumber()) {
        if (scenario == SecondVerifyDisabled) return 0;
        if (scenario == SecondVerifyEnabledError) { SetReviewError(error); return 1; }
    }
    return 1;
}
- (uint8_t)getMCLLimitWithError:(NSError **)error {
    *error = nil;
    if (writes && clients == FirstVerifyClientNumber()) {
        if (scenario == FirstVerifyLimitError) { SetReviewError(error); return 85; }
    }
    if (writes && clients == SecondVerifyClientNumber()) {
        if (scenario == SecondVerifyLimitError) { SetReviewError(error); return 85; }
        if (scenario == SecondVerifyBadLimit) return 80;
    }
    if (scenario == ExternalInitial || (scenario == ExternalBeforeSet && confirmations) ||
        (scenario == ExternalReadback && writes)) return 75;
    if (scenario == WrongStart && clients == 1) return 85;
    if (writes) return (scenario == BadReadback || scenario == BadReadbackCancelError) ? 80 : 85;
    if (confirmations && scenario == ChangedSetting) return 90;
    if (confirmations && scenario == SourceDuringRead) interrupted = true;
    return 80;
}
- (BOOL)setMCLLimit:(uint8_t)value error:(NSError **)error {
    CHECK(locked && !interrupted && checks == 5 + (inlineReview == 2) && !cancels && snapshots == 5);
    CHECK(fullRegistered && !fullCancelled && fullStates == 5 && fullChecks == 5);
    CHECK(value == 85 && confirmations == 1 && clients == WriterClientNumber());
    CHECK(++writes == 1);
    if (scenario == SourceDuringWrite) interrupted = true;
    *error = nil;
    if (scenario == SetterRefused) return NO;
    if (scenario == SetterError) { SetReviewError(error); return YES; }
    return YES;
}
@end

void fixture_finish(uint8_t code) {
    CHECK(!live && !locked && fullRegistered == fullCancelled);
    if (scenario >= FullRegisterError && scenario <= FullStateSet) CHECK(!snapshots && !clients && !confirmations);
    if (scenario == ExternalInitial) CHECK(!confirmations);
    else if (scenario >= FullAfterConfirmation) CHECK(confirmations == 1);
    if (scenario == FullAtSetter || scenario == FullFinalError || scenario == FullCheckMissing) CHECK(fullChecks == 5);
    if (inlineReview == 2 && scenario == LockDenied) {
        CHECK(!registers && !writes && !confirmations && !clients && !snapshots && !code);
        return;
    }
    CHECK(registers == 1);
    int ac = inlineReview == 2;
    bool ambiguous = scenario == BadReadback || scenario == BadReadbackCancelError || scenario >= ExternalReadback;
    if (scenario == Success) CHECK(fullChecks == 6 && checks == 6 + ac);
    bool verifiedChange = !ambiguous && (scenario == Success || scenario == CancelError ||
                                         (scenario == DeclinedPicker && inlineReview));
    // Held AC keeps 5; popover --review on battery reports 6; the standalone
    // picker stays 0. Unconfirmed remains 1 and cancellation remains 0.
    uint8_t changedCode = ac ? 5 : (inlineReview == 1 ? 6 : 0);
    uint8_t expectedCode = ambiguous ? 1 : (verifiedChange ? changedCode : 0);
    CHECK(code == expectedCode);
    if (verifiedChange) {
        int expectedNotice = ac ? 1 : (inlineReview == 1 ? 2 : 0);
        CHECK(notices == 1 && lastNotice == expectedNotice);
    }
    if (ambiguous) CHECK(notices == 1 && lastNotice == 3);
    if (scenario == Declined) CHECK(!writes && code == 0 && notices == 0);
    if (scenario == DeclinedPicker && !inlineReview) CHECK(!writes && code == 0 && notices == 0);
    if (scenario == RegisterError || scenario == InvalidToken) {
        CHECK(!checks && !cancels && !clients && !snapshots && !writes && !confirmations);
        return;
    }
    CHECK(cancels == 1);
    if (scenario >= CheckFaults && scenario < WaitInterrupted) {
        int step = (scenario - CheckFaults) / 5;
        CHECK(checks == step + 1 && confirmations == (step >= 3 + ac));
    }
    if (scenario == SleepAtEntryRead || scenario == ZeroStart) CHECK(!confirmations);
    if (scenario == SleepInConfirmation || scenario == SleepFinalRead ||
        scenario == LostAwakeTime || scenario == AwakeAhead) CHECK(confirmations == 1);
    if (scenario == SourceAtEntry) CHECK(snapshots == 1 && clients == ac && !confirmations);
    if (scenario == SourceDuringReview) CHECK(checks == 4 + ac && interrupted);
    if (scenario == SourceDuringRead) CHECK(checks == 5 + ac && interrupted);
    if (scenario == DeclinedPicker && !inlineReview) CHECK(picks == 1 && !confirmations);
    if (scenario == LateDuringCheck) CHECK(checks == 5 + ac);
    if (scenario == LostPower) CHECK(snapshots == 5);
    if (scenario == Success || ambiguous || scenario == CancelError || (scenario == DeclinedPicker && inlineReview)) {
        int writer = WriterClientNumber();
        int firstVerify = FirstVerifyClientNumber();
        int secondVerify = SecondVerifyClientNumber();
        int expectedClients = secondVerify;
        if (scenario == SetterRefused || scenario == SetterError ||
            scenario == FirstVerifyInitNil) {
            expectedClients = writer;
        } else if (scenario == SecondVerifyInitNil ||
                   scenario == BadReadback || scenario == BadReadbackCancelError ||
                   scenario == ExternalReadback ||
                   scenario == FirstVerifyUnsupported || scenario == FirstVerifyDisabled ||
                   scenario == FirstVerifyEnabledError || scenario == FirstVerifyOptions ||
                   scenario == FirstVerifyLimitError) {
            expectedClients = firstVerify;
        }
        CHECK(writes == 1 && clients == expectedClients);
    } else {
        CHECK(!writes);
    }
}
