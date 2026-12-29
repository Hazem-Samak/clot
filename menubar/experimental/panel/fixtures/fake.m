// Isolated in-process fake Objective-C client for the PowerUI read guards.
// No real PowerUI class, framework, hardware, filesystem writer, diagnostics
// or setter action is used. The fake setter only counts accidental calls.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char fixtureCase[96];
static uint64_t fixtureSetterCalls;
static uint64_t fixtureSupportedCalls;
static uint64_t fixtureOtherReadCalls;
static int fixtureClientAttempt;
static int fixtureLiveClients;

static BOOL IsCase(const char *name) {
    return strcmp(fixtureCase, name) == 0;
}

static BOOL SecondClient(void) {
    return fixtureClientAttempt >= 2;
}

static void SetCaseName(const char *name) {
    size_t n = strlen(name);
    if (n >= sizeof fixtureCase) n = sizeof fixtureCase - 1;
    memcpy(fixtureCase, name, n);
    fixtureCase[n] = 0;
    fixtureSupportedCalls = 0;
    fixtureOtherReadCalls = 0;
    fixtureClientAttempt = 0;
}

static void ClearError(NSError **error) {
    if (error != NULL) *error = nil;
}

static void SetError(NSError **error) {
    if (error != NULL) {
        *error = [NSError errorWithDomain:@"ClotFixturePowerUIError" code:1 userInfo:nil];
    }
}

static NSArray *ValidChoices(void) {
    return @[ @80, @85, @90, @95, @100 ];
}

static uint8_t FixtureLimitValue(void) {
    BOOL second = SecondClient();
    if (strncmp(fixtureCase, "diag-ext-", 9) == 0) {
        return (uint8_t)atoi(fixtureCase + 9);
    }
    if (IsCase("diag-target-drift")) return second ? 76 : 75;
    if (IsCase("diag-target-drift-offered")) return second ? 80 : 75;
    if (IsCase("diag-target-drift-offered-external")) return second ? 75 : 80;
    if (strncmp(fixtureCase, "diag-", 5) == 0) return 75;
    if (IsCase("read-limit-zero")) return 0;
    if (IsCase("read-limit-79")) return 79;
    if (IsCase("read-limit-81")) return 81;
    if (IsCase("read-limit-100")) return 100;
    if (IsCase("read-limit-255")) return 255;
    return 80;
}

@interface ClotFixturePowerUIClient : NSObject {
    BOOL _fixtureCounted;
}
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray *)availableChargeLimitsWithError:(NSError **)error;
- (uint8_t)getMCLLimitWithError:(NSError **)error;
- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error;
- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error;
@end

@implementation ClotFixturePowerUIClient

- (instancetype)initWithClientName:(NSString *)name {
    fixtureClientAttempt += 1;
    BOOL second = SecondClient();
    if (IsCase("client-init-nil")) return nil;
    if (IsCase("diag-second-init-nil") && second) return nil;
    if (![name isEqualToString:@"ClotLimitPanel"]) return nil;
    if (fixtureLiveClients != 0) return nil;
    self = [super init];
    if (self) {
        _fixtureCounted = YES;
        fixtureLiveClients += 1;
    }
    return self;
}

- (void)dealloc {
    if (_fixtureCounted) fixtureLiveClients -= 1;
}

- (BOOL)isMCLSupported {
    fixtureSupportedCalls += 1;
    BOOL second = SecondClient();
    if (IsCase("diag-supported-drift") && second) return NO;
    if (IsCase("read-supported-false")) return NO;
    return YES;
}

- (NSArray *)availableChargeLimitsWithError:(NSError **)error {
    fixtureOtherReadCalls += 1;
    BOOL second = SecondClient();
    ClearError(error);
    if (IsCase("diag-options-error-first") && !second) {
        SetError(error);
        return ValidChoices();
    }
    if (IsCase("diag-options-error-second") && second) {
        SetError(error);
        return ValidChoices();
    }
    if (IsCase("options-error")) {
        SetError(error);
        return ValidChoices();
    }
    if (IsCase("diag-options-drift-reordered") && second) return @[ @85, @80, @90, @95, @100 ];
    if (IsCase("diag-options-drift-changed") && second) return @[ @80, @85, @90, @95, @99 ];
    if (IsCase("diag-options-drift-added") && second) return @[ @80, @85, @90, @95, @100, @50 ];
    if (IsCase("diag-options-drift-removed") && second) return @[ @80, @85, @90, @95 ];
    if (IsCase("diag-options-added-both")) return @[ @80, @85, @90, @95, @100, @50 ];
    if (IsCase("options-nil")) return nil;
    if (IsCase("options-non-array-string")) return (NSArray *)(id)@"not-an-array";
    if (IsCase("options-non-array-dictionary")) return (NSArray *)(id)@{ @"limits": ValidChoices() };
    if (IsCase("options-empty")) return @[];
    if (IsCase("options-duplicated")) return @[ @80, @80, @90, @95, @100 ];
    if (IsCase("options-float")) return @[ @80.0, @85, @90, @95, @100 ];
    if (IsCase("options-out-of-range-low")) return @[ @0, @85, @90, @95, @100 ];
    if (IsCase("options-out-of-range-high")) return @[ @80, @85, @90, @95, @101 ];
    if (IsCase("options-non-number")) return @[ @"80", @85, @90, @95, @100 ];
    if (IsCase("options-boolean")) return @[ @YES, @85, @90, @95, @100 ];
    if (IsCase("options-added")) return @[ @80, @85, @90, @95, @100, @50 ];
    if (IsCase("options-removed")) return @[ @80, @85, @90, @95 ];
    if (IsCase("options-reordered")) return @[ @85, @80, @90, @95, @100 ];
    if (IsCase("options-changed")) return @[ @80, @85, @90, @95, @99 ];
    if (IsCase("options-too-many")) {
        NSMutableArray *values = [NSMutableArray array];
        for (int i = 1; i <= 33; i++) [values addObject:@(i)];
        return values;
    }
    if (IsCase("options-32")) {
        NSMutableArray *values = [NSMutableArray array];
        for (int i = 1; i <= 32; i++) [values addObject:@(i)];
        return values;
    }
    return ValidChoices();
}

- (uint8_t)getMCLLimitWithError:(NSError **)error {
    fixtureOtherReadCalls += 1;
    BOOL second = SecondClient();
    ClearError(error);
    if (IsCase("diag-limit-error-first") && !second) {
        SetError(error);
        return 75;
    }
    if (IsCase("diag-limit-error-second") && second) {
        SetError(error);
        return 75;
    }
    if (IsCase("read-limit-error")) {
        SetError(error);
        return 80;
    }
    return FixtureLimitValue();
}

- (uint64_t)isMCLCurrentlyEnabled:(NSError **)error {
    fixtureOtherReadCalls += 1;
    BOOL second = SecondClient();
    ClearError(error);
    if (IsCase("diag-enabled-error-second") && second) {
        SetError(error);
        return 1;
    }
    if (IsCase("read-enabled-error")) {
        SetError(error);
        return 1;
    }
    if (IsCase("diag-enabled-drift-zero")) return second ? 0 : 1;
    if (IsCase("diag-enabled-drift-invalid")) return second ? 2 : 1;
    if (IsCase("read-enabled-zero")) return 0;
    if (IsCase("read-enabled-invalid")) return 2;
    if (IsCase("read-enabled-invalid-large")) return 255;
    return 1;
}

- (BOOL)setMCLLimit:(uint8_t)limit error:(NSError **)error {
    fixtureSetterCalls += 1;
    ClearError(error);
    return NO;
}

@end

__attribute__((objc_root_class))
@interface ClotFixtureMissingAlloc
@end
@implementation ClotFixtureMissingAlloc
@end

typedef struct {
    const char *name;
    const char *omitSel;
    const char *aliasSel;
    const char *retypeSel;
    const char *retypeType;
} DriftSpec;

static const DriftSpec kDriftSpecs[] = {
    { "sig-drift-control", NULL, NULL, NULL, NULL },
    { "sig-missing-init", "initWithClientName:", NULL, NULL, NULL },
    { "sig-missing-supported", "isMCLSupported", NULL, NULL, NULL },
    { "sig-missing-options", "availableChargeLimitsWithError:", NULL, NULL, NULL },
    { "sig-missing-limit", "getMCLLimitWithError:", NULL, NULL, NULL },
    { "sig-missing-enabled", "isMCLCurrentlyEnabled:", NULL, NULL, NULL },
    { "sig-missing-setter", "setMCLLimit:error:", NULL, NULL, NULL },
    { "sig-renamed-supported", "isMCLSupported", "isMCLSupportedValue", NULL, NULL },
    { "sig-renamed-setter", "setMCLLimit:error:", "changeMCLLimit:error:", NULL, NULL },
    { "sig-retyped-alloc", NULL, NULL, "alloc", "q16@0:8" },
    { "sig-retyped-init-ret", NULL, NULL, "initWithClientName:", "i24@0:8@16" },
    { "sig-retyped-init-arg", NULL, NULL, "initWithClientName:", "@24@0:8i16" },
    { "sig-retyped-supported-ret", NULL, NULL, "isMCLSupported", "i16@0:8" },
    { "sig-retyped-supported-args", NULL, NULL, "isMCLSupported", "B24@0:8@16" },
    { "sig-retyped-options-ret", NULL, NULL, "availableChargeLimitsWithError:", "B24@0:8^@16" },
    { "sig-retyped-options-arg", NULL, NULL, "availableChargeLimitsWithError:", "@24@0:8@16" },
    { "sig-retyped-limit-ret", NULL, NULL, "getMCLLimitWithError:", "Q24@0:8^@16" },
    { "sig-retyped-limit-arg", NULL, NULL, "getMCLLimitWithError:", "C24@0:8@16" },
    { "sig-retyped-enabled-ret", NULL, NULL, "isMCLCurrentlyEnabled:", "B24@0:8^@16" },
    { "sig-retyped-enabled-arg", NULL, NULL, "isMCLCurrentlyEnabled:", "Q24@0:8@16" },
    { "sig-retyped-setter-ret", NULL, NULL, "setMCLLimit:error:", "v32@0:8C16^@24" },
    { "sig-retyped-setter-limit", NULL, NULL, "setMCLLimit:error:", "B32@0:8i16^@24" },
    { "sig-retyped-setter-error", NULL, NULL, "setMCLLimit:error:", "B32@0:8C16@24" },
};

static const char *const kInstanceSelNames[] = {
    "initWithClientName:",
    "isMCLSupported",
    "availableChargeLimitsWithError:",
    "getMCLLimitWithError:",
    "isMCLCurrentlyEnabled:",
    "setMCLLimit:error:",
};

static Class kDriftClasses[sizeof kDriftSpecs / sizeof kDriftSpecs[0]];
static unsigned kDriftClassCounter;

static Class MakeDriftClass(const DriftSpec *spec) {
    char className[64];
    kDriftClassCounter += 1;
    int len = snprintf(className, sizeof className, "ClotFixtureDrift%u", kDriftClassCounter);
    if (len <= 0 || (size_t)len >= sizeof className) return Nil;
    Class cls = objc_allocateClassPair([NSObject class], className, 0);
    if (cls == Nil) return Nil;

    Class good = [ClotFixturePowerUIClient class];
    Method goodAlloc = class_getClassMethod(good, sel_registerName("alloc"));
    if (goodAlloc != NULL) {
        BOOL omit = spec->omitSel != NULL && strcmp(spec->omitSel, "alloc") == 0;
        BOOL retype = spec->retypeSel != NULL && strcmp(spec->retypeSel, "alloc") == 0;
        if (!omit) {
            const char *types = retype ? spec->retypeType : method_getTypeEncoding(goodAlloc);
            class_addMethod(object_getClass(cls), sel_registerName("alloc"),
                            method_getImplementation(goodAlloc), types);
        }
    }
    if (spec->aliasSel != NULL && spec->omitSel != NULL) {
        Method m = class_getInstanceMethod(good, sel_registerName(spec->omitSel));
        if (m != NULL) {
            class_addMethod(cls, sel_registerName(spec->aliasSel),
                            method_getImplementation(m), method_getTypeEncoding(m));
        }
    }
    for (size_t i = 0; i < sizeof kInstanceSelNames / sizeof kInstanceSelNames[0]; i++) {
        const char *name = kInstanceSelNames[i];
        if (spec->omitSel != NULL && strcmp(spec->omitSel, name) == 0) continue;
        Method m = class_getInstanceMethod(good, sel_registerName(name));
        if (m == NULL) continue;
        BOOL retype = spec->retypeSel != NULL && strcmp(spec->retypeSel, name) == 0;
        const char *types = retype ? spec->retypeType : method_getTypeEncoding(m);
        class_addMethod(cls, sel_registerName(name), method_getImplementation(m), types);
    }
    objc_registerClassPair(cls);
    return cls;
}

void *clot_fixture_select(const char *name) {
    if (name == NULL) return NULL;
    SetCaseName(name);
    if (strcmp(name, "sig-missing-alloc") == 0) return (__bridge void *)objc_getClass("ClotFixtureMissingAlloc");
    for (size_t i = 0; i < sizeof kDriftSpecs / sizeof kDriftSpecs[0]; i++) {
        if (strcmp(name, kDriftSpecs[i].name) == 0) {
            if (kDriftClasses[i] == Nil) kDriftClasses[i] = MakeDriftClass(&kDriftSpecs[i]);
            return (__bridge void *)kDriftClasses[i];
        }
    }
    return (__bridge void *)[ClotFixturePowerUIClient class];
}

uint64_t clot_fixture_setter_calls(void) {
    return fixtureSetterCalls;
}

uint64_t clot_fixture_supported_calls(void) {
    return fixtureSupportedCalls;
}

uint64_t clot_fixture_other_read_calls(void) {
    return fixtureOtherReadCalls;
}
