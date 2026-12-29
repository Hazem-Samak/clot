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

// One user plan, either one repeating daily/weekly notification (legacy
// identifier clot.daily) or a grouped schedule expanded into one repeating
// notification per day: Weekdays Monday-Friday (5 requests) and Weekends
// Saturday-Sunday (2 requests). Keep at most one add in flight: an old
// completion must never bring back a reminder the user just turned off.
// Cancellation and replacement clear the legacy identifier and every group day
// identifier, so switching between daily, weekday and group schedules cannot
// leave a stale pending request behind.
static NSString *const dailyID = @"clot.daily";
static NSString *const sundayID = @"clot.daily.sun";
static NSString *const mondayID = @"clot.daily.mon";
static NSString *const tuesdayID = @"clot.daily.tue";
static NSString *const wednesdayID = @"clot.daily.wed";
static NSString *const thursdayID = @"clot.daily.thu";
static NSString *const fridayID = @"clot.daily.fri";
static NSString *const saturdayID = @"clot.daily.sat";
static int64_t desiredMinute = -1;
static int64_t desiredWeekday;
static int64_t desiredTarget;
static int64_t dailyStatus; // 0 off, 1 submitting, 2 accepted, -1 failed
static BOOL submitting;
static BOOL cancelledDuringAdd;
static int64_t activeMinute;
static int64_t activeWeekday;
static int64_t activeTarget;
static NSUInteger activeIndex;
static NSUInteger activeCount;

int64_t clot_reminder_status(void) { return dailyStatus; }

static NSArray<NSString *> *allReminderIDs(void) {
    return @[dailyID, sundayID, mondayID, tuesdayID, wednesdayID,
             thursdayID, fridayID, saturdayID];
}

static void removeAllSchedules(void) {
    [UNUserNotificationCenter.currentNotificationCenter
        removePendingNotificationRequestsWithIdentifiers:allReminderIDs()];
}

static BOOL validReminder(int64_t minute, int64_t weekday, int64_t target) {
    if (minute == -1) return weekday == 0 && target == 0;
    if (minute < 0 || minute >= 1440 || minute % 5) return NO;
    if (weekday < 0 || weekday > 9) return NO;
    return target == 0 || target == 80 || target == 85 || target == 90 || target == 95;
}

static BOOL sameReminder(int64_t minute, int64_t weekday, int64_t target) {
    return minute == desiredMinute && weekday == desiredWeekday && target == desiredTarget;
}

// 0 is daily; 1..7 are Foundation weekdays (Sunday..Saturday); 8 is Monday-
// Friday (Weekdays); 9 is Saturday-Sunday (Weekends).
static NSUInteger reminderPlanCount(int64_t weekday) {
    if (weekday == 8) return 5;
    if (weekday == 9) return 2;
    return 1;
}

static NSInteger reminderPlanWeekday(int64_t weekday, NSUInteger index) {
    if (weekday == 8) {
        static const NSInteger days[5] = {2, 3, 4, 5, 6};
        return days[index];
    }
    if (weekday == 9) {
        static const NSInteger days[2] = {1, 7};
        return days[index];
    }
    if (weekday == 0) return 0;
    return (NSInteger)weekday;
}

static NSString *reminderPlanIdentifier(int64_t weekday, NSUInteger index) {
    if (weekday != 8 && weekday != 9) return dailyID;
    switch (reminderPlanWeekday(weekday, index)) {
        case 1: return sundayID;
        case 2: return mondayID;
        case 3: return tuesdayID;
        case 4: return wednesdayID;
        case 5: return thursdayID;
        case 6: return fridayID;
        case 7: return saturdayID;
        default: return dailyID;
    }
}

static void submitNext(void);

static void submitDaily(void) {
    if (desiredMinute < 0 || (status != 2 && status != 3)) return;
    activeMinute = desiredMinute;
    activeWeekday = desiredWeekday;
    activeTarget = desiredTarget;
    activeCount = reminderPlanCount(activeWeekday);
    activeIndex = 0;
    submitting = YES;
    cancelledDuringAdd = NO;
    dailyStatus = 1;
    removeAllSchedules();
    submitNext();
}

static void submitNext(void) {
    if (activeIndex >= activeCount) {
        submitting = NO;
        cancelledDuringAdd = NO;
        dailyStatus = 2;
        [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
        return;
    }
    int64_t minute = activeMinute;
    int64_t weekday = activeWeekday;
    int64_t target = activeTarget;
    NSUInteger index = activeIndex;
    NSUInteger count = activeCount;
    NSInteger triggerWeekday = reminderPlanWeekday(weekday, index);
    NSString *identifier = reminderPlanIdentifier(weekday, index);
    NSDateComponents *time = [NSDateComponents new];
    time.hour = minute / 60;
    time.minute = minute % 60;
    if (triggerWeekday) time.weekday = triggerWeekday;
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
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
        content:content trigger:trigger];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request
        withCompletionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (desiredMinute < 0 || (status != 2 && status != 3)) {
                    submitting = NO;
                    cancelledDuringAdd = NO;
                    removeAllSchedules();
                    dailyStatus = 0;
                    [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
                    return;
                }
                if (cancelledDuringAdd || !sameReminder(minute, weekday, target)) {
                    submitting = NO;
                    cancelledDuringAdd = NO;
                    removeAllSchedules();
                    if (desiredMinute >= 0 && (status == 2 || status == 3)) {
                        submitDaily();
                    } else {
                        dailyStatus = 0;
                        [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
                    }
                    return;
                }
                if (error) {
                    submitting = NO;
                    cancelledDuringAdd = NO;
                    removeAllSchedules();
                    dailyStatus = -1;
                    [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
                    return;
                }
                activeIndex = index + 1;
                if (activeIndex >= count) {
                    submitting = NO;
                    cancelledDuringAdd = NO;
                    dailyStatus = 2;
                    [NSNotificationCenter.defaultCenter postNotificationName:@"ClotReminderChanged" object:nil];
                    return;
                }
                submitNext();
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
        removeAllSchedules();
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

static BOOL weekdayInSchedule(int64_t weekday, NSInteger day) {
    switch (weekday) {
        case 0: return YES;
        case 8: return day >= 2 && day <= 6;
        case 9: return day == 1 || day == 7;
        default: return day == weekday;
    }
}

// Up to three independent local planner reminders. Each slot owns a dedicated
// identifier and its own in-flight submission state; the legacy clot.daily
// request and its state above are never touched here. Blood supplies all copy
// and product decisions, so this bridge only schedules and cancels requests.
static NSString *const planIDs[3] = {@"clot.plan.1", @"clot.plan.2", @"clot.plan.3"};
static BOOL planDesiredEnabled[3];
static int64_t planDesiredWeekday[3];
static int64_t planDesiredHour[3];
static int64_t planDesiredMinute[3];
static NSString *planDesiredTitle[3];
static NSString *planDesiredBody[3];
static int64_t planStatus[3]; // 0 off, 1 submitting, 2 accepted, -1 failed
static BOOL planSubmitting[3];
static BOOL planCancelled[3];

static BOOL validPlanSlot(int64_t slot) {
    return slot >= 0 && slot < 3;
}

static BOOL validPlanFields(int64_t weekday, int64_t hour, int64_t minute) {
    return weekday >= 0 && weekday <= 7 && hour >= 0 && hour < 24 && minute >= 0 && minute < 60;
}

static void removePlan(int64_t slot) {
    [UNUserNotificationCenter.currentNotificationCenter
        removePendingNotificationRequestsWithIdentifiers:@[planIDs[slot]]];
}

static BOOL samePlan(int64_t slot, int64_t weekday, int64_t hour, int64_t minute,
                     NSString *title, NSString *body) {
    return planDesiredEnabled[slot] &&
        planDesiredWeekday[slot] == weekday && planDesiredHour[slot] == hour &&
        planDesiredMinute[slot] == minute &&
        planDesiredTitle[slot] != nil && [planDesiredTitle[slot] isEqualToString:title] &&
        planDesiredBody[slot] != nil && [planDesiredBody[slot] isEqualToString:body];
}

static void submitPlan(int64_t slot) {
    int64_t weekday = planDesiredWeekday[slot];
    int64_t hour = planDesiredHour[slot];
    int64_t minute = planDesiredMinute[slot];
    NSString *title = planDesiredTitle[slot];
    NSString *body = planDesiredBody[slot];
    NSDateComponents *time = [NSDateComponents new];
    time.hour = (NSInteger)hour;
    time.minute = (NSInteger)minute;
    if (weekday) time.weekday = (NSInteger)weekday;
    // Weekday 0 is a daily trigger: weekday stays undefined.
    UNCalendarNotificationTrigger *trigger =
        [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:time repeats:YES];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = title;
    content.body = body;
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:planIDs[slot]
        content:content trigger:trigger];
    planSubmitting[slot] = YES;
    planCancelled[slot] = NO;
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request
        withCompletionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                planSubmitting[slot] = NO;
                if (!planDesiredEnabled[slot] || (status != 2 && status != 3)) {
                    removePlan(slot);
                    planStatus[slot] = 0;
                } else if (planCancelled[slot] ||
                           !samePlan(slot, weekday, hour, minute, title, body)) {
                    submitPlan(slot);
                    return;
                } else {
                    // A failed replacement may leave the old request pending.
                    if (error) removePlan(slot);
                    planStatus[slot] = error ? -1 : 2;
                }
                [NSNotificationCenter.defaultCenter postNotificationName:@"ClotPlanChanged" object:nil];
            });
        }];
}

// enabled=0 cancels the slot even without permission. An enabled request is
// ignored unless authorized and carries non-empty Blood-supplied title/body.
// Same tuple while accepted/failed/submitting dedups only when status > 0.
void clot_plan_set(int64_t slot, bool enabled, int64_t weekday, int64_t hour, int64_t minute,
                   NSString *title, NSString *body) {
    if (!validPlanSlot(slot)) return;
    if (!enabled) {
        if (planSubmitting[slot]) planCancelled[slot] = YES;
        planDesiredEnabled[slot] = NO;
        planStatus[slot] = 0;
        removePlan(slot);
        return;
    }
    if (!validPlanFields(weekday, hour, minute)) return;
    if (!title || !body || title.length == 0 || body.length == 0) return;
    if (status != 2 && status != 3) return;
    if (samePlan(slot, weekday, hour, minute, title, body) && planStatus[slot] > 0) return;
    planDesiredEnabled[slot] = YES;
    planDesiredWeekday[slot] = weekday;
    planDesiredHour[slot] = hour;
    planDesiredMinute[slot] = minute;
    planDesiredTitle[slot] = title;
    planDesiredBody[slot] = body;
    planStatus[slot] = 1;
    if (!planSubmitting[slot]) submitPlan(slot);
}

// Read-only static status: 0 off, 1 submitting, 2 accepted, -1 failed or bad slot.
int64_t clot_plan_status(int64_t slot) {
    if (!validPlanSlot(slot)) return -1;
    return planStatus[slot];
}

// Read-only countdown for an already accepted target-specific reminder. It
// never contacts the notification center, requests permission or alters state.
// Weekday 0 repeats daily, 1..7 is one weekday, 8 repeats Monday-Friday and 9
// repeats Saturday-Sunday. Returns full floor minutes in 1..10080, or -1 when
// the tuple is not an accepted target-specific reminder, its next local
// occurrence is ambiguous, nonexistent or unavailable, the interval crosses a
// time-zone transition, or less than one full minute remains.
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
    if (weekdayInSchedule(weekday, nowParts.weekday) && nowMinuteOfDay == minute) return -1;

    // Find the nearest matching local day. Skip today once its time has
    // passed; wrapping across Sunday uses Foundation weekday 1..7 the same way
    // for single weekdays and both groups.
    NSInteger daysAhead = -1;
    for (NSInteger ahead = 0; ahead <= 7; ahead++) {
        NSInteger day = ((nowParts.weekday - 1 + ahead) % 7) + 1;
        if (!weekdayInSchedule(weekday, day)) continue;
        if (ahead == 0 && nowMinuteOfDay > minute) continue;
        daysAhead = ahead;
        break;
    }
    if (daysAhead < 0) return -1;

    NSDate *dayStart = [calendar startOfDayForDate:now];
    if (!dayStart) return -1;
    NSDate *candidateDay = [calendar dateByAddingUnit:NSCalendarUnitDay value:daysAhead
        toDate:dayStart options:0];
    if (!candidateDay) return -1;
    NSDateComponents *dayParts = [calendar components:
        NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
        NSCalendarUnitWeekday fromDate:candidateDay];
    if (!dayParts) return -1;
    if (!weekdayInSchedule(weekday, dayParts.weekday)) return -1;

    NSDateComponents *parts = [NSDateComponents new];
    parts.year = dayParts.year;
    parts.month = dayParts.month;
    parts.day = dayParts.day;
    parts.hour = hour;
    parts.minute = targetMinute;
    parts.second = 0;
    if (weekday != 0) parts.weekday = dayParts.weekday;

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
