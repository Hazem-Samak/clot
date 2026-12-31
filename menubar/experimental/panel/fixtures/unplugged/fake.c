// Supply the four IOPS calls locally. Real CoreFoundation objects exercise
// the production type checks, including CFNumber versus CFBoolean and
// integer versus floating-point CFNumber representations.
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdint.h>

enum {
    Valid, StateAC, Charging, Absent, External, MissingState, MissingCharging,
    MissingPresent, MissingType, BadState, BadCharging, BadPresent, BadType,
    NoDescription, BadDescription, EmptyList, ExtraSource, NoList, BadList,
    ProviderAC, ProviderUPS, NoProvider, BadProvider, NoSnapshot,
    BatteryScenarioCount,
    AcValid80 = BatteryScenarioCount, AcValid85, AcValid90, AcValid95,
    AcMismatchProviderBattery, AcMismatchDictBattery, AcMismatchDictUPS,
    AcProviderUPS, AcProviderWrongType, AcProviderMissing,
    AcMissingState, AcBadState, AcMissingType, AcExternalType, AcBadType,
    AcMissingPresent, AcAbsent, AcBadPresent,
    AcMissingCharging, AcCharging, AcBadCharging,
    AcChargedTrue, AcChargedWrongTypeNumber, AcChargedWrongTypeString,
    AcMissingCurrent, AcBadCurrentTypeBool, AcBadCurrentTypeString,
    AcFloatCurrent, AcFloat32Current, AcWrongCurrent,
    AcMissingMax, AcBadMaxTypeBool, AcBadMaxTypeString, AcFloatMax,
    AcMax99, AcMax101, AcMax80,
    AcNoDescription, AcBadDescription, AcEmptyList, AcExtraSource, AcNoList, AcBadList,
    AcNoSnapshot,
    // Sailing samples cover every integer level 0..100 with charging false
    // then true, so threshold up/down transitions are exact.
    AcSailFirst,
    AcSailLast = AcSailFirst + 201,
    AcBadChargingString, AcUnknownProvider, AcUnknownState,
    AcNegativeCurrent, AcCurrent101, AcChargingChargedTrue,
    Count
};

static uint32_t scenario, snapshots;
static CFMutableDictionaryRef snapshot;

static int is_ac_scenario(void) { return scenario >= AcValid80; }
static int is_sail_range(void) { return scenario >= AcSailFirst && scenario <= AcSailLast; }
static int sail_level(void) { return (int)((scenario - AcSailFirst) / 2); }
static int sail_charging(void) { return (int)((scenario - AcSailFirst) % 2); }

static CFNumberRef make_number(CFNumberType type, int64_t v) {
    switch (type) {
        case kCFNumberSInt8Type: {
            int8_t x = (int8_t)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberSInt16Type: {
            int16_t x = (int16_t)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberSInt32Type: {
            int32_t x = (int32_t)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberSInt64Type: {
            int64_t x = v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberFloat32Type: {
            float x = (float)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberFloat64Type: {
            double x = (double)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberCharType: {
            char x = (char)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberShortType: {
            short x = (short)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberIntType: {
            int x = (int)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberLongType: {
            long x = (long)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberLongLongType: {
            long long x = (long long)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberCFIndexType: {
            CFIndex x = (CFIndex)v;
            return CFNumberCreate(NULL, type, &x);
        }
        case kCFNumberNSIntegerType: {
            long x = (long)v;
            return CFNumberCreate(NULL, type, &x);
        }
        default:
            return NULL;
    }
}

static void set_ac_current_capacity(CFMutableDictionaryRef d) {
    CFTypeRef value = NULL;
    switch (scenario) {
        case AcMissingCurrent: return;
        case AcBadCurrentTypeBool: value = CFRetain(kCFBooleanTrue); break;
        case AcBadCurrentTypeString: value = CFRetain(CFSTR("80")); break;
        case AcFloatCurrent: value = make_number(kCFNumberFloat64Type, 80); break;
        case AcFloat32Current: value = make_number(kCFNumberFloat32Type, 80); break;
        case AcWrongCurrent: value = make_number(kCFNumberSInt64Type, 81); break;
        case AcNegativeCurrent: value = make_number(kCFNumberSInt64Type, -1); break;
        case AcCurrent101: value = make_number(kCFNumberSInt64Type, 101); break;
        case AcValid85: value = make_number(kCFNumberSInt32Type, 85); break;
        case AcValid90: value = make_number(kCFNumberSInt16Type, 90); break;
        case AcValid95: value = make_number(kCFNumberSInt8Type, 95); break;
        default:
            value = make_number(kCFNumberSInt64Type, is_sail_range() ? sail_level() : 80);
            break;
    }
    assert(value);
    CFDictionarySetValue(d, CFSTR("Current Capacity"), value);
    CFRelease(value);
}

static void set_ac_max_capacity(CFMutableDictionaryRef d) {
    CFTypeRef value = NULL;
    switch (scenario) {
        case AcMissingMax: return;
        case AcBadMaxTypeBool: value = CFRetain(kCFBooleanTrue); break;
        case AcBadMaxTypeString: value = CFRetain(CFSTR("100")); break;
        case AcFloatMax: value = make_number(kCFNumberFloat64Type, 100); break;
        case AcMax99: value = make_number(kCFNumberSInt64Type, 99); break;
        case AcMax101: value = make_number(kCFNumberSInt64Type, 101); break;
        case AcMax80: value = make_number(kCFNumberSInt64Type, 80); break;
        case AcValid85: value = make_number(kCFNumberSInt32Type, 100); break;
        case AcValid90: value = make_number(kCFNumberSInt16Type, 100); break;
        case AcValid95: value = make_number(kCFNumberCFIndexType, 100); break;
        default: value = make_number(kCFNumberSInt64Type, 100); break;
    }
    assert(value);
    CFDictionarySetValue(d, CFSTR("Max Capacity"), value);
    CFRelease(value);
}

static void build_ac_dictionary(CFMutableDictionaryRef d) {
    CFNumberRef wrong = make_number(kCFNumberIntType, 1);
    assert(wrong);

    if (scenario != AcMissingType) {
        CFTypeRef value;
        if (scenario == AcBadType) value = (CFTypeRef)wrong;
        else if (scenario == AcExternalType) value = (CFTypeRef)CFSTR("UPS");
        else value = (CFTypeRef)CFSTR("InternalBattery");
        CFDictionarySetValue(d, CFSTR("Type"), value);
    }
    if (scenario != AcMissingState) {
        CFTypeRef value;
        if (scenario == AcBadState) value = (CFTypeRef)wrong;
        else if (scenario == AcMismatchDictBattery) value = (CFTypeRef)CFSTR("Battery Power");
        else if (scenario == AcMismatchDictUPS) value = (CFTypeRef)CFSTR("UPS Power");
        else if (scenario == AcUnknownState) value = (CFTypeRef)CFSTR("Unknown Power");
        else value = (CFTypeRef)CFSTR("AC Power");
        CFDictionarySetValue(d, CFSTR("Power Source State"), value);
    }
    if (scenario != AcMissingPresent) {
        CFTypeRef value;
        if (scenario == AcBadPresent) value = (CFTypeRef)wrong;
        else if (scenario == AcAbsent) value = (CFTypeRef)kCFBooleanFalse;
        else value = (CFTypeRef)kCFBooleanTrue;
        CFDictionarySetValue(d, CFSTR("Is Present"), value);
    }
    if (scenario != AcMissingCharging) {
        CFTypeRef value;
        if (scenario == AcBadCharging) value = (CFTypeRef)wrong;
        else if (scenario == AcBadChargingString) value = (CFTypeRef)CFSTR("true");
        else if (scenario == AcCharging || scenario == AcChargingChargedTrue ||
                 (is_sail_range() && sail_charging() == 1))
            value = (CFTypeRef)kCFBooleanTrue;
        else value = (CFTypeRef)kCFBooleanFalse;
        CFDictionarySetValue(d, CFSTR("Is Charging"), value);
    }
    switch (scenario) {
        case AcValid85:
        case AcValid95:
            CFDictionarySetValue(d, CFSTR("Is Charged"), kCFBooleanFalse);
            break;
        case AcChargedTrue:
        case AcChargingChargedTrue:
            CFDictionarySetValue(d, CFSTR("Is Charged"), kCFBooleanTrue);
            break;
        case AcChargedWrongTypeNumber: {
            CFNumberRef zero = make_number(kCFNumberIntType, 0);
            assert(zero);
            CFDictionarySetValue(d, CFSTR("Is Charged"), zero);
            CFRelease(zero);
            break;
        }
        case AcChargedWrongTypeString:
            CFDictionarySetValue(d, CFSTR("Is Charged"), CFSTR("false"));
            break;
        default:
            break;
    }
    set_ac_current_capacity(d);
    set_ac_max_capacity(d);
    CFRelease(wrong);
}

static void build_battery_dictionary(CFMutableDictionaryRef d) {
    int n = scenario == BadPresent ? 1 : 0;
    CFNumberRef number = make_number(kCFNumberIntType, n);
    assert(number);
    if (scenario != MissingType)
        CFDictionarySetValue(d, CFSTR("Type"), scenario == BadType ? (CFTypeRef)number :
            scenario == External ? CFSTR("UPS") : CFSTR("InternalBattery"));
    if (scenario != MissingState)
        CFDictionarySetValue(d, CFSTR("Power Source State"), scenario == BadState ? (CFTypeRef)number :
            scenario == StateAC ? CFSTR("AC Power") : CFSTR("Battery Power"));
    if (scenario != MissingPresent)
        CFDictionarySetValue(d, CFSTR("Is Present"), scenario == BadPresent ? (CFTypeRef)number :
            scenario == Absent ? kCFBooleanFalse : kCFBooleanTrue);
    if (scenario != MissingCharging)
        CFDictionarySetValue(d, CFSTR("Is Charging"), scenario == BadCharging ? (CFTypeRef)number :
            scenario == Charging ? kCFBooleanTrue : kCFBooleanFalse);
    CFRelease(number);
}

uint32_t fixture_count(void) { return Count; }

void fixture_start(uint32_t index) {
    assert(index < Count && !snapshot);
    scenario = index;
    snapshots = 0;
}

CFTypeRef IOPSCopyPowerSourcesInfo(void) {
    assert(++snapshots == 1);
    if (scenario == NoSnapshot || scenario == AcNoSnapshot) return NULL;
    snapshot = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                         &kCFTypeDictionaryValueCallBacks);
    assert(snapshot);
    if (is_ac_scenario()) build_ac_dictionary(snapshot);
    else build_battery_dictionary(snapshot);
    return CFRetain(snapshot);
}

CFTypeRef IOPSGetProvidingPowerSourceType(CFTypeRef info) {
    assert(info == snapshot && info);
    if (is_ac_scenario()) {
        switch (scenario) {
            case AcMismatchProviderBattery: return CFSTR("Battery Power");
            case AcProviderUPS: return CFSTR("UPS Power");
            case AcUnknownProvider: return CFSTR("Unknown Power");
            case AcProviderWrongType: return (CFTypeRef)kCFBooleanTrue;
            case AcProviderMissing: return NULL;
            default: return CFSTR("AC Power");
        }
    }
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
    if (is_ac_scenario()) {
        if (scenario == AcNoList) return NULL;
        if (scenario == AcBadList) return CFRetain(kCFBooleanTrue);
        const void *sources[] = {kCFBooleanTrue, CFSTR("extra")};
        return CFArrayCreate(NULL, sources,
                             scenario == AcEmptyList ? 0 : scenario == AcExtraSource ? 2 : 1,
                             &kCFTypeArrayCallBacks);
    }
    if (scenario == NoList) return NULL;
    if (scenario == BadList) return CFRetain(kCFBooleanTrue);
    // IOPS source handles are opaque. Callers must pass them through unchanged.
    const void *sources[] = {kCFBooleanTrue, CFSTR("extra")};
    return CFArrayCreate(NULL, sources, scenario == EmptyList ? 0 : scenario == ExtraSource ? 2 : 1,
                         &kCFTypeArrayCallBacks);
}

CFTypeRef IOPSGetPowerSourceDescription(CFTypeRef info, CFTypeRef source) {
    assert(info == snapshot && info && source == kCFBooleanTrue);
    if (is_ac_scenario()) {
        if (scenario == AcNoDescription) return NULL;
        if (scenario == AcBadDescription) return kCFBooleanFalse;
        return snapshot;
    }
    if (scenario == NoDescription) return NULL;
    if (scenario == BadDescription) return kCFBooleanFalse;
    return snapshot;
}

void fixture_finish(void) {
    assert(snapshots == 1);
    if (snapshot) CFRelease(snapshot);
    snapshot = NULL;
}

// 1 when the scenario is a fully valid AC sailing sample, with exact level
// and charging flag; 0 for every interrupted, missing, unknown or invalid one.
int fixture_sail_expected(uint32_t index, int *level, int *charging) {
    if (index >= Count) return 0;
    if (index >= AcSailFirst && index <= AcSailLast) {
        uint32_t offset = index - AcSailFirst;
        *level = (int)(offset / 2);
        *charging = (int)(offset % 2);
        return 1;
    }
    switch (index) {
        case AcValid80: *level = 80; *charging = 0; return 1;
        case AcValid85: *level = 85; *charging = 0; return 1;
        case AcValid90: *level = 90; *charging = 0; return 1;
        case AcValid95: *level = 95; *charging = 0; return 1;
        case AcCharging: *level = 80; *charging = 1; return 1;
        case AcWrongCurrent: *level = 81; *charging = 0; return 1;
        default: return 0;
    }
}
