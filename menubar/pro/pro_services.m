#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <UserNotifications/UserNotifications.h>

#include "pro_services.h"

#include <stdint.h>
#include <string.h>

// ---------------------------------------------------------------------------
// Native macOS services shared by Clot Basic and Clot Pro.
//
// This file is intentionally limited to three unprivileged, user-facing
// services:
//   1. Standard Launch at Login via SMAppService.mainAppService only.
//   2. Native notification banners via UNUserNotificationCenter.
//   3. History CSV export via NSSavePanel + atomic UTF-8 write.
//
// It never touches the network, SMC/PowerUI, or the privileged Clot Pro
// helper. Every production entry point is backed by an injectable vtable so
// offline tests never mutate real system state.
// ---------------------------------------------------------------------------

static ClotLoginItemOps g_login_ops;
static ClotNotifyOps g_notify_ops;
static ClotExportOps g_export_ops;

static int32_t g_cached_notify_status = -1;

// ---------------------------------------------------------------------------
// Launch at Login.
// ---------------------------------------------------------------------------

static int32_t production_login_status(void) {
    @autoreleasepool {
        SMAppService *service = [SMAppService mainAppService];
        switch (service.status) {
            case SMAppServiceStatusNotRegistered:
                return 0;
            case SMAppServiceStatusEnabled:
                return 1;
            case SMAppServiceStatusRequiresApproval:
                return 2;
            case SMAppServiceStatusNotFound:
                return 3;
            default:
                return -1;
        }
    }
}

static int32_t production_login_set(int32_t enabled) {
    @autoreleasepool {
        SMAppService *service = [SMAppService mainAppService];
        NSError *error = nil;
        BOOL ok = NO;
        if (enabled != 0) {
            ok = [service registerAndReturnError:&error];
        } else {
            ok = [service unregisterAndReturnError:&error];
        }
        return ok ? 0 : -1;
    }
}

void clot_login_item_install_ops(const ClotLoginItemOps *ops) {
    if (ops == NULL) {
        g_login_ops = (ClotLoginItemOps){0};
    } else {
        g_login_ops = *ops;
    }
}

int32_t clot_login_item_status(void) {
    if (g_login_ops.status != NULL) {
        return g_login_ops.status(g_login_ops.ctx);
    }
    return production_login_status();
}

int32_t clot_login_item_set(int32_t enabled) {
    int32_t normalized = enabled != 0 ? 1 : 0;
    if (g_login_ops.set_enabled != NULL) {
        return g_login_ops.set_enabled(g_login_ops.ctx, normalized);
    }
    return production_login_set(normalized);
}

// ---------------------------------------------------------------------------
// Native notifications.
// ---------------------------------------------------------------------------

static int32_t map_notification_auth_status(UNAuthorizationStatus status) {
    switch (status) {
        case UNAuthorizationStatusNotDetermined:
            return 0;
        case UNAuthorizationStatusDenied:
            return 1;
        case UNAuthorizationStatusAuthorized:
            return 2;
        case UNAuthorizationStatusProvisional:
            return 3;
        default:
            return -1;
    }
}

@interface ClotNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation ClotNotificationDelegate
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
    (void)center;
    (void)notification;
    int32_t status = clot_notify_status();
    UNNotificationPresentationOptions options = UNNotificationPresentationOptionNone;
    if (status == 2 || status == 3) {
        options = UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList;
    }
    if (completionHandler != nil) {
        completionHandler(options);
    }
}
@end

static void ensure_notification_delegate(void) {
    static ClotNotificationDelegate *delegate = nil;
    if (delegate == nil) {
        delegate = [[ClotNotificationDelegate alloc] init];
        [UNUserNotificationCenter currentNotificationCenter].delegate = delegate;
    }
}

void clot_notify_install_ops(const ClotNotifyOps *ops) {
    __atomic_store_n(&g_cached_notify_status, -1, __ATOMIC_RELEASE);
    if (ops == NULL) {
        g_notify_ops = (ClotNotifyOps){0};
    } else {
        g_notify_ops = *ops;
    }
}

int32_t clot_notify_status(void) {
    if (g_notify_ops.status != NULL) {
        return g_notify_ops.status(g_notify_ops.ctx);
    }
    return __atomic_load_n(&g_cached_notify_status, __ATOMIC_ACQUIRE);
}

void clot_notify_refresh_status(void) {
    if (g_notify_ops.refresh != NULL) {
        g_notify_ops.refresh(g_notify_ops.ctx);
        return;
    }
    @autoreleasepool {
        ensure_notification_delegate();
        UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
        [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
            int32_t status = map_notification_auth_status(settings.authorizationStatus);
            __atomic_store_n(&g_cached_notify_status, status, __ATOMIC_RELEASE);
        }];
    }
}

void clot_notify_request_auth(void) {
    if (g_notify_ops.request_auth != NULL) {
        g_notify_ops.request_auth(g_notify_ops.ctx);
        return;
    }
    @autoreleasepool {
        ensure_notification_delegate();
        UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
        UNAuthorizationOptions options = UNAuthorizationOptionAlert | UNAuthorizationOptionSound;
        [center requestAuthorizationWithOptions:options
                              completionHandler:^(BOOL granted, NSError *error) {
            (void)error;
            int32_t status = granted ? 2 : 1;
            __atomic_store_n(&g_cached_notify_status, status, __ATOMIC_RELEASE);
        }];
    }
}

int32_t clot_notify_post(const char *identifier, const char *title, const char *body) {
    if (identifier == NULL || identifier[0] == '\0' ||
        title == NULL || title[0] == '\0' ||
        body == NULL || body[0] == '\0') {
        return -1;
    }
    if (g_notify_ops.post != NULL) {
        return g_notify_ops.post(g_notify_ops.ctx, identifier, title, body);
    }
    int32_t status = __atomic_load_n(&g_cached_notify_status, __ATOMIC_ACQUIRE);
    if (status != 2 && status != 3) {
        return -2;
    }
    @autoreleasepool {
        ensure_notification_delegate();
        NSString *identifierString = [NSString stringWithUTF8String:identifier];
        NSString *titleString = [NSString stringWithUTF8String:title];
        NSString *bodyString = [NSString stringWithUTF8String:body];
        if (identifierString == nil || titleString == nil || bodyString == nil) {
            return -1;
        }
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = titleString;
        content.body = bodyString;
        content.sound = [UNNotificationSound defaultSound];
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifierString
                                                                              content:content
                                                                              trigger:nil];
        [[UNUserNotificationCenter currentNotificationCenter]
            addNotificationRequest:request
            withCompletionHandler:^(NSError *error) {
                (void)error;
            }];
        return 0;
    }
}

// ---------------------------------------------------------------------------
// History CSV export.
// ---------------------------------------------------------------------------

static NSString *sanitized_csv_name(const char *suggested_name) {
    NSString *name = nil;
    if (suggested_name != NULL && suggested_name[0] != '\0') {
        name = [NSString stringWithUTF8String:suggested_name];
    }
    if (name == nil || name.length == 0) {
        name = @"clot-battery-history.csv";
    }
    name = name.lastPathComponent;
    if (name.length == 0 || [name isEqualToString:@"."] || [name isEqualToString:@".."]) {
        name = @"clot-battery-history.csv";
    }
    if (![name.lowercaseString hasSuffix:@".csv"]) {
        name = [name stringByAppendingString:@".csv"];
    }
    return name;
}

void clot_export_install_ops(const ClotExportOps *ops) {
    if (ops == NULL) {
        g_export_ops = (ClotExportOps){0};
    } else {
        g_export_ops = *ops;
    }
}

static ClotExportResultFn g_export_result_fn = NULL;
static void *g_export_result_ctx = NULL;
static int32_t g_export_in_flight = 0;

void clot_export_set_result_handler(ClotExportResultFn fn, void *ctx) {
    g_export_result_fn = fn;
    g_export_result_ctx = ctx;
}

static void finish_export_operation(int32_t result, const char *error_message) {
    __atomic_store_n(&g_export_in_flight, 0, __ATOMIC_RELEASE);
    ClotExportResultFn handler = g_export_result_fn;
    void *handler_ctx = g_export_result_ctx;
    if (handler != NULL) {
        handler(handler_ctx, result, error_message);
    }
}

static void async_export_completion(void *ctx, int32_t result, const char *error_message) {
    (void)ctx;
    finish_export_operation(result, error_message);
}

int32_t clot_export_history_csv(const char *csv_utf8, const char *suggested_name) {
    if (csv_utf8 == NULL || csv_utf8[0] == '\0') {
        return -1;
    }
    if (__atomic_exchange_n(&g_export_in_flight, 1, __ATOMIC_ACQ_REL) != 0) {
        return 1;
    }

    if (g_export_ops.begin_export != NULL) {
        int32_t rc = g_export_ops.begin_export(g_export_ops.ctx, csv_utf8, suggested_name,
                                               async_export_completion, NULL);
        if (rc < 0) {
            int32_t expected = 1;
            __atomic_compare_exchange_n(&g_export_in_flight, &expected, 0, NO,
                                        __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
        }
        return rc;
    }
    if (g_export_ops.export_csv != NULL) {
        int32_t rc = g_export_ops.export_csv(g_export_ops.ctx, csv_utf8, suggested_name);
        finish_export_operation(rc, rc < 0 ? "CSV export failed" : NULL);
        return rc;
    }

    @autoreleasepool {
        // Snapshot the CSV and suggested name before returning to the run loop;
        // the caller's buffers may be released as soon as this function returns.
        NSString *csvSnapshot = [NSString stringWithUTF8String:csv_utf8];
        if (csvSnapshot == nil || csvSnapshot.length == 0) {
            finish_export_operation(-1, "Invalid history CSV data");
            return -1;
        }
        csvSnapshot = [csvSnapshot copy];
        NSString *filename = sanitized_csv_name(suggested_name);

        NSSavePanel *panel = [NSSavePanel savePanel];
        if (panel == nil || filename == nil) {
            finish_export_operation(-1, "Unable to present save panel");
            return -1;
        }
        panel.title = @"Export Battery History";
        panel.prompt = @"Export";
        panel.nameFieldStringValue = filename;
        panel.allowedContentTypes = @[UTTypeCommaSeparatedText];
        panel.canCreateDirectories = YES;

        [panel beginWithCompletionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) {
                finish_export_operation(1, NULL);
                return;
            }
            NSURL *url = panel.URL;
            if (url == nil) {
                finish_export_operation(1, NULL);
                return;
            }
            NSData *data = [csvSnapshot dataUsingEncoding:NSUTF8StringEncoding];
            if (data == nil) {
                finish_export_operation(-2, "Unable to encode history CSV as UTF-8");
                return;
            }
            NSError *error = nil;
            BOOL ok = [data writeToURL:url options:NSDataWritingAtomic error:&error];
            if (ok) {
                finish_export_operation(0, NULL);
            } else {
                NSString *message = error.localizedDescription;
                if (message == nil || message.length == 0) {
                    message = @"Unable to write history CSV";
                }
                finish_export_operation(-3, message.UTF8String);
            }
        }];
        return 0;
    }
}
