#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

static BOOL IsCase(NSString *name) {
    const char *value = getenv("CLOT_TEST_CASE");
    if (value == NULL) {
        return NO;
    }
    NSString *testCase = [NSString stringWithUTF8String:value];
    return testCase != nil && [name isEqualToString:testCase];
}

static NSUInteger proofInitials = 0;
static NSUInteger proofLive = 0;
static NSUInteger proofDeallocs = 0;
static NSUInteger proofSupport = 0;
static NSUInteger proofOptions = 0;
static NSUInteger proofEnabled = 0;
static NSUInteger proofLimits = 0;
static NSUInteger proofForbidden = 0;
static BOOL proofHookRegistered = NO;

static void VerifySavedProofAtExit(void) {
    if (proofInitials != 2 || proofLive != 0 || proofDeallocs != 2 ||
        proofSupport != 2 || proofOptions != 2 || proofEnabled != 2 ||
        proofLimits != 2 || proofForbidden != 0) {
        _exit(99);
    }
}

static void ClearError(NSError **error) {
    if (error != NULL) {
        *error = nil;
    }
}

static void SetError(NSError **error) {
    if (error != NULL) {
        *error = [NSError errorWithDomain:@"ClotTestChargeClientErrorDomain" code:1 userInfo:nil];
    }
}

@interface ClotTestChargeClient : NSObject <ChargeReader> {
    NSUInteger _ordinal;
    BOOL _counted;
}
@end

@implementation ClotTestChargeClient

- (instancetype)initWithClientName:(NSString *)name {
    if (IsCase(@"saved-proof") && !proofHookRegistered) {
        proofHookRegistered = YES;
        atexit(VerifySavedProofAtExit);
    }
    if (IsCase(@"no-client") ||
        (IsCase(@"second-no-client") && proofInitials >= 1) ||
        ![name isEqualToString:@"ClotStatusProbe"]) {
        [self release];
        return nil;
    }
    if (IsCase(@"saved-proof") && proofLive != 0) {
        [self release];
        return nil;
    }
    self = [super init];
    if (self != nil) {
        _ordinal = ++proofInitials;
        _counted = YES;
        proofLive++;
    }
    return self;
}

- (void)dealloc {
    if (_counted) {
        _counted = NO;
        proofLive--;
        proofDeallocs++;
    }
    [super dealloc];
}

- (BOOL)isMCLSupported {
    proofSupport++;
    if (IsCase(@"exception") || (IsCase(@"second-exception") && _ordinal == 2)) {
        [NSException raise:@"TestException" format:@"Synthetic service failure"];
    }
    if (IsCase(@"unsupported") || (IsCase(@"second-unsupported") && _ordinal == 2)) {
        return NO;
    }
    return YES;
}

- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    ClearError(error);
    proofOptions++;
    if (IsCase(@"options-error") || (IsCase(@"second-options-error") && _ordinal == 2)) SetError(error);
    if (IsCase(@"options") || (IsCase(@"second-options") && _ordinal == 2)) {
        return @[ @80, @90, @85, @95, @100 ];
    }
    if (IsCase(@"float") || (IsCase(@"second-float") && _ordinal == 2)) {
        return @[ @80.0, @85, @90, @95, @100 ];
    }
    if (IsCase(@"short")) return @[ @80, @85, @90, @95 ];
    if (IsCase(@"wrong-type")) return @[ @"80", @85, @90, @95, @100 ];
    return @[ @80, @85, @90, @95, @100 ];
}

- (uint8_t)getMCLLimitWithError:(NSError **)error {
    proofLimits++;
    if (IsCase(@"configured-error") ||
        (IsCase(@"second-configured-error") && _ordinal == 2)) {
        SetError(error);
        return 80;
    }
    ClearError(error);
    if (IsCase(@"saved-85")) return 85;
    if (IsCase(@"saved-90")) return 90;
    if (IsCase(@"saved-95")) return 95;
    if (IsCase(@"out-of-range") || (IsCase(@"second-out-of-range") && _ordinal == 2)) return 83;
    uint8_t limit = IsCase(@"full") ? 100 : 80;
    if (IsCase(@"changed")) {
        static uint64_t calls = 0;
        if (++calls > 1) {
            limit = 85;
        }
    }
    if (IsCase(@"second-changed") && _ordinal == 2) {
        limit = 85;
    }
    return limit;
}

- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error {
    ClearError(error);
    proofEnabled++;
    if (IsCase(@"enabled-error") ||
        (IsCase(@"second-enabled-error") && _ordinal == 2)) {
        SetError(error);
        return 1;
    }
    if (IsCase(@"disabled") || (IsCase(@"second-disabled") && _ordinal == 2)) {
        return 0;
    }
    if (IsCase(@"malformed") || (IsCase(@"second-malformed") && _ordinal == 2)) {
        return 2;
    }
    return 1;
}

- (uint64_t)currentChargeLimit:(NSError **)error {
    proofForbidden++;
    if (IsCase(@"saved-proof")) {
        [NSException raise:@"TestException" format:@"Forbidden getter"];
    }
    if (IsCase(@"current-error")) {
        SetError(error);
        return 80;
    }
    ClearError(error);
    if (IsCase(@"different") || IsCase(@"full") || IsCase(@"limit-conflict") || IsCase(@"both") || IsCase(@"ui-denies-full")) {
        return 100;
    }
    if (IsCase(@"zero")) {
        return 0;
    }
    return 80;
}

- (BOOL)smartChargingUIState:(uint64_t *)state
                 chargeLimit:(uint64_t *)limit
    chargingOverrideAllowed:(BOOL *)allowed
                   withError:(NSError **)error {
    proofForbidden++;
    if (IsCase(@"saved-proof")) {
        [NSException raise:@"TestException" format:@"Forbidden getter"];
    }
    if (IsCase(@"ui-error")) {
        SetError(error);
        return NO;
    }
    ClearError(error);
    if (IsCase(@"ui-failed")) {
        return NO;
    }

    uint64_t uiLimit = 80;
    if (IsCase(@"different") || IsCase(@"full") || IsCase(@"ui-denies-full")) {
        uiLimit = 100;
    } else if (IsCase(@"zero")) {
        uiLimit = 0;
    }

    if (state != NULL && !IsCase(@"ui-state-missing")) {
        *state = IsCase(@"unknown") ? 77 : 7;
    }
    if (!IsCase(@"ui-missing") && limit != NULL) {
        *limit = uiLimit;
    }
    if (allowed != NULL && !IsCase(@"ui-allowed-missing")) {
        *allowed = !(IsCase(@"denied") || IsCase(@"ui-denies-full"));
    }
    if (IsCase(@"ui-late-error")) SetError(error);
    return YES;
}

- (BOOL)isOBCEngaged:(BOOL *)engaged
  isMaxChargeLimited:(BOOL *)limited
chargingOverrideAllowed:(BOOL *)allowed
           withError:(NSError **)error {
    proofForbidden++;
    if (IsCase(@"saved-proof")) {
        [NSException raise:@"TestException" format:@"Forbidden getter"];
    }
    if (IsCase(@"flags-error")) {
        SetError(error);
        return NO;
    }
    ClearError(error);
    if (IsCase(@"flags-failed")) {
        return NO;
    }

    if (engaged != NULL && !IsCase(@"engaged-missing")) {
        *engaged = NO;
    }
    if (limited != NULL && !IsCase(@"limited-missing")) {
        *limited = YES;
    }
    if (!IsCase(@"flags-missing") && allowed != NULL) {
        *allowed = !(IsCase(@"denied") || IsCase(@"conflict") || IsCase(@"both"));
    }
    if (IsCase(@"flags-late-error")) SetError(error);
    return YES;
}

@end

@interface ClotTestSavedOnlyClient : NSObject
@end

@implementation ClotTestSavedOnlyClient

- (instancetype)initWithClientName:(NSString *)name {
    if (![name isEqualToString:@"ClotStatusProbe"]) {
        [self release];
        return nil;
    }
    return [super init];
}

- (BOOL)isMCLSupported {
    return YES;
}

- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    ClearError(error);
    return @[ @80, @85, @90, @95, @100 ];
}

- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error {
    ClearError(error);
    return 1;
}

- (uint8_t)getMCLLimitWithError:(NSError **)error {
    ClearError(error);
    return 80;
}

@end
