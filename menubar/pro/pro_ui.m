#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include "pro_ui.h"
#include "pro_services.h"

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

static const CGFloat kPopoverWidth = 360.0;
static const CGFloat kPopoverHeight = 768.0;
static const CGFloat kSettingsWidth = 560.0;
static const CGFloat kSettingsHeight = 520.0;
static const CGFloat kSettingsTabWidth = 532.0;
static const CGFloat kSettingsTabHeight = 458.0;
static const CGFloat kCardRadius = 10.0;
static const NSInteger kScheduleSlotCount = 8;
enum { kHistorySeriesCapacity = CLOT_UI_HISTORY_MAX_POINTS };

#define CLOT_UI_METRIC_UNKNOWN INT32_MIN

@class ClotCardView;
@class ClotBatteryRingView;
@class ClotSparklineView;
@class ClotProUIController;

static int32_t clamp_int(int32_t value, int32_t lo, int32_t hi);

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
static BOOL g_helper_is_legacy = NO;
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
static int32_t g_engine_sailing_limit = -1;
static int32_t g_engine_sailing_delta = -1;
static int32_t g_engine_allow_below = -1;
static BOOL g_engine_sailing_is_pro = NO;

static int32_t g_selected_tab = 0;
static int32_t g_selected_slot = 0;
static BOOL g_schedule_draft_dirty = NO;

static NSString *g_login_feedback_text = nil;
static BOOL g_login_feedback_error = NO;
static NSString *g_export_feedback_text = nil;
static BOOL g_export_feedback_error = NO;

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
static NSTextField *g_helper_banner = nil;
static NSButton *g_helper_banner_button = nil;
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
static NSButton *g_notify_checkboxes[4] = { nil, nil, nil, nil };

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

@interface ClotVisualEffectView : NSVisualEffectView
@end

@implementation ClotVisualEffectView
- (BOOL)isFlipped {
    return YES;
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
    NSPoint center = NSMakePoint(bounds.size.width / 2.0, bounds.size.height / 2.0);
    CGFloat radius = MIN(bounds.size.width, bounds.size.height) / 2.0 - 12.0;
    if (radius < 20.0) radius = 20.0;
    CGFloat lineWidth = 10.0;

    NSBezierPath *track = [NSBezierPath bezierPath];
    [track appendBezierPathWithArcWithCenter:center radius:radius
                                  startAngle:135.0 endAngle:405.0 clockwise:NO];
    track.lineWidth = lineWidth;
    track.lineCapStyle = NSLineCapStyleRound;
    [[[NSColor labelColor] colorWithAlphaComponent:0.10] setStroke];
    [track stroke];

    int32_t limit = clamp_int(self.limit, 0, 100);
    int32_t lower = clamp_int(self.sailingLower, 0, 100);
    if (self.sailingEnabled != 0 && lower < limit) {
        CGFloat start = 135.0 + 270.0 * (CGFloat)lower / 100.0;
        CGFloat end = 135.0 + 270.0 * (CGFloat)limit / 100.0;
        NSBezierPath *band = [NSBezierPath bezierPath];
        [band appendBezierPathWithArcWithCenter:center radius:radius
                                     startAngle:start endAngle:end clockwise:NO];
        band.lineWidth = lineWidth + 2.0;
        band.lineCapStyle = NSLineCapStyleRound;
        [[[NSColor systemBlueColor] colorWithAlphaComponent:0.26] setStroke];
        [band stroke];
    }

    if (self.soc >= 0) {
        int32_t soc = clamp_int(self.soc, 0, 100);
        if (soc > 0) {
            CGFloat end = 135.0 + 270.0 * (CGFloat)soc / 100.0;
            NSBezierPath *progress = [NSBezierPath bezierPath];
            [progress appendBezierPathWithArcWithCenter:center radius:radius
                                            startAngle:135.0 endAngle:end clockwise:NO];
            progress.lineWidth = lineWidth;
            progress.lineCapStyle = NSLineCapStyleRound;
            [ring_color_for_state(self.mode, self.mismatch) setStroke];
            [progress stroke];
        }
    }

    if (limit > 0) {
        CGFloat angle = 135.0 + 270.0 * (CGFloat)limit / 100.0;
        CGFloat radians = angle * (CGFloat)M_PI / 180.0;
        CGFloat inner = radius - lineWidth / 2.0 - 2.0;
        CGFloat outer = radius + lineWidth / 2.0 + 2.0;
        NSPoint p1 = NSMakePoint(center.x + cos(radians) * inner, center.y + sin(radians) * inner);
        NSPoint p2 = NSMakePoint(center.x + cos(radians) * outer, center.y + sin(radians) * outer);
        NSBezierPath *marker = [NSBezierPath bezierPath];
        [marker moveToPoint:p1];
        [marker lineToPoint:p2];
        marker.lineWidth = 2.5;
        marker.lineCapStyle = NSLineCapStyleRound;
        [[[NSColor labelColor] colorWithAlphaComponent:0.72] setStroke];
        [marker stroke];
    }

    NSString *socText = self.soc < 0 ? @"—" : [NSString stringWithFormat:@"%d%%", self.soc];
    NSFont *socFont = [NSFont monospacedDigitSystemFontOfSize:28.0 weight:NSFontWeightBold];
    draw_centered_text(socText, socFont, [NSColor labelColor], bounds, center.y - 14.0);
    NSString *subtitle = self.subtitle ?: @"";
    draw_centered_text(subtitle, [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
                       [NSColor secondaryLabelColor], bounds, center.y + 14.0);
    NSString *eta = self.etaText ?: @"";
    if (![eta isEqualToString:subtitle]) {
        draw_centered_text(eta, [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightMedium],
                           [NSColor secondaryLabelColor], bounds, center.y + 29.0);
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
    if (kind == 1) return [NSColor systemOrangeColor];
    if (kind == 2) return [NSColor systemRedColor];
    return [NSColor systemGreenColor];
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
                           [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium],
                           [NSColor secondaryLabelColor], bounds, bounds.size.height / 2.0);
        return;
    }
    double minValue = 0.0;
    double maxValue = 0.0;
    sparkline_compute_axis_bounds(self.seriesKind, points, &minValue, &maxValue);

    NSRect plot = NSMakeRect(34.0, 6.0, MAX(10.0, bounds.size.width - 42.0),
                             MAX(10.0, bounds.size.height - 26.0));
    NSColor *color = sparkline_color_for_kind(self.seriesKind);

    for (int i = 0; i < 3; i++) {
        CGFloat frac = (CGFloat)i / 2.0;
        CGFloat y = plot.origin.y + plot.size.height * frac;
        NSBezierPath *grid = [NSBezierPath bezierPath];
        [grid moveToPoint:NSMakePoint(plot.origin.x, y)];
        [grid lineToPoint:NSMakePoint(plot.origin.x + plot.size.width, y)];
        grid.lineWidth = 1.0;
        [[[NSColor separatorColor] colorWithAlphaComponent:0.35] setStroke];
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
            initWithStartingColor:[color colorWithAlphaComponent:0.30]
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
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:9.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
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

static NSImage *clot_symbol_image(NSString *name) {
    if (name == nil || name.length == 0) return nil;
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (image != nil) {
        image.size = NSMakeSize(13.0, 13.0);
    }
    return image;
}

static void apply_button_symbol(NSButton *button, NSString *symbolName) {
    if (button == nil) return;
    NSImage *image = clot_symbol_image(symbolName);
    if (image == nil) return;
    button.image = image;
    button.imagePosition = NSImageLeading;
    button.imageHugsTitle = YES;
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

static NSTextField *make_mono_label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *label = make_label(text, size, weight, color);
    label.font = [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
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

static NSButton *make_checkbox(NSString *title, int32_t on, SEL action) {
    NSButton *button = [NSButton checkboxWithTitle:title target:g_controller action:action];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    button.state = on != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    return button;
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
- (void)handleLaunchAtLogin:(id)sender;
- (void)handleMenubarStyle:(id)sender;
- (void)handleNotificationsToggle:(id)sender;
- (void)handleNotifyCheckbox:(id)sender;
- (void)handleExportHistoryCSV:(id)sender;
- (void)handleClearHistory:(id)sender;
- (void)handleSparkSeriesChange:(id)sender;
- (void)handleHistorySeriesChange:(id)sender;
@end

// ---------------------------------------------------------------------------
// Label helpers.
// ---------------------------------------------------------------------------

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
        case CLOT_UI_MODE_IDLE:
            if (g_tel.soc >= 0 && g_tel.soc >= limit) {
                return [NSString stringWithFormat:@"Held at %d%%", limit];
            }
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
    if (g_tel.stale != 0) {
        g_power_label.textColor = clot_amber_color();
    } else if (g_eng.discharging_active != 0 || g_eng.mode == CLOT_UI_MODE_DISCHARGING) {
        g_power_label.textColor = [NSColor systemBlueColor];
    } else if (g_tel.external_power == 0) {
        g_power_label.textColor = [NSColor secondaryLabelColor];
    } else if (g_tel.charging != 0) {
        g_power_label.textColor = [NSColor systemGreenColor];
    } else {
        g_power_label.textColor = [NSColor secondaryLabelColor];
    }
}

static void refreshPowerFlowUI(void) {
    if (g_adapter_value != nil) {
        if (g_tel.external_power == 0) {
            g_adapter_value.stringValue = @"On Battery";
            g_adapter_value.textColor = [NSColor secondaryLabelColor];
        } else if (g_hist_summary.adapter_mw != CLOT_UI_METRIC_UNKNOWN &&
                   g_hist_summary.adapter_mw >= 0) {
            int32_t summary_adapter = g_hist_summary.adapter_mw > 300000
                ? 300000 : g_hist_summary.adapter_mw;
            g_adapter_value.stringValue = [NSString stringWithFormat:@"%.1f W",
                                           summary_adapter / 1000.0];
            g_adapter_value.textColor = summary_adapter > 0
                ? [NSColor systemBlueColor] : [NSColor secondaryLabelColor];
        } else if (g_tel.system_mw != INT32_MIN && g_tel.system_mw >= 0) {
            long long adapter = (long long)g_tel.system_mw;
            if (g_tel.battery_mw != INT32_MIN) {
                adapter += (long long)g_tel.battery_mw;
            }
            if (adapter < 0) adapter = 0;
            if (adapter > 300000) adapter = 300000;
            g_adapter_value.stringValue = [NSString stringWithFormat:@"%.1f W", adapter / 1000.0];
            g_adapter_value.textColor = adapter > 0
                ? [NSColor systemBlueColor] : [NSColor secondaryLabelColor];
        } else {
            g_adapter_value.stringValue = @"—";
            g_adapter_value.textColor = [NSColor secondaryLabelColor];
        }
    }
    if (g_system_value != nil) {
        if (g_tel.system_mw == INT32_MIN) {
            g_system_value.stringValue = @"—";
            g_system_value.textColor = [NSColor secondaryLabelColor];
        } else {
            g_system_value.stringValue = [NSString stringWithFormat:@"%.1f W", g_tel.system_mw / 1000.0];
            g_system_value.textColor = [NSColor labelColor];
        }
    }
    if (g_batt_power_value != nil) {
        if (g_tel.battery_mw == INT32_MIN) {
            g_batt_power_value.stringValue = @"—";
            g_batt_power_value.textColor = [NSColor secondaryLabelColor];
        } else {
            g_batt_power_value.stringValue = [NSString stringWithFormat:@"%+.1f W", g_tel.battery_mw / 1000.0];
            if (g_tel.battery_mw > 0) {
                g_batt_power_value.textColor = [NSColor systemGreenColor];
            } else if (g_tel.battery_mw < 0) {
                g_batt_power_value.textColor = [NSColor systemOrangeColor];
            } else {
                g_batt_power_value.textColor = [NSColor labelColor];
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
    g_battery_ring_view.subtitle = mode_short_text(g_eng.mode);
    g_battery_ring_view.etaText = eta_readout_text(g_hist_summary.eta_kind, g_hist_summary.eta_minutes);
    [g_battery_ring_view setNeedsDisplay:YES];
}

static void refreshSocLabelColor(void) {
    if (g_soc_label == nil) return;
    if (g_eng.mode == CLOT_UI_MODE_SUSPENDED || g_eng.mismatch_storm != 0 ||
        (g_tel.soc >= 0 && g_tel.soc <= 15)) {
        g_soc_label.textColor = clot_accent_color();
    } else if (g_eng.mode == CLOT_UI_MODE_HEAT_PROTECT) {
        g_soc_label.textColor = clot_amber_color();
    } else {
        g_soc_label.textColor = [NSColor labelColor];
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
    refreshRingUI();
}

static void layoutQuickActionButtons(void) {
    if (g_topup_button == nil || g_pause_button == nil) return;
    const CGFloat actionY = 298.0;
    const CGFloat actionH = 30.0;
    const CGFloat actionGap = 8.0;
    if (g_is_pro) {
        const CGFloat actionWidth = (332.0 - actionGap * 2.0) / 3.0;
        g_topup_button.frame = NSMakeRect(14.0, actionY, actionWidth, actionH);
        g_pause_button.frame = NSMakeRect(14.0 + actionWidth + actionGap, actionY, actionWidth, actionH);
        if (g_discharge_button != nil) {
            g_discharge_button.frame = NSMakeRect(14.0 + 2.0 * (actionWidth + actionGap), actionY, actionWidth, actionH);
            g_discharge_button.hidden = NO;
        }
    } else {
        const CGFloat actionWidth = (332.0 - actionGap) / 2.0;
        g_topup_button.frame = NSMakeRect(14.0, actionY, actionWidth, actionH);
        g_pause_button.frame = NSMakeRect(14.0 + actionWidth + actionGap, actionY, actionWidth, actionH);
        if (g_discharge_button != nil) {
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
            g_mismatch_banner.frame = NSMakeRect(12, cursorY, 308, 28);
            cursorY += 32.0;
        } else {
            g_mismatch_banner.frame = NSMakeRect(12, 0, 308, 28);
        }
    }
    if (g_control_banner != nil) {
        if (!g_control_banner.hidden) {
            g_control_banner.frame = NSMakeRect(12, cursorY, 308, 20);
            cursorY += 24.0;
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
    if (g_helper_banner != nil) {
        if (!g_helper_banner.hidden) {
            g_helper_banner.frame = NSMakeRect(12, cursorY, 180, 34);
            if (g_helper_banner_button != nil) {
                g_helper_banner_button.frame = NSMakeRect(196, cursorY + 4.0, 124, 24);
            }
            cursorY += 40.0;
        } else {
            g_helper_banner.frame = NSMakeRect(12, 0, 180, 34);
            if (g_helper_banner_button != nil) {
                g_helper_banner_button.frame = NSMakeRect(196, 0, 124, 24);
            }
        }
    }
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

static void refreshQuickActionsUI(void) {
    if (g_topup_button != nil) {
        g_topup_button.title = g_eng.topup_active != 0 ? @"Stop Top Up" : @"Top Up";
        g_topup_button.enabled = g_eng.topup_active != 0 || g_eng.mode != CLOT_UI_MODE_CALIBRATION;
        apply_button_symbol(g_topup_button, @"bolt.fill");
    }
    if (g_pause_button != nil) {
        g_pause_button.title = g_eng.paused_active != 0 ? @"Resume" : @"Pause";
        g_pause_button.enabled = g_eng.mode != CLOT_UI_MODE_CALIBRATION;
        apply_button_symbol(g_pause_button, g_eng.paused_active != 0 ? @"play.fill" : @"pause.fill");
    }
    if (g_discharge_button != nil) {
        g_discharge_button.title = g_eng.discharging_active != 0 ? @"Stop Discharge" : @"Discharge";
        g_discharge_button.enabled = g_eng.discharging_active != 0 || g_eng.mode != CLOT_UI_MODE_CALIBRATION;
        g_discharge_button.hidden = !g_is_pro;
        apply_button_symbol(g_discharge_button, @"arrow.down.circle.fill");
    }
    layoutQuickActionButtons();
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
            g_helper_banner.stringValue = helper_banner_short_text(g_eng.helper_status);
        }
    }
    if (g_helper_banner_button != nil) {
        g_helper_banner_button.hidden = !(g_is_pro && g_eng.helper_status != CLOT_UI_HELPER_ENABLED);
    }
    refreshSocLabelColor();
    refreshRingUI();
    layoutPopoverModeCardAndFooter();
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

static void apply_feedback_label(NSTextField *label, NSString *text, BOOL isError) {
    if (label == nil) return;
    NSString *value = text ?: @"";
    label.stringValue = value;
    label.textColor = isError ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
    label.hidden = value.length == 0;
}

static void refreshServiceFeedbackUI(void) {
    apply_feedback_label(g_login_feedback_label, g_login_feedback_text, g_login_feedback_error);
    apply_feedback_label(g_export_feedback_label, g_export_feedback_text, g_export_feedback_error);
}

static NSString *service_feedback_fallback_text(int32_t kind, BOOL ok) {
    if (kind == CLOT_UI_FEEDBACK_LOGIN_ITEM) {
        return ok ? @"Launch at Login updated" : @"Could not update Launch at Login";
    }
    if (kind == CLOT_UI_FEEDBACK_EXPORT_CSV) {
        return ok ? @"History exported" : @"CSV export failed";
    }
    return @"";
}

void clot_pro_ui_set_service_feedback(int32_t kind, int32_t ok, const char *message) {
    if (kind != CLOT_UI_FEEDBACK_LOGIN_ITEM && kind != CLOT_UI_FEEDBACK_EXPORT_CSV) {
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
    } else {
        g_export_feedback_text = text;
        g_export_feedback_error = !success;
        apply_feedback_label(g_export_feedback_label, g_export_feedback_text, g_export_feedback_error);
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
    set_switch_value(g_notify_switch, g_prefs.notifications_enabled);
    if (g_notify_status_label != nil) {
        g_notify_status_label.stringValue = [NSString stringWithFormat:@"Authorization: %@",
                                             notify_auth_status_text(g_prefs.notify_auth_status)];
    }
    for (int i = 0; i < 4; i++) {
        NSButton *box = g_notify_checkboxes[i];
        if (box == nil) continue;
        int32_t bit = 1 << i;
        box.state = (g_prefs.notify_mask & bit) != 0 ? NSControlStateValueOn : NSControlStateValueOff;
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
            g_helper_primary_button.title = @"Managed Locally";
            g_helper_primary_button.enabled = NO;
        } else {
            g_helper_primary_button.title = helper_action_title_text(g_eng.helper_status);
            g_helper_primary_button.enabled = g_eng.helper_status != CLOT_UI_HELPER_UNSUPPORTED;
        }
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
    refreshPreferencesUI();
    refreshServiceFeedbackUI();
    refreshHistoryUI();
    applyHistorySeriesToViews();
    refreshSchedulesUI(!g_schedule_draft_dirty);
    refreshCapsUI();
    refreshHelperCardUI();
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

    ClotVisualEffectView *root = [[ClotVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, kPopoverWidth, kPopoverHeight)];
    root.material = NSVisualEffectMaterialPopover;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    NSTextField *title = make_label(g_is_pro ? @"Clot Pro" : @"Clot Basic", 17.0, NSFontWeightBold, [NSColor labelColor]);
    title.frame = NSMakeRect(14, 10, 190, 22);
    title.accessibilityIdentifier = @"clot.pro.title";
    [root addSubview:title];
    g_title_label = title;

    NSTextField *soc = make_mono_label(@"—", 22.0, NSFontWeightBold, [NSColor labelColor]);
    soc.alignment = NSTextAlignmentRight;
    soc.frame = NSMakeRect(212, 8, 82, 26);
    soc.accessibilityIdentifier = @"clot.pro.soc";
    [root addSubview:soc];
    g_soc_label = soc;

    NSButton *headerSettings = make_button(@"", @selector(handleSettingsButton:), NSControlSizeSmall);
    headerSettings.frame = NSMakeRect(300, 10, 22, 22);
    headerSettings.tag = 0;
    headerSettings.accessibilityIdentifier = @"clot.pro.header.settings";
    apply_button_symbol(headerSettings, @"gearshape");
    if (headerSettings.image == nil) headerSettings.title = @"…";
    [root addSubview:headerSettings];

    NSButton *headerRefresh = make_button(@"", @selector(handleRefresh:), NSControlSizeSmall);
    headerRefresh.frame = NSMakeRect(326, 10, 20, 22);
    headerRefresh.accessibilityIdentifier = @"clot.pro.header.refresh";
    apply_button_symbol(headerRefresh, @"arrow.clockwise");
    if (headerRefresh.image == nil) headerRefresh.title = @"↻";
    [root addSubview:headerRefresh];

    NSTextField *power = make_label(@"—", 12.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    power.frame = NSMakeRect(14, 34, 332, 16);
    power.accessibilityIdentifier = @"clot.pro.power";
    [root addSubview:power];
    g_power_label = power;

    ClotCardView *ringCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 52, 332, 132)];
    ringCard.accessibilityIdentifier = @"clot.pro.ring.card";
    [root addSubview:ringCard];

    ClotBatteryRingView *ring = [[ClotBatteryRingView alloc] initWithFrame:NSMakeRect(0, 4, 332, 124)];
    ring.accessibilityIdentifier = @"clot.pro.ring";
    [ringCard addSubview:ring];
    g_battery_ring_view = ring;

    ClotCardView *metricsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(14, 190, 332, 42)];
    metricsCard.accessibilityIdentifier = @"clot.pro.metrics";
    [root addSubview:metricsCard];

    NSArray<NSString *> *metricCaptions = @[@"Temperature", @"Health", @"Cycles"];
    CGFloat metricX[3] = {10.0, 116.0, 222.0};
    NSTextField *__strong *metricTargets[3] = { &g_temp_value, &g_health_value, &g_cycles_value };
    for (int i = 0; i < 3; i++) {
        NSTextField *caption = make_label(metricCaptions[(NSUInteger)i], 9.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
        caption.frame = NSMakeRect(metricX[i], 6, 100, 12);
        [metricsCard addSubview:caption];
        NSTextField *value = make_mono_label(@"—", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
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
        NSTextField *caption = make_label(flowCaptions[(NSUInteger)i], 9.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
        caption.frame = NSMakeRect(captionX[i], 7, captionW[i], 12);
        [flowCard addSubview:caption];
        NSTextField *value = make_mono_label(@"—", 11.5, NSFontWeightSemibold, [NSColor labelColor]);
        value.frame = NSMakeRect(captionX[i], 22, captionW[i], 18);
        if (i == 0) value.accessibilityIdentifier = @"clot.pro.flow.adapter";
        else if (i == 1) value.accessibilityIdentifier = @"clot.pro.flow.system";
        else value.accessibilityIdentifier = @"clot.pro.metric.1";
        [flowCard addSubview:value];
        *flowTargets[i] = value;
    }
    for (int i = 0; i < 2; i++) {
        NSTextField *arrow = make_label(flowArrows[(NSUInteger)i], 12.0, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
        arrow.alignment = NSTextAlignmentCenter;
        arrow.frame = NSMakeRect(i == 0 ? 108.0 : 220.0, 20, 18, 18);
        [flowCard addSubview:arrow];
    }

    CGFloat actionY = 298.0;
    CGFloat actionH = 30.0;
    CGFloat actionGap = 8.0;
    CGFloat actionWidth = (332.0 - actionGap * 2.0) / 3.0;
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

    NSTextField *limitTitle = make_label(@"Charge Limit", 12.0, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
    limitTitle.frame = NSMakeRect(32, 8, 160, 16);
    [limitCard addSubview:limitTitle];

    NSTextField *limitReadout = make_mono_label(@"80%", 17.0, NSFontWeightBold, [NSColor labelColor]);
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

    NSTextField *sparkTitle = make_label(@"Live History", 11.5, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
    sparkTitle.frame = NSMakeRect(12, 8, 100, 16);
    [sparkCard addSubview:sparkTitle];

    NSSegmentedControl *sparkSeg = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(128, 6, 192, 22)];
    sparkSeg.segmentCount = 3;
    sparkSeg.trackingMode = NSSegmentSwitchTrackingSelectOne;
    sparkSeg.controlSize = NSControlSizeSmall;
    sparkSeg.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightMedium];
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

    NSTextField *headline = make_label(@"Idle", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    headline.frame = NSMakeRect(12, 8, 308, 18);
    headline.accessibilityIdentifier = @"clot.pro.mode.headline";
    [modeCard addSubview:headline];
    g_mode_headline = headline;

    NSTextField *badge = make_label(@"No active backend", 11.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    badge.frame = NSMakeRect(12, 27, 308, 16);
    badge.accessibilityIdentifier = @"clot.pro.backend.badge";
    [modeCard addSubview:badge];
    g_backend_badge = badge;

    NSTextField *mismatch = make_wrapping_label(@"", 10.0, NSFontWeightMedium, clot_amber_color());
    mismatch.frame = NSMakeRect(12, 46, 308, 26);
    mismatch.hidden = YES;
    mismatch.accessibilityIdentifier = @"clot.pro.mismatch.banner";
    [modeCard addSubview:mismatch];
    g_mismatch_banner = mismatch;

    NSTextField *controlBanner = make_wrapping_label(@"", 10.0, NSFontWeightMedium, [NSColor labelColor]);
    controlBanner.frame = NSMakeRect(12, 74, 308, 24);
    controlBanner.hidden = YES;
    controlBanner.accessibilityIdentifier = @"clot.pro.control.banner";
    [modeCard addSubview:controlBanner];
    g_control_banner = controlBanner;

    NSButton *controlButton = make_button(@"Enable Charge Control", @selector(handleControlAction:), NSControlSizeSmall);
    controlButton.frame = NSMakeRect(12, 100, 190, 24);
    controlButton.hidden = YES;
    controlButton.accessibilityIdentifier = @"clot.pro.control.action";
    [modeCard addSubview:controlButton];
    g_control_action_button = controlButton;

    NSTextField *helperBanner = make_wrapping_label(@"", 10.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    helperBanner.frame = NSMakeRect(12, 128, 180, 34);
    helperBanner.hidden = YES;
    helperBanner.accessibilityIdentifier = @"clot.pro.helper.banner";
    [modeCard addSubview:helperBanner];
    g_helper_banner = helperBanner;

    NSButton *helperButton = make_button(@"Open Settings…", @selector(handleSettingsButton:), NSControlSizeSmall);
    helperButton.frame = NSMakeRect(196, 132, 124, 24);
    helperButton.tag = 5;
    helperButton.hidden = YES;
    helperButton.accessibilityIdentifier = @"clot.pro.helper.settings";
    [modeCard addSubview:helperButton];
    g_helper_banner_button = helperButton;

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
        apply_button_symbol(button, footerSymbols[(NSUInteger)i]);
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

    NSTextField *titleLabel = make_label(title, 12.5, NSFontWeightMedium, [NSColor labelColor]);
    titleLabel.frame = NSMakeRect(0, 0, frame.size.width - 64, 18);
    [row addSubview:titleLabel];

    if (detail != nil) {
        NSTextField *detailLabel = make_wrapping_label(detail, 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        detailLabel.frame = NSMakeRect(0, 20, frame.size.width - 64, 26);
        [row addSubview:detailLabel];
    }

    NSSwitch *control = make_switch(0, action);
    control.frame = NSMakeRect(frame.size.width - 44, 2, 38, 22);
    [row addSubview:control];
    if (switchOut != NULL) *switchOut = control;
    return row;
}

static void buildTabGeneral(NSView *tab) {
    NSTextField *section = make_label(@"Charge Limit", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    section.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:section];

    NSTextField *readout = make_mono_label(@"80%", 17.0, NSFontWeightBold, [NSColor labelColor]);
    readout.alignment = NSTextAlignmentRight;
    readout.frame = NSMakeRect(412, 0, 120, 22);
    readout.accessibilityIdentifier = @"clot.pro.settings.limit.readout";
    [tab addSubview:readout];
    g_settings_limit_readout = readout;

    NSTextField *hint = make_label(@"Clamped to 80%", 10.0, NSFontWeightMedium, clot_amber_color());
    hint.frame = NSMakeRect(0, 22, 532, 14);
    hint.hidden = YES;
    [tab addSubview:hint];
    g_settings_limit_hint = hint;

    NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 40, 532, 24)];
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

    NSView *allowRow = make_row_container(NSMakeRect(0, 74, 532, 48),
                                          @"Allow limits below 80%",
                                          @"Unlocks 20–100% when the Pro helper and a verified sub-80 backend are active.",
                                          &g_allow_below_switch,
                                          @selector(handleAllowBelow80:));
    allowRow.accessibilityIdentifier = @"clot.pro.settings.allow_below.row";
    [tab addSubview:allowRow];
    g_allow_below_row = allowRow;

    ClotFlippedView *launchRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 128, 532, 48)];
    launchRow.autoresizingMask = NSViewWidthSizable;
    launchRow.accessibilityIdentifier = @"clot.pro.settings.launch_login.row";
    NSTextField *launchTitle = make_label(@"Launch at Login", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    launchTitle.frame = NSMakeRect(0, 0, 468, 18);
    [launchRow addSubview:launchTitle];
    NSTextField *launchStatus = make_label(@"Status: Not registered", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    launchStatus.frame = NSMakeRect(0, 20, 468, 16);
    launchStatus.accessibilityIdentifier = @"clot.pro.settings.launch_login.status";
    [launchRow addSubview:launchStatus];
    g_launch_login_status_label = launchStatus;
    NSTextField *loginFeedback = make_label(@"", 9.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    loginFeedback.frame = NSMakeRect(0, 36, 468, 12);
    loginFeedback.hidden = YES;
    loginFeedback.accessibilityIdentifier = @"clot.pro.login.feedback";
    [launchRow addSubview:loginFeedback];
    g_login_feedback_label = loginFeedback;
    NSSwitch *launchSwitch = make_switch(0, @selector(handleLaunchAtLogin:));
    launchSwitch.frame = NSMakeRect(488, 2, 38, 22);
    launchSwitch.accessibilityIdentifier = @"clot.pro.settings.launch_login.switch";
    [launchRow addSubview:launchSwitch];
    g_launch_login_switch = launchSwitch;
    [tab addSubview:launchRow];
    g_launch_login_row = launchRow;

    ClotFlippedView *menubarRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 182, 532, 46)];
    menubarRow.autoresizingMask = NSViewWidthSizable;
    menubarRow.accessibilityIdentifier = @"clot.pro.settings.menubar.row";
    NSTextField *menubarTitle = make_label(@"Menu Bar Display", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    menubarTitle.frame = NSMakeRect(0, 0, 230, 18);
    [menubarRow addSubview:menubarTitle];
    NSTextField *menubarDetail = make_label(@"Choose what the status item shows.", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    menubarDetail.frame = NSMakeRect(0, 20, 230, 16);
    [menubarRow addSubview:menubarDetail];
    NSPopUpButton *menubarPopup = make_popup(@[@"Icon + %", @"Icon Only", @"% Only", @"Icon + % + Watts", @"Icon + % + Temp"],
                                             @[@0, @1, @2, @3, @4],
                                             @selector(handleMenubarStyle:));
    menubarPopup.frame = NSMakeRect(248, 10, 284, 26);
    menubarPopup.accessibilityIdentifier = @"clot.pro.settings.menubar.popup";
    [menubarRow addSubview:menubarPopup];
    g_menubar_popup = menubarPopup;
    [tab addSubview:menubarRow];
    g_menubar_row = menubarRow;

    NSView *keepAwakeRow = make_row_container(NSMakeRect(0, 234, 532, 48),
                                              @"Keep Awake until Limit",
                                              @"Prevents idle sleep while charging to the saved limit.",
                                              &g_keep_awake_switch,
                                              @selector(handleKeepAwake:));
    keepAwakeRow.accessibilityIdentifier = @"clot.pro.settings.keep_awake.row";
    [tab addSubview:keepAwakeRow];
    g_keep_awake_row = keepAwakeRow;

    NSView *stopSleepRow = make_row_container(NSMakeRect(0, 288, 532, 48),
                                              @"Stop Charging When Sleeping",
                                              @"Pauses charging when the Mac goes to sleep (Clot Pro).",
                                              &g_stop_sleep_switch,
                                              @selector(handleStopOnSleep:));
    stopSleepRow.accessibilityIdentifier = @"clot.pro.settings.stop_sleep.row";
    [tab addSubview:stopSleepRow];
    g_stop_sleep_row = stopSleepRow;

    ClotCardView *notifyCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 342, 532, 112)];
    notifyCard.accessibilityIdentifier = @"clot.pro.settings.notify.card";
    [tab addSubview:notifyCard];

    NSTextField *notifyTitle = make_label(@"Notifications", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    notifyTitle.frame = NSMakeRect(14, 10, 300, 18);
    [notifyCard addSubview:notifyTitle];
    NSTextField *notifyStatus = make_label(@"Authorization: Unknown", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    notifyStatus.frame = NSMakeRect(14, 30, 300, 16);
    notifyStatus.accessibilityIdentifier = @"clot.pro.settings.notify.status";
    [notifyCard addSubview:notifyStatus];
    g_notify_status_label = notifyStatus;
    NSSwitch *notifySwitch = make_switch(0, @selector(handleNotificationsToggle:));
    notifySwitch.frame = NSMakeRect(480, 10, 38, 22);
    notifySwitch.accessibilityIdentifier = @"clot.pro.settings.notify.switch";
    [notifyCard addSubview:notifySwitch];
    g_notify_switch = notifySwitch;

    NSArray<NSString *> *notifyTitles = @[@"Heat Protection", @"Calibration", @"Discharge Reached", @"Safety & Recovery"];
    CGFloat notifyX[4] = {14.0, 266.0, 14.0, 266.0};
    CGFloat notifyY[4] = {56.0, 56.0, 80.0, 80.0};
    for (int i = 0; i < 4; i++) {
        NSButton *box = make_checkbox(notifyTitles[(NSUInteger)i], 0, @selector(handleNotifyCheckbox:));
        box.frame = NSMakeRect(notifyX[i], notifyY[i], 240, 20);
        box.tag = 1 << i;
        box.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.settings.notify.mask.%d", i];
        [notifyCard addSubview:box];
        g_notify_checkboxes[i] = box;
    }
}

static void buildTabProtection(NSView *tab) {
    NSTextField *sailingTitle = make_label(@"Sailing Mode", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    sailingTitle.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:sailingTitle];

    NSTextField *sailingLabel = make_label(@"Enable Sailing", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    sailingLabel.frame = NSMakeRect(0, 24, 400, 18);
    [tab addSubview:sailingLabel];
    NSSwitch *sailingSwitch = make_switch(0, @selector(handleSailingSwitch:));
    sailingSwitch.frame = NSMakeRect(494, 20, 38, 22);
    sailingSwitch.accessibilityIdentifier = @"clot.pro.settings.sailing.switch";
    [tab addSubview:sailingSwitch];
    g_sailing_switch = sailingSwitch;

    NSTextField *deltaLabel = make_label(@"Sailing Delta", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    deltaLabel.frame = NSMakeRect(0, 50, 220, 16);
    [tab addSubview:deltaLabel];
    NSTextField *deltaReadout = make_mono_label(@"5%", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    deltaReadout.alignment = NSTextAlignmentRight;
    deltaReadout.frame = NSMakeRect(412, 48, 120, 18);
    [tab addSubview:deltaReadout];
    g_sailing_delta_readout = deltaReadout;

    NSSlider *deltaSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 70, 532, 24)];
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
    lowerLabel.frame = NSMakeRect(0, 98, 532, 16);
    [tab addSubview:lowerLabel];
    g_sailing_lower_label = lowerLabel;

    NSView *autoRow = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 122, 532, 102)];
    autoRow.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.row";
    NSTextField *autoTitle = make_label(@"Automatic Discharge (Pro)", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    autoTitle.frame = NSMakeRect(0, 0, 300, 18);
    [autoRow addSubview:autoTitle];

    NSTextField *autoLabel = make_label(@"Discharge above limit", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    autoLabel.frame = NSMakeRect(0, 24, 400, 18);
    [autoRow addSubview:autoLabel];
    NSSwitch *autoSwitch = make_switch(0, @selector(handleAutoDischargeSwitch:));
    autoSwitch.frame = NSMakeRect(494, 20, 38, 22);
    autoSwitch.accessibilityIdentifier = @"clot.pro.settings.auto_discharge.switch";
    [autoRow addSubview:autoSwitch];
    g_auto_discharge_switch = autoSwitch;

    NSTextField *floorLabel = make_label(@"Discharge Floor", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    floorLabel.frame = NSMakeRect(0, 50, 220, 16);
    [autoRow addSubview:floorLabel];
    NSTextField *floorReadout = make_mono_label(@"20%", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    floorReadout.alignment = NSTextAlignmentRight;
    floorReadout.frame = NSMakeRect(412, 48, 120, 18);
    [autoRow addSubview:floorReadout];
    g_discharge_floor_readout = floorReadout;

    NSSlider *floorSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 70, 532, 24)];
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

    NSTextField *heatTitle = make_label(@"Heat Protection", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    heatTitle.frame = NSMakeRect(0, 232, 300, 18);
    [tab addSubview:heatTitle];

    NSTextField *heatLabel = make_label(@"Enable Heat Protection", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    heatLabel.frame = NSMakeRect(0, 256, 400, 18);
    [tab addSubview:heatLabel];
    NSSwitch *heatSwitch = make_switch(1, @selector(handleHeatSwitch:));
    heatSwitch.frame = NSMakeRect(494, 252, 38, 22);
    heatSwitch.accessibilityIdentifier = @"clot.pro.settings.heat.switch";
    [tab addSubview:heatSwitch];
    g_heat_switch = heatSwitch;

    NSTextField *tempLabel = make_label(@"Max Temperature", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    tempLabel.frame = NSMakeRect(0, 282, 220, 16);
    [tab addSubview:tempLabel];
    NSTextField *tempReadout = make_mono_label(@"35°C", 12.0, NSFontWeightSemibold, [NSColor labelColor]);
    tempReadout.alignment = NSTextAlignmentRight;
    tempReadout.frame = NSMakeRect(412, 280, 120, 18);
    [tab addSubview:tempReadout];
    g_heat_temp_readout = tempReadout;

    NSSlider *tempSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 302, 532, 24)];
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
    hystPopup.frame = NSMakeRect(340, 326, 192, 26);
    hystPopup.accessibilityIdentifier = @"clot.pro.settings.heat.hysteresis";
    [tab addSubview:hystPopup];
    g_heat_hysteresis_popup = hystPopup;

    NSTextField *detail = make_wrapping_label(@"Pauses charging when the battery exceeds the temperature limit.",
                                              10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detail.frame = NSMakeRect(0, 360, 532, 32);
    [tab addSubview:detail];
    g_heat_detail_label = detail;
}

static void buildTabCalibration(NSView *tab) {
    NSView *basicNote = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    NSTextField *basicTitle = make_label(@"Automated Calibration requires Clot Pro", 15.0, NSFontWeightSemibold, [NSColor labelColor]);
    basicTitle.alignment = NSTextAlignmentCenter;
    basicTitle.frame = NSMakeRect(20, 112, 492, 24);
    [basicNote addSubview:basicTitle];
    NSTextField *basicDetail = make_wrapping_label(@"Clot Basic remains an unprivileged charge limiter and never runs a full charge, discharge and hold calibration cycle.",
                                                   11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    basicDetail.alignment = NSTextAlignmentCenter;
    basicDetail.frame = NSMakeRect(46, 148, 440, 60);
    [basicNote addSubview:basicDetail];
    [tab addSubview:basicNote];
    g_cal_basic_note = basicNote;

    NSView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    NSTextField *title = make_label(@"Battery Calibration", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    title.frame = NSMakeRect(0, 0, 300, 18);
    [pro addSubview:title];

    NSArray<NSString *> *stepTitles = @[@"1\nCharge 100%", @"2\nDischarge to reserve", @"3\nCharge 100%", @"4\nHold at 100%"];
    for (int i = 0; i < 4; i++) {
        ClotCardView *box = [[ClotCardView alloc] initWithFrame:NSMakeRect((CGFloat)i * 136.0, 28, 124, 58)];
        box.fillOverride = [NSColor controlBackgroundColor];
        box.borderOverride = [NSColor separatorColor];
        box.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cal.step.%d", i];
        [pro addSubview:box];
        g_cal_step_boxes[i] = box;
        NSTextField *label = make_wrapping_label(stepTitles[(NSUInteger)i], 10.5, NSFontWeightSemibold, [NSColor secondaryLabelColor]);
        label.alignment = NSTextAlignmentCenter;
        label.frame = NSMakeRect(6, 8, 112, 42);
        [box addSubview:label];
        g_cal_step_labels[i] = label;
    }

    NSTextField *status = make_label(@"Calibration idle", 11.0, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    status.frame = NSMakeRect(0, 98, 532, 16);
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
    holdLabel.frame = NSMakeRect(272, 132, 240, 16);
    [pro addSubview:holdLabel];
    NSPopUpButton *holdPopup = make_popup(@[@"30 min", @"60 min", @"90 min", @"120 min"], @[@30, @60, @90, @120], @selector(handleCalHold:));
    holdPopup.frame = NSMakeRect(272, 152, 220, 26);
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
    detail.frame = NSMakeRect(0, 246, 532, 48);
    [pro addSubview:detail];

    [tab addSubview:pro];
    g_cal_pro_view = pro;
    basicNote.hidden = g_is_pro;
    pro.hidden = !g_is_pro;
}

static void buildTabSchedules(NSView *tab) {
    NSSegmentedControl *slots = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 532, 26)];
    slots.segmentCount = kScheduleSlotCount;
    slots.trackingMode = NSSegmentSwitchTrackingSelectOne;
    slots.controlSize = NSControlSizeSmall;
    slots.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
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

    ClotCardView *summaryCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 34, 532, 92)];
    [tab addSubview:summaryCard];
    NSTextField *summary = make_wrapping_label(@"No enabled schedules.", 10.5, NSFontWeightRegular, [NSColor labelColor]);
    summary.frame = NSMakeRect(10, 8, 512, 76);
    summary.accessibilityIdentifier = @"clot.pro.schedule.summary";
    [summaryCard addSubview:summary];
    g_schedule_summary = summary;

    NSTextField *enabledLabel = make_label(@"Enabled", 12.5, NSFontWeightMedium, [NSColor labelColor]);
    enabledLabel.frame = NSMakeRect(0, 140, 300, 18);
    [tab addSubview:enabledLabel];
    NSSwitch *enabledSwitch = make_switch(0, @selector(handleScheduleActionChange:));
    enabledSwitch.frame = NSMakeRect(494, 136, 38, 22);
    enabledSwitch.accessibilityIdentifier = @"clot.pro.schedule.enabled";
    [tab addSubview:enabledSwitch];
    g_schedule_enabled_switch = enabledSwitch;

    NSTextField *weekdayLabel = make_label(@"Weekday", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    weekdayLabel.frame = NSMakeRect(0, 172, 200, 16);
    [tab addSubview:weekdayLabel];
    NSPopUpButton *weekdayPopup = make_popup(@[@"Daily", @"Weekdays", @"Weekends", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", @"Sun"],
                                             @[@127, @31, @96, @1, @2, @4, @8, @16, @32, @64],
                                             @selector(handleScheduleActionChange:));
    weekdayPopup.frame = NSMakeRect(0, 190, 240, 26);
    weekdayPopup.accessibilityIdentifier = @"clot.pro.schedule.weekday";
    [tab addSubview:weekdayPopup];
    g_schedule_weekday_popup = weekdayPopup;

    NSTextField *hourLabel = make_label(@"Hour", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    hourLabel.frame = NSMakeRect(256, 172, 100, 16);
    [tab addSubview:hourLabel];
    NSMutableArray<NSString *> *hourTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *hourTags = [NSMutableArray array];
    for (int h = 0; h < 24; h++) {
        [hourTitles addObject:[NSString stringWithFormat:@"%02d", h]];
        [hourTags addObject:@(h)];
    }
    NSPopUpButton *hourPopup = make_popup(hourTitles, hourTags, @selector(handleScheduleActionChange:));
    hourPopup.frame = NSMakeRect(256, 190, 120, 26);
    hourPopup.accessibilityIdentifier = @"clot.pro.schedule.hour";
    [tab addSubview:hourPopup];
    g_schedule_hour_popup = hourPopup;

    NSTextField *minuteLabel = make_label(@"Minute", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    minuteLabel.frame = NSMakeRect(392, 172, 140, 16);
    [tab addSubview:minuteLabel];
    NSMutableArray<NSString *> *minuteTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *minuteTags = [NSMutableArray array];
    for (int m = 0; m < 60; m += 5) {
        [minuteTitles addObject:[NSString stringWithFormat:@"%02d", m]];
        [minuteTags addObject:@(m)];
    }
    NSPopUpButton *minutePopup = make_popup(minuteTitles, minuteTags, @selector(handleScheduleActionChange:));
    minutePopup.frame = NSMakeRect(392, 190, 140, 26);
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
    actionPopup.frame = NSMakeRect(0, 242, 270, 26);
    actionPopup.accessibilityIdentifier = @"clot.pro.schedule.action";
    [tab addSubview:actionPopup];
    g_schedule_action_popup = actionPopup;

    NSTextField *targetLabel = make_label(@"Target %", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    targetLabel.frame = NSMakeRect(286, 224, 110, 16);
    [tab addSubview:targetLabel];
    g_schedule_target_label = targetLabel;

    NSMutableArray<NSString *> *targetTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *targetTags = [NSMutableArray array];
    for (int value = 15; value <= 100; value += 5) {
        [targetTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [targetTags addObject:@(value)];
    }
    NSPopUpButton *targetPopup = make_popup(targetTitles, targetTags, @selector(handleScheduleActionChange:));
    targetPopup.frame = NSMakeRect(286, 242, 110, 26);
    targetPopup.accessibilityIdentifier = @"clot.pro.schedule.target";
    [tab addSubview:targetPopup];
    g_schedule_target_popup = targetPopup;

    NSTextField *upperLabel = make_label(@"Upper %", 11.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    upperLabel.frame = NSMakeRect(412, 224, 120, 16);
    [tab addSubview:upperLabel];
    g_schedule_upper_label = upperLabel;

    NSMutableArray<NSString *> *upperTitles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *upperTags = [NSMutableArray array];
    for (int value = 50; value <= 100; value += 5) {
        [upperTitles addObject:[NSString stringWithFormat:@"%d%%", value]];
        [upperTags addObject:@(value)];
    }
    NSPopUpButton *upperPopup = make_popup(upperTitles, upperTags, @selector(handleScheduleActionChange:));
    upperPopup.frame = NSMakeRect(412, 242, 120, 26);
    upperPopup.accessibilityIdentifier = @"clot.pro.schedule.upper";
    [tab addSubview:upperPopup];
    g_schedule_upper_popup = upperPopup;

    NSButton *save = make_button(@"Save Schedule", @selector(handleScheduleSave:), NSControlSizeRegular);
    save.frame = NSMakeRect(0, 288, 170, 32);
    save.accessibilityIdentifier = @"clot.pro.schedule.save";
    [tab addSubview:save];
    g_schedule_save_button = save;

    NSTextField *scheduleError = make_wrapping_label(@"", 10.5, NSFontWeightRegular, [NSColor systemRedColor]);
    scheduleError.frame = NSMakeRect(182, 288, 350, 32);
    scheduleError.hidden = YES;
    scheduleError.accessibilityIdentifier = @"clot.pro.schedule.error";
    [tab addSubview:scheduleError];
    g_schedule_error_label = scheduleError;

    NSTextField *info = make_wrapping_label(@"Schedules run in local time using up to eight weekly slots. Changes are applied by the Clot Pro runtime when you save.",
                                            10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    info.frame = NSMakeRect(0, 334, 532, 40);
    [tab addSubview:info];

    update_schedule_arg_controls();
}

static ClotCardView *make_stat_card(NSRect frame, NSString *caption, NSString *identifier,
                                    NSTextField *__strong *valueOut) {
    ClotCardView *card = [[ClotCardView alloc] initWithFrame:frame];
    card.accessibilityIdentifier = identifier;
    NSTextField *captionLabel = make_label(caption, 9.5, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    captionLabel.frame = NSMakeRect(10, 8, 150, 12);
    [card addSubview:captionLabel];
    NSTextField *value = make_mono_label(@"—", 14.0, NSFontWeightSemibold, [NSColor labelColor]);
    value.frame = NSMakeRect(10, 24, 150, 24);
    value.accessibilityIdentifier = [identifier stringByAppendingString:@".value"];
    [card addSubview:value];
    if (valueOut != NULL) *valueOut = value;
    return card;
}

static void buildTabHistory(NSView *tab) {
    NSTextField *title = make_label(@"History & Charts", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    title.frame = NSMakeRect(0, 0, 240, 18);
    [tab addSubview:title];

    NSSegmentedControl *series = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(300, 0, 232, 24)];
    series.segmentCount = 3;
    series.trackingMode = NSSegmentSwitchTrackingSelectOne;
    series.controlSize = NSControlSizeSmall;
    series.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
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

    ClotCardView *chartCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 32, 532, 180)];
    chartCard.accessibilityIdentifier = @"clot.pro.history.chart.card";
    [tab addSubview:chartCard];
    ClotSparklineView *chart = [[ClotSparklineView alloc] initWithFrame:NSMakeRect(12, 12, 508, 156)];
    chart.accessibilityIdentifier = @"clot.pro.history.chart";
    [chartCard addSubview:chart];
    g_history_chart_view = chart;

    CGFloat cardW = (532.0 - 20.0) / 3.0;
    CGFloat row1Y = 222.0;
    CGFloat row2Y = 294.0;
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
    [tab addSubview:etaCard];

    NSButton *exportButton = make_button(@"Export CSV…", @selector(handleExportHistoryCSV:), NSControlSizeRegular);
    exportButton.frame = NSMakeRect(0, 368, 180, 30);
    exportButton.accessibilityIdentifier = @"clot.pro.history.export";
    apply_button_symbol(exportButton, @"square.and.arrow.up");
    [tab addSubview:exportButton];
    g_export_button = exportButton;

    NSButton *clearButton = make_button(@"Clear History", @selector(handleClearHistory:), NSControlSizeRegular);
    clearButton.frame = NSMakeRect(192, 368, 160, 30);
    clearButton.accessibilityIdentifier = @"clot.pro.history.clear";
    [tab addSubview:clearButton];
    g_clear_button = clearButton;

    NSTextField *status = make_label(@"Local history only", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    status.alignment = NSTextAlignmentRight;
    status.frame = NSMakeRect(364, 374, 168, 18);
    status.lineBreakMode = NSLineBreakByTruncatingTail;
    status.accessibilityIdentifier = @"clot.pro.history.feedback";
    [tab addSubview:status];
    g_export_feedback_label = status;

    NSTextField *info = make_wrapping_label(@"Battery history is recorded locally on this Mac. Export writes a UTF-8 CSV using the system save panel.",
                                            10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    info.frame = NSMakeRect(0, 408, 532, 32);
    [tab addSubview:info];
}

static void buildTabHardware(NSView *tab) {
    NSView *basic = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];
    ClotCardView *basicCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 150)];
    [basic addSubview:basicCard];
    NSTextField *summary = make_wrapping_label(@"Clot Basic — Unprivileged PowerUI, zero admin helper",
                                               15.0, NSFontWeightSemibold, [NSColor labelColor]);
    summary.frame = NSMakeRect(20, 22, 492, 30);
    summary.accessibilityIdentifier = @"clot.pro.basic.summary";
    [basicCard addSubview:summary];
    g_basic_edition_summary = summary;
    NSTextField *detail = make_wrapping_label(@"Basic runs without an administrator helper and uses only unprivileged PowerUI controls. Hardware SMC backends, MagSafe LED control and automated calibration live in Clot Pro.",
                                              11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    detail.frame = NSMakeRect(20, 62, 492, 68);
    [basicCard addSubview:detail];

    ClotCardView *localCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 162, 532, 150)];
    [basic addSubview:localCard];
    NSTextField *localTitle = make_label(@"Safety & About", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    localTitle.frame = NSMakeRect(20, 18, 492, 20);
    [localCard addSubview:localTitle];
    NSTextField *localDetail = make_wrapping_label(@"Local-only and zero-telemetry: Clot never sends battery data off this Mac, never uses the network, and only changes charging when you explicitly ask it to.",
                                                   11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    localDetail.frame = NSMakeRect(20, 46, 492, 80);
    [localCard addSubview:localDetail];
    [tab addSubview:basic];
    g_hardware_basic_view = basic;

    NSView *pro = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 532, 458)];

    ClotCardView *helperCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 0, 532, 120)];
    [pro addSubview:helperCard];
    NSTextField *helperTitle = make_label(@"Clot Pro Helper", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    helperTitle.frame = NSMakeRect(14, 10, 300, 18);
    [helperCard addSubview:helperTitle];

    NSTextField *helperStatus = make_label(@"Helper not installed", 12.0, NSFontWeightMedium, [NSColor labelColor]);
    helperStatus.frame = NSMakeRect(14, 30, 504, 18);
    helperStatus.accessibilityIdentifier = @"clot.pro.helper.status";
    [helperCard addSubview:helperStatus];
    g_helper_status_label = helperStatus;

    NSTextField *helperDetail = make_wrapping_label(@"", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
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
    loginItems.frame = NSMakeRect(192, 86, 150, 24);
    loginItems.accessibilityIdentifier = @"clot.pro.helper.login_items";
    [helperCard addSubview:loginItems];
    g_open_login_items_button = loginItems;

    ClotCardView *capsCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 130, 532, 146)];
    [pro addSubview:capsCard];
    NSTextField *capsTitle = make_label(@"Hardware Capabilities", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    capsTitle.frame = NSMakeRect(14, 10, 300, 18);
    [capsCard addSubview:capsTitle];

    NSArray<NSString *> *capNames = @[@"PowerUI", @"GoldenGate SMC", @"Tahoe SMC", @"Preferences", @"MagSafe LED"];
    NSTextField *__strong *capTargets[5] = { &g_cap_powerui_label, &g_cap_goldengate_label,
                                             &g_cap_tahoe_label, &g_cap_preferences_label,
                                             &g_cap_led_label };
    for (int i = 0; i < 5; i++) {
        CGFloat y = 36.0 + (CGFloat)i * 20.0;
        NSTextField *name = make_label(capNames[(NSUInteger)i], 11.5, NSFontWeightMedium, [NSColor labelColor]);
        name.frame = NSMakeRect(14, y, 260, 16);
        [capsCard addSubview:name];
        NSTextField *value = make_label(@"Not available", 11.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
        value.alignment = NSTextAlignmentRight;
        value.frame = NSMakeRect(290, y, 228, 16);
        value.accessibilityIdentifier = [NSString stringWithFormat:@"clot.pro.cap.%d", i];
        [capsCard addSubview:value];
        *capTargets[i] = value;
    }

    ClotCardView *ledCard = [[ClotCardView alloc] initWithFrame:NSMakeRect(0, 286, 532, 78)];
    [pro addSubview:ledCard];
    NSTextField *ledTitle = make_label(@"MagSafe LED", 13.0, NSFontWeightSemibold, [NSColor labelColor]);
    ledTitle.frame = NSMakeRect(14, 10, 300, 18);
    [ledCard addSubview:ledTitle];
    NSSegmentedControl *led = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 34, 504, 28)];
    led.segmentCount = 4;
    led.trackingMode = NSSegmentSwitchTrackingSelectOne;
    led.controlSize = NSControlSizeSmall;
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
    NSTextField *proLocalTitle = make_label(@"Local-only, zero telemetry", 11.5, NSFontWeightSemibold, [NSColor labelColor]);
    proLocalTitle.frame = NSMakeRect(14, 8, 504, 18);
    [proLocalCard addSubview:proLocalTitle];
    NSTextField *proLocalDetail = make_wrapping_label(@"No network access. Hardware backends are probed locally and all charging writes are explicit, audited and recoverable.",
                                                   10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]);
    proLocalDetail.frame = NSMakeRect(14, 28, 504, 34);
    [proLocalCard addSubview:proLocalDetail];

    [tab addSubview:pro];
    g_hardware_pro_view = pro;
    basic.hidden = g_is_pro;
    pro.hidden = !g_is_pro;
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

    NSSegmentedControl *tabs = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(14, 12, 532, 28)];
    tabs.segmentCount = 6;
    tabs.trackingMode = NSSegmentSwitchTrackingSelectOne;
    tabs.controlSize = NSControlSizeSmall;
    tabs.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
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

    NSView *container = [[ClotFlippedView alloc] initWithFrame:NSMakeRect(14, 48, 532, 458)];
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
        .notify_mask = 15,
        .notify_auth_status = -1,
    };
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
    g_export_feedback_text = @"Local history only";
    g_export_feedback_error = NO;
    g_helper_is_legacy = NO;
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
    clot_export_set_result_handler(pro_ui_export_result_handler, NULL);
}

void clot_pro_ui_teardown(void) {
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
    g_helper_banner = nil;
    g_helper_banner_button = nil;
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
    for (int i = 0; i < 4; i++) g_notify_checkboxes[i] = nil;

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
    g_helper_is_legacy = NO;
}

void clot_pro_ui_set_action_handler(ClotProUIActionFn fn) {
    g_action_handler = fn;
}

void clot_pro_ui_set_helper_legacy(int32_t is_legacy) {
    g_helper_is_legacy = is_legacy != 0;
    refreshHelperCardUI();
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
    refreshHistoryUI();
    refreshRingUI();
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
    g_prefs.notify_mask = clamp_int(notify_mask, 0, 15);
    g_prefs.notify_auth_status = notify_auth_status;
    refreshPreferencesUI();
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
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:context];
            [view drawRect:bounds];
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

- (void)handleNotificationsToggle:(id)sender {
    int32_t value = switch_value((NSSwitch *)sender);
    g_prefs.notifications_enabled = value;
    emit_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, value, clamp_int(g_prefs.notify_mask, 0, 15), 0);
}

- (void)handleNotifyCheckbox:(id)sender {
    (void)sender;
    int32_t mask = 0;
    for (int i = 0; i < 4; i++) {
        NSButton *box = g_notify_checkboxes[i];
        if (box != nil && box.state == NSControlStateValueOn) {
            mask |= (1 << i);
        }
    }
    g_prefs.notify_mask = mask;
    emit_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, g_prefs.notifications_enabled != 0 ? 1 : 0, mask, 0);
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
