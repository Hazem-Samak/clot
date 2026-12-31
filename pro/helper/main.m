// Clot Pro privileged helper entry point.
//
// Launchd on-demand XPC Mach service for local.clot.pro.helper. Speaks the
// same raw XPC dictionary wire protocol as pro/bridge/clot_pro_client.m,
// verifies every peer's audit token before accepting messages, resets SMC
// and sleep state on SIGTERM/SIGINT and on peer invalidation, then exits.

#import <Foundation/Foundation.h>
#import <xpc/xpc.h>

#include <signal.h>
#include <stdlib.h>

#import "clot_helper_protocol.h"
#import "helper_server.h"

// Exported by macOS libxpc for Mach-service peer audit-token verification.
extern void xpc_connection_get_audit_token(xpc_connection_t connection,
                                           audit_token_t *token);

static ClotHelperContext g_ctx;
static dispatch_queue_t g_helper_queue = NULL;
static dispatch_source_t g_sigterm_source = NULL;
static dispatch_source_t g_sigint_source = NULL;
static xpc_connection_t g_listener = NULL;
static xpc_connection_t g_active_peer = NULL;

static NSDictionary *clot_helper_dict_from_xpc(xpc_object_t message) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    xpc_dictionary_apply(message, ^bool(const char *key, xpc_object_t value) {
        if (!key) {
            return true;
        }
        NSString *name = [NSString stringWithUTF8String:key];
        if (!name) {
            return true;
        }
        xpc_type_t type = xpc_get_type(value);
        if (type == XPC_TYPE_STRING) {
            const char *text = xpc_string_get_string_ptr(value);
            dict[name] = text ? [NSString stringWithUTF8String:text] : @"";
        } else if (type == XPC_TYPE_INT64) {
            dict[name] = @(xpc_int64_get_value(value));
        } else if (type == XPC_TYPE_UINT64) {
            dict[name] = @(xpc_uint64_get_value(value));
        } else if (type == XPC_TYPE_BOOL) {
            dict[name] = @(xpc_bool_get_value(value));
        } else if (type == XPC_TYPE_DOUBLE) {
            dict[name] = @(xpc_double_get_value(value));
        }
        return true;
    });
    return dict;
}

static void clot_helper_fill_xpc_reply(xpc_object_t reply, NSDictionary *dict) {
    for (id key in dict) {
        if (![key isKindOfClass:[NSString class]]) {
            continue;
        }
        const char *name = [(NSString *)key UTF8String];
        if (!name) {
            continue;
        }
        id value = dict[key];
        if ([value isKindOfClass:[NSString class]]) {
            xpc_dictionary_set_string(reply, name,
                                      [(NSString *)value UTF8String]);
        } else if ([value isKindOfClass:[NSNumber class]]) {
            xpc_dictionary_set_int64(reply, name,
                                     [(NSNumber *)value longLongValue]);
        }
    }
}

static void clot_helper_handle_peer(xpc_connection_t peer) {
    // Exclusive peer ownership: reject a second connection without touching
    // the active peer's saved reset context.
    if (g_active_peer != NULL) {
        xpc_connection_cancel(peer);
        return;
    }
    audit_token_t token;
    memset(&token, 0, sizeof(token));
    xpc_connection_get_audit_token(peer, &token);
    if (!clot_helper_verify_peer_audit_token(&token)) {
        xpc_connection_cancel(peer);
        return;
    }

    g_active_peer = peer;
    xpc_connection_set_target_queue(peer, g_helper_queue);
    xpc_connection_set_event_handler(peer, ^(xpc_object_t event) {
        xpc_type_t type = xpc_get_type(event);
        if (type == XPC_TYPE_ERROR) {
            if (peer == g_active_peer) {
                // RE report 7.2: active peer invalidation/disconnect resets
                // saved SMC keys and sleep state, then exits with reset status.
                int rc = clot_helper_reset(&g_ctx);
                exit(rc == CLOT_HELPER_OK ? 0 : 1);
            }
            return;
        }
        if (type != XPC_TYPE_DICTIONARY) {
            return;
        }
        @autoreleasepool {
            NSDictionary *request = clot_helper_dict_from_xpc(event);
            NSMutableDictionary *response = [NSMutableDictionary dictionary];
            clot_helper_handle_request(&g_ctx, request, response);
            xpc_object_t reply = xpc_dictionary_create_reply(event);
            if (reply) {
                clot_helper_fill_xpc_reply(reply, response);
                xpc_connection_send_message(peer, reply);
            }
        }
    });
    xpc_connection_resume(peer);
}

static dispatch_source_t clot_helper_make_signal(int sig, const char *label) {
    signal(sig, SIG_IGN);
    dispatch_source_t source = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)sig, 0, g_helper_queue);
    if (!source) {
        return NULL;
    }
    dispatch_source_set_event_handler(source, ^{
        NSLog(@"Clot Pro Helper: Trapped %s!", label);
        int rc = clot_helper_reset(&g_ctx);
        exit(rc == CLOT_HELPER_OK ? 0 : 1);
    });
    dispatch_resume(source);
    return source;
}

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        clot_helper_context_init_production(&g_ctx);
        g_helper_queue = dispatch_queue_create(
            "local.clot.pro.helper.queue", DISPATCH_QUEUE_SERIAL);
        if (!g_helper_queue) {
            return 1;
        }
        g_sigterm_source = clot_helper_make_signal(SIGTERM, "SIGTERM");
        g_sigint_source = clot_helper_make_signal(SIGINT, "SIGINT");

        g_listener = xpc_connection_create_mach_service(
            CLOT_PRO_HELPER_SERVICE_NAME, g_helper_queue,
            XPC_CONNECTION_MACH_SERVICE_LISTENER);
        if (!g_listener) {
            return 1;
        }
        xpc_connection_set_event_handler(g_listener, ^(xpc_object_t event) {
            if (xpc_get_type(event) == XPC_TYPE_CONNECTION) {
                clot_helper_handle_peer((xpc_connection_t)event);
            }
        });
        xpc_connection_resume(g_listener);
        dispatch_main();
    }
    return 0;
}
