// UserNotifications uses asynchronous blocks and a weak delegate. Keep their
// lifetime here; never capture a Blood pointer or touch AppKit from a callback.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>

@interface ClotNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation ClotNotificationDelegate
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completion {
    completion(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList);
}
@end

// Main-thread state. Only an explicit switch action can request permission.
static ClotNotificationDelegate *presenter;
static NSInteger status = -1;
static BOOL requesting;
static NSUInteger generation;

int64_t clot_alert_status(void) { return status; }

static void updateStatus(NSInteger next) {
    status = next;
    [NSNotificationCenter.defaultCenter postNotificationName:@"ClotAuthorizationChanged" object:nil];
}

void clot_alert_check(bool request) {
    if (requesting) return;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    if (!presenter) presenter = [ClotNotificationDelegate new];
    center.delegate = presenter;
    NSUInteger token = ++generation;
    if (request) {
        requesting = YES;
        status = -3;
        [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert
                             completionHandler:^(BOOL granted, NSError *error) {
            (void)granted; // Read back authorization and banner settings together.
            dispatch_async(dispatch_get_main_queue(), ^{
                requesting = NO;
                if (error) updateStatus(-2);
                else clot_alert_check(false);
            });
        }];
        return;
    }
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != generation) return;
            switch (settings.authorizationStatus) {
                case UNAuthorizationStatusNotDetermined: updateStatus(0); break;
                case UNAuthorizationStatusDenied: updateStatus(1); break;
                case UNAuthorizationStatusAuthorized:
                    updateStatus(settings.alertSetting == UNNotificationSettingEnabled ? 2 : 3);
                    break;
                case UNAuthorizationStatusProvisional: updateStatus(3); break;
                default: updateStatus(-2); break;
            }
        });
    }];
}

void clot_alert_send(NSString *identifier, NSString *title, NSString *body) {
    if (status != 2 && status != 3) return;
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = title;
    content.body = body;
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
        content:content trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request
        withCompletionHandler:^(NSError *error) {
            if (error) dispatch_async(dispatch_get_main_queue(), ^{ clot_alert_check(false); });
        }];
}

// One repeating local notification. Keep at most one add in flight: an old
// completion must never bring back a reminder the user just turned off.
static NSString *const dailyID = @"clot.daily";
static int64_t desiredMinute = -1;
static int64_t dailyStatus; // 0 off, 1 submitting, 2 accepted, -1 failed
static BOOL submitting;
static BOOL cancelledDuringAdd;

int64_t clot_reminder_status(void) { return dailyStatus; }

static void removeDaily(void) {
    [UNUserNotificationCenter.currentNotificationCenter
        removePendingNotificationRequestsWithIdentifiers:@[dailyID]];
}

static void submitDaily(void) {
    int64_t minute = desiredMinute;
    NSDateComponents *time = [NSDateComponents new];
    time.hour = minute / 60;
    time.minute = minute % 60;
    UNCalendarNotificationTrigger *trigger =
        [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:time repeats:YES];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = @"Review your charge limit";
    content.body = @"Open Clot to check your saved limit and decide whether to change it.";
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:dailyID
        content:content trigger:trigger];
    submitting = YES;
    cancelledDuringAdd = NO;
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request
        withCompletionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                submitting = NO;
                if (desiredMinute < 0 || (status != 2 && status != 3)) {
                    removeDaily();
                    dailyStatus = 0;
                } else if (cancelledDuringAdd || minute != desiredMinute) {
                    submitDaily();
                    return;
                } else {
                    // A failed replacement may leave the old time pending.
                    if (error) removeDaily();
                    dailyStatus = error ? -1 : 2;
                }
                [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
            });
        }];
}

void clot_reminder_set(int64_t minute) {
    if (minute == -1) {
        if (submitting) cancelledDuringAdd = YES;
        desiredMinute = -1;
        dailyStatus = 0;
        removeDaily();
        return;
    }
    if (minute < 0 || minute >= 1440 || minute % 5 || (status != 2 && status != 3)) return;
    if (minute == desiredMinute && dailyStatus > 0) return;
    desiredMinute = minute;
    dailyStatus = 1;
    if (!submitting) submitDaily();
}

bool clot_alert_settings(void) {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.Notifications-Settings.extension"];
    return [NSWorkspace.sharedWorkspace openURL:url];
}
