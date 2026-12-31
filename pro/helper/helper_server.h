// Clot Pro privileged helper request server.
//
// Holds injectable SMC, Preferences, sleep, peer verification and Darwin
// notification callbacks. Production main.m verifies each XPC connection's
// audit token before calling clot_helper_handle_request; tests can install
// a verify_peer callback to exercise rejection paths offline.
#ifndef CLOT_HELPER_SERVER_H
#define CLOT_HELPER_SERVER_H

#import <Foundation/Foundation.h>
#include <mach/message.h>
#include <stddef.h>

#include "clot_helper_protocol.h"
#include "prefs_driver.h"
#include "sleep_driver.h"
#include "smc_driver.h"

typedef int (*ClotPeerVerifyFn)(void *ctx);
typedef void (*ClotDarwinNotifyFn)(void *ctx, const char *notification);

typedef struct {
    ClotSmcContext smc;
    ClotPrefsContext prefs;
    ClotSleepContext sleep;
    int macos_major;
    ClotPeerVerifyFn verify_peer;
    void *verify_peer_ctx;
    ClotDarwinNotifyFn post_notification;
    void *post_notification_ctx;
} ClotHelperContext;

void clot_helper_context_init(ClotHelperContext *ctx);
void clot_helper_context_init_production(ClotHelperContext *ctx);
void clot_helper_context_init_with_ops(ClotHelperContext *ctx, ClotSmcOps smc_ops,
                                       ClotPrefsOps prefs_ops,
                                       ClotSleepOps sleep_ops,
                                       int macos_major);

// Pure identifier/team policy: the client signing identifier must match the
// associated app bundle ID. Ad-hoc builds (no team identifier) are accepted
// when the identifier matches; differing non-empty teams are rejected.
int clot_helper_peer_identifier_allowed(const char *identifier,
                                        const char *client_team,
                                        const char *helper_team);

// Production peer verification via the client's XPC audit token. Logs
// "HELPER CONNECTION IS INVALID" and returns 0 on any failure.
int clot_helper_verify_peer_audit_token(const audit_token_t *token);

int clot_helper_handle_request(ClotHelperContext *ctx, NSDictionary *request,
                               NSMutableDictionary *reply);

// Restores the SMC reset dictionary, releases sleep assertions, posts
// local.clot.pro.helper.reset and returns 0 (or a negative error).
int clot_helper_reset(ClotHelperContext *ctx);

#endif // CLOT_HELPER_SERVER_H
