// Replace only the store call; exercise the actual CF key, type and lifetime code.
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>

static int scenario;
void fixture_select(int n) { scenario = n; }

CFDictionaryRef fixture_snapshot(CFArrayRef keys, CFStringRef domain,
                                 CFStringRef user, CFStringRef host) {
    assert(keys && CFArrayGetCount(keys) == 2);
    assert(user == kCFPreferencesCurrentUser && host == kCFPreferencesAnyHost);
    assert(CFEqual(domain, CFSTR("com.apple.smartcharging.topoffprotection")));
    const void *names[] = {CFArrayGetValueAtIndex(keys, 0), CFArrayGetValueAtIndex(keys, 1)};
    assert(CFEqual(names[0], CFSTR("MCLFeatureState")));
    assert(CFEqual(names[1], CFSTR("mclLimitValue")));
    if (scenario == 1) return NULL;
    int state = scenario == 2 ? 0 : scenario == 3 ? 2 : 1;
    int target = scenario == 4 ? 0 : scenario == 5 ? 101 : scenario == 6 ? 75 : 85;
    double d = 85;
    CFNumberRef feature = CFNumberCreate(NULL, kCFNumberIntType, &state);
    CFNumberRef level = scenario == 7 ? CFNumberCreate(NULL, kCFNumberDoubleType, &d)
                                      : CFNumberCreate(NULL, kCFNumberIntType, &target);
    const void *values[] = {feature, level};
    if (scenario == 8) values[0] = kCFBooleanTrue;
    if (scenario == 9) values[1] = CFSTR("85");
    int offset = scenario == 10;
    CFDictionaryRef result = CFDictionaryCreate(NULL, names + offset, values + offset,
        offset || scenario == 11 ? 1 : 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(feature);
    CFRelease(level);
    return result;
}
