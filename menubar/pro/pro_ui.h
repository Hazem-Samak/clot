#ifndef CLOT_PRO_UI_H
#define CLOT_PRO_UI_H

#include <stdint.h>

#ifndef CLOT_PRO
#define CLOT_PRO 1
#endif

// Action codes delivered to Blood via clot_pro_ui_action_fn(action, a, b, c)
enum {
    CLOT_UI_ACTION_SET_LIMIT = 1,          // a = limit (20..100)
    CLOT_UI_ACTION_TOGGLE_TOPUP = 2,       // no args
    CLOT_UI_ACTION_TOGGLE_DISCHARGE = 3,   // a = target (15..95)
    CLOT_UI_ACTION_TOGGLE_PAUSE = 4,       // no args
    CLOT_UI_ACTION_TOGGLE_CALIBRATION = 5, // no args
    CLOT_UI_ACTION_SET_ALLOW_BELOW_80 = 6, // a = 0/1
    CLOT_UI_ACTION_SET_SAILING = 7,        // a = enabled (0/1), b = delta (5..80)
    CLOT_UI_ACTION_SET_AUTO_DISCHARGE = 8, // a = enabled (0/1), b = floor (15..80)
    CLOT_UI_ACTION_SET_HEAT_PROTECT = 9,   // a = enabled (0/1), b = max_c (30..45), c = hysteresis_s (60..900)
    CLOT_UI_ACTION_SET_CALIBRATION_CFG = 10, // a = reserve (15..25), b = hold_min (15..120)
    CLOT_UI_ACTION_SET_STOP_ON_SLEEP = 11, // a = 0/1
    CLOT_UI_ACTION_SET_KEEP_AWAKE = 12,    // a = 0/1
    CLOT_UI_ACTION_SET_MAGSAFE_LED = 13,   // a = 0(auto), 1(green), 2(amber), 3(off)
    CLOT_UI_ACTION_HELPER = 14,            // install/uninstall/open-login-items
    CLOT_UI_ACTION_REFRESH = 16,           // manual refresh
    CLOT_UI_ACTION_QUIT = 17,              // quit app
    CLOT_UI_ACTION_OPEN_LOGIN_ITEMS = 18,  // open System Settings Login Items
    CLOT_UI_ACTION_AUTHORIZE_CONTROL = 19, // user authorizes charging control from observation-only mode
    CLOT_UI_ACTION_ACKNOWLEDGE_RECOVERY = 20, // user acknowledges mismatch storm / uncertain write recovery
    CLOT_UI_ACTION_STOP_DISCHARGE = 21,    // explicit stop discharge (never starts manual discharge)
    CLOT_UI_ACTION_RECONNECT_HELPER = 22,  // reconnect helper XPC transport without re-registering
    CLOT_UI_ACTION_SET_LAUNCH_AT_LOGIN = 23, // a = enabled (0/1)
    CLOT_UI_ACTION_SET_MENUBAR_STYLE = 24,   // a = style (0..4)
    CLOT_UI_ACTION_SET_NOTIFICATIONS = 25,   // a = enabled (0/1), b = mask (0..15)
    CLOT_UI_ACTION_EXPORT_HISTORY_CSV = 26,  // no args
    CLOT_UI_ACTION_CLEAR_HISTORY = 27,       // no args
    CLOT_UI_ACTION_SET_ALERT_THRESHOLDS = 28, // a = low_battery_threshold (10..40, step 5), b = high_temp_alert_c (30..45)
    CLOT_UI_ACTION_POPOVER_VISIBILITY = 29,   // a = 1 opened, 0 closed
    CLOT_UI_ACTION_SET_APPEARANCE = 30,       // a = 0(system), 1(light), 2(dark)
};

// Mode codes (matching ChargeModeState)
enum {
    CLOT_UI_MODE_IDLE = 0,
    CLOT_UI_MODE_CHARGING = 1,
    CLOT_UI_MODE_PAUSED = 2,
    CLOT_UI_MODE_SAILING = 3,
    CLOT_UI_MODE_DISCHARGING = 4,
    CLOT_UI_MODE_TOPUP = 5,
    CLOT_UI_MODE_HEAT_PROTECT = 6,
    CLOT_UI_MODE_CALIBRATION = 7,
    CLOT_UI_MODE_DEFERRED_APPLE_CAL = 8,
    CLOT_UI_MODE_OBSERVING = 9,
    CLOT_UI_MODE_SUSPENDED = 10,
};

// Backend codes (matching BackendKind + None)
enum {
    CLOT_UI_BACKEND_NONE = 0,
    CLOT_UI_BACKEND_POWERUI = 1,
    CLOT_UI_BACKEND_GOLDENGATE = 2,
    CLOT_UI_BACKEND_TAHOE = 3,
    CLOT_UI_BACKEND_PREFERENCES = 4,
};

// Helper status codes (matching ProHelperStatus / clot_pro_helper_status)
enum {
    CLOT_UI_HELPER_NOT_INSTALLED = 0,
    CLOT_UI_HELPER_ENABLED = 1,
    CLOT_UI_HELPER_REQUIRES_APPROVAL = 2,
    CLOT_UI_HELPER_DISCONNECTED = 3,
    CLOT_UI_HELPER_UNSUPPORTED = 4,
};

// Menu bar display styles.
enum {
    CLOT_UI_MENUBAR_ICON_PERCENT = 0,
    CLOT_UI_MENUBAR_ICON_ONLY = 1,
    CLOT_UI_MENUBAR_PERCENT_ONLY = 2,
    CLOT_UI_MENUBAR_ICON_PERCENT_WATTS = 3,
    CLOT_UI_MENUBAR_ICON_PERCENT_TEMP = 4,
};

// Notification event mask flags.
enum {
    CLOT_UI_NOTIFY_HEAT = 1,
    CLOT_UI_NOTIFY_CALIBRATION = 2,
    CLOT_UI_NOTIFY_DISCHARGE = 4,
    CLOT_UI_NOTIFY_RECOVERY = 8,
    CLOT_UI_NOTIFY_LOW_BATTERY = 16,
    CLOT_UI_NOTIFY_LIMIT_REACHED = 32,
    CLOT_UI_NOTIFY_HIGH_TEMP = 64,
};

// Appearance override codes.
enum {
    CLOT_UI_APPEARANCE_SYSTEM = 0,
    CLOT_UI_APPEARANCE_LIGHT = 1,
    CLOT_UI_APPEARANCE_DARK = 2,
};

// Charge-state values delivered to the presentation layer. Discharging and
// Unknown stay distinct from the affirmative NotCharging/Charged state so
// neither can be mistaken for a hold. Engine policy and history input remain
// unchanged and derive their own boolean from the reading.
enum {
    CLOT_UI_CHARGE_UNKNOWN = -2,
    CLOT_UI_CHARGE_DISCHARGING = -1,
    CLOT_UI_CHARGE_NOT_CHARGING = 0,
    CLOT_UI_CHARGE_CHARGING = 1,
};

// Power-source values delivered to the presentation layer. Unknown stays
// distinct from the affirmative battery state so it is never displayed or
// recorded as if the Mac were on battery power.
enum {
    CLOT_UI_POWER_UNKNOWN = -1,
    CLOT_UI_POWER_BATTERY = 0,
    CLOT_UI_POWER_AC = 1,
};

// ETA display kinds.
enum {
    CLOT_UI_ETA_NONE = 0,
    CLOT_UI_ETA_TO_LIMIT = 1,
    CLOT_UI_ETA_TO_FULL = 2,
    CLOT_UI_ETA_TO_EMPTY = 3,
    CLOT_UI_ETA_TO_TARGET = 4,
};

// Service feedback kinds delivered through clot_pro_ui_set_service_feedback.
enum {
    CLOT_UI_FEEDBACK_LOGIN_ITEM = 1,
    CLOT_UI_FEEDBACK_EXPORT_CSV = 2,
    CLOT_UI_FEEDBACK_HISTORY_SAVE = 3,
    CLOT_UI_FEEDBACK_RECOVERY = 4,
};

// Maximum number of points accepted by clot_pro_ui_update_history_series.
#define CLOT_UI_HISTORY_MAX_POINTS 60

typedef void (*ClotProUIActionFn)(int32_t action, int32_t a, int32_t b, int32_t c);
typedef void (*ClotProUIScheduleFn)(int32_t slot, int32_t enabled, int32_t weekday_mask,
                                    int32_t hour, int32_t minute, int32_t action_kind,
                                    int32_t arg1, int32_t arg2);

void clot_pro_ui_init(int32_t is_pro);
void clot_pro_ui_teardown(void);
void clot_pro_ui_set_action_handler(ClotProUIActionFn fn);
void clot_pro_ui_set_schedule_handler(ClotProUIScheduleFn fn);

void clot_pro_ui_toggle_popover(void *status_button_objc);
void clot_pro_ui_close_popover(void);
void clot_pro_ui_open_settings(int32_t tab_index);

void clot_pro_ui_update_telemetry(int32_t soc, int32_t charging, int32_t external_power,
                                  int32_t stale, int32_t temp_centi_c, int32_t battery_mw,
                                  int32_t system_mw, int32_t health_pct, int32_t cycles);

// Companion telemetry details: rated adapter watts (1..1000 or -1), Full and
// Design capacity mAh (1..1000000 or -1), and approximate hardware percentage
// (0..100 or -1). Invalid values are rejected fail-closed. The hardware
// percentage is read-only display data and is never persisted.
void clot_pro_ui_update_telemetry_details(int32_t adapter_rated_w, int32_t full_mah,
                                          int32_t design_mah, int32_t hardware_soc);

void clot_pro_ui_update_engine(int32_t mode, int32_t backend, int32_t macos_major,
                               int32_t effective_limit, int32_t slider_min, int32_t slider_max,
                               int32_t sailing_lower, int32_t target_pct, int32_t limit_clamped,
                               int32_t mismatch_storm, int32_t helper_status, int32_t cal_step,
                               int32_t topup_active, int32_t discharging_active,
                               int32_t paused_active);

void clot_pro_ui_update_settings(int32_t charge_limit, int32_t allow_below_80,
                                 int32_t sailing_enabled, int32_t sailing_delta,
                                 int32_t auto_discharge, int32_t discharge_floor,
                                 int32_t heat_enabled, int32_t heat_max_c,
                                 int32_t heat_hysteresis_s, int32_t cal_reserve,
                                 int32_t cal_hold_min, int32_t stop_on_sleep,
                                 int32_t keep_awake, int32_t led_mode);

void clot_pro_ui_update_schedule(int32_t slot, int32_t enabled, int32_t weekday_mask,
                                 int32_t hour, int32_t minute, int32_t action_kind,
                                 int32_t arg1, int32_t arg2);

// Delivers the Blood validation result for a schedule save. Accepted saves
// clear the draft dirty flag and refresh the committed list; rejected saves
// keep the draft and show the inline error message.
void clot_pro_ui_schedule_save_result(int32_t slot, int32_t accepted, const char *error_msg);

void clot_pro_ui_update_caps(int32_t powerui, int32_t goldengate, int32_t tahoe,
                             int32_t preferences, int32_t magsafe_led,
                             int32_t helper_connected);

void clot_pro_ui_update_preferences_v2(int32_t launch_at_login, int32_t login_status,
                                       int32_t menubar_style, int32_t notifications_enabled,
                                       int32_t notify_mask, int32_t notify_auth_status);
void clot_pro_ui_update_appearance(int32_t appearance_mode);
void clot_pro_ui_update_alert_thresholds(int32_t low_battery_pct, int32_t high_temp_c);
void clot_pro_ui_update_history_summary(int32_t sample_count, int32_t min_soc,
                                        int32_t max_soc, int32_t avg_soc,
                                        int32_t peak_temp_centi_c, int32_t avg_system_mw,
                                        int32_t pct_time_ge_80, int32_t adapter_mw,
                                        int32_t eta_minutes, int32_t eta_kind);
// Each non-NULL series must contain at least count elements. count must be in
// [0, CLOT_UI_HISTORY_MAX_POINTS]; invalid counts or partially NULL series for
// count > 0 are rejected without changing the existing chart series.
void clot_pro_ui_update_history_series(int32_t count, const int32_t *soc_points,
                                       const int32_t *power_mw_points,
                                       const int32_t *temp_centi_points);

// Displays concise inline feedback near the Launch at Login switch or the
// History tab inline status line. Success uses secondary text and failure uses
// alert text. History persistence warnings take visual precedence over CSV
// export success/cancellation feedback until CLOT_UI_FEEDBACK_HISTORY_SAVE is
// updated with ok == 1. CLOT_UI_FEEDBACK_RECOVERY displays the failure message
// in the suspended-mode control banner (wrapping as needed) and clears it when
// ok != 0, the message is empty, or the UI leaves suspended mode.
void clot_pro_ui_set_service_feedback(int32_t kind, int32_t ok, const char *message);

#if CLOT_PRO
// Marks whether the active helper is a legacy local LaunchDaemon rather than
// a bundle SMAppService registration. Refreshes the Hardware helper card.
void clot_pro_ui_set_helper_legacy(int32_t is_legacy);
#endif

// Lightweight NSUserDefaults integer persistence helpers for Blood runtime.
int32_t clot_pro_defaults_get_int(const char *key, int32_t fallback);
void clot_pro_defaults_set_int(const char *key, int32_t value);

// Wall-clock local calendar helper for Blood schedule evaluator (epoch_min, weekday 0=Mon..6=Sun, minute_of_day 0..1439).
int32_t clot_pro_local_clock(int64_t *out_epoch_min, int32_t *out_weekday, int32_t *out_minute_of_day);

// Optional UI inspection helpers for offline AppKit layout & callback tests.
int32_t clot_pro_ui_test_build_views(void);
int32_t clot_pro_ui_test_trigger_action(int32_t action, int32_t a, int32_t b, int32_t c);
int32_t clot_pro_ui_test_render_custom_views(void);

#endif
