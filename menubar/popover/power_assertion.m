// Keep Awake until Limit (public IOKit power assertion).
//
// Holds a single PreventUserIdleSystemSleep assertion while Clot is charging on
// AC with the user's toggle on. It never changes charging. Calls run on the main
// thread from the menu event loop. Process exit releases the assertion.
#import <Foundation/Foundation.h>
#import <IOKit/pwr_mgt/IOPMLib.h>

static IOPMAssertionID assertion_id = 0;
static BOOL assertion_held = NO;

// Returns 1 when held, 0 when released, -1 when creation failed.
int32_t clot_keep_awake_set(bool want) {
    if (want) {
        if (assertion_held) return 1;
        IOPMAssertionID created = 0;
        IOReturn result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep,
            kIOPMAssertionLevelOn,
            CFSTR("Clot keeps the Mac awake while charging to the saved limit"),
            &created);
        if (result != kIOReturnSuccess) return -1;
        assertion_id = created;
        assertion_held = YES;
        return 1;
    }
    if (!assertion_held) return 0;
    IOPMAssertionRelease(assertion_id);
    assertion_id = 0;
    assertion_held = NO;
    return 0;
}
