// Standalone research diagnostic, independent of Clot and ClotLimit.
// Default build links a fake. The real client is absent from offline tests.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <unistd.h>
#include <stdint.h>
#include <string.h>

// arm64: BOOL is a one-byte bool, Q is an unsigned 64-bit integer.
// Check the entire signature before constructing a client. No setters.
_Static_assert(sizeof(BOOL) == 1, "Unexpected BOOL width");
@protocol ChargeReader <NSObject>
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray *)availableChargeLimitsWithError:(NSError **)error;
- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (uint64_t)currentChargeLimit:(NSError **)error;
- (BOOL)smartChargingUIState:(uint64_t *)state chargeLimit:(uint64_t *)limit
    chargingOverrideAllowed:(BOOL *)allowed withError:(NSError **)error;
- (BOOL)isOBCEngaged:(BOOL *)engaged isMaxChargeLimited:(BOOL *)limited
    chargingOverrideAllowed:(BOOL *)allowed withError:(NSError **)error;
@end

#if defined(CLOT_READ_POWERUI) && CLOT_READ_POWERUI == 1
#include <dlfcn.h>
#include <sys/sysctl.h>

static BOOL matches(const char *key, const char *expected) {
    char buf[64] = {0};
    size_t size = sizeof buf;
    return sysctlbyname(key, buf, &size, NULL, 0) == 0 &&
           size == strlen(expected) + 1 && !memcmp(buf, expected, size);
}

static Class readerClass(void) {
    if (getuid() == 0 || getuid() != geteuid() ||
        !matches("hw.model", "Mac16,12") || !matches("kern.osversion", "26C62")) return Nil;
    if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI",
                RTLD_NOW | RTLD_LOCAL)) return Nil;
    return objc_getClass("PowerUISmartChargeClient");
}
#else
#include "fake.m"
static Class readerClass(void) {
    if (IsCase(@"missing-methods")) return NSObject.class;
    if (IsCase(@"saved-subset")) return ClotTestSavedOnlyClient.class;
    return ClotTestChargeClient.class;
}
#endif

static BOOL signature(Method method, const char *encoding) {
    const char *actual = method ? method_getTypeEncoding(method) : NULL;
    return actual && !strcmp(actual, encoding);
}

static BOOL supportedStatusABI(Class cls) {
    struct { SEL name; const char *encoding; } reads[] = {
        {@selector(currentChargeLimit:), "Q24@0:8^@16"},
        {@selector(smartChargingUIState:chargeLimit:chargingOverrideAllowed:withError:), "B48@0:8^Q16^Q24^B32^@40"},
        {@selector(isOBCEngaged:isMaxChargeLimited:chargingOverrideAllowed:withError:), "B48@0:8^B16^B24^B32^@40"},
    };
    for (size_t i = 0; i < sizeof reads / sizeof *reads; i++) {
        if (!signature(class_getInstanceMethod(cls, reads[i].name), reads[i].encoding)) return NO;
    }
    return YES;
}

static BOOL supportedSavedABI(Class cls) {
    if (!cls || ![cls isSubclassOfClass:NSObject.class] ||
        !signature(class_getClassMethod(cls, @selector(alloc)), "@16@0:8")) return NO;
    struct { SEL name; const char *encoding; } reads[] = {
        {@selector(initWithClientName:), "@24@0:8@16"},
        {@selector(isMCLSupported), "B16@0:8"},
        {@selector(availableChargeLimitsWithError:), "@24@0:8^@16"},
        {@selector(isMCLCurrentlyEnabled:), "Q24@0:8^@16"},
        {@selector(getMCLLimitWithError:), "C24@0:8^@16"},
    };
    for (size_t i = 0; i < sizeof reads / sizeof *reads; i++) {
        if (!signature(class_getInstanceMethod(cls, reads[i].name), reads[i].encoding)) return NO;
    }
    return YES;
}

static BOOL choicesMatch(NSArray *choices) {
    if (![choices isKindOfClass:NSArray.class] || choices.count != 5) return NO;
    for (NSUInteger i = 0; i < 5; i++) {
        id n = choices[i];
        if (![n isKindOfClass:NSNumber.class] ||
            CFGetTypeID((CFTypeRef)n) != CFNumberGetTypeID() ||
            CFNumberIsFloatType((CFNumberRef)n) ||
            ![n isEqualToNumber:@(80 + 5 * i)]) return NO;
    }
    return YES;
}

static BOOL offered(uint64_t limit) {
    return limit >= 80 && limit <= 100 && limit % 5 == 0;
}

static unsigned configured(id<ChargeReader> reader) {
    NSError *error = nil;
    if (![reader isMCLSupported]) return 0;
    NSArray *choices = [reader availableChargeLimitsWithError:&error];
    if (error || !choicesMatch(choices)) return 0;
    if ([reader isMCLCurrentlyEnabled:&error] != 1 || error) return 0;
    unsigned limit = [reader getMCLLimitWithError:&error];
    return !error && offered(limit) ? limit : 0;
}

// Use byte sentinels for out parameters. Never evaluate an unwritten
// or noncanonical byte as a C bool.
static int snapshot(id<ChargeReader> reader) {
    unsigned before = configured(reader);
    if (!before) return 10;
    NSError *error = nil;
    uint64_t current = [reader currentChargeLimit:&error];
    if (error || !offered(current)) return 11;
    uint64_t state = UINT64_MAX, uiLimit = UINT64_MAX;
    uint8_t uiAllowed = 255, flagsAllowed = 255, engaged = 255, limited = 255;
    if (![reader smartChargingUIState:&state chargeLimit:&uiLimit
              chargingOverrideAllowed:(BOOL *)&uiAllowed withError:&error] ||
        error || state == UINT64_MAX || !offered(uiLimit) || uiAllowed > 1) return 12;
    if (![reader isOBCEngaged:(BOOL *)&engaged isMaxChargeLimited:(BOOL *)&limited
              chargingOverrideAllowed:(BOOL *)&flagsAllowed withError:&error] ||
        error || engaged > 1 || limited > 1 || flagsAllowed > 1) return 13;
    // Keep rejected comparisons off the snapshot channel. No further
    // requests on disagreement; the initial configuration is unconfirmed.
    if (uiAllowed != flagsAllowed || uiLimit != current) {
        fprintf(stderr, "conflict current=%llu uiLimit=%llu uiOverride=%u flagsOverride=%u\n",
                current, uiLimit, (unsigned)uiAllowed, (unsigned)flagsAllowed);
        if (uiAllowed != flagsAllowed) return uiLimit != current ? 18 : 16;
        return 17;
    }
    if (configured(reader) != before) return 15;
    // These are raw fields. Agreement cannot establish entitlement to make
    // changes, the meaning of the numeric UI state, or the cause of a hold.
    printf("configured=%u current=%llu uiLimit=%llu uiState=%llu "
           "obc=%u limited=%u uiOverride=%u flagsOverride=%u\n",
           before, current, uiLimit, state, (unsigned)engaged,
           (unsigned)limited, (unsigned)uiAllowed, (unsigned)flagsAllowed);
    return 0;
}

static int savedOnlyCheck(Class cls) {
    unsigned previous = 0;
    for (unsigned pass = 0; pass < 2; pass++) {
        @autoreleasepool {
            id<ChargeReader> reader = [[cls alloc] initWithClientName:@"ClotStatusProbe"];
            @try {
                if (!reader || object_getClass(reader) != cls) return 4;
                unsigned value = configured(reader);
                if (!value || (pass && value != previous)) return pass ? 15 : 10;
                previous = value;
            } @finally {
                [reader release];
            }
        }
    }
    printf("configured=%u\n", previous);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    BOOL savedOnly = !strcmp(argv[1], "--saved-only");
    if (!savedOnly && strcmp(argv[1], "--read-once")) return 2;
    alarm(8);
    @autoreleasepool {
        @try {
            Class cls = readerClass();
            if (!supportedSavedABI(cls)) return 3;
            if (savedOnly) return savedOnlyCheck(cls);
            if (!supportedStatusABI(cls)) return 3;
            id<ChargeReader> reader = [[cls alloc] initWithClientName:@"ClotStatusProbe"];
            @try {
                if (!reader || object_getClass(reader) != cls) return 4;
                return snapshot(reader);
            } @finally {
                [reader release];
            }
        } @catch (NSException *exception) {
            return 5;
        }
    }
}
