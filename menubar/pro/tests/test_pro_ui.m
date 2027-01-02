// Offline AppKit layout, state and callback tests for Clot Basic / Clot Pro UI.
// Never activates the application, opens hardware services or touches the network.
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>

#include "../pro_ui.m"
#include "../pro_services.h"

#if CLOT_PRO
static int g_failures = 0;
static int g_checks = 0;

static void check(BOOL condition, NSString *message) {
    g_checks++;
    if (!condition) {
        g_failures++;
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
    }
}

static int32_t g_last_action = -1;
static int32_t g_last_a = -1;
static int32_t g_last_b = -1;
static int32_t g_last_c = -1;
static int g_action_calls = 0;

static void test_action_handler(int32_t action, int32_t a, int32_t b, int32_t c) {
    g_last_action = action;
    g_last_a = a;
    g_last_b = b;
    g_last_c = c;
    g_action_calls++;
}

static int32_t g_sched_slot = -1;
static int32_t g_sched_enabled = -1;
static int32_t g_sched_mask = -1;
static int32_t g_sched_hour = -1;
static int32_t g_sched_minute = -1;
static int32_t g_sched_kind = -1;
static int32_t g_sched_arg1 = -1;
static int32_t g_sched_arg2 = -1;
static int g_schedule_calls = 0;

static void test_schedule_handler(int32_t slot, int32_t enabled, int32_t weekday_mask,
                                  int32_t hour, int32_t minute, int32_t action_kind,
                                  int32_t arg1, int32_t arg2) {
    g_sched_slot = slot;
    g_sched_enabled = enabled;
    g_sched_mask = weekday_mask;
    g_sched_hour = hour;
    g_sched_minute = minute;
    g_sched_kind = action_kind;
    g_sched_arg1 = arg1;
    g_sched_arg2 = arg2;
    g_schedule_calls++;
}

static void reset_action(void) {
    g_last_action = -1;
    g_last_a = -1;
    g_last_b = -1;
    g_last_c = -1;
    g_action_calls = 0;
}

static void reset_schedule(void) {
    g_sched_slot = -1;
    g_sched_enabled = -1;
    g_sched_mask = -1;
    g_sched_hour = -1;
    g_sched_minute = -1;
    g_sched_kind = -1;
    g_sched_arg1 = -1;
    g_sched_arg2 = -1;
    g_schedule_calls = 0;
}

static void expect_action(int32_t action, int32_t a, int32_t b, int32_t c, NSString *label) {
    BOOL ok = g_action_calls == 1 && g_last_action == action && g_last_a == a && g_last_b == b && g_last_c == c;
    check(ok, [NSString stringWithFormat:@"%@ (got calls=%d action=%d a=%d b=%d c=%d)",
               label, g_action_calls, g_last_action, g_last_a, g_last_b, g_last_c]);
}

static void expect_schedule(int32_t slot, int32_t enabled, int32_t mask, int32_t hour,
                            int32_t minute, int32_t kind, int32_t arg1, int32_t arg2,
                            NSString *label) {
    BOOL ok = g_schedule_calls == 1 &&
              g_sched_slot == slot && g_sched_enabled == enabled && g_sched_mask == mask &&
              g_sched_hour == hour && g_sched_minute == minute && g_sched_kind == kind &&
              g_sched_arg1 == arg1 && g_sched_arg2 == arg2;
    check(ok, [NSString stringWithFormat:@"%@ (got calls=%d slot=%d enabled=%d mask=%d hour=%d minute=%d kind=%d arg1=%d arg2=%d)",
               label, g_schedule_calls, g_sched_slot, g_sched_enabled, g_sched_mask,
               g_sched_hour, g_sched_minute, g_sched_kind, g_sched_arg1, g_sched_arg2]);
}

static void check_view_layout(NSView *view, NSString *path) {
    NSRect bounds = view.bounds;
    for (NSView *subview in view.subviews) {
        NSRect frame = subview.frame;
        BOOL inside = frame.size.width > 0.0 && frame.size.height > 0.0 &&
                      frame.origin.x >= -0.5 && frame.origin.y >= -0.5 &&
                      NSMaxX(frame) <= bounds.size.width + 0.5 &&
                      NSMaxY(frame) <= bounds.size.height + 0.5;
        if (!inside) {
            check(NO, [NSString stringWithFormat:@"clipping in %@: %@ frame=%@ bounds=%@",
                       path, subview, NSStringFromRect(frame), NSStringFromRect(bounds)]);
        } else {
            g_checks++;
        }
        if (![subview isKindOfClass:[NSControl class]]) {
            check_view_layout(subview, [path stringByAppendingFormat:@"/%@", NSStringFromClass([subview class])]);
        }
    }
}

static void check_all_layout(NSString *context) {
    if (g_popover_root != nil) {
        check_view_layout(g_popover_root, [context stringByAppendingString:@"/popover"]);
    }
    if (g_settings_window != nil && g_settings_window.contentView != nil) {
        check_view_layout(g_settings_window.contentView, [context stringByAppendingString:@"/settings"]);
    }
    for (int i = 0; i < 6; i++) {
        if (g_tab_views[i] != nil) {
            check_view_layout(g_tab_views[i], [context stringByAppendingFormat:@"/tab%d", i]);
        }
    }
}

static void check_visible_overlaps(NSView *view, NSString *path) {
    if (view == nil || view.hidden) return;
    NSMutableArray<NSView *> *visible = [NSMutableArray array];
    for (NSView *subview in view.subviews) {
        if (subview.hidden) continue;
        NSRect frame = subview.frame;
        if (frame.size.width <= 0.0 || frame.size.height <= 0.0) continue;
        [visible addObject:subview];
    }
    for (NSUInteger i = 0; i < visible.count; i++) {
        for (NSUInteger j = i + 1; j < visible.count; j++) {
            NSRect a = visible[i].frame;
            NSRect b = visible[j].frame;
            if (!NSIntersectsRect(a, b)) continue;
            NSRect inter = NSIntersectionRect(a, b);
            if (inter.size.width > 0.5 && inter.size.height > 0.5) {
                check(NO, [NSString stringWithFormat:@"overlap in %@: %@ %@ vs %@ %@",
                           path, visible[i], NSStringFromRect(a), visible[j], NSStringFromRect(b)]);
            } else {
                g_checks++;
            }
        }
    }
    for (NSView *subview in visible) {
        if (![subview isKindOfClass:[NSControl class]]) {
            check_visible_overlaps(subview, [path stringByAppendingFormat:@"/%@", NSStringFromClass([subview class])]);
        }
    }
}

static NSView *find_view_by_identifier(NSView *root, NSString *identifier) {
    if (root == nil) return nil;
    if ([root.accessibilityIdentifier isEqualToString:identifier]) return root;
    for (NSView *subview in root.subviews) {
        NSView *match = find_view_by_identifier(subview, identifier);
        if (match != nil) return match;
    }
    return nil;
}

static void push_basic_state(void) {
    clot_pro_ui_update_telemetry(80, 1, 1, 0, 2850, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_CHARGING, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    clot_pro_ui_update_settings(80, 0, 0, 5, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    clot_pro_ui_update_schedule(0, 1, 127, 7, 30, 1, 0, 0);
    clot_pro_ui_update_caps(1, 0, 0, 0, 0, 0);
}

static void push_pro_state(void) {
    clot_pro_ui_update_telemetry(75, 1, 1, 0, 3850, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    clot_pro_ui_update_settings(75, 1, 1, 15, 1, 25, 1, 42, 600, 20, 90, 1, 1, 2);
    clot_pro_ui_update_schedule(0, 1, 127, 7, 30, 2, 20, 0);
    clot_pro_ui_update_caps(1, 1, 1, 0, 1, 1);
}

static void test_sparkline_axis_bounds(void) {
    double minValue = -1.0;
    double maxValue = -1.0;

    sparkline_compute_axis_bounds(0, @[@100], &minValue, &maxValue);
    check(fabs(minValue - 99.0) < 0.0001 && fabs(maxValue - 100.0) < 0.0001,
          @"sparkline constant 100% bounds are 99..100");

    sparkline_compute_axis_bounds(0, @[@0], &minValue, &maxValue);
    check(fabs(minValue - 0.0) < 0.0001 && fabs(maxValue - 1.0) < 0.0001,
          @"sparkline constant 0% bounds are 0..1");

    sparkline_compute_axis_bounds(0, @[@98, @100], &minValue, &maxValue);
    check(maxValue <= 100.0 && minValue >= 0.0,
          @"sparkline [98, 100] bounds stay within 0..100");
}

static void test_helper_legacy_ui(void) {
    clot_pro_ui_init(1);
    push_pro_state();
    check(clot_pro_ui_test_build_views() == 1, @"helper legacy build views");

    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
    clot_pro_ui_set_helper_legacy(1);
    check([g_helper_primary_button.title isEqualToString:@"Managed Locally"],
          @"legacy helper button title");
    check(!g_helper_primary_button.enabled, @"legacy helper button disabled");
    check([g_helper_detail_label.stringValue isEqualToString:
           @"Running as a local LaunchDaemon. Uninstall with: sudo packaging/uninstall-pro-helper.sh"],
          @"legacy helper detail explains local uninstall");

    clot_pro_ui_set_helper_legacy(0);
    check([g_helper_primary_button.title isEqualToString:@"Uninstall Helper…"],
          @"bundle helper button title restored");
    check(g_helper_primary_button.enabled, @"bundle helper button enabled restored");
    check([g_helper_detail_label.stringValue isEqualToString:@"The Clot Pro Helper is enabled and ready."],
          @"bundle helper detail restored");
    clot_pro_ui_teardown();
    check(!g_helper_is_legacy, @"teardown clears legacy helper flag");
}

static void test_defaults_and_clock(void) {
    const char *key = "ClotProUITestIntegerKey";
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[NSString stringWithUTF8String:key]];
    check(clot_pro_defaults_get_int(key, 42) == 42, @"defaults fallback when absent");
    check(clot_pro_defaults_get_int(NULL, 7) == 7, @"defaults null key fallback");
    clot_pro_defaults_set_int(key, 123);
    check(clot_pro_defaults_get_int(key, 42) == 123, @"defaults set/get positive");
    clot_pro_defaults_set_int(key, 0);
    check(clot_pro_defaults_get_int(key, 42) == 0, @"defaults set/get zero");
    clot_pro_defaults_set_int(key, -7);
    check(clot_pro_defaults_get_int(key, 42) == -7, @"defaults set/get negative");
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[NSString stringWithUTF8String:key]];
    clot_pro_defaults_set_int(NULL, 5);
    clot_pro_defaults_set_int("", 5);

    int64_t epoch_min = 0;
    int32_t weekday = -1;
    int32_t minute_of_day = -1;
    int32_t ok = clot_pro_local_clock(&epoch_min, &weekday, &minute_of_day);
    check(ok == 1, @"local clock returns success");
    check(epoch_min > 20000000, @"local clock epoch minutes plausible");
    check(weekday >= 0 && weekday <= 6, @"local clock weekday 0..6");
    check(minute_of_day >= 0 && minute_of_day < 1440, @"local clock minute of day 0..1439");
    check(clot_pro_local_clock(NULL, NULL, NULL) == 1, @"local clock accepts null outputs");
}

static void test_basic(void) {
    clot_pro_ui_init(0);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_basic_state();

    check(clot_pro_ui_test_build_views() == 1, @"basic build views succeeds");
    check(clot_pro_ui_test_build_views() == 1, @"basic build views idempotent");

    check([g_title_label.stringValue isEqualToString:@"Clot Basic"], @"basic title");
    check([g_soc_label.stringValue isEqualToString:@"80%"], @"basic soc");
    check([g_power_label.stringValue isEqualToString:@"Charging"], @"basic power state");
    check([g_temp_value.stringValue isEqualToString:@"28.5 °C"], @"basic temperature");
    check([g_batt_power_value.stringValue isEqualToString:@"+14.2 W"], @"basic battery power");
    check([g_health_value.stringValue isEqualToString:@"97%"], @"basic health");
    check([g_cycles_value.stringValue isEqualToString:@"132"], @"basic cycles");
    check([g_limit_readout.stringValue isEqualToString:@"80%"], @"basic limit readout");
    check(g_limit_slider.minValue == 80.0 && g_limit_slider.maxValue == 100.0, @"basic slider bounds");
    check(g_limit_slider.doubleValue == 80.0, @"basic slider value");
    check(!g_limit_slider.continuous && !g_settings_limit_slider.continuous,
          @"limit sliders are non-continuous");
    check([g_preset_buttons[0].title isEqualToString:@"80%"] &&
          [g_preset_buttons[1].title isEqualToString:@"85%"] &&
          [g_preset_buttons[2].title isEqualToString:@"90%"] &&
          [g_preset_buttons[3].title isEqualToString:@"100%"], @"basic preset titles");
    check(g_preset_buttons[0].tag == 80 && g_preset_buttons[1].tag == 85 &&
          g_preset_buttons[2].tag == 90 && g_preset_buttons[3].tag == 100, @"basic preset tags");
    check([g_mode_headline.stringValue isEqualToString:@"Charging to 80%"], @"basic mode headline");
    check([g_backend_badge.stringValue isEqualToString:@"PowerUI (macOS setting)"], @"basic backend badge honest");
    check(g_mismatch_banner.hidden, @"basic mismatch banner hidden");
    check(g_helper_banner.hidden && g_helper_banner_button.hidden, @"basic helper banner hidden");
    check(g_discharge_button.hidden, @"basic discharge button hidden");
    check(g_allow_below_row.hidden && !g_allow_below_switch.enabled, @"basic allow below hidden");
    check(g_stop_sleep_row.hidden && !g_stop_sleep_switch.enabled, @"basic stop sleep hidden");
    check(g_auto_discharge_row.hidden && !g_auto_discharge_switch.enabled, @"basic auto discharge hidden");
    check(!g_cal_basic_note.hidden && g_cal_pro_view.hidden, @"basic calibration note");
    check(!g_hardware_basic_view.hidden && g_hardware_pro_view.hidden, @"basic hardware summary");
    check([g_basic_edition_summary.stringValue isEqualToString:@"Clot Basic — Unprivileged PowerUI, no service"],
          @"basic edition summary");
    check([g_heat_detail_label.stringValue containsString:@"Basic"], @"basic heat detail");
    check_all_layout(@"basic");

    // Slider + presets.
    g_limit_slider.doubleValue = 85.0;
    reset_action();
    [g_controller handleLimitSlider:g_limit_slider];
    expect_action(CLOT_UI_ACTION_SET_LIMIT, 85, 0, 0, @"basic slider action");
    check([g_limit_readout.stringValue isEqualToString:@"85%"], @"basic slider readout updates");

    reset_action();
    [g_controller handlePreset:g_preset_buttons[3]];
    expect_action(CLOT_UI_ACTION_SET_LIMIT, 100, 0, 0, @"basic preset action");
    check([g_limit_readout.stringValue isEqualToString:@"100%"], @"basic preset readout updates");

    // Non-continuous sliders deliver their action only on tracking completion.
    g_limit_slider.doubleValue = 90.0;
    reset_action();
    [g_limit_slider sendAction:g_limit_slider.action to:g_limit_slider.target];
    expect_action(CLOT_UI_ACTION_SET_LIMIT, 90, 0, 0, @"popover slider sendAction commits once");
    check([g_limit_readout.stringValue isEqualToString:@"90%"], @"popover slider readout updates");
    check([g_settings_limit_readout.stringValue isEqualToString:@"90%"], @"settings slider readout mirrors");
    check(g_set.charge_limit == 90, @"popover slider commit updates state");

    g_settings_limit_slider.doubleValue = 95.0;
    reset_action();
    [g_settings_limit_slider sendAction:g_settings_limit_slider.action to:g_settings_limit_slider.target];
    expect_action(CLOT_UI_ACTION_SET_LIMIT, 95, 0, 0, @"settings slider sendAction commits once");
    check([g_settings_limit_readout.stringValue isEqualToString:@"95%"], @"settings slider readout updates");

    // Quick actions.
    reset_action();
    [g_controller handleTopUp:g_topup_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_TOPUP, 0, 0, 0, @"basic top up action");
    reset_action();
    [g_controller handlePause:g_pause_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_PAUSE, 0, 0, 0, @"basic pause action");
    reset_action();
    [g_controller handleRefresh:g_refresh_button];
    expect_action(CLOT_UI_ACTION_REFRESH, 0, 0, 0, @"basic refresh action");
    reset_action();
    [g_controller handleQuit:g_quit_button];
    expect_action(CLOT_UI_ACTION_QUIT, 0, 0, 0, @"basic quit action");
    reset_action();
    check(clot_pro_ui_test_trigger_action(CLOT_UI_ACTION_REFRESH, 0, 0, 0) == 1, @"test trigger returns 1");
    expect_action(CLOT_UI_ACTION_REFRESH, 0, 0, 0, @"test trigger callback");

    // Settings window tab navigation.
    clot_pro_ui_open_settings(3);
    check(g_selected_tab == 3, @"open settings selects tab 3");
    check(g_tab_control.selectedSegment == 3, @"tab control reflects tab 3");
    check(!g_tab_views[3].hidden && g_tab_views[0].hidden && g_tab_views[4].hidden, @"tab visibility");
    [g_settings_window orderOut:nil];

    // Schedule editor in Basic.
    clot_pro_ui_update_schedule(0, 1, 31, 7, 30, 0, 80, 0);
    check([g_schedule_summary.stringValue containsString:@"Weekdays"], @"schedule summary weekdays");
    check([g_schedule_summary.stringValue containsString:@"07:30"], @"schedule summary time");
    check([g_schedule_summary.stringValue containsString:@"Limit 80%"], @"schedule summary action");
    check(switch_value(g_schedule_enabled_switch) == 1, @"schedule editor enabled");
    check(selected_tag(g_schedule_weekday_popup) == 31, @"schedule editor weekday");
    check(selected_tag(g_schedule_hour_popup) == 7, @"schedule editor hour");
    check(selected_tag(g_schedule_minute_popup) == 30, @"schedule editor minute");
    check(selected_tag(g_schedule_action_popup) == 0, @"schedule editor action");
    check(selected_tag(g_schedule_target_popup) == 80, @"schedule editor target");

    g_schedule_enabled_switch.state = NSControlStateValueOn;
    select_popup_tag(g_schedule_weekday_popup, 96);
    select_popup_tag(g_schedule_hour_popup, 9);
    select_popup_tag(g_schedule_minute_popup, 15);
    select_popup_tag(g_schedule_action_popup, 3);
    [g_controller handleScheduleActionChange:g_schedule_action_popup];
    select_popup_tag(g_schedule_target_popup, 70);
    select_popup_tag(g_schedule_upper_popup, 90);
    reset_schedule();
    [g_controller handleScheduleSave:g_schedule_save_button];
    expect_schedule(0, 1, 96, 9, 15, 3, 70, 90, @"basic schedule save");
    check(g_schedule_draft_dirty, @"save keeps draft dirty until Blood validates");
    check([g_schedule_summary.stringValue containsString:@"Weekdays"],
          @"schedule summary keeps committed state until Blood validates");
    clot_pro_ui_schedule_save_result(0, 0, "Invalid schedule range or time");
    check(g_schedule_draft_dirty, @"rejected save keeps draft dirty");
    check(!g_schedule_error_label.hidden &&
          [g_schedule_error_label.stringValue isEqualToString:@"Invalid schedule range or time"],
          @"rejected save shows inline error");
    check(selected_tag(g_schedule_hour_popup) == 9 && selected_tag(g_schedule_target_popup) == 70 &&
          selected_tag(g_schedule_upper_popup) == 90, @"rejected save preserves draft editor");
    clot_pro_ui_update_schedule(0, 1, 96, 9, 15, 3, 70, 90);
    check([g_schedule_summary.stringValue containsString:@"Weekends"], @"schedule summary after save");
    check([g_schedule_summary.stringValue containsString:@"Sailing 70–90%"], @"schedule summary sailing action");
    check(selected_tag(g_schedule_hour_popup) == 9 && g_schedule_draft_dirty,
          @"refresh keeps rejected draft editor");
    clot_pro_ui_schedule_save_result(0, 1, NULL);
    check(!g_schedule_draft_dirty, @"accepted save clears draft dirty");
    check(g_schedule_error_label.hidden && [g_schedule_error_label.stringValue isEqualToString:@""],
          @"accepted save clears inline error");
    check(selected_tag(g_schedule_hour_popup) == 9 && selected_tag(g_schedule_action_popup) == 3 &&
          selected_tag(g_schedule_target_popup) == 70, @"accepted save reloads committed editor");

    g_slot_selector.selectedSegment = 2;
    [g_controller handleSlotChange:g_slot_selector];
    check(g_selected_slot == 2, @"slot change selects slot 2");
    check(switch_value(g_schedule_enabled_switch) == 0, @"slot 2 default disabled");
    check(selected_tag(g_schedule_action_popup) == 1, @"slot 2 default top up");
    clot_pro_ui_update_schedule(1, 1, 127, 22, 45, 1, 0, 0);
    check([g_schedule_summary.stringValue containsString:@"Daily"], @"schedule summary daily");
    check([g_schedule_summary.stringValue containsString:@"22:45"], @"schedule summary 22:45");
    check([g_schedule_summary.stringValue containsString:@"Top Up to 100%"], @"schedule summary top up");
    clot_pro_ui_update_schedule(99, 1, 127, 1, 0, 1, 0, 0);

    // Schedule draft protection: a refresh tick updates committed summaries but
    // must not clobber the slot currently being edited.
    g_slot_selector.selectedSegment = 2;
    [g_controller handleSlotChange:g_slot_selector];
    clot_pro_ui_update_schedule(2, 1, 127, 7, 30, 1, 0, 0);
    select_popup_tag(g_schedule_hour_popup, 11);
    select_popup_tag(g_schedule_action_popup, 0);
    [g_controller handleScheduleActionChange:g_schedule_action_popup];
    select_popup_tag(g_schedule_target_popup, 85);
    check(g_schedule_draft_dirty, @"schedule edit marks draft dirty");
    clot_pro_ui_update_schedule(2, 1, 31, 6, 15, 1, 0, 0);
    check([g_schedule_summary.stringValue containsString:@"06:15"], @"refresh updates committed schedule summary");
    check(selected_tag(g_schedule_hour_popup) == 11, @"refresh preserves draft hour");
    check(selected_tag(g_schedule_action_popup) == 0, @"refresh preserves draft action");
    check(selected_tag(g_schedule_target_popup) == 85, @"refresh preserves draft target");
    check(g_schedule_draft_dirty, @"refresh does not clear draft dirty state");
    reset_schedule();
    [g_controller handleScheduleSave:g_schedule_save_button];
    expect_schedule(2, 1, 127, 11, 30, 0, 85, 0, @"draft schedule save emits draft values");
    check(g_schedule_draft_dirty, @"schedule save keeps draft dirty until validation");
    check([g_schedule_summary.stringValue containsString:@"06:15"],
          @"schedule save does not overwrite committed state before validation");
    clot_pro_ui_update_schedule(2, 1, 127, 11, 30, 0, 85, 0);
    check([g_schedule_summary.stringValue containsString:@"11:30"], @"validated schedule push updates summary");
    clot_pro_ui_schedule_save_result(2, 1, NULL);
    check(!g_schedule_draft_dirty, @"accepted save clears draft dirty");
    check(selected_tag(g_schedule_hour_popup) == 11 && selected_tag(g_schedule_target_popup) == 85,
          @"validated schedule push reloads editor");

    // Telemetry unavailable sentinels and negative battery power.
    clot_pro_ui_update_telemetry(-1, 0, 0, 1, INT32_MIN, INT32_MIN, INT32_MIN, -1, -1);
    check([g_soc_label.stringValue isEqualToString:@"—"], @"unavailable soc");
    check([g_temp_value.stringValue isEqualToString:@"—"], @"unavailable temperature");
    check([g_batt_power_value.stringValue isEqualToString:@"—"], @"unavailable battery power");
    check([g_health_value.stringValue isEqualToString:@"—"], @"unavailable health");
    check([g_cycles_value.stringValue isEqualToString:@"—"], @"unavailable cycles");
    check([g_power_label.stringValue isEqualToString:@"On Battery · Stale"], @"stale battery state");
    clot_pro_ui_update_telemetry(40, 0, 0, 0, 2850, -6800, -1000, 90, 50);
    check([g_batt_power_value.stringValue isEqualToString:@"-6.8 W"], @"negative battery power formatting");
    check([g_power_label.stringValue isEqualToString:@"On Battery"], @"battery state");
    clot_pro_ui_update_telemetry(40, 0, 0, 0, -500, -6800, -1000, 90, 50);
    check([g_temp_value.stringValue isEqualToString:@"-5.0 °C"], @"negative temperature formatting");

    // Clamped hint and backend / mode transparency.
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 1, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check(!g_limit_hint.hidden && [g_limit_hint.stringValue isEqualToString:@"Clamped to 80%"],
          @"popover clamped hint");
    check(!g_settings_limit_hint.hidden && [g_settings_limit_hint.stringValue isEqualToString:@"Clamped to 80%"],
          @"settings clamped hint");

    clot_pro_ui_update_engine(CLOT_UI_MODE_SAILING, CLOT_UI_BACKEND_TAHOE, 26,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Sailing 75–80%"], @"sailing headline");
    check([g_backend_badge.stringValue isEqualToString:@"Tahoe SMC"], @"tahoe <27 badge");
    clot_pro_ui_update_engine(CLOT_UI_MODE_SAILING, CLOT_UI_BACKEND_TAHOE, 27,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_backend_badge.stringValue isEqualToString:@"Tahoe SMC (discharge only)"], @"tahoe 27 badge");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_GOLDENGATE, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_backend_badge.stringValue isEqualToString:@"GoldenGate SMC"], @"goldengate badge");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_PREFERENCES, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_backend_badge.stringValue isEqualToString:@"Preferences (software fallback)"], @"preferences badge");
    check([g_backend_badge.textColor isEqual:clot_amber_color()], @"preferences amber color");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_NONE, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_backend_badge.stringValue isEqualToString:@"No active backend"], @"no backend badge");

    // Observation-only startup mode: clear banner and explicit authorization.
    clot_pro_ui_update_engine(CLOT_UI_MODE_OBSERVING, CLOT_UI_BACKEND_TAHOE, 27,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Observing macOS Limit"], @"observing headline");
    check(!g_control_banner.hidden &&
          [g_control_banner.stringValue isEqualToString:@"Observing macOS Limit"], @"observing banner");
    check(!g_control_action_button.hidden &&
          [g_control_action_button.title isEqualToString:@"Enable Charge Control"],
          @"observing authorize button title");
    reset_action();
    [g_controller handleControlAction:g_control_action_button];
    expect_action(CLOT_UI_ACTION_AUTHORIZE_CONTROL, 0, 0, 0, @"observing authorize action");

    // Suspended recovery mode: mismatch-storm recovery banner.
    clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_TAHOE, 27,
                              80, 80, 100, 75, 100, 0, 1,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check(!g_control_banner.hidden &&
          [g_control_banner.stringValue isEqualToString:@"Charging writes paused — review settings"],
          @"suspended recovery banner");
    check(!g_control_action_button.hidden &&
          [g_control_action_button.title isEqualToString:@"Resume Control"],
          @"suspended resume button title");
    reset_action();
    [g_controller handleControlAction:g_control_action_button];
    expect_action(CLOT_UI_ACTION_ACKNOWLEDGE_RECOVERY, 0, 0, 0, @"suspended recovery acknowledge action");

    clot_pro_ui_update_telemetry(80, 1, 1, 0, 3800, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_HEAT_PROTECT, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 1,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Heat Protection · 38°C"], @"heat headline");
    check([g_battery_ring_view.subtitle isEqualToString:@"High Temp Alert"],
          @"basic heat ring subtitle honest alert");
    check(![g_battery_ring_view.subtitle containsString:@"Thermal Hold"] &&
          ![g_battery_ring_view.etaText containsString:@"Thermal Hold"] &&
          ![g_battery_ring_view.etaText containsString:@"Thermal hold"],
          @"basic heat ring never claims thermal hold");
    check([g_battery_ring_view.etaText isEqualToString:@"High Temp Alert"],
          @"basic heat ring eta label honest alert");
    check(![g_mode_headline.stringValue localizedCaseInsensitiveContainsString:@"paused"] &&
          ![g_mode_headline.stringValue localizedCaseInsensitiveContainsString:@"hold"],
          @"basic heat headline never claims paused");
    check(g_control_banner.hidden && g_control_action_button.hidden, @"control banner hidden outside observing/suspended");
    check(!g_mismatch_banner.hidden && [g_mismatch_banner.stringValue containsString:@"mismatch storm"],
          @"mismatch storm banner");
    clot_pro_ui_update_engine(CLOT_UI_MODE_CALIBRATION, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 2, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Calibration · Step 2/4"], @"calibration headline");
    clot_pro_ui_update_engine(CLOT_UI_MODE_TOPUP, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 1, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Top Up to 100%"], @"top up headline");
    check([g_topup_button.title isEqualToString:@"Stop Top Up"], @"top up active title");
    clot_pro_ui_update_engine(CLOT_UI_MODE_DEFERRED_APPLE_CAL, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Apple Calibration Deferred"], @"deferred apple cal headline");
    clot_pro_ui_update_engine(CLOT_UI_MODE_PAUSED, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 1);
    check([g_power_label.stringValue isEqualToString:@"On AC · Paused"], @"paused power state");
    check([g_pause_button.title isEqualToString:@"Resume"], @"resume button title");

    // Settings controls update in Basic even while Pro rows stay hidden.
    clot_pro_ui_update_settings(75, 1, 1, 15, 1, 25, 1, 42, 600, 20, 90, 1, 1, 2);
    check(switch_value(g_allow_below_switch) == 1, @"settings allow below value");
    check(switch_value(g_keep_awake_switch) == 1, @"settings keep awake value");
    check(switch_value(g_stop_sleep_switch) == 1, @"settings stop sleep value");
    check(switch_value(g_sailing_switch) == 1, @"settings sailing value");
    check(switch_value(g_auto_discharge_switch) == 1, @"settings auto discharge value");
    check(switch_value(g_heat_switch) == 1, @"settings heat value");
    check(g_sailing_delta_slider.doubleValue == 15.0, @"settings sailing delta slider");
    check([g_sailing_delta_readout.stringValue isEqualToString:@"15%"], @"settings sailing delta readout");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 80%"], @"basic sailing lower readout respects 80 floor");
    check(g_discharge_floor_slider.doubleValue == 25.0, @"settings discharge floor slider");
    check([g_discharge_floor_readout.stringValue isEqualToString:@"25%"], @"settings discharge floor readout");
    check(g_heat_temp_slider.doubleValue == 42.0, @"settings heat temp slider");
    check([g_heat_temp_readout.stringValue isEqualToString:@"42°C"], @"settings heat temp readout");
    check(selected_tag(g_heat_hysteresis_popup) == 600, @"settings heat hysteresis popup");
    check(selected_tag(g_cal_reserve_popup) == 20, @"settings cal reserve popup");
    check(selected_tag(g_cal_hold_popup) == 90, @"settings cal hold popup");
    check(g_led_control.selectedSegment == 2, @"settings led selection");
    check(g_auto_discharge_row.hidden, @"basic auto discharge remains hidden");
    check_all_layout(@"basic-after-updates");

    clot_pro_ui_toggle_popover(NULL);
    clot_pro_ui_close_popover();
}

static void test_pro(void) {
    clot_pro_ui_init(1);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_pro_state();

    check(clot_pro_ui_test_build_views() == 1, @"pro build views succeeds");
    check([g_title_label.stringValue isEqualToString:@"Clot Pro"], @"pro title");
    check([g_soc_label.stringValue isEqualToString:@"75%"], @"pro soc");
    check([g_limit_readout.stringValue isEqualToString:@"75%"], @"pro limit readout");
    check(g_limit_slider.minValue == 20.0 && g_limit_slider.maxValue == 100.0, @"pro slider bounds");
    check(g_limit_slider.doubleValue == 75.0, @"pro slider value");
    check([g_preset_buttons[0].title isEqualToString:@"60%"] &&
          [g_preset_buttons[1].title isEqualToString:@"75%"] &&
          [g_preset_buttons[2].title isEqualToString:@"80%"] &&
          [g_preset_buttons[3].title isEqualToString:@"100%"], @"pro preset titles");
    check(g_preset_buttons[0].tag == 60 && g_preset_buttons[1].tag == 75 &&
          g_preset_buttons[2].tag == 80 && g_preset_buttons[3].tag == 100, @"pro preset tags");
    check(!g_discharge_button.hidden, @"pro discharge visible");
    check(!g_allow_below_row.hidden && g_allow_below_switch.enabled, @"pro allow below visible");
    check(!g_stop_sleep_row.hidden && g_stop_sleep_switch.enabled, @"pro stop sleep visible");
    check(!g_auto_discharge_row.hidden && g_auto_discharge_switch.enabled, @"pro auto discharge visible");
    check(g_cal_basic_note.hidden && !g_cal_pro_view.hidden, @"pro calibration view");
    check(g_hardware_basic_view.hidden && !g_hardware_pro_view.hidden, @"pro hardware view");
    check([g_heat_detail_label.stringValue containsString:@"Pauses"], @"pro heat detail");
    check(!g_helper_banner.hidden && !g_helper_banner_button.hidden, @"pro helper banner visible");
    check([g_helper_banner.stringValue isEqualToString:@"Approval required\nEnable in Login Items."],
          @"pro helper banner concise approval text");
    check(![g_helper_banner.stringValue containsString:@"not supported on this Mac"],
          @"pro helper banner omits stale unsupported claim");
    check([g_helper_status_label.stringValue isEqualToString:@"Approval required"], @"pro helper status");
    check([g_helper_primary_button.title isEqualToString:@"Open Login Items…"], @"pro helper action title");
    check([g_backend_badge.stringValue isEqualToString:@"Tahoe SMC (discharge only)"], @"pro tahoe 27 badge");
    check([g_mode_headline.stringValue isEqualToString:@"Idle · Limit 75%"], @"pro idle headline");
    check([g_cap_powerui_label.stringValue isEqualToString:@"Available"], @"cap powerui");
    check([g_cap_goldengate_label.stringValue isEqualToString:@"Available"], @"cap goldengate");
    check([g_cap_tahoe_label.stringValue isEqualToString:@"Available"], @"cap tahoe");
    check([g_cap_preferences_label.stringValue isEqualToString:@"Not available"], @"cap preferences");
    check([g_cap_led_label.stringValue isEqualToString:@"Available"], @"cap led");
    check(g_led_control.enabled && g_led_control.selectedSegment == 2, @"led control state");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 60%"], @"pro sailing lower");
    check(g_sailing_delta_slider.maxValue == 80.0, @"pro sailing delta max 80");
    check(!g_limit_slider.continuous && !g_settings_limit_slider.continuous,
          @"pro limit sliders are non-continuous");
    g_settings_limit_slider.doubleValue = 80.0;
    reset_action();
    [g_settings_limit_slider sendAction:g_settings_limit_slider.action to:g_settings_limit_slider.target];
    expect_action(CLOT_UI_ACTION_SET_LIMIT, 80, 0, 0, @"pro settings slider sendAction commits");
    check_all_layout(@"pro");

    // Calibration progress.
    check([g_cal_status_label.stringValue isEqualToString:@"Calibration idle"], @"pro calibration idle status");
    check([g_cal_toggle_button.title isEqualToString:@"Start Calibration"], @"pro calibration start title");
    check(g_cal_toggle_button.enabled, @"pro calibration start enabled in idle");
    clot_pro_ui_update_engine(CLOT_UI_MODE_HEAT_PROTECT, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    check([g_cal_toggle_button.title isEqualToString:@"Start Calibration"] &&
          !g_cal_toggle_button.enabled,
          @"pro calibration start disabled during heat protect");
    clot_pro_ui_update_engine(CLOT_UI_MODE_HEAT_PROTECT, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 2, 0, 0, 0);
    check([g_cal_toggle_button.title isEqualToString:@"Cancel Calibration"] &&
          g_cal_toggle_button.enabled,
          @"pro active calibration cancel stays enabled during heat protect");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    check([g_cal_toggle_button.title isEqualToString:@"Start Calibration"] &&
          g_cal_toggle_button.enabled,
          @"pro calibration start re-enabled in normal mode");
    clot_pro_ui_update_engine(CLOT_UI_MODE_CALIBRATION, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 2, 0, 0, 0);
    check([g_cal_status_label.stringValue containsString:@"Step 2/4"], @"pro calibration running status");
    check([g_cal_toggle_button.title isEqualToString:@"Cancel Calibration"], @"pro calibration cancel title");
    check([g_cal_step_boxes[1].borderOverride isEqual:clot_accent_color()], @"pro calibration active step border uses accent");
    check([g_cal_step_labels[1].textColor isEqual:clot_alert_text_color()], @"pro calibration active step text uses alert text color");
    check([g_cal_step_boxes[0].borderOverride isEqual:[NSColor labelColor]], @"pro calibration completed step");
    check([g_mode_headline.stringValue isEqualToString:@"Calibration · Step 2/4"], @"pro calibration headline");

    // Active calibration stays visible and protected through recovery
    // suspension and observation-only mode; conflicting quick actions are
    // disabled while the calibration toggle still cancels the run.
    clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 2, 0, 0, 0);
    check([g_cal_status_label.stringValue containsString:@"Step 2/4"] &&
          ![g_cal_status_label.stringValue isEqualToString:@"Calibration idle"],
          @"suspended active calibration status shows step 2/4");
    check([g_cal_toggle_button.title isEqualToString:@"Cancel Calibration"] &&
          g_cal_toggle_button.enabled,
          @"suspended active calibration toggle cancels");
    check(!g_pause_button.enabled && !g_topup_button.enabled && !g_discharge_button.enabled,
          @"suspended active calibration disables conflicting quick actions");
    check([g_cal_step_boxes[1].borderOverride isEqual:clot_accent_color()],
          @"suspended active calibration highlights current step");
    reset_action();
    [g_controller handleCalToggle:g_cal_toggle_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_CALIBRATION, 0, 0, 0,
                  @"suspended active calibration toggle action");

    clot_pro_ui_update_engine(CLOT_UI_MODE_OBSERVING, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 2, 0, 0, 0);
    check([g_cal_status_label.stringValue containsString:@"Step 2/4"] &&
          ![g_cal_status_label.stringValue isEqualToString:@"Calibration idle"],
          @"observing active calibration status shows step 2/4");
    check([g_cal_toggle_button.title isEqualToString:@"Cancel Calibration"] &&
          g_cal_toggle_button.enabled,
          @"observing active calibration toggle cancels");
    check(!g_pause_button.enabled && !g_topup_button.enabled && !g_discharge_button.enabled,
          @"observing active calibration disables conflicting quick actions");

    clot_pro_ui_update_engine(CLOT_UI_MODE_OBSERVING, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    check([g_cal_status_label.stringValue isEqualToString:@"Calibration idle"],
          @"observing inactive calibration returns to idle status");
    check([g_cal_toggle_button.title isEqualToString:@"Start Calibration"],
          @"observing inactive calibration toggle starts");
    check(g_pause_button.enabled && g_topup_button.enabled && g_discharge_button.enabled,
          @"observing inactive calibration re-enables quick actions");

    // Quick actions.
    reset_action();
    [g_controller handleDischarge:g_discharge_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_DISCHARGE, 70, 0, 0, @"pro discharge action uses target");

    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 0, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    reset_action();
    [g_controller handleDischarge:g_discharge_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_DISCHARGE, 25, 0, 0, @"pro discharge action falls back to floor");

    // An active discharge can only be stopped; never start a new manual discharge.
    clot_pro_ui_update_engine(CLOT_UI_MODE_DISCHARGING, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 1, 0);
    check([g_discharge_button.title isEqualToString:@"Stop Discharge"], @"pro stop discharge title");
    reset_action();
    [g_controller handleDischarge:g_discharge_button];
    expect_action(CLOT_UI_ACTION_STOP_DISCHARGE, 0, 0, 0, @"pro explicit stop discharge action");

    g_allow_below_switch.state = NSControlStateValueOff;
    reset_action();
    [g_controller handleAllowBelow80:g_allow_below_switch];
    expect_action(CLOT_UI_ACTION_SET_ALLOW_BELOW_80, 0, 0, 0, @"pro allow below off");
    g_allow_below_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleAllowBelow80:g_allow_below_switch];
    expect_action(CLOT_UI_ACTION_SET_ALLOW_BELOW_80, 1, 0, 0, @"pro allow below on");

    g_keep_awake_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleKeepAwake:g_keep_awake_switch];
    expect_action(CLOT_UI_ACTION_SET_KEEP_AWAKE, 1, 0, 0, @"pro keep awake");

    g_stop_sleep_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleStopOnSleep:g_stop_sleep_switch];
    expect_action(CLOT_UI_ACTION_SET_STOP_ON_SLEEP, 1, 0, 0, @"pro stop on sleep");

    g_sailing_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleSailingSwitch:g_sailing_switch];
    expect_action(CLOT_UI_ACTION_SET_SAILING, 1, 15, 0, @"pro sailing switch");
    g_sailing_delta_slider.doubleValue = 20.0;
    reset_action();
    [g_controller handleSailingDelta:g_sailing_delta_slider];
    expect_action(CLOT_UI_ACTION_SET_SAILING, 1, 20, 0, @"pro sailing delta");
    check([g_sailing_delta_readout.stringValue isEqualToString:@"20%"], @"pro sailing delta readout");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 55%"], @"pro sailing lower updates");
    g_sailing_delta_slider.doubleValue = 80.0;
    reset_action();
    [g_controller handleSailingDelta:g_sailing_delta_slider];
    expect_action(CLOT_UI_ACTION_SET_SAILING, 1, 80, 0, @"pro sailing delta clamps to 80");
    check([g_sailing_delta_readout.stringValue isEqualToString:@"80%"], @"pro sailing delta 80 readout");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 20%"], @"pro sailing lower supports 20–100%");

    g_auto_discharge_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleAutoDischargeSwitch:g_auto_discharge_switch];
    expect_action(CLOT_UI_ACTION_SET_AUTO_DISCHARGE, 1, 25, 0, @"pro auto discharge switch");
    g_discharge_floor_slider.doubleValue = 30.0;
    reset_action();
    [g_controller handleDischargeFloorSlider:g_discharge_floor_slider];
    expect_action(CLOT_UI_ACTION_SET_AUTO_DISCHARGE, 1, 30, 0, @"pro discharge floor");
    check([g_discharge_floor_readout.stringValue isEqualToString:@"30%"], @"pro discharge floor readout");

    g_heat_switch.state = NSControlStateValueOff;
    reset_action();
    [g_controller handleHeatSwitch:g_heat_switch];
    expect_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, 0, 42, 600, @"pro heat switch");
    g_heat_temp_slider.doubleValue = 40.0;
    reset_action();
    [g_controller handleHeatTempSlider:g_heat_temp_slider];
    expect_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, 0, 40, 600, @"pro heat temp");
    check([g_heat_temp_readout.stringValue isEqualToString:@"40°C"], @"pro heat temp readout");
    select_popup_tag(g_heat_hysteresis_popup, 180);
    reset_action();
    [g_controller handleHeatHysteresis:g_heat_hysteresis_popup];
    expect_action(CLOT_UI_ACTION_SET_HEAT_PROTECT, 0, 40, 180, @"pro heat hysteresis");

    select_popup_tag(g_cal_reserve_popup, 25);
    reset_action();
    [g_controller handleCalReserve:g_cal_reserve_popup];
    expect_action(CLOT_UI_ACTION_SET_CALIBRATION_CFG, 25, 90, 0, @"pro cal reserve");
    select_popup_tag(g_cal_hold_popup, 120);
    reset_action();
    [g_controller handleCalHold:g_cal_hold_popup];
    expect_action(CLOT_UI_ACTION_SET_CALIBRATION_CFG, 25, 120, 0, @"pro cal hold");

    reset_action();
    [g_controller handleCalToggle:g_cal_toggle_button];
    expect_action(CLOT_UI_ACTION_TOGGLE_CALIBRATION, 0, 0, 0, @"pro calibration toggle");

    g_led_control.selectedSegment = 3;
    reset_action();
    [g_controller handleLedControl:g_led_control];
    expect_action(CLOT_UI_ACTION_SET_MAGSAFE_LED, 3, 0, 0, @"pro led control");

    reset_action();
    [g_controller handleHelperPrimary:g_helper_primary_button];
    expect_action(CLOT_UI_ACTION_HELPER, CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, @"pro helper action");
    reset_action();
    [g_controller handleOpenLoginItems:g_open_login_items_button];
    expect_action(CLOT_UI_ACTION_OPEN_LOGIN_ITEMS, 0, 0, 0, @"pro open login items");

    // Pro schedules, including Discharge and Sailing.
    clot_pro_ui_update_schedule(0, 1, 31, 8, 15, 2, 25, 0);
    check([g_schedule_summary.stringValue containsString:@"Discharge to 25%"], @"pro schedule summary discharge");
    check(selected_tag(g_schedule_action_popup) == 2, @"pro schedule editor discharge");
    g_schedule_enabled_switch.state = NSControlStateValueOn;
    select_popup_tag(g_schedule_weekday_popup, 127);
    select_popup_tag(g_schedule_hour_popup, 6);
    select_popup_tag(g_schedule_minute_popup, 0);
    select_popup_tag(g_schedule_action_popup, 3);
    [g_controller handleScheduleActionChange:g_schedule_action_popup];
    select_popup_tag(g_schedule_target_popup, 70);
    select_popup_tag(g_schedule_upper_popup, 90);
    reset_schedule();
    [g_controller handleScheduleSave:g_schedule_save_button];
    expect_schedule(0, 1, 127, 6, 0, 3, 70, 90, @"pro schedule save sailing");
    check(g_schedule_draft_dirty, @"pro save keeps draft dirty until validation");
    check([g_schedule_summary.stringValue containsString:@"Discharge to 25%"],
          @"pro schedule save keeps committed summary until validated");
    clot_pro_ui_update_schedule(0, 1, 127, 6, 0, 3, 70, 90);
    check([g_schedule_summary.stringValue containsString:@"Sailing 70–90%"], @"pro schedule summary sailing");
    clot_pro_ui_schedule_save_result(0, 1, NULL);
    check(!g_schedule_draft_dirty, @"pro accepted save clears draft dirty");

    g_slot_selector.selectedSegment = 4;
    [g_controller handleSlotChange:g_slot_selector];
    check(g_selected_slot == 4, @"pro slot change selects slot 4");
    check(switch_value(g_schedule_enabled_switch) == 0, @"pro slot 4 default disabled");
    check(selected_tag(g_schedule_action_popup) == 1, @"pro slot 4 default top up");

    // Helper status transitions.
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
    check(g_helper_banner.hidden && g_helper_banner_button.hidden, @"helper banner hidden when enabled");
    check([g_helper_primary_button.title isEqualToString:@"Uninstall Helper…"], @"helper enabled title");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_DISCONNECTED, 0, 0, 0, 0);
    check(!g_helper_banner.hidden, @"helper banner visible when disconnected");
    check([g_helper_banner.stringValue isEqualToString:@"Helper disconnected\nReconnect in Hardware settings."],
          @"helper disconnected concise banner");
    check(![g_helper_banner.stringValue containsString:@"not supported on this Mac"],
          @"helper disconnected banner omits stale unsupported claim");
    check([g_helper_primary_button.title isEqualToString:@"Reconnect"], @"helper disconnected title");
    reset_action();
    [g_controller handleHelperPrimary:g_helper_primary_button];
    expect_action(CLOT_UI_ACTION_RECONNECT_HELPER, 0, 0, 0, @"pro helper reconnect action");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_UNSUPPORTED, 0, 0, 0, 0);
    check([g_helper_banner.stringValue isEqualToString:@"Helper not active\nSee Hardware settings."],
          @"helper unsupported concise banner");
    check(![g_helper_banner.stringValue containsString:@"not supported on this Mac"],
          @"helper unsupported banner omits stale unsupported claim");
    check([g_helper_status_label.stringValue isEqualToString:@"Helper unavailable"],
          @"helper unsupported status label");
    check([g_helper_detail_label.stringValue containsString:@"install-pro-helper.sh"],
          @"helper unsupported detail mentions local helper install script");
    check(![g_helper_detail_label.stringValue containsString:@"not supported on this Mac"],
          @"helper unsupported detail omits stale unsupported claim");
    check([g_helper_primary_button.title isEqualToString:@"Unavailable"], @"helper unsupported title");
    check(!g_helper_primary_button.enabled, @"helper unsupported disabled");
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_helper_banner.stringValue isEqualToString:@"Helper not installed\nInstall in Hardware settings."],
          @"helper not installed concise banner");
    check(![g_helper_banner.stringValue containsString:@"not supported on this Mac"],
          @"helper not installed banner omits stale unsupported claim");
    check([g_helper_primary_button.title isEqualToString:@"Install Helper…"], @"helper not installed title");

    // M2: policy-aware Sailing lower bound display matches enforcement in both
    // the popover headline and the settings readout.
    clot_pro_ui_update_settings(85, 0, 1, 10, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    clot_pro_ui_update_engine(CLOT_UI_MODE_SAILING, CLOT_UI_BACKEND_TAHOE, 27,
                              85, 20, 100, 80, 100, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Sailing 80–85%"],
          @"m2 sailing headline clamps to 80");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 80%"],
          @"m2 settings sailing lower clamps to 80");
    clot_pro_ui_update_settings(85, 1, 1, 10, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    clot_pro_ui_update_engine(CLOT_UI_MODE_SAILING, CLOT_UI_BACKEND_TAHOE, 27,
                              85, 20, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
    check([g_mode_headline.stringValue isEqualToString:@"Sailing 75–85%"],
          @"m2 sailing headline allows below 80 when opted in");
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 75%"],
          @"m2 settings sailing lower allows below 80 when opted in");
    // Interactive delta change recomputes both readouts from local state.
    g_sailing_delta_slider.doubleValue = 20.0;
    reset_action();
    [g_controller handleSailingDelta:g_sailing_delta_slider];
    check([g_sailing_lower_label.stringValue isEqualToString:@"Resume at 65%"],
          @"m2 settings sailing lower tracks interactive delta");
    check([g_mode_headline.stringValue isEqualToString:@"Sailing 65–85%"],
          @"m2 sailing headline tracks interactive delta");

    check_all_layout(@"pro-after-updates");

    clot_pro_ui_teardown();
    check(g_popover == nil && g_settings_window == nil, @"teardown releases views");
    clot_pro_ui_update_telemetry(50, 0, 0, 0, 2500, 0, 0, 90, 10);
    clot_pro_ui_update_engine(CLOT_UI_MODE_IDLE, CLOT_UI_BACKEND_NONE, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    clot_pro_ui_update_settings(80, 0, 0, 5, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    clot_pro_ui_update_schedule(0, 0, 127, 7, 30, 1, 0, 0);
    clot_pro_ui_update_caps(0, 0, 0, 0, 0, 0);
    clot_pro_ui_teardown();
}


// ---------------------------------------------------------------------------
// v2 preferences, history, charts and service-vtable tests.
// ---------------------------------------------------------------------------

static void test_preferences_and_history(void) {
    clot_pro_ui_init(1);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_pro_state();
    check(clot_pro_ui_test_build_views() == 1, @"v2 build views");
    check_all_layout(@"v2");

    clot_pro_ui_update_preferences_v2(1, 2, 3, 1, 15, 2);
    check(switch_value(g_launch_login_switch) == 1, @"prefs launch switch");
    check([g_launch_login_status_label.stringValue containsString:@"Requires approval"], @"prefs login status label");
    check(selected_tag(g_menubar_popup) == 3, @"prefs menubar popup selection");
    check(switch_value(g_notify_switch) == 1, @"prefs notify switch");
    check([g_notify_status_label.stringValue containsString:@"Authorized"], @"prefs notify auth label");
    for (int i = 0; i < 4; i++) {
        check(g_notify_checkboxes[i].state == NSControlStateValueOn, @"prefs notify mask checkbox on");
    }
    check(g_notify_checkboxes[0].tag == CLOT_UI_NOTIFY_HEAT &&
          g_notify_checkboxes[1].tag == CLOT_UI_NOTIFY_CALIBRATION &&
          g_notify_checkboxes[2].tag == CLOT_UI_NOTIFY_DISCHARGE &&
          g_notify_checkboxes[3].tag == CLOT_UI_NOTIFY_RECOVERY, @"notify checkbox tags match mask bits");

    g_launch_login_switch.state = NSControlStateValueOff;
    reset_action();
    [g_controller handleLaunchAtLogin:g_launch_login_switch];
    expect_action(CLOT_UI_ACTION_SET_LAUNCH_AT_LOGIN, 0, 0, 0, @"launch at login off action");

    select_popup_tag(g_menubar_popup, 4);
    reset_action();
    [g_controller handleMenubarStyle:g_menubar_popup];
    expect_action(CLOT_UI_ACTION_SET_MENUBAR_STYLE, 4, 0, 0, @"menubar style action");

    g_notify_switch.state = NSControlStateValueOff;
    reset_action();
    [g_controller handleNotificationsToggle:g_notify_switch];
    expect_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, 0, 15, 0, @"notifications toggle off");

    g_notify_checkboxes[0].state = NSControlStateValueOff;
    reset_action();
    [g_controller handleNotifyCheckbox:g_notify_checkboxes[0]];
    expect_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, 0, 14, 0, @"notify mask heat off");

    g_notify_switch.state = NSControlStateValueOn;
    reset_action();
    [g_controller handleNotificationsToggle:g_notify_switch];
    expect_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, 1, 14, 0, @"notifications toggle on keeps mask");

    g_notify_checkboxes[0].state = NSControlStateValueOn;
    reset_action();
    [g_controller handleNotifyCheckbox:g_notify_checkboxes[0]];
    expect_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, 1, 15, 0, @"notify mask heat on");

    clot_pro_ui_update_telemetry(80, 1, 1, 0, 2850, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_CHARGING, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 24, CLOT_UI_ETA_TO_LIMIT);
    check([g_hist_samples_label.stringValue isEqualToString:@"120"], @"history samples label");
    check([g_hist_soc_label.stringValue isEqualToString:@"45 / 72 / 95%"], @"history soc label");
    check([g_hist_temp_label.stringValue isEqualToString:@"38.5 °C"], @"history temp label");
    check([g_hist_system_label.stringValue isEqualToString:@"5.2 W"], @"history system label");
    check([g_hist_ge80_label.stringValue isEqualToString:@"35%"], @"history ge80 label");
    check([g_hist_eta_label.stringValue isEqualToString:@"~24m to 80%"], @"history eta label");
    check([g_battery_ring_view.etaText isEqualToString:@"~24m to 80%"], @"ring eta to limit");
    check([g_adapter_value.stringValue isEqualToString:@"30.0 W"], @"flow adapter from history summary");
    check([g_system_value.stringValue isEqualToString:@"5.0 W"], @"flow system");
    check([g_batt_power_value.stringValue isEqualToString:@"+14.2 W"], @"flow battery");

    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 15, CLOT_UI_ETA_TO_FULL);
    check([g_battery_ring_view.etaText isEqualToString:@"~15m to 100%"], @"ring eta to full");
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 30, CLOT_UI_ETA_TO_EMPTY);
    check([g_battery_ring_view.etaText isEqualToString:@"~30m left"], @"ring eta to empty");
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 120, CLOT_UI_ETA_TO_LIMIT);
    check([g_battery_ring_view.etaText isEqualToString:@"~2h to 80%"], @"ring eta exact hours");
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 354, CLOT_UI_ETA_TO_EMPTY);
    check([g_battery_ring_view.etaText isEqualToString:@"~5h 54m left"],
          @"ring eta hours and minutes to empty");

    // Energy-conserving adapter wattage during AC discharge.
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 300, 0, CLOT_UI_ETA_NONE);
    check([g_adapter_value.stringValue isEqualToString:@"0.3 W"],
          @"flow adapter partial AC discharge");
    check([g_adapter_value.textColor isEqual:clot_info_text_color()],
          @"flow adapter positive color uses deep info text");
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 0, 0, CLOT_UI_ETA_NONE);
    check([g_adapter_value.stringValue isEqualToString:@"0.0 W"],
          @"flow adapter zero AC discharge");
    check([g_adapter_value.textColor isEqual:clot_text_secondary_color()],
          @"flow adapter zero color");
    clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, -3300, 3600, 97, 132);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, INT32_MIN, 0, CLOT_UI_ETA_NONE);
    check([g_adapter_value.stringValue isEqualToString:@"0.3 W"],
          @"flow adapter fallback AC discharge");

    // Adapter summary and fallback paths both clamp above 300 W and reject negative system power.
    clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, 0, 10000, 97, 132);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 450000, 0, CLOT_UI_ETA_NONE);
    check([g_adapter_value.stringValue isEqualToString:@"300.0 W"],
          @"flow adapter summary clamps above 300 W");
    clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, 0, 400000, 97, 132);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, INT32_MIN, 0, CLOT_UI_ETA_NONE);
    check([g_adapter_value.stringValue isEqualToString:@"300.0 W"],
          @"flow adapter fallback clamps above 300 W");
    clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, 0, -1000, 97, 132);
    check([g_adapter_value.stringValue isEqualToString:@"—"],
          @"flow adapter fallback rejects negative system power");
    check([g_adapter_value.textColor isEqual:clot_text_secondary_color()],
          @"flow adapter negative system power uses secondary color");

    clot_pro_ui_update_engine(CLOT_UI_MODE_DISCHARGING, CLOT_UI_BACKEND_TAHOE, 27,
                              80, 20, 100, 60, 70, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 1, 0);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 15, CLOT_UI_ETA_TO_TARGET);
    check([g_battery_ring_view.etaText isEqualToString:@"~15m to 70%"], @"ring eta to target");

    clot_pro_ui_update_telemetry(85, 0, 1, 0, 2850, 0, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_PAUSED, CLOT_UI_BACKEND_TAHOE, 27,
                              85, 20, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 1);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 0, CLOT_UI_ETA_NONE);
    check([g_battery_ring_view.etaText isEqualToString:@"Held at 85%"], @"ring eta held at limit");

    clot_pro_ui_update_telemetry(50, 0, 0, 0, 2500, -6800, 5000, 97, 132);
    check([g_adapter_value.stringValue isEqualToString:@"On Battery"], @"flow adapter on battery");
    check([g_batt_power_value.stringValue isEqualToString:@"-6.8 W"], @"flow battery negative");

    int32_t soc_pts[4] = {40, 60, 80, 90};
    int32_t pwr_pts[4] = {1000, 2000, 3000, 4000};
    int32_t tmp_pts[4] = {3000, 3200, 3400, 3600};
    clot_pro_ui_update_history_series(4, soc_pts, pwr_pts, tmp_pts);
    check(g_mini_sparkline_view.socPoints.count == 4 && g_history_chart_view.socPoints.count == 4,
          @"history series applied");
    check(g_mini_sparkline_view.seriesKind == 0 && g_history_chart_view.seriesKind == 0,
          @"history default series kind");

    // Bounds safety: reject oversized/invalid counts and NULL pointers without
    // corrupting the existing chart series.
    int32_t over_pts[CLOT_UI_HISTORY_MAX_POINTS + 1];
    for (int i = 0; i <= CLOT_UI_HISTORY_MAX_POINTS; i++) over_pts[i] = 50 + (i % 40);
    clot_pro_ui_update_history_series(CLOT_UI_HISTORY_MAX_POINTS + 1,
                                      over_pts, over_pts, over_pts);
    check(g_mini_sparkline_view.socPoints.count == 4 &&
          g_history_chart_view.socPoints.count == 4,
          @"history series rejects count over max preserving previous");
    check([[g_mini_sparkline_view.socPoints objectAtIndex:0] intValue] == 40,
          @"history series preserves previous values after oversized reject");
    clot_pro_ui_update_history_series(-1, soc_pts, pwr_pts, tmp_pts);
    check(g_mini_sparkline_view.socPoints.count == 4, @"history series rejects negative count");
    clot_pro_ui_update_history_series(1000, soc_pts, pwr_pts, tmp_pts);
    check(g_mini_sparkline_view.socPoints.count == 4, @"history series rejects huge count without reading");
    clot_pro_ui_update_history_series(4, soc_pts, NULL, tmp_pts);
    check(g_mini_sparkline_view.socPoints.count == 4 &&
          [[g_mini_sparkline_view.socPoints objectAtIndex:3] intValue] == 90,
          @"history series rejects partial NULL preserving previous");
    clot_pro_ui_update_history_series(4, NULL, NULL, NULL);
    check(g_mini_sparkline_view.socPoints.count == 4, @"history series rejects all NULL nonzero count");
    int32_t max_pts[CLOT_UI_HISTORY_MAX_POINTS];
    for (int i = 0; i < CLOT_UI_HISTORY_MAX_POINTS; i++) max_pts[i] = 40 + (i % 50);
    clot_pro_ui_update_history_series(CLOT_UI_HISTORY_MAX_POINTS, max_pts, max_pts, max_pts);
    check(g_mini_sparkline_view.socPoints.count == (NSUInteger)CLOT_UI_HISTORY_MAX_POINTS,
          @"history series accepts exactly max points");

    // Summary sentinels: INT32_MIN and negative power/load are unavailable.
    clot_pro_ui_update_history_summary(10, -1, -1, -1, INT32_MIN, -5,
                                       -1, INT32_MIN, 0, CLOT_UI_ETA_NONE);
    check([g_hist_soc_label.stringValue isEqualToString:@"—"], @"history soc unavailable sentinel");
    check([g_hist_temp_label.stringValue isEqualToString:@"—"], @"history temp unavailable sentinel");
    check([g_hist_system_label.stringValue isEqualToString:@"—"], @"history system negative unavailable sentinel");
    check([g_hist_ge80_label.stringValue isEqualToString:@"—"], @"history ge80 unavailable sentinel");
    check(g_hist_summary.avg_system_mw == INT32_MIN && g_hist_summary.adapter_mw == INT32_MIN,
          @"history summary normalizes negative load/adapter sentinels");
    clot_pro_ui_update_history_summary(10, 50, 80, 65, 3000, 4500, 20, 30000, 0, CLOT_UI_ETA_NONE);

    g_history_segment.selectedSegment = 1;
    [g_controller handleHistorySeriesChange:g_history_segment];
    check(g_mini_sparkline_view.seriesKind == 1 && g_history_chart_view.seriesKind == 1,
          @"history series switch power");
    check(g_spark_segment.selectedSegment == 1, @"mini segment synced to history");

    g_spark_segment.selectedSegment = 2;
    [g_controller handleSparkSeriesChange:g_spark_segment];
    check(g_mini_sparkline_view.seriesKind == 2 && g_history_chart_view.seriesKind == 2,
          @"mini series switch temp");
    check(g_history_segment.selectedSegment == 2, @"history segment synced to mini");

    reset_action();
    [g_controller handleExportHistoryCSV:g_export_button];
    expect_action(CLOT_UI_ACTION_EXPORT_HISTORY_CSV, 0, 0, 0, @"export history csv action");
    reset_action();
    [g_controller handleClearHistory:g_clear_button];
    expect_action(CLOT_UI_ACTION_CLEAR_HISTORY, 0, 0, 0, @"clear history action");

    clot_pro_ui_update_history_series(0, NULL, NULL, NULL);
    check(g_mini_sparkline_view.socPoints.count == 0, @"empty history series clears points");
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views empty series");

    clot_pro_ui_open_settings(5);
    check(g_selected_tab == 5 && g_tab_control.selectedSegment == 5, @"open settings tab 5");
    check(!g_tab_views[5].hidden && g_tab_views[0].hidden, @"tab 5 visibility");
    check_all_layout(@"v2-tab5");
    [g_settings_window orderOut:nil];

    clot_pro_ui_teardown();
    check(g_battery_ring_view == nil && g_mini_sparkline_view == nil && g_history_chart_view == nil,
          @"teardown releases custom views");
    clot_pro_ui_update_preferences_v2(0, 0, 0, 0, 15, -1);
    clot_pro_ui_update_history_summary(0, -1, -1, -1, INT32_MIN, INT32_MIN, -1, -1, 0, CLOT_UI_ETA_NONE);
    clot_pro_ui_update_history_series(2, soc_pts, pwr_pts, tmp_pts);
    check(clot_pro_ui_test_render_custom_views() == 0, @"render custom views fails without built views");
}

static void test_custom_views_render(void) {
    clot_pro_ui_init(1);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_pro_state();
    check(clot_pro_ui_test_build_views() == 1, @"render build views");
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views empty");

    int32_t soc_pts[5] = {40, 55, 70, 80, 90};
    int32_t pwr_pts[5] = {1000, 2500, 4000, 3500, 2000};
    int32_t tmp_pts[5] = {3000, 3100, 3300, 3500, 3600};
    clot_pro_ui_update_history_series(5, soc_pts, pwr_pts, tmp_pts);

    int32_t modes[6] = {
        CLOT_UI_MODE_IDLE,
        CLOT_UI_MODE_CHARGING,
        CLOT_UI_MODE_SAILING,
        CLOT_UI_MODE_HEAT_PROTECT,
        CLOT_UI_MODE_CALIBRATION,
        CLOT_UI_MODE_SUSPENDED,
    };
    for (int i = 0; i < 6; i++) {
        clot_pro_ui_update_engine(modes[i], CLOT_UI_BACKEND_TAHOE, 27,
                                  80, 20, 100, 65, 70, 0, 0,
                                  CLOT_UI_HELPER_ENABLED, (i == 4 ? 2 : 0), 0, 0, 0);
        clot_pro_ui_update_settings(80, 1, 1, 15, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
        check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views populated state");
        check(g_battery_ring_view.soc == 75, @"ring soc updated");
        check(g_battery_ring_view.mode == modes[i], @"ring mode updated");
        if (modes[i] == CLOT_UI_MODE_HEAT_PROTECT) {
            check([g_battery_ring_view.subtitle isEqualToString:@"Thermal Hold"],
                  @"pro heat ring subtitle thermal hold");
            check([g_battery_ring_view.etaText isEqualToString:@"Thermal Hold"],
                  @"pro heat ring eta thermal hold");
        }
    }

    check([ring_color_for_state(CLOT_UI_MODE_CHARGING, 0) isEqual:[NSColor systemGreenColor]], @"ring charging green");
    check([ring_color_for_state(CLOT_UI_MODE_PAUSED, 0) isEqual:[NSColor systemGreenColor]], @"ring paused green");
    check([ring_color_for_state(CLOT_UI_MODE_TOPUP, 0) isEqual:[NSColor systemGreenColor]], @"ring topup green");
    check([ring_color_for_state(CLOT_UI_MODE_SAILING, 0) isEqual:[NSColor systemBlueColor]], @"ring sailing blue");
    check([ring_color_for_state(CLOT_UI_MODE_DISCHARGING, 0) isEqual:[NSColor systemBlueColor]], @"ring discharging blue");
    check([ring_color_for_state(CLOT_UI_MODE_HEAT_PROTECT, 0) isEqual:[NSColor systemOrangeColor]], @"ring heat orange");
    check([ring_color_for_state(CLOT_UI_MODE_CALIBRATION, 0) isEqual:[NSColor systemPurpleColor]], @"ring calibration purple");
    check([ring_color_for_state(CLOT_UI_MODE_SUSPENDED, 0) isEqual:[NSColor systemRedColor]], @"ring suspended red");
    check([ring_color_for_state(CLOT_UI_MODE_IDLE, 1) isEqual:[NSColor systemRedColor]], @"ring mismatch red");
    check([ring_color_for_state(CLOT_UI_MODE_OBSERVING, 0) isEqual:[NSColor systemGrayColor]], @"ring observing gray");

    clot_pro_ui_update_engine(CLOT_UI_MODE_SAILING, CLOT_UI_BACKEND_TAHOE, 27,
                              80, 20, 100, 65, 100, 0, 0,
                              CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
    clot_pro_ui_update_settings(80, 1, 1, 15, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    check(g_battery_ring_view.sailingEnabled == 1, @"ring sailing enabled");
    check(g_battery_ring_view.sailingLower == 65, @"ring sailing lower");
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views sailing");

    clot_pro_ui_update_history_series(1, soc_pts, pwr_pts, tmp_pts);
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views single sample placeholder");

    // Mixed valid + unknown sentinel points render as clean gaps.
    int32_t gap_soc[8] = {50, 60, INT32_MIN, INT32_MIN, 70, 80, -1, 90};
    int32_t gap_pwr[8] = {1000, INT32_MIN, 3000, 4000, INT32_MIN, 1500, 2000, 2500};
    int32_t gap_tmp[8] = {3000, 3200, INT32_MIN, 3400, 3500, INT32_MIN, 3600, 3700};
    clot_pro_ui_update_history_series(8, gap_soc, gap_pwr, gap_tmp);
    for (int32_t kind = 0; kind < 3; kind++) {
        g_history_segment.selectedSegment = kind;
        [g_controller handleHistorySeriesChange:g_history_segment];
        check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views gap series");
    }
    int32_t all_unknown[6] = {INT32_MIN, INT32_MIN, INT32_MIN, INT32_MIN, INT32_MIN, INT32_MIN};
    clot_pro_ui_update_history_series(6, all_unknown, all_unknown, all_unknown);
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views all-unknown series placeholder");
    int32_t single_valid[5] = {50, INT32_MIN, INT32_MIN, -1, INT32_MIN};
    clot_pro_ui_update_history_series(5, single_valid, single_valid, single_valid);
    g_history_segment.selectedSegment = 0;
    [g_controller handleHistorySeriesChange:g_history_segment];
    check(clot_pro_ui_test_render_custom_views() == 1, @"render custom views single valid point placeholder");
    clot_pro_ui_teardown();

    clot_pro_ui_init(0);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_basic_state();
    check(clot_pro_ui_test_build_views() == 1, @"render basic build views");
    check(clot_pro_ui_test_render_custom_views() == 1, @"render basic custom views");
    clot_pro_ui_teardown();
}

// ---------------------------------------------------------------------------
// pro_services injectable vtable tests (never touch real system state).
// ---------------------------------------------------------------------------

static int32_t g_mock_login_status_value = 0;
static int32_t g_mock_login_last_enabled = -1;
static int32_t g_mock_login_set_result = 0;
static int g_mock_login_set_calls = 0;

static int32_t mock_login_status(void *ctx) {
    (void)ctx;
    return g_mock_login_status_value;
}

static int32_t mock_login_set(void *ctx, int32_t enabled) {
    (void)ctx;
    g_mock_login_last_enabled = enabled;
    g_mock_login_set_calls++;
    return g_mock_login_set_result;
}

static int32_t g_mock_notify_status_value = 2;
static int32_t g_mock_notify_post_result = 0;
static int g_mock_notify_refresh_calls = 0;
static int g_mock_notify_request_calls = 0;
static int g_mock_notify_post_calls = 0;
static char g_mock_notify_id[64];
static char g_mock_notify_title[128];
static char g_mock_notify_body[128];

static int32_t mock_notify_status(void *ctx) {
    (void)ctx;
    return g_mock_notify_status_value;
}

static void mock_notify_refresh(void *ctx) {
    (void)ctx;
    g_mock_notify_refresh_calls++;
}

static void mock_notify_request_auth(void *ctx) {
    (void)ctx;
    g_mock_notify_request_calls++;
}

static int32_t mock_notify_post(void *ctx, const char *identifier, const char *title, const char *body) {
    (void)ctx;
    if (g_mock_notify_status_value != 2 && g_mock_notify_status_value != 3) {
        return -2;
    }
    g_mock_notify_post_calls++;
    snprintf(g_mock_notify_id, sizeof(g_mock_notify_id), "%s", identifier ? identifier : "");
    snprintf(g_mock_notify_title, sizeof(g_mock_notify_title), "%s", title ? title : "");
    snprintf(g_mock_notify_body, sizeof(g_mock_notify_body), "%s", body ? body : "");
    return g_mock_notify_post_result;
}

static int g_mock_export_calls = 0;
static int32_t g_mock_export_result = 0;
static char g_mock_export_csv[128];
static char g_mock_export_name[128];

static int32_t mock_export_csv(void *ctx, const char *csv_utf8, const char *suggested_name) {
    (void)ctx;
    g_mock_export_calls++;
    snprintf(g_mock_export_csv, sizeof(g_mock_export_csv), "%s", csv_utf8 ? csv_utf8 : "");
    snprintf(g_mock_export_name, sizeof(g_mock_export_name), "%s", suggested_name ? suggested_name : "");
    return g_mock_export_result;
}

static int g_mock_export_begin_calls = 0;
static int32_t g_mock_export_begin_result = 0;
static ClotExportResultFn g_mock_export_completion = NULL;
static void *g_mock_export_completion_ctx = NULL;
static char g_mock_export_begin_csv[256];
static char g_mock_export_begin_name[256];

static int32_t mock_begin_export_deferred(void *ctx, const char *csv_utf8,
                                          const char *suggested_name,
                                          ClotExportResultFn completion,
                                          void *completion_ctx) {
    (void)ctx;
    g_mock_export_begin_calls++;
    snprintf(g_mock_export_begin_csv, sizeof(g_mock_export_begin_csv), "%s", csv_utf8 ? csv_utf8 : "");
    snprintf(g_mock_export_begin_name, sizeof(g_mock_export_begin_name), "%s", suggested_name ? suggested_name : "");
    g_mock_export_completion = completion;
    g_mock_export_completion_ctx = completion_ctx;
    return g_mock_export_begin_result;
}

static int32_t mock_begin_export_immediate(void *ctx, const char *csv_utf8,
                                           const char *suggested_name,
                                           ClotExportResultFn completion,
                                           void *completion_ctx) {
    g_mock_export_begin_calls++;
    snprintf(g_mock_export_begin_csv, sizeof(g_mock_export_begin_csv), "%s", csv_utf8 ? csv_utf8 : "");
    snprintf(g_mock_export_begin_name, sizeof(g_mock_export_begin_name), "%s", suggested_name ? suggested_name : "");
    (void)ctx;
    int32_t result = g_mock_export_begin_result;
    if (completion != NULL) {
        completion(completion_ctx, result, result < 0 ? "Immediate failure" : NULL);
    }
    return 0;
}

static int g_export_result_calls = 0;
static int32_t g_export_result_value = -99;
static char g_export_result_error[128];

static void test_export_result_handler(void *ctx, int32_t result, const char *error_message) {
    (void)ctx;
    g_export_result_calls++;
    g_export_result_value = result;
    snprintf(g_export_result_error, sizeof(g_export_result_error), "%s", error_message ? error_message : "");
}

static int32_t complete_pending_mock_export(int32_t result, const char *message) {
    if (g_mock_export_completion == NULL) return 0;
    ClotExportResultFn completion = g_mock_export_completion;
    void *ctx = g_mock_export_completion_ctx;
    g_mock_export_completion = NULL;
    g_mock_export_completion_ctx = NULL;
    completion(ctx, result, message);
    return 1;
}

static void test_pro_services(void) {
    ClotLoginItemOps login_ops = { NULL, mock_login_status, mock_login_set };
    clot_login_item_install_ops(&login_ops);
    g_mock_login_status_value = 1;
    check(clot_login_item_status() == 1, @"login item status enabled");
    g_mock_login_status_value = 2;
    check(clot_login_item_status() == 2, @"login item status requires approval");
    g_mock_login_status_value = -1;
    check(clot_login_item_status() == -1, @"login item status unsupported");
    g_mock_login_set_calls = 0;
    g_mock_login_last_enabled = -1;
    g_mock_login_set_result = 0;
    check(clot_login_item_set(1) == 0, @"login item set enabled ok");
    check(g_mock_login_set_calls == 1 && g_mock_login_last_enabled == 1, @"login item set enabled args");
    check(clot_login_item_set(0) == 0, @"login item set disabled ok");
    check(g_mock_login_last_enabled == 0, @"login item set disabled args");
    g_mock_login_set_result = -1;
    check(clot_login_item_set(1) < 0, @"login item set error propagates");
    clot_login_item_install_ops(NULL);

    ClotNotifyOps notify_ops = { NULL, mock_notify_status, mock_notify_refresh, mock_notify_request_auth, mock_notify_post };
    clot_notify_install_ops(&notify_ops);
    g_mock_notify_status_value = 2;
    check(clot_notify_status() == 2, @"notify status authorized");
    g_mock_notify_status_value = 3;
    check(clot_notify_status() == 3, @"notify status provisional");
    g_mock_notify_refresh_calls = 0;
    clot_notify_refresh_status();
    check(g_mock_notify_refresh_calls == 1, @"notify refresh invokes ops");
    g_mock_notify_request_calls = 0;
    clot_notify_request_auth();
    check(g_mock_notify_request_calls == 1, @"notify request auth invokes ops");

    g_mock_notify_status_value = 1;
    g_mock_notify_post_calls = 0;
    check(clot_notify_post("heat", "Heat Protection", "Battery reached 40 C") < 0,
          @"notify post suppressed when denied");
    check(g_mock_notify_post_calls == 0, @"notify denied never records post");

    g_mock_notify_status_value = 2;
    g_mock_notify_post_result = 0;
    g_mock_notify_post_calls = 0;
    check(clot_notify_post("heat", "Heat Protection", "Battery reached 40 C") == 0, @"notify post ok");
    check(g_mock_notify_post_calls == 1, @"notify post called");
    check(strcmp(g_mock_notify_id, "heat") == 0 &&
          strcmp(g_mock_notify_title, "Heat Protection") == 0 &&
          strcmp(g_mock_notify_body, "Battery reached 40 C") == 0, @"notify post args");

    g_mock_notify_post_calls = 0;
    check(clot_notify_post(NULL, "t", "b") < 0, @"notify post null id rejected");
    check(clot_notify_post("id", "", "b") < 0, @"notify post empty title rejected");
    check(clot_notify_post("id", "t", NULL) < 0, @"notify post null body rejected");
    check(g_mock_notify_post_calls == 0, @"notify post invalid never calls ops");
    g_mock_notify_post_result = -2;
    check(clot_notify_post("id", "t", "b") < 0, @"notify post denied error propagates");
    clot_notify_install_ops(NULL);

    ClotExportOps export_ops = { NULL, mock_export_csv, NULL };
    clot_export_install_ops(&export_ops);
    g_mock_export_calls = 0;
    g_mock_export_result = 0;
    check(clot_export_history_csv("time,soc\n0,80\n", "clot-history.csv") == 0, @"export csv ok");
    check(g_mock_export_calls == 1, @"export callback called");
    check(strcmp(g_mock_export_csv, "time,soc\n0,80\n") == 0 &&
          strcmp(g_mock_export_name, "clot-history.csv") == 0, @"export args");
    g_mock_export_calls = 0;
    check(clot_export_history_csv(NULL, "x.csv") < 0, @"export null rejected");
    check(clot_export_history_csv("", "x.csv") < 0, @"export empty rejected");
    check(g_mock_export_calls == 0, @"export invalid never calls ops");
    g_mock_export_result = 1;
    check(clot_export_history_csv("a,b\n", "x.csv") == 1, @"export cancel propagates");
    g_mock_export_result = -3;
    check(clot_export_history_csv("a,b\n", "x.csv") == -3, @"export error propagates");

    // Async seam: immediate completion through the result callback.
    g_export_result_calls = 0;
    g_export_result_value = -99;
    g_export_result_error[0] = '\0';
    clot_export_set_result_handler(test_export_result_handler, NULL);
    ClotExportOps immediate_ops = { NULL, NULL, mock_begin_export_immediate };
    clot_export_install_ops(&immediate_ops);
    g_mock_export_begin_calls = 0;
    g_mock_export_begin_result = 0;
    check(clot_export_history_csv("time,soc\n0,80\n", "immediate.csv") == 0,
          @"async immediate export returns immediately");
    check(g_mock_export_begin_calls == 1, @"async immediate begins export once");
    check(g_export_result_calls == 1 && g_export_result_value == 0 &&
          g_export_result_error[0] == '\0', @"async immediate completion reports success");
    check(strcmp(g_mock_export_begin_csv, "time,soc\n0,80\n") == 0 &&
          strcmp(g_mock_export_begin_name, "immediate.csv") == 0, @"async immediate args");
    check(clot_export_history_csv("a,b\n", "again.csv") == 0,
          @"async immediate completion clears busy state");

    // Async seam: deferred completion while export is in flight.
    ClotExportOps deferred_ops = { NULL, NULL, mock_begin_export_deferred };
    clot_export_install_ops(&deferred_ops);
    g_mock_export_begin_calls = 0;
    g_mock_export_begin_result = 0;
    g_export_result_calls = 0;
    g_mock_export_completion = NULL;
    check(clot_export_history_csv("a,b\n", "pending.csv") == 0,
          @"deferred export returns immediately while pending");
    check(g_mock_export_begin_calls == 1 && g_mock_export_completion != NULL &&
          g_export_result_calls == 0, @"deferred export stores completion and waits");
    check(strcmp(g_mock_export_begin_csv, "a,b\n") == 0 &&
          strcmp(g_mock_export_begin_name, "pending.csv") == 0, @"deferred export args");
    check(clot_export_history_csv("a,b\n", "second.csv") == 1,
          @"overlapping export returns busy");
    check(g_mock_export_begin_calls == 1, @"busy export does not open another panel");
    check(complete_pending_mock_export(0, NULL) == 1, @"deferred completion available");
    check(g_export_result_calls == 1 && g_export_result_value == 0 &&
          g_export_result_error[0] == '\0', @"deferred success delivered to handler");

    g_mock_export_begin_calls = 0;
    check(clot_export_history_csv("a,b\n", "error.csv") == 0,
          @"new export allowed after deferred completion");
    check(g_mock_export_begin_calls == 1 && g_mock_export_completion != NULL,
          @"second deferred export pending");
    check(complete_pending_mock_export(-5, "Disk full") == 1, @"deferred error completion available");
    check(g_export_result_calls == 2 && g_export_result_value == -5 &&
          strcmp(g_export_result_error, "Disk full") == 0,
          @"deferred error and message delivered to handler");

    g_mock_export_begin_result = -1;
    g_mock_export_begin_calls = 0;
    check(clot_export_history_csv("a,b\n", "fail.csv") < 0,
          @"async export presentation failure propagates");
    check(g_mock_export_begin_calls == 1, @"failed async export attempted once");
    g_mock_export_begin_result = 0;
    g_mock_export_begin_calls = 0;
    check(clot_export_history_csv("a,b\n", "recover.csv") == 0,
          @"busy state cleared after presentation failure");
    check(g_mock_export_begin_calls == 1 && g_mock_export_completion != NULL,
          @"recovered async export pending");
    (void)complete_pending_mock_export(1, NULL);
    check(g_export_result_calls == 3 && g_export_result_value == 1 &&
          g_export_result_error[0] == '\0', @"deferred cancel delivered to handler");
    clot_export_set_result_handler(NULL, NULL);
    clot_export_install_ops(NULL);
}

static void test_service_feedback_and_async_export(void) {
    clot_pro_ui_init(1);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_pro_state();
    check(clot_pro_ui_test_build_views() == 1, @"feedback build views");

    check(g_login_feedback_label != nil &&
          [g_login_feedback_label.accessibilityIdentifier isEqualToString:@"clot.pro.login.feedback"],
          @"login feedback label identifier");
    check(g_export_feedback_label != nil &&
          [g_export_feedback_label.accessibilityIdentifier isEqualToString:@"clot.pro.history.feedback"],
          @"history feedback label identifier");

    clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_LOGIN_ITEM, 1,
                                     "Launch at Login enabled");
    check([g_login_feedback_label.stringValue isEqualToString:@"Launch at Login enabled"],
          @"login feedback success text");
    check(!g_login_feedback_label.hidden, @"login feedback visible");
    check([g_login_feedback_label.textColor isEqual:clot_text_secondary_color()],
          @"login feedback success color");
    clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_LOGIN_ITEM, 0,
                                     "Approval required in System Settings");
    check([g_login_feedback_label.stringValue isEqualToString:@"Approval required in System Settings"],
          @"login feedback error text");
    check([g_login_feedback_label.textColor isEqual:clot_alert_text_color()],
          @"login feedback error color");

    clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 1, "History exported");
    check([g_export_feedback_label.stringValue isEqualToString:@"History exported"],
          @"export feedback success text");
    check([g_export_feedback_label.textColor isEqual:clot_text_secondary_color()],
          @"export feedback success color");
    clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 0, "Disk full");
    check([g_export_feedback_label.stringValue isEqualToString:@"Disk full"],
          @"export feedback error text");
    check([g_export_feedback_label.textColor isEqual:clot_alert_text_color()],
          @"export feedback error color");

    // Default export result handler is installed by clot_pro_ui_init and keeps
    // the inline history feedback in sync even while ticks run during a pending panel.
    ClotExportOps deferred_ops = { NULL, NULL, mock_begin_export_deferred };
    clot_export_install_ops(&deferred_ops);
    g_mock_export_begin_calls = 0;
    g_mock_export_begin_result = 0;
    g_mock_export_completion = NULL;
    check(clot_export_history_csv("time,soc\n0,80\n", "history.csv") == 0,
          @"default async export starts immediately");
    check(g_mock_export_begin_calls == 1 && g_mock_export_completion != NULL,
          @"default async export pending");
    clot_pro_ui_update_telemetry(77, 1, 1, 0, 3100, 12000, 4800, 96, 130);
    check([g_soc_label.stringValue isEqualToString:@"77%"],
          @"telemetry ticks proceed while export panel pending");
    clot_pro_ui_update_preferences_v2(1, 2, 1, 1, 15, 2);
    check([g_launch_login_status_label.stringValue containsString:@"Requires approval"],
          @"preferences refresh proceeds while export panel pending");
    check(complete_pending_mock_export(0, NULL) == 1, @"default handler success completion");
    check([g_export_feedback_label.stringValue containsString:@"exported"] ||
          [g_export_feedback_label.stringValue containsString:@"Exported"],
          @"default export success updates feedback text");
    check([g_export_feedback_label.textColor isEqual:clot_text_secondary_color()],
          @"default export success feedback color");

    g_mock_export_begin_calls = 0;
    check(clot_export_history_csv("time,soc\n0,81\n", "history2.csv") == 0,
          @"second async export starts after completion");
    check(complete_pending_mock_export(-3, "Disk full") == 1,
          @"default handler error completion");
    check([g_export_feedback_label.stringValue isEqualToString:@"Disk full"],
          @"default export failure updates feedback text");
    check([g_export_feedback_label.textColor isEqual:clot_alert_text_color()],
          @"default export failure feedback color");

    check(clot_pro_ui_test_render_custom_views() == 1, @"feedback test custom views render");
    clot_pro_ui_teardown();
    clot_export_install_ops(NULL);
}

static void check_text_fits(NSView *view, NSString *path);

static void test_history_persistence_feedback_precedence(void) {
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"persistence precedence build views");
        g_selected_tab = 4;
        apply_tab_visibility();
        NSString *edition = pro ? @"pro" : @"basic";
        NSTextField *label = g_export_feedback_label;
        const char *warning = "History changed on disk — auto-save paused. Clear History to resume.";

        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_HISTORY_SAVE, 0, warning);
        check([label.stringValue isEqualToString:[NSString stringWithUTF8String:warning]],
              [edition stringByAppendingString:@"/persistence conflict warning visible"]);
        check([label.textColor isEqual:clot_alert_text_color()],
              [edition stringByAppendingString:@"/persistence warning alert color"]);

        // CSV export success/cancel and export errors must never hide a paused
        // History persistence warning.
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 1, "History exported");
        check([label.stringValue containsString:@"auto-save paused"] &&
              [label.textColor isEqual:clot_alert_text_color()],
              [edition stringByAppendingString:@"/export success preserves persistence warning"]);
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 1, "Export cancelled");
        check([label.stringValue containsString:@"auto-save paused"] &&
              [label.textColor isEqual:clot_alert_text_color()],
              [edition stringByAppendingString:@"/export cancel preserves persistence warning"]);
        // A full UI refresh recomputes the combined state without dropping it.
        check(clot_pro_ui_test_build_views() == 1, [edition stringByAppendingString:@"/refresh build views"]);
        check([label.stringValue containsString:@"auto-save paused"] &&
              !label.hidden &&
              [label.textColor isEqual:clot_alert_text_color()],
              [edition stringByAppendingString:@"/persistence warning survives UI refresh"]);
        check_text_fits(g_tab_views[4],
                        [edition stringByAppendingString:@"/history/persistence-warning"]);
        check_all_layout([edition stringByAppendingString:@"/history-persistence-warning"]);
        check_visible_overlaps(g_tab_views[4],
                               [edition stringByAppendingString:@"/history-persistence-warning"]);

        // Only an explicit HISTORY_SAVE success clears the persistence warning.
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_HISTORY_SAVE, 1, "Local history only");
        check(![label.stringValue containsString:@"auto-save paused"],
              [edition stringByAppendingString:@"/persistence warning cleared by explicit ok"]);
        check([label.textColor isEqual:clot_text_secondary_color()],
              [edition stringByAppendingString:@"/persistence cleared uses secondary color"]);
        clot_pro_ui_teardown();
    }
}

static void test_visual_layout_regressions(void) {
    // Lazy popover creation must immediately refresh telemetry, layout and edition UI.
    clot_pro_ui_init(0);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_basic_state();
    clot_pro_ui_toggle_popover(NULL);
    check(g_popover != nil, @"lazy popover built");
    check([g_title_label.stringValue isEqualToString:@"Clot Basic"], @"lazy popover applies basic title");
    check([g_soc_label.stringValue isEqualToString:@"80%"], @"lazy popover applies telemetry");
    check([g_mode_headline.stringValue isEqualToString:@"Charging to 80%"], @"lazy popover applies mode state");

    // Temperature / Health / Cycles metric values must be inside the metrics card.
    NSView *metricsCard = find_view_by_identifier(g_popover_root, @"clot.pro.metrics");
    check(metricsCard != nil, @"metrics card exists");
    check(g_temp_value != nil && g_temp_value.superview == metricsCard,
          @"temperature metric added to metrics card");
    check(g_health_value != nil && g_health_value.superview == metricsCard,
          @"health metric added to metrics card");
    check(g_cycles_value != nil && g_cycles_value.superview == metricsCard,
          @"cycles metric added to metrics card");
    check([g_temp_value.accessibilityIdentifier isEqualToString:@"clot.pro.metric.0"],
          @"temperature metric identifier");
    check([g_health_value.accessibilityIdentifier isEqualToString:@"clot.pro.metric.2"],
          @"health metric identifier");
    check([g_cycles_value.accessibilityIdentifier isEqualToString:@"clot.pro.metric.3"],
          @"cycles metric identifier");

    // Footer titles must not truncate with ellipsis; helper settings opens Hardware (tab 5).
    check([g_footer_settings_button.title isEqualToString:@"Settings"], @"footer settings title");
    check([g_footer_schedules_button.title isEqualToString:@"Schedules"], @"footer schedules title");
    check([g_refresh_button.title isEqualToString:@"Refresh"], @"footer refresh title");
    check([g_quit_button.title isEqualToString:@"Quit"], @"footer quit title");
    check(![g_footer_settings_button.title containsString:@"…"] &&
          ![g_footer_schedules_button.title containsString:@"…"] &&
          ![g_refresh_button.title containsString:@"…"] &&
          ![g_quit_button.title containsString:@"…"], @"footer titles have no ellipsis");
    check(g_helper_banner_button != nil && g_helper_banner_button.tag == 5,
          @"helper settings button targets Hardware tab 5");

    // Basic quick actions: Top Up and Pause span the full 332pt content width.
    check(g_discharge_button.hidden, @"basic discharge hidden in regression");
    check(fabs(NSMinX(g_topup_button.frame) - 14.0) < 0.5, @"basic topup starts at 14");
    check(fabs(g_topup_button.frame.size.width - 162.0) < 0.5, @"basic topup width 162");
    check(fabs(NSMinX(g_pause_button.frame) - 184.0) < 0.5, @"basic pause starts at 184");
    check(fabs(NSMaxX(g_pause_button.frame) - 346.0) < 0.5, @"basic pause ends at 346");

    // Mode card compacts with no banners and popover height tracks it.
    check(g_mode_card != nil && g_mode_card.frame.size.height < 80.0,
          @"mode card compacts when no banners are visible");
    check(fabs(g_popover.contentSize.height - (g_mode_card.frame.size.height + 602.0)) < 0.5,
          @"popover height tracks compact mode card");

    // Top-right SOC readout color states.
    clot_pro_ui_update_telemetry(89, 1, 1, 0, 2850, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_CHARGING, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_soc_label.textColor isEqual:clot_text_primary_color()],
          @"soc label uses palette primary ink/bone at normal charging 89%");
    clot_pro_ui_update_engine(CLOT_UI_MODE_HEAT_PROTECT, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_soc_label.textColor isEqual:clot_amber_color()],
          @"soc label is amber in HeatProtect");
    clot_pro_ui_update_telemetry(15, 1, 1, 0, 2850, 14200, 5000, 97, 132);
    check([g_soc_label.textColor isEqual:clot_alert_text_color()],
          @"soc label uses alert text color at low soc");
    clot_pro_ui_update_telemetry(89, 1, 1, 0, 2850, 14200, 5000, 97, 132);
    clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 0,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check([g_soc_label.textColor isEqual:clot_alert_text_color()],
          @"soc label uses alert text color when suspended");

    // Mismatch + control banners expand the mode card and popover content height.
    clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_POWERUI, 15,
                              80, 80, 100, 75, 100, 0, 1,
                              CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
    check(g_mode_card.frame.size.height > 100.0,
          @"mode card expands when banners are visible");
    check(fabs(g_popover.contentSize.height - (g_mode_card.frame.size.height + 602.0)) < 0.5,
          @"popover height tracks expanded mode card");
    check_all_layout(@"regression-basic");
    clot_pro_ui_teardown();

    // Lazy settings in Basic without calling clot_pro_ui_test_build_views first.
    clot_pro_ui_init(0);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_basic_state();
    clot_pro_ui_open_settings(2);
    check(g_settings_window != nil, @"lazy settings window created in basic");
    check(g_cal_basic_note != nil && !g_cal_basic_note.hidden,
          @"basic lazy calibration note visible");
    check(g_cal_pro_view != nil && g_cal_pro_view.hidden,
          @"basic lazy calibration pro view hidden");
    check(g_hardware_basic_view != nil && !g_hardware_basic_view.hidden,
          @"basic lazy hardware basic view visible");
    check(g_hardware_pro_view != nil && g_hardware_pro_view.hidden,
          @"basic lazy hardware pro view hidden");
    check([[g_tab_control labelForSegment:5] isEqualToString:@"Safety"],
          @"basic lazy tab 5 labeled Safety");
    check(g_selected_tab == 2 && !g_tab_views[2].hidden && g_tab_views[0].hidden,
          @"basic lazy settings tab visibility");
    [g_settings_window orderOut:nil];
    clot_pro_ui_teardown();

    // Lazy settings in Pro, then built popover checks.
    clot_pro_ui_init(1);
    clot_pro_ui_set_action_handler(test_action_handler);
    clot_pro_ui_set_schedule_handler(test_schedule_handler);
    push_pro_state();
    clot_pro_ui_open_settings(2);
    check(g_settings_window != nil, @"lazy settings window created in pro");
    check(g_cal_basic_note != nil && g_cal_basic_note.hidden,
          @"pro lazy calibration note hidden");
    check(g_cal_pro_view != nil && !g_cal_pro_view.hidden,
          @"pro lazy calibration pro view visible");
    check(g_hardware_basic_view != nil && g_hardware_basic_view.hidden,
          @"pro lazy hardware basic view hidden");
    check(g_hardware_pro_view != nil && !g_hardware_pro_view.hidden,
          @"pro lazy hardware pro view visible");
    check([[g_tab_control labelForSegment:5] isEqualToString:@"Hardware"],
          @"pro lazy tab 5 labeled Hardware");
    [g_settings_window orderOut:nil];

    check(clot_pro_ui_test_build_views() == 1, @"pro regression build views");
    check(g_helper_banner_button != nil && g_helper_banner_button.tag == 5,
          @"pro helper settings tag 5");
    [g_controller handleSettingsButton:g_helper_banner_button];
    check(g_selected_tab == 5 && g_tab_control.selectedSegment == 5,
          @"helper settings button opens Hardware tab");
    [g_settings_window orderOut:nil];
    check(!g_discharge_button.hidden, @"pro discharge visible in regression");
    check(fabs(NSMinX(g_topup_button.frame) - 14.0) < 0.5, @"pro topup starts at 14");
    check(fabs(g_topup_button.frame.size.width - g_pause_button.frame.size.width) < 0.5 &&
          fabs(g_pause_button.frame.size.width - g_discharge_button.frame.size.width) < 0.5,
          @"pro quick action buttons share equal widths");
    check(fabs(NSMaxX(g_discharge_button.frame) - 346.0) < 0.5,
          @"pro quick actions span to 346");
    // Resizing popover content must preserve AppKit's popover frame origin inset
    // so content stays horizontally centered inside _NSPopoverFrame.
    NSRect insetFrame = g_popover_root.frame;
    insetFrame.origin = NSMakePoint(13.0, 13.0);
    g_popover_root.frame = insetFrame;
    clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_TAHOE, 27,
                              75, 20, 100, 60, 70, 0, 1,
                              CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
    check(fabs(g_popover_root.frame.origin.x - 13.0) < 0.5 &&
          fabs(g_popover_root.frame.origin.y - 13.0) < 0.5,
          @"popover resize preserves root frame origin inset");
    check(g_mode_card.frame.size.height > 100.0,
          @"pro control/helper/mismatch banners expand mode card");
    check(fabs(g_popover.contentSize.height - (g_mode_card.frame.size.height + 602.0)) < 0.5,
          @"pro popover height tracks mode card");
    check_all_layout(@"regression-pro");
    clot_pro_ui_teardown();
}

static void register_test_fonts(void) {
    NSString *dir = nil;
    const char *env = getenv("CLOT_PRO_FONTS");
    if (env != NULL && env[0] != '\0') {
        dir = [NSString stringWithUTF8String:env];
    }
    if (dir == nil) {
        NSString *source = [NSString stringWithUTF8String:__FILE__];
        dir = [[source stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../../fonts"];
    }
    for (NSString *face in @[@"OpenMono-Regular", @"OpenMono-SemiBold"]) {
        NSString *path = [dir stringByAppendingPathComponent:[face stringByAppendingString:@".ttf"]];
        NSURL *url = [NSURL fileURLWithPath:path];
        check(url != nil, [NSString stringWithFormat:@"bundled font path for %@", face]);
        if (url == nil) continue;
        CFArrayRef descriptors = CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)url);
        check(descriptors != NULL && CFArrayGetCount(descriptors) > 0,
              [NSString stringWithFormat:@"bundled font file readable: %@", face]);
        if (descriptors != NULL) CFRelease(descriptors);
        CFErrorRef error = NULL;
        CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error);
        if (error != NULL) CFRelease(error);
    }
}

static void check_control_fonts(NSView *view, NSString *path) {
    if ([view isKindOfClass:[NSTextField class]] ||
        [view isKindOfClass:[NSButton class]] ||
        [view isKindOfClass:[NSSegmentedControl class]]) {
        NSFont *font = [(NSControl *)view font];
        if (font != nil) {
            check([font.fontName hasPrefix:@"OpenMono"],
                  [NSString stringWithFormat:@"OpenMono font in %@: %@", path, font.fontName]);
        }
    }
    if ([view isKindOfClass:[NSControl class]]) return;
    for (NSView *sub in view.subviews) {
        check_control_fonts(sub, [path stringByAppendingFormat:@"/%@", NSStringFromClass([sub class])]);
    }
}

static void check_text_fits(NSView *view, NSString *path) {
    if (view.hidden) return;
    if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        NSString *text = field.stringValue ?: @"";
        if (text.length > 0 && field.font != nil) {
            if (!field.cell.wraps) {
                CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName: field.font}].width;
                check(width <= field.bounds.size.width + 0.5,
                      [NSString stringWithFormat:@"label fits %@: %.1f in %.1f (%@)",
                       path, width, field.bounds.size.width, text]);
            } else {
                NSSize want = [field.cell cellSizeForBounds:NSMakeRect(0, 0, field.bounds.size.width, 10000)];
                check(want.height <= field.bounds.size.height + 1.0,
                      [NSString stringWithFormat:@"wrapping label fits %@: %.1f in %.1f (%@)",
                       path, want.height, field.bounds.size.height, text]);
            }
        }
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSButton *button = (NSButton *)view;
        NSString *title = button.title ?: @"";
        if (title.length > 0 && button.font != nil) {
            CGFloat width = [title sizeWithAttributes:@{NSFontAttributeName: button.font}].width;
            CGFloat imageWidth = (button.image != nil && button.imagePosition != NSNoImage)
                ? button.image.size.width : 0.0;
            check(width + imageWidth + 6.0 <= button.bounds.size.width + 0.5,
                  [NSString stringWithFormat:@"button title fits %@: %.1f+%.1f in %.1f (%@)",
                   path, width, imageWidth, button.bounds.size.width, title]);
            check(button.intrinsicContentSize.width <= button.bounds.size.width + 3.0,
                  [NSString stringWithFormat:@"button intrinsic fits %@: %.1f in %.1f (%@)",
                   path, button.intrinsicContentSize.width, button.bounds.size.width, title]);
        }
    } else if ([view isKindOfClass:[NSSegmentedControl class]]) {
        NSSegmentedControl *segments = (NSSegmentedControl *)view;
        for (NSInteger i = 0; i < segments.segmentCount; i++) {
            NSString *label = [segments labelForSegment:i] ?: @"";
            if (label.length == 0 || segments.font == nil) continue;
            CGFloat width = [label sizeWithAttributes:@{NSFontAttributeName: segments.font}].width;
            CGFloat segmentWidth = [segments widthForSegment:i];
            if (segmentWidth <= 0.0) segmentWidth = segments.bounds.size.width / segments.segmentCount;
            check(width + 8.0 <= segmentWidth + 0.5,
                  [NSString stringWithFormat:@"segment label fits %@: %.1f in %.1f (%@)",
                   path, width, segmentWidth, label]);
        }
    }
    if ([view isKindOfClass:[NSControl class]]) return;
    for (NSView *sub in view.subviews) {
        check_text_fits(sub, [path stringByAppendingFormat:@"/%@", NSStringFromClass([sub class])]);
    }
}

static NSColor *resolved_color_for_appearance(NSColor *color, NSAppearance *appearance) {
    __block NSColor *resolved = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        resolved = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    }];
    return resolved;
}

static NSBitmapImageRep *render_view_with_appearance(NSView *view, NSAppearance *appearance) {
    if (view == nil || appearance == nil) return nil;
    NSRect bounds = view.bounds;
    if (bounds.size.width <= 0.0 || bounds.size.height <= 0.0) return nil;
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
    if (rep == nil) return nil;
    if (rep.bitmapData != NULL) {
        memset(rep.bitmapData, 0, (size_t)(rep.bytesPerRow * height));
    }
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (context == nil) return nil;
    NSAppearance *saved = view.appearance;
    view.appearance = appearance;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:context];
    [appearance performAsCurrentDrawingAppearance:^{
        [view drawRect:bounds];
    }];
    [context flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    view.appearance = saved;
    return rep;
}

static NSInteger count_pixels_near_color(NSBitmapImageRep *rep, NSColor *target, CGFloat tolerance) {
    if (rep == nil || target == nil || rep.bitmapData == NULL) return 0;
    NSColor *srgb = [target colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (srgb == nil) return 0;
    NSInteger tr = (NSInteger)lround(srgb.redComponent * 255.0);
    NSInteger tg = (NSInteger)lround(srgb.greenComponent * 255.0);
    NSInteger tb = (NSInteger)lround(srgb.blueComponent * 255.0);
    NSInteger tol = (NSInteger)lround(tolerance * 255.0);
    NSInteger count = 0;
    unsigned char *data = rep.bitmapData;
    NSInteger bpr = rep.bytesPerRow;
    NSInteger spp = rep.samplesPerPixel;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) {
        unsigned char *row = data + y * bpr;
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            unsigned char *p = row + x * spp;
            if (spp < 4 || p[3] < 128) continue;
            if (labs((long)p[0] - (long)tr) <= tol &&
                labs((long)p[1] - (long)tg) <= tol &&
                labs((long)p[2] - (long)tb) <= tol) {
                count++;
            }
        }
    }
    return count;
}

static void check_chart_series_pixels(NSView *view, NSAppearance *appearance,
                                      int32_t seriesKind, NSInteger minimumPixels,
                                      NSString *label) {
    NSBitmapImageRep *rep = render_view_with_appearance(view, appearance);
    NSColor *seriesColor = resolved_color_for_appearance(sparkline_color_for_kind(seriesKind), appearance);
    NSInteger pixels = count_pixels_near_color(rep, seriesColor, 0.12);
    check(rep != nil && pixels >= minimumPixels,
          [NSString stringWithFormat:@"%@ rendered %ld series pixels (min %ld)",
           label, (long)pixels, (long)minimumPixels]);
}

static CGFloat relative_luminance(NSColor *color) {
    if (color == nil) return 0.0;
    NSColor *srgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (srgb == nil) return 0.0;
    CGFloat comps[3] = {srgb.redComponent, srgb.greenComponent, srgb.blueComponent};
    CGFloat linear[3] = {0.0, 0.0, 0.0};
    for (int i = 0; i < 3; i++) {
        CGFloat c = comps[i];
        linear[i] = c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

static CGFloat contrast_ratio(NSColor *a, NSColor *b) {
    CGFloat la = relative_luminance(a);
    CGFloat lb = relative_luminance(b);
    if (la < lb) {
        CGFloat t = la;
        la = lb;
        lb = t;
    }
    return (la + 0.05) / (lb + 0.05);
}

static void test_hero_geometry_and_contrast(void) {
    NSRect card = NSMakeRect(0, 0, 332, 132);
    NSPoint center = clot_ring_center(card);
    CGFloat extent = clot_ring_outer_extent();
    NSRect textRect = clot_ring_text_rect(card);
    check(fabs(center.x - 77.0) < 0.01 && fabs(center.y - 66.0) < 0.01,
          @"hero ring center is left-aligned at x=77");
    check(center.x - extent >= 6.0, @"hero ticks clear left panel edge by >=6pt");
    check(center.y - extent >= 6.0, @"hero ticks clear top panel edge by >=6pt");
    check(center.x + extent + 6.0 <= textRect.origin.x,
          @"right status region clears hero ticks");
    check(textRect.origin.x + textRect.size.width <= 332.0 - 6.0,
          @"right status region stays inside panel margin");
    check(fabs(textRect.size.width - kClotRingTextWidth) < 0.01,
          @"right status region width is fixed");
    check([clot_ring_soc_font().fontName isEqualToString:@"OpenMono-SemiBold"] &&
          fabs(clot_ring_soc_font().pointSize - 29.0) < 0.01,
          @"hero percentage uses OpenMono SemiBold 29");
    check([clot_ring_status_font().fontName isEqualToString:@"OpenMono-SemiBold"] &&
          fabs(clot_ring_status_font().pointSize - 15.0) < 0.01,
          @"hero status uses OpenMono SemiBold 15");
    check([clot_ring_eta_font().fontName isEqualToString:@"OpenMono-Regular"] &&
          fabs(clot_ring_eta_font().pointSize - 11.5) < 0.01,
          @"hero ETA uses OpenMono Regular 11.5");
    CGFloat innerDiameter = 2.0 * (kClotRingRadius - kClotRingLineWidth / 2.0);
    NSFont *socFont = clot_ring_soc_font();
    NSArray<NSString *> *socTexts = @[@"100%", @"0%", @"—"];
    for (NSString *text in socTexts) {
        NSSize size = [text sizeWithAttributes:@{NSFontAttributeName: socFont}];
        check(size.width <= innerDiameter - 4.0,
              [NSString stringWithFormat:@"hero center fits inside ring: %@ (%.1f)", text, size.width]);
        check(size.height <= innerDiameter - 4.0,
              [NSString stringWithFormat:@"hero center height fits inside ring: %@ (%.1f)", text, size.height]);
    }
    NSFont *statusFont = clot_ring_status_font();
    NSArray<NSString *> *statusTexts = @[@"Charging", @"Paused", @"Sailing", @"Discharging",
                                         @"Top Up", @"Thermal Hold", @"High Temp Alert",
                                         @"Calibrating", @"Deferred", @"Observing", @"Suspended", @"Idle"];
    for (NSString *text in statusTexts) {
        CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName: statusFont}].width;
        check(width <= textRect.size.width,
              [NSString stringWithFormat:@"hero status fits right region: %@ (%.1f)", text, width]);
        NSFont *fitted = clot_ring_fit_font(text, 15.0, 11.0, NSFontWeightSemibold, NO);
        check(fabs(fitted.pointSize - 15.0) < 0.01,
              [NSString stringWithFormat:@"hero status keeps 15pt: %@", text]);
    }
    NSFont *etaFont = clot_ring_eta_font();
    NSArray<NSString *> *etaTexts = @[@"Discharging to 100%", @"Charging to 100%",
                                      @"~23h 59m to 100%", @"~24h left", @"Sailing 75–80%",
                                      @"~47m to 75%", @"Held at 85%", @"Writes paused"];
    for (NSString *text in etaTexts) {
        CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName: etaFont}].width;
        check(width <= textRect.size.width,
              [NSString stringWithFormat:@"hero ETA fits right region: %@ (%.1f)", text, width]);
        NSFont *fitted = clot_ring_fit_font(text, 11.5, 9.5, NSFontWeightRegular, YES);
        check(fabs(fitted.pointSize - 11.5) < 0.01,
              [NSString stringWithFormat:@"hero ETA keeps 11.5pt: %@", text]);
    }
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSColor *lightPanel = resolved_color_for_appearance(clot_panel_color(), light);
    NSColor *darkPanel = resolved_color_for_appearance(clot_panel_color(), dark);
    NSArray<NSColor *> *lightTexts = @[clot_text_secondary_color(), clot_info_text_color(),
                                       clot_amber_color(), clot_healthy_color(),
                                       clot_alert_text_color(), clot_accent_color()];
    for (NSColor *color in lightTexts) {
        NSColor *resolved = resolved_color_for_appearance(color, light);
        check(contrast_ratio(resolved, lightPanel) >= 4.5,
              [NSString stringWithFormat:@"light text contrast >= 4.5 (%.2f)",
               contrast_ratio(resolved, lightPanel)]);
    }
    NSArray<NSColor *> *darkTexts = @[clot_text_secondary_color(), clot_info_text_color(),
                                      clot_amber_color(), clot_healthy_color(),
                                      clot_alert_text_color()];
    for (NSColor *color in darkTexts) {
        NSColor *resolved = resolved_color_for_appearance(color, dark);
        check(contrast_ratio(resolved, darkPanel) >= 4.5,
              [NSString stringWithFormat:@"dark text contrast >= 4.5 (%.2f)",
               contrast_ratio(resolved, darkPanel)]);
    }
}

static void push_holding_full(int32_t mode, int32_t soc, int32_t charging,
                              int32_t external_power, int32_t stale,
                              int32_t mismatch, int32_t limit,
                              int32_t slider_min, int32_t slider_max,
                              int32_t battery_mw, int32_t topup_active,
                              int32_t discharging_active, int32_t paused_active,
                              int32_t eta_kind, int32_t eta_minutes) {
    clot_pro_ui_update_telemetry(soc, charging, external_power, stale, 2850,
                                 battery_mw, 5000, 97, 132);
    clot_pro_ui_update_settings(80, 1, 0, 5, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
    clot_pro_ui_update_engine(mode, CLOT_UI_BACKEND_TAHOE, 27,
                              limit, slider_min, slider_max, 75, 100, 0, mismatch,
                              CLOT_UI_HELPER_ENABLED, 0, topup_active,
                              discharging_active, paused_active);
    clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000,
                                       eta_minutes, eta_kind);
}

static void push_holding_scenario(int32_t mode, int32_t soc, int32_t charging,
                                  int32_t external_power, int32_t stale,
                                  int32_t mismatch, int32_t limit,
                                  int32_t paused_active) {
    push_holding_full(mode, soc, charging, external_power, stale, mismatch, limit,
                      20, 100, 0, 0, 0, paused_active,
                      CLOT_UI_ETA_NONE, 0);
}

static void expect_no_hold(NSString *label) {
    check(!g_battery_ring_view.holding,
          [label stringByAppendingString:@" hides ring holding state"]);
    check(![g_battery_ring_view.etaText containsString:@"Held at"],
          [label stringByAppendingString:@" hides ring Held at text"]);
    check(![g_hist_eta_label.stringValue containsString:@"Held at"],
          [label stringByAppendingString:@" hides History Held at text"]);
}

static void expect_hold(NSString *label, int32_t limit) {
    NSString *expected = [NSString stringWithFormat:@"Held at %d%%", limit];
    check(g_battery_ring_view.holding,
          [label stringByAppendingString:@" shows ring holding state"]);
    check([g_battery_ring_view.etaText isEqualToString:expected],
          [NSString stringWithFormat:@"%@ shows ring %@ (got %@)",
           label, expected, g_battery_ring_view.etaText]);
    check([g_hist_eta_label.stringValue isEqualToString:expected],
          [NSString stringWithFormat:@"%@ shows History %@ (got %@)",
           label, expected, g_hist_eta_label.stringValue]);
}

static void test_holding_evidence_and_eta(void) {
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"hold evidence build views");
        NSString *edition = pro ? @"pro" : @"basic";

        // Normal hold: engine Pause at the valid actual limit, fresh AC power,
        // affirmative not-charging, quiet battery power, and SOC exactly at limit.
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 0);
        expect_hold([edition stringByAppendingString:@"/normal hold 80/80"], 80);

        // A settings refresh cannot establish a new hold before the engine responds.
        clot_pro_ui_update_telemetry(85, CLOT_UI_CHARGE_NOT_CHARGING, 1, 0, 2850, 0, 5000, 97, 132);
        clot_pro_ui_update_settings(85, 0, 0, 5, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
        expect_no_hold([edition stringByAppendingString:@"/unconfirmed settings limit"]);

        // Unknown measured battery power is ignored without abs overflow.
        push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 80, 20, 100, INT32_MIN, 0, 0, 0,
                          CLOT_UI_ETA_NONE, 0);
        expect_hold([edition stringByAppendingString:@"/hold with unknown battery mw"], 80);

        // Noise-level measured power inside the 500 mW threshold still allows a hold.
        int32_t noisePower[2] = {500, -500};
        for (int i = 0; i < 2; i++) {
            push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 20, 100, noisePower[i], 0, 0, 0,
                              CLOT_UI_ETA_NONE, 0);
            expect_hold([edition stringByAppendingFormat:@"/hold with noise power %d",
                         noisePower[i]], 80);
        }

        // Significant measured charge/discharge contradicts a hold.
        int32_t chargedPower[6] = {5000, -5000, 501, -501, INT32_MAX, INT32_MIN + 1};
        for (int i = 0; i < 6; i++) {
            push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 20, 100, chargedPower[i], 0, 0, 0,
                              CLOT_UI_ETA_NONE, 0);
            expect_no_hold([edition stringByAppendingFormat:@"/measured power %d",
                            chargedPower[i]]);
        }

        // Active discharge/topup flags reject even if mode is Pause.
        push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 80, 20, 100, 0, 1, 0, 0,
                          CLOT_UI_ETA_NONE, 0);
        expect_no_hold([edition stringByAppendingString:@"/active topup"]);
        push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 80, 20, 100, 0, 0, 1, 0,
                          CLOT_UI_ETA_NONE, 0);
        expect_no_hold([edition stringByAppendingString:@"/active discharge"]);

        // Conflicting active ETA suppresses the hold and keeps honest ETA text.
        int32_t etaKinds[4] = {
            CLOT_UI_ETA_TO_LIMIT, CLOT_UI_ETA_TO_FULL,
            CLOT_UI_ETA_TO_EMPTY, CLOT_UI_ETA_TO_TARGET,
        };
        for (int i = 0; i < 4; i++) {
            push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 20, 100, 0, 0, 0, 0,
                              etaKinds[i], 15);
            expect_no_hold([edition stringByAppendingFormat:@"/conflicting ETA kind %d",
                            etaKinds[i]]);
            check([g_battery_ring_view.etaText containsString:@"~15m"],
                  [edition stringByAppendingFormat:@"/conflicting ETA ring honest %d",
                   etaKinds[i]]);
        }
        push_holding_full(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 80, 20, 100, 0, 0, 0, 0,
                          CLOT_UI_ETA_NONE, 15);
        expect_no_hold([edition stringByAppendingString:@"/stale positive eta minutes"]);

        // SOC must exactly match the actual limit for "Held at N%".
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 90, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/soc 90 at limit 80"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 85, 0);
        expect_no_hold([edition stringByAppendingString:@"/below limit"]);

        // Effective limit conflicting with displayed slider bounds suppresses claims.
        push_holding_full(CLOT_UI_MODE_PAUSED, 75, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 75, 80, 100, 0, 0, 0, 0,
                          CLOT_UI_ETA_NONE, 0);
        expect_no_hold([edition stringByAppendingString:@"/limit below slider min"]);
        push_holding_full(CLOT_UI_MODE_PAUSED, 85, CLOT_UI_CHARGE_NOT_CHARGING,
                          1, 0, 0, 85, 20, 80, 0, 0, 0, 0,
                          CLOT_UI_ETA_NONE, 0);
        expect_no_hold([edition stringByAppendingString:@"/limit above slider max"]);

        // Idle must never invent a hold, even with AC power and SOC at limit.
        push_holding_scenario(CLOT_UI_MODE_IDLE, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/idle"]);
        check(g_battery_ring_view.etaText.length == 0 &&
              [g_hist_eta_label.stringValue isEqualToString:@"—"],
              [edition stringByAppendingString:@"/idle keeps honest blank ETA"]);

        // Unplugged/on-battery Idle occurs without authorization and is not a hold.
        push_holding_scenario(CLOT_UI_MODE_IDLE, 80, CLOT_UI_CHARGE_DISCHARGING,
                              0, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/unplugged idle"]);
        check(g_battery_ring_view.etaText.length == 0,
              [edition stringByAppendingString:@"/unplugged idle blank eta"]);

        // Paused on battery contradicts affirmative external power.
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_DISCHARGING,
                              0, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused on battery"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              0, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused no external power"]);

        // Charging and contradictory AC/charge states never show a hold.
        push_holding_scenario(CLOT_UI_MODE_CHARGING, 80, CLOT_UI_CHARGE_CHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/charging"]);
        check([g_battery_ring_view.etaText hasPrefix:@"Charging to"],
              [edition stringByAppendingString:@"/charging keeps ETA status"]);
        check([g_power_label.stringValue isEqualToString:@"Charging"],
              [edition stringByAppendingString:@"/charging power label honest"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_CHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused while charging"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_DISCHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused with discharging sentinel"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_UNKNOWN,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused with unknown sentinel"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, 2,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/paused with invalid charge code"]);

        // Nonzero sentinel checks in the power label stay honest for Discharging/Unknown.
        push_holding_scenario(CLOT_UI_MODE_IDLE, 80, CLOT_UI_CHARGE_DISCHARGING,
                              1, 0, 0, 80, 0);
        check(![g_power_label.stringValue containsString:@"Charging"],
              [edition stringByAppendingString:@"/discharging sentinel not labeled charging"]);
        push_holding_scenario(CLOT_UI_MODE_IDLE, 80, CLOT_UI_CHARGE_UNKNOWN,
                              1, 0, 0, 80, 0);
        check(![g_power_label.stringValue containsString:@"Charging"],
              [edition stringByAppendingString:@"/unknown sentinel not labeled charging"]);

        // Stale and mismatch readings suppress the hold and Held at text.
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 1, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/stale"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 1, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/mismatch"]);

        // Invalid actual limits and unknown/out-of-range SOC.
        int32_t badLimits[3] = {0, 19, 101};
        for (int i = 0; i < 3; i++) {
            push_holding_scenario(CLOT_UI_MODE_PAUSED, 80, CLOT_UI_CHARGE_NOT_CHARGING,
                                  1, 0, 0, badLimits[i], 0);
            expect_no_hold([edition stringByAppendingFormat:@"/invalid limit %d", badLimits[i]]);
        }
        push_holding_scenario(CLOT_UI_MODE_PAUSED, -1, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 80, 0);
        expect_no_hold([edition stringByAppendingString:@"/unknown soc"]);
        push_holding_scenario(CLOT_UI_MODE_PAUSED, 101, CLOT_UI_CHARGE_NOT_CHARGING,
                              1, 0, 0, 101, 0);
        expect_no_hold([edition stringByAppendingString:@"/soc over 100"]);

        // Other engine modes never qualify as a limit hold.
        int32_t otherModes[10] = {
            CLOT_UI_MODE_IDLE, CLOT_UI_MODE_CHARGING, CLOT_UI_MODE_SAILING,
            CLOT_UI_MODE_DISCHARGING, CLOT_UI_MODE_TOPUP, CLOT_UI_MODE_HEAT_PROTECT,
            CLOT_UI_MODE_CALIBRATION, CLOT_UI_MODE_DEFERRED_APPLE_CAL,
            CLOT_UI_MODE_OBSERVING, CLOT_UI_MODE_SUSPENDED,
        };
        for (int i = 0; i < 10; i++) {
            push_holding_scenario(otherModes[i], 80, CLOT_UI_CHARGE_NOT_CHARGING,
                                  1, 0, 0, 80, 0);
            expect_no_hold([edition stringByAppendingFormat:@"/mode %d", otherModes[i]]);
        }

        clot_pro_ui_teardown();
    }
}

static void test_history_feedback_layout_for_both_editions(void) {
    NSArray<NSString *> *realErrors = @[
        @"Export could not be started.",
        @"CSV export failed",
        @"The file “clot-history.csv” couldn’t be saved because the volume does not have enough space.",
        @"Unable to encode history CSV as UTF-8",
    ];
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"feedback layout build views");
        g_selected_tab = 4;
        apply_tab_visibility();
        NSString *edition = pro ? @"pro" : @"basic";
        NSTextField *label = g_export_feedback_label;
        check(label != nil &&
              [label.accessibilityIdentifier isEqualToString:@"clot.pro.history.feedback"],
              [edition stringByAppendingString:@"/history feedback exists"]);
        check(label.cell.wraps &&
              label.cell.lineBreakMode != NSLineBreakByTruncatingTail,
              [edition stringByAppendingString:@"/history feedback wraps without tail truncation"]);
        check(label.bounds.size.width >= 520.0,
              [edition stringByAppendingString:@"/history feedback full width"]);
        check(label.bounds.size.height >= 36.0,
              [edition stringByAppendingString:@"/history feedback sufficient height"]);
        check(label.selectable,
              [edition stringByAppendingString:@"/history feedback selectable"]);

        for (NSString *error in realErrors) {
            clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_EXPORT_CSV, 0, error.UTF8String);
            check([label.stringValue isEqualToString:error] &&
                  !label.hidden &&
                  [label.textColor isEqual:clot_alert_text_color()],
                  [edition stringByAppendingFormat:@"/real error shown: %@", error]);
            check([label.toolTip isEqualToString:error] &&
                  [label accessibilityHelp] != nil &&
                  [[label accessibilityHelp] isEqualToString:error],
                  [edition stringByAppendingFormat:@"/real error accessible in full: %@", error]);
            NSSize want = [label.cell cellSizeForBounds:NSMakeRect(0, 0, label.bounds.size.width, 10000)];
            check(want.height <= label.bounds.size.height + 1.0,
                  [NSString stringWithFormat:@"%@/real error fits wrapped frame: %.1f in %.1f",
                   edition, want.height, label.bounds.size.height]);
            check(!g_tab_views[4].hidden,
                  [edition stringByAppendingString:@"/history tab visible for fit check"]);
            check_text_fits(g_tab_views[4],
                            [edition stringByAppendingFormat:@"/history/%@", error]);
        }

        clot_pro_ui_teardown();
    }
}

static void test_typography_palette_and_layout(void) {
    check([clot_ui_font(12.0, NSFontWeightRegular, NO).fontName isEqualToString:@"OpenMono-Regular"],
          @"regular UI font resolves OpenMono-Regular");
    check([clot_ui_font(12.0, NSFontWeightSemibold, NO).fontName isEqualToString:@"OpenMono-SemiBold"],
          @"semibold UI font resolves OpenMono-SemiBold");
    NSFont *fallback = clot_ui_font_named(@"ClotMissingFontName", 12.0, NSFontWeightMedium, YES);
    check(fallback != nil && ![fallback.fontName hasPrefix:@"OpenMono"],
          @"missing font falls back to system typography");

    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    check(!clot_is_dark_appearance(light) && clot_is_dark_appearance(dark),
          @"palette appearance detection distinguishes light and dark");
    NSColor *lightCanvas = resolved_color_for_appearance(clot_canvas_color(), light);
    NSColor *darkCanvas = resolved_color_for_appearance(clot_canvas_color(), dark);
    check(lightCanvas != nil && lightCanvas.redComponent > 0.9 && lightCanvas.greenComponent > 0.9 &&
          lightCanvas.blueComponent > 0.9, @"light canvas resolves ivory blush");
    check(darkCanvas != nil && darkCanvas.redComponent < 0.2 && darkCanvas.greenComponent < 0.1 &&
          darkCanvas.blueComponent < 0.15, @"dark canvas resolves burgundy black");
    NSColor *lightAccent = resolved_color_for_appearance(clot_accent_color(), light);
    NSColor *darkAccent = resolved_color_for_appearance(clot_accent_color(), dark);
    check(lightAccent != nil && darkAccent != nil &&
          lightAccent.redComponent > lightAccent.greenComponent &&
          darkAccent.redComponent > darkAccent.greenComponent,
          @"crimson accent stays in the red family across appearances");

    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"typography build views");
        NSString *edition = pro ? @"pro" : @"basic";
        check_control_fonts(g_popover_root, [edition stringByAppendingString:@"/popover"]);
        check_text_fits(g_popover_root, [edition stringByAppendingString:@"/popover"]);
        NSView *mark = find_view_by_identifier(g_popover_root, @"clot.pro.mark");
        check(mark != nil && [mark isKindOfClass:[ClotDropMarkView class]],
              @"bespoke crimson drop mark beside title");
        check([g_title_label.font.fontName hasPrefix:@"OpenMono"] &&
              [g_soc_label.font.fontName hasPrefix:@"OpenMono"] &&
              [g_battery_ring_view.superview isKindOfClass:[ClotCardView class]],
              @"header and hero gauge typography and panel");

        for (int tab = 0; tab < 6; tab++) {
            g_selected_tab = tab;
            apply_tab_visibility();
            check_control_fonts(g_tab_views[tab],
                                [NSString stringWithFormat:@"%@/tab%d", edition, tab]);
            check_text_fits(g_tab_views[tab],
                            [NSString stringWithFormat:@"%@/tab%d", edition, tab]);
        }

        for (int i = 0; i < 8; i++) {
            clot_pro_ui_update_schedule(i, 1, 31, 7 + i, 30, 3, 70, 90);
        }
        g_selected_tab = 3;
        apply_tab_visibility();
        NSSize summaryWant = [g_schedule_summary.cell
            cellSizeForBounds:NSMakeRect(0, 0, g_schedule_summary.bounds.size.width, 10000)];
        check(summaryWant.height <= g_schedule_summary.bounds.size.height + 1.0,
              @"all eight schedule rows fit the summary card");

        if (pro) {
            clot_pro_ui_update_engine(CLOT_UI_MODE_TOPUP, CLOT_UI_BACKEND_TAHOE, 27,
                                      75, 20, 100, 60, 100, 0, 0,
                                      CLOT_UI_HELPER_ENABLED, 0, 1, 0, 0);
            check([g_topup_button.title isEqualToString:@"Stop Top Up"], @"stop top up title");
            check(g_topup_button.image == nil, @"stop top up omits symbol for compact fit");
            check_text_fits(g_popover_root, @"pro/stop-topup");
            clot_pro_ui_update_engine(CLOT_UI_MODE_DISCHARGING, CLOT_UI_BACKEND_TAHOE, 27,
                                      75, 20, 100, 60, 70, 0, 0,
                                      CLOT_UI_HELPER_ENABLED, 0, 0, 1, 0);
            check([g_discharge_button.title isEqualToString:@"Stop Discharge"],
                  @"stop discharge title");
            check(g_discharge_button.image == nil, @"stop discharge omits symbol for compact fit");
            check_text_fits(g_popover_root, @"pro/stop-discharge");

            clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_PREFERENCES, 15,
                                      80, 80, 100, 75, 100, 0, 1,
                                      CLOT_UI_HELPER_REQUIRES_APPROVAL, 0, 0, 0, 0);
            check_text_fits(g_popover_root, @"pro/warning-banners");

            clot_pro_ui_update_engine(CLOT_UI_MODE_DISCHARGING, CLOT_UI_BACKEND_TAHOE, 27,
                                      100, 20, 100, 60, 100, 0, 0,
                                      CLOT_UI_HELPER_ENABLED, 0, 0, 1, 0);
            clot_pro_ui_update_history_summary(120, 45, 100, 72, 3850, 5200, 35, 30000, 0,
                                               CLOT_UI_ETA_NONE);
            check([g_hist_eta_label.stringValue isEqualToString:@"Discharging to 100%"],
                  @"history ETA long discharging label");
            g_selected_tab = 4;
            apply_tab_visibility();
            check_text_fits(g_tab_views[4], @"pro/history-long-eta");
            clot_pro_ui_update_engine(CLOT_UI_MODE_CHARGING, CLOT_UI_BACKEND_TAHOE, 27,
                                      100, 20, 100, 60, 100, 0, 0,
                                      CLOT_UI_HELPER_ENABLED, 0, 0, 0, 0);
            clot_pro_ui_update_history_summary(120, 45, 100, 72, 3850, 5200, 35, 30000, 1439,
                                               CLOT_UI_ETA_TO_LIMIT);
            check([g_hist_eta_label.stringValue isEqualToString:@"~23h 59m to 100%"],
                  @"history ETA near 24h label");
            check_text_fits(g_tab_views[4], @"pro/history-near-24h");
            clot_pro_ui_update_history_summary(120, 45, 100, 72, 3850, 5200, 35, 30000, 1440,
                                               CLOT_UI_ETA_TO_EMPTY);
            check([g_hist_eta_label.stringValue isEqualToString:@"~24h left"],
                  @"history ETA 24h left label");
            check_text_fits(g_tab_views[4], @"pro/history-24h-left");
        }

        int32_t chart_soc[10] = {41, 46, 52, 59, 66, 73, 78, 82, 85, 84};
        int32_t chart_power[10] = {800, 1600, 2500, 3400, 3900, 3200, 1800, 400, -1400, -2600};
        int32_t chart_temp[10] = {3120, 3180, 3250, 3310, 3370, 3420, 3400, 3360, 3300, 3260};
        clot_pro_ui_update_history_series(10, chart_soc, chart_power, chart_temp);

        NSAppearance *saved = NSApp.appearance;
        for (int darkMode = 0; darkMode <= 1; darkMode++) {
            NSAppearance *appearance = darkMode ? dark : light;
            NSApp.appearance = appearance;
            for (int32_t kind = 0; kind < 3; kind++) {
                g_history_segment.selectedSegment = kind;
                [g_controller handleHistorySeriesChange:g_history_segment];
                check(g_mini_sparkline_view.seriesKind == kind &&
                      g_history_chart_view.seriesKind == kind,
                      [NSString stringWithFormat:@"%@/history series %d selected",
                       edition, kind]);
                check(g_mini_sparkline_view.socPoints.count == 10 &&
                      g_mini_sparkline_view.powerMwPoints.count == 10 &&
                      g_mini_sparkline_view.tempCentiPoints.count == 10 &&
                      g_history_chart_view.socPoints.count == 10 &&
                      g_history_chart_view.powerMwPoints.count == 10 &&
                      g_history_chart_view.tempCentiPoints.count == 10,
                      [NSString stringWithFormat:@"%@/history series %d populated",
                       edition, kind]);
                NSString *modeName = darkMode ? @"dark" : @"light";
                check_chart_series_pixels(g_mini_sparkline_view, appearance, kind, 20,
                    [NSString stringWithFormat:@"%@/mini/%@/series%d", edition, modeName, kind]);
                check_chart_series_pixels(g_history_chart_view, appearance, kind, 60,
                    [NSString stringWithFormat:@"%@/history/%@/series%d", edition, modeName, kind]);
            }
            check(clot_pro_ui_test_render_custom_views() == 1,
                  @"custom gauge and charts render in light and dark");
        }
        NSApp.appearance = saved;
        clot_pro_ui_teardown();
    }
}

static void test_telemetry_details_rendering(void) {
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"telemetry details build views");
        NSString *edition = pro ? @"pro" : @"basic";

        clot_pro_ui_update_telemetry_details(67, 4210, 4340, 79);
        check([g_adapter_value.stringValue isEqualToString:@"19.2W/67W"],
              [edition stringByAppendingString:@"/adapter live plus rated"]);
        check([g_adapter_value.toolTip isEqualToString:@"Live adapter power: 19.2 W · Rated: 67 W"],
              [edition stringByAppendingString:@"/adapter live rated tooltip"]);
        check([g_health_value.stringValue isEqualToString:@"97%"],
              [edition stringByAppendingString:@"/health concise percent"]);
        check([g_health_value.toolTip isEqualToString:@"Full / Design: 4,210 / 4,340 mAh"],
              [edition stringByAppendingString:@"/health capacity tooltip"]);
        check([[g_health_value accessibilityHelp] isEqualToString:@"Full / Design: 4,210 / 4,340 mAh"],
              [edition stringByAppendingString:@"/health capacity accessibility help"]);
        check([g_power_label.stringValue containsString:@"HW ≈79%"],
              [edition stringByAppendingString:@"/hardware percent readout"]);
        check([g_power_label.toolTip containsString:@"79%"],
              [edition stringByAppendingString:@"/hardware percent tooltip"]);

        // Longest values must still fit the compact cells.
        clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, INT32_MIN, 0,
                                           CLOT_UI_ETA_NONE);
        clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, 0, 400000, 97, 132);
        clot_pro_ui_update_telemetry_details(1000, 999999, 1000000, 0);
        check([g_adapter_value.stringValue isEqualToString:@"300.0W/1000W"],
              [edition stringByAppendingString:@"/adapter long compact"]);
        check([g_health_value.toolTip isEqualToString:@"Full / Design: 999,999 / 1,000,000 mAh"],
              [edition stringByAppendingString:@"/health long capacity tooltip"]);
        check([g_power_label.stringValue containsString:@"HW ≈0%"],
              [edition stringByAppendingString:@"/hardware zero percent readout"]);

        // Rated-only when no live wattage is available.
        clot_pro_ui_update_telemetry(80, 0, 1, 0, 2850, INT32_MIN, INT32_MIN, 97, 132);
        clot_pro_ui_update_telemetry_details(67, -1, -1, -1);
        check([g_adapter_value.stringValue isEqualToString:@"67W rated"],
              [edition stringByAppendingString:@"/adapter rated only"]);
        check([g_adapter_value.toolTip isEqualToString:@"Rated adapter power: 67 W"],
              [edition stringByAppendingString:@"/adapter rated only tooltip"]);
        check(g_health_value.toolTip == nil,
              [edition stringByAppendingString:@"/health tooltip cleared when capacity invalid"]);
        check(![g_power_label.stringValue containsString:@"HW ≈"],
              [edition stringByAppendingString:@"/hardware readout hidden when unavailable"]);

        // On battery hides the rating and readout.
        clot_pro_ui_update_telemetry(50, 0, 0, 0, 2500, -6800, 5000, 97, 132);
        clot_pro_ui_update_telemetry_details(67, 4210, 4340, 79);
        check([g_adapter_value.stringValue isEqualToString:@"On Battery"],
              [edition stringByAppendingString:@"/adapter on battery ignores rated"]);
        check([g_adapter_value.toolTip isEqualToString:@"Running on battery"],
              [edition stringByAppendingString:@"/adapter on battery tooltip"]);

        // Invalid details are rejected fail-closed.
        clot_pro_ui_update_telemetry_details(0, 0, 1000001, 101);
        check(g_tel.adapter_rated_w == -1 && g_tel.full_mah == -1 &&
              g_tel.design_mah == -1 && g_tel.hardware_soc == -1,
              [edition stringByAppendingString:@"/invalid details rejected"]);
        clot_pro_ui_update_telemetry_details(1001, 1000001, 0, -1);
        check(g_tel.adapter_rated_w == -1 && g_tel.full_mah == -1 &&
              g_tel.design_mah == -1 && g_tel.hardware_soc == -1,
              [edition stringByAppendingString:@"/out-of-range details rejected"]);

        // History persistence feedback shares the History tab inline label.
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_HISTORY_SAVE, 0,
                                         "History changed on disk — auto-save paused. Clear History to resume.");
        check([g_export_feedback_label.stringValue containsString:@"auto-save paused"],
              [edition stringByAppendingString:@"/history save conflict feedback"]);
        check([g_export_feedback_label.textColor isEqual:clot_alert_text_color()],
              [edition stringByAppendingString:@"/history save conflict error color"]);
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_HISTORY_SAVE, 1, "Local history only");
        check([g_export_feedback_label.stringValue isEqualToString:@"Local history only"],
              [edition stringByAppendingString:@"/history save reset feedback"]);
        check([g_export_feedback_label.textColor isEqual:clot_text_secondary_color()],
              [edition stringByAppendingString:@"/history save reset color"]);

        // Restore a representative state and check layout/text fit in both appearances.
        if (pro) push_pro_state(); else push_basic_state();
        clot_pro_ui_update_history_summary(120, 45, 95, 72, 3850, 5200, 35, 30000, 24,
                                           CLOT_UI_ETA_TO_LIMIT);
        clot_pro_ui_update_telemetry_details(67, 4210, 4340, 79);
        NSAppearance *saved = NSApp.appearance;
        for (int darkMode = 0; darkMode <= 1; darkMode++) {
            NSApp.appearance = darkMode ? dark : light;
            NSString *mode = darkMode ? @"dark" : @"light";
            check_text_fits(g_popover_root,
                            [NSString stringWithFormat:@"%@/%@/details-popover", edition, mode]);
            check_all_layout([NSString stringWithFormat:@"%@/%@/details", edition, mode]);
        }
        NSApp.appearance = saved;
        check(clot_pro_ui_test_render_custom_views() == 1,
              [edition stringByAppendingString:@"/details custom views render"]);
        clot_pro_ui_teardown();
    }
}

static void test_everyday_alerts_appearance_and_shortcuts(void) {
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"alerts/appearance build views");
        NSString *edition = pro ? @"pro" : @"basic";

        // Basic hides the three Pro-only engine notification checkboxes;
        // Pro shows all seven in a two-column grid.
        for (int i = 0; i < 7; i++) {
            NSButton *box = g_notify_checkboxes[i];
            check(box != nil, [edition stringByAppendingFormat:@"/notify checkbox %d exists", i]);
            check(box.tag == (1 << i),
                  [edition stringByAppendingFormat:@"/notify checkbox %d tag", i]);
            BOOL shouldHide = !pro && i < 3;
            check(box.hidden == shouldHide,
                  [edition stringByAppendingFormat:@"/notify checkbox %d visibility", i]);
        }
        check([g_notify_checkboxes[4].title isEqualToString:@"Low Battery"] &&
              [g_notify_checkboxes[5].title isEqualToString:@"Limit Reached"] &&
              [g_notify_checkboxes[6].title isEqualToString:@"High Temperature"] &&
              [g_notify_checkboxes[3].title isEqualToString:@"Safety & Recovery"],
              [edition stringByAppendingString:@"/basic alert checkbox titles"]);

        // Compact threshold popups stay reachable in both editions.
        check(g_low_battery_popup != nil && g_low_battery_popup.itemArray.count == 7,
              [edition stringByAppendingString:@"/low battery popup choices"]);
        check(g_high_temp_popup != nil && g_high_temp_popup.itemArray.count == 16,
              [edition stringByAppendingString:@"/high temp popup choices"]);
        check(g_low_battery_popup.itemArray.firstObject.tag == 10 &&
              g_low_battery_popup.itemArray.lastObject.tag == 40,
              [edition stringByAppendingString:@"/low battery popup bounds"]);
        check(g_high_temp_popup.itemArray.firstObject.tag == 30 &&
              g_high_temp_popup.itemArray.lastObject.tag == 45,
              [edition stringByAppendingString:@"/high temp popup bounds"]);
        clot_pro_ui_update_alert_thresholds(25, 40);
        check(selected_tag(g_low_battery_popup) == 25 && selected_tag(g_high_temp_popup) == 40,
              [edition stringByAppendingString:@"/threshold popups reflect state"]);
        clot_pro_ui_update_alert_thresholds(0, 99);
        check(selected_tag(g_low_battery_popup) == 10 && selected_tag(g_high_temp_popup) == 45,
              [edition stringByAppendingString:@"/threshold popups clamp"]);
        clot_pro_ui_update_alert_thresholds(13, 37);
        check(selected_tag(g_low_battery_popup) == 15 && selected_tag(g_high_temp_popup) == 37,
              [edition stringByAppendingString:@"/threshold popups snap"]);

        // Layout/clipping/overlap checks for both Light and Dark.
        for (int mode = 1; mode <= 2; mode++) {
            clot_pro_ui_update_appearance(mode);
            NSString *appearanceName = mode == 1 ? @"light" : @"dark";
            NSAppearance *expected = mode == 1 ? light : dark;
            check(NSApp.appearance != nil &&
                  [NSApp.appearance.name isEqualToString:expected.name],
                  [edition stringByAppendingFormat:@"/%@ app appearance applied", appearanceName]);
            check(selected_tag(g_appearance_popup) == mode,
                  [edition stringByAppendingFormat:@"/%@ appearance popup selection", appearanceName]);
            g_selected_tab = 0;
            apply_tab_visibility();
            check_all_layout([NSString stringWithFormat:@"%@/%@/alerts", edition, appearanceName]);
            check_visible_overlaps(g_tab_views[0],
                [NSString stringWithFormat:@"%@/%@/general", edition, appearanceName]);
            check_text_fits(g_tab_views[0],
                [NSString stringWithFormat:@"%@/%@/general", edition, appearanceName]);
        }

        // Appearance popup updates NSApp.appearance and triggers redraw.
        clot_pro_ui_update_appearance(CLOT_UI_APPEARANCE_LIGHT);
        int32_t redrawsBefore = g_appearance_redraw_views;
        clot_pro_ui_update_appearance(CLOT_UI_APPEARANCE_DARK);
        check(NSApp.appearance != nil && [NSApp.appearance.name isEqualToString:NSAppearanceNameDarkAqua],
              [edition stringByAppendingString:@"/dark appearance name"]);
        check(g_appearance_redraw_views > redrawsBefore,
              [edition stringByAppendingString:@"/appearance triggers view redraws"]);
        select_popup_tag(g_appearance_popup, 1);
        reset_action();
        [g_controller handleAppearance:g_appearance_popup];
        expect_action(CLOT_UI_ACTION_SET_APPEARANCE, 1, 0, 0, @"appearance action light");
        check(NSApp.appearance != nil && [NSApp.appearance.name isEqualToString:NSAppearanceNameAqua],
              [edition stringByAppendingString:@"/light appearance from popup"]);
        select_popup_tag(g_appearance_popup, 0);
        reset_action();
        [g_controller handleAppearance:g_appearance_popup];
        expect_action(CLOT_UI_ACTION_SET_APPEARANCE, 0, 0, 0, @"appearance action system");
        check(NSApp.appearance == nil, [edition stringByAppendingString:@"/system appearance nil"]);
        clot_pro_ui_update_appearance(99);
        check(NSApp.appearance == nil && selected_tag(g_appearance_popup) == 0,
              [edition stringByAppendingString:@"/invalid appearance falls back to system"]);

        // Keyboard shortcuts on popover header and footer buttons.
        NSView *headerSettings = find_view_by_identifier(g_popover_root, @"clot.pro.header.settings");
        NSView *headerRefresh = find_view_by_identifier(g_popover_root, @"clot.pro.header.refresh");
        check([headerSettings isKindOfClass:[NSButton class]] &&
              [headerRefresh isKindOfClass:[NSButton class]],
              [edition stringByAppendingString:@"/header shortcut buttons exist"]);
        if ([headerSettings isKindOfClass:[NSButton class]] &&
            [headerRefresh isKindOfClass:[NSButton class]]) {
            NSButton *hs = (NSButton *)headerSettings;
            NSButton *hr = (NSButton *)headerRefresh;
            check([hs.keyEquivalent isEqualToString:@","] &&
                  (hs.keyEquivalentModifierMask & NSEventModifierFlagCommand) != 0,
                  [edition stringByAppendingString:@"/header settings cmd-comma"]);
            check([hr.keyEquivalent isEqualToString:@"r"] &&
                  (hr.keyEquivalentModifierMask & NSEventModifierFlagCommand) != 0,
                  [edition stringByAppendingString:@"/header refresh cmd-r"]);
        }
        check([g_footer_settings_button.keyEquivalent isEqualToString:@","] &&
              (g_footer_settings_button.keyEquivalentModifierMask & NSEventModifierFlagCommand) != 0,
              [edition stringByAppendingString:@"/footer settings cmd-comma"]);
        check([g_refresh_button.keyEquivalent isEqualToString:@"r"] &&
              (g_refresh_button.keyEquivalentModifierMask & NSEventModifierFlagCommand) != 0,
              [edition stringByAppendingString:@"/footer refresh cmd-r"]);
        check([g_quit_button.keyEquivalent isEqualToString:@"q"] &&
              (g_quit_button.keyEquivalentModifierMask & NSEventModifierFlagCommand) != 0,
              [edition stringByAppendingString:@"/footer quit cmd-q"]);

        // Popover delegate visibility delivery and Escape handling.
        check(g_popover.delegate == (id)g_controller,
              [edition stringByAppendingString:@"/popover delegate wired"]);
        reset_action();
        [g_controller popoverWillShow:nil];
        expect_action(CLOT_UI_ACTION_POPOVER_VISIBILITY, 1, 0, 0, @"popover open callback");
        reset_action();
        [g_controller popoverDidClose:nil];
        expect_action(CLOT_UI_ACTION_POPOVER_VISIBILITY, 0, 0, 0, @"popover close callback");
        check([g_controller respondsToSelector:@selector(cancelOperation:)],
              [edition stringByAppendingString:@"/escape cancelOperation available"]);
        NSEvent *esc = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                        location:NSZeroPoint
                                   modifierFlags:0
                                      timestamp:0
                                   windowNumber:0
                                        context:nil
                                      characters:@"\e"
                     charactersIgnoringModifiers:@"\e"
                                       isARepeat:NO
                                         keyCode:53];
        check([g_popover_root performKeyEquivalent:esc] == YES,
              [edition stringByAppendingString:@"/escape key equivalent handled"]);

        // Alert threshold popup handlers emit the combined action.
        select_popup_tag(g_low_battery_popup, 30);
        reset_action();
        [g_controller handleLowBatteryThreshold:g_low_battery_popup];
        expect_action(CLOT_UI_ACTION_SET_ALERT_THRESHOLDS, 30, 37, 0, @"low threshold action");
        select_popup_tag(g_high_temp_popup, 42);
        reset_action();
        [g_controller handleHighTempAlert:g_high_temp_popup];
        expect_action(CLOT_UI_ACTION_SET_ALERT_THRESHOLDS, 30, 42, 0, @"high temp action");

        NSApp.appearance = nil;
        clot_pro_ui_teardown();
    }
    NSApp.appearance = nil;
}

static void test_recovery_feedback_banner_for_both_editions(void) {
    NSString *feedback = @"Newer charging event detected — recheck Battery Settings before resuming";
    NSString *defaultSuspended = @"Charging writes paused — review settings";
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1, @"recovery feedback build views");
        NSString *edition = pro ? @"pro" : @"basic";
        for (int darkMode = 0; darkMode <= 1; darkMode++) {
            NSAppearance *appearance = darkMode ? dark : light;
            NSApp.appearance = appearance;
            NSString *modeName = darkMode ? @"dark" : @"light";
            NSString *context = [NSString stringWithFormat:@"%@/%@", edition, modeName];
            clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_TAHOE, 27,
                                      80, 80, 100, 75, 100, 0, 0,
                                      pro ? CLOT_UI_HELPER_REQUIRES_APPROVAL : CLOT_UI_HELPER_NOT_INSTALLED,
                                      0, 0, 0, 0);
            check(!g_control_banner.hidden &&
                  [g_control_banner.stringValue isEqualToString:defaultSuspended],
                  [context stringByAppendingString:@"/default suspended banner"]);

            clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 0, feedback.UTF8String);
            check(!g_control_banner.hidden &&
                  [g_control_banner.stringValue isEqualToString:feedback],
                  [context stringByAppendingString:@"/recovery feedback shown"]);
            check([g_control_banner.textColor isEqual:clot_amber_color()],
                  [context stringByAppendingString:@"/recovery feedback amber"]);
            NSSize want = [g_control_banner.cell
                cellSizeForBounds:NSMakeRect(0, 0, g_control_banner.bounds.size.width, 10000)];
            check(g_control_banner.bounds.size.height >= 20.0 &&
                  want.height <= g_control_banner.bounds.size.height + 1.0,
                  [NSString stringWithFormat:@"%@/recovery feedback wraps without clipping: %.1f in %.1f",
                   context, want.height, g_control_banner.bounds.size.height]);
            check(NSMaxY(g_control_banner.frame) <=
                  NSMinY(g_control_action_button.frame) + 0.5,
                  [context stringByAppendingString:@"/recovery feedback above Resume Control"]);
            check(!g_control_action_button.hidden &&
                  [g_control_action_button.title isEqualToString:@"Resume Control"],
                  [context stringByAppendingString:@"/resume control remains visible"]);
            check_text_fits(g_popover_root,
                            [context stringByAppendingString:@"/recovery feedback popover"]);
            check_all_layout([context stringByAppendingString:@"/recovery feedback layout"]);
            check_visible_overlaps(g_popover_root,
                                   [context stringByAppendingString:@"/recovery feedback overlap"]);

            // ok == 1 clears the conflict feedback back to the normal banner.
            clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 1, "");
            check(!g_control_banner.hidden &&
                  [g_control_banner.stringValue isEqualToString:defaultSuspended],
                  [context stringByAppendingString:@"/ok clears recovery feedback"]);

            // Leaving suspended mode clears feedback and a later suspended
            // transition shows the default banner, never stale feedback.
            clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 0, feedback.UTF8String);
            check([g_control_banner.stringValue isEqualToString:feedback],
                  [context stringByAppendingString:@"/feedback shown before mode change"]);
            clot_pro_ui_update_engine(CLOT_UI_MODE_OBSERVING, CLOT_UI_BACKEND_TAHOE, 27,
                                      80, 80, 100, 75, 100, 0, 0,
                                      pro ? CLOT_UI_HELPER_REQUIRES_APPROVAL : CLOT_UI_HELPER_NOT_INSTALLED,
                                      0, 0, 0, 0);
            check(!g_control_banner.hidden &&
                  [g_control_banner.stringValue isEqualToString:@"Observing macOS Limit"],
                  [context stringByAppendingString:@"/observing clears recovery feedback"]);
            clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_TAHOE, 27,
                                      80, 80, 100, 75, 100, 0, 0,
                                      pro ? CLOT_UI_HELPER_REQUIRES_APPROVAL : CLOT_UI_HELPER_NOT_INSTALLED,
                                      0, 0, 0, 0);
            check(!g_control_banner.hidden &&
                  [g_control_banner.stringValue isEqualToString:defaultSuspended],
                  [context stringByAppendingString:@"/re-suspended banner not stale"]);
            check_all_layout([context stringByAppendingString:@"/recovery feedback reset layout"]);
        }
        NSApp.appearance = nil;
        clot_pro_ui_teardown();
    }
}

static void test_notify_mask_basic_hidden_checkboxes(void) {
    clot_pro_ui_init(0);
    clot_pro_ui_set_action_handler(test_action_handler);
    push_basic_state();
    check(clot_pro_ui_test_build_views() == 1, @"notify mask build views");
    clot_pro_ui_update_preferences_v2(0, 0, 0, 1, 127, 2);
    check(g_prefs.notify_mask == 120, @"basic preferences mask clamps hidden bits");
    for (int i = 0; i < 7; i++) {
        g_notify_checkboxes[i].state = (i == 6)
            ? NSControlStateValueOff : NSControlStateValueOn;
    }
    reset_action();
    [g_controller handleNotifyCheckbox:nil];
    expect_action(CLOT_UI_ACTION_SET_NOTIFICATIONS, 1, 56, 0,
                  @"basic notify checkbox skips hidden bits");
    check(g_prefs.notify_mask == 56, @"basic notify mask excludes hidden and disabled high temp");
    clot_pro_ui_teardown();
}

static void test_unknown_power_state_presentation(void) {
    for (int pro = 0; pro <= 1; pro++) {
        clot_pro_ui_init(pro);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_set_schedule_handler(test_schedule_handler);
        if (pro) push_pro_state(); else push_basic_state();
        check(clot_pro_ui_test_build_views() == 1,
              @"unknown power presentation build views");
        NSString *edition = pro ? @"pro" : @"basic";

        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_UNKNOWN,
                                     CLOT_UI_POWER_UNKNOWN, 0, 2850,
                                     0, 0, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"Power Unknown"],
              [edition stringByAppendingString:@"/unknown power label"]);
        check(![g_power_label.stringValue isEqualToString:@"On Battery"],
              [edition stringByAppendingString:@"/unknown power never shown as battery"]);
        check([g_power_label.textColor isEqual:[NSColor secondaryLabelColor]],
              [edition stringByAppendingString:@"/unknown power secondary color"]);
        check([g_adapter_value.stringValue isEqualToString:@"—"],
              [edition stringByAppendingString:@"/unknown power adapter readout"]);
        check(![g_adapter_value.stringValue isEqualToString:@"Battery"] &&
              ![g_adapter_value.stringValue isEqualToString:@"On Battery"],
              [edition stringByAppendingString:@"/unknown power adapter never shown as battery"]);
        check(g_tel.external_power == CLOT_UI_POWER_UNKNOWN,
              [edition stringByAppendingString:@"/unknown power normalized"]);

        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_DISCHARGING,
                                     CLOT_UI_POWER_BATTERY, 0, 2850,
                                     -5000, 5000, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"On Battery"],
              [edition stringByAppendingString:@"/battery power label"]);
        check([g_adapter_value.stringValue isEqualToString:@"On Battery"],
              [edition stringByAppendingString:@"/battery power adapter readout"]);

        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_CHARGING,
                                     CLOT_UI_POWER_AC, 0, 2850,
                                     12000, 4000, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"Charging"],
              [edition stringByAppendingString:@"/AC charging power label"]);
        check(g_tel.external_power == CLOT_UI_POWER_AC,
              [edition stringByAppendingString:@"/AC power normalized"]);
        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_NOT_CHARGING,
                                     CLOT_UI_POWER_AC, 0, 2850,
                                     0, 4000, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"On AC"],
              [edition stringByAppendingString:@"/AC power label"]);
        clot_pro_ui_teardown();
    }
}

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        register_test_fonts();
        [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
        test_sparkline_axis_bounds();
        test_defaults_and_clock();
        test_basic();
        test_helper_legacy_ui();
        test_pro();
        test_preferences_and_history();
        test_custom_views_render();
        test_service_feedback_and_async_export();
        test_history_persistence_feedback_precedence();
        test_visual_layout_regressions();
        test_hero_geometry_and_contrast();
        test_holding_evidence_and_eta();
        test_history_feedback_layout_for_both_editions();
        test_typography_palette_and_layout();
        test_telemetry_details_rendering();
        test_everyday_alerts_appearance_and_shortcuts();
        test_recovery_feedback_banner_for_both_editions();
        test_notify_mask_basic_hidden_checkboxes();
        test_unknown_power_state_presentation();
        test_pro_services();
    }
    if (g_failures != 0) {
        fprintf(stderr, "FAILED: %d of %d checks failed\n", g_failures, g_checks);
        return 1;
    }
    printf("Clot Pro UI offline tests: %d checks passed\n", g_checks);
    return 0;
}
#else
// Compile-time Basic UI assertions. The Pro helper, SMC, MagSafe LED and
// calibration controls are not part of this translation unit.
static int g_failures = 0;
static int g_checks = 0;
static int32_t g_last_action = -1;
static int32_t g_last_a = -1;
static int32_t g_last_b = -1;
static int32_t g_last_c = -1;
static int g_action_calls = 0;

static void check(BOOL condition, NSString *message) {
    g_checks++;
    if (!condition) {
        g_failures++;
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
    }
}

static void test_action_handler(int32_t action, int32_t a, int32_t b, int32_t c) {
    g_last_action = action;
    g_last_a = a;
    g_last_b = b;
    g_last_c = c;
    g_action_calls++;
}

static void reset_action(void) {
    g_last_action = -1;
    g_last_a = -1;
    g_last_b = -1;
    g_last_c = -1;
    g_action_calls = 0;
}

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyProhibited];

        clot_pro_ui_init(1);
        check(!g_is_pro, @"Basic build ignores is_pro and stays Basic");
        clot_pro_ui_init(0);
        clot_pro_ui_set_action_handler(test_action_handler);
        clot_pro_ui_update_telemetry(80, 1, 1, 0, 2850, 14200, 5000, 97, 132);
        clot_pro_ui_update_engine(CLOT_UI_MODE_CHARGING, CLOT_UI_BACKEND_POWERUI, 15,
                                  80, 80, 100, 75, 100, 0, 0,
                                  CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
        clot_pro_ui_update_settings(80, 0, 0, 5, 0, 20, 1, 35, 288, 15, 60, 0, 0, 0);
        clot_pro_ui_update_caps(1, 0, 0, 0, 0, 0);
        check(clot_pro_ui_test_build_views() == 1, @"Basic build views succeeds");
        check([g_title_label.stringValue isEqualToString:@"Clot Basic"], @"Basic title");
        check([g_basic_edition_summary.stringValue isEqualToString:
               @"Clot Basic — Unprivileged PowerUI, no service"],
              @"Basic edition summary");
        check(!g_hardware_basic_view.hidden, @"Basic hardware summary visible");
        check(!g_cal_basic_note.hidden, @"Basic calibration note visible");

        // Basic notifications never expose hidden engine categories.
        clot_pro_ui_update_preferences_v2(0, 0, 0, 1, 127, 2);
        check(g_prefs.notify_mask == 120, @"Basic preferences mask clamps hidden bits");
        for (int i = 0; i < 7; i++) {
            g_notify_checkboxes[i].state = (i == 6)
                ? NSControlStateValueOff : NSControlStateValueOn;
        }
        reset_action();
        [g_controller handleNotifyCheckbox:nil];
        check(g_action_calls == 1 && g_last_action == CLOT_UI_ACTION_SET_NOTIFICATIONS &&
              g_last_a == 1 && g_last_b == 56 && g_last_c == 0,
              @"Basic notify checkbox skips hidden bits");
        check(g_prefs.notify_mask == 56, @"Basic notify mask excludes hidden and disabled high temp");

        // Basic suspended-mode recovery conflict feedback uses the dynamic
        // wrapping control banner and clears on success or mode change.
        NSString *recoveryFeedback =
            @"Newer charging event detected — recheck Battery Settings before resuming";
        NSString *defaultSuspended = @"Charging writes paused — review settings";
        clot_pro_ui_update_engine(CLOT_UI_MODE_SUSPENDED, CLOT_UI_BACKEND_POWERUI, 15,
                                  80, 80, 100, 75, 100, 0, 0,
                                  CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
        check(!g_control_banner.hidden &&
              [g_control_banner.stringValue isEqualToString:defaultSuspended],
              @"Basic suspended default control banner");
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 0,
                                         recoveryFeedback.UTF8String);
        check(!g_control_banner.hidden &&
              [g_control_banner.stringValue isEqualToString:recoveryFeedback],
              @"Basic suspended recovery feedback shown");
        NSSize wantedBanner = [g_control_banner.cell
            cellSizeForBounds:NSMakeRect(0, 0, g_control_banner.bounds.size.width, 10000)];
        check(g_control_banner.bounds.size.height >= 20.0 &&
              wantedBanner.height <= g_control_banner.bounds.size.height + 1.0,
              @"Basic recovery feedback dynamic banner height wraps without clipping");
        check(NSMaxY(g_control_banner.frame) <=
              NSMinY(g_control_action_button.frame) + 0.5,
              @"Basic recovery feedback banner does not overlap Resume Control");
        check(!g_control_action_button.hidden &&
              [g_control_action_button.title isEqualToString:@"Resume Control"],
              @"Basic Resume Control remains visible with recovery feedback");
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 1, "");
        check(!g_control_banner.hidden &&
              [g_control_banner.stringValue isEqualToString:defaultSuspended],
              @"Basic ok clears recovery feedback back to default suspended banner");
        clot_pro_ui_set_service_feedback(CLOT_UI_FEEDBACK_RECOVERY, 0,
                                         recoveryFeedback.UTF8String);
        check([g_control_banner.stringValue isEqualToString:recoveryFeedback],
              @"Basic recovery feedback shown before observing transition");
        clot_pro_ui_update_engine(CLOT_UI_MODE_OBSERVING, CLOT_UI_BACKEND_POWERUI, 15,
                                  80, 80, 100, 75, 100, 0, 0,
                                  CLOT_UI_HELPER_NOT_INSTALLED, 0, 0, 0, 0);
        check(!g_control_banner.hidden &&
              [g_control_banner.stringValue isEqualToString:@"Observing macOS Limit"],
              @"Basic observing transition clears recovery feedback");

        // Unknown external power stays distinct from battery and AC both in the
        // power-state label and the adapter flow readout.
        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_UNKNOWN,
                                     CLOT_UI_POWER_UNKNOWN, 0, 2850,
                                     0, 0, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"Power Unknown"],
              @"Basic unknown power label");
        check(![g_power_label.stringValue isEqualToString:@"On Battery"],
              @"Basic unknown power never shown as battery");
        check([g_adapter_value.stringValue isEqualToString:@"—"],
              @"Basic unknown power adapter readout");
        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_DISCHARGING,
                                     CLOT_UI_POWER_BATTERY, 0, 2850,
                                     -5000, 5000, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"On Battery"],
              @"Basic battery power label");
        check([g_adapter_value.stringValue isEqualToString:@"On Battery"],
              @"Basic battery adapter readout");
        clot_pro_ui_update_telemetry(75, CLOT_UI_CHARGE_CHARGING,
                                     CLOT_UI_POWER_AC, 0, 2850,
                                     12000, 4000, 97, 132);
        check([g_power_label.stringValue isEqualToString:@"Charging"],
              @"Basic AC charging power label");
        clot_pro_ui_teardown();

        if (g_failures != 0) {
            fprintf(stderr, "FAILED: %d of %d checks failed\n", g_failures, g_checks);
            return 1;
        }
        printf("Clot Basic UI offline tests: %d checks passed\n", g_checks);
    }
    return 0;
}
#endif
