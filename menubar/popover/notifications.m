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

// One repeating local notification, daily or weekly. Keep at most one add in
// flight: an old completion must never bring back a reminder the user just
// turned off. The identifier stays clot.daily so older apps can still replace
// or cancel it.
static NSString *const dailyID = @"clot.daily";
static int64_t desiredMinute = -1;
static int64_t desiredWeekday;
static int64_t desiredTarget;
static int64_t dailyStatus; // 0 off, 1 submitting, 2 accepted, -1 failed
static BOOL submitting;
static BOOL cancelledDuringAdd;

int64_t clot_reminder_status(void) { return dailyStatus; }

static void removeDaily(void) {
    [UNUserNotificationCenter.currentNotificationCenter
        removePendingNotificationRequestsWithIdentifiers:@[dailyID]];
}

static BOOL validReminder(int64_t minute, int64_t weekday, int64_t target) {
    if (minute == -1) return weekday == 0 && target == 0;
    if (minute < 0 || minute >= 1440 || minute % 5) return NO;
    if (weekday < 0 || weekday > 7) return NO;
    return target == 0 || target == 80 || target == 85 || target == 90 || target == 95;
}

static BOOL sameReminder(int64_t minute, int64_t weekday, int64_t target) {
    return minute == desiredMinute && weekday == desiredWeekday && target == desiredTarget;
}

static void submitDaily(void) {
    int64_t minute = desiredMinute;
    int64_t weekday = desiredWeekday;
    int64_t target = desiredTarget;
    NSDateComponents *time = [NSDateComponents new];
    time.hour = minute / 60;
    time.minute = minute % 60;
    if (weekday) time.weekday = weekday;
    // Weekday 0 is a daily trigger: weekday stays undefined.
    UNCalendarNotificationTrigger *trigger =
        [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:time repeats:YES];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = @"Review your charge limit";
    if (target) {
        content.body = [NSString stringWithFormat:
            @"Planned limit: %lld%%. Open Clot to review it. No limit was changed.",
            (long long)target];
    } else {
        content.body = @"Open Clot to check your saved limit and decide whether to change it.";
    }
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
                } else if (cancelledDuringAdd || !sameReminder(minute, weekday, target)) {
                    submitDaily();
                    return;
                } else {
                    // A failed replacement may leave the old request pending.
                    if (error) removeDaily();
                    dailyStatus = error ? -1 : 2;
                }
                [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
            });
        }];
}

void clot_reminder_set(int64_t minute, int64_t weekday, int64_t target) {
    if (!validReminder(minute, weekday, target)) return;
    if (minute == -1) {
        if (submitting) cancelledDuringAdd = YES;
        desiredMinute = -1;
        desiredWeekday = 0;
        desiredTarget = 0;
        dailyStatus = 0;
        removeDaily();
        return;
    }
    if (status != 2 && status != 3) return;
    if (sameReminder(minute, weekday, target) && dailyStatus > 0) return;
    desiredMinute = minute;
    desiredWeekday = weekday;
    desiredTarget = target;
    dailyStatus = 1;
    if (!submitting) submitDaily();
}

// Read-only countdown for an already accepted target-specific reminder. It
// never contacts the notification center, requests permission or alters state.
// Returns full floor minutes in 1..10080, or -1 when the tuple is not an
// accepted target-specific reminder, its next local occurrence is ambiguous,
// nonexistent or unavailable, the interval crosses a time-zone transition, or
// less than one full minute remains.
static int64_t reminderMinutesLeft(int64_t minute, int64_t weekday, int64_t target,
                                   NSDate *now, NSTimeZone *zone) {
    if (!validReminder(minute, weekday, target) || target == 0) return -1;
    if (status != 2 && status != 3) return -1;
    if (submitting || dailyStatus != 2) return -1;
    if (!sameReminder(minute, weekday, target)) return -1;

    if (!now || !zone) return -1;
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    if (!calendar) return -1;
    calendar.timeZone = zone;
    calendar.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];

    NSDateComponents *nowParts = [calendar components:
        NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
        NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute |
        NSCalendarUnitSecond fromDate:now];
    if (!nowParts || nowParts.weekday < 1 || nowParts.weekday > 7) return -1;

    int64_t hour = minute / 60;
    int64_t targetMinute = minute % 60;
    int64_t nowMinuteOfDay = (int64_t)nowParts.hour * 60 + nowParts.minute;
    // A due or current scheduled minute has no countdown.
    if ((weekday == 0 || weekday == nowParts.weekday) && nowMinuteOfDay == minute) return -1;

    NSInteger daysAhead = weekday ? (weekday + 7 - nowParts.weekday) % 7 : 0;
    if (!daysAhead && nowMinuteOfDay > minute) daysAhead = weekday ? 7 : 1;

    NSDate *dayStart = [calendar startOfDayForDate:now];
    if (!dayStart) return -1;
    NSDate *candidateDay = [calendar dateByAddingUnit:NSCalendarUnitDay value:daysAhead
        toDate:dayStart options:0];
    if (!candidateDay) return -1;
    NSDateComponents *dayParts = [calendar components:
        NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
        NSCalendarUnitWeekday fromDate:candidateDay];
    if (!dayParts) return -1;
    if (weekday != 0 && (int64_t)dayParts.weekday != weekday) return -1;

    NSDateComponents *parts = [NSDateComponents new];
    parts.year = dayParts.year;
    parts.month = dayParts.month;
    parts.day = dayParts.day;
    parts.hour = hour;
    parts.minute = targetMinute;
    parts.second = 0;
    if (weekday != 0) parts.weekday = (NSInteger)weekday;

    // Strict matching returns nil for a nonexistent local time; first versus
    // last detects an ambiguous repeated wall time.
    NSDate *searchStart = [candidateDay dateByAddingTimeInterval:-1.0];
    NSCalendarOptions firstOptions = NSCalendarMatchStrictly | NSCalendarMatchFirst;
    NSCalendarOptions lastOptions = NSCalendarMatchStrictly | NSCalendarMatchLast;
    NSDate *first = [calendar nextDateAfterDate:searchStart matchingComponents:parts options:firstOptions];
    NSDate *last = [calendar nextDateAfterDate:searchStart matchingComponents:parts options:lastOptions];
    if (!first || !last) return -1;
    if (![first isEqualToDate:last]) return -1;
    if (![calendar date:first matchesComponents:parts]) return -1;
    NSDate *candidate = first;
    if ([candidate timeIntervalSinceDate:now] <= 0.0) return -1;

    // Fail closed when the interval crosses a clock transition; compare
    // offsets and inspect the system's next transition without scanning.
    if ([zone secondsFromGMTForDate:now] != [zone secondsFromGMTForDate:candidate]) return -1;
    NSDate *transition = [zone nextDaylightSavingTimeTransitionAfterDate:now];
    if (transition && [transition timeIntervalSinceDate:candidate] <= 0.0) return -1;

    NSTimeInterval remaining = [candidate timeIntervalSinceDate:now];
    if (!(remaining >= 60.0 && remaining <= (weekday ? 7 : 1) * 86400.0)) return -1;
    return (int64_t)(remaining / 60.0);
}

int64_t clot_reminder_minutes_left(int64_t minute, int64_t weekday, int64_t target) {
    return reminderMinutesLeft(minute, weekday, target, [NSDate date], [NSTimeZone localTimeZone]);
}

bool clot_alert_settings(void) {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.Notifications-Settings.extension"];
    return [NSWorkspace.sharedWorkspace openURL:url];
}
