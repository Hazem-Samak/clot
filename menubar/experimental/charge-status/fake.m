#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdlib.h>

static BOOL IsCase(NSString *name) {
    const char *value = getenv("CLOT_TEST_CASE");
    if (value == NULL) {
        return NO;
    }
    NSString *testCase = [NSString stringWithUTF8String:value];
    return testCase != nil && [name isEqualToString:testCase];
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

@interface ClotTestChargeClient : NSObject <ChargeReader>
@end

@implementation ClotTestChargeClient

- (instancetype)initWithClientName:(NSString *)name {
    if (IsCase(@"no-client") || ![name isEqualToString:@"ClotStatusProbe"]) {
        [self release];
        return nil;
    }
    return [super init];
}

- (BOOL)isMCLSupported {
    if (IsCase(@"exception")) {
        [NSException raise:@"TestException" format:@"Synthetic service failure"];
    }
    return !IsCase(@"unsupported");
}

- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    ClearError(error);
    if (IsCase(@"options")) {
        return @[ @80, @90, @85, @95, @100 ];
    }
    if (IsCase(@"float")) return @[ @80.0, @85, @90, @95, @100 ];
    if (IsCase(@"short")) return @[ @80, @85, @90, @95 ];
    if (IsCase(@"wrong-type")) return @[ @"80", @85, @90, @95, @100 ];
    return @[ @80, @85, @90, @95, @100 ];
}

- (uint8_t)getMCLLimitWithError:(NSError **)error {
    if (IsCase(@"configured-error")) {
        SetError(error);
        return 80;
    }
    ClearError(error);
    uint8_t limit = IsCase(@"full") ? 100 : 80;
    if (IsCase(@"changed")) {
        static uint64_t calls = 0;
        if (++calls > 1) {
            limit = 85;
        }
    }
    return limit;
}

- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error {
    ClearError(error);
    if (IsCase(@"disabled")) {
        return 0;
    }
    if (IsCase(@"malformed")) {
        return 2;
    }
    return 1;
}

- (uint64_t)currentChargeLimit:(NSError **)error {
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
