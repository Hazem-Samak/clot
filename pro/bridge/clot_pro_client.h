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

#include "../helper/clot_helper_protocol.h"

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
} ClotProTransportOps;

typedef void (*ClotProNotifyFn)(void *ctx, const char *notification);

// Test/integration hooks. install_ops(NULL) restores the production
// transport. set_notification_handler(NULL, NULL) restores the production
// Darwin notification poster.
void clot_pro_client_install_ops(const ClotProTransportOps *ops);
void clot_pro_client_set_notification_handler(ClotProNotifyFn fn, void *ctx);

// C ABI for Blood.
int32_t clot_pro_helper_status(void);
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

#endif // CLOT_PRO_CLIENT_H
