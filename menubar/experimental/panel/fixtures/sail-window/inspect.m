#import <AppKit/AppKit.h>
#include <stdbool.h>

bool fixture_inspect(NSWindow *window, NSButton *stop) {
    if (window.visible || stop.tag || !stop.enabled || window.defaultButtonCell != stop.cell ||
        ![stop.keyEquivalent isEqual:@"\r"] || ![stop.accessibilityLabel isEqual:@"Stop Sailing"] ||
        ![stop.accessibilityHelp containsString:@"last saved limit"]) return false;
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
