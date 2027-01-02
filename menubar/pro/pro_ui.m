#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include "pro_ui.h"
#include "pro_services.h"

#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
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

static const CGFloat kPopoverWidth = 360.0;
static const CGFloat kPopoverHeight = 768.0;
static const CGFloat kSettingsWidth = 560.0;
static const CGFloat kSettingsHeight = 682.0;
static const CGFloat kSettingsTabWidth = 532.0;
static const CGFloat kSettingsTabHeight = 620.0;
static const CGFloat kCardRadius = 12.0;
static const NSInteger kScheduleSlotCount = 8;
enum { kHistorySeriesCapacity = CLOT_UI_HISTORY_MAX_POINTS };

#define CLOT_UI_METRIC_UNKNOWN INT32_MIN

@class ClotCardView;
@class ClotBatteryRingView;
@class ClotSparklineView;
@class ClotDropMarkView;
@class ClotProUIController;

static int32_t clamp_int(int32_t value, int32_t lo, int32_t hi);

// ---------------------------------------------------------------------------
// Palette and typography (docs/design-palette.md).
// ---------------------------------------------------------------------------

static NSColor *clot_srgb_color(CGFloat red, CGFloat green, CGFloat blue) {
    return [NSColor colorWithSRGBRed:(red / 255.0) green:(green / 255.0)
                                blue:(blue / 255.0) alpha:1.0];
}

static BOOL clot_is_dark_appearance(NSAppearance *appearance) {
    if (appearance == nil) return NO;
    NSString *best = [appearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
}

static NSColor *clot_dynamic_color(NSColor *light, NSColor *dark) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        return clot_is_dark_appearance(appearance) ? dark : light;
    }];
}

static NSColor *clot_canvas_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(250.0, 245.0, 242.0),
                                   clot_srgb_color(26.0, 13.0, 18.0));
    }
    return color;
}

static NSColor *clot_panel_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(255.0, 255.0, 255.0),
                                   clot_srgb_color(36.0, 21.0, 27.0));
    }
    return color;
}

#if CLOT_PRO
static NSColor *clot_panel_alt_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(255.0, 252.0, 251.0),
                                   clot_srgb_color(45.0, 27.0, 35.0));
    }
    return color;
}
#endif

static NSColor *clot_track_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(243.0, 228.0, 230.0),
                                   clot_srgb_color(47.0, 28.0, 36.0));
    }
    return color;
}

static NSColor *clot_border_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(216.0, 220.0, 224.0),
                                   clot_srgb_color(61.0, 39.0, 48.0));
    }
    return color;
}

static NSColor *clot_hairline_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(234.0, 222.0, 225.0),
                                   clot_srgb_color(54.0, 34.0, 43.0));
    }
    return color;
}

static NSColor *clot_text_primary_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(36.0, 19.0, 24.0),
                                   clot_srgb_color(245.0, 242.0, 240.0));
    }
    return color;
}

static NSColor *clot_text_secondary_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(107.0, 90.0, 96.0),
                                   clot_srgb_color(154.0, 143.0, 148.0));
    }
    return color;
}

static NSColor *clot_accent_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(184.0, 13.0, 40.0),
                                   clot_srgb_color(200.0, 16.0, 46.0));
    }
    return color;
}

static NSColor *clot_glow_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(232.0, 31.0, 51.0),
                                   clot_srgb_color(255.0, 46.0, 63.0));
    }
    return color;
}

static NSColor *clot_healthy_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(22.0, 122.0, 67.0),
                                   clot_srgb_color(76.0, 201.0, 122.0));
    }
    return color;
}

static NSColor *clot_amber_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(138.0, 82.0, 0.0),
                                   clot_srgb_color(245.0, 165.0, 36.0));
    }
    return color;
}

static NSColor *clot_amber_accent_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(224.0, 146.0, 18.0),
                                   clot_srgb_color(245.0, 165.0, 36.0));
    }
    return color;
}

static NSColor *clot_alert_text_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(154.0, 10.0, 33.0),
                                   clot_srgb_color(255.0, 107.0, 120.0));
    }
    return color;
}

static NSColor *clot_info_text_color(void) {
    static NSColor *color = nil;
    if (color == nil) {
        color = clot_dynamic_color(clot_srgb_color(31.0, 95.0, 168.0),
                                   clot_srgb_color(127.0, 179.0, 238.0));
    }
    return color;
}

static NSColor *clot_liquid_color(CGFloat t, BOOL dark) {
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    CGFloat deep[3] = {110.0, 8.0, 20.0};
    CGFloat crimson[3] = {dark ? 200.0 : 184.0, dark ? 16.0 : 13.0, dark ? 46.0 : 40.0};
    CGFloat glow[3] = {dark ? 255.0 : 232.0, dark ? 46.0 : 31.0, dark ? 63.0 : 51.0};
    CGFloat r = 0.0, g = 0.0, b = 0.0;
    if (t <= 0.58) {
        CGFloat u = t / 0.58;
        r = deep[0] + (crimson[0] - deep[0]) * u;
        g = deep[1] + (crimson[1] - deep[1]) * u;
        b = deep[2] + (crimson[2] - deep[2]) * u;
    } else {
        CGFloat u = (t - 0.58) / 0.42;
        r = crimson[0] + (glow[0] - crimson[0]) * u;
        g = crimson[1] + (glow[1] - crimson[1]) * u;
        b = crimson[2] + (glow[2] - crimson[2]) * u;
    }
    return clot_srgb_color(r, g, b);
}

static NSFont *clot_ui_font_named(NSString *name, CGFloat size, NSFontWeight weight,
                                  BOOL digits_fallback) {
    if (name != nil && name.length > 0) {
        NSFont *font = [NSFont fontWithName:name size:size];
        if (font != nil) return font;
    }
    if (digits_fallback) {
        return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
    }
    return [NSFont systemFontOfSize:size weight:weight];
}

static NSFont *clot_ui_font(CGFloat size, NSFontWeight weight, BOOL digits_fallback) {
    BOOL strong = weight >= NSFontWeightMedium;
    return clot_ui_font_named(strong ? @"OpenMono-SemiBold" : @"OpenMono-Regular",
                              size, weight, digits_fallback);
}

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
    int32_t adapter_rated_w;
    int32_t full_mah;
    int32_t design_mah;
    int32_t hardware_soc;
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

typedef struct {
    int32_t launch_at_login;
    int32_t login_status;
    int32_t menubar_style;
    int32_t notifications_enabled;
    int32_t notify_mask;
    int32_t notify_auth_status;
} ClotPrefsState;

typedef struct {
    int32_t sample_count;
    int32_t min_soc;
    int32_t max_soc;
    int32_t avg_soc;
    int32_t peak_temp_centi_c;
    int32_t avg_system_mw;
    int32_t pct_time_ge_80;
    int32_t adapter_mw;
    int32_t eta_minutes;
    int32_t eta_kind;
} ClotHistorySummary;

static BOOL g_is_pro = NO;
#if CLOT_PRO
static BOOL g_helper_is_legacy = NO;
#endif
static ClotProUIActionFn g_action_handler = NULL;
static ClotProUIScheduleFn g_schedule_handler = NULL;
static ClotProUIController *g_controller = nil;

static ClotTelemetryState g_tel;
static ClotEngineState g_eng;
static ClotSettingsState g_set;
static ClotScheduleState g_sched[8];
static ClotCapsState g_caps;
static ClotPrefsState g_prefs;
static ClotHistorySummary g_hist_summary;

static int32_t g_hist_series_count = 0;
static int32_t g_hist_series_soc[kHistorySeriesCapacity];
static int32_t g_hist_series_power_mw[kHistorySeriesCapacity];
static int32_t g_hist_series_temp_centi[kHistorySeriesCapacity];
static int32_t g_spark_series_kind = 0;

// Snapshot of the settings/limit used for the last engine telemetry push.
// When it still matches local state, g_eng.sailing_lower is authoritative.
static int32_t g_last_engine_limit = -1;
static int32_t g_engine_sailing_delta = -1;
static int32_t g_engine_allow_below = -1;
static BOOL g_engine_sailing_is_pro = NO;

static int32_t g_selected_tab = 0;
static int32_t g_selected_slot = 0;
static BOOL g_schedule_draft_dirty = NO;

static NSString *g_login_feedback_text = nil;
static BOOL g_login_feedback_error = NO;
static NSString *g_history_persistence_text = nil;
static BOOL g_history_persistence_error = NO;
static NSString *g_export_feedback_text = nil;
static BOOL g_export_feedback_error = NO;
static NSString *g_recovery_feedback = nil;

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
static NSTextField *g_adapter_value = nil;
static NSTextField *g_system_value = nil;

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
#if CLOT_PRO
static NSTextField *g_helper_banner = nil;
static NSButton *g_helper_banner_button = nil;
#endif
static ClotCardView *g_mode_card = nil;

static NSButton *g_footer_settings_button = nil;
static NSButton *g_footer_schedules_button = nil;
static NSButton *g_refresh_button = nil;
static NSButton *g_quit_button = nil;

static ClotBatteryRingView *g_battery_ring_view = nil;
static ClotSparklineView *g_mini_sparkline_view = nil;
static NSSegmentedControl *g_spark_segment = nil;

static NSWindow *g_settings_window = nil;
static NSSegmentedControl *g_tab_control = nil;
static NSView *g_tab_views[6] = { nil, nil, nil, nil, nil, nil };

static NSTextField *g_settings_limit_readout = nil;
static NSTextField *g_settings_limit_hint = nil;
static NSSlider *g_settings_limit_slider = nil;

static NSView *g_allow_below_row = nil;
static NSSwitch *g_allow_below_switch = nil;
static NSView *g_launch_login_row = nil;
static NSSwitch *g_launch_login_switch = nil;
static NSTextField *g_launch_login_status_label = nil;
static NSTextField *g_login_feedback_label = nil;
static NSView *g_menubar_row = nil;
static NSPopUpButton *g_menubar_popup = nil;
static NSView *g_keep_awake_row = nil;
static NSSwitch *g_keep_awake_switch = nil;
static NSView *g_stop_sleep_row = nil;
static NSSwitch *g_stop_sleep_switch = nil;
static NSSwitch *g_notify_switch = nil;
static NSTextField *g_notify_status_label = nil;
static NSButton *g_notify_checkboxes[7] = { nil, nil, nil, nil, nil, nil, nil };
static NSPopUpButton *g_low_battery_popup = nil;
static NSPopUpButton *g_high_temp_popup = nil;
static NSPopUpButton *g_appearance_popup = nil;
static int32_t g_appearance = 0;
static int32_t g_low_battery_threshold = 20;
static int32_t g_high_temp_alert_c = 38;
static int32_t g_appearance_redraw_views = 0;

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
#if CLOT_PRO
static NSView *g_cal_pro_view = nil;
static ClotCardView *g_cal_step_boxes[4] = { nil, nil, nil, nil };
static NSTextField *g_cal_step_labels[4] = { nil, nil, nil, nil };
static NSTextField *g_cal_status_label = nil;
static NSPopUpButton *g_cal_reserve_popup = nil;
static NSPopUpButton *g_cal_hold_popup = nil;
static NSButton *g_cal_toggle_button = nil;
#endif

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

static NSSegmentedControl *g_history_segment = nil;
static ClotSparklineView *g_history_chart_view = nil;
static NSTextField *g_hist_samples_label = nil;
static NSTextField *g_hist_soc_label = nil;
static NSTextField *g_hist_temp_label = nil;
static NSTextField *g_hist_system_label = nil;
static NSTextField *g_hist_ge80_label = nil;
static NSTextField *g_hist_eta_label = nil;
static NSButton *g_export_button = nil;
static NSButton *g_clear_button = nil;
static NSTextField *g_export_feedback_label = nil;

static NSView *g_hardware_basic_view = nil;
static NSTextField *g_basic_edition_summary = nil;
#if CLOT_PRO
static NSView *g_hardware_pro_view = nil;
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
#endif

// ---------------------------------------------------------------------------
// Custom views.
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
    NSColor *fill = self.fillOverride ?: clot_panel_color();
    [fill setFill];
    [path fill];
    NSColor *border = self.borderOverride ?: clot_border_color();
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

@interface ClotCanvasView : ClotFlippedView
@end

@implementation ClotCanvasView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event != nil && event.type == NSEventTypeKeyDown &&
        (event.keyCode == 53 || [event.charactersIgnoringModifiers isEqualToString:@"\e"])) {
        clot_pro_ui_close_popover();
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    clot_pro_ui_close_popover();
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.bounds.size.width <= 0.0 || self.bounds.size.height <= 0.0) return;
    [clot_canvas_color() setFill];
    [[NSBezierPath bezierPathWithRect:self.bounds] fill];
}
@end

@interface ClotHairlineView : NSView
@end

@implementation ClotHairlineView
- (BOOL)isFlipped {
    return YES;
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.bounds.size.width <= 0.0 || self.bounds.size.height <= 0.0) return;
    [[clot_hairline_color() colorWithAlphaComponent:0.9] setFill];
    [[NSBezierPath bezierPathWithRect:self.bounds] fill];
}
@end

static void clot_append_drop_path(NSBezierPath *path, NSRect b) {
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    NSPoint top = NSMakePoint(NSMidX(b), NSMinY(b));
    NSPoint bottom = NSMakePoint(NSMidX(b), NSMaxY(b));
    [path moveToPoint:top];
    [path curveToPoint:NSMakePoint(NSMinX(b) + w * 0.06, NSMinY(b) + h * 0.62)
          controlPoint1:NSMakePoint(NSMinX(b) + w * 0.28, NSMinY(b) + h * 0.20)
          controlPoint2:NSMakePoint(NSMinX(b), NSMinY(b) + h * 0.40)];
    [path curveToPoint:bottom
          controlPoint1:NSMakePoint(NSMinX(b) + w * 0.08, NSMaxY(b))
          controlPoint2:NSMakePoint(NSMinX(b) + w * 0.36, NSMaxY(b))];
    [path curveToPoint:NSMakePoint(NSMaxX(b) - w * 0.06, NSMinY(b) + h * 0.62)
          controlPoint1:NSMakePoint(NSMaxX(b) - w * 0.36, NSMaxY(b))
          controlPoint2:NSMakePoint(NSMaxX(b) - w * 0.08, NSMaxY(b))];
    [path curveToPoint:top
          controlPoint1:NSMakePoint(NSMaxX(b), NSMinY(b) + h * 0.40)
          controlPoint2:NSMakePoint(NSMaxX(b) - w * 0.28, NSMinY(b) + h * 0.20)];
    [path closePath];
}

@interface ClotDropMarkView : NSView
@end

@implementation ClotDropMarkView
- (BOOL)isFlipped {
    return YES;
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect b = NSInsetRect(self.bounds, 1.0, 1.0);
    if (b.size.width < 4.0 || b.size.height < 4.0) return;
    NSBezierPath *drop = [NSBezierPath bezierPath];
    clot_append_drop_path(drop, b);
    [[clot_accent_color() colorWithAlphaComponent:0.98] setFill];
    [drop fill];
    NSRect glintRect = NSMakeRect(NSMinX(b) + b.size.width * 0.26,
                                  NSMinY(b) + b.size.height * 0.38,
                                  b.size.width * 0.24,
                                  b.size.height * 0.16);
    NSBezierPath *glint = [NSBezierPath bezierPathWithOvalInRect:glintRect];
    [[[NSColor whiteColor] colorWithAlphaComponent:0.58] setFill];
    [glint fill];
}
@end

@interface ClotBatteryRingView : NSView
@property (assign, nonatomic) int32_t soc;
@property (assign, nonatomic) int32_t mode;
@property (assign, nonatomic) int32_t limit;
@property (assign, nonatomic) int32_t sailingEnabled;
@property (assign, nonatomic) int32_t sailingLower;
@property (assign, nonatomic) int32_t mismatch;
@property (assign, nonatomic) int32_t stale;
@property (assign, nonatomic) BOOL holding;
@property (copy, nonatomic) NSString *subtitle;
@property (copy, nonatomic) NSString *etaText;
@end

static NSColor *ring_color_for_state(int32_t mode, int32_t mismatch) {
    if (mismatch != 0) return [NSColor systemRedColor];
    switch (mode) {
        case CLOT_UI_MODE_CHARGING:
        case CLOT_UI_MODE_PAUSED:
        case CLOT_UI_MODE_TOPUP:
            return [NSColor systemGreenColor];
        case CLOT_UI_MODE_SAILING:
        case CLOT_UI_MODE_DISCHARGING:
            return [NSColor systemBlueColor];
        case CLOT_UI_MODE_HEAT_PROTECT:
            return [NSColor systemOrangeColor];
        case CLOT_UI_MODE_CALIBRATION:
        case CLOT_UI_MODE_DEFERRED_APPLE_CAL:
            return [NSColor systemPurpleColor];
        case CLOT_UI_MODE_SUSPENDED:
            return [NSColor systemRedColor];
        case CLOT_UI_MODE_OBSERVING:
        case CLOT_UI_MODE_IDLE:
        default:
            return [NSColor systemGrayColor];
    }
}

static void draw_centered_text(NSString *text, NSFont *font, NSColor *color,
                               NSRect bounds, CGFloat centerY) {
    if (text == nil || text.length == 0) return;
    NSDictionary<NSAttributedStringKey, id> *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
    };
    NSSize size = [text sizeWithAttributes:attrs];
    NSPoint point = NSMakePoint(round(bounds.size.width / 2.0 - size.width / 2.0),
                                round(centerY - size.height / 2.0));
    [text drawAtPoint:point withAttributes:attrs];
}

static void draw_text_centered_at(NSString *text, NSFont *font, NSColor *color,
                                  CGFloat centerX, CGFloat centerY) {
    if (text == nil || text.length == 0) return;
    NSDictionary<NSAttributedStringKey, id> *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
    };
    NSSize size = [text sizeWithAttributes:attrs];
    NSPoint point = NSMakePoint(round(centerX - size.width / 2.0),
                                round(centerY - size.height / 2.0));
    [text drawAtPoint:point withAttributes:attrs];
}

// Hero gauge geometry inside the fixed 332x132 ring card. The ring sits on
// the left with >=6 pt clearance for ticks at every panel edge; the right
// region holds the status and ETA lines.
static const CGFloat kClotRingCenterX = 77.0;
static const CGFloat kClotRingRadius = 46.0;
static const CGFloat kClotRingLineWidth = 8.5;
static const CGFloat kClotRingTickMajorInner = 3.5;
static const CGFloat kClotRingTickMajorOuter = 8.0;
static const CGFloat kClotRingTickMinorInner = 4.5;
static const CGFloat kClotRingTickMinorOuter = 6.5;
static const CGFloat kClotRingTextX = 156.0;
static const CGFloat kClotRingTextWidth = 164.0;
static const CGFloat kClotRingIndicatorX = 146.0;

static NSPoint clot_ring_center(NSRect bounds) {
    return NSMakePoint(kClotRingCenterX, bounds.size.height / 2.0);
}

static CGFloat clot_ring_outer_extent(void) {
    return kClotRingRadius + kClotRingLineWidth / 2.0 + kClotRingTickMajorOuter;
}

static NSRect clot_ring_text_rect(NSRect bounds) {
    return NSMakeRect(kClotRingTextX, 0.0, kClotRingTextWidth, bounds.size.height);
}

static NSFont *clot_ring_soc_font(void) {
    return clot_ui_font(29.0, NSFontWeightSemibold, YES);
}

static NSFont *clot_ring_status_font(void) {
    return clot_ui_font(15.0, NSFontWeightSemibold, NO);
}

static NSFont *clot_ring_eta_font(void) {
    return clot_ui_font(11.5, NSFontWeightRegular, YES);
}

static NSFont *clot_ring_fit_font(NSString *text, CGFloat size, CGFloat minimum,
                                  NSFontWeight weight, BOOL digits) {
    if (text == nil || text.length == 0) return clot_ui_font(size, weight, digits);
    CGFloat current = size;
    while (current > minimum) {
        NSFont *font = clot_ui_font(current, weight, digits);
        CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName: font}].width;
        if (width <= kClotRingTextWidth) return font;
        current -= 0.5;
    }
    return clot_ui_font(minimum, weight, digits);
}

@implementation ClotBatteryRingView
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
    if (bounds.size.width < 40.0 || bounds.size.height < 40.0) return;
    NSPoint center = clot_ring_center(bounds);
    const CGFloat radius = kClotRingRadius;
    const CGFloat lineWidth = kClotRingLineWidth;
    BOOL dark = clot_is_dark_appearance(self.effectiveAppearance);

    // Fine calibration ticks around the precision arc.
    for (int i = 0; i <= 20; i++) {
        CGFloat frac = (CGFloat)i / 20.0;
        CGFloat angle = 135.0 + 270.0 * frac;
        CGFloat rad = angle * (CGFloat)M_PI / 180.0;
        BOOL major = (i % 5 == 0);
        CGFloat inner = radius + lineWidth / 2.0 +
            (major ? kClotRingTickMajorInner : kClotRingTickMinorInner);
        CGFloat outerTick = major ? clot_ring_outer_extent()
            : radius + lineWidth / 2.0 + kClotRingTickMinorOuter;
        NSBezierPath *tick = [NSBezierPath bezierPath];
        [tick moveToPoint:NSMakePoint(center.x + cos(rad) * inner, center.y + sin(rad) * inner)];
        [tick lineToPoint:NSMakePoint(center.x + cos(rad) * outerTick, center.y + sin(rad) * outerTick)];
        tick.lineWidth = major ? 1.2 : 0.8;
        tick.lineCapStyle = NSLineCapStyleRound;
        [[clot_text_secondary_color() colorWithAlphaComponent:major ? 0.62 : 0.40] setStroke];
        [tick stroke];
    }

    NSBezierPath *track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:center radius:radius
                                  startAngle:135.0 endAngle:405.0 clockwise:NO];
    track.lineWidth = lineWidth;
    track.lineCapStyle = NSLineCapStyleRound;
    [[clot_track_color() colorWithAlphaComponent:0.95] setStroke];
    [track stroke];

    int32_t limit = clamp_int(self.limit, 0, 100);
    int32_t lower = clamp_int(self.sailingLower, 0, 100);
    if (self.sailingEnabled != 0 && lower < limit) {
        CGFloat start = 135.0 + 270.0 * (CGFloat)lower / 100.0;
        CGFloat end = 135.0 + 270.0 * (CGFloat)limit / 100.0;
        NSBezierPath *band = [NSBezierPath bezierPath];
        [band appendBezierPathWithArcWithCenter:center radius:radius
                                     startAngle:start endAngle:end clockwise:NO];
        band.lineWidth = lineWidth + 4.0;
        band.lineCapStyle = NSLineCapStyleRound;
        [[[NSColor systemBlueColor] colorWithAlphaComponent:0.20] setStroke];
        [band stroke];
    }

    if (self.soc >= 0) {
        int32_t soc = clamp_int(self.soc, 0, 100);
        if (soc > 0) {
            CGFloat endAngle = 135.0 + 270.0 * (CGFloat)soc / 100.0;
            CGFloat fillAlpha = self.stale != 0 ? 0.58 : 1.0;
            NSInteger segments = MAX(2, (NSInteger)ceil(48.0 * (CGFloat)soc / 100.0));
            for (NSInteger i = 0; i < segments; i++) {
                CGFloat t0 = (CGFloat)i / (CGFloat)segments;
                CGFloat t1 = (CGFloat)(i + 1) / (CGFloat)segments;
                CGFloat a0 = 135.0 + (endAngle - 135.0) * t0;
                CGFloat a1 = 135.0 + (endAngle - 135.0) * t1 + 0.35;
                if (a1 > endAngle) a1 = endAngle;
                NSBezierPath *seg = [NSBezierPath bezierPath];
                [seg appendBezierPathWithArcWithCenter:center radius:radius
                                            startAngle:a0 endAngle:a1 clockwise:NO];
                seg.lineWidth = lineWidth;
                seg.lineCapStyle = NSLineCapStyleButt;
                [[clot_liquid_color((t0 + t1) / 2.0, dark) colorWithAlphaComponent:fillAlpha] setStroke];
                [seg stroke];
            }
            CGFloat startRad = 135.0 * (CGFloat)M_PI / 180.0;
            NSRect startRect = NSMakeRect(center.x + cos(startRad) * radius - lineWidth / 2.0,
                                          center.y + sin(startRad) * radius - lineWidth / 2.0,
                                          lineWidth, lineWidth);
            [[clot_liquid_color(0.0, dark) colorWithAlphaComponent:fillAlpha] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:startRect] fill];
            CGFloat endRad = endAngle * (CGFloat)M_PI / 180.0;
            NSRect endRect = NSMakeRect(center.x + cos(endRad) * radius - lineWidth / 2.0,
                                        center.y + sin(endRad) * radius - lineWidth / 2.0,
                                        lineWidth, lineWidth);
            [[clot_liquid_color(1.0, dark) colorWithAlphaComponent:fillAlpha] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:endRect] fill];

            NSBezierPath *sheen = [NSBezierPath bezierPath];
            [sheen appendBezierPathWithArcWithCenter:center radius:radius - 2.1
                                          startAngle:135.0 endAngle:endAngle clockwise:NO];
            sheen.lineWidth = 1.5;
            sheen.lineCapStyle = NSLineCapStyleRound;
            [[[NSColor whiteColor] colorWithAlphaComponent:0.16 * fillAlpha] setStroke];
            [sheen stroke];

            NSPoint tip = NSMakePoint(center.x + cos(endRad) * radius,
                                      center.y + sin(endRad) * radius);
            NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(tip.x - 4.6, tip.y - 4.6, 9.2, 9.2)];
            [[clot_glow_color() colorWithAlphaComponent:0.34 * fillAlpha] setFill];
            [halo fill];
            NSBezierPath *glint = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(tip.x - 2.3, tip.y - 2.3, 4.6, 4.6)];
            [[[NSColor whiteColor] colorWithAlphaComponent:0.94 * fillAlpha] setFill];
            [glint fill];
        }
    }

    // Limit marker stays above progress and glint in every state.
    if (limit > 0) {
        CGFloat angle = 135.0 + 270.0 * (CGFloat)limit / 100.0;
        CGFloat radians = angle * (CGFloat)M_PI / 180.0;
        CGFloat inner = radius - lineWidth / 2.0 - 3.0;
        CGFloat outerMark = radius + lineWidth / 2.0 + 5.0;
        NSBezierPath *marker = [NSBezierPath bezierPath];
        [marker moveToPoint:NSMakePoint(center.x + cos(radians) * inner,
                                        center.y + sin(radians) * inner)];
        [marker lineToPoint:NSMakePoint(center.x + cos(radians) * outerMark,
                                        center.y + sin(radians) * outerMark)];
        marker.lineWidth = 2.2;
        marker.lineCapStyle = NSLineCapStyleRound;
        [[clot_text_primary_color() colorWithAlphaComponent:0.90] setStroke];
        [marker stroke];
    }

    NSString *socText = self.soc < 0 ? @"—" : [NSString stringWithFormat:@"%d%%", self.soc];
    NSFont *socFont = clot_ring_soc_font();
    draw_text_centered_at(socText, socFont, clot_text_primary_color(), center.x, center.y);

    NSRect textRect = clot_ring_text_rect(bounds);
    NSString *subtitle = self.subtitle ?: @"";
    NSString *eta = self.etaText ?: @"";
    if ([eta isEqualToString:subtitle]) eta = @"";
    BOOL holding = self.holding;
    NSColor *stateColor = ring_color_for_state(self.mode, self.mismatch);
    if (self.mismatch != 0 || self.mode == CLOT_UI_MODE_SUSPENDED) {
        stateColor = clot_alert_text_color();
    } else if (self.stale != 0 || self.mode == CLOT_UI_MODE_HEAT_PROTECT) {
        stateColor = clot_amber_color();
    }
    if (holding) stateColor = clot_glow_color();
    NSColor *subtitleColor = clot_text_primary_color();
    if (self.mismatch != 0 || self.mode == CLOT_UI_MODE_SUSPENDED) {
        subtitleColor = clot_alert_text_color();
    } else if (self.mode == CLOT_UI_MODE_HEAT_PROTECT || self.stale != 0) {
        subtitleColor = clot_amber_color();
    }

    NSFont *statusFont = clot_ring_fit_font(subtitle, clot_ring_status_font().pointSize,
                                            11.0, NSFontWeightSemibold, NO);
    NSFont *etaFont = clot_ring_fit_font(eta, clot_ring_eta_font().pointSize,
                                         9.5, NSFontWeightRegular, YES);
    NSDictionary<NSAttributedStringKey, id> *statusAttrs = @{
        NSFontAttributeName: statusFont,
        NSForegroundColorAttributeName: subtitleColor,
    };
    NSDictionary<NSAttributedStringKey, id> *etaAttrs = @{
        NSFontAttributeName: etaFont,
        NSForegroundColorAttributeName: (self.stale != 0 ? clot_amber_color() : clot_text_secondary_color()),
    };
    NSSize statusSize = subtitle.length > 0 ? [subtitle sizeWithAttributes:statusAttrs] : NSMakeSize(0.0, 0.0);
    NSSize etaSize = eta.length > 0 ? [eta sizeWithAttributes:etaAttrs] : NSMakeSize(0.0, 0.0);
    const CGFloat lineGap = 7.0;
    CGFloat groupHeight = 0.0;
    if (statusSize.height > 0.0) groupHeight += statusSize.height;
    if (etaSize.height > 0.0) {
        if (groupHeight > 0.0) groupHeight += lineGap;
        groupHeight += etaSize.height;
    }
    CGFloat cursorY = round(center.y - groupHeight / 2.0);
    if (subtitle.length > 0) {
        CGFloat indicatorY = cursorY + statusSize.height / 2.0;
        if (holding) {
            NSBezierPath *drop = [NSBezierPath bezierPath];
            clot_append_drop_path(drop, NSMakeRect(kClotRingIndicatorX - 3.5,
                                                   indicatorY - 5.0, 7.0, 10.0));
            [stateColor setFill];
            [drop fill];
        } else {
            NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(kClotRingIndicatorX - 2.8, indicatorY - 2.8, 5.6, 5.6)];
            [stateColor setFill];
            [dot fill];
        }
        [subtitle drawAtPoint:NSMakePoint(textRect.origin.x, round(cursorY)) withAttributes:statusAttrs];
        cursorY += statusSize.height + lineGap;
    }
    if (eta.length > 0) {
        [eta drawAtPoint:NSMakePoint(textRect.origin.x, round(cursorY)) withAttributes:etaAttrs];
    }
}
@end

@interface ClotSparklineView : NSView
@property (assign, nonatomic) int32_t seriesKind;
@property (copy, nonatomic) NSArray<NSNumber *> *socPoints;
@property (copy, nonatomic) NSArray<NSNumber *> *powerMwPoints;
@property (copy, nonatomic) NSArray<NSNumber *> *tempCentiPoints;
@end

static double sparkline_value_for_kind(int32_t kind, NSNumber *number) {
    if (number == nil) return 0.0;
    double raw = number.doubleValue;
    if (kind == 1) return raw / 1000.0;
    if (kind == 2) return raw / 100.0;
    return raw;
}

static BOOL sparkline_point_is_valid(int32_t kind, NSNumber *number) {
    if (number == nil) return NO;
    long long raw = number.longLongValue;
    if (raw == (long long)CLOT_UI_METRIC_UNKNOWN) return NO;
    if (kind == 0 && raw < 0) return NO;
    return YES;
}

static NSColor *sparkline_color_for_kind(int32_t kind) {
    if (kind == 1) return clot_info_text_color();
    if (kind == 2) return clot_amber_accent_color();
    return clot_accent_color();
}

static void sparkline_compute_axis_bounds(int32_t seriesKind, NSArray<NSNumber *> *points,
                                          double *outMin, double *outMax) {
    NSUInteger count = points.count;
    if (count > (NSUInteger)kHistorySeriesCapacity) {
        count = (NSUInteger)kHistorySeriesCapacity;
    }
    double minValue = 0.0;
    double maxValue = 0.0;
    BOOL first = YES;
    for (NSUInteger i = 0; i < count; i++) {
        if (!sparkline_point_is_valid(seriesKind, points[i])) continue;
        double value = sparkline_value_for_kind(seriesKind, points[i]);
        if (first) {
            minValue = value;
            maxValue = value;
            first = NO;
        } else {
            if (value < minValue) minValue = value;
            if (value > maxValue) maxValue = value;
        }
    }
    if (!first) {
        if (maxValue - minValue < 0.0001) {
            maxValue += 1.0;
            minValue -= 1.0;
        } else {
            double pad = (maxValue - minValue) * 0.08;
            maxValue += pad;
            minValue -= pad;
        }
        if (seriesKind == 0) {
            if (minValue < 0.0) minValue = 0.0;
            if (maxValue > 100.0) maxValue = 100.0;
            if (maxValue - minValue < 1.0) {
                if (maxValue >= 99.0) {
                    minValue = 99.0;
                    maxValue = 100.0;
                } else {
                    maxValue = MIN(100.0, minValue + 1.0);
                }
            }
        }
    }
    if (outMin != NULL) *outMin = minValue;
    if (outMax != NULL) *outMax = maxValue;
}

static void sparkline_append_run(NSBezierPath *path, const NSPoint *pts,
                                 NSUInteger start, NSUInteger end) {
    [path moveToPoint:pts[start]];
    if (end <= start) return;
    if (end == start + 1) {
        [path lineToPoint:pts[end]];
        return;
    }
    for (NSUInteger i = start + 1; i < end; i++) {
        NSPoint current = pts[i];
        NSPoint next = pts[i + 1];
        NSPoint mid = NSMakePoint((current.x + next.x) / 2.0, (current.y + next.y) / 2.0);
        [path curveToPoint:mid controlPoint1:current controlPoint2:current];
    }
    [path lineToPoint:pts[end]];
}

@implementation ClotSparklineView
- (BOOL)isFlipped {
    return YES;
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (NSArray<NSNumber *> *)activePoints {
    switch (self.seriesKind) {
        case 1: return self.powerMwPoints;
        case 2: return self.tempCentiPoints;
        default: return self.socPoints;
    }
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    if (bounds.size.width < 40.0 || bounds.size.height < 20.0) return;
    NSArray<NSNumber *> *points = [self activePoints];
    NSUInteger count = points.count;
    if (count > (NSUInteger)kHistorySeriesCapacity) {
        count = (NSUInteger)kHistorySeriesCapacity;
    }
    NSUInteger validCount = 0;
    for (NSUInteger i = 0; i < count; i++) {
        if (sparkline_point_is_valid(self.seriesKind, points[i])) validCount++;
    }
    if (validCount < 2) {
        draw_centered_text(@"Collecting samples…",
                           clot_ui_font(10.5, NSFontWeightRegular, NO),
                           clot_text_secondary_color(), bounds, bounds.size.height / 2.0);
        return;
    }
    double minValue = 0.0;
    double maxValue = 0.0;
    sparkline_compute_axis_bounds(self.seriesKind, points, &minValue, &maxValue);

    NSRect plot = NSMakeRect(40.0, 6.0, MAX(10.0, bounds.size.width - 48.0),
                             MAX(10.0, bounds.size.height - 26.0));
    NSColor *color = sparkline_color_for_kind(self.seriesKind);

    for (int i = 0; i < 3; i++) {
        CGFloat frac = (CGFloat)i / 2.0;
        CGFloat y = plot.origin.y + plot.size.height * frac;
        NSBezierPath *grid = [NSBezierPath bezierPath];
        [grid moveToPoint:NSMakePoint(plot.origin.x, y)];
        [grid lineToPoint:NSMakePoint(plot.origin.x + plot.size.width, y)];
        grid.lineWidth = 1.0;
        [[clot_border_color() colorWithAlphaComponent:0.55] setStroke];
        [grid stroke];
    }

    NSPoint *pts = (NSPoint *)calloc((size_t)count, sizeof(NSPoint));
    if (pts == NULL) return;
    for (NSUInteger i = 0; i < count; i++) {
        if (!sparkline_point_is_valid(self.seriesKind, points[i])) {
            pts[i] = NSMakePoint(0.0, 0.0);
            continue;
        }
        double value = sparkline_value_for_kind(self.seriesKind, points[i]);
        CGFloat x = plot.origin.x + plot.size.width * (CGFloat)i / (CGFloat)(count - 1);
        CGFloat y = plot.origin.y + plot.size.height *
            (1.0 - (CGFloat)((value - minValue) / (maxValue - minValue)));
        pts[i] = NSMakePoint(x, y);
    }

    CGFloat baseline = plot.origin.y + plot.size.height;
    NSBezierPath *line = [NSBezierPath bezierPath];
    NSBezierPath *fill = [NSBezierPath bezierPath];
    NSUInteger runStart = NSNotFound;
    NSUInteger lastValid = NSNotFound;
    for (NSUInteger i = 0; i <= count; i++) {
        BOOL valid = i < count && sparkline_point_is_valid(self.seriesKind, points[i]);
        if (valid) {
            if (runStart == NSNotFound) runStart = i;
            lastValid = i;
            continue;
        }
        if (runStart != NSNotFound) {
            NSUInteger runEnd = i - 1;
            sparkline_append_run(line, pts, runStart, runEnd);
            if (runEnd > runStart) {
                sparkline_append_run(fill, pts, runStart, runEnd);
                [fill lineToPoint:NSMakePoint(pts[runEnd].x, baseline)];
                [fill lineToPoint:NSMakePoint(pts[runStart].x, baseline)];
                [fill closePath];
            }
            runStart = NSNotFound;
        }
    }

    if (!fill.isEmpty) {
        [NSGraphicsContext saveGraphicsState];
        [fill addClip];
        NSGradient *gradient = [[NSGradient alloc]
            initWithStartingColor:[color colorWithAlphaComponent:0.26]
                     endingColor:[color colorWithAlphaComponent:0.0]];
        [gradient drawInRect:plot angle:90.0];
        [NSGraphicsContext restoreGraphicsState];
    }

    line.lineWidth = 2.0;
    line.lineJoinStyle = NSLineJoinStyleRound;
    line.lineCapStyle = NSLineCapStyleRound;
    [color setStroke];
    [line stroke];

    if (lastValid != NSNotFound) {
        NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(pts[lastValid].x - 4.2, pts[lastValid].y - 4.2, 8.4, 8.4)];
        [[color colorWithAlphaComponent:0.22] setFill];
        [halo fill];
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(pts[lastValid].x - 2.5, pts[lastValid].y - 2.5, 5.0, 5.0)];
        [color setFill];
        [dot fill];
    }

    NSString *maxText = nil;
    NSString *minText = nil;
    if (self.seriesKind == 1) {
        maxText = [NSString stringWithFormat:@"%.1fW", maxValue];
        minText = [NSString stringWithFormat:@"%.1fW", minValue];
    } else if (self.seriesKind == 2) {
        maxText = [NSString stringWithFormat:@"%.1f°C", maxValue];
        minText = [NSString stringWithFormat:@"%.1f°C", minValue];
    } else {
        maxText = [NSString stringWithFormat:@"%.0f%%", maxValue];
        minText = [NSString stringWithFormat:@"%.0f%%", minValue];
    }
    NSDictionary<NSAttributedStringKey, id> *labelAttrs = @{
        NSFontAttributeName: clot_ui_font(9.0, NSFontWeightRegular, YES),
        NSForegroundColorAttributeName: clot_text_secondary_color(),
    };
    [maxText drawAtPoint:NSMakePoint(2.0, 2.0) withAttributes:labelAttrs];
    [minText drawAtPoint:NSMakePoint(2.0, bounds.size.height - 14.0) withAttributes:labelAttrs];
    free(pts);
}
@end

// ---------------------------------------------------------------------------
// Small helpers.
// ---------------------------------------------------------------------------

static int32_t clamp_int(int32_t value, int32_t lo, int32_t hi) {
    if (value < lo) return lo;
    if (value > hi) return hi;
    return value;
}

static BOOL calibration_is_active(void) {
    return g_is_pro &&
        (g_eng.mode == CLOT_UI_MODE_CALIBRATION ||
         (g_eng.cal_step >= 1 && g_eng.cal_step <= 4));
}

static NSString *format_mah_grouped(int32_t value) {
    if (value < 0) return @"—";
    char digits[16];
    int written = snprintf(digits, sizeof(digits), "%d", value);
    if (written <= 0 || (size_t)written >= sizeof(digits)) return @"—";
    char grouped[24];
    size_t length = (size_t)written;
    size_t out_length = 0;
    for (size_t index = 0; index < length; index++) {
        if (index > 0 && ((length - index) % 3u) == 0u) {
            if (out_length + 1u >= sizeof(grouped)) return @"—";
            grouped[out_length++] = ',';
        }
        if (out_length + 1u >= sizeof(grouped)) return @"—";
        grouped[out_length++] = digits[index];
    }
    grouped[out_length] = '\0';
    return [NSString stringWithUTF8String:grouped];
}

static NSImage *clot_symbol_image(NSString *name) {
    if (name == nil || name.length == 0) return nil;
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (image != nil) {
        image.size = NSMakeSize(13.0, 13.0);
        image.template = YES;
    }
    return image;
}

static void clear_button_symbol(NSButton *button) {
    if (button == nil) return;
    button.image = nil;
    button.imagePosition = NSNoImage;
}

static void apply_button_symbol(NSButton *button, NSString *symbolName) {
    if (button == nil) return;
    NSImage *image = clot_symbol_image(symbolName);
    if (image == nil) {
        clear_button_symbol(button);
        return;
    }
    button.image = image;
    button.imagePosition = NSImageLeading;
    button.imageHugsTitle = YES;
}

static void apply_button_title_font(NSButton *button, NSString *title, CGFloat size, BOOL semibold) {
    if (button == nil) return;
    button.title = title ?: @"";
    button.font = clot_ui_font(size, semibold ? NSFontWeightSemibold : NSFontWeightRegular, NO);
}

static void apply_button_title_color(NSButton *button, NSString *title, CGFloat size,
                                      BOOL semibold, NSColor *color) {
    if (button == nil) return;
    button.title = title ?: @"";
    NSFont *font = clot_ui_font(size, semibold ? NSFontWeightSemibold : NSFontWeightRegular, NO);
    button.font = font;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByClipping;
    button.attributedTitle = [[NSAttributedString alloc] initWithString:button.title attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color ?: clot_text_primary_color(),
        NSParagraphStyleAttributeName: style,
    }];
}

static void apply_primary_button_title(NSButton *button, NSString *title, CGFloat size) {
    apply_button_title_color(button, title, size, YES, [NSColor whiteColor]);
}

static void style_secondary_button(NSButton *button) {
    if (button == nil) return;
    button.bezelColor = clot_track_color();
}

static void style_slider(NSSlider *slider) {
    if (slider == nil) return;
    slider.trackFillColor = clot_accent_color();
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
    label.font = clot_ui_font(size, weight, NO);
    label.textColor = color ?: clot_text_primary_color();
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    label.selectable = NO;
    label.editable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.translatesAutoresizingMaskIntoConstraints = YES;
    return label;
}

static NSTextField *make_mono_label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = make_label(text, size, weight, color);
    label.font = clot_ui_font(size, weight, YES);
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

static NSButton *make_button(NSString *title, SEL action, NSControlSize size) {
    NSButton *button = [NSButton buttonWithTitle:title target:g_controller action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.controlSize = size;
    button.font = clot_ui_font(size == NSControlSizeSmall ? 11.0 : 12.0,
                               NSFontWeightMedium, NO);
    button.translatesAutoresizingMaskIntoConstraints = YES;
    style_secondary_button(button);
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

static NSButton *make_checkbox(NSString *title, int32_t on, SEL action) {
    NSButton *button = [NSButton checkboxWithTitle:title target:g_controller action:action];
    button.controlSize = NSControlSizeSmall;
    button.font = clot_ui_font(11.0, NSFontWeightRegular, NO);
    button.state = on != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    return button;
}

static NSPopUpButton *make_popup(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags, SEL action) {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 120, 26) pullsDown:NO];
    popup.controlSize = NSControlSizeSmall;
    popup.font = clot_ui_font(11.0, NSFontWeightRegular, NO);
    popup.target = g_controller;
    popup.action = action;
    popup.autoenablesItems = NO;
    popup.translatesAutoresizingMaskIntoConstraints = YES;
    for (NSUInteger i = 0; i < titles.count; i++) {
        [popup addItemWithTitle:titles[i]];
        NSMenuItem *item = popup.lastItem;
        item.tag = i < tags.count ? tags[i].integerValue : 0;
    }
    if (popup.menu != nil) {
        popup.menu.font = popup.font;
    }
    return popup;
}

// ---------------------------------------------------------------------------
// Controller declarations.
// ---------------------------------------------------------------------------

@interface ClotProUIController : NSObject <NSPopoverDelegate>
- (void)handleLimitSlider:(id)sender;
- (void)handlePreset:(id)sender;
- (void)handleTopUp:(id)sender;
- (void)handlePause:(id)sender;
- (void)handleDischarge:(id)sender;
- (void)handleControlAction:(id)sender;
- (void)handleSettingsButton:(id)sender;
#if CLOT_PRO
- (void)handleHelperPrimary:(id)sender;
- (void)handleOpenLoginItems:(id)sender;
#endif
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
#if CLOT_PRO
- (void)handleCalReserve:(id)sender;
- (void)handleCalHold:(id)sender;
- (void)handleCalToggle:(id)sender;
- (void)handleLedControl:(id)sender;
#endif
- (void)handleTabChange:(id)sender;
- (void)handleSlotChange:(id)sender;
- (void)handleScheduleActionChange:(id)sender;
- (void)handleScheduleSave:(id)sender;
- (void)handleLaunchAtLogin:(id)sender;
- (void)handleMenubarStyle:(id)sender;
- (void)handleAppearance:(id)sender;
- (void)handleNotificationsToggle:(id)sender;
- (void)handleNotifyCheckbox:(id)sender;
- (void)handleLowBatteryThreshold:(id)sender;
- (void)handleHighTempAlert:(id)sender;
- (void)popoverWillShow:(NSNotification *)notification;
- (void)popoverDidClose:(NSNotification *)notification;
- (void)cancelOperation:(id)sender;
- (void)handleExportHistoryCSV:(id)sender;
- (void)handleClearHistory:(id)sender;
- (void)handleSparkSeriesChange:(id)sender;
- (void)handleHistorySeriesChange:(id)sender;
@end

// ---------------------------------------------------------------------------
// Label helpers.
// ---------------------------------------------------------------------------

#if CLOT_PRO
static NSString *helper_status_label_text(int32_t status) {
    switch (status) {
        case CLOT_UI_HELPER_NOT_INSTALLED: return @"Helper not installed";
        case CLOT_UI_HELPER_ENABLED: return @"Helper enabled";
        case CLOT_UI_HELPER_REQUIRES_APPROVAL: return @"Approval required";
        case CLOT_UI_HELPER_DISCONNECTED: return @"Helper disconnected";
        case CLOT_UI_HELPER_UNSUPPORTED: return @"Helper unavailable";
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
            return @"Sign Clot Pro with an Apple certificate for Login Items, or install the local helper via packaging/install-pro-helper.sh.";
        default:
            return @"Helper status is unavailable.";
    }
}

static NSString *helper_banner_short_text(int32_t status) {
    switch (status) {
        case CLOT_UI_HELPER_NOT_INSTALLED:
            return @"Helper not installed\nInstall in Hardware settings.";
        case CLOT_UI_HELPER_REQUIRES_APPROVAL:
            return @"Approval required\nEnable in Login Items.";
        case CLOT_UI_HELPER_DISCONNECTED:
            return @"Helper disconnected\nReconnect in Hardware settings.";
        case CLOT_UI_HELPER_UNSUPPORTED:
            return @"Helper not active\nSee Hardware settings.";
        default:
            return @"Helper unavailable\nSee Hardware settings.";
    }
}
#endif

static NSString *login_status_text(int32_t status) {
    switch (status) {
        case 0: return @"Not registered";
        case 1: return @"Enabled";
        case 2: return @"Requires approval";
        case 3: return @"Not found";
        case -1: return @"Unsupported";
        default: return @"Unknown";
    }
}

static NSString *notify_auth_status_text(int32_t status) {
    switch (status) {
        case 0: return @"Not determined";
        case 1: return @"Denied";
        case 2: return @"Authorized";
        case 3: return @"Provisional";
        case -1: return @"Unknown";
        default: return @"Unknown";
    }
}

static NSString *backend_badge_text(int32_t backend, int32_t macos_major) {
#if CLOT_PRO
    (void)macos_major;
#else
    (void)macos_major;
#endif
    switch (backend) {
        case CLOT_UI_BACKEND_POWERUI:
            return @"PowerUI (macOS setting)";
#if CLOT_PRO
        case CLOT_UI_BACKEND_GOLDENGATE:
            return @"GoldenGate SMC";
        case CLOT_UI_BACKEND_TAHOE:
            if (macos_major >= 27) return @"Tahoe SMC (discharge only)";
            return @"Tahoe SMC";
#endif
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

// The gauge and History share this decision. Settings and slider edits can
// change the displayed limit before the engine reports the new value.
static BOOL clot_holding_now(void) {
    if (g_eng.mode != CLOT_UI_MODE_PAUSED) return NO;
    if (g_eng.discharging_active != 0 || g_eng.topup_active != 0) return NO;
    if (g_tel.stale != 0 || g_eng.mismatch_storm != 0) return NO;
    if (g_tel.external_power != 1) return NO;
    if (g_tel.charging != CLOT_UI_CHARGE_NOT_CHARGING) return NO;
    int32_t limit = g_eng.effective_limit;
    if (limit != g_last_engine_limit || limit < 20 || limit > 100) return NO;
    if (limit < effective_slider_min() || limit > effective_slider_max()) return NO;
    if (g_tel.soc < 0 || g_tel.soc > 100 || g_tel.soc != limit) return NO;
    // Matches HISTORY_POWER_NOISE_MW (500 mW) without abs() overflow or
    // treating the unknown sentinel as a measured value.
    if (g_tel.battery_mw != CLOT_UI_METRIC_UNKNOWN &&
        (g_tel.battery_mw > 500 || g_tel.battery_mw < -500)) {
        return NO;
    }
    if (g_hist_summary.eta_kind != CLOT_UI_ETA_NONE || g_hist_summary.eta_minutes > 0) return NO;
    return YES;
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
        g_last_engine_limit == g_eng.effective_limit &&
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

static NSString *mode_short_text(int32_t mode) {
    switch (mode) {
        case CLOT_UI_MODE_CHARGING: return @"Charging";
        case CLOT_UI_MODE_PAUSED: return @"Paused";
        case CLOT_UI_MODE_SAILING: return @"Sailing";
        case CLOT_UI_MODE_DISCHARGING: return @"Discharging";
        case CLOT_UI_MODE_TOPUP: return @"Top Up";
        case CLOT_UI_MODE_HEAT_PROTECT:
            return g_is_pro ? @"Thermal Hold" : @"High Temp Alert";
        case CLOT_UI_MODE_CALIBRATION: return @"Calibrating";
        case CLOT_UI_MODE_DEFERRED_APPLE_CAL: return @"Deferred";
        case CLOT_UI_MODE_OBSERVING: return @"Observing";
        case CLOT_UI_MODE_SUSPENDED: return @"Suspended";
        case CLOT_UI_MODE_IDLE:
        default: return @"Idle";
    }
}

static NSString *format_eta_duration(int32_t minutes) {
    if (minutes < 60) {
        return [NSString stringWithFormat:@"%dm", minutes];
    }
    if (minutes % 60 == 0) {
        return [NSString stringWithFormat:@"%dh", minutes / 60];
    }
    return [NSString stringWithFormat:@"%dh %dm", minutes / 60, minutes % 60];
}

static NSString *eta_readout_text(int32_t eta_kind, int32_t eta_minutes) {
    int32_t limit = displayed_limit_value();
    int32_t target = g_eng.target_pct > 0 ? g_eng.target_pct : 100;
    int32_t lower = sailing_lower_bound_value();
    switch (eta_kind) {
        case CLOT_UI_ETA_TO_LIMIT:
            if (eta_minutes > 0) {
                return [NSString stringWithFormat:@"~%@ to %d%%",
                        format_eta_duration(eta_minutes), limit];
            }
            break;
        case CLOT_UI_ETA_TO_FULL:
            if (eta_minutes > 0) {
                return [NSString stringWithFormat:@"~%@ to 100%%",
                        format_eta_duration(eta_minutes)];
            }
            break;
        case CLOT_UI_ETA_TO_EMPTY:
            if (eta_minutes > 0) {
                return [NSString stringWithFormat:@"~%@ left",
                        format_eta_duration(eta_minutes)];
            }
            break;
        case CLOT_UI_ETA_TO_TARGET:
            if (eta_minutes > 0) {
                return [NSString stringWithFormat:@"~%@ to %d%%",
                        format_eta_duration(eta_minutes), target];
            }
            break;
        case CLOT_UI_ETA_NONE:
        default:
            break;
    }
    switch (g_eng.mode) {
        case CLOT_UI_MODE_PAUSED:
            if (clot_holding_now()) {
                return [NSString stringWithFormat:@"Held at %d%%", g_eng.effective_limit];
            }
            return @"";
        case CLOT_UI_MODE_IDLE:
            return @"";
        case CLOT_UI_MODE_CHARGING:
            return [NSString stringWithFormat:@"Charging to %d%%", limit];
        case CLOT_UI_MODE_SAILING:
            return [NSString stringWithFormat:@"Sailing %d–%d%%", lower, limit];
        case CLOT_UI_MODE_DISCHARGING:
            return [NSString stringWithFormat:@"Discharging to %d%%", target];
        case CLOT_UI_MODE_TOPUP:
            return [NSString stringWithFormat:@"Topping to %d%%", target];
        case CLOT_UI_MODE_HEAT_PROTECT:
            return g_is_pro ? @"Thermal Hold" : @"High Temp Alert";
        case CLOT_UI_MODE_CALIBRATION:
            return @"Calibrating…";
        case CLOT_UI_MODE_OBSERVING:
            return @"Read-only";
        case CLOT_UI_MODE_SUSPENDED:
            return @"Writes paused";
        default:
            return @"";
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
    } else if (g_tel.external_power < 0) {
        state = @"Power Unknown";
    } else if (g_tel.external_power == 0) {
        state = @"On Battery";
    } else if (g_eng.paused_active != 0 || g_eng.mode == CLOT_UI_MODE_PAUSED) {
        state = @"On AC · Paused";
    } else if (g_tel.charging == CLOT_UI_CHARGE_CHARGING) {
        state = @"Charging";
    } else {
        state = @"On AC";
    }
    if (g_tel.stale != 0) {
        state = [state stringByAppendingString:@" · Stale"];
    }
    if (g_tel.hardware_soc >= 0 && g_tel.hardware_soc <= 100) {
        state = [state stringByAppendingFormat:@" · HW ≈%d%%", g_tel.hardware_soc];
        g_power_label.toolTip = [NSString stringWithFormat:
            @"Approximate hardware battery percentage: about %d%% (read-only; not saved to History)",
            g_tel.hardware_soc];
    } else {
        g_power_label.toolTip = nil;
    }
    g_power_label.stringValue = state;
    if (g_tel.stale != 0) {
        g_power_label.textColor = clot_amber_color();
    } else if (g_eng.discharging_active != 0 || g_eng.mode == CLOT_UI_MODE_DISCHARGING) {
        g_power_label.textColor = clot_info_text_color();
    } else if (g_tel.external_power < 0) {
        g_power_label.textColor = [NSColor secondaryLabelColor];
    } else if (g_tel.external_power == 0) {
        g_power_label.textColor = [NSColor secondaryLabelColor];
    } else if (g_tel.charging == CLOT_UI_CHARGE_CHARGING) {
        g_power_label.textColor = clot_healthy_color();
    } else {
        g_power_label.textColor = [NSColor secondaryLabelColor];
    }
}

static void refreshPowerFlowUI(void) {
    if (g_adapter_value != nil) {
        int32_t live_adapter_mw = INT32_MIN;
        if (g_tel.external_power > 0) {
            if (g_hist_summary.adapter_mw != CLOT_UI_METRIC_UNKNOWN &&
                g_hist_summary.adapter_mw >= 0) {
                live_adapter_mw = g_hist_summary.adapter_mw > 300000
                    ? 300000 : g_hist_summary.adapter_mw;
            } else if (g_tel.system_mw != INT32_MIN && g_tel.system_mw >= 0) {
                long long adapter = (long long)g_tel.system_mw;
                if (g_tel.battery_mw != INT32_MIN) {
                    adapter += (long long)g_tel.battery_mw;
                }
                if (adapter < 0) adapter = 0;
                if (adapter > 300000) adapter = 300000;
                live_adapter_mw = (int32_t)adapter;
            }
        }
        int32_t rated = (g_tel.adapter_rated_w >= 1 && g_tel.adapter_rated_w <= 1000)
            ? g_tel.adapter_rated_w : -1;
        if (g_tel.external_power < 0) {
            g_adapter_value.stringValue = @"—";
            g_adapter_value.textColor = clot_text_secondary_color();
            g_adapter_value.toolTip = nil;
        } else if (g_tel.external_power == 0) {
            g_adapter_value.stringValue = @"On Battery";
            g_adapter_value.textColor = clot_text_secondary_color();
            g_adapter_value.toolTip = @"Running on battery";
        } else if (rated > 0 && live_adapter_mw != INT32_MIN) {
            g_adapter_value.stringValue = [NSString stringWithFormat:@"%.1fW/%dW",
                                           live_adapter_mw / 1000.0, rated];
            g_adapter_value.textColor = live_adapter_mw > 0
                ? clot_info_text_color() : clot_text_secondary_color();
            g_adapter_value.toolTip = [NSString stringWithFormat:
                @"Live adapter power: %.1f W · Rated: %d W",
                live_adapter_mw / 1000.0, rated];
        } else if (rated > 0) {
            g_adapter_value.stringValue = [NSString stringWithFormat:@"%dW rated", rated];
            g_adapter_value.textColor = clot_info_text_color();
            g_adapter_value.toolTip = [NSString stringWithFormat:@"Rated adapter power: %d W", rated];
        } else if (live_adapter_mw != INT32_MIN) {
            g_adapter_value.stringValue = [NSString stringWithFormat:@"%.1f W",
                                           live_adapter_mw / 1000.0];
            g_adapter_value.textColor = live_adapter_mw > 0
                ? clot_info_text_color() : clot_text_secondary_color();
            g_adapter_value.toolTip = [NSString stringWithFormat:@"Live adapter power: %.1f W",
                                       live_adapter_mw / 1000.0];
        } else {
            g_adapter_value.stringValue = @"—";
            g_adapter_value.textColor = clot_text_secondary_color();
            g_adapter_value.toolTip = nil;
        }
    }
    if (g_system_value != nil) {
        if (g_tel.system_mw == INT32_MIN) {
            g_system_value.stringValue = @"—";
            g_system_value.textColor = [NSColor secondaryLabelColor];
        } else {
            g_system_value.stringValue = [NSString stringWithFormat:@"%.1f W", g_tel.system_mw / 1000.0];
            g_system_value.textColor = clot_text_primary_color();
        }
    }
    if (g_batt_power_value != nil) {
        if (g_tel.battery_mw == INT32_MIN) {
            g_batt_power_value.stringValue = @"—";
            g_batt_power_value.textColor = [NSColor secondaryLabelColor];
        } else {
            g_batt_power_value.stringValue = [NSString stringWithFormat:@"%+.1f W", g_tel.battery_mw / 1000.0];
            if (g_tel.battery_mw > 0) {
                g_batt_power_value.textColor = clot_healthy_color();
            } else if (g_tel.battery_mw < 0) {
                g_batt_power_value.textColor = clot_amber_color();
            } else {
                g_batt_power_value.textColor = clot_text_primary_color();
            }
        }
        if (g_tel.system_mw == INT32_MIN) {
            g_batt_power_value.toolTip = @"System power: —";
        } else {
            g_batt_power_value.toolTip = [NSString stringWithFormat:@"System power: %+.1f W", g_tel.system_mw / 1000.0];
        }
    }
}

static void refreshRingUI(void) {
    if (g_battery_ring_view == nil) return;
    g_battery_ring_view.soc = g_tel.soc;
    g_battery_ring_view.mode = g_eng.mode;
    g_battery_ring_view.limit = displayed_limit_value();
    g_battery_ring_view.sailingEnabled = g_set.sailing_enabled;
    g_battery_ring_view.sailingLower = sailing_lower_bound_value();
    g_battery_ring_view.mismatch = g_eng.mismatch_storm;
    g_battery_ring_view.stale = g_tel.stale;
    g_battery_ring_view.holding = clot_holding_now();
    g_battery_ring_view.subtitle = mode_short_text(g_eng.mode);
    g_battery_ring_view.etaText = eta_readout_text(g_hist_summary.eta_kind, g_hist_summary.eta_minutes);
    [g_battery_ring_view setNeedsDisplay:YES];
}

static void refreshSocLabelColor(void) {
    if (g_soc_label == nil) return;
    if (g_eng.mode == CLOT_UI_MODE_SUSPENDED || g_eng.mismatch_storm != 0 ||
        (g_tel.soc >= 0 && g_tel.soc <= 15)) {
        g_soc_label.textColor = clot_alert_text_color();
    } else if (g_eng.mode == CLOT_UI_MODE_HEAT_PROTECT) {
        g_soc_label.textColor = clot_amber_color();
    } else {
        g_soc_label.textColor = clot_text_primary_color();
    }
}

static void refreshTelemetryUI(void) {
    if (g_soc_label != nil) {
        g_soc_label.stringValue = g_tel.soc < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d%%", g_tel.soc];
    }
    refreshSocLabelColor();
    if (g_temp_value != nil) {
        g_temp_value.stringValue = g_tel.temp_centi_c == INT32_MIN
            ? @"—"
            : [NSString stringWithFormat:@"%.1f °C", g_tel.temp_centi_c / 100.0];
    }
    if (g_health_value != nil) {
        g_health_value.stringValue = g_tel.health_pct < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d%%", g_tel.health_pct];
        if (g_tel.full_mah >= 1 && g_tel.full_mah <= 1000000 &&
            g_tel.design_mah >= 1 && g_tel.design_mah <= 1000000) {
            NSString *tip = [NSString stringWithFormat:@"Full / Design: %@ / %@ mAh",
                             format_mah_grouped(g_tel.full_mah),
                             format_mah_grouped(g_tel.design_mah)];
            g_health_value.toolTip = tip;
            [g_health_value setAccessibilityHelp:tip];
        } else {
            g_health_value.toolTip = nil;
            [g_health_value setAccessibilityHelp:nil];
        }
    }
    if (g_cycles_value != nil) {
        g_cycles_value.stringValue = g_tel.cycles < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d", g_tel.cycles];
    }
    refreshPowerStateUI();
    refreshPowerFlowUI();
    refreshRingUI();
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
        style_slider(g_limit_slider);
    }
    if (g_settings_limit_slider != nil) {
        g_settings_limit_slider.minValue = min_value;
        g_settings_limit_slider.maxValue = max_value;
        g_settings_limit_slider.doubleValue = limit;
        g_settings_limit_slider.enabled = YES;
        style_slider(g_settings_limit_slider);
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
            apply_button_title_font(button, [NSString stringWithFormat:@"%d%%", value], 11.0, YES);
            button.enabled = YES;
        }
    }
    refreshRingUI();
}

static void layoutQuickActionButtons(void) {
    if (g_topup_button == nil || g_pause_button == nil) return;
    const CGFloat actionY = 298.0;
    const CGFloat actionH = 30.0;
    if (g_is_pro) {
        const CGFloat actionGap = 6.0;
        const CGFloat actionWidth = (332.0 - actionGap * 2.0) / 3.0;
        g_topup_button.frame = NSMakeRect(14.0, actionY, actionWidth, actionH);
        g_pause_button.frame = NSMakeRect(14.0 + actionWidth + actionGap, actionY, actionWidth, actionH);
        if (g_discharge_button != nil) {
            g_discharge_button.frame = NSMakeRect(14.0 + 2.0 * (actionWidth + actionGap), actionY, actionWidth, actionH);
            g_discharge_button.hidden = NO;
        }
    } else {
        const CGFloat actionGap = 8.0;
        const CGFloat actionWidth = (332.0 - actionGap) / 2.0;
        g_topup_button.frame = NSMakeRect(14.0, actionY, actionWidth, actionH);
        g_pause_button.frame = NSMakeRect(14.0 + actionWidth + actionGap, actionY, actionWidth, actionH);
        if (g_discharge_button != nil) {
            g_discharge_button.frame = NSMakeRect(14.0, actionY, actionWidth, actionH);
            g_discharge_button.hidden = YES;
        }
    }
}

static void layoutPopoverModeCardAndFooter(void) {
    if (g_mode_card == nil || g_popover_root == nil || g_popover == nil) return;
    if (g_mode_headline != nil) {
        g_mode_headline.frame = NSMakeRect(12, 8, 308, 18);
    }
    if (g_backend_badge != nil) {
        g_backend_badge.frame = NSMakeRect(12, 27, 308, 16);
    }
    CGFloat cursorY = 48.0;
    if (g_mismatch_banner != nil) {
        if (!g_mismatch_banner.hidden) {
            CGFloat bannerH = 20.0;
            if (g_mismatch_banner.stringValue.length > 0) {
                NSSize want = [g_mismatch_banner.cell
                    cellSizeForBounds:NSMakeRect(0, 0, 308, 10000)];
                if (want.height > bannerH) bannerH = ceil(want.height);
            }
            g_mismatch_banner.frame = NSMakeRect(12, cursorY, 308, bannerH);
            cursorY += bannerH + 4.0;
        } else {
            g_mismatch_banner.frame = NSMakeRect(12, 0, 308, 20);
        }
    }
    if (g_control_banner != nil) {
        if (!g_control_banner.hidden) {
            CGFloat bannerH = 20.0;
            if (g_control_banner.stringValue.length > 0) {
                NSSize want = [g_control_banner.cell
                    cellSizeForBounds:NSMakeRect(0, 0, 308, 10000)];
                if (want.height > bannerH) bannerH = ceil(want.height);
            }
            g_control_banner.frame = NSMakeRect(12, cursorY, 308, bannerH);
            cursorY += bannerH + 4.0;
        } else {
            g_control_banner.frame = NSMakeRect(12, 0, 308, 20);
        }
    }
    if (g_control_action_button != nil) {
        if (!g_control_action_button.hidden) {
            g_control_action_button.frame = NSMakeRect(12, cursorY, 190, 24);
            cursorY += 30.0;
        } else {
            g_control_action_button.frame = NSMakeRect(12, 0, 190, 24);
        }
    }
#if CLOT_PRO
    if (g_helper_banner != nil) {
        if (!g_helper_banner.hidden) {
            g_helper_banner.frame = NSMakeRect(12, cursorY, 188, 36);
            if (g_helper_banner_button != nil) {
                g_helper_banner_button.frame = NSMakeRect(204, cursorY + 6.0, 116, 24);
            }
            cursorY += 42.0;
        } else {
            g_helper_banner.frame = NSMakeRect(12, 0, 188, 36);
            if (g_helper_banner_button != nil) {
                g_helper_banner_button.frame = NSMakeRect(204, 0, 116, 24);
            }
        }
    }
#endif
    CGFloat modeH = cursorY + 6.0;
    g_mode_card.frame = NSMakeRect(14, 554, 332, modeH);
    CGFloat footerY = 554.0 + modeH + 8.0;
    NSButton *footerButtons[4] = { g_footer_settings_button, g_footer_schedules_button,
                                   g_refresh_button, g_quit_button };
    for (int i = 0; i < 4; i++) {
        NSButton *button = footerButtons[i];
        if (button == nil) continue;
        NSRect frame = button.frame;
        frame.origin.y = footerY;
        button.frame = frame;
    }
    CGFloat popH = footerY + 28.0 + 12.0;
    NSRect rootFrame = g_popover_root.frame;
    rootFrame.size = NSMakeSize(kPopoverWidth, popH);
    g_popover_root.frame = rootFrame;
    if (g_popover_vc != nil) {
        g_popover_vc.preferredContentSize = NSMakeSize(kPopoverWidth, popH);
    }
    g_popover.contentSize = NSMakeSize(kPopoverWidth, popH);
}

static void configure_quick_action_button(NSButton *button, NSString *title, NSString *symbol,
                                           BOOL compact_stop) {
    if (button == nil) return;
    if (compact_stop) {
        button.controlSize = NSControlSizeSmall;
        apply_button_title_font(button, title, 10.0, YES);
        clear_button_symbol(button);
    } else {
        button.controlSize = NSControlSizeRegular;
        apply_button_title_font(button, title, 11.0, YES);
        apply_button_symbol(button, symbol);
    }
    style_secondary_button(button);
}

static void refreshQuickActionsUI(void) {
    BOOL cal_active = calibration_is_active();
    if (g_topup_button != nil) {
        BOOL active = g_eng.topup_active != 0;
        configure_quick_action_button(g_topup_button, active ? @"Stop Top Up" : @"Top Up",
                                      @"bolt.fill", active);
        g_topup_button.enabled = active || !cal_active;
    }
    if (g_pause_button != nil) {
        BOOL active = g_eng.paused_active != 0;
        configure_quick_action_button(g_pause_button, active ? @"Resume" : @"Pause",
                                      active ? @"play.fill" : @"pause.fill", NO);
        g_pause_button.enabled = !cal_active;
    }
    if (g_discharge_button != nil) {
        BOOL active = g_eng.discharging_active != 0;
        configure_quick_action_button(g_discharge_button, active ? @"Stop Discharge" : @"Discharge",
                                      @"arrow.down.circle.fill", active);
        g_discharge_button.enabled = active || !cal_active;
        g_discharge_button.hidden = !g_is_pro;
    }
    layoutQuickActionButtons();
}

static void refreshModeAndBackendUI(void) {
    if (g_eng.mode != CLOT_UI_MODE_SUSPENDED) {
        g_recovery_feedback = nil;
    }
    if (g_mode_headline != nil) {
        g_mode_headline.stringValue = mode_headline_text();
    }
    if (g_backend_badge != nil) {
        g_backend_badge.stringValue = backend_badge_text(g_eng.backend, g_eng.macos_major);
        if (g_eng.backend == CLOT_UI_BACKEND_PREFERENCES) {
            g_backend_badge.textColor = clot_amber_color();
        } else if (g_eng.backend == CLOT_UI_BACKEND_NONE) {
            g_backend_badge.textColor = clot_text_secondary_color();
        } else {
            g_backend_badge.textColor = clot_text_primary_color();
        }
    }
    if (g_mismatch_banner != nil) {
        if (g_eng.mismatch_storm != 0) {
            g_mismatch_banner.hidden = NO;
            g_mismatch_banner.stringValue = [NSString stringWithFormat:
                @"Readback mismatch storm on %@: writes stay paused until you review settings and resume control.",
                backend_badge_text(g_eng.backend, g_eng.macos_major)];
        } else {
            g_mismatch_banner.hidden = YES;
        }
    }
    if (g_control_banner != nil) {
        if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
            g_control_banner.hidden = NO;
            g_control_banner.stringValue = @"Observing macOS Limit";
            g_control_banner.textColor = clot_text_primary_color();
        } else if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
            g_control_banner.hidden = NO;
            if (g_recovery_feedback.length > 0) {
                g_control_banner.stringValue = g_recovery_feedback;
            } else {
                g_control_banner.stringValue = @"Charging writes paused — review settings";
            }
            g_control_banner.textColor = clot_amber_color();
        } else {
            g_control_banner.hidden = YES;
        }
    }
    if (g_control_action_button != nil) {
        if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
            g_control_action_button.hidden = NO;
            apply_primary_button_title(g_control_action_button, @"Enable Charge Control", 11.0);
            g_control_action_button.bezelColor = clot_accent_color();
        } else if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
            g_control_action_button.hidden = NO;
            apply_primary_button_title(g_control_action_button, @"Resume Control", 11.0);
            g_control_action_button.bezelColor = clot_accent_color();
        } else {
            g_control_action_button.hidden = YES;
        }
    }
#if CLOT_PRO
    if (g_helper_banner != nil) {
        BOOL show = g_is_pro && g_eng.helper_status != CLOT_UI_HELPER_ENABLED;
        g_helper_banner.hidden = !show;
        if (show) {
            g_helper_banner.stringValue = helper_banner_short_text(g_eng.helper_status);
        }
    }
    if (g_helper_banner_button != nil) {
        g_helper_banner_button.hidden = !(g_is_pro && g_eng.helper_status != CLOT_UI_HELPER_ENABLED);
    }
#endif
    refreshSocLabelColor();
    refreshRingUI();
    layoutPopoverModeCardAndFooter();
}

static void refreshCalibrationUI(void) {
#if CLOT_PRO
    BOOL cal_active = calibration_is_active();
    if (g_cal_status_label != nil) {
        if (cal_active) {
            int32_t step = clamp_int(g_eng.cal_step, 1, 4);
            if (g_eng.mode == CLOT_UI_MODE_SUSPENDED) {
                g_cal_status_label.stringValue = [NSString stringWithFormat:@"Calibration paused · Step %d/4", step];
            } else if (g_eng.mode == CLOT_UI_MODE_OBSERVING) {
                g_cal_status_label.stringValue = [NSString stringWithFormat:@"Calibration awaiting control · Step %d/4", step];
            } else {
                g_cal_status_label.stringValue = [NSString stringWithFormat:@"Calibration running · Step %d/4", step];
            }
        } else {
            g_cal_status_label.stringValue = @"Calibration idle";
        }
    }
    if (g_cal_toggle_button != nil) {
        BOOL active = cal_active;
        apply_button_title_font(g_cal_toggle_button,
                                active ? @"Cancel Calibration" : @"Start Calibration", 11.0, YES);
        style_secondary_button(g_cal_toggle_button);
        g_cal_toggle_button.enabled = g_is_pro &&
            (active || g_eng.mode != CLOT_UI_MODE_HEAT_PROTECT);
    }
    int32_t step = cal_active ? clamp_int(g_eng.cal_step, 1, 4) : 0;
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
            box.fillOverride = clot_panel_alt_color();
        } else {
            box.borderOverride = clot_border_color();
            box.fillOverride = clot_panel_color();
        }
        [box setNeedsDisplay:YES];
        NSTextField *label = g_cal_step_labels[i];
        if (label != nil) {
            label.textColor = current ? clot_alert_text_color() : (completed ? [NSColor labelColor] : clot_text_secondary_color());
        }
    }
#endif
}

static void redraw_view_tree(NSView *view) {
    if (view == nil) return;
    if ([view isKindOfClass:[ClotBatteryRingView class]] ||
        [view isKindOfClass:[ClotSparklineView class]] ||
        [view isKindOfClass:[ClotCardView class]] ||
        [view isKindOfClass:[ClotDropMarkView class]] ||
        [view isKindOfClass:[ClotCanvasView class]]) {
        g_appearance_redraw_views++;
        [view setNeedsDisplay:YES];
    }
    for (NSView *sub in view.subviews) {
        redraw_view_tree(sub);
    }
}

static void apply_app_appearance(int32_t appearance_mode) {
    if (NSApp == nil) return;
    if (appearance_mode == CLOT_UI_APPEARANCE_LIGHT) {
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    } else if (appearance_mode == CLOT_UI_APPEARANCE_DARK) {
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    } else {
        NSApp.appearance = nil;
    }
}

static void refresh_native_views_for_appearance(void) {
    redraw_view_tree(g_popover_root);
    if (g_settings_window != nil) {
        redraw_view_tree(g_settings_window.contentView);
    }
    if (g_battery_ring_view != nil) [g_battery_ring_view setNeedsDisplay:YES];
    if (g_mini_sparkline_view != nil) [g_mini_sparkline_view setNeedsDisplay:YES];
    if (g_history_chart_view != nil) [g_history_chart_view setNeedsDisplay:YES];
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
#if CLOT_PRO
    if (g_cal_reserve_popup != nil) {
        select_popup_tag(g_cal_reserve_popup, clamp_int(g_set.cal_reserve, 15, 25));
    }
    if (g_cal_hold_popup != nil) {
        select_popup_tag(g_cal_hold_popup, clamp_int(g_set.cal_hold_min, 15, 120));
    }
    if (g_led_control != nil) {
        g_led_control.selectedSegment = clamp_int(g_set.led_mode, 0, 3);
    }
#endif
    refreshLimitUI();
}

static void apply_feedback_label(NSTextField *label, NSString *text, BOOL isError) {
    if (label == nil) return;
    NSString *value = text ?: @"";
    label.stringValue = value;
    label.textColor = isError ? clot_alert_text_color() : clot_text_secondary_color();
    label.toolTip = value.length > 0 ? value : nil;
    if (label.cell.wraps) {
        // Keep arbitrary backend/export errors available in full even when the
        // visible wrapped area cannot show every line at once.
        [label setAccessibilityHelp:value.length > 0 ? value : nil];
    }
    label.hidden = value.length == 0;
}

static void refreshHistoryFeedbackLabel(void) {
    NSString *text = nil;
    BOOL isError = NO;
    if (g_history_persistence_error) {
        // A paused/damaged History persistence warning always remains visible
        // in alert color until CLOT_UI_FEEDBACK_HISTORY_SAVE clears it with ok=1.
        text = g_history_persistence_text;
        isError = YES;
    } else if (g_export_feedback_text.length > 0) {
        text = g_export_feedback_text;
        isError = g_export_feedback_error;
    } else {
        text = g_history_persistence_text;
        isError = g_history_persistence_error;
    }
    apply_feedback_label(g_export_feedback_label, text, isError);
}

static void refreshServiceFeedbackUI(void) {
    apply_feedback_label(g_login_feedback_label, g_login_feedback_text, g_login_feedback_error);
    refreshHistoryFeedbackLabel();
}

static NSString *service_feedback_fallback_text(int32_t kind, BOOL ok) {
    if (kind == CLOT_UI_FEEDBACK_LOGIN_ITEM) {
        return ok ? @"Launch at Login updated" : @"Could not update Launch at Login";
    }
    if (kind == CLOT_UI_FEEDBACK_EXPORT_CSV) {
        return ok ? @"History exported" : @"CSV export failed";
    }
    if (kind == CLOT_UI_FEEDBACK_HISTORY_SAVE) {
        return ok ? @"Local history only" : @"History save paused";
    }
    return @"";
}

void clot_pro_ui_set_service_feedback(int32_t kind, int32_t ok, const char *message) {
    if (kind == CLOT_UI_FEEDBACK_RECOVERY) {
        if (ok != 0 || message == NULL || message[0] == '\0') {
            g_recovery_feedback = nil;
        } else {
            NSString *text = [NSString stringWithUTF8String:message];
            g_recovery_feedback = (text.length > 0) ? text : nil;
        }
        refreshModeAndBackendUI();
        layoutPopoverModeCardAndFooter();
        return;
    }
    if (kind != CLOT_UI_FEEDBACK_LOGIN_ITEM && kind != CLOT_UI_FEEDBACK_EXPORT_CSV &&
        kind != CLOT_UI_FEEDBACK_HISTORY_SAVE) {
        return;
    }
    NSString *text = nil;
    if (message != NULL && message[0] != '\0') {
        text = [NSString stringWithUTF8String:message];
    }
    BOOL success = ok != 0;
    if (text == nil || text.length == 0) {
        text = service_feedback_fallback_text(kind, success);
    }
    if (kind == CLOT_UI_FEEDBACK_LOGIN_ITEM) {
        g_login_feedback_text = text;
        g_login_feedback_error = !success;
        apply_feedback_label(g_login_feedback_label, g_login_feedback_text, g_login_feedback_error);
    } else if (kind == CLOT_UI_FEEDBACK_HISTORY_SAVE) {
        g_history_persistence_text = text;
        g_history_persistence_error = !success;
        refreshHistoryFeedbackLabel();
    } else {
        g_export_feedback_text = text;
        g_export_feedback_error = !success;
        refreshHistoryFeedbackLabel();
    }
}

static void pro_ui_export_result_handler(void *ctx, int32_t result, const char *error_message) {
    (void)ctx;
    if (result == 0) {
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 1, "History exported");
    } else if (result == 1) {
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 1, "Export cancelled");
    } else {
        const char *message = (error_message != NULL && error_message[0] != '\0')
            ? error_message
            : "CSV export failed";
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 0, message);
    }
}

static void refreshPreferencesUI(void) {
    set_switch_value(g_launch_login_switch, g_prefs.launch_at_login);
    if (g_launch_login_status_label != nil) {
        g_launch_login_status_label.stringValue = [NSString stringWithFormat:@"Status: %@",
                                                   login_status_text(g_prefs.login_status)];
    }
    if (g_menubar_popup != nil) {
        select_popup_tag(g_menubar_popup, clamp_int(g_prefs.menubar_style, 0, 4));
    }
    if (g_appearance_popup != nil) {
        select_popup_tag(g_appearance_popup, clamp_int(g_appearance, 0, 2));
    }
    set_switch_value(g_notify_switch, g_prefs.notifications_enabled);
    if (g_notify_status_label != nil) {
        g_notify_status_label.stringValue = [NSString stringWithFormat:@"Authorization: %@",
                                             notify_auth_status_text(g_prefs.notify_auth_status)];
    }
    for (int i = 0; i < 7; i++) {
        NSButton *box = g_notify_checkboxes[i];
        if (box == nil) continue;
        int32_t bit = 1 << i;
        box.state = (g_prefs.notify_mask & bit) != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (g_low_battery_popup != nil) {
        select_popup_tag(g_low_battery_popup, clamp_int(g_low_battery_threshold, 10, 40));
    }
    if (g_high_temp_popup != nil) {
        select_popup_tag(g_high_temp_popup, clamp_int(g_high_temp_alert_c, 30, 45));
    }
}

static void refreshHistoryUI(void) {
    if (g_hist_samples_label != nil) {
        g_hist_samples_label.stringValue = g_hist_summary.sample_count < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d", g_hist_summary.sample_count];
    }
    if (g_hist_soc_label != nil) {
        if (g_hist_summary.min_soc < 0 || g_hist_summary.max_soc < 0 || g_hist_summary.avg_soc < 0) {
            g_hist_soc_label.stringValue = @"—";
        } else {
            g_hist_soc_label.stringValue = [NSString stringWithFormat:@"%d / %d / %d%%",
                g_hist_summary.min_soc, g_hist_summary.avg_soc, g_hist_summary.max_soc];
        }
    }
    if (g_hist_temp_label != nil) {
        g_hist_temp_label.stringValue = g_hist_summary.peak_temp_centi_c == CLOT_UI_METRIC_UNKNOWN
            ? @"—"
            : [NSString stringWithFormat:@"%.1f °C", g_hist_summary.peak_temp_centi_c / 100.0];
    }
    if (g_hist_system_label != nil) {
        g_hist_system_label.stringValue = (g_hist_summary.avg_system_mw == CLOT_UI_METRIC_UNKNOWN ||
                                           g_hist_summary.avg_system_mw < 0)
            ? @"—"
            : [NSString stringWithFormat:@"%.1f W", g_hist_summary.avg_system_mw / 1000.0];
    }
    if (g_hist_ge80_label != nil) {
        g_hist_ge80_label.stringValue = g_hist_summary.pct_time_ge_80 < 0
            ? @"—"
            : [NSString stringWithFormat:@"%d%%", g_hist_summary.pct_time_ge_80];
    }
    if (g_hist_eta_label != nil) {
        NSString *eta = eta_readout_text(g_hist_summary.eta_kind, g_hist_summary.eta_minutes);
        g_hist_eta_label.stringValue = eta.length > 0 ? eta : @"—";
    }
    if (g_spark_segment != nil) {
        g_spark_segment.selectedSegment = clamp_int(g_spark_series_kind, 0, 2);
    }
    if (g_history_segment != nil) {
        g_history_segment.selectedSegment = clamp_int(g_spark_series_kind, 0, 2);
    }
    if (g_mini_sparkline_view != nil) {
        g_mini_sparkline_view.seriesKind = g_spark_series_kind;
        [g_mini_sparkline_view setNeedsDisplay:YES];
    }
    if (g_history_chart_view != nil) {
        g_history_chart_view.seriesKind = g_spark_series_kind;
        [g_history_chart_view setNeedsDisplay:YES];
    }
}

static void applyHistorySeriesToViews(void) {
    NSMutableArray<NSNumber *> *soc = [NSMutableArray arrayWithCapacity:(NSUInteger)g_hist_series_count];
    NSMutableArray<NSNumber *> *power = [NSMutableArray arrayWithCapacity:(NSUInteger)g_hist_series_count];
    NSMutableArray<NSNumber *> *temp = [NSMutableArray arrayWithCapacity:(NSUInteger)g_hist_series_count];
    for (int32_t i = 0; i < g_hist_series_count; i++) {
        [soc addObject:@(g_hist_series_soc[i])];
        [power addObject:@(g_hist_series_power_mw[i])];
        [temp addObject:@(g_hist_series_temp_centi[i])];
    }
    NSArray<NSNumber *> *socCopy = [soc copy];
    NSArray<NSNumber *> *powerCopy = [power copy];
    NSArray<NSNumber *> *tempCopy = [temp copy];
    if (g_mini_sparkline_view != nil) {
        g_mini_sparkline_view.socPoints = socCopy;
        g_mini_sparkline_view.powerMwPoints = powerCopy;
        g_mini_sparkline_view.tempCentiPoints = tempCopy;
        g_mini_sparkline_view.seriesKind = g_spark_series_kind;
        [g_mini_sparkline_view setNeedsDisplay:YES];
    }
    if (g_history_chart_view != nil) {
        g_history_chart_view.socPoints = socCopy;
        g_history_chart_view.powerMwPoints = powerCopy;
        g_history_chart_view.tempCentiPoints = tempCopy;
        g_history_chart_view.seriesKind = g_spark_series_kind;
        [g_history_chart_view setNeedsDisplay:YES];
    }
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

#if CLOT_PRO
static NSString *capability_text(int32_t available, NSString *available_text, NSString *unavailable_text) {
    return available != 0 ? available_text : unavailable_text;
}
#endif

static void refreshCapsUI(void) {
#if CLOT_PRO
    if (g_cap_powerui_label != nil) {
        g_cap_powerui_label.stringValue = capability_text(g_caps.powerui, @"Available", @"Not available");
        g_cap_powerui_label.textColor = g_caps.powerui != 0 ? clot_text_primary_color() : clot_text_secondary_color();
    }
    if (g_cap_goldengate_label != nil) {
        g_cap_goldengate_label.stringValue = capability_text(g_caps.goldengate, @"Available", @"Not available");
        g_cap_goldengate_label.textColor = g_caps.goldengate != 0 ? clot_text_primary_color() : clot_text_secondary_color();
    }
    if (g_cap_tahoe_label != nil) {
        g_cap_tahoe_label.stringValue = capability_text(g_caps.tahoe, @"Available", @"Not available");
        g_cap_tahoe_label.textColor = g_caps.tahoe != 0 ? clot_text_primary_color() : clot_text_secondary_color();
    }
    if (g_cap_preferences_label != nil) {
        g_cap_preferences_label.stringValue = g_caps.preferences != 0
            ? @"Available (software fallback)"
            : @"Not available";
        g_cap_preferences_label.textColor = g_caps.preferences != 0
            ? clot_amber_color()
            : clot_text_secondary_color();
    }
    if (g_cap_led_label != nil) {
        g_cap_led_label.stringValue = capability_text(g_caps.magsafe_led, @"Available", @"Unsupported");
        g_cap_led_label.textColor = g_caps.magsafe_led != 0 ? clot_text_primary_color() : clot_text_secondary_color();
    }
    if (g_led_control != nil) {
        g_led_control.enabled = g_caps.magsafe_led != 0;
    }
#endif
}

#if CLOT_PRO
static void refreshHelperCardUI(void) {
    BOOL legacy_enabled = g_helper_is_legacy && g_eng.helper_status == CLOT_UI_HELPER_ENABLED;
    if (g_helper_status_label != nil) {
        g_helper_status_label.stringValue = helper_status_label_text(g_eng.helper_status);
    }
    if (g_helper_detail_label != nil) {
        g_helper_detail_label.stringValue = legacy_enabled
            ? @"Running as a local LaunchDaemon. Uninstall with: sudo packaging/uninstall-pro-helper.sh"
            : helper_detail_text(g_eng.helper_status);
    }
    if (g_helper_primary_button != nil) {
        if (legacy_enabled) {
            apply_button_title_font(g_helper_primary_button, @"Managed Locally", 11.0, YES);
            g_helper_primary_button.enabled = NO;
        } else {
            apply_button_title_font(g_helper_primary_button,
                                    helper_action_title_text(g_eng.helper_status), 11.0, YES);
            g_helper_primary_button.enabled = g_eng.helper_status != CLOT_UI_HELPER_UNSUPPORTED;
        }
        style_secondary_button(g_helper_primary_button);
    }
    if (g_open_login_items_button != nil) {
        g_open_login_items_button.enabled = g_is_pro;
    }
}
#endif

static void applyEditionUI(void) {
    if (g_title_label != nil) {
        g_title_label.stringValue = g_is_pro ? @"Clot Pro" : @"Clot Basic";
    }
    if (g_settings_window != nil) {
        g_settings_window.title = g_is_pro ? @"Clot Pro Settings" : @"Clot Basic Settings";
    }
    if (g_tab_control != nil) {
        [g_tab_control setLabel:(g_is_pro ? @"Hardware" : @"Safety") forSegment:5];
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
#if CLOT_PRO
    if (g_cal_pro_view != nil) {
        g_cal_pro_view.hidden = !g_is_pro;
    }
#endif
    if (g_hardware_basic_view != nil) {
        g_hardware_basic_view.hidden = g_is_pro;
    }
#if CLOT_PRO
    if (g_hardware_pro_view != nil) {
        g_hardware_pro_view.hidden = !g_is_pro;
    }
#endif
    if (g_heat_detail_label != nil) {
        g_heat_detail_label.stringValue = g_is_pro
            ? @"Pauses charging when the battery exceeds the temperature limit."
            : @"Heat alerts only in Clot Basic; Clot Pro can pause charging.";
    }
    if (g_basic_edition_summary != nil) {
        g_basic_edition_summary.stringValue = @"Clot Basic — Unprivileged PowerUI, no service";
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
    refreshPreferencesUI();
    refreshServiceFeedbackUI();
    refreshHistoryUI();
    applyHistorySeriesToViews();
    refreshSchedulesUI(!g_schedule_draft_dirty);
    refreshCapsUI();
#if CLOT_PRO
    refreshHelperCardUI();
#endif
    refreshRingUI();
}

// ---------------------------------------------------------------------------
// Build popover.
// ---------------------------------------------------------------------------

static void buildPopoverIfNeeded(void) {
    if (g_popover != nil) return;
    if (NSApp == nil) {
        (void)[NSApplication sharedApplication];
    }

    ClotCanvasView *root = [[ClotCanvasView alloc] initWithFrame:NSMakeRect(0, 0, kPopoverWidth, kPopoverHeight)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    ClotDropMarkView *mark = [[ClotDropMarkView alloc] initWithFrame:NSMakeRect(14, 9, 20, 24)];
    mark.accessibilityIdentifier = @"clot.pro.mark";
    [root addSubview:mark];

    NSTextField *title = make_label(g_is_pro ? @"Clot Pro" : @"Clot Basic", 17.0, NSFontWeightBold, clot_text_primary_color());
    title.frame = NSMakeRect(40, 10, 160, 22);
    title.accessibilityIdentifier = @"clot.pro.title";
    [root addSubview:title];
    g_title_label = title;

    NSTextField *soc = make_mono_label(@"—", 22.0, NSFontWeightBold, clot_text_primary_color());
    soc.alignment = NSTextAlignmentRight;
    soc.frame = NSMakeRect(212, 8, 82, 26);
    soc.accessibilityIdentifier = @"clot.pro.soc";
    [root addSubview:soc];
    g_soc_label = soc;

    NSButton *headerSettings = make_button(@"", @selector(handleSettingsButton:), NSControlSizeSmall);
    headerSettings.frame = NSMakeRect(300, 10, 22, 22);
    headerSettings.tag = 0;
    headerSettings.keyEquivalent = @",";
    headerSettings.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    headerSettings.accessibilityIdentifier = @"clot.pro.header.settings";
    apply_button_symbol(headerSettings, @"gearshape");
    if (headerSettings.image == nil) headerSettings.title = @"…";
    [root addSubview:headerSettings];

    NSButton *headerRefresh = make_button(@"", @selector(handleRefresh:), NSControlSizeSmall);
    headerRefresh.frame = NSMakeRect(326, 10, 20, 22);
    headerRefresh.keyEquivalent = @"r";
    headerRefresh.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    headerRefresh.accessibilityIdentifier = @"clot.pro.header.refresh";
    apply_button_symbol(headerRefresh, @"arrow.clockwise");
    if (headerRefresh.image == nil) headerRefresh.title = @"↻";
    [root addSubview:headerRefresh];

    NSTextField *power = make_label(@"—", 12.0, NSFontWeightMedium, clot_text_secondary_color());
    power.frame = NSMakeRect(14, 34, 332, 16);
    power.accessibilityIdentifier = @"clot.pro.power";
    [root addSubview:power];
    g_power_label = power;

    ClotCardView *ringCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 52, 332, 132)];
    ringCard.accessibilityIdentifier = @"clot.pro.ring.card";
    [root addSubview:ringCard];

    ClotBatteryRingView *ring = [[ClotBatteryRingView alloc] initWithFrame:NSMakeRect(0, 0, 332, 132)];
    ring.accessibilityIdentifier = @"clot.pro.ring";
    [ringCard addSubview:ring];
    g_battery_ring_view = ring;

    ClotCardView *metricsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 190, 332, 42)];
    metricsCard.accessibilityIdentifier = @"clot.pro.metrics";
    [root addSubview:metricsCard];

    ClotHairlineView *metricSep1 = [[ClotHairlineView alloc] initWithFrame:NSMakeRect(112, 10, 1, 22)];
    [metricsCard addSubview:metricSep1];
    ClotHairlineView *metricSep2 = [[ClotHairlineView alloc] initWithFrame:NSMakeRect(218, 10, 1, 22)];
    [metricsCard addSubview:metricSep2];

    NSArray<NSString *> *metricCaptions = @[@"Temperature", @"Health", @"Cycles"];
    CGFloat metricX[3] = {10.0, 116.0, 222.0};
    NSTextField *__strong *metricTargets[3] = { &g_temp_value, &g_health_value, &g_cycles_value };
    for (int i = 0; i < 3; i++) {
        NSTextField *caption = make_label(metricCaptions[(NSUInteger)i], 9.0, NSFontWeightMedium, clot_text_secondary_color());
        caption.frame = NSMakeRect(metricX[i], 6, 100, 12);
        [metricsCard addSubview:caption];
        NSTextField *value = make_mono_label(@"—", 12.0, NSFontWeightSemibold, clot_text_primary_color());
        value.frame = NSMakeRect(metricX[i], 19, 100, 17);
        [metricsCard addSubview:value];
        *metricTargets[i] = value;
    }
    g_temp_value.accessibilityIdentifier = @"clot.pro.metric.0";
    g_health_value.accessibilityIdentifier = @"clot.pro.metric.2";
    g_cycles_value.accessibilityIdentifier = @"clot.pro.metric.3";

    ClotCardView *flowCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 238, 332, 52)];
    flowCard.accessibilityIdentifier = @"clot.pro.flow.card";
    [root addSubview:flowCard];

    NSArray<NSString *> *flowCaptions = @[@"Adapter", @"MacBook", @"Battery"];
    NSArray<NSString *> *flowArrows = @[@"→", @"↔"];
    CGFloat captionX[3] = {10.0, 130.0, 242.0};
    CGFloat captionW[3] = {94.0, 86.0, 80.0};
    NSTextField *__strong *flowTargets[3] = { &g_adapter_value, &g_system_value, &g_batt_power_value };
    for (int i = 0; i < 3; i++) {
        NSTextField *caption = make_label(flowCaptions[(NSUInteger)i], 9.0, NSFontWeightMedium, clot_text_secondary_color());
        caption.frame = NSMakeRect(captionX[i], 7, captionW[i], 12);
        [flowCard addSubview:caption];
        NSTextField *value = make_mono_label(@"—", 11.5, NSFontWeightSemibold, clot_text_primary_color());
        value.frame = NSMakeRect(captionX[i], 22, captionW[i], 18);
        if (i == 0) value.accessibilityIdentifier = @"clot.pro.flow.adapter";
        else if (i == 1) value.accessibilityIdentifier = @"clot.pro.flow.system";
        else value.accessibilityIdentifier = @"clot.pro.metric.1";
        [flowCard addSubview:value];
        *flowTargets[i] = value;
    }
    for (int i = 0; i < 2; i++) {
        NSTextField *arrow = make_label(flowArrows[(NSUInteger)i], 12.0, NSFontWeightSemibold, clot_text_secondary_color());
        arrow.alignment = NSTextAlignmentCenter;
        arrow.frame = NSMakeRect(i == 0 ? 108.0 : 220.0, 20, 18, 18);
        [flowCard addSubview:arrow];
    }

    CGFloat actionY = 298.0;
    CGFloat actionH = 30.0;
    CGFloat actionGap = g_is_pro ? 6.0 : 8.0;
    CGFloat actionWidth = g_is_pro ? (332.0 - actionGap * 2.0) / 3.0 : (332.0 - actionGap) / 2.0;
    CGFloat actionX = 14.0;

    NSButton *topup = make_button(@"Top Up", @selector(handleTopUp:), NSControlSizeRegular);
    topup.frame = NSMakeRect(actionX, actionY, actionWidth, actionH);
    topup.accessibilityIdentifier = @"clot.pro.topup";
    apply_button_symbol(topup, @"bolt.fill");
    [root addSubview:topup];
    g_topup_button = topup;
    actionX += actionWidth + actionGap;

    NSButton *pause = make_button(@"Pause", @selector(handlePause:), NSControlSizeRegular);
    pause.frame = NSMakeRect(actionX, actionY, actionWidth, actionH);
    pause.accessibilityIdentifier = @"clot.pro.pause";
    apply_button_symbol(pause, @"pause.fill");
    [root addSubview:pause];
    g_pause_button = pause;
    actionX += actionWidth + actionGap;

    NSButton *discharge = make_button(@"Discharge", @selector(handleDischarge:), NSControlSizeRegular);
    discharge.frame = NSMakeRect(actionX, actionY, actionWidth, actionH);
    discharge.accessibilityIdentifier = @"clot.pro.discharge";
    apply_button_symbol(discharge, @"arrow.down.circle.fill");
    discharge.hidden = !g_is_pro;
    [root addSubview:discharge];
    g_discharge_button = discharge;

    ClotCardView *limitCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 334, 332, 104)];
    limitCard.accessibilityIdentifier = @"clot.pro.limit.card";
    [root addSubview:limitCard];

    NSImageView *limitSymbol = [[NSImageView alloc] initWithFrame:NSMakeRect(12, 8, 16, 16)];
    limitSymbol.image = clot_symbol_image(@"gauge.with.dots.needle.67percent");
    limitSymbol.imageScaling = NSImageScaleProportionallyUpOrDown;
    limitSymbol.accessibilityIdentifier = @"clot.pro.limit.symbol";
    [limitCard addSubview:limitSymbol];

    NSTextField *limitTitle = make_label(@"Charge Limit", 12.0, NSFontWeightSemibold, clot_text_secondary_color());
    limitTitle.frame = NSMakeRect(32, 8, 160, 16);
    [limitCard addSubview:limitTitle];

    NSTextField *limitReadout = make_mono_label(@"80%", 17.0, NSFontWeightBold, clot_text_primary_color());
    limitReadout.alignment = NSTextAlignmentRight;
    limitReadout.frame = NSMakeRect(212, 4, 108, 22);
    limitReadout.accessibilityIdentifier = @"clot.pro.limit.readout";
    [limitCard addSubview:limitReadout];
    g_limit_readout = limitReadout;

    NSTextField *limitHint = make_label(@"Clamped to 80%", 10.0, NSFontWeightMedium, clot_amber_color());
    limitHint.frame = NSMakeRect(12, 26, 308, 13);
    limitHint.hidden = YES;
    [limitCard addSubview:limitHint];
    g_limit_hint = limitHint;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(12, 40, 308, 22)];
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
    slider.trackFillColor = clot_accent_color();
    slider.accessibilityIdentifier = @"clot.pro.limit.slider";
    [limitCard addSubview:slider];
    g_limit_slider = slider;

    for (int i = 0; i < 4; i++) {
        NSButton *button = make_button(@"80%", @selector(handlePreset:), NSControlSizeSmall);
        button.frame = NSMakeRect(12.0 + (CGFloat)i * 76.0, 72, 70, 22);
        button.tag = 80;
        button.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.preset.%d", i];
        [limitCard addSubview:button];
        g_preset_buttons[i] = button;
    }

    ClotCardView *sparkCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 444, 332, 104)];
    sparkCard.accessibilityIdentifier = @"clot.pro.spark.card";
    [root addSubview:sparkCard];

    NSTextField *sparkTitle = make_label(@"Live History", 11.5, NSFontWeightSemibold, clot_text_secondary_color());
    sparkTitle.frame = NSMakeRect(12, 8, 100, 16);
    [sparkCard addSubview:sparkTitle];

    NSSegmentedControl *sparkSeg = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(128, 6, 192, 22)];
    sparkSeg.segmentCount = 3;
    sparkSeg.trackingMode = NSSegmentSwitchTrackingSelectOne;
    sparkSeg.controlSize = NSControlSizeSmall;
    sparkSeg.font = clot_ui_font(10.0, NSFontWeightRegular, NO);
    sparkSeg.selectedSegmentBezelColor = clot_accent_color();
    NSArray<NSString *> *seriesTitles = @[@"Charge %", @"Power W", @"Temp °C"];
    for (int i = 0; i < 3; i++) {
        [sparkSeg setLabel:seriesTitles[(NSUInteger)i] forSegment:i];
        [sparkSeg setWidth:62.0 forSegment:i];
    }
    sparkSeg.selectedSegment = 0;
    sparkSeg.target = g_controller;
    sparkSeg.action = @selector(handleSparkSeriesChange:);
    sparkSeg.accessibilityIdentifier = @"clot.pro.spark.series";
    [sparkCard addSubview:sparkSeg];
    g_spark_segment = sparkSeg;

    ClotSparklineView *miniSpark = [[ClotSparklineView alloc] initWithFrame:NSMakeRect(12, 32, 308, 62)];
    miniSpark.accessibilityIdentifier = @"clot.pro.spark.chart";
    [sparkCard addSubview:miniSpark];
    g_mini_sparkline_view = miniSpark;

    ClotCardView *modeCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 554, 332, 168)];
    modeCard.accessibilityIdentifier = @"clot.pro.mode.card";
    [root addSubview:modeCard];
    g_mode_card = modeCard;

    NSTextField *headline = make_label(@"Idle", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    headline.frame = NSMakeRect(12, 8, 308, 18);
    headline.accessibilityIdentifier = @"clot.pro.mode.headline";
    [modeCard addSubview:headline];
    g_mode_headline = headline;

    NSTextField *badge = make_label(@"No active backend", 11.0, NSFontWeightMedium, clot_text_secondary_color());
    badge.frame = NSMakeRect(12, 27, 308, 16);
    badge.accessibilityIdentifier = @"clot.pro.backend.badge";
    [modeCard addSubview:badge];
    g_backend_badge = badge;

    NSTextField *mismatch = make_wrapping_label(@"", 10.0, NSFontWeightMedium, clot_amber_color());
    mismatch.frame = NSMakeRect(12, 48, 308, 30);
    mismatch.hidden = YES;
    mismatch.accessibilityIdentifier = @"clot.pro.mismatch.banner";
    [modeCard addSubview:mismatch];
    g_mismatch_banner = mismatch;

    NSTextField *controlBanner = make_wrapping_label(@"", 10.0, NSFontWeightMedium, clot_text_primary_color());
    controlBanner.frame = NSMakeRect(12, 48, 308, 20);
    controlBanner.hidden = YES;
    controlBanner.accessibilityIdentifier = @"clot.pro.control.banner";
    [modeCard addSubview:controlBanner];
    g_control_banner = controlBanner;

    NSButton *controlButton = make_button(@"Enable Charge Control", @selector(handleControlAction:), NSControlSizeSmall);
    controlButton.frame = NSMakeRect(12, 48, 190, 24);
    controlButton.hidden = YES;
    controlButton.accessibilityIdentifier = @"clot.pro.control.action";
    [modeCard addSubview:controlButton];
    g_control_action_button = controlButton;

#if CLOT_PRO
    NSTextField *helperBanner = make_wrapping_label(@"", 9.5, NSFontWeightMedium, clot_text_secondary_color());
    helperBanner.frame = NSMakeRect(12, 48, 188, 36);
    helperBanner.hidden = YES;
    helperBanner.accessibilityIdentifier = @"clot.pro.helper.banner";
    [modeCard addSubview:helperBanner];
    g_helper_banner = helperBanner;

    NSButton *helperButton = make_button(@"Open Settings…", @selector(handleSettingsButton:), NSControlSizeSmall);
    helperButton.frame = NSMakeRect(204, 54, 116, 24);
    apply_button_title_font(helperButton, @"Open Settings…", 10.5, NO);
    helperButton.tag = 5;
    helperButton.hidden = YES;
    helperButton.accessibilityIdentifier = @"clot.pro.helper.settings";
    [modeCard addSubview:helperButton];
    g_helper_banner_button = helperButton;
#endif

    CGFloat footerY = 728.0;
    CGFloat footerH = 28.0;
    CGFloat footerWidths[4] = { 84.0, 94.0, 78.0, 58.0 };
    NSArray<NSString *> *footerTitles = @[@"Settings", @"Schedules", @"Refresh", @"Quit"];
    NSArray<NSString *> *footerSymbols = @[@"gearshape", @"calendar", @"arrow.clockwise", @"power"];
    SEL footerActions[4] = { @selector(handleSettingsButton:), @selector(handleSettingsButton:),
                             @selector(handleRefresh:), @selector(handleQuit:) };
    NSInteger footerTags[4] = { 0, 3, 0, 0 };
    NSButton *__strong *footerTargets[4] = { &g_footer_settings_button, &g_footer_schedules_button,
                                             &g_refresh_button, &g_quit_button };
    CGFloat footerX = 14.0;
    for (int i = 0; i < 4; i++) {
        NSButton *button = make_button(footerTitles[(NSUInteger)i], footerActions[i], NSControlSizeSmall);
        button.frame = NSMakeRect(footerX, footerY, footerWidths[i], footerH);
        button.tag = footerTags[i];
        button.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.footer.%d", i];
        apply_button_title_font(button, footerTitles[(NSUInteger)i], 10.0, NO);
        apply_button_symbol(button, footerSymbols[(NSUInteger)i]);
        NSString *keyEquiv = nil;
        if (i == 0) keyEquiv = @",";
        else if (i == 2) keyEquiv = @"r";
        else if (i == 3) keyEquiv = @"q";
        if (keyEquiv != nil) {
            button.keyEquivalent = keyEquiv;
            button.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        }
        [root addSubview:button];
        *footerTargets[i] = button;
        footerX += footerWidths[i] + 6.0;
    }

    NSViewController *vc = [[NSViewController alloc] init];
    vc.view = root;
    NSPopover *pop = [[NSPopover alloc] init];
    pop.behavior = NSPopoverBehaviorTransient;
    pop.contentSize = NSMakeSize(kPopoverWidth, kPopoverHeight);
    pop.contentViewController = vc;
    pop.delegate = g_controller;
    g_popover = pop;
    g_popover_vc = vc;
    g_popover_root = root;
    layoutQuickActionButtons();
    layoutPopoverModeCardAndFooter();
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

    NSTextField *titleLabel = make_label(title, 12.0, NSFontWeightMedium, clot_text_primary_color());
    titleLabel.frame = NSMakeRect(0, 1, frame.size.width - 64, 16);
    [row addSubview:titleLabel];

    if (detail != nil) {
        NSTextField *detailLabel = make_wrapping_label(detail, 10.0, NSFontWeightRegular, clot_text_secondary_color());
        detailLabel.frame = NSMakeRect(0, 18, frame.size.width - 64, 24);
        [row addSubview:detailLabel];
    }

    NSSwitch *control = make_switch(0, action);
    control.frame = NSMakeRect(frame.size.width - 44, 10, 38, 22);
    [row addSubview:control];
    if (switchOut != NULL) *switchOut = control;
    return row;
}

static void buildTabGeneral(NSView *tab) {
    ClotCardView *limitCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 84)];
    limitCard.accessibilityIdentifier = @"clot.pro.settings.limit.card";
    [tab addSubview:limitCard];

    NSTextField *section = make_label(@"Charge Limit", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    section.frame = NSMakeRect(14, 12, 240, 18);
    [limitCard addSubview:section];

    NSTextField *readout = make_mono_label(@"80%", 17.0, NSFontWeightBold, clot_text_primary_color());
    readout.alignment = NSTextAlignmentRight;
    readout.frame = NSMakeRect(398, 8, 120, 22);
    readout.accessibilityIdentifier = @"clot.pro.settings.limit.readout";
    [limitCard addSubview:readout];
    g_settings_limit_readout = readout;

    NSTextField *hint = make_label(@"Clamped to 80%", 10.0, NSFontWeightMedium, clot_amber_color());
    hint.frame = NSMakeRect(14, 32, 504, 14);
    hint.hidden = YES;
    [limitCard addSubview:hint];
    g_settings_limit_hint = hint;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(14, 48, 504, 24)];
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
    slider.trackFillColor = clot_accent_color();
    slider.accessibilityIdentifier = @"clot.pro.settings.limit.slider";
    [limitCard addSubview:slider];
    g_settings_limit_slider = slider;

    BOOL pro = g_is_pro;
    CGFloat prefsH = pro ? 286.0 : 194.0;
    ClotCardView *prefsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 96, 532, prefsH)];
    prefsCard.accessibilityIdentifier = @"clot.pro.settings.preferences.card";
    [tab addSubview:prefsCard];

    CGFloat rowY = 8.0;
    const CGFloat rowH = 42.0;
    const CGFloat rowGap = 3.0;
    const CGFloat rowX = 14.0;
    const CGFloat rowW = 504.0;

    // Allow limits below 80% (Pro only).
    NSView *allowRow = make_row_container(NSMakeRect(rowX, pro ? rowY : 8.0, rowW, rowH),
                                          @"Allow limits below 80%",
                                          @"Unlocks 20–100% when Clot Pro and a verified sub-80 backend are active.",
                                          &g_allow_below_switch,
                                          @selector(handleAllowBelow80:));
    allowRow.accessibilityIdentifier = @"clot.pro.settings.allow_below.row";
    allowRow.hidden = !pro;
    [prefsCard addSubview:allowRow];
    g_allow_below_row = allowRow;
    if (pro) rowY += rowH + rowGap;

    ClotFlippedView *launchRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(rowX, rowY, rowW, rowH)];
    launchRow.autoresizingMask = NSViewWidthSizable;
    launchRow.accessibilityIdentifier = @"clot.pro.settings.launch_login.row";
    NSTextField *launchTitle = make_label(@"Launch at Login", 12.0, NSFontWeightMedium, clot_text_primary_color());
    launchTitle.frame = NSMakeRect(0, 1, 440, 16);
    [launchRow addSubview:launchTitle];
    NSTextField *launchStatus = make_label(@"Status: Not registered", 10.0, NSFontWeightRegular, clot_text_secondary_color());
    launchStatus.frame = NSMakeRect(0, 18, 440, 14);
    launchStatus.accessibilityIdentifier = @"clot.pro.settings.launch_login.status";
    [launchRow addSubview:launchStatus];
    g_launch_login_status_label = launchStatus;
    NSTextField *loginFeedback = make_label(@"", 9.0, NSFontWeightMedium, clot_text_secondary_color());
    loginFeedback.frame = NSMakeRect(0, 31, 440, 11);
    loginFeedback.hidden = YES;
    loginFeedback.accessibilityIdentifier = @"clot.pro.login.feedback";
    [launchRow addSubview:loginFeedback];
    g_login_feedback_label = loginFeedback;
    NSSwitch *launchSwitch = make_switch(0, @selector(handleLaunchAtLogin:));
    launchSwitch.frame = NSMakeRect(460, 10, 38, 22);
    launchSwitch.accessibilityIdentifier = @"clot.pro.settings.launch_login.switch";
    [launchRow addSubview:launchSwitch];
    g_launch_login_switch = launchSwitch;
    [prefsCard addSubview:launchRow];
    g_launch_login_row = launchRow;
    rowY += rowH + rowGap;

    ClotFlippedView *menubarRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(rowX, rowY, rowW, rowH)];
    menubarRow.autoresizingMask = NSViewWidthSizable;
    menubarRow.accessibilityIdentifier = @"clot.pro.settings.menubar.row";
    NSTextField *menubarTitle = make_label(@"Menu Bar Display", 12.0, NSFontWeightMedium, clot_text_primary_color());
    menubarTitle.frame = NSMakeRect(0, 1, 220, 16);
    [menubarRow addSubview:menubarTitle];
    NSTextField *menubarDetail = make_label(@"Choose what the status item shows.", 10.0, NSFontWeightRegular, clot_text_secondary_color());
    menubarDetail.frame = NSMakeRect(0, 18, 220, 14);
    [menubarRow addSubview:menubarDetail];
    NSPopUpButton *menubarPopup = make_popup(@[@"Icon + %", @"Icon Only", @"% Only", @"Icon + % + Watts", @"Icon + % + Temp"],
                                             @[@0, @1, @2, @3, @4],
                                             @selector(handleMenubarStyle:));
    menubarPopup.frame = NSMakeRect(230, 8, 274, 26);
    menubarPopup.accessibilityIdentifier = @"clot.pro.settings.menubar.popup";
    [menubarRow addSubview:menubarPopup];
    g_menubar_popup = menubarPopup;
    [prefsCard addSubview:menubarRow];
    g_menubar_row = menubarRow;
    rowY += rowH + rowGap;

    ClotFlippedView *appearanceRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(rowX, rowY, rowW, rowH)];
    appearanceRow.autoresizingMask = NSViewWidthSizable;
    appearanceRow.accessibilityIdentifier = @"clot.pro.settings.appearance.row";
    NSTextField *appearanceTitle = make_label(@"Appearance", 12.0, NSFontWeightMedium, clot_text_primary_color());
    appearanceTitle.frame = NSMakeRect(0, 1, 220, 16);
    [appearanceRow addSubview:appearanceTitle];
    NSTextField *appearanceDetail = make_label(@"Override the system appearance.", 10.0, NSFontWeightRegular, clot_text_secondary_color());
    appearanceDetail.frame = NSMakeRect(0, 18, 220, 14);
    [appearanceRow addSubview:appearanceDetail];
    NSPopUpButton *appearancePopup = make_popup(@[@"System", @"Light", @"Dark"],
                                                @[@0, @1, @2],
                                                @selector(handleAppearance:));
    appearancePopup.frame = NSMakeRect(230, 8, 274, 26);
    appearancePopup.accessibilityIdentifier = @"clot.pro.settings.appearance.popup";
    [appearanceRow addSubview:appearancePopup];
    g_appearance_popup = appearancePopup;
    [prefsCard addSubview:appearanceRow];
    rowY += rowH + rowGap;

    NSView *keepAwakeRow = make_row_container(NSMakeRect(rowX, rowY, rowW, rowH),
                                              @"Keep Awake until Limit",
                                              @"Prevents idle sleep while charging to the saved limit.",
                                              &g_keep_awake_switch,
                                              @selector(handleKeepAwake:));
    keepAwakeRow.accessibilityIdentifier = @"clot.pro.settings.keep_awake.row";
    [prefsCard addSubview:keepAwakeRow];
    g_keep_awake_row = keepAwakeRow;
    if (pro) rowY += rowH + rowGap;

    NSView *stopSleepRow = make_row_container(NSMakeRect(rowX, pro ? rowY : 8.0, rowW, rowH),
                                              @"Stop Charging When Sleeping",
                                              @"Pauses charging when the Mac goes to sleep (Clot Pro).",
                                              &g_stop_sleep_switch,
                                              @selector(handleStopOnSleep:));
    stopSleepRow.accessibilityIdentifier = @"clot.pro.settings.stop_sleep.row";
    stopSleepRow.hidden = !pro;
    [prefsCard addSubview:stopSleepRow];
    g_stop_sleep_row = stopSleepRow;

    CGFloat notifyY = 96.0 + prefsH + 10.0;
    CGFloat notifyH = pro ? 208.0 : 160.0;
    ClotCardView *notifyCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, notifyY, 532, notifyH)];
    notifyCard.accessibilityIdentifier = @"clot.pro.settings.notify.card";
    [tab addSubview:notifyCard];

    NSTextField *notifyTitle = make_label(@"Notifications", 12.5, NSFontWeightMedium, clot_text_primary_color());
    notifyTitle.frame = NSMakeRect(14, 10, 300, 18);
    [notifyCard addSubview:notifyTitle];
    NSTextField *notifyStatus = make_label(@"Authorization: Unknown", 10.5, NSFontWeightRegular, clot_text_secondary_color());
    notifyStatus.frame = NSMakeRect(14, 30, 300, 16);
    notifyStatus.accessibilityIdentifier = @"clot.pro.settings.notify.status";
    [notifyCard addSubview:notifyStatus];
    g_notify_status_label = notifyStatus;
    NSSwitch *notifySwitch = make_switch(0, @selector(handleNotificationsToggle:));
    notifySwitch.frame = NSMakeRect(480, 10, 38, 22);
    notifySwitch.accessibilityIdentifier = @"clot.pro.settings.notify.switch";
    [notifyCard addSubview:notifySwitch];
    g_notify_switch = notifySwitch;

    NSArray<NSString *> *notifyTitles = @[
        @"Heat Protection", @"Calibration", @"Discharge Reached", @"Safety & Recovery",
        @"Low Battery", @"Limit Reached", @"High Temperature"
    ];
    for (int i = 0; i < 7; i++) {
        CGFloat x = 14.0;
        CGFloat y = 54.0;
        if (pro) {
            x = (i % 2 == 0) ? 14.0 : 266.0;
            y = 54.0 + (CGFloat)(i / 2) * 24.0;
        } else if (i == 4) {
            x = 14.0; y = 54.0;
        } else if (i == 5) {
            x = 266.0; y = 54.0;
        } else if (i == 6) {
            x = 14.0; y = 78.0;
        } else if (i == 3) {
            x = 266.0; y = 78.0;
        } else {
            x = 14.0; y = 126.0;
        }
        NSButton *box = make_checkbox(notifyTitles[(NSUInteger)i], 0, @selector(handleNotifyCheckbox:));
        box.frame = NSMakeRect(x, y, 240, 20);
        box.tag = 1 << i;
        box.hidden = !pro && i < 3;
        box.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.settings.notify.mask.%d", i];
        [notifyCard addSubview:box];
        g_notify_checkboxes[i] = box;
    }

    CGFloat thresholdLabelY = pro ? 156.0 : 108.0;
    CGFloat thresholdPopupY = thresholdLabelY + 16.0;
    NSTextField *lowThresholdLabel = make_label(@"Low Battery Threshold", 10.5, NSFontWeightMedium, clot_text_secondary_color());
    lowThresholdLabel.frame = NSMakeRect(14, thresholdLabelY, 220, 14);
    [notifyCard addSubview:lowThresholdLabel];
    NSPopUpButton *lowThresholdPopup = make_popup(
        @[@"10%", @"15%", @"20%", @"25%", @"30%", @"35%", @"40%"],
        @[@10, @15, @20, @25, @30, @35, @40],
        @selector(handleLowBatteryThreshold:));
    lowThresholdPopup.frame = NSMakeRect(14, thresholdPopupY, 220, 26);
    lowThresholdPopup.accessibilityIdentifier = @"clot.pro.settings.notify.low_threshold";
    [notifyCard addSubview:lowThresholdPopup];
    g_low_battery_popup = lowThresholdPopup;

    NSTextField *highTempLabel = make_label(@"High Temp Alert", 10.5, NSFontWeightMedium, clot_text_secondary_color());
    highTempLabel.frame = NSMakeRect(266, thresholdLabelY, 220, 14);
    [notifyCard addSubview:highTempLabel];
    NSArray<NSString *> *highTempTitles = @[
        @"30°C", @"31°C", @"32°C", @"33°C", @"34°C", @"35°C", @"36°C", @"37°C",
        @"38°C", @"39°C", @"40°C", @"41°C", @"42°C", @"43°C", @"44°C", @"45°C"
    ];
    NSArray<NSNumber *> *highTempTags = @[
        @30, @31, @32, @33, @34, @35, @36, @37,
        @38, @39, @40, @41, @42, @43, @44, @45
    ];
    NSPopUpButton *highTempPopup = make_popup(highTempTitles, highTempTags,
                                              @selector(handleHighTempAlert:));
    highTempPopup.frame = NSMakeRect(266, thresholdPopupY, 220, 26);
    highTempPopup.accessibilityIdentifier = @"clot.pro.settings.notify.high_temp";
    [notifyCard addSubview:highTempPopup];
    g_high_temp_popup = highTempPopup;
}

static void buildTabProtection(NSView *tab) {
    ClotCardView *sailingCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 132)];
    sailingCard.accessibilityIdentifier = @"clot.pro.settings.sailing.card";
    [tab addSubview:sailingCard];

    NSTextField *sailingTitle = make_label(@"Sailing Mode", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    sailingTitle.frame = NSMakeRect(14, 10, 300, 18);
    [sailingCard addSubview:sailingTitle];

    NSTextField *sailingLabel = make_label(@"Enable Sailing", 12.0, NSFontWeightMedium, clot_text_primary_color());
    sailingLabel.frame = NSMakeRect(14, 34, 380, 18);
    [sailingCard addSubview:sailingLabel];
    NSSwitch *sailingSwitch = make_switch(0, @selector(handleSailingSwitch:));
    sailingSwitch.frame = NSMakeRect(480, 30, 38, 22);
    sailingSwitch.accessibilityIdentifier = @"clot.pro.settings.sailing.switch";
    [sailingCard addSubview:sailingSwitch];
    g_sailing_switch = sailingSwitch;

    NSTextField *deltaLabel = make_label(@"Sailing Delta", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    deltaLabel.frame = NSMakeRect(14, 62, 220, 16);
    [sailingCard addSubview:deltaLabel];
    NSTextField *deltaReadout = make_mono_label(@"5%", 12.0, NSFontWeightSemibold, clot_text_primary_color());
    deltaReadout.alignment = NSTextAlignmentRight;
    deltaReadout.frame = NSMakeRect(398, 58, 120, 18);
    [sailingCard addSubview:deltaReadout];
    g_sailing_delta_readout = deltaReadout;

    NSSlider *deltaSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(14, 78, 504, 24)];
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
    style_slider(deltaSlider);
    deltaSlider.accessibilityIdentifier = @"clot.pro.settings.sailing.delta";
    [sailingCard addSubview:deltaSlider];
    g_sailing_delta_slider = deltaSlider;

    NSTextField *lowerLabel = make_label(@"Resume at 75%", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    lowerLabel.frame = NSMakeRect(14, 106, 504, 16);
    [sailingCard addSubview:lowerLabel];
    g_sailing_lower_label = lowerLabel;

    ClotCardView *autoCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 142, 532, 112)];
    autoCard.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.row";
    autoCard.hidden = !g_is_pro;
    [tab addSubview:autoCard];
    g_auto_discharge_row = autoCard;

    NSTextField *autoTitle = make_label(@"Automatic Discharge (Pro)", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    autoTitle.frame = NSMakeRect(14, 10, 300, 18);
    [autoCard addSubview:autoTitle];

    NSTextField *autoLabel = make_label(@"Discharge above limit", 12.0, NSFontWeightMedium, clot_text_primary_color());
    autoLabel.frame = NSMakeRect(14, 32, 380, 18);
    [autoCard addSubview:autoLabel];
    NSSwitch *autoSwitch = make_switch(0, @selector(handleAutoDischargeSwitch:));
    autoSwitch.frame = NSMakeRect(480, 28, 38, 22);
    autoSwitch.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.switch";
    [autoCard addSubview:autoSwitch];
    g_auto_discharge_switch = autoSwitch;

    NSTextField *floorLabel = make_label(@"Discharge Floor", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    floorLabel.frame = NSMakeRect(14, 58, 220, 16);
    [autoCard addSubview:floorLabel];
    NSTextField *floorReadout = make_mono_label(@"20%", 12.0, NSFontWeightSemibold, clot_text_primary_color());
    floorReadout.alignment = NSTextAlignmentRight;
    floorReadout.frame = NSMakeRect(398, 54, 120, 18);
    [autoCard addSubview:floorReadout];
    g_discharge_floor_readout = floorReadout;

    NSSlider *floorSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(14, 72, 504, 24)];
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
    style_slider(floorSlider);
    floorSlider.accessibilityIdentifier = @"clot.pro.settings.discharge.floor";
    [autoCard addSubview:floorSlider];
    g_discharge_floor_slider = floorSlider;

    CGFloat heatY = g_is_pro ? 264.0 : 152.0;
    ClotCardView *heatCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, heatY, 532, 180)];
    heatCard.accessibilityIdentifier = @"clot.pro.settings.heat.card";
    [tab addSubview:heatCard];

    NSTextField *heatTitle = make_label(@"Heat Protection", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    heatTitle.frame = NSMakeRect(14, 10, 300, 18);
    [heatCard addSubview:heatTitle];

    NSTextField *heatLabel = make_label(@"Enable Heat Protection", 12.0, NSFontWeightMedium, clot_text_primary_color());
    heatLabel.frame = NSMakeRect(14, 34, 380, 18);
    [heatCard addSubview:heatLabel];
    NSSwitch *heatSwitch = make_switch(1, @selector(handleHeatSwitch:));
    heatSwitch.frame = NSMakeRect(480, 30, 38, 22);
    heatSwitch.accessibilityIdentifier = @"clot.pro.settings.heat.switch";
    [heatCard addSubview:heatSwitch];
    g_heat_switch = heatSwitch;

    NSTextField *tempLabel = make_label(@"Max Temperature", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    tempLabel.frame = NSMakeRect(14, 62, 220, 16);
    [heatCard addSubview:tempLabel];
    NSTextField *tempReadout = make_mono_label(@"35°C", 12.0, NSFontWeightSemibold, clot_text_primary_color());
    tempReadout.alignment = NSTextAlignmentRight;
    tempReadout.frame = NSMakeRect(398, 58, 120, 18);
    [heatCard addSubview:tempReadout];
    g_heat_temp_readout = tempReadout;

    NSSlider *tempSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(14, 78, 504, 24)];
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
    style_slider(tempSlider);
    tempSlider.accessibilityIdentifier = @"clot.pro.settings.heat.temp";
    [heatCard addSubview:tempSlider];
    g_heat_temp_slider = tempSlider;

    NSTextField *hystLabel = make_label(@"Cooldown Hysteresis", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    hystLabel.frame = NSMakeRect(14, 112, 240, 16);
    [heatCard addSubview:hystLabel];

    NSPopUpButton *hystPopup = make_popup(@[@"1 min", @"3 min", @"5 min (288s)", @"10 min", @"15 min"],
                                          @[@60, @180, @288, @600, @900],
                                          @selector(handleHeatHysteresis:));
    hystPopup.frame = NSMakeRect(340, 106, 178, 26);
    hystPopup.accessibilityIdentifier = @"clot.pro.settings.heat.hysteresis";
    [heatCard addSubview:hystPopup];
    g_heat_hysteresis_popup = hystPopup;

    NSTextField *detail = make_wrapping_label(@"Pauses charging when the battery exceeds the temperature limit.",
                                              10.5, NSFontWeightRegular, clot_text_secondary_color());
    detail.frame = NSMakeRect(14, 140, 504, 32);
    [heatCard addSubview:detail];
    g_heat_detail_label = detail;
}

static void buildTabCalibration(NSView *tab) {
    ClotFlippedView *basicNote = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    ClotCardView *basicCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 72, 532, 220)];
    [basicNote addSubview:basicCard];
    NSTextField *basicTitle = make_label(@"Automated Calibration requires Clot Pro", 15.0, NSFontWeightSemibold, clot_text_primary_color());
    basicTitle.alignment = NSTextAlignmentCenter;
    basicTitle.frame = NSMakeRect(20, 56, 492, 24);
    [basicCard addSubview:basicTitle];
    NSTextField *basicDetail = make_wrapping_label(@"Clot Basic remains an unprivileged charge limiter and never runs a full charge, discharge and hold calibration cycle.",
                                                   11.5, NSFontWeightRegular, clot_text_secondary_color());
    basicDetail.alignment = NSTextAlignmentCenter;
    basicDetail.frame = NSMakeRect(46, 96, 440, 72);
    [basicCard addSubview:basicDetail];
    [tab addSubview:basicNote];
    g_cal_basic_note = basicNote;

#if CLOT_PRO
    ClotFlippedView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    ClotCardView *stepsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 140)];
    [pro addSubview:stepsCard];
    NSTextField *title = make_label(@"Battery Calibration", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    title.frame = NSMakeRect(14, 10, 300, 18);
    [stepsCard addSubview:title];

    NSArray<NSString *> *stepTitles = @[@"1\nCharge 100%", @"2\nDischarge to reserve", @"3\nCharge 100%", @"4\nHold at 100%"];
    for (int i = 0; i < 4; i++) {
        ClotCardView *box = [[ClotCardView alloc] initWithFrame:NSMakeRect(14.0 + (CGFloat)i * 128.0, 36, 120, 58)];
        box.fillOverride = clot_panel_color();
        box.borderOverride = clot_border_color();
        box.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cal.step.%d", i];
        [stepsCard addSubview:box];
        g_cal_step_boxes[i] = box;
        NSTextField *label = make_wrapping_label(stepTitles[(NSUInteger)i], 10.0, NSFontWeightSemibold, clot_text_secondary_color());
        label.alignment = NSTextAlignmentCenter;
        label.frame = NSMakeRect(6, 8, 108, 42);
        [box addSubview:label];
        g_cal_step_labels[i] = label;
    }

    NSTextField *status = make_label(@"Calibration idle", 11.0, NSFontWeightMedium, clot_text_secondary_color());
    status.frame = NSMakeRect(14, 108, 504, 16);
    status.accessibilityIdentifier = @"clot.pro.cal.status";
    [stepsCard addSubview:status];
    g_cal_status_label = status;

    ClotCardView *configCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 150, 532, 120)];
    [pro addSubview:configCard];
    NSTextField *reserveLabel = make_label(@"Reserve", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    reserveLabel.frame = NSMakeRect(14, 12, 220, 16);
    [configCard addSubview:reserveLabel];
    NSPopUpButton *reservePopup = make_popup(@[@"15%", @"20%", @"25%"], @[@15, @20, @25], @selector(handleCalReserve:));
    reservePopup.frame = NSMakeRect(14, 32, 200, 26);
    reservePopup.accessibilityIdentifier = @"clot.pro.cal.reserve";
    [configCard addSubview:reservePopup];
    g_cal_reserve_popup = reservePopup;

    NSTextField *holdLabel = make_label(@"Hold Duration", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    holdLabel.frame = NSMakeRect(272, 12, 240, 16);
    [configCard addSubview:holdLabel];
    NSPopUpButton *holdPopup = make_popup(@[@"30 min", @"60 min", @"90 min", @"120 min"], @[@30, @60, @90, @120], @selector(handleCalHold:));
    holdPopup.frame = NSMakeRect(272, 32, 220, 26);
    holdPopup.accessibilityIdentifier = @"clot.pro.cal.hold";
    [configCard addSubview:holdPopup];
    g_cal_hold_popup = holdPopup;

    NSButton *toggle = make_button(@"Start Calibration", @selector(handleCalToggle:), NSControlSizeRegular);
    toggle.frame = NSMakeRect(14, 72, 190, 32);
    toggle.accessibilityIdentifier = @"clot.pro.cal.toggle";
    [configCard addSubview:toggle];
    g_cal_toggle_button = toggle;

    NSTextField *detail = make_wrapping_label(@"Calibration charges to 100%, discharges to the configured reserve, charges to 100% again, then holds for the selected duration.",
                                             10.5, NSFontWeightRegular, clot_text_secondary_color());
    detail.frame = NSMakeRect(0, 280, 532, 48);
    [pro addSubview:detail];

    [tab addSubview:pro];
    g_cal_pro_view = pro;
    pro.hidden = !g_is_pro;
#endif
    basicNote.hidden = g_is_pro;
}

static void buildTabSchedules(NSView *tab) {
    NSSegmentedControl *slots = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 532, 26)];
    slots.segmentCount = kScheduleSlotCount;
    slots.trackingMode = NSSegmentSwitchTrackingSelectOne;
    slots.controlSize = NSControlSizeSmall;
    slots.font = clot_ui_font(11.0, NSFontWeightRegular, NO);
    slots.selectedSegmentBezelColor = clot_accent_color();
    for (NSInteger i = 0; i < kScheduleSlotCount; i++) {
        [slots setLabel:[NSString stringWithFormat:@"%ld", (long)(i + 1)] forSegment:i];
        [slots setWidth:66.0 forSegment:i];
    }
    slots.selectedSegment = 0;
    slots.target = g_controller;
    slots.action = @selector(handleSlotChange:);
    slots.accessibilityIdentifier = @"clot.pro.schedule.slot";
    [tab addSubview:slots];
    g_slot_selector = slots;

    ClotCardView *summaryCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 34, 532, 146)];
    summaryCard.accessibilityIdentifier = @"clot.pro.schedule.summary.card";
    [tab addSubview:summaryCard];
    NSTextField *summary = make_wrapping_label(@"No enabled schedules.", 10.5, NSFontWeightRegular, clot_text_primary_color());
    summary.frame = NSMakeRect(10, 8, 512, 130);
    summary.accessibilityIdentifier = @"clot.pro.schedule.summary";
    [summaryCard addSubview:summary];
    g_schedule_summary = summary;

    ClotCardView *editorCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 188, 532, 200)];
    editorCard.accessibilityIdentifier = @"clot.pro.schedule.editor.card";
    [tab addSubview:editorCard];

    NSTextField *enabledLabel = make_label(@"Enabled", 12.5, NSFontWeightMedium, clot_text_primary_color());
    enabledLabel.frame = NSMakeRect(14, 12, 380, 18);
    [editorCard addSubview:enabledLabel];
    NSSwitch *enabledSwitch = make_switch(0, @selector(handleScheduleActionChange:));
    enabledSwitch.frame = NSMakeRect(480, 8, 38, 22);
    enabledSwitch.accessibilityIdentifier = @"clot.pro.schedule.enabled";
    [editorCard addSubview:enabledSwitch];
    g_schedule_enabled_switch = enabledSwitch;

    NSTextField *weekdayLabel = make_label(@"Weekday", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    weekdayLabel.frame = NSMakeRect(14, 42, 200, 16);
    [editorCard addSubview:weekdayLabel];
    NSPopUpButton *weekdayPopup = make_popup(@[@"Daily", @"Weekdays", @"Weekends", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", @"Sun"],
                                             @[@127, @31, @96, @1, @2, @4, @8, @16, @32, @64],
                                             @selector(handleScheduleActionChange:));
    weekdayPopup.frame = NSMakeRect(14, 60, 230, 26);
    weekdayPopup.accessibilityIdentifier = @"clot.pro.schedule.weekday";
    [editorCard addSubview:weekdayPopup];
    g_schedule_weekday_popup = weekdayPopup;

    NSTextField *hourLabel = make_label(@"Hour", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    hourLabel.frame = NSMakeRect(262, 42, 100, 16);
    [editorCard addSubview:hourLabel];
    NSMutableArray<NSString *> *hourTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *hourTags = [NSMutableArray array];
    for (int h = 0; h < 24; h++) {
        [hourTitles addObject:[NSString stringWithFormat:@"%02d", h]];
        [hourTags addObject:@(h)];
    }
    NSPopUpButton *hourPopup = make_popup(hourTitles, hourTags, @selector(handleScheduleActionChange:));
    hourPopup.frame = NSMakeRect(262, 60, 116, 26);
    hourPopup.accessibilityIdentifier = @"clot.pro.schedule.hour";
    [editorCard addSubview:hourPopup];
    g_schedule_hour_popup = hourPopup;

    NSTextField *minuteLabel = make_label(@"Minute", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    minuteLabel.frame = NSMakeRect(392, 42, 140, 16);
    [editorCard addSubview:minuteLabel];
    NSMutableArray<NSString *> *minuteTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *minuteTags = [NSMutableArray array];
    for (int m = 0; m < 60; m += 5) {
        [minuteTitles addObject:[NSString stringWithFormat:@"%02d", m]];
        [minuteTags addObject:@(m)];
    }
    NSPopUpButton *minutePopup = make_popup(minuteTitles, minuteTags, @selector(handleScheduleActionChange:));
    minutePopup.frame = NSMakeRect(392, 60, 126, 26);
    minutePopup.accessibilityIdentifier = @"clot.pro.schedule.minute";
    [editorCard addSubview:minutePopup];
    g_schedule_minute_popup = minutePopup;

    NSTextField *actionLabel = make_label(@"Action", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    actionLabel.frame = NSMakeRect(14, 96, 250, 16);
    [editorCard addSubview:actionLabel];

    NSMutableArray<NSString *> *actionTitles = [NSMutableArray arrayWithArray:@[@"Set Limit", @"Top Up to 100%"]];
    NSMutableArray<NSNumber *> *actionTags = [NSMutableArray arrayWithArray:@[@0, @1]];
    if (g_is_pro) {
        [actionTitles addObject:@"Discharge"];
        [actionTags addObject:@2];
    }
    [actionTitles addObjectsFromArray:@[@"Start Sailing", @"Disable Limit", @"Restore Limit"]];
    [actionTags addObjectsFromArray:@[@3, @4, @5]];
    NSPopUpButton *actionPopup = make_popup(actionTitles, actionTags, @selector(handleScheduleActionChange:));
    actionPopup.frame = NSMakeRect(14, 114, 270, 26);
    actionPopup.accessibilityIdentifier = @"clot.pro.schedule.action";
    [editorCard addSubview:actionPopup];
    g_schedule_action_popup = actionPopup;

    NSTextField *targetLabel = make_label(@"Target %", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    targetLabel.frame = NSMakeRect(290, 96, 100, 16);
    [editorCard addSubview:targetLabel];
    g_schedule_target_label = targetLabel;

    NSMutableArray<NSString *> *targetTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *targetTags = [NSMutableArray array];
    for (int value = 15; value <= 100; value += 5) {
        [targetTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [targetTags addObject:@(value)];
    }
    NSPopUpButton *targetPopup = make_popup(targetTitles, targetTags, @selector(handleScheduleActionChange:));
    targetPopup.frame = NSMakeRect(290, 114, 104, 26);
    targetPopup.accessibilityIdentifier = @"clot.pro.schedule.target";
    [editorCard addSubview:targetPopup];
    g_schedule_target_popup = targetPopup;

    NSTextField *upperLabel = make_label(@"Upper %", 11.0, NSFontWeightRegular, clot_text_secondary_color());
    upperLabel.frame = NSMakeRect(410, 96, 108, 16);
    [editorCard addSubview:upperLabel];
    g_schedule_upper_label = upperLabel;

    NSMutableArray<NSString *> *upperTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *upperTags = [NSMutableArray array];
    for (int value = 50; value <= 100; value += 5) {
        [upperTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [upperTags addObject:@(value)];
    }
    NSPopUpButton *upperPopup = make_popup(upperTitles, upperTags, @selector(handleScheduleActionChange:));
    upperPopup.frame = NSMakeRect(410, 114, 108, 26);
    upperPopup.accessibilityIdentifier = @"clot.pro.schedule.upper";
    [editorCard addSubview:upperPopup];
    g_schedule_upper_popup = upperPopup;

    NSButton *save = make_button(@"Save Schedule", @selector(handleScheduleSave:), NSControlSizeRegular);
    save.frame = NSMakeRect(14, 154, 170, 32);
    save.accessibilityIdentifier = @"clot.pro.schedule.save";
    [editorCard addSubview:save];
    g_schedule_save_button = save;

    NSTextField *scheduleError = make_wrapping_label(@"", 10.5, NSFontWeightRegular, clot_alert_text_color());
    scheduleError.frame = NSMakeRect(196, 154, 322, 32);
    scheduleError.hidden = YES;
    scheduleError.accessibilityIdentifier = @"clot.pro.schedule.error";
    [editorCard addSubview:scheduleError];
    g_schedule_error_label = scheduleError;

    NSTextField *info = make_wrapping_label(@"Schedules run in local time using up to eight weekly slots. Changes are applied by the Clot Pro runtime when you save.",
                                            10.5, NSFontWeightRegular, clot_text_secondary_color());
    info.frame = NSMakeRect(0, 396, 532, 40);
    [tab addSubview:info];

    update_schedule_arg_controls();
}

static ClotCardView *make_stat_card(NSRect frame, NSString *caption, NSString *identifier,
                                    NSTextField *__strong *valueOut) {
    ClotCardView *card = [[ClotCardView alloc] initWithFrame:frame];
    card.accessibilityIdentifier = identifier;
    NSTextField *captionLabel = make_label(caption, 9.5, NSFontWeightMedium, clot_text_secondary_color());
    captionLabel.frame = NSMakeRect(10, 8, 150, 12);
    [card addSubview:captionLabel];
    NSTextField *value = make_mono_label(@"—", 14.0, NSFontWeightSemibold, clot_text_primary_color());
    value.frame = NSMakeRect(10, 24, 150, 24);
    value.accessibilityIdentifier = [identifier stringByAppendingString:@".value"];
    [card addSubview:value];
    if (valueOut != NULL) *valueOut = value;
    return card;
}

static void buildTabHistory(NSView *tab) {
    NSTextField *title = make_label(@"History & Charts", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    title.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:title];

    NSSegmentedControl *series = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(300, 0, 232, 24)];
    series.segmentCount = 3;
    series.trackingMode = NSSegmentSwitchTrackingSelectOne;
    series.controlSize = NSControlSizeSmall;
    series.font = clot_ui_font(10.5, NSFontWeightRegular, NO);
    series.selectedSegmentBezelColor = clot_accent_color();
    NSArray<NSString *> *seriesTitles = @[@"Charge %", @"Power W", @"Temp °C"];
    for (int i = 0; i < 3; i++) {
        [series setLabel:seriesTitles[(NSUInteger)i] forSegment:i];
        [series setWidth:74.0 forSegment:i];
    }
    series.selectedSegment = 0;
    series.target = g_controller;
    series.action = @selector(handleHistorySeriesChange:);
    series.accessibilityIdentifier = @"clot.pro.history.series";
    [tab addSubview:series];
    g_history_segment = series;

    ClotCardView *chartCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 32, 532, 160)];
    chartCard.accessibilityIdentifier = @"clot.pro.history.chart.card";
    [tab addSubview:chartCard];
    ClotSparklineView *chart = [[ClotSparklineView alloc] initWithFrame:NSMakeRect(12, 12, 508, 136)];
    chart.accessibilityIdentifier = @"clot.pro.history.chart";
    [chartCard addSubview:chart];
    g_history_chart_view = chart;

    CGFloat cardW = (532.0 - 20.0) / 3.0;
    CGFloat row1Y = 202.0;
    CGFloat row2Y = 274.0;
    CGFloat cardH = 62.0;

    ClotCardView *samplesCard = make_stat_card(NSMakeRect(0, row1Y, cardW, cardH),
                                               @"Samples", @"clot.pro.history.samples", &g_hist_samples_label);
    [tab addSubview:samplesCard];
    ClotCardView *socCard = make_stat_card(NSMakeRect(cardW + 10.0, row1Y, cardW, cardH),
                                           @"Min / Avg / Max %", @"clot.pro.history.soc", &g_hist_soc_label);
    [tab addSubview:socCard];
    ClotCardView *tempCard = make_stat_card(NSMakeRect((cardW + 10.0) * 2.0, row1Y, cardW, cardH),
                                            @"Peak Temp", @"clot.pro.history.temp", &g_hist_temp_label);
    [tab addSubview:tempCard];
    ClotCardView *systemCard = make_stat_card(NSMakeRect(0, row2Y, cardW, cardH),
                                              @"Avg System Load", @"clot.pro.history.system", &g_hist_system_label);
    [tab addSubview:systemCard];
    ClotCardView *geCard = make_stat_card(NSMakeRect(cardW + 10.0, row2Y, cardW, cardH),
                                          @"Time ≥ 80%", @"clot.pro.history.ge80", &g_hist_ge80_label);
    [tab addSubview:geCard];
    ClotCardView *etaCard = make_stat_card(NSMakeRect((cardW + 10.0) * 2.0, row2Y, cardW, cardH),
                                           @"ETA", @"clot.pro.history.eta", &g_hist_eta_label);
    if (g_hist_eta_label != nil) {
        g_hist_eta_label.font = clot_ui_font(11.5, NSFontWeightSemibold, YES);
    }
    [tab addSubview:etaCard];

    NSButton *exportButton = make_button(@"Export CSV…", @selector(handleExportHistoryCSV:), NSControlSizeRegular);
    exportButton.frame = NSMakeRect(0, 346, 180, 30);
    exportButton.accessibilityIdentifier = @"clot.pro.history.export";
    apply_button_symbol(exportButton, @"square.and.arrow.up");
    [tab addSubview:exportButton];
    g_export_button = exportButton;

    NSButton *clearButton = make_button(@"Clear History", @selector(handleClearHistory:), NSControlSizeRegular);
    clearButton.frame = NSMakeRect(192, 346, 160, 30);
    clearButton.accessibilityIdentifier = @"clot.pro.history.clear";
    [tab addSubview:clearButton];
    g_clear_button = clearButton;

    NSTextField *status = make_wrapping_label(@"Local history only", 10.5,
                                               NSFontWeightRegular, clot_text_secondary_color());
    status.alignment = NSTextAlignmentLeft;
    status.selectable = YES;
    status.frame = NSMakeRect(0, 382, 532, 40);
    status.accessibilityIdentifier = @"clot.pro.history.feedback";
    [tab addSubview:status];
    g_export_feedback_label = status;

    NSTextField *info = make_wrapping_label(@"Battery history is recorded locally on this Mac. Export writes a UTF-8 CSV using the system save panel.",
                                            10.5, NSFontWeightRegular, clot_text_secondary_color());
    info.frame = NSMakeRect(0, 426, 532, 30);
    [tab addSubview:info];
}

static void buildTabHardware(NSView *tab) {
    ClotFlippedView *basic = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    ClotCardView *basicCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 150)];
    [basic addSubview:basicCard];
    NSTextField *summary = make_wrapping_label(@"Clot Basic — Unprivileged PowerUI, no service",
                                               15.0, NSFontWeightSemibold, clot_text_primary_color());
    summary.frame = NSMakeRect(20, 22, 492, 30);
    summary.accessibilityIdentifier = @"clot.pro.basic.summary";
    [basicCard addSubview:summary];
    g_basic_edition_summary = summary;
    NSTextField *detail = make_wrapping_label(@"Basic runs unprivileged and uses only PowerUI controls. Advanced hardware controls and automated calibration live in Clot Pro.",
                                              11.5, NSFontWeightRegular, clot_text_secondary_color());
    detail.frame = NSMakeRect(20, 62, 492, 68);
    [basicCard addSubview:detail];

    ClotCardView *localCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 162, 532, 150)];
    [basic addSubview:localCard];
    NSTextField *localTitle = make_label(@"Safety & About", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    localTitle.frame = NSMakeRect(20, 18, 492, 20);
    [localCard addSubview:localTitle];
    NSTextField *localDetail = make_wrapping_label(@"Local-only and zero-telemetry: Clot never sends battery data off this Mac, never uses the network, and only changes charging when you explicitly ask it to.",
                                                   11.5, NSFontWeightRegular, clot_text_secondary_color());
    localDetail.frame = NSMakeRect(20, 46, 492, 80);
    [localCard addSubview:localDetail];
    [tab addSubview:basic];
    g_hardware_basic_view = basic;

#if CLOT_PRO
    ClotFlippedView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];

    ClotCardView *helperCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 120)];
    [pro addSubview:helperCard];
    NSTextField *helperTitle = make_label(@"Clot Pro Helper", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    helperTitle.frame = NSMakeRect(14, 10, 300, 18);
    [helperCard addSubview:helperTitle];

    NSTextField *helperStatus = make_label(@"Helper not installed", 12.0, NSFontWeightMedium, clot_text_primary_color());
    helperStatus.frame = NSMakeRect(14, 30, 504, 18);
    helperStatus.accessibilityIdentifier = @"clot.pro.helper.status";
    [helperCard addSubview:helperStatus];
    g_helper_status_label = helperStatus;

    NSTextField *helperDetail = make_wrapping_label(@"", 10.5, NSFontWeightRegular, clot_text_secondary_color());
    helperDetail.frame = NSMakeRect(14, 50, 504, 28);
    helperDetail.accessibilityIdentifier = @"clot.pro.helper.detail";
    [helperCard addSubview:helperDetail];
    g_helper_detail_label = helperDetail;

    NSButton *helperPrimary = make_button(@"Install Helper…", @selector(handleHelperPrimary:), NSControlSizeRegular);
    helperPrimary.frame = NSMakeRect(14, 84, 170, 28);
    helperPrimary.accessibilityIdentifier = @"clot.pro.helper.primary";
    [helperCard addSubview:helperPrimary];
    g_helper_primary_button = helperPrimary;

    NSButton *loginItems = make_button(@"Open Login Items…", @selector(handleOpenLoginItems:), NSControlSizeSmall);
    loginItems.frame = NSMakeRect(192, 86, 160, 24);
    apply_button_title_font(loginItems, @"Open Login Items…", 10.5, NO);
    loginItems.accessibilityIdentifier = @"clot.pro.helper.login_items";
    [helperCard addSubview:loginItems];
    g_open_login_items_button = loginItems;

    ClotCardView *capsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 130, 532, 146)];
    [pro addSubview:capsCard];
    NSTextField *capsTitle = make_label(@"Hardware Capabilities", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    capsTitle.frame = NSMakeRect(14, 10, 300, 18);
    [capsCard addSubview:capsTitle];

    NSArray<NSString *> *capNames = @[@"PowerUI", @"GoldenGate SMC", @"Tahoe SMC", @"Preferences", @"MagSafe LED"];
    NSTextField *__strong *capTargets[5] = { &g_cap_powerui_label, &g_cap_goldengate_label,
                                             &g_cap_tahoe_label, &g_cap_preferences_label,
                                             &g_cap_led_label };
    for (int i = 0; i < 5; i++) {
        CGFloat y = 36.0 + (CGFloat)i * 20.0;
        NSTextField *name = make_label(capNames[(NSUInteger)i], 11.5, NSFontWeightMedium, clot_text_primary_color());
        name.frame = NSMakeRect(14, y, 260, 16);
        [capsCard addSubview:name];
        NSTextField *value = make_label(@"Not available", 11.5, NSFontWeightRegular, clot_text_secondary_color());
        value.alignment = NSTextAlignmentRight;
        value.frame = NSMakeRect(290, y, 228, 16);
        value.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cap.%d", i];
        [capsCard addSubview:value];
        *capTargets[i] = value;
    }

    ClotCardView *ledCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 286, 532, 78)];
    [pro addSubview:ledCard];
    NSTextField *ledTitle = make_label(@"MagSafe LED", 13.0, NSFontWeightSemibold, clot_text_primary_color());
    ledTitle.frame = NSMakeRect(14, 10, 300, 18);
    [ledCard addSubview:ledTitle];
    NSSegmentedControl *led = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 34, 504, 28)];
    led.segmentCount = 4;
    led.trackingMode = NSSegmentSwitchTrackingSelectOne;
    led.controlSize = NSControlSizeSmall;
    led.font = clot_ui_font(10.5, NSFontWeightRegular, NO);
    led.selectedSegmentBezelColor = clot_accent_color();
    NSArray<NSString *> *ledTitles = @[@"Auto", @"Green", @"Amber", @"Off"];
    for (int i = 0; i < 4; i++) {
        [led setLabel:ledTitles[(NSUInteger)i] forSegment:i];
        [led setWidth:122.0 forSegment:i];
    }
    led.selectedSegment = 0;
    led.target = g_controller;
    led.action = @selector(handleLedControl:);
    led.accessibilityIdentifier = @"clot.pro.hardware.led";
    [ledCard addSubview:led];
    g_led_control = led;

    ClotCardView *proLocalCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 374, 532, 72)];
    [pro addSubview:proLocalCard];
    NSTextField *proLocalTitle = make_label(@"Local-only, zero telemetry", 11.5, NSFontWeightSemibold, clot_text_primary_color());
    proLocalTitle.frame = NSMakeRect(14, 8, 504, 18);
    [proLocalCard addSubview:proLocalTitle];
    NSTextField *proLocalDetail = make_wrapping_label(@"No network access. Hardware backends are probed locally and all charging writes are explicit, audited and recoverable.",
                                                   10.5, NSFontWeightRegular, clot_text_secondary_color());
    proLocalDetail.frame = NSMakeRect(14, 28, 504, 34);
    [proLocalCard addSubview:proLocalDetail];

    [tab addSubview:pro];
    g_hardware_pro_view = pro;
    pro.hidden = !g_is_pro;
#endif
    basic.hidden = g_is_pro;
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
    window.backgroundColor = clot_canvas_color();

    ClotCanvasView *root = [[ClotCanvasView alloc] initWithFrame:NSMakeRect(0, 0, kSettingsWidth, kSettingsHeight)];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    window.contentView = root;

    NSSegmentedControl *tabs = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 12, 532, 28)];
    tabs.segmentCount = 6;
    tabs.trackingMode = NSSegmentSwitchTrackingSelectOne;
    tabs.controlSize = NSControlSizeSmall;
    tabs.font = clot_ui_font(10.5, NSFontWeightRegular, NO);
    tabs.selectedSegmentBezelColor = clot_accent_color();
    NSArray<NSString *> *tabTitles = @[@"General", @"Protection", @"Calibration", @"Schedules", @"History", @"Hardware"];
    for (int i = 0; i < 6; i++) {
        [tabs setLabel:tabTitles[(NSUInteger)i] forSegment:i];
        [tabs setWidth:88.0 forSegment:i];
    }
    tabs.selectedSegment = 0;
    tabs.target = g_controller;
    tabs.action = @selector(handleTabChange:);
    tabs.accessibilityIdentifier = @"clot.pro.settings.tabs";
    [root addSubview:tabs];
    g_tab_control = tabs;

    ClotHairlineView *tabRule = [[ClotHairlineView alloc] initWithFrame:NSMakeRect(14, 43, 532, 1)];
    [root addSubview:tabRule];

    NSView *container = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(14, 48, 532, kSettingsTabHeight)];
    container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:container];

    for (int i = 0; i < 6; i++) {
        NSView *tab = make_tab_view(NSMakeRect(0, 0, kSettingsTabWidth, kSettingsTabHeight));
        tab.hidden = i != 0;
        [container addSubview:tab];
        g_tab_views[i] = tab;
    }

    buildTabGeneral(g_tab_views[0]);
    buildTabProtection(g_tab_views[1]);
    buildTabCalibration(g_tab_views[2]);
    buildTabSchedules(g_tab_views[3]);
    buildTabHistory(g_tab_views[4]);
    buildTabHardware(g_tab_views[5]);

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
            frame.origin.x = roundf((float)(visible.origin.x + (visible.size.width - frame.size.width) / 2.0));
            frame.origin.y = roundf((float)(visible.origin.y + (visible.size.height - frame.size.height) / 2.0));
            [window setFrame:frame display:NO];
            return;
        }
    }
    [window setFrameOrigin:NSMakePoint(100.0, 100.0)];
}

static void apply_tab_visibility(void) {
    for (int i = 0; i < 6; i++) {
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
        NSInteger weekday = parts.weekday;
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
        .adapter_rated_w = -1,
        .full_mah = -1,
        .design_mah = -1,
        .hardware_soc = -1,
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
    g_prefs = (ClotPrefsState){
        .launch_at_login = 0,
        .login_status = 0,
        .menubar_style = 0,
        .notifications_enabled = 0,
        .notify_mask = g_is_pro ? 127 : 120,
        .notify_auth_status = -1,
    };
    g_appearance = 0;
    g_low_battery_threshold = 20;
    g_high_temp_alert_c = 38;
    g_hist_summary = (ClotHistorySummary){
        .sample_count = 0,
        .min_soc = -1,
        .max_soc = -1,
        .avg_soc = -1,
        .peak_temp_centi_c = INT32_MIN,
        .avg_system_mw = INT32_MIN,
        .pct_time_ge_80 = -1,
        .adapter_mw = -1,
        .eta_minutes = 0,
        .eta_kind = CLOT_UI_ETA_NONE,
    };
    g_hist_series_count = 0;
    memset(g_hist_series_soc, 0, sizeof(g_hist_series_soc));
    memset(g_hist_series_power_mw, 0, sizeof(g_hist_series_power_mw));
    memset(g_hist_series_temp_centi, 0, sizeof(g_hist_series_temp_centi));
    g_spark_series_kind = 0;
    g_schedule_draft_dirty = NO;
    g_login_feedback_text = nil;
    g_login_feedback_error = NO;
    g_history_persistence_text = @"Local history only";
    g_history_persistence_error = NO;
    g_export_feedback_text = nil;
    g_export_feedback_error = NO;
    g_recovery_feedback = nil;
#if CLOT_PRO
    g_helper_is_legacy = NO;
#endif
}

// ---------------------------------------------------------------------------
// Public API.
// ---------------------------------------------------------------------------

void clot_pro_ui_init(int32_t is_pro) {
    clot_pro_ui_teardown();
#if CLOT_PRO
    g_is_pro = is_pro != 0;
#else
    (void)is_pro;
    g_is_pro = NO;
#endif
    g_selected_tab = 0;
    g_selected_slot = 0;
    g_last_engine_limit = -1;
    g_engine_sailing_delta = -1;
    g_engine_allow_below = -1;
    g_engine_sailing_is_pro = NO;
    reset_state();
    g_controller = [[ClotProUIController alloc] init];
    clot_export_set_result_handler(pro_ui_export_result_handler, NULL);
    apply_app_appearance(CLOT_UI_APPEARANCE_SYSTEM);
}

void clot_pro_ui_teardown(void) {
    g_action_handler = NULL;
    g_schedule_handler = NULL;
    clot_export_set_result_handler(NULL, NULL);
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
    g_adapter_value = nil;
    g_system_value = nil;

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
#if CLOT_PRO
    g_helper_banner = nil;
    g_helper_banner_button = nil;
#endif
    g_mode_card = nil;

    g_footer_settings_button = nil;
    g_footer_schedules_button = nil;
    g_refresh_button = nil;
    g_quit_button = nil;

    g_battery_ring_view = nil;
    g_mini_sparkline_view = nil;
    g_spark_segment = nil;

    if (g_settings_window != nil) {
        [g_settings_window orderOut:nil];
        [g_settings_window close];
        g_settings_window = nil;
    }
    g_tab_control = nil;
    for (int i = 0; i < 6; i++) g_tab_views[i] = nil;

    g_settings_limit_readout = nil;
    g_settings_limit_hint = nil;
    g_settings_limit_slider = nil;
    g_allow_below_row = nil;
    g_allow_below_switch = nil;
    g_launch_login_row = nil;
    g_launch_login_switch = nil;
    g_launch_login_status_label = nil;
    g_login_feedback_label = nil;
    g_menubar_row = nil;
    g_menubar_popup = nil;
    g_keep_awake_row = nil;
    g_keep_awake_switch = nil;
    g_stop_sleep_row = nil;
    g_stop_sleep_switch = nil;
    g_notify_switch = nil;
    g_notify_status_label = nil;
    for (int i = 0; i < 7; i++) g_notify_checkboxes[i] = nil;
    g_low_battery_popup = nil;
    g_high_temp_popup = nil;
    g_appearance_popup = nil;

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
#if CLOT_PRO
    g_cal_pro_view = nil;
    for (int i = 0; i < 4; i++) {
        g_cal_step_boxes[i] = nil;
        g_cal_step_labels[i] = nil;
    }
    g_cal_status_label = nil;
    g_cal_reserve_popup = nil;
    g_cal_hold_popup = nil;
    g_cal_toggle_button = nil;
#endif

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

    g_history_segment = nil;
    g_history_chart_view = nil;
    g_hist_samples_label = nil;
    g_hist_soc_label = nil;
    g_hist_temp_label = nil;
    g_hist_system_label = nil;
    g_hist_ge80_label = nil;
    g_hist_eta_label = nil;
    g_export_button = nil;
    g_clear_button = nil;
    g_export_feedback_label = nil;

    g_hardware_basic_view = nil;
    g_basic_edition_summary = nil;
#if CLOT_PRO
    g_hardware_pro_view = nil;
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
#endif

    g_controller = nil;
    g_action_handler = NULL;
    g_schedule_handler = NULL;
    g_schedule_draft_dirty = NO;
#if CLOT_PRO
    g_helper_is_legacy = NO;
#endif
}

void clot_pro_ui_set_action_handler(ClotProUIActionFn fn) {
    g_action_handler = fn;
}

#if CLOT_PRO
void clot_pro_ui_set_helper_legacy(int32_t is_legacy) {
    g_helper_is_legacy = is_legacy != 0;
    refreshHelperCardUI();
}
#endif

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
    refreshAllUI();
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
    g_selected_tab = clamp_int(tab_index, 0, 5);
    apply_tab_visibility();
    refreshAllUI();
    // LSUIElement menu bar apps are usually inactive; activate before
    // ordering the Settings window so it opens above the focused app.
    if (NSApp != nil) {
        [NSApp activate];
    }
    [g_settings_window makeKeyAndOrderFront:nil];
    [g_settings_window orderFrontRegardless];
}

void clot_pro_ui_update_telemetry(int32_t soc, int32_t charging, int32_t external_power,
                                  int32_t stale, int32_t temp_centi_c, int32_t battery_mw,
                                  int32_t system_mw, int32_t health_pct, int32_t cycles) {
    g_tel.soc = soc;
    g_tel.charging = charging;
    g_tel.external_power = (external_power > 0)
        ? CLOT_UI_POWER_AC
        : ((external_power < 0) ? CLOT_UI_POWER_UNKNOWN : CLOT_UI_POWER_BATTERY);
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
    refreshHistoryUI();
    refreshRingUI();
}

void clot_pro_ui_update_telemetry_details(int32_t adapter_rated_w, int32_t full_mah,
                                          int32_t design_mah, int32_t hardware_soc) {
    g_tel.adapter_rated_w = (adapter_rated_w >= 1 && adapter_rated_w <= 1000)
        ? adapter_rated_w : -1;
    g_tel.full_mah = (full_mah >= 1 && full_mah <= 1000000) ? full_mah : -1;
    g_tel.design_mah = (design_mah >= 1 && design_mah <= 1000000) ? design_mah : -1;
    g_tel.hardware_soc = (hardware_soc >= 0 && hardware_soc <= 100) ? hardware_soc : -1;
    refreshTelemetryUI();
    refreshHistoryUI();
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
    g_last_engine_limit = g_eng.effective_limit;
    g_engine_sailing_delta = g_set.sailing_delta;
    g_engine_allow_below = g_set.allow_below_80;
    g_engine_sailing_is_pro = g_is_pro;

    refreshPowerStateUI();
    refreshLimitUI();
    refreshQuickActionsUI();
    refreshModeAndBackendUI();
    refreshCalibrationUI();
#if CLOT_PRO
    refreshHelperCardUI();
#endif
    refreshSettingsUI();
    refreshHistoryUI();
    refreshRingUI();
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
    refreshHistoryUI();
    refreshRingUI();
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

void clot_pro_ui_update_preferences_v2(int32_t launch_at_login, int32_t login_status,
                                       int32_t menubar_style, int32_t notifications_enabled,
                                       int32_t notify_mask, int32_t notify_auth_status) {
    g_prefs.launch_at_login = launch_at_login != 0 ? 1 : 0;
    g_prefs.login_status = login_status;
    g_prefs.menubar_style = clamp_int(menubar_style, 0, 4);
    g_prefs.notifications_enabled = notifications_enabled != 0 ? 1 : 0;
    int32_t effective_mask = clamp_int(notify_mask, 0, 127);
    if (!g_is_pro) {
        effective_mask &= (CLOT_UI_NOTIFY_RECOVERY | CLOT_UI_NOTIFY_LOW_BATTERY |
                           CLOT_UI_NOTIFY_LIMIT_REACHED | CLOT_UI_NOTIFY_HIGH_TEMP);
    }
    g_prefs.notify_mask = effective_mask;
    g_prefs.notify_auth_status = notify_auth_status;
    refreshPreferencesUI();
}

void clot_pro_ui_update_appearance(int32_t appearance_mode) {
    int32_t next = (appearance_mode == CLOT_UI_APPEARANCE_LIGHT ||
                    appearance_mode == CLOT_UI_APPEARANCE_DARK)
        ? appearance_mode : CLOT_UI_APPEARANCE_SYSTEM;
    BOOL changed = next != g_appearance;
    g_appearance = next;
    apply_app_appearance(g_appearance);
    if (changed) {
        refresh_native_views_for_appearance();
    }
    if (g_appearance_popup != nil) {
        select_popup_tag(g_appearance_popup, g_appearance);
    }
}

void clot_pro_ui_update_alert_thresholds(int32_t low_battery_pct, int32_t high_temp_c) {
    int32_t low = clamp_int(low_battery_pct, 10, 40);
    low = ((low + 2) / 5) * 5;
    g_low_battery_threshold = clamp_int(low, 10, 40);
    g_high_temp_alert_c = clamp_int(high_temp_c, 30, 45);
    if (g_low_battery_popup != nil) {
        select_popup_tag(g_low_battery_popup, g_low_battery_threshold);
    }
    if (g_high_temp_popup != nil) {
        select_popup_tag(g_high_temp_popup, g_high_temp_alert_c);
    }
}

void clot_pro_ui_update_history_summary(int32_t sample_count, int32_t min_soc,
                                        int32_t max_soc, int32_t avg_soc,
                                        int32_t peak_temp_centi_c, int32_t avg_system_mw,
                                        int32_t pct_time_ge_80, int32_t adapter_mw,
                                        int32_t eta_minutes, int32_t eta_kind) {
    if (avg_system_mw < 0 || avg_system_mw == CLOT_UI_METRIC_UNKNOWN) {
        avg_system_mw = CLOT_UI_METRIC_UNKNOWN;
    }
    if (adapter_mw < 0 || adapter_mw == CLOT_UI_METRIC_UNKNOWN) {
        adapter_mw = CLOT_UI_METRIC_UNKNOWN;
    }
    g_hist_summary.sample_count = sample_count;
    g_hist_summary.min_soc = min_soc;
    g_hist_summary.max_soc = max_soc;
    g_hist_summary.avg_soc = avg_soc;
    g_hist_summary.peak_temp_centi_c = peak_temp_centi_c;
    g_hist_summary.avg_system_mw = avg_system_mw;
    g_hist_summary.pct_time_ge_80 = pct_time_ge_80;
    g_hist_summary.adapter_mw = adapter_mw;
    g_hist_summary.eta_minutes = eta_minutes;
    g_hist_summary.eta_kind = eta_kind;
    refreshHistoryUI();
    refreshPowerFlowUI();
    refreshRingUI();
}

void clot_pro_ui_update_history_series(int32_t count, const int32_t *soc_points,
                                       const int32_t *power_mw_points,
                                       const int32_t *temp_centi_points) {
    if (count == 0) {
        g_hist_series_count = 0;
        applyHistorySeriesToViews();
        refreshHistoryUI();
        return;
    }
    if (count < 0 || count > CLOT_UI_HISTORY_MAX_POINTS) {
        return;
    }
    if (soc_points == NULL || power_mw_points == NULL || temp_centi_points == NULL) {
        return;
    }
    g_hist_series_count = count;
    for (int32_t i = 0; i < count; i++) {
        g_hist_series_soc[i] = soc_points[i];
        g_hist_series_power_mw[i] = power_mw_points[i];
        g_hist_series_temp_centi[i] = temp_centi_points[i];
    }
    applyHistorySeriesToViews();
    refreshHistoryUI();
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

int32_t clot_pro_ui_test_render_custom_views(void) {
    if (g_battery_ring_view == nil || g_mini_sparkline_view == nil || g_history_chart_view == nil) {
        return 0;
    }
    @try {
        NSArray<NSView *> *views = @[g_battery_ring_view, g_mini_sparkline_view, g_history_chart_view];
        for (NSView *view in views) {
            NSRect bounds = view.bounds;
            if (bounds.size.width <= 0.0 || bounds.size.height <= 0.0) return 0;
            NSInteger width = (NSInteger)ceil(bounds.size.width);
            NSInteger height = (NSInteger)ceil(bounds.size.height);
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
                initWithBitmapDataPlanes:NULL
                              pixelsWide:width
                              pixelsHigh:height
                           bitsPerSample:8
                         samplesPerPixel:4
                                hasAlpha:YES
                                isPlanar:NO
                          colorSpaceName:NSCalibratedRGBColorSpace
                             bytesPerRow:0
                            bitsPerPixel:0];
            if (rep == nil) return 0;
            NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            if (context == nil) return 0;
            NSAppearance *appearance = view.effectiveAppearance;
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:context];
            [appearance performAsCurrentDrawingAppearance:^{
                [view drawRect:bounds];
            }];
            [context flushGraphics];
            [NSGraphicsContext restoreGraphicsState];
        }
        return 1;
    } @catch (NSException *exception) {
        (void)exception;
        return 0;
    }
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
    int32_t tab = clamp_int((int32_t)button.tag, 0, 5);
    clot_pro_ui_open_settings(tab);
}

#if CLOT_PRO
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
#endif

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

#if CLOT_PRO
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
#endif

- (void)handleTabChange:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    g_selected_tab = clamp_int((int32_t)control.selectedSegment, 0, 5);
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
    emit_schedule(slot, enabled, weekday_mask, hour, minute, kind, arg1, arg2);
}

- (void)handleLaunchAtLogin:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_prefs.launch_at_login = value;
    emit_action(CLOT_UI_ACTION_SET_LAUNCH_AT_LOGIN, value, 0, 0);
}

- (void)handleMenubarStyle:(id)sender {
    int32_t style = clamp_int(selected_tag((NSPopUpButton *)sender), 0, 4);
    g_prefs.menubar_style = style;
    emit_action(CLOT_UI_ACTION_SET_MENUBAR_STYLE, style, 0, 0);
}

- (void)handleAppearance:(id)sender {
    int32_t mode = clamp_int(selected_tag((NSPopUpButton *)sender), 0, 2);
    clot_pro_ui_update_appearance(mode);
    emit_action(CLOT_UI_ACTION_SET_APPEARANCE, mode, 0, 0);
}

- (void)handleNotificationsToggle:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_prefs.notifications_enabled = value;
    emit_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, value, clamp_int(g_prefs.notify_mask, 0, 127), 0);
}

- (void)handleNotifyCheckbox:(id)sender {
    (void)sender;
    int32_t mask = 0;
    for (int i = 0; i < 7; i++) {
        if (!g_is_pro && i < 3) continue;
        NSButton *box = g_notify_checkboxes[i];
        if (box != nil && box.state == NSControlStateValueOn) {
            mask |= (1 << i);
        }
    }
    g_prefs.notify_mask = mask;
    emit_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, g_prefs.notifications_enabled != 0 ? 1 : 0, mask, 0);
}

- (void)handleLowBatteryThreshold:(id)sender {
    int32_t low = clamp_int(selected_tag((NSPopUpButton *)sender), 10, 40);
    g_low_battery_threshold = low;
    emit_action(CLOT_UI_ACTION_SET_ALERT_THRESHOLDS, low, g_high_temp_alert_c, 0);
}

- (void)handleHighTempAlert:(id)sender {
    int32_t high = clamp_int(selected_tag((NSPopUpButton *)sender), 30, 45);
    g_high_temp_alert_c = high;
    emit_action(CLOT_UI_ACTION_SET_ALERT_THRESHOLDS, g_low_battery_threshold, high, 0);
}

- (void)popoverWillShow:(NSNotification *)notification {
    (void)notification;
    emit_action(CLOT_UI_ACTION_POPOVER_VISIBILITY, 1, 0, 0);
}

- (void)popoverDidClose:(NSNotification *)notification {
    (void)notification;
    emit_action(CLOT_UI_ACTION_POPOVER_VISIBILITY, 0, 0, 0);
}

- (void)cancelOperation:(id)sender {
    (void)sender;
    clot_pro_ui_close_popover();
}

- (void)handleExportHistoryCSV:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_EXPORT_HISTORY_CSV, 0, 0, 0);
}

- (void)handleClearHistory:(id)sender {
    (void)sender;
    emit_action(CLOT_UI_ACTION_CLEAR_HISTORY, 0, 0, 0);
}

- (void)handleSparkSeriesChange:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    g_spark_series_kind = clamp_int((int32_t)control.selectedSegment, 0, 2);
    refreshHistoryUI();
}

- (void)handleHistorySeriesChange:(id)sender {
    NSSegmentedControl *control = (NSSegmentedControl *)sender;
    g_spark_series_kind = clamp_int((int32_t)control.selectedSegment, 0, 2);
    refreshHistoryUI();
}

@end
