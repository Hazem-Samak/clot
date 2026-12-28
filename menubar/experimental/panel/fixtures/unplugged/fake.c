// Supply the four IOPS calls locally. Real CoreFoundation objects exercise
// the production type checks, including CFNumber versus CFBoolean.
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdint.h>

enum {
    Valid, StateAC, Charging, Absent, External, MissingState, MissingCharging,
    MissingPresent, MissingType, BadState, BadCharging, BadPresent, BadType,
    NoDescription, BadDescription, EmptyList, ExtraSource, NoList, BadList,
    ProviderAC, ProviderUPS, NoProvider, BadProvider, NoSnapshot, Count
};
static uint32_t scenario, snapshots;
static CFMutableDictionaryRef snapshot;

uint32_t fixture_count(void) { return Count; }

void fixture_start(uint32_t index) {
    assert(index < Count && !snapshot);
    scenario = index;
    snapshots = 0;
}

CFTypeRef IOPSCopyPowerSourcesInfo(void) {
    assert(++snapshots == 1);
    if (scenario == NoSnapshot) return NULL;
    snapshot = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                         &kCFTypeDictionaryValueCallBacks);
    assert(snapshot);
    int n = scenario == BadPresent ? 1 : 0;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &n);
    if (scenario != MissingType)
        CFDictionarySetValue(snapshot, CFSTR("Type"), scenario == BadType ? (CFTypeRef)number :
            scenario == External ? CFSTR("UPS") : CFSTR("InternalBattery"));
    if (scenario != MissingState)
        CFDictionarySetValue(snapshot, CFSTR("Power Source State"), scenario == BadState ? (CFTypeRef)number :
            scenario == StateAC ? CFSTR("AC Power") : CFSTR("Battery Power"));
    if (scenario != MissingPresent)
        CFDictionarySetValue(snapshot, CFSTR("Is Present"), scenario == BadPresent ? (CFTypeRef)number :
            scenario == Absent ? kCFBooleanFalse : kCFBooleanTrue);
    if (scenario != MissingCharging)
        CFDictionarySetValue(snapshot, CFSTR("Is Charging"), scenario == BadCharging ? (CFTypeRef)number :
            scenario == Charging ? kCFBooleanTrue : kCFBooleanFalse);
    CFRelease(number);
    return CFRetain(snapshot);
}

CFTypeRef IOPSGetProvidingPowerSourceType(CFTypeRef info) {
    assert(info == snapshot && info);
    switch (scenario) {
        case ProviderAC: return CFSTR("AC Power");
        case ProviderUPS: return CFSTR("UPS Power");
        case NoProvider: return NULL;
        case BadProvider: return kCFBooleanTrue;
        default: return CFSTR("Battery Power");
    }
}

CFTypeRef IOPSCopyPowerSourcesList(CFTypeRef info) {
    assert(info == snapshot && info);
    if (scenario == NoList) return NULL;
    if (scenario == BadList) return CFRetain(kCFBooleanTrue);
    // IOPS source handles are opaque. Callers must pass them through unchanged.
    const void *sources[] = {kCFBooleanTrue, CFSTR("extra")};
    return CFArrayCreate(NULL, sources, scenario == EmptyList ? 0 : scenario == ExtraSource ? 2 : 1,
                         &kCFTypeArrayCallBacks);
}

CFTypeRef IOPSGetPowerSourceDescription(CFTypeRef info, CFTypeRef source) {
    assert(info == snapshot && info && source == kCFBooleanTrue);
    if (scenario == NoDescription) return NULL;
    if (scenario == BadDescription) return kCFBooleanFalse;
    return snapshot;
}

void fixture_finish(void) {
    assert(snapshots == 1);
    if (snapshot) CFRelease(snapshot);
    snapshot = NULL;
}
