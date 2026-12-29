// Synthetic CoreFoundation adapter dictionaries for the production parity and
// bounds checks. Only IOPSCopyExternalPowerAdapterDetails is faked for the
// adapter path; all other IOPS entry points are trapped if reached.
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdint.h>

enum {
    Valid96, Valid32, Valid1, Valid1000, Valid140Decoys,
    Zero, Negative, OverMax, Int64Max,
    Float64Value, Float32Value, StringValue, BoolValue, MissingWatts,
    NullDetails, NonDictString, NonDictNumber, NonDictBool,
    ScenarioCount
};

static uint32_t scenario, adapter_calls, live_calls;

static CFNumberRef make_number(CFNumberType type, int64_t value) {
    if (type == kCFNumberSInt64Type) {
        int64_t v = value;
        return CFNumberCreate(NULL, type, &v);
    }
    if (type == kCFNumberSInt32Type) {
        int32_t v = (int32_t)value;
        return CFNumberCreate(NULL, type, &v);
    }
    assert(0);
    return NULL;
}

static CFNumberRef make_float(CFNumberType type, double value) {
    if (type == kCFNumberFloat64Type) {
        double v = value;
        return CFNumberCreate(NULL, type, &v);
    }
    if (type == kCFNumberFloat32Type) {
        float v = (float)value;
        return CFNumberCreate(NULL, type, &v);
    }
    assert(0);
    return NULL;
}

static CFMutableDictionaryRef make_dictionary(void) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    assert(d);
    return d;
}

static void put_number(CFMutableDictionaryRef d, int64_t value) {
    CFNumberRef n = make_number(kCFNumberSInt64Type, value);
    assert(n);
    CFDictionarySetValue(d, CFSTR("Watts"), n);
    CFRelease(n);
}

static void put_decoys(CFMutableDictionaryRef d) {
    CFNumberRef id = make_number(kCFNumberSInt32Type, 4242);
    assert(id);
    CFDictionarySetValue(d, CFSTR("AdapterID"), id);
    CFRelease(id);
    CFDictionarySetValue(d, CFSTR("SerialNumber"), CFSTR("SYNTHETIC-SERIAL"));
    CFDictionarySetValue(d, CFSTR("Name"), CFSTR("Synthetic Adapter"));
    CFDictionarySetValue(d, CFSTR("FamilyCode"), CFSTR("SYNTHETIC-FAMILY"));
}

uint32_t fixture_scenario_count(void) { return ScenarioCount; }

void fixture_start(uint32_t index) {
    assert(index < ScenarioCount);
    scenario = index;
    adapter_calls = 0;
}

void fixture_finish(void) {}

uint32_t fixture_adapter_calls(void) { return adapter_calls; }
uint32_t fixture_live_calls(void) { return live_calls; }

void fixture_reset(void) {
    scenario = 0;
    adapter_calls = 0;
    live_calls = 0;
}

CFTypeRef IOPSCopyPowerSourcesInfo(void) { live_calls++; return NULL; }
CFTypeRef IOPSCopyPowerSourcesList(CFTypeRef info) { (void)info; live_calls++; return NULL; }
CFTypeRef IOPSGetPowerSourceDescription(CFTypeRef info, CFTypeRef source) { (void)info; (void)source; live_calls++; return NULL; }
CFTypeRef IOPSGetProvidingPowerSourceType(CFTypeRef info) { (void)info; live_calls++; return NULL; }

uintptr_t fixture_io_service_matching(const char *name) { (void)name; live_calls++; return 0u; }
uint32_t fixture_io_service_get_matching_service(uint32_t port, uintptr_t matching) { (void)port; (void)matching; live_calls++; return 0u; }
uintptr_t fixture_io_registry_entry_create_cf_property(uint32_t entry, uintptr_t key, uintptr_t allocator, uint32_t options) {
    (void)entry; (void)key; (void)allocator; (void)options; live_calls++; return 0u;
}
int32_t fixture_io_object_release(uint32_t object) { (void)object; live_calls++; return 0; }

CFTypeRef IOPSCopyExternalPowerAdapterDetails(void) {
    adapter_calls++;
    if (scenario == NullDetails) return NULL;
    if (scenario == NonDictString) return CFRetain(CFSTR("not a dictionary"));
    if (scenario == NonDictBool) return CFRetain(kCFBooleanTrue);
    if (scenario == NonDictNumber) {
        CFNumberRef n = make_number(kCFNumberSInt64Type, 96);
        assert(n);
        return n;
    }
    CFMutableDictionaryRef d = make_dictionary();
    if (scenario == Valid140Decoys) put_decoys(d);
    switch (scenario) {
        case Valid96: put_number(d, 96); break;
        case Valid32: {
            CFNumberRef n = make_number(kCFNumberSInt32Type, 30);
            assert(n);
            CFDictionarySetValue(d, CFSTR("Watts"), n);
            CFRelease(n);
            break;
        }
        case Valid1: put_number(d, 1); break;
        case Valid1000: put_number(d, 1000); break;
        case Valid140Decoys: put_number(d, 140); break;
        case Zero: put_number(d, 0); break;
        case Negative: put_number(d, -1); break;
        case OverMax: put_number(d, 1001); break;
        case Int64Max: put_number(d, INT64_MAX); break;
        case Float64Value: {
            CFNumberRef n = make_float(kCFNumberFloat64Type, 96.0);
            assert(n);
            CFDictionarySetValue(d, CFSTR("Watts"), n);
            CFRelease(n);
            break;
        }
        case Float32Value: {
            CFNumberRef n = make_float(kCFNumberFloat32Type, 96.0);
            assert(n);
            CFDictionarySetValue(d, CFSTR("Watts"), n);
            CFRelease(n);
            break;
        }
        case StringValue: CFDictionarySetValue(d, CFSTR("Watts"), CFSTR("96")); break;
        case BoolValue: CFDictionarySetValue(d, CFSTR("Watts"), kCFBooleanTrue); break;
        case MissingWatts: put_decoys(d); break;
        default: assert(0); break;
    }
    return d;
}
