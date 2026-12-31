#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include "pro_ui.h"

#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// ---------------------------------------------------------------------------
// Native AppKit presentation layer for Clot Basic and Clot Pro.
//
// This file is deliberately presentation-only: it never talks to hardware,
// PowerUI, SMAppService, the network or the Pro helper. User intent is
// delivered through the action/schedule callbacks supplied by the Blood
// runtime; state is rendered from the update functions in pro_ui.h.
// ---------------------------------------------------------------------------

static const CGFloat kPopoverWidth = 340.0;
static const CGFloat kPopoverHeight = 526.0;
static const CGFloat kSettingsWidth = 520.0;
static const CGFloat kSettingsHeight = 460.0;
static const CGFloat kCardRadius = 10.0;
static const NSInteger kScheduleSlotCount = 8;

@class ClotCardView;

// ---------------------------------------------------------------------------
// State mirrored from the Blood runtime.
// ---------------------------------------------------------------------------

typedef struct {
    int32_t soc;
    int32_t charging;
    int32_t external_power;
    int32_t stale;
    int32_t temp_centi_c;
    int32_t battery_mw;
    int32_t system_mw;
    int32_t health_pct;
    int32_t cycles;
} ClotTelemetryState;

typedef struct {
    int32_t mode;
    int32_t backend;
    int32_t macos_major;
    int32_t effective_limit;
    int32_t slider_min;
    int32_t slider_max;
    int32_t sailing_lower;
    int32_t target_pct;
    int32_t limit_clamped;
    int32_t mismatch_storm;
    int32_t helper_status;
    int32_t cal_step;
    int32_t topup_active;
    int32_t discharging_active;
    int32_t paused_active;
} ClotEngineState;

typedef struct {
    int32_t charge_limit;
    int32_t allow_below_80;
    int32_t sailing_enabled;
    int32_t sailing_delta;
    int32_t auto_discharge;
    int32_t discharge_floor;
    int32_t heat_enabled;
    int32_t heat_max_c;
    int32_t heat_hysteresis_s;
    int32_t cal_reserve;
    int32_t cal_hold_min;
    int32_t stop_on_sleep;
    int32_t keep_awake;
    int32_t led_mode;
} ClotSettingsState;

typedef struct {
    int32_t slot;
    int32_t enabled;
    int32_t weekday_mask;
    int32_t hour;
    int32_t minute;
    int32_t action_kind;
    int32_t arg1;
    int32_t arg2;
} ClotScheduleState;

typedef struct {
    int32_t powerui;
    int32_t goldengate;
    int32_t tahoe;
    int32_t preferences;
    int32_t magsafe_led;
    int32_t helper_connected;
} ClotCapsState;

static BOOL g_is_pro = NO;
static ClotProUIActionFn g_action_handler = NULL;
static ClotProUIScheduleFn g_schedule_handler = NULL;

static ClotTelemetryState g_tel;
static ClotEngineState g_eng;
static ClotSettingsState g_set;
static ClotScheduleState g_sched[8];
static ClotCapsState g_caps;

// Snapshot of the settings/limit used for the last engine telemetry push.
// When it still matches local state, g_eng.sailing_lower is authoritative.
static int32_t g_engine_sailing_limit = -1;
static int32_t g_engine_sailing_delta = -1;
static int32_t g_engine_allow_below = -1;
static BOOL g_engine_sailing_is_pro = NO;

static int32_t g_selected_tab = 0;
static int32_t g_selected_slot = 0;
static BOOL g_schedule_draft_dirty = NO;

// ---------------------------------------------------------------------------
// View references.
// ---------------------------------------------------------------------------

static NSPopover *g_popover = nil;
static NSViewController *g_popover_vc = nil;
static NSView *g_popover_root = nil;

static NSTextField *g_title_label = nil;
static NSTextField *g_soc_label = nil;
static NSTextField *g_power_label = nil;
static NSTextField *g_temp_value = nil;
static NSTextField *g_batt_power_value = nil;
static NSTextField *g_health_value = nil;
static NSTextField *g_cycles_value = nil;

static NSTextField *g_limit_readout = nil;
static NSTextField *g_limit_hint = nil;
static NSSlider *g_limit_slider = nil;
static NSButton *g_preset_buttons[4] = { nil, nil, nil, nil };

static NSButton *g_topup_button = nil;
static NSButton *g_pause_button = nil;
static NSButton *g_discharge_button = nil;

static NSTextField *g_mode_headline = nil;
static NSTextField *g_backend_badge = nil;
static NSTextField *g_mismatch_banner = nil;
static NSTextField *g_control_banner = nil;
static NSButton *g_control_action_button = nil;
static NSTextField *g_helper_banner = nil;
static NSButton *g_helper_banner_button = nil;

static NSButton *g_footer_settings_button = nil;
static NSButton *g_footer_schedules_button = nil;
static NSButton *g_refresh_button = nil;
static NSButton *g_quit_button = nil;

static NSWindow *g_settings_window = nil;
static NSSegmentedControl *g_tab_control = nil;
static NSView *g_tab_views[5] = { nil, nil, nil, nil, nil };

static NSTextField *g_settings_limit_readout = nil;
static NSTextField *g_settings_limit_hint = nil;
static NSSlider *g_settings_limit_slider = nil;

static NSView *g_allow_below_row = nil;
static NSSwitch *g_allow_below_switch = nil;
static NSView *g_keep_awake_row = nil;
static NSSwitch *g_keep_awake_switch = nil;
static NSView *g_stop_sleep_row = nil;
static NSSwitch *g_stop_sleep_switch = nil;

static NSSwitch *g_sailing_switch = nil;
static NSSlider *g_sailing_delta_slider = nil;
static NSTextField *g_sailing_delta_readout = nil;
static NSTextField *g_sailing_lower_label = nil;

static NSView *g_auto_discharge_row = nil;
static NSSwitch *g_auto_discharge_switch = nil;
static NSSlider *g_discharge_floor_slider = nil;
static NSTextField *g_discharge_floor_readout = nil;

static NSSwitch *g_heat_switch = nil;
static NSSlider *g_heat_temp_slider = nil;
static NSTextField *g_heat_temp_readout = nil;
static NSPopUpButton *g_heat_hysteresis_popup = nil;
static NSTextField *g_heat_detail_label = nil;

static NSView *g_cal_basic_note = nil;
static NSView *g_cal_pro_view = nil;
static ClotCardView *g_cal_step_boxes[4] = { nil, nil, nil, nil };
static NSTextField *g_cal_step_labels[4] = { nil, nil, nil, nil };
static NSTextField *g_cal_status_label = nil;
static NSPopUpButton *g_cal_reserve_popup = nil;
static NSPopUpButton *g_cal_hold_popup = nil;
static NSButton *g_cal_toggle_button = nil;

static NSSegmentedControl *g_slot_selector = nil;
static NSTextField *g_schedule_summary = nil;
static NSSwitch *g_schedule_enabled_switch = nil;
static NSPopUpButton *g_schedule_weekday_popup = nil;
static NSPopUpButton *g_schedule_hour_popup = nil;
static NSPopUpButton *g_schedule_minute_popup = nil;
static NSPopUpButton *g_schedule_action_popup = nil;
static NSPopUpButton *g_schedule_target_popup = nil;
static NSPopUpButton *g_schedule_upper_popup = nil;
static NSTextField *g_schedule_target_label = nil;
static NSTextField *g_schedule_upper_label = nil;
static NSButton *g_schedule_save_button = nil;
static NSTextField *g_schedule_error_label = nil;

static NSView *g_hardware_basic_view = nil;
static NSView *g_hardware_pro_view = nil;
static NSTextField *g_basic_edition_summary = nil;
static NSTextField *g_helper_status_label = nil;
static NSTextField *g_helper_detail_label = nil;
static NSButton *g_helper_primary_button = nil;
static NSButton *g_open_login_items_button = nil;
static NSTextField *g_cap_powerui_label = nil;
static NSTextField *g_cap_goldengate_label = nil;
static NSTextField *g_cap_tahoe_label = nil;
static NSTextField *g_cap_preferences_label = nil;
static NSTextField *g_cap_led_label = nil;
static NSSegmentedControl *g_led_control = nil;

// ---------------------------------------------------------------------------
// Small helpers.
// ---------------------------------------------------------------------------

static int32_t clamp_int(int32_t value, int32_t lo, int32_t hi) {
    if (value < lo) return lo;
    if (value > hi) return hi;
    return value;
}

static NSColor *clot_accent_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = [NSColor colorWithSRGBRed:(184.0 / 255.0)
                                    green:(41.0 / 255.0)
                                     blue:(47.0 / 255.0)
                                    alpha:1.0];
    }
    return color;
}

static NSColor *clot_amber_color(void) {
    return [NSColor systemOrangeColor];
}

static void emit_action(int32_t action, int32_t a, int32_t b, int32_t c) {
    if (g_action_handler != NULL) {
        g_action_handler(action, a, b, c);
    }
}

static void emit_schedule(int32_t slot, int32_t enabled, int32_t weekday_mask,
                          int32_t hour, int32_t minute, int32_t action_kind,
                          int32_t arg1, int32_t arg2) {
    if (g_schedule_handler != NULL) {
        g_schedule_handler(slot, enabled, weekday_mask, hour, minute,
                           action_kind, arg1, arg2);
    }
}

static int32_t switch_value(NSSwitch *control) {
    if (control == nil) return 0;
    return control.state == NSControlStateValueOn ? 1 : 0;
}

static void set_switch_value(NSSwitch *control, int32_t value) {
    if (control == nil) return;
    control.state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
}

static int32_t selected_tag(NSPopUpButton *popup) {
    if (popup == nil || popup.selectedItem == nil) return 0;
    return (int32_t)popup.selectedItem.tag;
}

static void select_popup_tag(NSPopUpButton *popup, int32_t tag) {
    if (popup == nil) return;
    if ([popup selectItemWithTag:(NSInteger)tag]) return;
    NSMenuItem *best = nil;
    NSInteger best_distance = NSIntegerMax;
    for (NSMenuItem *item in popup.itemArray) {
        NSInteger distance = labs((long)(item.tag - (NSInteger)tag));
        if (distance < best_distance) {
            best_distance = distance;
            best = item;
        }
    }
    if (best != nil) {
        [popup selectItem:best];
    }
}

static NSTextField *make_label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:text ?: @""];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = color ?: [NSColor labelColor];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    label.selectable = NO;
    label.editable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.translatesAutoresizingMaskIntoConstraints = YES;
    return label;
}

static NSTextField *make_wrapping_label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = make_label(text, size, weight, color);
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 0;
    NSTextFieldCell *cell = (NSTextFieldCell *)label.cell;
    cell.wraps = YES;
    cell.usesSingleLineMode = NO;
    return label;
}

// ---------------------------------------------------------------------------
// Controller declarations.
// ---------------------------------------------------------------------------

@interface ClotProUIController : NSObject
- (void)handleLimitSlider:(id)sender;
- (void)handlePreset:(id)sender;
- (void)handleTopUp:(id)sender;
- (void)handlePause:(id)sender;
- (void)handleDischarge:(id)sender;
- (void)handleControlAction:(id)sender;
- (void)handleSettingsButton:(id)sender;
- (void)handleHelperPrimary:(id)sender;
- (void)handleOpenLoginItems:(id)sender;
- (void)handleRefresh:(id)sender;
- (void)handleQuit:(id)sender;
- (void)handleAllowBelow80:(id)sender;
- (void)handleKeepAwake:(id)sender;
- (void)handleStopOnSleep:(id)sender;
- (void)handleSailingSwitch:(id)sender;
- (void)handleSailingDelta:(id)sender;
- (void)handleAutoDischargeSwitch:(id)sender;
- (void)handleDischargeFloorSlider:(id)sender;
- (void)handleHeatSwitch:(id)sender;
- (void)handleHeatTempSlider:(id)sender;
- (void)handleHeatHysteresis:(id)sender;
- (void)handleCalReserve:(id)sender;
- (void)handleCalHold:(id)sender;
- (void)handleCalToggle:(id)sender;
- (void)handleLedControl:(id)sender;
- (void)handleTabChange:(id)sender;
- (void)handleSlotChange:(id)sender;
- (void)handleScheduleActionChange:(id)sender;
- (void)handleScheduleSave:(id)sender;
@end

static ClotProUIController *g_controller = nil;

// ---------------------------------------------------------------------------
// Custom card view with rounded semantic background.
// ---------------------------------------------------------------------------

@interface ClotCardView : NSView
@property (strong, nonatomic) NSColor *fillOverride;
@property (strong, nonatomic) NSColor *borderOverride;
@end

@implementation ClotCardView
- (BOOL)isFlipped {
    return YES;
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    if (bounds.size.width <= 0.0 || bounds.size.height <= 0.0) return;
    NSRect rect = NSInsetRect(bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect
                                                         xRadius:kCardRadius
                                                         yRadius:kCardRadius];
    NSColor *fill = self.fillOverride ?: [NSColor controlBackgroundColor];
    [fill setFill];
    [path fill];
    NSColor *border = self.borderOverride ?: [NSColor separatorColor];
    [border setStroke];
    [path setLineWidth:1.0];
    [path stroke];
}
@end

@interface ClotFlippedView : NSView
@end

@implementation ClotFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

static NSButton *make_button(NSString *title, SEL action, NSControlSize size) {
    NSButton *button = [NSButton buttonWithTitle:title target:g_controller action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.controlSize = size;
    button.font = [NSFont systemFontOfSize:(size == NSControlSizeSmall ? 11.0 : 12.0)
                                    weight:NSFontWeightMedium];
    button.translatesAutoresizingMaskIntoConstraints = YES;
    return button;
}

static NSSwitch *make_switch(int32_t on, SEL action) {
    NSSwitch *control = [[NSSwitch alloc] initWithFrame:NSMakeRect(0, 0, 38, 22)];
    control.state = on != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    control.target = g_controller;
    control.action = action;
    control.controlSize = NSControlSizeSmall;
    control.translatesAutoresizingMaskIntoConstraints = YES;
    return control;
}

static NSPopUpButton *make_popup(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags, SEL action) {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 120, 26) pullsDown:NO];
    popup.controlSize = NSControlSizeSmall;
    popup.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    popup.target = g_controller;
    popup.action = action;
    popup.autoenablesItems = NO;
    popup.translatesAutoresizingMaskIntoConstraints = YES;
    for (NSUInteger i = 0; i < titles.count; i++) {
        [popup addItemWithTitle:titles[i]];
        NSMenuItem *item = popup.lastItem;
        item.tag = i < tags.count ? tags[i].integerValue : 0;
    }
    return popup;
}

// ---------------------------------------------------------------------------
// Label helpers.
// ---------------------------------------------------------------------------

static NSString *helper_status_label_text(int32_t status) {
    switch (status) {
        case CLOT_UI_HELPER_NOT_INSTALLED: return @"Helper not installed";
        case CLOT_UI_HELPER_ENABLED: return @"Helper enabled";
        case CLOT_UI_HELPER_REQUIRES_APPROVAL: return @"Approval required";
        case CLOT_UI_HELPER_DISCONNECTED: return @"Helper disconnected";
        case CLOT_UI_HELPER_UNSUPPORTED: return @"Helper unsupported";
        default: return @"Helper unknown";
    }
}

static NSString *helper_action_title_text(int32_t status) {
    switch (status) {
        case CLOT_UI_HELPER_NOT_INSTALLED: return @"Install Helper…";
        case CLOT_UI_HELPER_ENABLED: return @"Uninstall Helper…";
        case CLOT_UI_HELPER_REQUIRES_APPROVAL: return @"Open Login Items…";
        case CLOT_UI_HELPER_DISCONNECTED: return @"Reconnect";
        case CLOT_UI_HELPER_UNSUPPORTED: return @"Unavailable";
        default: return @"Unavailable";
    }
}

static NSString *helper_detail_text(int32_t status) {
    switch (status) {
        case CLOT_UI_HELPER_NOT_INSTALLED:
            return @"Install the Clot Pro Helper to unlock charging controls and hardware features.";
        case CLOT_UI_HELPER_ENABLED:
            return @"The Clot Pro Helper is enabled and ready.";
        case CLOT_UI_HELPER_REQUIRES_APPROVAL:
            return @"Approve the Clot Pro Helper in System Settings → General → Login Items & Extensions.";
        case CLOT_UI_HELPER_DISCONNECTED:
            return @"The Clot Pro Helper is not connected. Reconnect to resume charging control.";
        case CLOT_UI_HELPER_UNSUPPORTED:
            return @"The Clot Pro Helper is not supported on this Mac or macOS version.";
        default:
            return @"Helper status is unavailable.";
    }
}

static NSString *backend_badge_text(int32_t backend, int32_t macos_major) {
    switch (backend) {
        case CLOT_UI_BACKEND_POWERUI:
            return @"PowerUI (macOS setting)";
        case CLOT_UI_BACKEND_GOLDENGATE:
            return @"GoldenGate SMC";
        case CLOT_UI_BACKEND_TAHOE:
            if (macos_major >= 27) return @"Tahoe SMC (discharge only)";
            return @"Tahoe SMC";
        case CLOT_UI_BACKEND_PREFERENCES:
            return @"Preferences (software fallback)";
        case CLOT_UI_BACKEND_NONE:
        default:
            return @"No active backend";
    }
}

static int32_t effective_slider_min(void) {
    int32_t min_value = g_eng.slider_min;
    if (min_value <= 0) min_value = g_is_pro ? 20 : 80;
    return clamp_int(min_value, 20, 100);
}

static int32_t effective_slider_max(void) {
    int32_t min_value = effective_slider_min();
    int32_t max_value = g_eng.slider_max;
    if (max_value <= 0) max_value = 100;
    if (max_value < min_value) max_value = min_value;
    return clamp_int(max_value, min_value, 100);
}

static int32_t displayed_limit_value(void) {
    int32_t value = g_eng.effective_limit > 0 ? g_eng.effective_limit : g_set.charge_limit;
    if (value <= 0) value = 80;
    return clamp_int(value, effective_slider_min(), effective_slider_max());
}

static int32_t computed_sailing_lower_bound(void) {
    int32_t limit = g_eng.effective_limit > 0 ? g_eng.effective_limit : g_set.charge_limit;
    if (limit <= 0) limit = 80;
    limit = clamp_int(limit, 20, 100);
    int32_t delta = clamp_int(g_set.sailing_delta, 5, 80);
    int32_t lowered = delta >= limit ? 0 : limit - delta;
    if (lowered < 20) lowered = 20;
    BOOL allow_below = g_is_pro && g_set.allow_below_80 != 0;
    if (!allow_below && lowered < 80) lowered = 80;
    return lowered;
}

static int32_t sailing_lower_bound_value(void) {
    if (g_eng.sailing_lower >= 20 && g_eng.sailing_lower <= 100 &&
        g_engine_sailing_limit == g_eng.effective_limit &&
        g_engine_sailing_delta == g_set.sailing_delta &&
        g_engine_allow_below == g_set.allow_below_80 &&
        g_engine_sailing_is_pro == g_is_pro) {
        return g_eng.sailing_lower;
    }
    return computed_sailing_lower_bound();
}

static NSString *mode_headline_text(void) {
    int32_t limit = displayed_limit_value();
    int32_t lower = sailing_lower_bound_value();
    int32_t target = g_eng.target_pct > 0 ? g_eng.target_pct : 100;
    switch (g_eng.mode) {
        case CLOT_UI_MODE_IDLE:
            return [NSString stringWithFormat:@"Idle · Limit %d%%", limit];
        case CLOT_UI_MODE_CHARGING:
            return [NSString stringWithFormat:@"Charging to %d%%", limit];
        case CLOT_UI_MODE_PAUSED:
            return [NSString stringWithFormat:@"Paused at %d%%", limit];
        case CLOT_UI_MODE_SAILING:
            return [NSString stringWithFormat:@"Sailing %d–%d%%", lower, limit];
        case CLOT_UI_MODE_DISCHARGING:
            return [NSString stringWithFormat:@"Discharging to %d%%", target];
        case CLOT_UI_MODE_TOPUP:
            return [NSString stringWithFormat:@"Top Up to %d%%", target];
        case CLOT_UI_MODE_HEAT_PROTECT: {
            int32_t temp_c = g_tel.temp_centi_c != INT32_MIN
                ? (int32_t)lround(g_tel.temp_centi_c / 100.0)
                : g_set.heat_max_c;
            return [NSString stringWithFormat:@"Heat Protection · %d°C", temp_c];
        }
        case CLOT_UI_MODE_CALIBRATION: {
            int32_t step = clamp_int(g_eng.cal_step, 1, 4);
            return [NSString stringWithFormat:@"Calibration · Step %d/4", step];
        }
        case CLOT_UI_MODE_DEFERRED_APPLE_CAL:
            return @"Apple Calibration Deferred";
        case CLOT_UI_MODE_OBSERVING:
            return @"Observing macOS Limit";
        case CLOT_UI_MODE_SUSPENDED:
            return @"Charging writes paused";
        default:
            return @"Idle";
    }
}

static NSString *weekday_mask_label_text(int32_t mask) {
    if (mask == 127) return @"Daily";
    if (mask == 31) return @"Weekdays";
    if (mask == 96) return @"Weekends";
    if (mask == 1) return @"Mon";
    if (mask == 2) return @"Tue";
    if (mask == 4) return @"Wed";
    if (mask == 8) return @"Thu";
    if (mask == 16) return @"Fri";
    if (mask == 32) return @"Sat";
    if (mask == 64) return @"Sun";
    if (mask == 0) return @"None";
    NSArray<NSString *> *names = @[@"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", @"Sun"];
    NSMutableArray<NSString *> *selected = [NSMutableArray array];
    for (int i = 0; i < 7; i++) {
        if ((mask & (1 << i)) != 0) {
            [selected addObject:names[(NSUInteger)i]];
        }
    }
    if (selected.count == 0) return @"None";
    return [selected componentsJoinedByString:@", "];
}

static NSString *schedule_action_label_text(int32_t kind, int32_t arg1, int32_t arg2) {
    switch (kind) {
        case 0: return [NSString stringWithFormat:@"Limit %d%%", arg1];
        case 1: return @"Top Up to 100%";
        case 2: return [NSString stringWithFormat:@"Discharge to %d%%", arg1];
        case 3: return [NSString stringWithFormat:@"Sailing %d–%d%%", arg1, arg2];
        case 4: return @"Disable Limit";
        case 5: return @"Restore Limit";
        default: return @"Unknown";
    }
}

// ---------------------------------------------------------------------------
// Refresh functions.
// ---------------------------------------------------------------------------

static void refreshPowerStateUI(void) {
    if (g_power_label == nil) return;
    NSString *state = nil;
    if (g_eng.discharging_active != 0 || g_eng.mode == CLOT_UI_MODE_DISCHARGING) {
        state = @"Discharging";
    } else if (g_tel.external_power == 0) {
        state = @"On Battery";
    } else if (g_eng.paused_active != 0 || g_eng.mode == CLOT_UI_MODE_PAUSED) {
        state = @"On AC · Paused";
    } else if (g_tel.charging != 0) {
        state = @"Charging";
    } else {
        state = @"On AC";
    }
    if (g_tel.stale != 0) {
        state = [state stringByAppendingString:@" · Stale"];
    }
    g_power_label.stringValue = state;
}

static void refreshTelemetryUI(void) {
    if (g_soc_label != nil) {
        g_soc_label.stringValue = g_tel.soc < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d%%", g_tel.soc];
    }
    if (g_temp_value != nil) {
        g_temp_value.stringValue = g_tel.temp_centi_c == INT32_MIN
            ? @"—"
            : [NSString stringWithFormat:@"%.1f °C", g_tel.temp_centi_c / 100.0];
    }
    if (g_batt_power_value != nil) {
        if (g_tel.battery_mw == INT32_MIN) {
            g_batt_power_value.stringValue = @"—";
        } else {
            g_batt_power_value.stringValue = [NSString stringWithFormat:@"%+.1f W", g_tel.battery_mw / 1000.0];
        }
        if (g_tel.system_mw == INT32_MIN) {
            g_batt_power_value.toolTip = @"System power: —";
        } else {
            g_batt_power_value.toolTip = [NSString stringWithFormat:@"System power: %+.1f W", g_tel.system_mw / 1000.0];
        }
    }
    if (g_health_value != nil) {
        g_health_value.stringValue = g_tel.health_pct < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d%%", g_tel.health_pct];
    }
    if (g_cycles_value != nil) {
        g_cycles_value.stringValue = g_tel.cycles < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d", g_tel.cycles];
    }
    refreshPowerStateUI();
}

static void refreshLimitUI(void) {
    int32_t min_value = effective_slider_min();
    int32_t max_value = effective_slider_max();
    int32_t limit = displayed_limit_value();
    NSString *readout = [NSString stringWithFormat:@"%d%%", limit];

    if (g_limit_slider != nil) {
        g_limit_slider.minValue = min_value;
        g_limit_slider.maxValue = max_value;
        g_limit_slider.doubleValue = limit;
        g_limit_slider.enabled = YES;
    }
    if (g_settings_limit_slider != nil) {
        g_settings_limit_slider.minValue = min_value;
        g_settings_limit_slider.maxValue = max_value;
        g_settings_limit_slider.doubleValue = limit;
        g_settings_limit_slider.enabled = YES;
    }
    if (g_limit_readout != nil) {
        g_limit_readout.stringValue = readout;
    }
    if (g_settings_limit_readout != nil) {
        g_settings_limit_readout.stringValue = readout;
    }
    if (g_limit_hint != nil) {
        if (g_eng.limit_clamped != 0) {
            g_limit_hint.hidden = NO;
            g_limit_hint.stringValue = [NSString stringWithFormat:@"Clamped to %d%%", limit];
        } else {
            g_limit_hint.hidden = YES;
        }
    }
    if (g_settings_limit_hint != nil) {
        if (g_eng.limit_clamped != 0) {
            g_settings_limit_hint.hidden = NO;
            g_settings_limit_hint.stringValue = [NSString stringWithFormat:@"Clamped to %d%%", limit];
        } else {
            g_settings_limit_hint.hidden = YES;
        }
    }

    int32_t presets[4];
    if (min_value < 80) {
        presets[0] = 60; presets[1] = 75; presets[2] = 80; presets[3] = 100;
    } else {
        presets[0] = 80; presets[1] = 85; presets[2] = 90; presets[3] = 100;
    }
    for (int i = 0; i < 4; i++) {
        NSButton *button = g_preset_buttons[i];
        if (button != nil) {
            int32_t value = clamp_int(presets[i], min_value, max_value);
            button.tag = value;
            button.title = [NSString stringWithFormat:@"%d%%", value];
            button.enabled = YES;
        }
    }
}

static void refreshQuickActionsUI(void) {
    if (g_topup_button != nil) {
        g_topup_button.title = g_eng.topup_active != 0 ? @"Stop Top Up" : @"Top Up";
        g_topup_button.enabled = g_eng.topup_active != 0 || g_eng.mode != CLOT_UI_MODE_CALIBRATION;
    }
    if (g_pause_button != nil) {
        g_pause_button.title = g_eng.paused_active != 0 ? @"Resume" : @"Pause";
        g_pause_button.enabled = g_eng.mode != CLOT_UI_MODE_CALIBRATION;
    }
    if (g_discharge_button != nil) {
        g_discharge_button.title = g_eng.discharging_active != 0 ? @"Stop Discharge" : @"Discharge";
        g_discharge_button.enabled = g_eng.discharging_active != 0 || g_eng.mode != CLOT_UI_MODE_CALIBRATION;
        g_discharge_button.hidden = !g_is_pro;
    }
}

static void refreshModeAndBackendUI(void) {
    if (g_mode_headline != nil) {
        g_mode_headline.stringValue = mode_headline_text();
    }
    if (g_backend_badge != nil) {
        g_backend_badge.stringValue = backend_badge_text(g_eng.backend, g_eng.macos_major);
        if (g_eng.backend == CLOT_UI_BACKEND_PREFERENCES) {
            g_backend_badge.textColor = clot_amber_color();
        } else if (g_eng.backend == CLOT_UI_BACKEND_NONE) {
            g_backend_badge.textColor = [NSColor secondaryLabelColor];
        } else {
            g_backend_badge.textColor = [NSColor labelColor];
        }
    }
    if (g_mismatch_banner != nil) {
        if (g_eng.mismatch_storm != 0) {
            g_mismatch_banner.hidden = NO;
            g_mismatch_banner.stringValue = [NSString stringWithFormat:
                @"Readback mismatch storm on %@: writes are paused until readings agree.",
                backend_badge_text(g_eng.backend, g_eng.macos_major)];
        } else {
            g_mismatch_banner.hidden = YES;
        }
    }
    if (g_control_banner != nil) {
        if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
            g_control_banner.hidden = NO;
            g_control_banner.stringValue = @"Observing macOS Limit";
            g_control_banner.textColor = [NSColor labelColor];
        } else if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
            g_control_banner.hidden = NO;
            g_control_banner.stringValue = @"Charging writes paused — review settings";
            g_control_banner.textColor = clot_amber_color();
        } else {
            g_control_banner.hidden = YES;
        }
    }
    if (g_control_action_button != nil) {
        if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
            g_control_action_button.hidden = NO;
            g_control_action_button.title = @"Enable Charge Control";
        } else if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
            g_control_action_button.hidden = NO;
            g_control_action_button.title = @"Resume Control";
        } else {
            g_control_action_button.hidden = YES;
        }
    }
    if (g_helper_banner != nil) {
        BOOL show = g_is_pro && g_eng.helper_status != CLOT_UI_HELPER_ENABLED;
        g_helper_banner.hidden = !show;
        if (show) {
            g_helper_banner.stringValue = [NSString stringWithFormat:@"%@ — %@",
                helper_status_label_text(g_eng.helper_status),
                helper_detail_text(g_eng.helper_status)];
        }
    }
    if (g_helper_banner_button != nil) {
        g_helper_banner_button.hidden = !(g_is_pro && g_eng.helper_status != CLOT_UI_HELPER_ENABLED);
    }
}

static void refreshCalibrationUI(void) {
    if (g_cal_status_label != nil) {
        if (g_eng.mode == CLOT_UI_MODE_CALIBRATION) {
            int32_t step = clamp_int(g_eng.cal_step, 1, 4);
            g_cal_status_label.stringValue = [NSString stringWithFormat:@"Calibration running · Step %d/4", step];
        } else {
            g_cal_status_label.stringValue = @"Calibration idle";
        }
    }
    if (g_cal_toggle_button != nil) {
        BOOL active = g_eng.mode == CLOT_UI_MODE_CALIBRATION;
        g_cal_toggle_button.title = active ? @"Cancel Calibration" : @"Start Calibration";
        g_cal_toggle_button.enabled = g_is_pro;
    }
    int32_t step = g_eng.mode == CLOT_UI_MODE_CALIBRATION ? clamp_int(g_eng.cal_step, 1, 4) : 0;
    for (int i = 0; i < 4; i++) {
        ClotCardView *box = g_cal_step_boxes[i];
        if (box == nil) continue;
        BOOL current = step == (i + 1);
        BOOL completed = step > (i + 1);
        if (current) {
            box.borderOverride = clot_accent_color();
            box.fillOverride = [clot_accent_color() colorWithAlphaComponent:0.14];
        } else if (completed) {
            box.borderOverride = [NSColor labelColor];
            box.fillOverride = [NSColor controlBackgroundColor];
        } else {
            box.borderOverride = [NSColor separatorColor];
            box.fillOverride = [NSColor controlBackgroundColor];
        }
        [box setNeedsDisplay:YES];
        NSTextField *label = g_cal_step_labels[i];
        if (label != nil) {
            label.textColor = current ? clot_accent_color() : (completed ? [NSColor labelColor] : [NSColor secondaryLabelColor]);
        }
    }
}

static void refreshSettingsUI(void) {
    if (g_settings_limit_slider == nil && g_sailing_switch == nil) return;

    set_switch_value(g_allow_below_switch, g_set.allow_below_80);
    set_switch_value(g_keep_awake_switch, g_set.keep_awake);
    set_switch_value(g_stop_sleep_switch, g_set.stop_on_sleep);
    set_switch_value(g_sailing_switch, g_set.sailing_enabled);
    set_switch_value(g_auto_discharge_switch, g_set.auto_discharge);
    set_switch_value(g_heat_switch, g_set.heat_enabled);

    int32_t delta = clamp_int(g_set.sailing_delta, 5, 80);
    if (g_sailing_delta_slider != nil) {
        g_sailing_delta_slider.doubleValue = delta;
    }
    if (g_sailing_delta_readout != nil) {
        g_sailing_delta_readout.stringValue = [NSString stringWithFormat:@"%d%%", delta];
    }
    if (g_sailing_lower_label != nil) {
        g_sailing_lower_label.stringValue = [NSString stringWithFormat:@"Resume at %d%%", sailing_lower_bound_value()];
    }

    int32_t floor = clamp_int(g_set.discharge_floor, 15, 80);
    if (g_discharge_floor_slider != nil) {
        g_discharge_floor_slider.doubleValue = floor;
    }
    if (g_discharge_floor_readout != nil) {
        g_discharge_floor_readout.stringValue = [NSString stringWithFormat:@"%d%%", floor];
    }

    int32_t heat_temp = clamp_int(g_set.heat_max_c, 30, 45);
    if (g_heat_temp_slider != nil) {
        g_heat_temp_slider.doubleValue = heat_temp;
    }
    if (g_heat_temp_readout != nil) {
        g_heat_temp_readout.stringValue = [NSString stringWithFormat:@"%d°C", heat_temp];
    }
    if (g_heat_hysteresis_popup != nil) {
        int32_t hysteresis = clamp_int(g_set.heat_hysteresis_s, 60, 900);
        select_popup_tag(g_heat_hysteresis_popup, hysteresis);
    }
    if (g_cal_reserve_popup != nil) {
        select_popup_tag(g_cal_reserve_popup, clamp_int(g_set.cal_reserve, 15, 25));
    }
    if (g_cal_hold_popup != nil) {
        select_popup_tag(g_cal_hold_popup, clamp_int(g_set.cal_hold_min, 15, 120));
    }
    if (g_led_control != nil) {
        g_led_control.selectedSegment = clamp_int(g_set.led_mode, 0, 3);
    }
    refreshLimitUI();
}

static void update_schedule_arg_controls(void) {
    if (g_schedule_action_popup == nil) return;
    int32_t kind = selected_tag(g_schedule_action_popup);
    BOOL target_enabled = (kind == 0 || kind == 2 || kind == 3);
    BOOL upper_enabled = (kind == 3);
    if (g_schedule_target_popup != nil) {
        g_schedule_target_popup.enabled = target_enabled;
    }
    if (g_schedule_upper_popup != nil) {
        g_schedule_upper_popup.enabled = upper_enabled;
    }
    if (g_schedule_target_label != nil) {
        g_schedule_target_label.textColor = target_enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    }
    if (g_schedule_upper_label != nil) {
        g_schedule_upper_label.textColor = upper_enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    }
}

static void load_slot_editor(int32_t slot) {
    if (g_schedule_enabled_switch == nil) return;
    slot = clamp_int(slot, 0, 7);
    g_selected_slot = slot;
    if (g_slot_selector != nil) {
        g_slot_selector.selectedSegment = slot;
    }
    ClotScheduleState state = g_sched[slot];
    set_switch_value(g_schedule_enabled_switch, state.enabled);
    if (g_schedule_weekday_popup != nil) {
        select_popup_tag(g_schedule_weekday_popup, state.weekday_mask > 0 ? state.weekday_mask : 127);
    }
    if (g_schedule_hour_popup != nil) {
        select_popup_tag(g_schedule_hour_popup, clamp_int(state.hour, 0, 23));
    }
    if (g_schedule_minute_popup != nil) {
        select_popup_tag(g_schedule_minute_popup, clamp_int(state.minute, 0, 55));
    }
    if (g_schedule_action_popup != nil) {
        select_popup_tag(g_schedule_action_popup, state.action_kind);
    }
    if (g_schedule_target_popup != nil) {
        int32_t target = state.arg1;
        if (target <= 0) {
            if (state.action_kind == 2) target = 20;
            else if (state.action_kind == 3) target = 75;
            else target = 80;
        }
        select_popup_tag(g_schedule_target_popup, clamp_int(target, 15, 100));
    }
    if (g_schedule_upper_popup != nil) {
        int32_t upper = state.arg2;
        if (upper <= 0) upper = 100;
        select_popup_tag(g_schedule_upper_popup, clamp_int(upper, 50, 100));
    }
    update_schedule_arg_controls();
}

static void refreshSchedulesUI(BOOL reload_editor) {
    if (g_schedule_summary != nil) {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (int i = 0; i < 8; i++) {
            ClotScheduleState state = g_sched[i];
            if (state.enabled == 0) continue;
            NSString *line = [NSString stringWithFormat:@"%d · %@ · %02d:%02d · %@",
                i + 1,
                weekday_mask_label_text(state.weekday_mask),
                clamp_int(state.hour, 0, 23),
                clamp_int(state.minute, 0, 59),
                schedule_action_label_text(state.action_kind, state.arg1, state.arg2)];
            [lines addObject:line];
        }
        if (lines.count == 0) {
            g_schedule_summary.stringValue = @"No enabled schedules.";
        } else {
            g_schedule_summary.stringValue = [lines componentsJoinedByString:@"\n"];
        }
    }
    if (reload_editor && g_schedule_enabled_switch != nil) {
        load_slot_editor(g_selected_slot);
    }
}

static NSString *capability_text(int32_t available, NSString *available_text, NSString *unavailable_text) {
    return available != 0 ? available_text : unavailable_text;
}

static void refreshCapsUI(void) {
    if (g_cap_powerui_label != nil) {
        g_cap_powerui_label.stringValue = capability_text(g_caps.powerui, @"Available", @"Not available");
        g_cap_powerui_label.textColor = g_caps.powerui != 0 ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    }
    if (g_cap_goldengate_label != nil) {
        g_cap_goldengate_label.stringValue = capability_text(g_caps.goldengate, @"Available", @"Not available");
        g_cap_goldengate_label.textColor = g_caps.goldengate != 0 ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    }
    if (g_cap_tahoe_label != nil) {
        g_cap_tahoe_label.stringValue = capability_text(g_caps.tahoe, @"Available", @"Not available");
        g_cap_tahoe_label.textColor = g_caps.tahoe != 0 ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    }
    if (g_cap_preferences_label != nil) {
        g_cap_preferences_label.stringValue = g_caps.preferences != 0
            ? @"Available (software fallback)"
            : @"Not available";
        g_cap_preferences_label.textColor = g_caps.preferences != 0
            ? clot_amber_color()
            : [NSColor secondaryLabelColor];
    }
    if (g_cap_led_label != nil) {
        g_cap_led_label.stringValue = capability_text(g_caps.magsafe_led, @"Available", @"Unsupported");
        g_cap_led_label.textColor = g_caps.magsafe_led != 0 ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    }
    if (g_led_control != nil) {
        g_led_control.enabled = g_caps.magsafe_led != 0;
    }
}

static void refreshHelperCardUI(void) {
    if (g_helper_status_label != nil) {
        g_helper_status_label.stringValue = helper_status_label_text(g_eng.helper_status);
    }
    if (g_helper_detail_label != nil) {
        g_helper_detail_label.stringValue = helper_detail_text(g_eng.helper_status);
    }
    if (g_helper_primary_button != nil) {
        g_helper_primary_button.title = helper_action_title_text(g_eng.helper_status);
        g_helper_primary_button.enabled = g_eng.helper_status != CLOT_UI_HELPER_UNSUPPORTED;
    }
    if (g_open_login_items_button != nil) {
        g_open_login_items_button.enabled = g_is_pro;
    }
}

static void applyEditionUI(void) {
    if (g_title_label != nil) {
        g_title_label.stringValue = g_is_pro ? @"Clot Pro" : @"Clot Basic";
    }
    if (g_settings_window != nil) {
        g_settings_window.title = g_is_pro ? @"Clot Pro Settings" : @"Clot Basic Settings";
    }
    if (g_discharge_button != nil) {
        g_discharge_button.hidden = !g_is_pro;
    }
    if (g_allow_below_row != nil) {
        g_allow_below_row.hidden = !g_is_pro;
        g_allow_below_switch.enabled = g_is_pro;
    }
    if (g_stop_sleep_row != nil) {
        g_stop_sleep_row.hidden = !g_is_pro;
        g_stop_sleep_switch.enabled = g_is_pro;
    }
    if (g_auto_discharge_row != nil) {
        g_auto_discharge_row.hidden = !g_is_pro;
        g_auto_discharge_switch.enabled = g_is_pro;
    }
    if (g_cal_basic_note != nil) {
        g_cal_basic_note.hidden = g_is_pro;
    }
    if (g_cal_pro_view != nil) {
        g_cal_pro_view.hidden = !g_is_pro;
    }
    if (g_hardware_basic_view != nil) {
        g_hardware_basic_view.hidden = g_is_pro;
    }
    if (g_hardware_pro_view != nil) {
        g_hardware_pro_view.hidden = !g_is_pro;
    }
    if (g_heat_detail_label != nil) {
        g_heat_detail_label.stringValue = g_is_pro
            ? @"Pauses charging when the battery exceeds the temperature limit."
            : @"Heat alerts only in Clot Basic; Clot Pro can pause charging.";
    }
    if (g_basic_edition_summary != nil) {
        g_basic_edition_summary.stringValue = @"Clot Basic — Unprivileged PowerUI, zero admin helper";
    }
    refreshQuickActionsUI();
    refreshModeAndBackendUI();
}

static void refreshAllUI(void) {
    applyEditionUI();
    refreshTelemetryUI();
    refreshLimitUI();
    refreshQuickActionsUI();
    refreshModeAndBackendUI();
    refreshCalibrationUI();
    refreshSettingsUI();
    refreshSchedulesUI(!g_schedule_draft_dirty);
    refreshCapsUI();
    refreshHelperCardUI();
}

// ---------------------------------------------------------------------------
// Build popover.
// ---------------------------------------------------------------------------

static void buildPopoverIfNeeded(void) {
    if (g_popover != nil) return;
    if (NSApp == nil) {
        (void)[NSApplication sharedApplication];
    }

    NSView *root = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPopoverWidth, kPopoverHeight)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Header row.
    NSTextField *title = make_label(g_is_pro ? @"Clot Pro" : @"Clot Basic", 17.0, NSFontWeightBold, [NSColor labelColor]);
    title.frame = NSMakeRect(14, 12, 190, 22);
    title.accessibilityIdentifier = @"clot.pro.title";
    [root addSubview:title];
    g_title_label = title;

    NSTextField *soc = make_label(@"—", 22.0, NSFontWeightBold, clot_accent_color());
    soc.alignment = NSTextAlignmentRight;
    soc.frame = NSMakeRect(kPopoverWidth - 14 - 110, 10, 110, 26);
    soc.accessibilityIdentifier = @"clot.pro.soc";
    [root addSubview:soc];
    g_soc_label = soc;

    NSTextField *power = make_label(@"—", 12.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    power.frame = NSMakeRect(14, 36, kPopoverWidth - 28, 16);
    power.accessibilityIdentifier = @"clot.pro.power";
    [root addSubview:power];
    g_power_label = power;

    // Live metrics strip.
    ClotCardView *metricsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 58, 312, 48)];
    metricsCard.accessibilityIdentifier = @"clot.pro.metrics";
    [root addSubview:metricsCard];

    NSArray<NSString *> *metricCaptions = @[@"Temperature", @"Battery Power", @"Health", @"Cycles"];
    NSTextField *__strong *metricTargets[4] = { &g_temp_value, &g_batt_power_value, &g_health_value, &g_cycles_value };
    for (int i = 0; i < 4; i++) {
        CGFloat x = 8.0 + (CGFloat)i * 74.0;
        NSTextField *caption = make_label(metricCaptions[(NSUInteger)i], 9.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
        caption.frame = NSMakeRect(x, 7, 70, 12);
        [metricsCard addSubview:caption];
        NSTextField *value = make_label(@"—", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
        value.frame = NSMakeRect(x, 21, 70, 17);
        value.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.metric.%d", i];
        [metricsCard addSubview:value];
        *metricTargets[i] = value;
    }

    // Charge limiter card.
    ClotCardView *limitCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 114, 312, 118)];
    limitCard.accessibilityIdentifier = @"clot.pro.limit.card";
    [root addSubview:limitCard];

    NSTextField *limitTitle = make_label(@"Charge Limit", 12.0, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
    limitTitle.frame = NSMakeRect(12, 10, 160, 16);
    [limitCard addSubview:limitTitle];

    NSTextField *limitReadout = make_label(@"80%", 17.0, NSFontWeightBold, [NSColor labelColor]);
    limitReadout.alignment = NSTextAlignmentRight;
    limitReadout.frame = NSMakeRect(188, 8, 112, 22);
    limitReadout.accessibilityIdentifier = @"clot.pro.limit.readout";
    [limitCard addSubview:limitReadout];
    g_limit_readout = limitReadout;

    NSTextField *limitHint = make_label(@"Clamped to 80%", 10.0, NSFontWeightMedium, clot_amber_color());
    limitHint.frame = NSMakeRect(12, 29, 288, 13);
    limitHint.hidden = YES;
    [limitCard addSubview:limitHint];
    g_limit_hint = limitHint;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(12, 46, 288, 24)];
    slider.minValue = 80.0;
    slider.maxValue = 100.0;
    slider.doubleValue = 80.0;
    slider.numberOfTickMarks = 9;
    slider.tickMarkPosition = NSTickMarkPositionBelow;
    slider.allowsTickMarkValuesOnly = NO;
    slider.continuous = NO;
    slider.controlSize = NSControlSizeSmall;
    slider.target = g_controller;
    slider.action = @selector(handleLimitSlider:);
    slider.accessibilityIdentifier = @"clot.pro.limit.slider";
    [limitCard addSubview:slider];
    g_limit_slider = slider;

    for (int i = 0; i < 4; i++) {
        NSButton *button = make_button(@"80%", @selector(handlePreset:), NSControlSizeSmall);
        button.frame = NSMakeRect(12.0 + (CGFloat)i * 74.0, 80, 66, 24);
        button.tag = 80;
        button.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.preset.%d", i];
        [limitCard addSubview:button];
        g_preset_buttons[i] = button;
    }

    // Quick actions.
    CGFloat actionY = 240.0;
    CGFloat actionH = 32.0;
    CGFloat actionGap = 8.0;
    int actionCount = g_is_pro ? 3 : 2;
    CGFloat actionWidth = (312.0 - actionGap * (CGFloat)(actionCount - 1)) / (CGFloat)actionCount;
    CGFloat actionX = 14.0;

    NSButton *topup = make_button(@"Top Up", @selector(handleTopUp:), NSControlSizeRegular);
    topup.frame = NSMakeRect(actionX, actionY, actionWidth, actionH);
    topup.accessibilityIdentifier = @"clot.pro.topup";
    [root addSubview:topup];
    g_topup_button = topup;
    actionX += actionWidth + actionGap;

    NSButton *pause = make_button(@"Pause", @selector(handlePause:), NSControlSizeRegular);
    pause.frame = NSMakeRect(actionX, actionY, actionWidth, actionH);
    pause.accessibilityIdentifier = @"clot.pro.pause";
    [root addSubview:pause];
    g_pause_button = pause;
    actionX += actionWidth + actionGap;

    NSButton *discharge = make_button(@"Discharge", @selector(handleDischarge:), NSControlSizeRegular);
    CGFloat dischargeX = g_is_pro ? actionX : 14.0;
    discharge.frame = NSMakeRect(dischargeX, actionY, actionWidth, actionH);
    discharge.accessibilityIdentifier = @"clot.pro.discharge";
    discharge.hidden = !g_is_pro;
    [root addSubview:discharge];
    g_discharge_button = discharge;

    // Live mode & backend transparency card.
    ClotCardView *modeCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 280, 312, 190)];
    modeCard.accessibilityIdentifier = @"clot.pro.mode.card";
    [root addSubview:modeCard];

    NSTextField *headline = make_label(@"Idle", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    headline.frame = NSMakeRect(12, 10, 288, 18);
    headline.accessibilityIdentifier = @"clot.pro.mode.headline";
    [modeCard addSubview:headline];
    g_mode_headline = headline;

    NSTextField *badge = make_label(@"No active backend", 11.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    badge.frame = NSMakeRect(12, 31, 288, 16);
    badge.accessibilityIdentifier = @"clot.pro.backend.badge";
    [modeCard addSubview:badge];
    g_backend_badge = badge;

    NSTextField *mismatch = make_wrapping_label(@"", 10.0, NSFontWeightMedium, clot_amber_color());
    mismatch.frame = NSMakeRect(12, 52, 288, 32);
    mismatch.hidden = YES;
    mismatch.accessibilityIdentifier = @"clot.pro.mismatch.banner";
    [modeCard addSubview:mismatch];
    g_mismatch_banner = mismatch;

    NSTextField *controlBanner = make_wrapping_label(@"", 10.0, NSFontWeightMedium, [NSColor labelColor]);
    controlBanner.frame = NSMakeRect(12, 86, 288, 32);
    controlBanner.hidden = YES;
    controlBanner.accessibilityIdentifier = @"clot.pro.control.banner";
    [modeCard addSubview:controlBanner];
    g_control_banner = controlBanner;

    NSButton *controlButton = make_button(@"Enable Charge Control", @selector(handleControlAction:), NSControlSizeSmall);
    controlButton.frame = NSMakeRect(12, 120, 180, 24);
    controlButton.hidden = YES;
    controlButton.accessibilityIdentifier = @"clot.pro.control.action";
    [modeCard addSubview:controlButton];
    g_control_action_button = controlButton;

    NSTextField *helperBanner = make_wrapping_label(@"", 10.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    helperBanner.frame = NSMakeRect(12, 150, 180, 34);
    helperBanner.hidden = YES;
    helperBanner.accessibilityIdentifier = @"clot.pro.helper.banner";
    [modeCard addSubview:helperBanner];
    g_helper_banner = helperBanner;

    NSButton *helperButton = make_button(@"Open Settings…", @selector(handleSettingsButton:), NSControlSizeSmall);
    helperButton.frame = NSMakeRect(196, 154, 104, 24);
    helperButton.tag = 4;
    helperButton.hidden = YES;
    helperButton.accessibilityIdentifier = @"clot.pro.helper.settings";
    [modeCard addSubview:helperButton];
    g_helper_banner_button = helperButton;

    // Footer.
    CGFloat footerY = 482.0;
    CGFloat footerH = 28.0;
    CGFloat footerGap = 6.0;
    CGFloat footerWidth = (312.0 - footerGap * 3.0) / 4.0;
    NSArray<NSString *> *footerTitles = @[@"Settings…", @"Schedules…", @"Refresh", @"Quit"];
    SEL footerActions[4] = { @selector(handleSettingsButton:), @selector(handleSettingsButton:),
                             @selector(handleRefresh:), @selector(handleQuit:) };
    NSInteger footerTags[4] = { 0, 3, 0, 0 };
    NSButton *__strong *footerTargets[4] = { &g_footer_settings_button, &g_footer_schedules_button,
                                             &g_refresh_button, &g_quit_button };
    for (int i = 0; i < 4; i++) {
        NSButton *button = make_button(footerTitles[(NSUInteger)i], footerActions[i], NSControlSizeSmall);
        button.frame = NSMakeRect(14.0 + (CGFloat)i * (footerWidth + footerGap), footerY, footerWidth, footerH);
        button.tag = footerTags[i];
        button.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.footer.%d", i];
        [root addSubview:button];
        *footerTargets[i] = button;
    }

    NSViewController *vc = [[NSViewController alloc] init];
    vc.view = root;
    NSPopover *pop = [[NSPopover alloc] init];
    pop.behavior = NSPopoverBehaviorTransient;
    pop.contentSize = NSMakeSize(kPopoverWidth, kPopoverHeight);
    pop.contentViewController = vc;
    g_popover = pop;
    g_popover_vc = vc;
    g_popover_root = root;
}

// ---------------------------------------------------------------------------
// Build settings window tabs.
// ---------------------------------------------------------------------------

static NSView *make_tab_view(NSRect frame) {
    ClotFlippedView *view = [[ClotFlippedView alloc] initWithFrame:frame];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
}

static NSView *make_row_container(NSRect frame, NSString *title, NSString *detail, NSSwitch *__strong *switchOut, SEL action) {
    ClotFlippedView *row = [[ClotFlippedView alloc] initWithFrame:frame];
    row.autoresizingMask = NSViewWidthSizable;

    NSTextField *titleLabel = make_label(title, 12.5, NSFontWeightMedium, [NSColor labelColor]);
    titleLabel.frame = NSMakeRect(0, 0, frame.size.width - 64, 18);
    [row addSubview:titleLabel];

    if (detail != nil) {
        NSTextField *detailLabel = make_wrapping_label(detail, 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        detailLabel.frame = NSMakeRect(0, 20, frame.size.width - 64, 30);
        [row addSubview:detailLabel];
    }

    NSSwitch *control = make_switch(0, action);
    control.frame = NSMakeRect(frame.size.width - 44, 2, 38, 22);
    [row addSubview:control];
    if (switchOut != NULL) *switchOut = control;
    return row;
}

static void buildTabLimiter(NSView *tab) {
    NSTextField *section = make_label(@"Charge Limit", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    section.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:section];

    NSTextField *readout = make_label(@"80%", 17.0, NSFontWeightBold, [NSColor labelColor]);
    readout.alignment = NSTextAlignmentRight;
    readout.frame = NSMakeRect(372, 0, 120, 22);
    readout.accessibilityIdentifier = @"clot.pro.settings.limit.readout";
    [tab addSubview:readout];
    g_settings_limit_readout = readout;

    NSTextField *hint = make_label(@"Clamped to 80%", 10.0, NSFontWeightMedium, clot_amber_color());
    hint.frame = NSMakeRect(0, 22, 492, 14);
    hint.hidden = YES;
    [tab addSubview:hint];
    g_settings_limit_hint = hint;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 44, 492, 24)];
    slider.minValue = 80.0;
    slider.maxValue = 100.0;
    slider.doubleValue = 80.0;
    slider.numberOfTickMarks = 9;
    slider.tickMarkPosition = NSTickMarkPositionBelow;
    slider.allowsTickMarkValuesOnly = NO;
    slider.continuous = NO;
    slider.controlSize = NSControlSizeSmall;
    slider.target = g_controller;
    slider.action = @selector(handleLimitSlider:);
    slider.accessibilityIdentifier = @"clot.pro.settings.limit.slider";
    [tab addSubview:slider];
    g_settings_limit_slider = slider;

    NSView *allowRow = make_row_container(NSMakeRect(0, 84, 492, 54),
                                          @"Allow limits below 80%",
                                          @"Unlocks 20–100% when the Pro helper and a verified sub-80 backend are active.",
                                          &g_allow_below_switch,
                                          @selector(handleAllowBelow80:));
    allowRow.accessibilityIdentifier = @"clot.pro.settings.allow_below.row";
    [tab addSubview:allowRow];
    g_allow_below_row = allowRow;

    NSView *keepAwakeRow = make_row_container(NSMakeRect(0, 150, 492, 54),
                                              @"Keep Awake until Limit",
                                              @"Prevents idle sleep while charging to the saved limit.",
                                              &g_keep_awake_switch,
                                              @selector(handleKeepAwake:));
    keepAwakeRow.accessibilityIdentifier = @"clot.pro.settings.keep_awake.row";
    [tab addSubview:keepAwakeRow];
    g_keep_awake_row = keepAwakeRow;

    NSView *stopSleepRow = make_row_container(NSMakeRect(0, 216, 492, 54),
                                              @"Stop Charging When Sleeping",
                                              @"Pauses charging when the Mac goes to sleep (Clot Pro).",
                                              &g_stop_sleep_switch,
                                              @selector(handleStopOnSleep:));
    stopSleepRow.accessibilityIdentifier = @"clot.pro.settings.stop_sleep.row";
    [tab addSubview:stopSleepRow];
    g_stop_sleep_row = stopSleepRow;
}

static void buildTabSailingHeat(NSView *tab) {
    NSTextField *sailingTitle = make_label(@"Sailing Mode", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    sailingTitle.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:sailingTitle];

    NSTextField *sailingLabel = make_label(@"Enable Sailing", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    sailingLabel.frame = NSMakeRect(0, 24, 380, 18);
    [tab addSubview:sailingLabel];
    NSSwitch *sailingSwitch = make_switch(0, @selector(handleSailingSwitch:));
    sailingSwitch.frame = NSMakeRect(448, 20, 38, 22);
    sailingSwitch.accessibilityIdentifier = @"clot.pro.settings.sailing.switch";
    [tab addSubview:sailingSwitch];
    g_sailing_switch = sailingSwitch;

    NSTextField *deltaLabel = make_label(@"Sailing Delta", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    deltaLabel.frame = NSMakeRect(0, 50, 220, 16);
    [tab addSubview:deltaLabel];
    NSTextField *deltaReadout = make_label(@"5%", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    deltaReadout.alignment = NSTextAlignmentRight;
    deltaReadout.frame = NSMakeRect(372, 48, 120, 18);
    [tab addSubview:deltaReadout];
    g_sailing_delta_readout = deltaReadout;

    NSSlider *deltaSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 70, 492, 24)];
    deltaSlider.minValue = 5.0;
    deltaSlider.maxValue = 80.0;
    deltaSlider.doubleValue = 5.0;
    deltaSlider.numberOfTickMarks = 16;
    deltaSlider.tickMarkPosition = NSTickMarkPositionBelow;
    deltaSlider.allowsTickMarkValuesOnly = NO;
    deltaSlider.continuous = YES;
    deltaSlider.controlSize = NSControlSizeSmall;
    deltaSlider.target = g_controller;
    deltaSlider.action = @selector(handleSailingDelta:);
    deltaSlider.accessibilityIdentifier = @"clot.pro.settings.sailing.delta";
    [tab addSubview:deltaSlider];
    g_sailing_delta_slider = deltaSlider;

    NSTextField *lowerLabel = make_label(@"Resume at 75%", 11.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    lowerLabel.frame = NSMakeRect(0, 96, 492, 16);
    [tab addSubview:lowerLabel];
    g_sailing_lower_label = lowerLabel;

    // Automatic discharge (Pro only).
    NSView *autoRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 122, 492, 102)];
    autoRow.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.row";
    NSTextField *autoTitle = make_label(@"Automatic Discharge (Pro)", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    autoTitle.frame = NSMakeRect(0, 0, 300, 18);
    [autoRow addSubview:autoTitle];

    NSTextField *autoLabel = make_label(@"Discharge above limit", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    autoLabel.frame = NSMakeRect(0, 24, 380, 18);
    [autoRow addSubview:autoLabel];
    NSSwitch *autoSwitch = make_switch(0, @selector(handleAutoDischargeSwitch:));
    autoSwitch.frame = NSMakeRect(448, 20, 38, 22);
    autoSwitch.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.switch";
    [autoRow addSubview:autoSwitch];
    g_auto_discharge_switch = autoSwitch;

    NSTextField *floorLabel = make_label(@"Discharge Floor", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    floorLabel.frame = NSMakeRect(0, 50, 220, 16);
    [autoRow addSubview:floorLabel];
    NSTextField *floorReadout = make_label(@"20%", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    floorReadout.alignment = NSTextAlignmentRight;
    floorReadout.frame = NSMakeRect(372, 48, 120, 18);
    [autoRow addSubview:floorReadout];
    g_discharge_floor_readout = floorReadout;

    NSSlider *floorSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 70, 492, 24)];
    floorSlider.minValue = 15.0;
    floorSlider.maxValue = 80.0;
    floorSlider.doubleValue = 20.0;
    floorSlider.numberOfTickMarks = 10;
    floorSlider.tickMarkPosition = NSTickMarkPositionBelow;
    floorSlider.allowsTickMarkValuesOnly = NO;
    floorSlider.continuous = YES;
    floorSlider.controlSize = NSControlSizeSmall;
    floorSlider.target = g_controller;
    floorSlider.action = @selector(handleDischargeFloorSlider:);
    floorSlider.accessibilityIdentifier = @"clot.pro.settings.discharge.floor";
    [autoRow addSubview:floorSlider];
    g_discharge_floor_slider = floorSlider;

    [tab addSubview:autoRow];
    g_auto_discharge_row = autoRow;

    // Heat protection.
    NSTextField *heatTitle = make_label(@"Heat Protection", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    heatTitle.frame = NSMakeRect(0, 232, 300, 18);
    [tab addSubview:heatTitle];

    NSTextField *heatLabel = make_label(@"Enable Heat Protection", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    heatLabel.frame = NSMakeRect(0, 256, 380, 18);
    [tab addSubview:heatLabel];
    NSSwitch *heatSwitch = make_switch(1, @selector(handleHeatSwitch:));
    heatSwitch.frame = NSMakeRect(448, 252, 38, 22);
    heatSwitch.accessibilityIdentifier = @"clot.pro.settings.heat.switch";
    [tab addSubview:heatSwitch];
    g_heat_switch = heatSwitch;

    NSTextField *tempLabel = make_label(@"Max Temperature", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    tempLabel.frame = NSMakeRect(0, 282, 220, 16);
    [tab addSubview:tempLabel];
    NSTextField *tempReadout = make_label(@"35°C", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    tempReadout.alignment = NSTextAlignmentRight;
    tempReadout.frame = NSMakeRect(372, 280, 120, 18);
    [tab addSubview:tempReadout];
    g_heat_temp_readout = tempReadout;

    NSSlider *tempSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 302, 492, 24)];
    tempSlider.minValue = 30.0;
    tempSlider.maxValue = 45.0;
    tempSlider.doubleValue = 35.0;
    tempSlider.numberOfTickMarks = 16;
    tempSlider.tickMarkPosition = NSTickMarkPositionBelow;
    tempSlider.allowsTickMarkValuesOnly = YES;
    tempSlider.continuous = YES;
    tempSlider.controlSize = NSControlSizeSmall;
    tempSlider.target = g_controller;
    tempSlider.action = @selector(handleHeatTempSlider:);
    tempSlider.accessibilityIdentifier = @"clot.pro.settings.heat.temp";
    [tab addSubview:tempSlider];
    g_heat_temp_slider = tempSlider;

    NSTextField *hystLabel = make_label(@"Cooldown Hysteresis", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    hystLabel.frame = NSMakeRect(0, 332, 240, 16);
    [tab addSubview:hystLabel];

    NSPopUpButton *hystPopup = make_popup(@[@"1 min", @"3 min", @"5 min (288s)", @"10 min", @"15 min"],
                                          @[@60, @180, @288, @600, @900],
                                          @selector(handleHeatHysteresis:));
    hystPopup.frame = NSMakeRect(300, 326, 192, 26);
    hystPopup.accessibilityIdentifier = @"clot.pro.settings.heat.hysteresis";
    [tab addSubview:hystPopup];
    g_heat_hysteresis_popup = hystPopup;

    NSTextField *detail = make_wrapping_label(@"Pauses charging when the battery exceeds the temperature limit.",
                                              10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detail.frame = NSMakeRect(0, 360, 492, 32);
    [tab addSubview:detail];
    g_heat_detail_label = detail;
}

static void buildTabCalibration(NSView *tab) {
    // Basic note.
    NSView *basicNote = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 492, 398)];
    NSTextField *basicTitle = make_label(@"Automated Calibration requires Clot Pro", 15.0, NSFontWeightSemibold, [NSColor labelColor]);
    basicTitle.alignment = NSTextAlignmentCenter;
    basicTitle.frame = NSMakeRect(20, 112, 452, 24);
    [basicNote addSubview:basicTitle];
    NSTextField *basicDetail = make_wrapping_label(@"Clot Basic remains an unprivileged charge limiter and never runs a full charge, discharge and hold calibration cycle.",
                                                   11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    basicDetail.alignment = NSTextAlignmentCenter;
    basicDetail.frame = NSMakeRect(46, 148, 400, 60);
    [basicNote addSubview:basicDetail];
    [tab addSubview:basicNote];
    g_cal_basic_note = basicNote;

    // Pro calibration view.
    NSView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 492, 398)];
    NSTextField *title = make_label(@"Battery Calibration", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    title.frame = NSMakeRect(0, 0, 300, 18);
    [pro addSubview:title];

    NSArray<NSString *> *stepTitles = @[@"1\nCharge 100%", @"2\nDischarge to reserve", @"3\nCharge 100%", @"4\nHold at 100%"];
    for (int i = 0; i < 4; i++) {
        ClotCardView *box = [[ClotCardView alloc] initWithFrame:NSMakeRect((CGFloat)i * 125.0, 28, 117, 58)];
        box.fillOverride = [NSColor controlBackgroundColor];
        box.borderOverride = [NSColor separatorColor];
        box.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cal.step.%d", i];
        [pro addSubview:box];
        g_cal_step_boxes[i] = box;
        NSTextField *label = make_wrapping_label(stepTitles[(NSUInteger)i], 10.5, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
        label.alignment = NSTextAlignmentCenter;
        label.frame = NSMakeRect(6, 8, 105, 42);
        [box addSubview:label];
        g_cal_step_labels[i] = label;
    }

    NSTextField *status = make_label(@"Calibration idle", 11.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    status.frame = NSMakeRect(0, 98, 492, 16);
    status.accessibilityIdentifier = @"clot.pro.cal.status";
    [pro addSubview:status];
    g_cal_status_label = status;

    NSTextField *reserveLabel = make_label(@"Reserve", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    reserveLabel.frame = NSMakeRect(0, 132, 220, 16);
    [pro addSubview:reserveLabel];
    NSPopUpButton *reservePopup = make_popup(@[@"15%", @"20%", @"25%"], @[@15, @20, @25], @selector(handleCalReserve:));
    reservePopup.frame = NSMakeRect(0, 152, 200, 26);
    reservePopup.accessibilityIdentifier = @"clot.pro.cal.reserve";
    [pro addSubview:reservePopup];
    g_cal_reserve_popup = reservePopup;

    NSTextField *holdLabel = make_label(@"Hold Duration", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    holdLabel.frame = NSMakeRect(252, 132, 240, 16);
    [pro addSubview:holdLabel];
    NSPopUpButton *holdPopup = make_popup(@[@"30 min", @"60 min", @"90 min", @"120 min"], @[@30, @60, @90, @120], @selector(handleCalHold:));
    holdPopup.frame = NSMakeRect(252, 152, 220, 26);
    holdPopup.accessibilityIdentifier = @"clot.pro.cal.hold";
    [pro addSubview:holdPopup];
    g_cal_hold_popup = holdPopup;

    NSButton *toggle = make_button(@"Start Calibration", @selector(handleCalToggle:), NSControlSizeRegular);
    toggle.frame = NSMakeRect(0, 198, 190, 32);
    toggle.accessibilityIdentifier = @"clot.pro.cal.toggle";
    [pro addSubview:toggle];
    g_cal_toggle_button = toggle;

    NSTextField *detail = make_wrapping_label(@"Calibration charges to 100%, discharges to the configured reserve, charges to 100% again, then holds for the selected duration.",
                                             10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detail.frame = NSMakeRect(0, 246, 492, 48);
    [pro addSubview:detail];

    [tab addSubview:pro];
    g_cal_pro_view = pro;
}

static void buildTabSchedules(NSView *tab) {
    NSSegmentedControl *slots = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 492, 26)];
    slots.segmentCount = kScheduleSlotCount;
    slots.trackingMode = NSSegmentSwitchTrackingSelectOne;
    slots.controlSize = NSControlSizeSmall;
    slots.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    for (NSInteger i = 0; i < kScheduleSlotCount; i++) {
        [slots setLabel:[NSString stringWithFormat:@"%ld", (long)(i + 1)] forSegment:i];
        [slots setWidth:61.0 forSegment:i];
    }
    slots.selectedSegment = 0;
    slots.target = g_controller;
    slots.action = @selector(handleSlotChange:);
    slots.accessibilityIdentifier = @"clot.pro.schedule.slot";
    [tab addSubview:slots];
    g_slot_selector = slots;

    ClotCardView *summaryCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 34, 492, 92)];
    [tab addSubview:summaryCard];
    NSTextField *summary = make_wrapping_label(@"No enabled schedules.", 10.5, NSFontWeightRegular, [NSColor labelColor]);
    summary.frame = NSMakeRect(10, 8, 472, 76);
    summary.accessibilityIdentifier = @"clot.pro.schedule.summary";
    [summaryCard addSubview:summary];
    g_schedule_summary = summary;

    NSTextField *enabledLabel = make_label(@"Enabled", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    enabledLabel.frame = NSMakeRect(0, 140, 300, 18);
    [tab addSubview:enabledLabel];
    NSSwitch *enabledSwitch = make_switch(0, @selector(handleScheduleActionChange:));
    enabledSwitch.frame = NSMakeRect(448, 136, 38, 22);
    enabledSwitch.accessibilityIdentifier = @"clot.pro.schedule.enabled";
    [tab addSubview:enabledSwitch];
    g_schedule_enabled_switch = enabledSwitch;

    NSTextField *weekdayLabel = make_label(@"Weekday", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    weekdayLabel.frame = NSMakeRect(0, 172, 200, 16);
    [tab addSubview:weekdayLabel];
    NSPopUpButton *weekdayPopup = make_popup(@[@"Daily", @"Weekdays", @"Weekends", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", @"Sun"],
                                             @[@127, @31, @96, @1, @2, @4, @8, @16, @32, @64],
                                             @selector(handleScheduleActionChange:));
    weekdayPopup.frame = NSMakeRect(0, 190, 220, 26);
    weekdayPopup.accessibilityIdentifier = @"clot.pro.schedule.weekday";
    [tab addSubview:weekdayPopup];
    g_schedule_weekday_popup = weekdayPopup;

    NSTextField *hourLabel = make_label(@"Hour", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    hourLabel.frame = NSMakeRect(236, 172, 100, 16);
    [tab addSubview:hourLabel];
    NSMutableArray<NSString *> *hourTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *hourTags = [NSMutableArray array];
    for (int h = 0; h < 24; h++) {
        [hourTitles addObject:[NSString stringWithFormat:@"%02d", h]];
        [hourTags addObject:@(h)];
    }
    NSPopUpButton *hourPopup = make_popup(hourTitles, hourTags, @selector(handleScheduleActionChange:));
    hourPopup.frame = NSMakeRect(236, 190, 110, 26);
    hourPopup.accessibilityIdentifier = @"clot.pro.schedule.hour";
    [tab addSubview:hourPopup];
    g_schedule_hour_popup = hourPopup;

    NSTextField *minuteLabel = make_label(@"Minute", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    minuteLabel.frame = NSMakeRect(362, 172, 130, 16);
    [tab addSubview:minuteLabel];
    NSMutableArray<NSString *> *minuteTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *minuteTags = [NSMutableArray array];
    for (int m = 0; m < 60; m += 5) {
        [minuteTitles addObject:[NSString stringWithFormat:@"%02d", m]];
        [minuteTags addObject:@(m)];
    }
    NSPopUpButton *minutePopup = make_popup(minuteTitles, minuteTags, @selector(handleScheduleActionChange:));
    minutePopup.frame = NSMakeRect(362, 190, 130, 26);
    minutePopup.accessibilityIdentifier = @"clot.pro.schedule.minute";
    [tab addSubview:minutePopup];
    g_schedule_minute_popup = minutePopup;

    NSTextField *actionLabel = make_label(@"Action", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    actionLabel.frame = NSMakeRect(0, 224, 250, 16);
    [tab addSubview:actionLabel];

    NSMutableArray<NSString *> *actionTitles = [NSMutableArray arrayWithArray:@[@"Set Limit", @"Top Up to 100%"]];
    NSMutableArray<NSNumber *> *actionTags = [NSMutableArray arrayWithArray:@[@0, @1]];
    if (g_is_pro) {
        [actionTitles addObject:@"Discharge"];
        [actionTags addObject:@2];
    }
    [actionTitles addObjectsFromArray:@[@"Start Sailing", @"Disable Limit", @"Restore Limit"]];
    [actionTags addObjectsFromArray:@[@3, @4, @5]];
    NSPopUpButton *actionPopup = make_popup(actionTitles, actionTags, @selector(handleScheduleActionChange:));
    actionPopup.frame = NSMakeRect(0, 242, 250, 26);
    actionPopup.accessibilityIdentifier = @"clot.pro.schedule.action";
    [tab addSubview:actionPopup];
    g_schedule_action_popup = actionPopup;

    NSTextField *targetLabel = make_label(@"Target %", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    targetLabel.frame = NSMakeRect(266, 224, 100, 16);
    [tab addSubview:targetLabel];
    g_schedule_target_label = targetLabel;

    NSMutableArray<NSString *> *targetTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *targetTags = [NSMutableArray array];
    for (int value = 15; value <= 100; value += 5) {
        [targetTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [targetTags addObject:@(value)];
    }
    NSPopUpButton *targetPopup = make_popup(targetTitles, targetTags, @selector(handleScheduleActionChange:));
    targetPopup.frame = NSMakeRect(266, 242, 100, 26);
    targetPopup.accessibilityIdentifier = @"clot.pro.schedule.target";
    [tab addSubview:targetPopup];
    g_schedule_target_popup = targetPopup;

    NSTextField *upperLabel = make_label(@"Upper %", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    upperLabel.frame = NSMakeRect(382, 224, 110, 16);
    [tab addSubview:upperLabel];
    g_schedule_upper_label = upperLabel;

    NSMutableArray<NSString *> *upperTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *upperTags = [NSMutableArray array];
    for (int value = 50; value <= 100; value += 5) {
        [upperTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [upperTags addObject:@(value)];
    }
    NSPopUpButton *upperPopup = make_popup(upperTitles, upperTags, @selector(handleScheduleActionChange:));
    upperPopup.frame = NSMakeRect(382, 242, 110, 26);
    upperPopup.accessibilityIdentifier = @"clot.pro.schedule.upper";
    [tab addSubview:upperPopup];
    g_schedule_upper_popup = upperPopup;

    NSButton *save = make_button(@"Save Schedule", @selector(handleScheduleSave:), NSControlSizeRegular);
    save.frame = NSMakeRect(0, 288, 170, 32);
    save.accessibilityIdentifier = @"clot.pro.schedule.save";
    [tab addSubview:save];
    g_schedule_save_button = save;

    NSTextField *scheduleError = make_wrapping_label(@"", 10.5, NSFontWeightRegular, [NSColor systemRedColor]);
    scheduleError.frame = NSMakeRect(182, 288, 310, 32);
    scheduleError.hidden = YES;
    scheduleError.accessibilityIdentifier = @"clot.pro.schedule.error";
    [tab addSubview:scheduleError];
    g_schedule_error_label = scheduleError;

    NSTextField *info = make_wrapping_label(@"Schedules run in local time using up to eight weekly slots. Changes are applied by the Clot Pro runtime when you save.",
                                            10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    info.frame = NSMakeRect(0, 334, 492, 40);
    [tab addSubview:info];

    update_schedule_arg_controls();
}

static void buildTabHardware(NSView *tab) {
    // Basic edition summary.
    NSView *basic = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 492, 398)];
    ClotCardView *basicCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 492, 150)];
    [basic addSubview:basicCard];
    NSTextField *summary = make_wrapping_label(@"Clot Basic — Unprivileged PowerUI, zero admin helper",
                                               15.0, NSFontWeightSemibold, [NSColor labelColor]);
    summary.frame = NSMakeRect(20, 22, 452, 30);
    summary.accessibilityIdentifier = @"clot.pro.basic.summary";
    [basicCard addSubview:summary];
    g_basic_edition_summary = summary;
    NSTextField *detail = make_wrapping_label(@"Basic runs without an administrator helper and uses only unprivileged PowerUI controls. Hardware SMC backends, MagSafe LED control and automated calibration live in Clot Pro.",
                                              11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detail.frame = NSMakeRect(20, 62, 452, 68);
    [basicCard addSubview:detail];
    [tab addSubview:basic];
    g_hardware_basic_view = basic;

    // Pro helper and hardware view.
    NSView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 492, 398)];

    ClotCardView *helperCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 492, 126)];
    [pro addSubview:helperCard];
    NSTextField *helperTitle = make_label(@"Clot Pro Helper", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    helperTitle.frame = NSMakeRect(14, 12, 300, 18);
    [helperCard addSubview:helperTitle];

    NSTextField *helperStatus = make_label(@"Helper not installed", 12.0, NSFontWeightMedium, [NSColor labelColor]);
    helperStatus.frame = NSMakeRect(14, 34, 464, 18);
    helperStatus.accessibilityIdentifier = @"clot.pro.helper.status";
    [helperCard addSubview:helperStatus];
    g_helper_status_label = helperStatus;

    NSTextField *helperDetail = make_wrapping_label(@"", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    helperDetail.frame = NSMakeRect(14, 54, 464, 30);
    helperDetail.accessibilityIdentifier = @"clot.pro.helper.detail";
    [helperCard addSubview:helperDetail];
    g_helper_detail_label = helperDetail;

    NSButton *helperPrimary = make_button(@"Install Helper…", @selector(handleHelperPrimary:), NSControlSizeRegular);
    helperPrimary.frame = NSMakeRect(14, 88, 170, 28);
    helperPrimary.accessibilityIdentifier = @"clot.pro.helper.primary";
    [helperCard addSubview:helperPrimary];
    g_helper_primary_button = helperPrimary;

    NSButton *loginItems = make_button(@"Open Login Items…", @selector(handleOpenLoginItems:), NSControlSizeSmall);
    loginItems.frame = NSMakeRect(192, 90, 150, 24);
    loginItems.accessibilityIdentifier = @"clot.pro.helper.login_items";
    [helperCard addSubview:loginItems];
    g_open_login_items_button = loginItems;

    // Capability matrix.
    ClotCardView *capsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 138, 492, 156)];
    [pro addSubview:capsCard];
    NSTextField *capsTitle = make_label(@"Hardware Capabilities", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    capsTitle.frame = NSMakeRect(14, 12, 300, 18);
    [capsCard addSubview:capsTitle];

    NSArray<NSString *> *capNames = @[@"PowerUI", @"GoldenGate SMC", @"Tahoe SMC", @"Preferences", @"MagSafe LED"];
    NSTextField *__strong *capTargets[5] = { &g_cap_powerui_label, &g_cap_goldengate_label,
                                             &g_cap_tahoe_label, &g_cap_preferences_label,
                                             &g_cap_led_label };
    for (int i = 0; i < 5; i++) {
        CGFloat y = 38.0 + (CGFloat)i * 22.0;
        NSTextField *name = make_label(capNames[(NSUInteger)i], 11.5, NSFontWeightMedium, [NSColor labelColor]);
        name.frame = NSMakeRect(14, y, 220, 16);
        [capsCard addSubview:name];
        NSTextField *value = make_label(@"Not available", 11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        value.alignment = NSTextAlignmentRight;
        value.frame = NSMakeRect(250, y, 228, 16);
        value.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cap.%d", i];
        [capsCard addSubview:value];
        *capTargets[i] = value;
    }

    // MagSafe LED.
    ClotCardView *ledCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 306, 492, 82)];
    [pro addSubview:ledCard];
    NSTextField *ledTitle = make_label(@"MagSafe LED", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    ledTitle.frame = NSMakeRect(14, 12, 300, 18);
    [ledCard addSubview:ledTitle];
    NSSegmentedControl *led = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 38, 464, 28)];
    led.segmentCount = 4;
    led.trackingMode = NSSegmentSwitchTrackingSelectOne;
    led.controlSize = NSControlSizeSmall;
    NSArray<NSString *> *ledTitles = @[@"Auto", @"Green", @"Amber", @"Off"];
    for (int i = 0; i < 4; i++) {
        [led setLabel:ledTitles[(NSUInteger)i] forSegment:i];
        [led setWidth:116.0 forSegment:i];
    }
    led.selectedSegment = 0;
    led.target = g_controller;
    led.action = @selector(handleLedControl:);
    led.accessibilityIdentifier = @"clot.pro.hardware.led";
    [ledCard addSubview:led];
    g_led_control = led;

    [tab addSubview:pro];
    g_hardware_pro_view = pro;
}

static void positionSettingsWindow(NSWindow *window);

static void buildSettingsWindowIfNeeded(void) {
    if (g_settings_window != nil) return;
    if (NSApp == nil) {
        (void)[NSApplication sharedApplication];
    }

    NSRect contentRect = NSMakeRect(0, 0, kSettingsWidth, kSettingsHeight);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:contentRect
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = g_is_pro ? @"Clot Pro Settings" : @"Clot Basic Settings";
    window.releasedWhenClosed = NO;

    ClotFlippedView *root = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kSettingsWidth, kSettingsHeight)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    window.contentView = root;

    NSSegmentedControl *tabs = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 12, 492, 28)];
    tabs.segmentCount = 5;
    tabs.trackingMode = NSSegmentSwitchTrackingSelectOne;
    tabs.controlSize = NSControlSizeSmall;
    tabs.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
    NSArray<NSString *> *tabTitles = @[@"Limiter & Sleep", @"Sailing & Heat", @"Calibration", @"Schedules", @"Hardware & Helper"];
    for (int i = 0; i < 5; i++) {
        [tabs setLabel:tabTitles[(NSUInteger)i] forSegment:i];
        [tabs setWidth:98.0 forSegment:i];
    }
    tabs.selectedSegment = 0;
    tabs.target = g_controller;
    tabs.action = @selector(handleTabChange:);
    tabs.accessibilityIdentifier = @"clot.pro.settings.tabs";
    [root addSubview:tabs];
    g_tab_control = tabs;

    NSView *container = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(14, 48, 492, 398)];
    container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:container];

    for (int i = 0; i < 5; i++) {
        NSView *tab = make_tab_view(NSMakeRect(0, 0, 492, 398));
        tab.hidden = i != 0;
        [container addSubview:tab];
        g_tab_views[i] = tab;
    }

    buildTabLimiter(g_tab_views[0]);
    buildTabSailingHeat(g_tab_views[1]);
    buildTabCalibration(g_tab_views[2]);
    buildTabSchedules(g_tab_views[3]);
    buildTabHardware(g_tab_views[4]);

    g_settings_window = window;
    positionSettingsWindow(window);
}

// ---------------------------------------------------------------------------
// Window positioning.
// ---------------------------------------------------------------------------

static void positionSettingsWindow(NSWindow *window) {
    if (window == nil) return;
    NSScreen *screen = [NSScreen mainScreen];
    if (screen != nil) {
        NSRect visible = screen.visibleFrame;
        if (visible.size.width > 0.0 && visible.size.height > 0.0) {
            NSRect frame = window.frame;
            frame.origin.x = roundf(visible.origin.x + (visible.size.width - frame.size.width) / 2.0);
            frame.origin.y = roundf(visible.origin.y + (visible.size.height - frame.size.height) / 2.0);
            [window setFrame:frame display:NO];
            return;
        }
    }
    [window setFrameOrigin:NSMakePoint(100.0, 100.0)];
}

static void apply_tab_visibility(void) {
    for (int i = 0; i < 5; i++) {
        NSView *tab = g_tab_views[i];
        if (tab != nil) {
            tab.hidden = i != g_selected_tab;
        }
    }
    if (g_tab_control != nil) {
        g_tab_control.selectedSegment = g_selected_tab;
    }
}

// ---------------------------------------------------------------------------
// Defaults and local clock helpers.
// ---------------------------------------------------------------------------

int32_t clot_pro_defaults_get_int(const char *key, int32_t fallback) {
    if (key == NULL || key[0] == '\0') return fallback;
    NSString *name = [NSString stringWithUTF8String:key];
    if (name == nil) return fallback;
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:name];
    if (![value isKindOfClass:[NSNumber class]]) return fallback;
    return (int32_t)[(NSNumber *)value intValue];
}

void clot_pro_defaults_set_int(const char *key, int32_t value) {
    if (key == NULL || key[0] == '\0') return;
    NSString *name = [NSString stringWithUTF8String:key];
    if (name == nil) return;
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)value forKey:name];
}

int32_t clot_pro_local_clock(int64_t *out_epoch_min, int32_t *out_weekday, int32_t *out_minute_of_day) {
    @autoreleasepool {
        NSDate *now = [NSDate date];
        NSTimeInterval seconds = now.timeIntervalSince1970;
        int64_t epoch_min = (int64_t)floor(seconds / 60.0);
        NSCalendar *calendar = [NSCalendar currentCalendar];
        NSDateComponents *parts = [calendar components:(NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute)
                                              fromDate:now];
        NSInteger weekday = parts.weekday; // 1 = Sunday, 2 = Monday, ... 7 = Saturday.
        int32_t monday_based = 0;
        if (weekday == 1) {
            monday_based = 6;
        } else if (weekday >= 2 && weekday <= 7) {
            monday_based = (int32_t)(weekday - 2);
        }
        int32_t minute_of_day = (int32_t)(parts.hour * 60 + parts.minute);
        if (out_epoch_min != NULL) *out_epoch_min = epoch_min;
        if (out_weekday != NULL) *out_weekday = monday_based;
        if (out_minute_of_day != NULL) *out_minute_of_day = minute_of_day;
        return 1;
    }
}

// ---------------------------------------------------------------------------
// State initialization.
// ---------------------------------------------------------------------------

static void reset_state(void) {
    g_tel = (ClotTelemetryState){
        .soc = -1,
        .charging = 0,
        .external_power = 0,
        .stale = 0,
        .temp_centi_c = INT32_MIN,
        .battery_mw = 0,
        .system_mw = 0,
        .health_pct = -1,
        .cycles = -1,
    };
    g_eng = (ClotEngineState){
        .mode = CLOT_UI_MODE_IDLE,
        .backend = CLOT_UI_BACKEND_NONE,
        .macos_major = 15,
        .effective_limit = 80,
        .slider_min = 80,
        .slider_max = 100,
        .sailing_lower = 75,
        .target_pct = 100,
        .limit_clamped = 0,
        .mismatch_storm = 0,
        .helper_status = CLOT_UI_HELPER_NOT_INSTALLED,
        .cal_step = 0,
        .topup_active = 0,
        .discharging_active = 0,
        .paused_active = 0,
    };
    g_set = (ClotSettingsState){
        .charge_limit = 80,
        .allow_below_80 = 0,
        .sailing_enabled = 0,
        .sailing_delta = 5,
        .auto_discharge = 0,
        .discharge_floor = 20,
        .heat_enabled = 1,
        .heat_max_c = 35,
        .heat_hysteresis_s = 288,
        .cal_reserve = 15,
        .cal_hold_min = 60,
        .stop_on_sleep = 0,
        .keep_awake = 0,
        .led_mode = 0,
    };
    for (int i = 0; i < 8; i++) {
        g_sched[i] = (ClotScheduleState){
            .slot = i,
            .enabled = 0,
            .weekday_mask = 127,
            .hour = 7,
            .minute = 30,
            .action_kind = 1,
            .arg1 = 0,
            .arg2 = 0,
        };
    }
    g_caps = (ClotCapsState){
        .powerui = 0,
        .goldengate = 0,
        .tahoe = 0,
        .preferences = 0,
        .magsafe_led = 0,
        .helper_connected = 0,
    };
    g_schedule_draft_dirty = NO;
}

// ---------------------------------------------------------------------------
// Public API.
// ---------------------------------------------------------------------------

void clot_pro_ui_init(int32_t is_pro) {
    clot_pro_ui_teardown();
    g_is_pro = is_pro != 0;
    g_selected_tab = 0;
    g_selected_slot = 0;
    g_engine_sailing_limit = -1;
    g_engine_sailing_delta = -1;
    g_engine_allow_below = -1;
    g_engine_sailing_is_pro = NO;
    reset_state();
    g_controller = [[ClotProUIController alloc] init];
}

void clot_pro_ui_teardown(void) {
    if (g_popover != nil) {
        if (g_popover.isShown) [g_popover close];
        g_popover = nil;
    }
    g_popover_vc = nil;
    g_popover_root = nil;

    g_title_label = nil;
    g_soc_label = nil;
    g_power_label = nil;
    g_temp_value = nil;
    g_batt_power_value = nil;
    g_health_value = nil;
    g_cycles_value = nil;

    g_limit_readout = nil;
    g_limit_hint = nil;
    g_limit_slider = nil;
    for (int i = 0; i < 4; i++) g_preset_buttons[i] = nil;

    g_topup_button = nil;
    g_pause_button = nil;
    g_discharge_button = nil;

    g_mode_headline = nil;
    g_backend_badge = nil;
    g_mismatch_banner = nil;
    g_control_banner = nil;
    g_control_action_button = nil;
    g_helper_banner = nil;
    g_helper_banner_button = nil;

    g_footer_settings_button = nil;
    g_footer_schedules_button = nil;
    g_refresh_button = nil;
    g_quit_button = nil;

    if (g_settings_window != nil) {
        [g_settings_window orderOut:nil];
        [g_settings_window close];
        g_settings_window = nil;
    }
    g_tab_control = nil;
    for (int i = 0; i < 5; i++) g_tab_views[i] = nil;

    g_settings_limit_readout = nil;
    g_settings_limit_hint = nil;
    g_settings_limit_slider = nil;
    g_allow_below_row = nil;
    g_allow_below_switch = nil;
    g_keep_awake_row = nil;
    g_keep_awake_switch = nil;
    g_stop_sleep_row = nil;
    g_stop_sleep_switch = nil;

    g_sailing_switch = nil;
    g_sailing_delta_slider = nil;
    g_sailing_delta_readout = nil;
    g_sailing_lower_label = nil;
    g_auto_discharge_row = nil;
    g_auto_discharge_switch = nil;
    g_discharge_floor_slider = nil;
    g_discharge_floor_readout = nil;
    g_heat_switch = nil;
    g_heat_temp_slider = nil;
    g_heat_temp_readout = nil;
    g_heat_hysteresis_popup = nil;
    g_heat_detail_label = nil;

    g_cal_basic_note = nil;
    g_cal_pro_view = nil;
    for (int i = 0; i < 4; i++) {
        g_cal_step_boxes[i] = nil;
        g_cal_step_labels[i] = nil;
    }
    g_cal_status_label = nil;
    g_cal_reserve_popup = nil;
    g_cal_hold_popup = nil;
    g_cal_toggle_button = nil;

    g_slot_selector = nil;
    g_schedule_summary = nil;
    g_schedule_enabled_switch = nil;
    g_schedule_weekday_popup = nil;
    g_schedule_hour_popup = nil;
    g_schedule_minute_popup = nil;
    g_schedule_action_popup = nil;
    g_schedule_target_popup = nil;
    g_schedule_upper_popup = nil;
    g_schedule_target_label = nil;
    g_schedule_upper_label = nil;
    g_schedule_save_button = nil;
    g_schedule_error_label = nil;

    g_hardware_basic_view = nil;
    g_hardware_pro_view = nil;
    g_basic_edition_summary = nil;
    g_helper_status_label = nil;
    g_helper_detail_label = nil;
    g_helper_primary_button = nil;
    g_open_login_items_button = nil;
    g_cap_powerui_label = nil;
    g_cap_goldengate_label = nil;
    g_cap_tahoe_label = nil;
    g_cap_preferences_label = nil;
    g_cap_led_label = nil;
    g_led_control = nil;

    g_controller = nil;
    g_action_handler = NULL;
    g_schedule_handler = NULL;
    g_schedule_draft_dirty = NO;
}

void clot_pro_ui_set_action_handler(ClotProUIActionFn fn) {
    g_action_handler = fn;
}

void clot_pro_ui_set_schedule_handler(ClotProUIScheduleFn fn) {
    g_schedule_handler = fn;
}

void clot_pro_ui_toggle_popover(void *status_button_objc) {
    buildPopoverIfNeeded();
    if (g_popover == nil) return;
    if (g_popover.isShown) {
        [g_popover close];
        return;
    }
    id object = (__bridge id)status_button_objc;
    if (object != nil && [object isKindOfClass:[NSView class]]) {
        NSView *view = (NSView *)object;
        [g_popover showRelativeToRect:view.bounds ofView:view preferredEdge:NSRectEdgeMinY];
    }
}

void clot_pro_ui_close_popover(void) {
    if (g_popover != nil && g_popover.isShown) {
        [g_popover close];
    }
}

void clot_pro_ui_open_settings(int32_t tab_index) {
    buildSettingsWindowIfNeeded();
    if (g_settings_window == nil) return;
    g_selected_tab = clamp_int(tab_index, 0, 4);
    apply_tab_visibility();
    [g_settings_window makeKeyAndOrderFront:nil];
}

void clot_pro_ui_update_telemetry(int32_t soc, int32_t charging, int32_t external_power,
                                  int32_t stale, int32_t temp_centi_c, int32_t battery_mw,
                                  int32_t system_mw, int32_t health_pct, int32_t cycles) {
    g_tel.soc = soc;
    g_tel.charging = charging;
    g_tel.external_power = external_power;
    g_tel.stale = stale;
    g_tel.temp_centi_c = temp_centi_c;
    g_tel.battery_mw = battery_mw;
    g_tel.system_mw = system_mw;
    g_tel.health_pct = health_pct;
    g_tel.cycles = cycles;
    refreshTelemetryUI();
    if (g_mode_headline != nil) {
        g_mode_headline.stringValue = mode_headline_text();
    }
}

void clot_pro_ui_update_engine(int32_t mode, int32_t backend, int32_t macos_major,
                               int32_t effective_limit, int32_t slider_min, int32_t slider_max,
                               int32_t sailing_lower, int32_t target_pct, int32_t limit_clamped,
                               int32_t mismatch_storm, int32_t helper_status, int32_t cal_step,
                               int32_t topup_active, int32_t discharging_active,
                               int32_t paused_active) {
    g_eng.mode = mode;
    g_eng.backend = backend;
    g_eng.macos_major = macos_major;
    g_eng.effective_limit = effective_limit;
    g_eng.slider_min = slider_min;
    g_eng.slider_max = slider_max;
    g_eng.sailing_lower = sailing_lower;
    g_eng.target_pct = target_pct;
    g_eng.limit_clamped = limit_clamped;
    g_eng.mismatch_storm = mismatch_storm;
    g_eng.helper_status = helper_status;
    g_eng.cal_step = cal_step;
    g_eng.topup_active = topup_active;
    g_eng.discharging_active = discharging_active;
    g_eng.paused_active = paused_active;

    if (effective_limit > 0) {
        g_set.charge_limit = effective_limit;
    }
    g_engine_sailing_limit = g_eng.effective_limit;
    g_engine_sailing_delta = g_set.sailing_delta;
    g_engine_allow_below = g_set.allow_below_80;
    g_engine_sailing_is_pro = g_is_pro;

    refreshPowerStateUI();
    refreshLimitUI();
    refreshQuickActionsUI();
    refreshModeAndBackendUI();
    refreshCalibrationUI();
    refreshHelperCardUI();
    refreshSettingsUI();
}

void clot_pro_ui_update_settings(int32_t charge_limit, int32_t allow_below_80,
                                 int32_t sailing_enabled, int32_t sailing_delta,
                                 int32_t auto_discharge, int32_t discharge_floor,
                                 int32_t heat_enabled, int32_t heat_max_c,
                                 int32_t heat_hysteresis_s, int32_t cal_reserve,
                                 int32_t cal_hold_min, int32_t stop_on_sleep,
                                 int32_t keep_awake, int32_t led_mode) {
    g_set.charge_limit = charge_limit;
    g_set.allow_below_80 = allow_below_80;
    g_set.sailing_enabled = sailing_enabled;
    g_set.sailing_delta = sailing_delta;
    g_set.auto_discharge = auto_discharge;
    g_set.discharge_floor = discharge_floor;
    g_set.heat_enabled = heat_enabled;
    g_set.heat_max_c = heat_max_c;
    g_set.heat_hysteresis_s = heat_hysteresis_s;
    g_set.cal_reserve = cal_reserve;
    g_set.cal_hold_min = cal_hold_min;
    g_set.stop_on_sleep = stop_on_sleep;
    g_set.keep_awake = keep_awake;
    g_set.led_mode = led_mode;

    if (charge_limit > 0) {
        g_eng.effective_limit = charge_limit;
    }

    refreshSettingsUI();
    refreshModeAndBackendUI();
}

void clot_pro_ui_update_schedule(int32_t slot, int32_t enabled, int32_t weekday_mask,
                                 int32_t hour, int32_t minute, int32_t action_kind,
                                 int32_t arg1, int32_t arg2) {
    if (slot < 0 || slot >= 8) return;
    g_sched[slot] = (ClotScheduleState){
        .slot = slot,
        .enabled = enabled,
        .weekday_mask = weekday_mask,
        .hour = hour,
        .minute = minute,
        .action_kind = action_kind,
        .arg1 = arg1,
        .arg2 = arg2,
    };
    refreshSchedulesUI(!g_schedule_draft_dirty);
}

void clot_pro_ui_schedule_save_result(int32_t slot, int32_t accepted, const char *error_msg) {
    (void)slot;
    if (g_schedule_error_label != nil) {
        if (accepted != 0) {
            g_schedule_error_label.stringValue = @"";
            g_schedule_error_label.hidden = YES;
        } else {
            NSString *message = error_msg != NULL ? [NSString stringWithUTF8String:error_msg] : nil;
            if (message == nil || message.length == 0) {
                message = @"Invalid schedule range or time";
            }
            g_schedule_error_label.stringValue = message;
            g_schedule_error_label.hidden = NO;
        }
    }
    if (accepted != 0) {
        g_schedule_draft_dirty = NO;
        refreshSchedulesUI(YES);
    }
}

void clot_pro_ui_update_caps(int32_t powerui, int32_t goldengate, int32_t tahoe,
                             int32_t preferences, int32_t magsafe_led,
                             int32_t helper_connected) {
    g_caps.powerui = powerui;
    g_caps.goldengate = goldengate;
    g_caps.tahoe = tahoe;
    g_caps.preferences = preferences;
    g_caps.magsafe_led = magsafe_led;
    g_caps.helper_connected = helper_connected;
    refreshCapsUI();
}

int32_t clot_pro_ui_test_build_views(void) {
    if (NSApp == nil) {
        (void)[NSApplication sharedApplication];
    }
    buildPopoverIfNeeded();
    buildSettingsWindowIfNeeded();
    apply_tab_visibility();
    refreshAllUI();
    return (g_popover != nil && g_settings_window != nil) ? 1 : 0;
}

int32_t clot_pro_ui_test_trigger_action(int32_t action, int32_t a, int32_t b, int32_t c) {
    emit_action(action, a, b, c);
    return 1;
}

// ---------------------------------------------------------------------------
// Controller implementation.
// ---------------------------------------------------------------------------

// The charge-limit sliders are non-continuous, so AppKit delivers the action
// only when tracking completes (mouse-up or keyboard commit).
static void apply_limit_slider_value(NSSlider *slider) {
    if (slider == nil) return;
    int32_t value = clamp_int((int32_t)lround(slider.doubleValue), effective_slider_min(), effective_slider_max());
    g_set.charge_limit = value;
    g_eng.effective_limit = value;
    refreshLimitUI();
    emit_action(CLOT_UI_ACTION_SET_LIMIT, value, 0, 0);
}

@implementation ClotProUIController

- (void)handleLimitSlider:(id)sender {
    apply_limit_slider_value((NSSlider *)sender);
}

- (void)handlePreset:(id)sender {
    NSButton *button = (NSButton *)sender;
    int32_t value = clamp_int((int32_t)button.tag, effective_slider_min(), effective_slider_max());
    g_set.charge_limit = value;
    g_eng.effective_limit = value;
    refreshLimitUI();
    emit_action(CLOT_UI_ACTION_SET_LIMIT, value, 0, 0);
}

- (void)handleTopUp:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_TOGGLE_TOPUP, 0, 0, 0);
}

- (void)handlePause:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_TOGGLE_PAUSE, 0, 0, 0);
}

- (void)handleDischarge:(id)sender {
    (void)sender;
    if (g_eng.discharging_active != 0) {
        emit_action(CLOT_UI_ACTION_STOP_DISCHARGE, 0, 0, 0);
        return;
    }
    int32_t target = g_eng.target_pct;
    if (target < 15 || target > 95) {
        target = clamp_int(g_set.discharge_floor, 15, 95);
    }
    emit_action(CLOT_UI_ACTION_TOGGLE_DISCHARGE, target, 0, 0);
}

- (void)handleControlAction:(id)sender {
    (void)sender;
    if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
        emit_action(CLOT_UI_ACTION_AUTHORIZE_CONTROL, 0, 0, 0);
    } else if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
        emit_action(CLOT_UI_ACTION_ACKNOWLEDGE_RECOVERY, 0, 0, 0);
    }
}

- (void)handleSettingsButton:(id)sender {
    NSButton *button = (NSButton *)sender;
    int32_t tab = clamp_int((int32_t)button.tag, 0, 4);
    clot_pro_ui_open_settings(tab);
}

- (void)handleHelperPrimary:(id)sender {
    (void)sender;
    if (g_eng.helper_status == CLOT_UI_HELPER_DISCONNECTED) {
        emit_action(CLOT_UI_ACTION_RECONNECT_HELPER, 0, 0, 0);
        return;
    }
    emit_action(CLOT_UI_ACTION_HELPER, g_eng.helper_status, 0, 0);
}

- (void)handleOpenLoginItems:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_OPEN_LOGIN_ITEMS, 0, 0, 0);
}

- (void)handleRefresh:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_REFRESH, 0, 0, 0);
}

- (void)handleQuit:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_QUIT, 0, 0, 0);
}

- (void)handleAllowBelow80:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.allow_below_80 = value;
    refreshSettingsUI();
    refreshModeAndBackendUI();
    emit_action(CLOT_UI_ACTION_SET_ALLOW_BELOW_80, value, 0, 0);
}

- (void)handleKeepAwake:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.keep_awake = value;
    emit_action(CLOT_UI_ACTION_SET_KEEP_AWAKE, value, 0, 0);
}

- (void)handleStopOnSleep:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.stop_on_sleep = value;
    emit_action(CLOT_UI_ACTION_SET_STOP_ON_SLEEP, value, 0, 0);
}

- (void)handleSailingSwitch:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.sailing_enabled = value;
    emit_action(CLOT_UI_ACTION_SET_SAILING, value, clamp_int(g_set.sailing_delta, 5, 80), 0);
}

- (void)handleSailingDelta:(id)sender {
    NSSlider *slider = (NSSlider *)sender;
    int32_t value = clamp_int((int32_t)lround(slider.doubleValue), 5, 80);
    g_set.sailing_delta = value;
    refreshSettingsUI();
    refreshModeAndBackendUI();
    emit_action(CLOT_UI_ACTION_SET_SAILING, g_set.sailing_enabled != 0 ? 1 : 0, value, 0);
}

- (void)handleAutoDischargeSwitch:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.auto_discharge = value;
    emit_action(CLOT_UI_ACTION_SET_AUTO_DISCHARGE, value, clamp_int(g_set.discharge_floor, 15, 80), 0);
}

- (void)handleDischargeFloorSlider:(id)sender {
    NSSlider *slider = (NSSlider *)sender;
    int32_t value = clamp_int((int32_t)lround(slider.doubleValue), 15, 80);
    g_set.discharge_floor = value;
    refreshSettingsUI();
    emit_action(CLOT_UI_ACTION_SET_AUTO_DISCHARGE, g_set.auto_discharge != 0 ? 1 : 0, value, 0);
}

- (void)handleHeatSwitch:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_set.heat_enabled = value;
    emit_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, value,
                clamp_int(g_set.heat_max_c, 30, 45),
                clamp_int(g_set.heat_hysteresis_s, 60, 900));
}

- (void)handleHeatTempSlider:(id)sender {
    NSSlider *slider = (NSSlider *)sender;
    int32_t value = clamp_int((int32_t)lround(slider.doubleValue), 30, 45);
    g_set.heat_max_c = value;
    refreshSettingsUI();
    emit_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, g_set.heat_enabled != 0 ? 1 : 0, value,
                clamp_int(g_set.heat_hysteresis_s, 60, 900));
}

- (void)handleHeatHysteresis:(id)sender {
    int32_t seconds = clamp_int(selected_tag((NSPopUpButton *)sender), 60, 900);
    g_set.heat_hysteresis_s = seconds;
    emit_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, g_set.heat_enabled != 0 ? 1 : 0,
                clamp_int(g_set.heat_max_c, 30, 45), seconds);
}

- (void)handleCalReserve:(id)sender {
    int32_t reserve = clamp_int(selected_tag((NSPopUpButton *)sender), 15, 25);
    g_set.cal_reserve = reserve;
    emit_action(CLOT_UI_ACTION_SET_CALIBRATION_CFG, reserve,
                clamp_int(g_set.cal_hold_min, 15, 120), 0);
}

- (void)handleCalHold:(id)sender {
    int32_t hold = clamp_int(selected_tag((NSPopUpButton *)sender), 15, 120);
    g_set.cal_hold_min = hold;
    emit_action(CLOT_UI_ACTION_SET_CALIBRATION_CFG,
                clamp_int(g_set.cal_reserve, 15, 25), hold, 0);
}

- (void)handleCalToggle:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_TOGGLE_CALIBRATION, 0, 0, 0);
}

- (void)handleLedControl:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    int32_t mode = clamp_int((int32_t)control.selectedSegment, 0, 3);
    g_set.led_mode = mode;
    emit_action(CLOT_UI_ACTION_SET_MAGSAFE_LED, mode, 0, 0);
}

- (void)handleTabChange:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    g_selected_tab = clamp_int((int32_t)control.selectedSegment, 0, 4);
    apply_tab_visibility();
}

- (void)handleSlotChange:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    g_selected_slot = clamp_int((int32_t)control.selectedSegment, 0, 7);
    g_schedule_draft_dirty = NO;
    if (g_schedule_error_label != nil) {
        g_schedule_error_label.stringValue = @"";
        g_schedule_error_label.hidden = YES;
    }
    load_slot_editor(g_selected_slot);
}

- (void)handleScheduleActionChange:(id)sender {
    (void)sender;
    g_schedule_draft_dirty = YES;
    update_schedule_arg_controls();
}

- (void)handleScheduleSave:(id)sender {
    (void)sender;
    int32_t slot = clamp_int(g_selected_slot, 0, 7);
    int32_t enabled = switch_value(g_schedule_enabled_switch);
    int32_t weekday_mask = selected_tag(g_schedule_weekday_popup);
    int32_t hour = clamp_int(selected_tag(g_schedule_hour_popup), 0, 23);
    int32_t minute = clamp_int(selected_tag(g_schedule_minute_popup), 0, 55);
    int32_t kind = selected_tag(g_schedule_action_popup);
    if (!g_is_pro && kind == 2) kind = 0;
    int32_t target = selected_tag(g_schedule_target_popup);
    int32_t upper = selected_tag(g_schedule_upper_popup);
    int32_t arg1 = 0;
    int32_t arg2 = 0;
    if (kind == 0) {
        arg1 = clamp_int(target, 20, 100);
    } else if (kind == 2) {
        arg1 = clamp_int(target, 15, 80);
    } else if (kind == 3) {
        arg1 = clamp_int(target, 20, 95);
        arg2 = clamp_int(upper, 50, 100);
    }
    // Keep the draft dirty until Blood validates the save through
    // clot_pro_ui_schedule_save_result(); rejected saves must preserve it.
    emit_schedule(slot, enabled, weekday_mask, hour, minute, kind, arg1, arg2);
}

@end
