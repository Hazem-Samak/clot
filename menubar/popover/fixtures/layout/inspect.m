#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Offscreen inspection helper for the native layout fixture. It only creates
// in-process AppKit views and tests them with synthetic keys; it never opens windows,
// prompts, preferences, History files, hardware or network connections. PNG
// output is written only when CLOT_LAYOUT_OUTPUT names an existing directory.

static const char *g_case = "layout";
static char g_output[4096];
static int g_have_output = 0;

static void failf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void failf(const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    fprintf(stderr, "layout[%s]: ", g_case);
    vfprintf(stderr, fmt, args);
    fprintf(stderr, "\n");
    va_end(args);
}

static NSString *ns_from_c(const char *text) {
    if (text == NULL) { return @""; }
    NSString *value = [NSString stringWithUTF8String:text];
    return value ?: @"";
}

static NSString *action_name(id object) {
    SEL action = [object respondsToSelector:@selector(action)] ? [object action] : NULL;
    return action ? NSStringFromSelector(action) : @"";
}

static NSString *a11y_label(id object) {
    if ([object respondsToSelector:@selector(accessibilityLabel)]) {
        id value = [object accessibilityLabel];
        if ([value isKindOfClass:[NSString class]]) { return (NSString *)value; }
    }
    return @"";
}

static void collect_views(NSView *view, NSMutableArray<NSView *> *out) {
    [out addObject:view];
    // AppKit controls and boxes own private hosting subviews (zero/oversized
    // internal frames); inspect only the fixture's own view tree.
    if ([view isKindOfClass:[NSControl class]] || [view isKindOfClass:[NSBox class]] ||
        [view isKindOfClass:[NSImageView class]]) {
        return;
    }
    for (NSView *child in [view subviews]) {
        collect_views(child, out);
    }
}

static NSArray<NSView *> *all_views(NSView *root) {
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    collect_views(root, views);
    return views;
}

static bool register_one_font(NSString *path) {
    NSURL *url = [NSURL fileURLWithPath:path];
    CFErrorRef error = NULL;
    bool ok = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error);
    if (!ok) {
        NSString *detail = error ? [(__bridge NSError *)error localizedDescription] : @"unknown error";
        failf("font registration failed for %s: %s", path.UTF8String, detail.UTF8String);
        if (error) { CFRelease(error); }
        return false;
    }
    return true;
}

bool clot_layout_init(void) {
    @autoreleasepool {
        const char *fonts = getenv("CLOT_LAYOUT_FONTS");
        if (fonts == NULL || fonts[0] == '\0') {
            failf("CLOT_LAYOUT_FONTS is not set");
            return false;
        }
        NSString *font_dir = ns_from_c(fonts);
        if (!register_one_font([font_dir stringByAppendingPathComponent:@"OpenMono-Regular.ttf"]) ||
            !register_one_font([font_dir stringByAppendingPathComponent:@"OpenMono-SemiBold.ttf"])) {
            return false;
        }
        if ([NSFont fontWithName:@"OpenMono-Regular" size:12.0] == nil ||
            [NSFont fontWithName:@"OpenMono-SemiBold" size:12.0] == nil) {
            failf("OpenMono fonts were not available after process-local registration");
            return false;
        }
        const char *output = getenv("CLOT_LAYOUT_OUTPUT");
        if (output != NULL && output[0] != '\0') {
            NSString *out_path = ns_from_c(output);
            BOOL is_dir = NO;
            if (![[NSFileManager defaultManager] fileExistsAtPath:out_path isDirectory:&is_dir] || !is_dir) {
                failf("output path is not an existing directory: %s", output);
                return false;
            }
            if (strlen(output) >= sizeof(g_output)) {
                failf("output path is too long");
                return false;
            }
            strcpy(g_output, output);
            g_have_output = 1;
        }
        return true;
    }
}

void clot_layout_begin_case(const char *name) {
    g_case = (name != NULL) ? name : "layout";
}

bool clot_layout_set_appearance(bool dark) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        NSAppearance *appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        if (app == nil || appearance == nil) {
            failf("cannot resolve NSApplication/NSAppearance");
            return false;
        }
        [app setAppearance:appearance];
        return true;
    }
}

bool clot_layout_expect_appearance(id object, bool dark) {
    @autoreleasepool {
        NSView *view = (NSView *)object;
        NSAppearance *appearance = [view effectiveAppearance];
        NSArray<NSAppearanceName> *names = @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua];
        NSAppearanceName best = [appearance bestMatchFromAppearancesWithNames:names];
        NSAppearanceName want = dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        if (best == nil || ![best isEqualToString:want]) {
            failf("expected %s appearance, got %s", want.UTF8String, best ? best.UTF8String : "(nil)");
            return false;
        }
        return true;
    }
}

static bool close_enough(double a, double b, double tol) {
    return isfinite(a) && isfinite(b) && fabs(a - b) <= tol;
}

bool clot_layout_check_tree(id object, double width, double height) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        if (root == nil) {
            failf("root view is nil");
            return false;
        }
        NSRect root_frame = root.frame;
        if (!close_enough(NSMinX(root_frame), 0.0, 0.01) || !close_enough(NSMinY(root_frame), 0.0, 0.01) ||
            !close_enough(NSWidth(root_frame), width, 0.01) || !close_enough(NSHeight(root_frame), height, 0.01)) {
            failf("root frame is {{%.2f, %.2f}, {%.2f, %.2f}}, expected {{0, 0}, {%.2f, %.2f}}",
                  NSMinX(root_frame), NSMinY(root_frame), NSWidth(root_frame), NSHeight(root_frame), width, height);
            return false;
        }
        int problems = 0;
        NSMutableSet<NSString *> *shortcuts = [NSMutableSet set];
        NSArray<NSView *> *views = root.subviews;
        for (NSView *view in views) {
            if (view == root) { continue; }
            NSRect frame = view.frame;
            NSString *cls = NSStringFromClass([view class]);
            if (!isfinite(NSMinX(frame)) || !isfinite(NSMinY(frame)) ||
                !isfinite(NSWidth(frame)) || !isfinite(NSHeight(frame)) ||
                NSWidth(frame) <= 0.0 || NSHeight(frame) <= 0.0) {
                failf("%s has invalid frame {{%.2f, %.2f}, {%.2f, %.2f}}",
                      cls.UTF8String, NSMinX(frame), NSMinY(frame), NSWidth(frame), NSHeight(frame));
                problems += 1;
                if (problems >= 25) { return false; }
                continue;
            }
            NSRect in_root = [view convertRect:view.bounds toView:root];
            const double tol = 0.05;
            if (NSMinX(in_root) < -tol || NSMinY(in_root) < -tol ||
                NSMaxX(in_root) > width + tol || NSMaxY(in_root) > height + tol) {
                failf("%s frame in root {{%.2f, %.2f}, {%.2f, %.2f}} exceeds %.0fx%.0f canvas",
                      cls.UTF8String, NSMinX(in_root), NSMinY(in_root), NSWidth(in_root), NSHeight(in_root), width, height);
                problems += 1;
                if (problems >= 25) { return false; }
            }
            if ([view isKindOfClass:[NSTextField class]]) {
                NSTextField *field = (NSTextField *)view;
                NSString *text = field.stringValue;
                if (text.length == 0) { continue; }
                NSAttributedString *attr = field.attributedStringValue;
                NSCell *cell = field.cell;
                NSLineBreakMode mode = cell.lineBreakMode;
                if (mode == NSLineBreakByWordWrapping || mode == NSLineBreakByCharWrapping) {
                    NSSize needed = [cell cellSizeForBounds:NSMakeRect(0.0, 0.0, NSWidth(frame), CGFLOAT_MAX)];
                    if (needed.height > NSHeight(frame) + 0.75) {
                        failf("wrapped label may clip: \"%s\" frame %.2fx%.2f needs height %.2f",
                              text.UTF8String, NSWidth(frame), NSHeight(frame), needed.height);
                        problems += 1;
                    }
                    if (needed.width > NSWidth(frame) + 0.75) {
                        failf("wrapped label is wider than its frame: \"%s\" needs width %.2f in frame %.2f",
                              text.UTF8String, needed.width, NSWidth(frame));
                        problems += 1;
                    }
                } else {
                    NSSize text_size = attr.size;
                    if (text_size.width > NSWidth(frame) + 0.75) {
                        failf("single-line label may truncate: \"%s\" text %.2f wide in frame %.2f",
                              text.UTF8String, text_size.width, NSWidth(frame));
                        problems += 1;
                    }
                    if (text_size.height > NSHeight(frame) + 0.75) {
                        failf("single-line label may clip vertically: \"%s\" text %.2f high in frame %.2f",
                              text.UTF8String, text_size.height, NSHeight(frame));
                        problems += 1;
                    }
                }
                if (problems >= 25) { return false; }
            } else if ([view isKindOfClass:[NSButton class]] && ![(NSSwitch *)view isKindOfClass:[NSSwitch class]]) {
                NSButton *button = (NSButton *)view;
                if (button.keyEquivalent.length > 0) {
                    NSString *key = [NSString stringWithFormat:@"%lu:%@",
                        (unsigned long)button.keyEquivalentModifierMask, button.keyEquivalent.lowercaseString];
                    if ([shortcuts containsObject:key]) {
                        failf("duplicate shortcut on %s", action_name(button).UTF8String);
                        problems += 1;
                    }
                    [shortcuts addObject:key];
                    if (a11y_label(button).length == 0 || button.accessibilityHelp.length == 0) {
                        failf("shortcut on %s needs a label and accessibility help", action_name(button).UTF8String);
                        problems += 1;
                    }
                }
                NSString *title = button.title;
                if (title.length > 0) {
                    NSSize text_size = button.attributedTitle.size;
                    if (text_size.width > NSWidth(frame) + 0.75) {
                        failf("button title may clip: \"%s\" text %.2f wide in frame %.2f",
                              title.UTF8String, text_size.width, NSWidth(frame));
                        problems += 1;
                    }
                    if (text_size.height > NSHeight(frame) + 0.75) {
                        failf("button title may clip vertically: \"%s\" text %.2f high in frame %.2f",
                              title.UTF8String, text_size.height, NSHeight(frame));
                        problems += 1;
                    }
                }
                if (problems >= 25) { return false; }
            } else if ([view isKindOfClass:[NSSegmentedControl class]]) {
                NSSegmentedControl *seg = (NSSegmentedControl *)view;
                NSFont *font = seg.font;
                for (NSInteger i = 0; i < seg.segmentCount; i += 1) {
                    NSString *label = [seg labelForSegment:i] ?: @"";
                    if (label.length == 0) {
                        failf("segmented control has an empty segment label at index %ld", (long)i);
                        problems += 1;
                        continue;
                    }
                    NSDictionary<NSAttributedStringKey, id> *attrs = font ? @{NSFontAttributeName: font} : @{};
                    NSSize text_size = [label sizeWithAttributes:attrs];
                    CGFloat slot = [seg widthForSegment:i];
                    if (text_size.width > slot + 0.75) {
                        failf("segment label may clip: \"%s\" text %.2f wide in slot %.2f",
                              label.UTF8String, text_size.width, slot);
                        problems += 1;
                    }
                }
                if (problems >= 25) { return false; }
            }
        }
        if (problems > 0) {
            failf("%d layout problem(s) detected", problems);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_a11y(id object, const char *expected) {
    @autoreleasepool {
        NSString *actual = a11y_label((id)object);
        NSString *want = ns_from_c(expected);
        if (![actual isEqualToString:want]) {
            failf("accessibility label is \"%s\", expected \"%s\"", actual.UTF8String, want.UTF8String);
            return false;
        }
        return true;
    }
}

// Verify the actual accessible control, independently of its tooltip.
bool clot_layout_expect_day(id object, long tag, const char *needle, bool selected) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:NSButton.class] || view.tag != tag ||
                ![action_name(view) isEqualToString:@"clotTrendsDay:"]) { continue; }
            NSString *label = a11y_label(view);
            if (!view.isAccessibilityElement || ![(NSButton *)view isEnabled] ||
                ![label containsString:ns_from_c(needle)] ||
                [label containsString:@" Selected."] != selected) {
                failf("unexpected calendar button %ld: %s", tag, label.UTF8String);
                return false;
            }
            return true;
        }
        failf("calendar button %ld missing", tag);
        return false;
    }
}

bool clot_layout_expect_help(id object, const char *action, const char *needle) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *selector = ns_from_c(action);
        NSString *text = ns_from_c(needle);
        for (NSView *view in all_views(root)) {
            if (selector.length ? ![action_name(view) isEqualToString:selector] : view != root) { continue; }
            if ([view.accessibilityHelp containsString:text]) { return true; }
        }
        failf("accessibility help for %s missing \"%s\"", selector.length ? action : "root", needle);
        return false;
    }
}

bool clot_layout_expect_a11y_contains(id object, const char *needle, long min_count) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want = ns_from_c(needle);
        long count = 0;
        for (NSView *view in all_views(root)) {
            NSString *label = a11y_label(view);
            if (label.length > 0 && [label rangeOfString:want].location != NSNotFound) { count += 1; }
            NSString *tip = view.toolTip;
            if (tip.length > 0 && [tip rangeOfString:want].location != NSNotFound) { count += 1; }
        }
        if (count < min_count) {
            failf("only %ld view label/tooltip match(es) for \"%s\", expected at least %ld",
                  count, want.UTF8String, min_count);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_text_count_at_least(id object, const char *text);

bool clot_layout_expect_text_count(id object, const char *text, long expected_count) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want = ns_from_c(text);
        long count = 0;
        for (NSView *view in all_views(root)) {
            if ([view isKindOfClass:[NSTextField class]] &&
                [((NSTextField *)view).stringValue isEqualToString:want]) {
                count += 1;
            }
        }
        if (count != expected_count) {
            failf("text \"%s\" appears %ld time(s), expected %ld", want.UTF8String, count, expected_count);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_text_count_at_least(id object, const char *text) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want = ns_from_c(text);
        for (NSView *view in all_views(root)) {
            if ([view isKindOfClass:[NSTextField class]] &&
                [((NSTextField *)view).stringValue isEqualToString:want]) {
                return true;
            }
        }
        failf("text not found: \"%s\"", want.UTF8String);
        return false;
    }
}

bool clot_layout_expect_detail(id object, const char *text, const char *needle) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_text = ns_from_c(text);
        NSString *want_needle = ns_from_c(needle);
        bool found_text = false;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSTextField class]]) { continue; }
            NSTextField *field = (NSTextField *)view;
            if (![field.stringValue isEqualToString:want_text]) { continue; }
            found_text = true;
            NSString *tip = field.toolTip ?: @"";
            NSString *label = a11y_label(field);
            if ([tip rangeOfString:want_needle].location != NSNotFound ||
                [label rangeOfString:want_needle].location != NSNotFound) {
                return true;
            }
        }
        if (!found_text) {
            failf("detail check: text not found: \"%s\"", want_text.UTF8String);
        } else {
            failf("detail check: text \"%s\" lacks tooltip/accessibility detail containing \"%s\"",
                  want_text.UTF8String, want_needle.UTF8String);
        }
        return false;
    }
}

bool clot_layout_expect_button(id object, const char *title, const char *action, int enabled, const char *key_token, long modifiers) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_title = ns_from_c(title);
        NSString *want_action = ns_from_c(action);
        NSString *want_key = nil;
        if (key_token != NULL) {
            if (strcmp(key_token, "return") == 0) { want_key = @"\r"; }
            else if (strcmp(key_token, "escape") == 0) { want_key = @"\x1b"; }
            else { want_key = ns_from_c(key_token); }
        }
        long matches = 0;
        bool saw_title = false;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSSwitch class]]) { continue; }
            NSButton *button = (NSButton *)view;
            if (![button.title isEqualToString:want_title]) { continue; }
            saw_title = true;
            NSString *action_name_value = action_name(button);
            if (![action_name_value isEqualToString:want_action]) { continue; }
            matches += 1;
            if (button.target == nil) { failf("button \"%s\" has no target", want_title.UTF8String); return false; }
            if (enabled >= 0 && (button.isEnabled ? 1 : 0) != enabled) {
                failf("button \"%s\" enabled=%d, expected %d", want_title.UTF8String, button.isEnabled ? 1 : 0, enabled);
                return false;
            }
            if (want_key != nil) {
                NSString *actual_key = button.keyEquivalent ?: @"";
                if (![actual_key isEqualToString:want_key]) {
                    failf("button \"%s\" key equivalent is \"%s\", expected \"%s\"",
                          want_title.UTF8String, actual_key.UTF8String, want_key.UTF8String);
                    return false;
                }
                if (modifiers >= 0 && want_key.length > 0 &&
                    (long)button.keyEquivalentModifierMask != modifiers) {
                    failf("button \"%s\" modifier mask is %lu, expected %ld",
                          want_title.UTF8String, (unsigned long)button.keyEquivalentModifierMask, modifiers);
                    return false;
                }
            }
        }
        if (matches == 1) { return true; }
        if (matches == 0) {
            if (!saw_title) {
                failf("button not found: title \"%s\" action \"%s\"", want_title.UTF8String, want_action.UTF8String);
            } else {
                failf("button \"%s\" has a different action than \"%s\"", want_title.UTF8String, want_action.UTF8String);
            }
        } else {
            failf("button \"%s\" action \"%s\" matched %ld times, expected 1",
                  want_title.UTF8String, want_action.UTF8String, matches);
        }
        return false;
    }
}

bool clot_layout_expect_button_count(id object, const char *title, const char *action, long expected_count) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_title = ns_from_c(title);
        NSString *want_action = ns_from_c(action);
        long count = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSSwitch class]]) { continue; }
            NSButton *button = (NSButton *)view;
            if ([button.title isEqualToString:want_title] &&
                [action_name(button) isEqualToString:want_action]) {
                count += 1;
            }
        }
        if (count != expected_count) {
            failf("button \"%s\" action \"%s\" count is %ld, expected %ld",
                  want_title.UTF8String, want_action.UTF8String, count, expected_count);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_action_count(id object, const char *action, long expected_count) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_action = ns_from_c(action);
        long count = 0;
        for (NSView *view in all_views(root)) {
            if ([view isKindOfClass:[NSButton class]] && ![(NSSwitch *)view isKindOfClass:[NSSwitch class]]) {
                if ([action_name(view) isEqualToString:want_action]) { count += 1; }
            }
        }
        if (count != expected_count) {
            failf("buttons with action \"%s\": %ld, expected %ld",
                  want_action.UTF8String, count, expected_count);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_switch(id object, const char *a11y, int state, int enabled, const char *action) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_a11y = ns_from_c(a11y);
        NSString *want_action = ns_from_c(action);
        long matches = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSSwitch class]]) { continue; }
            NSSwitch *toggle = (NSSwitch *)view;
            if (![a11y_label(toggle) isEqualToString:want_a11y]) { continue; }
            matches += 1;
            if ((NSInteger)toggle.state != state) {
                failf("switch \"%s\" state is %ld, expected %d", want_a11y.UTF8String, (long)toggle.state, state);
                return false;
            }
            if ((toggle.isEnabled ? 1 : 0) != enabled) {
                failf("switch \"%s\" enabled=%d, expected %d", want_a11y.UTF8String, toggle.isEnabled ? 1 : 0, enabled);
                return false;
            }
            if (![action_name(toggle) isEqualToString:want_action]) {
                failf("switch \"%s\" action is \"%s\", expected \"%s\"",
                      want_a11y.UTF8String, action_name(toggle).UTF8String, want_action.UTF8String);
                return false;
            }
            if (toggle.target == nil || toggle.action == NULL) {
                failf("switch \"%s\" has no target/action", want_a11y.UTF8String);
                return false;
            }
        }
        if (matches != 1) {
            failf("switch \"%s\" matched %ld times, expected 1", want_a11y.UTF8String, matches);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_plan_popup(id object, const char *action, long tag, const char *a11y, long selected) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_action = ns_from_c(action);
        NSString *want_a11y = ns_from_c(a11y);
        long matches = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSPopUpButton class]]) { continue; }
            NSPopUpButton *picker = (NSPopUpButton *)view;
            if (![action_name(picker) isEqualToString:want_action]) { continue; }
            if (picker.tag != tag) { continue; }
            if (![a11y_label(picker) isEqualToString:want_a11y]) { continue; }
            matches += 1;
            if (picker.target == nil || !picker.isEnabled) {
                failf("popup \"%s\" has no target or is disabled", want_a11y.UTF8String);
                return false;
            }
            if (picker.indexOfSelectedItem != selected) {
                failf("popup \"%s\" selected %ld, expected %ld", want_a11y.UTF8String,
                      (long)picker.indexOfSelectedItem, selected);
                return false;
            }
        }
        if (matches != 1) {
            failf("popup action \"%s\" tag %ld \"%s\" matched %ld times, expected 1",
                  want_action.UTF8String, tag, want_a11y.UTF8String, matches);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_switch_tag(id object, const char *a11y, long tag, int state, int enabled, const char *action) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_a11y = ns_from_c(a11y);
        NSString *want_action = ns_from_c(action);
        long matches = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSSwitch class]]) { continue; }
            NSSwitch *toggle = (NSSwitch *)view;
            if (![a11y_label(toggle) isEqualToString:want_a11y]) { continue; }
            matches += 1;
            if (toggle.tag != tag) {
                failf("switch \"%s\" tag is %ld, expected %ld", want_a11y.UTF8String, (long)toggle.tag, tag);
                return false;
            }
            if ((NSInteger)toggle.state != state || ((toggle.isEnabled ? 1 : 0) != enabled)) {
                failf("switch \"%s\" state/enabled mismatch", want_a11y.UTF8String);
                return false;
            }
            if (![action_name(toggle) isEqualToString:want_action] ||
                toggle.target == nil || toggle.action == NULL) {
                failf("switch \"%s\" action \"%s\" mismatch", want_a11y.UTF8String, action_name(toggle).UTF8String);
                return false;
            }
        }
        if (matches != 1) {
            failf("tagged switch \"%s\" matched %ld times, expected 1", want_a11y.UTF8String, matches);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_segmented(id object, const char *labels, long selected, int enabled, const char *action) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_labels = ns_from_c(labels);
        NSString *want_action = ns_from_c(action);
        long matches = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSSegmentedControl class]]) { continue; }
            NSSegmentedControl *seg = (NSSegmentedControl *)view;
            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            for (NSInteger i = 0; i < seg.segmentCount; i += 1) {
                [parts addObject:[seg labelForSegment:i] ?: @""];
            }
            NSString *joined = [parts componentsJoinedByString:@"|"];
            if (![joined isEqualToString:want_labels]) { continue; }
            matches += 1;
            if (seg.selectedSegment != selected) {
                failf("segmented \"%s\" selected=%ld, expected %ld",
                      want_labels.UTF8String, (long)seg.selectedSegment, selected);
                return false;
            }
            if ((seg.isEnabled ? 1 : 0) != enabled) {
                failf("segmented \"%s\" enabled=%d, expected %d", want_labels.UTF8String, seg.isEnabled ? 1 : 0, enabled);
                return false;
            }
            if (![action_name(seg) isEqualToString:want_action]) {
                failf("segmented \"%s\" action is \"%s\", expected \"%s\"",
                      want_labels.UTF8String, action_name(seg).UTF8String, want_action.UTF8String);
                return false;
            }
            if (seg.target == nil) {
                failf("segmented \"%s\" has no target", want_labels.UTF8String);
                return false;
            }
        }
        if (matches != 1) {
            failf("segmented control \"%s\" matched %ld times, expected 1", want_labels.UTF8String, matches);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_popup(id object, const char *action, const char *items, long selected, long enabled, const char *a11y) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_action = ns_from_c(action);
        NSString *want_items = ns_from_c(items);
        NSString *want_a11y = ns_from_c(a11y);
        long matches = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSPopUpButton class]]) { continue; }
            NSPopUpButton *popup = (NSPopUpButton *)view;
            if (![action_name(popup) isEqualToString:want_action]) { continue; }
            matches += 1;
            if (popup.target == nil) {
                failf("popup %s has no target", action);
                return false;
            }
            if (enabled >= 0 && (popup.isEnabled ? 1 : 0) != enabled) {
                failf("popup %s enabled=%d, expected %ld", action, popup.isEnabled ? 1 : 0, enabled);
                return false;
            }
            NSArray<NSString *> *titles = [popup itemTitles] ?: @[];
            NSString *joined = [titles componentsJoinedByString:@"|"];
            if (![joined isEqualToString:want_items]) {
                failf("popup %s items are \"%s\", expected \"%s\"", action, joined.UTF8String, want_items.UTF8String);
                return false;
            }
            if (selected < 0 || selected >= (long)titles.count || popup.indexOfSelectedItem != selected) {
                failf("popup %s selected index is %ld, expected %ld", action, (long)popup.indexOfSelectedItem, selected);
                return false;
            }
            if (![popup.title isEqualToString:titles[(NSUInteger)selected]]) {
                failf("popup %s title \"%s\" differs from selected item \"%s\"",
                      action, popup.title.UTF8String, titles[(NSUInteger)selected].UTF8String);
                return false;
            }
            NSString *label = a11y_label(popup);
            if (![label isEqualToString:want_a11y]) {
                failf("popup %s accessibility label is \"%s\", expected \"%s\"", action, label.UTF8String, want_a11y.UTF8String);
                return false;
            }
            if (popup.accessibilityHelp.length == 0 || popup.toolTip.length == 0) {
                failf("popup %s is missing accessibility help or tooltip", action);
                return false;
            }
        }
        if (matches != 1) {
            failf("popup action \"%s\" matched %ld times, expected 1", action, matches);
            return false;
        }
        return true;
    }
}

bool clot_layout_expect_tag_range(id object, const char *action, long first, long count) {
    @autoreleasepool {
        NSView *root = (NSView *)object;
        NSString *want_action = ns_from_c(action);
        NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
        long total = 0;
        for (NSView *view in all_views(root)) {
            if (![view isKindOfClass:[NSButton class]] || [view isKindOfClass:[NSSwitch class]]) { continue; }
            NSButton *button = (NSButton *)view;
            if (![action_name(button) isEqualToString:want_action]) { continue; }
            total += 1;
            if (button.target == nil) {
                failf("tagged button action \"%s\" has no target", want_action.UTF8String);
                return false;
            }
            if (a11y_label(button).length == 0 || button.accessibilityHelp.length == 0) {
                failf("tagged button %s (%ld) missing label or help", want_action.UTF8String, (long)button.tag);
                return false;
            }
            if (!button.isAccessibilityElement || !button.isEnabled) {
                failf("inaccessible or disabled button %s (%ld)", action, (long)button.tag);
                return false;
            }
            if ([want_action isEqualToString:@"clotTrendsDay:"]) {
                NSUInteger labels = 0;
                for (NSView *sibling in button.superview.subviews) {
                    if (![sibling isKindOfClass:NSTextField.class] ||
                        !NSIntersectsRect(button.frame, sibling.frame)) { continue; }
                    if (sibling.isAccessibilityElement) {
                        failf("decorative calendar label exposed for day %ld", (long)button.tag);
                        return false;
                    }
                    labels++;
                }
                if (labels != 2) {
                    failf("calendar day %ld: %lu decorative labels, expected 2", (long)button.tag, (unsigned long)labels);
                    return false;
                }
            }
            [seen addObject:@(button.tag)];
        }
        if (total != count || (long)seen.count != count) {
            failf("action \"%s\" tag buttons: total %ld unique %ld, expected %ld unique",
                  want_action.UTF8String, total, (long)seen.count, count);
            return false;
        }
        for (long i = 0; i < count; i += 1) {
            if (![seen containsObject:@(first + i)]) {
                failf("action \"%s\" missing tag %ld", want_action.UTF8String, first + i);
                return false;
            }
        }
        return true;
    }
}

// Synthetic key equivalents go directly to an offscreen view tree. Replace
// every shortcut target with a local counter prior to sending the event.
@interface ClotKeyProbe : NSObject
@property (nonatomic, weak) id sender;
@property (nonatomic) NSUInteger count;
@end
@implementation ClotKeyProbe
- (void)takeKey:(id)sender { self.sender = sender; self.count += 1; }
@end

static bool is_picker_shortcut(id object) {
    return [object isKindOfClass:NSButton.class] &&
        [action_name(object) isEqualToString:@"clotPickShortcut:"];
}

// Run last: this fixture releases the tree immediately after checking it.
// No event is posted to NSApplication or the system event queue.
static bool check_command_keys(NSView *root) {
    NSMutableArray<NSButton *> *keys = [NSMutableArray array];
    NSMutableArray<NSButton *> *pick_shortcuts = [NSMutableArray array];
    NSSegmentedControl *picker = nil;
    for (NSView *view in all_views(root)) {
        if ([view isKindOfClass:NSButton.class] && ((NSButton *)view).keyEquivalent.length > 0) {
            [keys addObject:(NSButton *)view];
        }
        if (is_picker_shortcut(view)) {
            [pick_shortcuts addObject:(NSButton *)view];
        }
        if ([view isKindOfClass:NSSegmentedControl.class] &&
            [action_name(view) isEqualToString:@"clotPick:"]) {
            picker = (NSSegmentedControl *)view;
        }
    }
    // Every popover content tree has the real picker and five 1x1
    // accessibility-hidden Command+1..5 carriers that mirror its enabled state.
    if (picker != nil) {
        if (pick_shortcuts.count != 5) {
            failf("picker has %lu picker shortcut carriers, expected 5",
                  (unsigned long)pick_shortcuts.count);
            return false;
        }
        if (picker.isEnabled && !picker.acceptsFirstResponder) {
            failf("enabled picker does not accept first responder");
            return false;
        }
        bool shortcut_hint = picker.isEnabled;
        if ([picker.accessibilityHelp containsString:@"⌘1–⌘5"] != shortcut_hint) {
            failf("picker help shortcut hint mismatch (enabled %d)", picker.isEnabled ? 1 : 0);
            return false;
        }
        if ([root.accessibilityHelp containsString:@"⌘1–⌘5"] != shortcut_hint) {
            failf("root help shortcut hint mismatch (enabled %d)", picker.isEnabled ? 1 : 0);
            return false;
        }
        NSMutableSet<NSNumber *> *seen_tags = [NSMutableSet set];
        for (NSButton *b in pick_shortcuts) {
            long index = (long)b.tag - 11220;
            if (index < 0 || index >= 5) {
                failf("picker shortcut has out-of-range tag %ld", (long)b.tag);
                return false;
            }
            if ([seen_tags containsObject:@(b.tag)]) {
                failf("duplicate picker shortcut tag %ld", (long)b.tag);
                return false;
            }
            [seen_tags addObject:@(b.tag)];
            NSString *want_key = [NSString stringWithFormat:@"%ld", index + 1];
            if (![b.keyEquivalent isEqualToString:want_key]) {
                failf("picker shortcut tag %ld key is \"%s\", expected \"%s\"",
                      (long)b.tag, b.keyEquivalent.UTF8String, want_key.UTF8String);
                return false;
            }
            if (b.keyEquivalentModifierMask != NSEventModifierFlagCommand) {
                failf("picker shortcut %s modifier mask is %lu, expected Command only",
                      want_key.UTF8String, (unsigned long)b.keyEquivalentModifierMask);
                return false;
            }
            if (b.isEnabled != picker.isEnabled) {
                failf("picker shortcut %s enabled=%d but picker enabled=%d",
                      want_key.UTF8String, b.isEnabled ? 1 : 0, picker.isEnabled ? 1 : 0);
                return false;
            }
            if (b.alphaValue != 0 || !b.refusesFirstResponder || b.isAccessibilityElement) {
                failf("picker shortcut %s must be hidden from accessibility", want_key.UTF8String);
                return false;
            }
            long value = 80 + index * 5;
            NSString *want_label = [NSString stringWithFormat:@"Select %ld%% limit", value];
            if (![a11y_label(b) isEqualToString:want_label]) {
                failf("picker shortcut %s label is \"%s\", expected \"%s\"",
                      want_key.UTF8String, a11y_label(b).UTF8String, want_label.UTF8String);
                return false;
            }
            if (![b.accessibilityHelp containsString:[NSString stringWithFormat:@"⌘%ld", index + 1]] ||
                ![b.accessibilityHelp containsString:@"explicit confirmation"]) {
                failf("picker shortcut %s needs shortcut and explicit-confirmation help",
                      want_key.UTF8String);
                return false;
            }
            if (![b.toolTip containsString:@"explicit confirmation"]) {
                failf("picker shortcut %s needs explicit-confirmation tooltip", want_key.UTF8String);
                return false;
            }
        }
    } else if (pick_shortcuts.count != 0) {
        failf("picker shortcut carriers exist without an actual picker");
        return false;
    }

    ClotKeyProbe *probe = [ClotKeyProbe new];
    for (NSButton *b in keys) {
        b.target = probe;
        b.action = @selector(takeKey:);
    }
    for (NSButton *b in pick_shortcuts) {
        // An unmodified number must never select a limit.
        NSString *key = b.keyEquivalent ?: @"";
        NSEvent *unmodified = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:0 timestamp:1 windowNumber:0 context:nil
            characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:0];
        probe.count = 0;
        probe.sender = nil;
        BOOL handled_unmodified = [root performKeyEquivalent:unmodified];
        if (handled_unmodified || probe.count != 0) {
            failf("picker shortcut %s responded without Command", key.UTF8String);
            return false;
        }
    }
    for (NSButton *b in keys) {
        if ((b.keyEquivalentModifierMask & NSEventModifierFlagCommand) == 0) { continue; }
        NSString *key = b.keyEquivalent;
        NSString *ch = (b.keyEquivalentModifierMask & NSEventModifierFlagShift) ? key.uppercaseString : key;
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:b.keyEquivalentModifierMask timestamp:1 windowNumber:0 context:nil
            characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:0];
        probe.count = 0;
        probe.sender = nil;
        BOOL handled = [root performKeyEquivalent:event];
        if (handled != b.isEnabled || probe.count != (NSUInteger)b.isEnabled ||
            (b.isEnabled && probe.sender != b)) {
            failf("shortcut dispatch mismatch for %s (enabled %d, handled %d, count %lu)", key.UTF8String,
                b.isEnabled, handled, (unsigned long)probe.count);
            return false;
        }
        if (b.keyEquivalentModifierMask & NSEventModifierFlagShift) {
            // A shifted shortcut must never intercept the unshifted command.
            NSEvent *plain = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                modifierFlags:NSEventModifierFlagCommand timestamp:1 windowNumber:0 context:nil
                characters:key.lowercaseString charactersIgnoringModifiers:key.lowercaseString
                isARepeat:NO keyCode:0];
            probe.count = 0;
            [root performKeyEquivalent:plain];
            if (probe.count && probe.sender == b) {
                failf("shortcut %s responded without Shift", key.UTF8String);
                return false;
            }
        }
    }
    return true;
}

bool clot_layout_render(id object, const char *filename) {
    @autoreleasepool {
        NSView *view = (NSView *)object;
        if (!g_have_output) { return check_command_keys(view); }
        NSString *name = ns_from_c(filename);
        if (name.length == 0 || [name rangeOfString:@"/"].location != NSNotFound) {
            failf("invalid snapshot filename");
            return false;
        }
        if ([view respondsToSelector:@selector(layoutSubtreeIfNeeded)]) {
            [view layoutSubtreeIfNeeded];
        }
        NSRect bounds = view.bounds;
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:bounds];
        if (rep == nil) {
            failf("bitmapImageRepForCachingDisplayInRect returned nil");
            return false;
        }
        [view cacheDisplayInRect:bounds toBitmapImageRep:rep];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (png == nil || png.length == 0) {
            failf("PNG encoding failed for %s", name.UTF8String);
            return false;
        }
        NSString *path = [ns_from_c(g_output) stringByAppendingPathComponent:name];
        NSError *error = nil;
        if (![png writeToFile:path options:NSDataWritingWithoutOverwriting error:&error]) {
            failf("cannot write snapshot %s: %s", path.UTF8String,
                  error ? error.localizedDescription.UTF8String : "unknown error");
            return false;
        }
        return check_command_keys(view);
    }
}
