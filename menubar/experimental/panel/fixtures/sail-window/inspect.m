#import <AppKit/AppKit.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

bool fixture_inspect(NSWindow *window, NSButton *stop) {
    if (window.visible || stop.tag || !stop.enabled || window.defaultButtonCell != stop.cell ||
        ![stop.keyEquivalent isEqual:@"\r"] || ![stop.accessibilityLabel isEqual:@"Stop Sailing"] ||
        ![stop.accessibilityHelp containsString:@"last saved limit"]) return false;
    NSScreen *screen = NSScreen.mainScreen;
    if (screen == nil) screen = NSScreen.screens.firstObject;
    if (screen == nil) return false;
    NSRect visible = screen.visibleFrame;
    NSRect frame = window.frame;
    if (visible.size.width <= 0 || visible.size.height <= 0 ||
        frame.size.width <= 0 || frame.size.height <= 0) return false;
    if (visible.size.width >= frame.size.width && visible.size.height >= frame.size.height &&
        !NSContainsRect(visible, frame)) {
        NSLog(@"Sailing window off-screen: frame %@ visible %@",
              NSStringFromRect(frame), NSStringFromRect(visible));
        return false;
    }
    if (frame.origin.x < visible.origin.x || frame.origin.y < visible.origin.y) return false;
    int labels = 0;
    for (NSView *view in window.contentView.subviews) {
        if (!NSContainsRect(window.contentView.bounds, view.frame)) return false;
        if (view == stop) continue;
        if (![view isKindOfClass:NSTextField.class]) return false;
        NSTextField *label = (NSTextField *)view;
        if (!label.stringValue.length || ![label.accessibilityLabel isEqual:label.stringValue]) return false;
        NSSize size = [label.cell cellSizeForBounds:NSMakeRect(0, 0, view.bounds.size.width, 1000)];
        if (size.height > view.bounds.size.height + 1 || size.width > view.bounds.size.width + 1) {
            NSLog(@"Clipped Sailing text: %@", label.stringValue);
            return false;
        }
        labels++;
    }
    return labels == 6;
}

// Fake AppKit event source and window object used only by the fixture process.
// Nothing here orders a window, activates an application, or touches power state.

@interface FixtureSailEvent : NSObject {
@public
    NSUInteger _kind;
    unsigned short _code;
    id _eventWindow;
    id _stop;
}
@end

@implementation FixtureSailEvent
- (NSUInteger)type { return _kind; }
- (unsigned short)keyCode { return _code; }
- (id)window { return _eventWindow; }
@end

@interface FixtureSailWindow : NSObject {
@public
    BOOL _visible;
}
- (BOOL)isVisible;
@end

@implementation FixtureSailWindow
- (BOOL)isVisible { return _visible; }
@end

@interface FixtureSailApp : NSObject {
@public
    NSMutableArray<FixtureSailEvent *> *_queue;
    uint64_t _processed;
    uint64_t _waitPeeks;
    uint64_t _immediatePeeks;
}
@end

@implementation FixtureSailApp
- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = [NSMutableArray array];
    }
    return self;
}

- (id)nextEventMatchingMask:(NSUInteger)mask
                  untilDate:(NSDate *)date
                     inMode:(NSString *)mode
                    dequeue:(BOOL)deqFlag {
    (void)mask;
    (void)mode;
    if (date != nil && [date timeIntervalSinceNow] > 0.5) {
        _waitPeeks += 1;
    } else {
        _immediatePeeks += 1;
    }
    FixtureSailEvent *event = _queue.firstObject;
    if (event != nil && deqFlag) {
        [_queue removeObjectAtIndex:0];
    }
    return event;
}

- (NSInteger)runModalSession:(void *)session {
    (void)session;
    FixtureSailEvent *event = _queue.firstObject;
    if (event == nil) return NSModalResponseContinue;
    if (event->_stop != nil) {
        [event->_stop performClick:event->_stop];
    }
    [_queue removeObjectAtIndex:0];
    _processed += 1;
    return NSModalResponseContinue;
}
@end

static FixtureSailApp *gFixtureSailApp;
static FixtureSailWindow *gFixtureSailWindow;
static FixtureSailWindow *gFixtureSailOtherWindow;

static uint64_t FixtureRawPointer(id object) {
    return (uint64_t)(uintptr_t)(__bridge void *)object;
}

uint64_t fixture_sail_app_new(void) {
    if (gFixtureSailApp == nil) gFixtureSailApp = [[FixtureSailApp alloc] init];
    return FixtureRawPointer(gFixtureSailApp);
}

uint64_t fixture_sail_window_new(void) {
    if (gFixtureSailWindow == nil) {
        gFixtureSailWindow = [[FixtureSailWindow alloc] init];
        gFixtureSailWindow->_visible = YES;
        return FixtureRawPointer(gFixtureSailWindow);
    }
    if (gFixtureSailOtherWindow == nil) {
        gFixtureSailOtherWindow = [[FixtureSailWindow alloc] init];
        gFixtureSailOtherWindow->_visible = YES;
        return FixtureRawPointer(gFixtureSailOtherWindow);
    }
    return 0;
}

void fixture_sail_reset(void *rawApp, void *rawWindow, void *rawOther) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    FixtureSailWindow *window = (__bridge FixtureSailWindow *)rawWindow;
    FixtureSailWindow *other = (__bridge FixtureSailWindow *)rawOther;
    if (app != nil && app->_queue != nil) {
        [app->_queue removeAllObjects];
        app->_processed = 0;
        app->_waitPeeks = 0;
        app->_immediatePeeks = 0;
    }
    if (window != nil) window->_visible = YES;
    if (other != nil) other->_visible = YES;
}

bool fixture_sail_queue(void *rawApp, uint64_t kind, uint64_t code,
                        void *rawWindow, void *rawStop, uint64_t clickStop, uint64_t hasWindow) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    if (app == nil || app->_queue == nil) return false;
    FixtureSailEvent *event = [[FixtureSailEvent alloc] init];
    event->_kind = (NSUInteger)kind;
    event->_code = (unsigned short)code;
    event->_eventWindow = hasWindow != 0 ? (__bridge id)rawWindow : nil;
    event->_stop = clickStop != 0 ? (__bridge id)rawStop : nil;
    [app->_queue addObject:event];
    return true;
}

uint64_t fixture_sail_queue_count(void *rawApp) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    if (app == nil || app->_queue == nil) return 0;
    return (uint64_t)app->_queue.count;
}

uint64_t fixture_sail_processed(void *rawApp) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    if (app == nil) return 0;
    return app->_processed;
}

uint64_t fixture_sail_wait_peeks(void *rawApp) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    if (app == nil) return 0;
    return app->_waitPeeks;
}

uint64_t fixture_sail_immediate_peeks(void *rawApp) {
    FixtureSailApp *app = (__bridge FixtureSailApp *)rawApp;
    if (app == nil) return 0;
    return app->_immediatePeeks;
}

void fixture_note(const char *message) {
    fprintf(stderr, "%s\n", message != NULL ? message : "(fixture note)");
    fflush(stderr);
}
