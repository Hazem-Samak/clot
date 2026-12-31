#ifndef CLOT_PRO_SERVICES_H
#define CLOT_PRO_SERVICES_H

#include <stdint.h>

// Launch at Login (standard unprivileged SMAppService.mainAppService only).
// status: 0=not_registered, 1=enabled, 2=requires_approval, 3=not_found, -1=unsupported
// set_enabled: 0=ok, <0=error
typedef struct {
    void *ctx;
    int32_t (*status)(void *ctx);
    int32_t (*set_enabled)(void *ctx, int32_t enabled);
} ClotLoginItemOps;

void clot_login_item_install_ops(const ClotLoginItemOps *ops);
int32_t clot_login_item_status(void);
int32_t clot_login_item_set(int32_t enabled);

// Native macOS notifications via UNUserNotificationCenter.
// status: 0=not_determined, 1=denied, 2=authorized, 3=provisional, -1=unknown
typedef struct {
    void *ctx;
    int32_t (*status)(void *ctx);
    void (*refresh)(void *ctx);
    void (*request_auth)(void *ctx);
    int32_t (*post)(void *ctx, const char *identifier, const char *title, const char *body);
} ClotNotifyOps;

void clot_notify_install_ops(const ClotNotifyOps *ops);
int32_t clot_notify_status(void);
void clot_notify_refresh_status(void);
void clot_notify_request_auth(void);
int32_t clot_notify_post(const char *identifier, const char *title, const char *body);

// Asynchronous history CSV export via NSSavePanel + atomic UTF-8 write.
// result: 0=saved, 1=cancelled, <0=error.
// error_message is NULL on success/cancel and a localized description on error;
// it is only valid for the duration of the callback.
typedef void (*ClotExportResultFn)(void *ctx, int32_t result, const char *error_message);

// Injectable export operations. export_csv is the legacy synchronous seam
// (0 saved, 1 cancelled, <0 error). When begin_export is installed it takes
// precedence and presents asynchronously: it must eventually invoke completion
// (possibly before returning) with 0 saved, 1 cancelled, or <0 error.
typedef struct {
    void *ctx;
    int32_t (*export_csv)(void *ctx, const char *csv_utf8, const char *suggested_name);
    int32_t (*begin_export)(void *ctx, const char *csv_utf8, const char *suggested_name,
                            ClotExportResultFn completion, void *completion_ctx);
} ClotExportOps;

void clot_export_install_ops(const ClotExportOps *ops);
void clot_export_set_result_handler(ClotExportResultFn fn, void *ctx);
// Returns immediately: 0 when the save panel was presented (or a synchronous
// injected export succeeded), 1 when cancelled or another export is already in
// flight, <0 on invalid input or presentation failure. Completion is reported
// through the result handler.
int32_t clot_export_history_csv(const char *csv_utf8, const char *suggested_name);

#endif
