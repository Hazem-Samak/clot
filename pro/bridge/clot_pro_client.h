// Clot Pro app-side helper client and SMAppService management.
//
// Pro edition only: Clot Basic never links this file. All XPC transport
// and SMAppService calls go through the injectable ClotProTransportOps
// vtable so offline tests can connect directly to
// clot_helper_handle_request without touching launchd or the helper.
#ifndef CLOT_PRO_CLIENT_H
#define CLOT_PRO_CLIENT_H

#import <Foundation/Foundation.h>
#include <stdint.h>
#include <xpc/xpc.h>

#include "../helper/clot_helper_protocol.h"

// Protocol constants added by the helper worker. Guarded fallbacks keep the
// bridge buildable independently; values must stay in sync with
// pro/helper/clot_helper_protocol.h.
#ifndef CLOT_HELPER_ERR_PARTIAL_MUTATION
#define CLOT_HELPER_ERR_PARTIAL_MUTATION -20
#endif
#ifndef CLOT_HELPER_ERR_UNCERTAIN
#define CLOT_HELPER_ERR_UNCERTAIN -21
#endif
#ifndef CLOT_HELPER_ERR_RESTORE_FAILED
#define CLOT_HELPER_ERR_RESTORE_FAILED -22
#endif
#ifndef CLOT_HELPER_ERR_BUSY
#define CLOT_HELPER_ERR_BUSY -23
#endif
#ifndef CLOT_XPC_OP_RELEASE_DISCHARGE
#define CLOT_XPC_OP_RELEASE_DISCHARGE "release_discharge"
#endif
#ifndef CLOT_XPC_KEY_MUTATED
#define CLOT_XPC_KEY_MUTATED "mutated"
#endif
#ifndef CLOT_XPC_KEY_PREVENT_SYSTEM
#define CLOT_XPC_KEY_PREVENT_SYSTEM "prevent_system"
#endif

// Helper status values (match SMAppServiceStatus).
#define CLOT_PRO_HELPER_STATUS_NOT_REGISTERED 0
#define CLOT_PRO_HELPER_STATUS_ENABLED 1
#define CLOT_PRO_HELPER_STATUS_REQUIRES_APPROVAL 2
#define CLOT_PRO_HELPER_STATUS_NOT_FOUND 3
#define CLOT_PRO_HELPER_STATUS_UNSUPPORTED (-1)

enum {
    CLOT_PRO_OK = 0,
    CLOT_PRO_ERR_INVALID_ARGUMENT = -400,
    CLOT_PRO_ERR_TRANSPORT = -401,
    CLOT_PRO_ERR_CONNECT = -402,
    CLOT_PRO_ERR_HANDSHAKE = -403,
    CLOT_PRO_ERR_RECONNECT_BACKOFF = -404,
    CLOT_PRO_ERR_TIMEOUT = -405,
    CLOT_PRO_ERR_NOT_REGISTERED = -406,
    // Exact mutation/recovery codes preserved from the helper and used for
    // uncertain client-side timeouts on mutating operations.
    CLOT_PRO_ERR_PARTIAL_MUTATION = -20,
    CLOT_PRO_ERR_UNCERTAIN = -21,
    CLOT_PRO_ERR_RESTORE_FAILED = -22,
};

// Transport and daemon-management operations. send_request returns 0 when
// the XPC exchange succeeded (even if the reply carries a helper error)
// and a negative value on transport failure. Optional callbacks may be
// NULL. now_ms provides a monotonic millisecond clock for tests; NULL uses
// the system monotonic clock.
typedef struct {
    void *ctx;
    int (*send_request)(void *ctx, NSDictionary *request,
                        NSMutableDictionary *reply);
    int (*connect)(void *ctx);
    void (*disconnect)(void *ctx);
    int (*is_connected)(void *ctx);
    int (*helper_status)(void *ctx);
    int (*helper_register)(void *ctx);
    int (*helper_unregister)(void *ctx);
    uint64_t (*now_ms)(void *ctx);
    int (*helper_is_legacy)(void *ctx);
} ClotProTransportOps;

typedef void (*ClotProNotifyFn)(void *ctx, const char *notification);

// Test/integration hooks. install_ops(NULL) restores the production
// transport. set_notification_handler(NULL, NULL) restores the production
// Darwin notification poster.
void clot_pro_client_install_ops(const ClotProTransportOps *ops);
void clot_pro_client_set_notification_handler(ClotProNotifyFn fn, void *ctx);

// Pure generation guard used by the production XPC event handler: an event
// from a superseded connection must not invalidate the current connection.
int clot_pro_xpc_generation_matches(uint64_t event_gen, uint64_t current_gen);

// Resolves the bundle SMAppService daemon status with the legacy
// LaunchDaemon status fallback used for local ad-hoc signed builds.
int clot_pro_resolve_helper_status(int bundle_status, int legacy_status);

// Returns 1 only when the resolved helper status came from the legacy
// /Library/LaunchDaemons plist because the bundle SMAppService daemon was
// NOT_FOUND and the legacy plist was ENABLED or REQUIRES_APPROVAL.
int clot_pro_is_legacy_helper_status(int bundle_status, int legacy_status);

// Converts a raw XPC message dictionary into `out`. Unsupported XPC value
// types (data, array, dictionary, null, fd, date, uuid, ...) and invalid
// UTF-8 strings are preserved as [NSNull null] rather than silently omitted,
// so malformed reply fields are rejected instead of appearing absent.
void clot_pro_xpc_into_dict(xpc_object_t message, NSMutableDictionary *out);

// C ABI for Blood.
int32_t clot_pro_helper_status(void);
// Returns 1 when the active helper is the legacy local LaunchDaemon rather
// than a bundle SMAppService registration; 0 otherwise or when mocks do not
// provide the optional helper_is_legacy operation.
int32_t clot_pro_helper_is_legacy(void);
int32_t clot_pro_helper_register(void);
int32_t clot_pro_helper_unregister(void);
int32_t clot_pro_probe_caps(int32_t *macos_major, int32_t *powerui,
                            int32_t *goldengate, int32_t *tahoe,
                            int32_t *preferences, int32_t *magsafe_led,
                            int32_t *helper_connected);
int32_t clot_pro_apply_backend(int32_t backend_kind, int32_t intent_kind,
                               int32_t target, int32_t current_soc,
                               int32_t sailing_lower);
int32_t clot_pro_set_magsafe_led(int32_t mode);
int32_t clot_pro_set_sleep_policy(int32_t allow_sleep, int32_t prevent_idle);
int32_t clot_pro_helper_reset(void);
// Explicitly tears down any stale connection, clears reconnect backoff,
// reconnects and performs a fresh handshake.
int32_t clot_pro_client_reconnect(void);
// Releases active Tahoe/GoldenGate discharge state through the helper.
int32_t clot_pro_release_discharge(void);
// Live native connection state: 1 only while the client is connected,
// the production XPC connection is not invalidated, and the transport
// reports connected. Lets Blood see native invalidations immediately.
int32_t clot_pro_client_is_connected(void);
// Monotonic connection generation, incremented on every new connection,
// reconnect or successful handshake. Blood invalidates cached backend
// state whenever this value changes.
uint64_t clot_pro_client_generation(void);

#endif // CLOT_PRO_CLIENT_H
