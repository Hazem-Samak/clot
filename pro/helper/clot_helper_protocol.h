// Clot Pro privileged helper protocol constants.
//
// Shared between the helper (pro/helper) and the app-side bridge
// (pro/bridge). Values match the verified AlDente Pro state manager
// observations and the Clot Pro engine intent model.
//
// This header is C and Objective-C compatible. String constants are C
// string literals; Objective-C callers form literals with `@CLOT_XPC_...`.
#ifndef CLOT_HELPER_PROTOCOL_H
#define CLOT_HELPER_PROTOCOL_H

#include <stdint.h>

// Service identity.
#define CLOT_PRO_HELPER_SERVICE_NAME "local.clot.pro.helper"
#define CLOT_PRO_HELPER_APP_BUNDLE_ID "local.clot.menubar.pro"
#define CLOT_PRO_HELPER_RESET_NOTIFICATION "local.clot.pro.helper.reset"
#define CLOT_PRO_MCL_DOMAIN "com.apple.smartcharging.topoffprotection"
#define CLOT_PRO_MCL_NOTIFICATION "com.apple.smartcharging.defaultschanged"
#define CLOT_PRO_HELPER_VERSION 1

// Abstract charging intent (matches the RE report raw intent byte model).
enum {
    CLOT_INTENT_CHARGE = 1,
    CLOT_INTENT_HOLD = 2,
    CLOT_INTENT_DISCHARGE = 3,
    CLOT_INTENT_OFF = 4,
};

// Backend identifiers (resolver selection order: PowerUI, GoldenGate,
// Tahoe, Preferences).
enum {
    CLOT_BACKEND_POWERUI = 1,
    CLOT_BACKEND_GOLDENGATE_SMC = 2,
    CLOT_BACKEND_TAHOE_SMC = 3,
    CLOT_BACKEND_PREFERENCES = 4,
};

// MagSafe LED modes.
enum {
    CLOT_LED_AUTO = 0,
    CLOT_LED_GREEN = 1,
    CLOT_LED_AMBER = 2,
    CLOT_LED_OFF = 3,
};

// Helper status / error codes. Zero is success; every failure is negative.
enum {
    CLOT_HELPER_OK = 0,
    CLOT_HELPER_ERR_INVALID_REQUEST = -1,
    CLOT_HELPER_ERR_UNKNOWN_OP = -2,
    CLOT_HELPER_ERR_UNSUPPORTED = -3,
    CLOT_HELPER_ERR_INVALID_ARGUMENT = -4,
    CLOT_HELPER_ERR_TRANSPORT = -5,
    CLOT_HELPER_ERR_PEER_INVALID = -6,
    CLOT_HELPER_ERR_SMC = -7,
    CLOT_HELPER_ERR_PREFERENCES = -8,
    CLOT_HELPER_ERR_SLEEP = -9,
};

// Distinct mutation/recovery error codes (do not collide with existing -1..-19)
#define CLOT_HELPER_ERR_PARTIAL_MUTATION (-20)
#define CLOT_HELPER_ERR_UNCERTAIN        (-21)
#define CLOT_HELPER_ERR_RESTORE_FAILED   (-22)
#define CLOT_HELPER_ERR_BUSY             (-23)

#define CLOT_HELPER_PEER_INVALID_MESSAGE "HELPER CONNECTION IS INVALID"

// XPC dictionary keys.
#define CLOT_XPC_KEY_OP "op"
#define CLOT_XPC_KEY_VERSION "version"
#define CLOT_XPC_KEY_INTENT "intent"
#define CLOT_XPC_KEY_TARGET "target"
#define CLOT_XPC_KEY_CURRENT_SOC "current_soc"
#define CLOT_XPC_KEY_SAILING_LOWER "sailing_lower"
#define CLOT_XPC_KEY_MACOS_MAJOR "macos_major"
#define CLOT_XPC_KEY_LED_MODE "led_mode"
#define CLOT_XPC_KEY_ALLOW_SLEEP "allow_sleep"
#define CLOT_XPC_KEY_PREVENT_IDLE "prevent_idle"
#define CLOT_XPC_KEY_MUTATED "mutated"
#define CLOT_XPC_KEY_PREVENT_SYSTEM "prevent_system"
#define CLOT_XPC_KEY_RESTORE_FAILED "restore_failed"
#define CLOT_XPC_KEY_ERROR "error"
#define CLOT_XPC_KEY_MESSAGE "message"
#define CLOT_XPC_KEY_GOLDENGATE "goldengate"
#define CLOT_XPC_KEY_TAHOE "tahoe"
#define CLOT_XPC_KEY_PREFERENCES "preferences"
#define CLOT_XPC_KEY_MAGSAFE_LED "magsafe_led"
#define CLOT_XPC_KEY_ENABLED "enabled"
#define CLOT_XPC_KEY_LIMIT "limit"
#define CLOT_XPC_KEY_FEATURE_STATE "feature_state"

// XPC operation names.
#define CLOT_XPC_OP_HANDSHAKE "handshake"
#define CLOT_XPC_OP_APPLY_GOLDENGATE "apply_goldengate"
#define CLOT_XPC_OP_APPLY_TAHOE "apply_tahoe"
#define CLOT_XPC_OP_APPLY_PREFERENCES "apply_preferences"
#define CLOT_XPC_OP_READ_PREFERENCES "read_preferences"
#define CLOT_XPC_OP_SET_MAGSAFE_LED "set_magsafe_led"
#define CLOT_XPC_OP_SET_SLEEP_POLICY "set_sleep_policy"
#define CLOT_XPC_OP_RELEASE_DISCHARGE "release_discharge"
#define CLOT_XPC_OP_RESET "reset"

#endif // CLOT_HELPER_PROTOCOL_H
