// Compile the bridge against an in-memory center. This executable must never
// obtain the process notification center, prompt the user or post a real alert.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>
#include <assert.h>

static NSUInteger prompts, deliveries;
static void (^answer)(BOOL, NSError *);
static void (^settingsReply)(UNNotificationSettings *);
static NSMutableArray *fakeDailyRequests, *fakeDailyCompletions;
static NSArray<NSString *> *fakeLastRemovedIdentifiers;
static NSMutableArray *fakePlanRequests, *fakePlanCompletions, *fakePlanCompletionIDs;
static NSMutableArray *fakeRemovedIDs;
static NSUInteger fakeRemoveCalls;

static BOOL isReminderIdentifier(NSString *identifier) {
    return [identifier isEqual:@"clot.daily"] ||
           [identifier isEqual:@"clot.daily.sun"] ||
           [identifier isEqual:@"clot.daily.mon"] ||
           [identifier isEqual:@"clot.daily.tue"] ||
           [identifier isEqual:@"clot.daily.wed"] ||
           [identifier isEqual:@"clot.daily.thu"] ||
           [identifier isEqual:@"clot.daily.fri"] ||
           [identifier isEqual:@"clot.daily.sat"];
}

@interface TestNotificationCenter : NSObject
@property (weak) id delegate;
@property UNAuthorizationStatus authorizationStatus;
@property UNNotificationSetting alertSetting;
@end

@implementation TestNotificationCenter
+ (instancetype)currentNotificationCenter {
    static TestNotificationCenter *instance;
    if (!instance) {
        instance = [TestNotificationCenter new];
        fakeDailyRequests = [NSMutableArray new];
        fakeDailyCompletions = [NSMutableArray new];
        fakePlanRequests = [NSMutableArray new];
        fakePlanCompletions = [NSMutableArray new];
        fakePlanCompletionIDs = [NSMutableArray new];
        fakeRemovedIDs = [NSMutableArray new];
    }
    return instance;
}
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)options
                     completionHandler:(void (^)(BOOL, NSError *))completion {
    assert(options == UNAuthorizationOptionAlert);
    prompts++;
    answer = completion;
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *))completion {
    settingsReply = completion;
}
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *))completion {
    assert(!request.content.sound);
    if (isReminderIdentifier(request.identifier)) {
        assert([request.trigger isKindOfClass:UNCalendarNotificationTrigger.class]);
        UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
        assert(trigger.repeats);
        NSDateComponents *parts = trigger.dateComponents;
        assert(parts.hour >= 0 && parts.hour < 24);
        assert(parts.minute >= 0 && parts.minute < 60 && parts.minute % 5 == 0);
        assert(!parts.timeZone && parts.second == NSDateComponentUndefined);
        assert(parts.day == NSDateComponentUndefined && parts.month == NSDateComponentUndefined);
        assert(parts.year == NSDateComponentUndefined);
        assert(parts.weekday == NSDateComponentUndefined || (parts.weekday >= 1 && parts.weekday <= 7));
        assert([request.content.title isEqual:@"Review your charge limit"]);
        NSString *body = request.content.body;
        assert([body isEqual:@"Open Clot to check your saved limit and decide whether to change it."] ||
               [body isEqual:@"Planned limit: 80%. Open Clot to review it. No limit was changed."] ||
               [body isEqual:@"Planned limit: 85%. Open Clot to review it. No limit was changed."] ||
               [body isEqual:@"Planned limit: 90%. Open Clot to review it. No limit was changed."] ||
               [body isEqual:@"Planned limit: 95%. Open Clot to review it. No limit was changed."]);
        [fakeDailyRequests addObject:request];
        [fakeDailyCompletions addObject:[completion copy]];
        return;
    }
    if ([request.identifier hasPrefix:@"clot.plan."]) {
        assert([request.identifier isEqual:@"clot.plan.1"] ||
               [request.identifier isEqual:@"clot.plan.2"] ||
               [request.identifier isEqual:@"clot.plan.3"]);
        assert([request.content.title length] > 0 && [request.content.body length] > 0);
        assert([request.content.body hasPrefix:@"Manual reminder:"]);
        assert([request.trigger isKindOfClass:UNCalendarNotificationTrigger.class]);
        UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
        assert(trigger.repeats);
        NSDateComponents *parts = trigger.dateComponents;
        assert(parts.hour >= 0 && parts.hour < 24);
        assert(parts.minute >= 0 && parts.minute < 60);
        assert(!parts.timeZone && parts.second == NSDateComponentUndefined);
        assert(parts.day == NSDateComponentUndefined && parts.month == NSDateComponentUndefined);
        assert(parts.year == NSDateComponentUndefined);
        assert(parts.weekday == NSDateComponentUndefined || (parts.weekday >= 1 && parts.weekday <= 7));
        [fakePlanRequests addObject:request];
        [fakePlanCompletions addObject:[completion copy]];
        [fakePlanCompletionIDs addObject:request.identifier];
        return;
    }
    assert(!request.trigger);
    assert([request.identifier isEqual:@"clot.low"]);
    assert([request.content.title isEqual:@"Low battery"]);
    assert([request.content.body isEqual:@"20% remaining."]);
    deliveries++;
    completion(nil);
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers {
    fakeRemoveCalls++;
    if (identifiers.count == 1) {
        assert(identifiers.count == 1);
        NSString *identifier = identifiers.firstObject;
        assert([identifier isEqual:@"clot.daily"] || [identifier isEqual:@"clot.plan.1"] ||
               [identifier isEqual:@"clot.plan.2"] || [identifier isEqual:@"clot.plan.3"]);
        [fakeRemovedIDs addObject:identifier];
        return;
    }
    assert(identifiers.count > 0);
    for (NSString *identifier in identifiers) {
        assert(isReminderIdentifier(identifier));
    }
    assert([identifiers containsObject:@"clot.daily"]);
    fakeLastRemovedIdentifiers = [identifiers copy];
    [fakeRemovedIDs addObject:@"clot.daily"];
}
@end

#define UNUserNotificationCenter TestNotificationCenter
#include "notifications.m"
#undef UNUserNotificationCenter

static void drain(void) {
    __block BOOL finished = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ finished = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
    while (!finished && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
    assert(finished);
}

static void fakeReleaseDaily(NSError *error) {
    assert(fakeDailyCompletions.count > 0);
    void (^completion)(NSError *) = (void (^)(NSError *))fakeDailyCompletions.firstObject;
    [fakeDailyCompletions removeObjectAtIndex:0];
    completion(error);
}

static void fakeExpectRequest(NSString *identifier, NSInteger minutes, NSInteger weekday,
                               NSInteger target, NSUInteger total) {
    assert(fakeDailyRequests.count == total);
    UNNotificationRequest *request = fakeDailyRequests.lastObject;
    assert([request.identifier isEqual:identifier]);
    UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
    assert(trigger.repeats);
    NSDateComponents *parts = trigger.dateComponents;
    assert(parts.hour == minutes / 60 && parts.minute == minutes % 60);
    assert(!parts.timeZone && parts.day == NSDateComponentUndefined && parts.month == NSDateComponentUndefined);
    assert(parts.year == NSDateComponentUndefined && parts.second == NSDateComponentUndefined);
    if (weekday == 0) assert(parts.weekday == NSDateComponentUndefined);
    else assert(parts.weekday == weekday);
    assert([request.content.title isEqual:@"Review your charge limit"]);
    if (target == 0) {
        assert([request.content.body isEqual:@"Open Clot to check your saved limit and decide whether to change it."]);
    } else {
        assert(target == 80 || target == 85 || target == 90 || target == 95);
        NSString *expected = [NSString stringWithFormat:
            @"Planned limit: %ld%%. Open Clot to review it. No limit was changed.", (long)target];
        assert([request.content.body isEqual:expected]);
    }
}

static void fakeExpectDaily(NSInteger minutes, NSInteger weekday, NSInteger target, NSUInteger total) {
    fakeExpectRequest(@"clot.daily", minutes, weekday, target, total);
}

static NSString *fakeWeekdayIdentifier(NSInteger weekday) {
    switch (weekday) {
        case 1: return @"clot.daily.sun";
        case 2: return @"clot.daily.mon";
        case 3: return @"clot.daily.tue";
        case 4: return @"clot.daily.wed";
        case 5: return @"clot.daily.thu";
        case 6: return @"clot.daily.fri";
        case 7: return @"clot.daily.sat";
        default: return @"clot.daily";
    }
}

static void fakeExpectRemovalClearedAll(NSUInteger before) {
    assert(fakeRemoveCalls > before);
    assert(fakeLastRemovedIdentifiers.count == 8);
    for (NSString *identifier in @[@"clot.daily", @"clot.daily.sun", @"clot.daily.mon",
            @"clot.daily.tue", @"clot.daily.wed", @"clot.daily.thu", @"clot.daily.fri",
            @"clot.daily.sat"]) {
        assert([fakeLastRemovedIdentifiers containsObject:identifier]);
    }
}

static void acceptReminder(int64_t minute, int64_t weekday, int64_t target) {
    NSInteger planWeekdays[5] = {0, 0, 0, 0, 0};
    NSUInteger count = 1;
    if (weekday == 8) {
        count = 5;
        NSInteger days[5] = {2, 3, 4, 5, 6};
        for (NSUInteger i = 0; i < count; i++) planWeekdays[i] = days[i];
    } else if (weekday == 9) {
        count = 2;
        planWeekdays[0] = 1;
        planWeekdays[1] = 7;
    } else {
        planWeekdays[0] = weekday;
    }
    NSUInteger requested = fakeDailyRequests.count;
    clot_reminder_set(minute, weekday, target);
    for (NSUInteger i = 0; i < count; i++) {
        assert(clot_reminder_status() == 1);
        requested += 1;
        NSString *identifier = (weekday == 8 || weekday == 9) ? fakeWeekdayIdentifier(planWeekdays[i]) : @"clot.daily";
        fakeExpectRequest(identifier, minute, planWeekdays[i], target, requested);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
    }
    assert(clot_reminder_status() == 2);
    assert(fakeDailyCompletions.count == 0);
}

static NSString *planID(NSInteger slot) {
    assert(slot >= 0 && slot < 3);
    return [NSString stringWithFormat:@"clot.plan.%ld", (long)(slot + 1)];
}

static void fakeReleasePlan(NSString *identifier, NSError *error) {
    NSUInteger index = [fakePlanCompletionIDs indexOfObject:identifier];
    assert(index != NSNotFound);
    void (^completion)(NSError *) = (void (^)(NSError *))fakePlanCompletions[index];
    [fakePlanCompletions removeObjectAtIndex:index];
    [fakePlanCompletionIDs removeObjectAtIndex:index];
    completion(error);
}

static void fakeExpectPlan(NSString *identifier, NSInteger hour, NSInteger minute, NSInteger weekday,
                           NSString *title, NSString *body, NSUInteger total) {
    assert(fakePlanRequests.count == total);
    UNNotificationRequest *request = fakePlanRequests.lastObject;
    assert([request.identifier isEqualToString:identifier]);
    UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
    assert(trigger.repeats);
    NSDateComponents *parts = trigger.dateComponents;
    assert(parts.hour == hour && parts.minute == minute);
    assert(!parts.timeZone && parts.second == NSDateComponentUndefined);
    assert(parts.day == NSDateComponentUndefined && parts.month == NSDateComponentUndefined &&
           parts.year == NSDateComponentUndefined);
    if (weekday == 0) assert(parts.weekday == NSDateComponentUndefined);
    else assert(parts.weekday == weekday);
    assert([request.content.title isEqualToString:title]);
    assert([request.content.body isEqualToString:body]);
}

static void acceptPlan(NSInteger slot, NSInteger hour, NSInteger minute, NSInteger weekday,
                       NSString *title, NSString *body) {
    NSUInteger total = fakePlanRequests.count + 1;
    clot_plan_set(slot, true, weekday, hour, minute, title, body);
    assert(clot_plan_status(slot) == 1);
    fakeExpectPlan(planID(slot), hour, minute, weekday, title, body, total);
    assert([fakePlanCompletionIDs containsObject:planID(slot)]);
    fakeReleasePlan(planID(slot), nil);
    drain();
    assert(clot_plan_status(slot) == 2);
    assert(![fakePlanCompletionIDs containsObject:planID(slot)]);
}

static NSDate *countdownDate(NSTimeZone *zone, NSInteger year, NSInteger month, NSInteger day,
                             NSInteger hour, NSInteger minute, NSInteger second) {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = zone;
    NSDateComponents *parts = [NSDateComponents new];
    parts.year = year;
    parts.month = month;
    parts.day = day;
    parts.hour = hour;
    parts.minute = minute;
    parts.second = second;
    NSDate *date = [calendar dateFromComponents:parts];
    assert(date != nil);
    return date;
}

// Every countdown query must leave notification-center calls and reminder
// state untouched.
static void expectMinutesLeft(NSTimeZone *zone, NSDate *now,
                              int64_t minute, int64_t weekday, int64_t target,
                              int64_t expected) {
    NSUInteger adds = fakeDailyRequests.count;
    NSUInteger pending = fakeDailyCompletions.count;
    NSUInteger removes = fakeRemoveCalls;
    NSUInteger oldPrompts = prompts;
    NSUInteger oldDeliveries = deliveries;
    int64_t oldStatus = clot_reminder_status();
    int64_t oldMinute = desiredMinute;
    int64_t oldWeekday = desiredWeekday;
    int64_t oldTarget = desiredTarget;
    BOOL oldSubmitting = submitting;
    BOOL oldCancelled = cancelledDuringAdd;
    NSInteger oldAuthorization = status;
    int64_t got = reminderMinutesLeft(minute, weekday, target, now, zone);
    assert(got == expected);
    assert(fakeDailyRequests.count == adds);
    assert(fakeDailyCompletions.count == pending);
    assert(fakeRemoveCalls == removes);
    assert(prompts == oldPrompts && deliveries == oldDeliveries);
    assert(clot_reminder_status() == oldStatus && dailyStatus == oldStatus);
    assert(desiredMinute == oldMinute && desiredWeekday == oldWeekday && desiredTarget == oldTarget);
    assert(submitting == oldSubmitting && cancelledDuringAdd == oldCancelled);
    assert(status == oldAuthorization);
}

static void countdownTests(void) {
    NSTimeZone *utc = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSTimeZone *ny = [NSTimeZone timeZoneWithName:@"America/New_York"];
    NSTimeZone *tokyo = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
    TestNotificationCenter *fake = TestNotificationCenter.currentNotificationCenter;
    assert(utc != nil && ny != nil && tokyo != nil);

    fake.authorizationStatus = UNAuthorizationStatusAuthorized;
    fake.alertSetting = UNNotificationSettingEnabled;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 2);
    NSUInteger baselinePrompts = prompts;
    NSUInteger baselineDeliveries = deliveries;

    NSDate *monNine = countdownDate(utc, 2026, 12, 28, 9, 0, 0);
    acceptReminder(600, 2, 85);

    // Valid tuple and read-only rejection of invalid or mismatched inputs.
    expectMinutesLeft(utc, monNine, 600, 2, 85, 60);
    expectMinutesLeft(utc, monNine, 600, 2, 80, -1);
    expectMinutesLeft(utc, monNine, 600, 3, 85, -1);
    expectMinutesLeft(utc, monNine, 605, 2, 85, -1);
    expectMinutesLeft(utc, monNine, 600, 2, 0, -1);
    for (NSNumber *bad in @[@(-2), @(-1), @1, @4, @1436, @1439, @1440, @2000])
        expectMinutesLeft(utc, monNine, bad.longLongValue, 2, 85, -1);
    for (NSNumber *bad in @[@(-2), @(-1), @10, @11, @100])
        expectMinutesLeft(utc, monNine, 600, bad.longLongValue, 85, -1);
    for (NSNumber *bad in @[@(-95), @(-1), @1, @75, @79, @84, @86, @89, @91, @94, @96, @100, @160])
        expectMinutesLeft(utc, monNine, 600, 2, bad.longLongValue, -1);

    // Accepted generic reminders and disabled reminders never have a countdown.
    acceptReminder(600, 2, 0);
    expectMinutesLeft(utc, monNine, 600, 2, 0, -1);
    expectMinutesLeft(utc, monNine, 600, 2, 85, -1);
    clot_reminder_set(-1, 0, 0);
    assert(clot_reminder_status() == 0);
    expectMinutesLeft(utc, monNine, -1, 0, 0, -1);
    expectMinutesLeft(utc, monNine, 600, 2, 85, -1);

    // Authorization status 3 (provisional/alerts off) is accepted; others are not.
    acceptReminder(600, 2, 85);
    fake.alertSetting = UNNotificationSettingDisabled;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 3);
    expectMinutesLeft(utc, monNine, 600, 2, 85, 60);
    fake.authorizationStatus = UNAuthorizationStatusDenied;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 1);
    expectMinutesLeft(utc, monNine, 600, 2, 85, -1);
    fake.authorizationStatus = UNAuthorizationStatusNotDetermined;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 0);
    expectMinutesLeft(utc, monNine, 600, 2, 85, -1);
    fake.authorizationStatus = (UNAuthorizationStatus)99;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == -2);
    expectMinutesLeft(utc, monNine, 600, 2, 85, -1);
    fake.authorizationStatus = UNAuthorizationStatusAuthorized;
    fake.alertSetting = UNNotificationSettingEnabled;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 2);

    // In-flight and failed submissions return -1 without extra center calls.
    acceptReminder(600, 0, 85);
    NSUInteger addsBefore = fakeDailyRequests.count;
    clot_reminder_set(605, 0, 85);
    assert(clot_reminder_status() == 1 && submitting);
    assert(fakeDailyRequests.count == addsBefore + 1);
    fakeExpectDaily(605, 0, 85, addsBefore + 1);
    NSUInteger inFlightRemoves = fakeRemoveCalls;
    expectMinutesLeft(utc, monNine, 605, 0, 85, -1);
    expectMinutesLeft(utc, monNine, 600, 0, 85, -1);
    assert(fakeRemoveCalls == inFlightRemoves && fakeDailyCompletions.count == 1);
    fakeReleaseDaily(nil);
    drain();
    assert(clot_reminder_status() == 2);
    expectMinutesLeft(utc, monNine, 605, 0, 85, 65);
    clot_reminder_set(610, 0, 85);
    assert(clot_reminder_status() == 1 && submitting);
    fakeExpectDaily(610, 0, 85, addsBefore + 2);
    fakeReleaseDaily([NSError errorWithDomain:@"clot.test" code:1 userInfo:nil]);
    drain();
    assert(clot_reminder_status() == -1);
    expectMinutesLeft(utc, monNine, 610, 0, 85, -1);
    acceptReminder(600, 0, 85);
    expectMinutesLeft(utc, monNine, 600, 0, 85, 60);

    // Daily floor, sub-minute, current-minute and next-day behavior.
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 59, 0), 600, 0, 85, 1);
    expectMinutesLeft(utc, [countdownDate(utc, 2026, 12, 28, 9, 59, 0)
        dateByAddingTimeInterval:0.5], 600, 0, 85, -1);
    expectMinutesLeft(utc, [countdownDate(utc, 2026, 12, 28, 9, 58, 59)
        dateByAddingTimeInterval:0.5], 600, 0, 85, 1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 59, 59), 600, 0, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 0, 0), 600, 0, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 0, 45), 600, 0, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 1, 0), 600, 0, 85, 1439);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 1, 30), 600, 0, 85, 1438);

    // Weekly weekday matching, current minute only on the scheduled day.
    acceptReminder(600, 2, 85);
    expectMinutesLeft(utc, monNine, 600, 2, 85, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 59, 0), 600, 2, 85, 1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 59, 30), 600, 2, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 0, 0), 600, 2, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 0, 30), 600, 2, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 1, 0), 600, 2, 85, 10079);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 29, 10, 0, 0), 600, 2, 85, 8640);

    // Date boundaries: year, leap day and non-leap day.
    acceptReminder(0, 0, 80);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 31, 23, 30, 0), 0, 0, 80, 30);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 31, 23, 59, 0), 0, 0, 80, 1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 31, 23, 59, 30), 0, 0, 80, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2027, 1, 1, 0, 0, 0), 0, 0, 80, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2027, 1, 1, 0, 1, 0), 0, 0, 80, 1439);
    expectMinutesLeft(utc, countdownDate(utc, 2028, 2, 28, 23, 0, 0), 0, 0, 80, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2028, 2, 29, 23, 59, 0), 0, 0, 80, 1);
    expectMinutesLeft(utc, countdownDate(utc, 2027, 2, 28, 23, 0, 0), 0, 0, 80, 60);
    acceptReminder(0, 1, 95);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 23, 45, 0), 0, 1, 95, 15);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 23, 59, 0), 0, 1, 95, 1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 0, 0, 0), 0, 1, 95, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 0, 1, 0), 0, 1, 95, 10079);
    expectMinutesLeft(utc, countdownDate(utc, 2022, 12, 31, 23, 30, 0), 0, 1, 95, 30);

    // Injected zone changes local interpretation of the same instant.
    acceptReminder(540, 0, 85);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 0, 0, 0), 540, 0, 85, 540);
    expectMinutesLeft(tokyo, countdownDate(utc, 2026, 12, 28, 0, 0, 0), 540, 0, 85, -1);
    expectMinutesLeft(tokyo, countdownDate(utc, 2026, 12, 27, 23, 0, 0), 540, 0, 85, 60);

    // Spring forward: nonexistent times, transition crossing and post-DST.
    acceptReminder(150, 1, 90);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 7, 12, 0, 0), 150, 1, 90, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 8, 1, 0, 0), 150, 1, 90, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 8, 3, 0, 0), 150, 1, 90, 10050);
    acceptReminder(540, 1, 85);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 7, 12, 0, 0), 540, 1, 85, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 8, 8, 30, 0), 540, 1, 85, 30);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 8, 10, 0, 0), 540, 1, 85, 10020);
    acceptReminder(90, 1, 80);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 7, 23, 30, 0), 90, 1, 80, 120);

    // Fall back: ambiguous times, transition crossing, post-DST and a valid
    // occurrence just before the transition.
    acceptReminder(90, 1, 95);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 10, 31, 12, 0, 0), 90, 1, 95, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 11, 1, 0, 30, 0), 90, 1, 95, -1);
    expectMinutesLeft(ny, countdownDate(utc, 2026, 11, 1, 6, 30, 0), 90, 1, 95, -1);
    expectMinutesLeft(ny, countdownDate(utc, 2026, 11, 1, 6, 45, 0), 90, 1, 95, 10065);
    acceptReminder(150, 0, 80);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 11, 1, 0, 30, 0), 150, 0, 80, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 11, 1, 3, 0, 0), 150, 0, 80, 1410);
    acceptReminder(30, 1, 80);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 10, 31, 23, 30, 0), 30, 1, 80, 60);
    acceptReminder(540, 0, 85);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 10, 31, 12, 0, 0), 540, 0, 85, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 11, 1, 10, 0, 0), 540, 0, 85, 1380);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 7, 12, 0, 0), 540, 0, 85, -1);
    expectMinutesLeft(ny, countdownDate(ny, 2026, 3, 8, 10, 0, 0), 540, 0, 85, 1380);

    // Grouped schedules: next matching day, current-minute rules and Sunday wrap.
    acceptReminder(600, 8, 85);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 0, 0), 600, 8, 85, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 9, 59, 30), 600, 8, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 0, 0), 600, 8, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 10, 1, 0), 600, 8, 85, 1439);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 25, 9, 0, 0), 600, 8, 85, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 25, 10, 1, 0), 600, 8, 85, 4319);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 12, 0, 0), 600, 8, 85, 2760);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 10, 0, 0), 600, 8, 85, 2880);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 23, 0, 0), 600, 8, 85, 660);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 9, 0, 0), 600, 8, 85, 1500);
    expectMinutesLeft(utc, monNine, 600, 8, 0, -1);
    expectMinutesLeft(utc, monNine, 600, 9, 85, -1);
    acceptReminder(600, 8, 0);
    expectMinutesLeft(utc, monNine, 600, 8, 0, -1);
    acceptReminder(600, 9, 85);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 9, 0, 0), 600, 9, 85, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 9, 59, 30), 600, 9, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 10, 0, 0), 600, 9, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 26, 10, 1, 0), 600, 9, 85, 1439);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 9, 0, 0), 600, 9, 85, 60);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 10, 0, 0), 600, 9, 85, -1);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 27, 10, 1, 0), 600, 9, 85, 8639);
    expectMinutesLeft(utc, countdownDate(utc, 2026, 12, 28, 12, 0, 0), 600, 9, 85, 7080);
    expectMinutesLeft(utc, countdownDate(utc, 2027, 1, 1, 23, 0, 0), 600, 9, 85, 660);
    expectMinutesLeft(utc, monNine, 600, 8, 85, -1);
    expectMinutesLeft(utc, monNine, 600, 0, 85, -1);

    expectMinutesLeft(utc, nil, 540, 0, 85, -1);
    expectMinutesLeft(nil, monNine, 540, 0, 85, -1);
    assert(clot_reminder_minutes_left(-1, 0, 0) == -1);
    assert(prompts == baselinePrompts && deliveries == baselineDeliveries);
    assert(fakeDailyCompletions.count == 0);
    clot_reminder_set(-1, 0, 0);
    assert(clot_reminder_status() == 0);
}

static NSUInteger removedCount(NSString *identifier) {
    NSUInteger count = 0;
    for (NSString *value in fakeRemovedIDs) {
        if ([value isEqualToString:identifier]) count++;
    }
    return count;
}

// Offline bridge coverage for the three planner slots. Every call goes to the
// in-memory TestNotificationCenter; no real notification API is touched.
static void planTests(void) {
    TestNotificationCenter *fake = TestNotificationCenter.currentNotificationCenter;
    fake.authorizationStatus = UNAuthorizationStatusAuthorized;
    fake.alertSetting = UNNotificationSettingEnabled;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 2);
    NSUInteger basePrompts = prompts, baseDeliveries = deliveries;

    NSString *tConnect = @"Connect power";
    NSString *bConnect = @"Manual reminder: connect your Mac to power. Clot did not change charging.";
    NSString *tDisconnect = @"Disconnect power";
    NSString *bDisconnect = @"Manual reminder: disconnect your Mac from power. Clot did not change charging.";
    NSString *tTopUp = @"Top Up in macOS";
    NSString *bTopUp = @"Manual reminder: check Top Up in macOS. Clot did not open Settings or change charging.";
    NSString *tGoal = @"Check goal";
    NSString *bGoal = @"Manual reminder: check your charge goal in Clot. No limit was changed.";

    assert(clot_plan_status(-1) == -1);
    assert(clot_plan_status(3) == -1);
    assert(clot_plan_status(INT64_MAX) == -1);
    for (NSInteger slot = 0; slot < 3; slot++) {
        assert(clot_plan_status(slot) == 0);
    }

    // Invalid slots, fields and copy are ignored without removing or queueing.
    NSUInteger adds = fakePlanRequests.count;
    NSUInteger removes = fakeRemoveCalls;
    clot_plan_set(-1, false, 0, 0, 0, nil, nil);
    clot_plan_set(3, false, 0, 0, 0, nil, nil);
    clot_plan_set(-1, true, 0, 8, 0, tConnect, bConnect);
    clot_plan_set(3, true, 0, 8, 0, tConnect, bConnect);
    for (NSNumber *bad in @[@(-1), @8, @9, @99]) {
        clot_plan_set(0, true, bad.longLongValue, 8, 0, tConnect, bConnect);
    }
    for (NSNumber *bad in @[@(-1), @24, @25, @48]) {
        clot_plan_set(0, true, 0, bad.longLongValue, 0, tConnect, bConnect);
    }
    for (NSNumber *bad in @[@(-1), @60, @61, @120]) {
        clot_plan_set(0, true, 0, 8, bad.longLongValue, tConnect, bConnect);
    }
    clot_plan_set(0, true, 0, 8, 0, nil, bConnect);
    clot_plan_set(0, true, 0, 8, 0, tConnect, nil);
    clot_plan_set(0, true, 0, 8, 0, @"", bConnect);
    clot_plan_set(0, true, 0, 8, 0, tConnect, @"");
    assert(clot_plan_status(0) == 0 && clot_plan_status(1) == 0 && clot_plan_status(2) == 0);
    assert(fakePlanRequests.count == adds && fakePlanCompletions.count == 0);
    assert(fakeRemoveCalls == removes);

    // Daily, weekly Sunday/Saturday and every action; midnight and 23:59 are valid.
    acceptPlan(0, 7, 30, 0, tConnect, bConnect);
    adds = fakePlanRequests.count;
    clot_plan_set(0, true, 0, 7, 30, tConnect, bConnect);
    assert(clot_plan_status(0) == 2);
    assert(fakePlanRequests.count == adds && fakePlanCompletions.count == 0);
    acceptPlan(0, 7, 31, 0, tConnect, bConnect);
    acceptPlan(0, 7, 31, 1, tDisconnect, bDisconnect);
    acceptPlan(0, 0, 0, 7, tTopUp, bTopUp);
    acceptPlan(0, 23, 59, 0, tGoal, bGoal);

    // Slots are independent and carry dedicated identifiers.
    acceptPlan(1, 12, 30, 0, tTopUp, bTopUp);
    acceptPlan(2, 22, 55, 1, tGoal, bGoal);
    adds = fakePlanRequests.count;
    clot_plan_set(1, true, 0, 12, 30, tTopUp, bTopUp);
    assert(clot_plan_status(0) == 2 && clot_plan_status(1) == 2 && clot_plan_status(2) == 2);
    assert(fakePlanRequests.count == adds && fakePlanCompletions.count == 0);

    // Legacy daily reminder remains operational and untouched by planner slots.
    NSUInteger legacyAdds = fakeDailyRequests.count;
    acceptReminder(600, 2, 85);
    assert(clot_reminder_status() == 2);
    assert(fakeDailyRequests.count == legacyAdds + 1);
    assert([((UNNotificationRequest *)fakeDailyRequests.lastObject).identifier isEqual:@"clot.daily"]);
    assert(fakePlanRequests.count == adds);
    assert(clot_plan_status(0) == 2 && clot_plan_status(1) == 2 && clot_plan_status(2) == 2);
    clot_reminder_set(-1, 0, 0);
    drain();
    assert(clot_reminder_status() == 0);
    assert([fakeRemovedIDs.lastObject isEqual:@"clot.daily"]);
    assert(fakePlanRequests.count == adds);
    assert(clot_plan_status(0) == 2 && clot_plan_status(1) == 2 && clot_plan_status(2) == 2);

    // Dynamically created copy from Blood is retained across the async completion.
    adds = fakePlanRequests.count;
    @autoreleasepool {
        NSString *dynamicTitle = [NSString stringWithFormat:@"Connect %@", @"power"];
        NSString *dynamicBody = [NSString stringWithFormat:@"Manual reminder: %@",
            @"connect your Mac to power. Clot did not change charging."];
        clot_plan_set(1, true, 0, 4, 0, dynamicTitle, dynamicBody);
    }
    assert(clot_plan_status(1) == 1);
    fakeExpectPlan(planID(1), 4, 0, 0, tConnect, bConnect, adds + 1);
    fakeReleasePlan(planID(1), nil);
    drain();
    assert(clot_plan_status(1) == 2 && fakePlanCompletions.count == 0);

    // Edits while a slot add is in flight coalesce to the latest tuple.
    adds = fakePlanRequests.count;
    clot_plan_set(0, true, 0, 6, 0, tGoal, bGoal);
    assert(clot_plan_status(0) == 1);
    fakeExpectPlan(planID(0), 6, 0, 0, tGoal, bGoal, adds + 1);
    clot_plan_set(0, true, 0, 6, 5, tConnect, bConnect);
    clot_plan_set(0, true, 0, 6, 10, tGoal, bGoal);
    assert(clot_plan_status(0) == 1 && fakePlanRequests.count == adds + 1);
    assert(fakePlanCompletions.count == 1);
    fakeReleasePlan(planID(0), nil);
    drain();
    assert(clot_plan_status(0) == 1 && fakePlanRequests.count == adds + 2);
    fakeExpectPlan(planID(0), 6, 10, 0, tGoal, bGoal, adds + 2);
    assert(fakePlanCompletions.count == 1);
    fakeReleasePlan(planID(0), nil);
    drain();
    assert(clot_plan_status(0) == 2 && fakePlanCompletions.count == 0);

    // Disabling while an add is in flight removes it and ignores its late completion.
    adds = fakePlanRequests.count;
    NSUInteger cancelsBefore = removedCount(planID(1));
    clot_plan_set(1, true, 0, 5, 0, tConnect, bConnect);
    assert(clot_plan_status(1) == 1);
    fakeExpectPlan(planID(1), 5, 0, 0, tConnect, bConnect, adds + 1);
    clot_plan_set(1, false, 0, 0, 0, nil, nil);
    assert(clot_plan_status(1) == 0);
    assert(removedCount(planID(1)) == cancelsBefore + 1);
    fakeReleasePlan(planID(1), nil);
    drain();
    assert(clot_plan_status(1) == 0 && fakePlanRequests.count == adds + 1);
    assert(fakePlanCompletions.count == 0);

    // Off/on while the old add is still in flight resubmits the latest tuple.
    adds = fakePlanRequests.count;
    clot_plan_set(1, true, 0, 5, 10, tConnect, bConnect);
    assert(clot_plan_status(1) == 1);
    fakeExpectPlan(planID(1), 5, 10, 0, tConnect, bConnect, adds + 1);
    clot_plan_set(1, false, 0, 0, 0, nil, nil);
    assert(clot_plan_status(1) == 0);
    clot_plan_set(1, true, 0, 5, 20, tGoal, bGoal);
    assert(clot_plan_status(1) == 1 && fakePlanRequests.count == adds + 1);
    fakeReleasePlan(planID(1), nil);
    drain();
    assert(clot_plan_status(1) == 1 && fakePlanRequests.count == adds + 2);
    fakeExpectPlan(planID(1), 5, 20, 0, tGoal, bGoal, adds + 2);
    assert(fakePlanCompletions.count == 1);
    fakeReleasePlan(planID(1), nil);
    drain();
    assert(clot_plan_status(1) == 2 && fakePlanCompletions.count == 0);

    // A failed replacement removes the pending request, reports failure and retries.
    adds = fakePlanRequests.count;
    NSUInteger failureRemoves = removedCount(planID(2));
    clot_plan_set(2, true, 1, 22, 56, tGoal, bGoal);
    assert(clot_plan_status(2) == 1);
    fakeExpectPlan(planID(2), 22, 56, 1, tGoal, bGoal, adds + 1);
    fakeReleasePlan(planID(2), [NSError errorWithDomain:@"clot.test" code:1 userInfo:nil]);
    drain();
    assert(clot_plan_status(2) == -1);
    assert(removedCount(planID(2)) == failureRemoves + 1);
    NSUInteger retryAdds = fakePlanRequests.count + 1;
    clot_plan_set(2, true, 1, 22, 56, tGoal, bGoal);
    assert(clot_plan_status(2) == 1 && fakePlanRequests.count == retryAdds);
    fakeExpectPlan(planID(2), 22, 56, 1, tGoal, bGoal, retryAdds);
    fakeReleasePlan(planID(2), nil);
    drain();
    assert(clot_plan_status(2) == 2 && fakePlanCompletions.count == 0);

    // Losing permission during an add discards the replacement and reports off.
    adds = fakePlanRequests.count;
    clot_plan_set(0, true, 0, 9, 0, tConnect, bConnect);
    assert(clot_plan_status(0) == 1);
    fakeExpectPlan(planID(0), 9, 0, 0, tConnect, bConnect, adds + 1);
    fake.authorizationStatus = UNAuthorizationStatusDenied;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 1);
    NSUInteger lossRemoves = removedCount(planID(0));
    fakeReleasePlan(planID(0), nil);
    drain();
    assert(clot_plan_status(0) == 0);
    assert(removedCount(planID(0)) == lossRemoves + 1);
    assert(fakePlanRequests.count == adds + 1 && fakePlanCompletions.count == 0);

    // Denied, not-determined and invalid authorization never queue enabled slots.
    adds = fakePlanRequests.count;
    clot_plan_set(0, true, 0, 10, 0, tConnect, bConnect);
    assert(clot_plan_status(0) == 0 && fakePlanRequests.count == adds);
    clot_plan_set(1, false, 0, 0, 0, nil, nil);
    assert(clot_plan_status(1) == 0);
    assert(removedCount(planID(1)) > cancelsBefore + 1);

    fake.authorizationStatus = UNAuthorizationStatusNotDetermined;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 0);
    clot_plan_set(0, true, 0, 10, 0, tConnect, bConnect);
    assert(clot_plan_status(0) == 0 && fakePlanRequests.count == adds);

    fake.authorizationStatus = (UNAuthorizationStatus)99;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == -2);
    clot_plan_set(0, true, 0, 10, 0, tConnect, bConnect);
    assert(clot_plan_status(0) == 0 && fakePlanRequests.count == adds);
    assert(fakePlanCompletions.count == 0);

    // Authorization status 3 (authorized, banners off) still schedules planner events.
    fake.authorizationStatus = UNAuthorizationStatusAuthorized;
    fake.alertSetting = UNNotificationSettingDisabled;
    clot_alert_check(false);
    settingsReply((id)fake);
    drain();
    assert(clot_alert_status() == 3);
    acceptPlan(0, 0, 0, 0, tConnect, bConnect);
    adds = fakePlanRequests.count;
    clot_plan_set(0, true, 0, 0, 0, tConnect, bConnect);
    assert(clot_plan_status(0) == 2 && fakePlanRequests.count == adds);
    clot_plan_set(0, false, 0, 0, 0, nil, nil);
    assert(clot_plan_status(0) == 0);

    assert(prompts == basePrompts && deliveries == baseDeliveries);
    assert(fakePlanCompletions.count == 0 && fakeDailyCompletions.count == 0);
}

int main(void) {
    @autoreleasepool {
        TestNotificationCenter *fake = TestNotificationCenter.currentNotificationCenter;
        clot_alert_check(false);
        assert(prompts == 0 && fake.delegate);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 0);
        clot_alert_check(false);
        void (^oldReply)(UNNotificationSettings *) = settingsReply;
        clot_alert_check(true);
        clot_alert_check(true);
        oldReply((id)fake);
        drain();
        assert(prompts == 1 && clot_alert_status() == -3);
        answer(NO, nil);
        drain();
        fake.authorizationStatus = UNAuthorizationStatusDenied;
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 1);
        clot_alert_send(@"clot.low", @"Low battery", @"20% remaining.");
        assert(deliveries == 0);
        fake.authorizationStatus = UNAuthorizationStatusAuthorized;
        fake.alertSetting = UNNotificationSettingEnabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 2);
        clot_alert_send(@"clot.low", @"Low battery", @"20% remaining.");
        assert(deliveries == 1 && prompts == 1);
        fake.alertSetting = UNNotificationSettingDisabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 3);

        NSUInteger basePrompts = prompts, baseDeliveries = deliveries;
        NSUInteger adds, removes;

        // Valid daily schedule under status 3: midnight, delayed completion, then duplicate.
        clot_reminder_set(0, 0, 0);
        assert(clot_reminder_status() == 1);
        fakeExpectDaily(0, 0, 0, 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        assert(clot_reminder_status() == 1);
        drain();
        assert(clot_reminder_status() == 2);
        clot_reminder_set(0, 0, 0);
        assert(clot_reminder_status() == 2);
        assert(fakeDailyRequests.count == 1 && fakeDailyCompletions.count == 0);

        // Cancel from scheduled.
        removes = fakeRemoveCalls;
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        drain();
        assert(fakeRemoveCalls > removes);

        // Valid schedule under status 2: 23:55 daily with the old review copy.
        fake.alertSetting = UNNotificationSettingEnabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 2);
        acceptReminder(1435, 0, 0);

        // Weekly Sunday trigger with a planned limit; the whole tuple dedups.
        acceptReminder(600, 1, 85);
        NSUInteger weeklyAdds = fakeDailyRequests.count;
        clot_reminder_set(600, 1, 85);
        assert(clot_reminder_status() == 2);
        assert(fakeDailyRequests.count == weeklyAdds && fakeDailyCompletions.count == 0);

        // Target-only edits keep the trigger and replace the copy.
        acceptReminder(600, 1, 80);
        acceptReminder(600, 1, 90);
        acceptReminder(600, 1, 95);
        acceptReminder(600, 1, 0);
        acceptReminder(600, 1, 85);

        // Weekday-only edits keep minute and target, covering Sunday..Saturday.
        for (NSInteger weekday = 2; weekday <= 7; weekday++)
            acceptReminder(600, weekday, 85);
        acceptReminder(600, 0, 85); // Back to daily; trigger.weekday is undefined again.

        // Grouped Weekdays/Weekends schedules expand into one request per day,
        // clear old identifiers across switches, and stay idempotent.
        removes = fakeRemoveCalls;
        acceptReminder(600, 8, 85);
        fakeExpectRemovalClearedAll(removes);
        NSUInteger groupAdds = fakeDailyRequests.count;
        clot_reminder_set(600, 8, 85);
        assert(clot_reminder_status() == 2);
        assert(fakeDailyRequests.count == groupAdds && fakeDailyCompletions.count == 0);
        assert(fakeRemoveCalls == removes + 1);
        NSArray<NSString *> *weekdayIDs = @[@"clot.daily.mon", @"clot.daily.tue",
            @"clot.daily.wed", @"clot.daily.thu", @"clot.daily.fri"];
        for (NSUInteger i = 0; i < 5; i++) {
            UNNotificationRequest *request = fakeDailyRequests[groupAdds - 5 + i];
            assert([request.identifier isEqual:weekdayIDs[i]]);
            assert(((UNCalendarNotificationTrigger *)request.trigger).dateComponents.weekday == (NSInteger)(i + 2));
        }

        // Switch Weekdays -> Weekends, clearing the old legacy and group ids.
        removes = fakeRemoveCalls;
        acceptReminder(600, 9, 95);
        fakeExpectRemovalClearedAll(removes);
        NSUInteger weekendLast = fakeDailyRequests.count;
        UNNotificationRequest *sunday = fakeDailyRequests[weekendLast - 2];
        UNNotificationRequest *saturday = fakeDailyRequests[weekendLast - 1];
        assert([sunday.identifier isEqual:@"clot.daily.sun"]);
        assert(((UNCalendarNotificationTrigger *)sunday.trigger).dateComponents.weekday == 1);
        assert([saturday.identifier isEqual:@"clot.daily.sat"]);
        assert(((UNCalendarNotificationTrigger *)saturday.trigger).dateComponents.weekday == 7);
        clot_reminder_set(600, 9, 95);
        assert(clot_reminder_status() == 2 && fakeDailyRequests.count == weekendLast && fakeRemoveCalls == removes + 1);

        // Weekends -> single Monday and -> daily reuse the old clot.daily id.
        removes = fakeRemoveCalls;
        acceptReminder(600, 2, 80);
        fakeExpectRemovalClearedAll(removes);
        UNNotificationRequest *monday = fakeDailyRequests.lastObject;
        assert([monday.identifier isEqual:@"clot.daily"]);
        assert(((UNCalendarNotificationTrigger *)monday.trigger).dateComponents.weekday == 2);
        removes = fakeRemoveCalls;
        acceptReminder(600, 0, 85);
        fakeExpectRemovalClearedAll(removes);
        UNNotificationRequest *daily = fakeDailyRequests.lastObject;
        assert([daily.identifier isEqual:@"clot.daily"]);
        assert(((UNCalendarNotificationTrigger *)daily.trigger).dateComponents.weekday == NSDateComponentUndefined);

        // Partial group failure cleans accepted days and reports failure; retry starts over.
        NSUInteger partialBase = fakeDailyRequests.count;
        clot_reminder_set(600, 9, 90);
        assert(clot_reminder_status() == 1 && submitting);
        fakeExpectRequest(@"clot.daily.sun", 600, 1, 90, partialBase + 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1 && submitting);
        fakeExpectRequest(@"clot.daily.sat", 600, 7, 90, partialBase + 2);
        assert(fakeDailyCompletions.count == 1);
        removes = fakeRemoveCalls;
        fakeReleaseDaily([NSError errorWithDomain:@"clot.test" code:2 userInfo:nil]);
        drain();
        assert(clot_reminder_status() == -1 && !submitting);
        fakeExpectRemovalClearedAll(removes);
        assert(fakeDailyRequests.count == partialBase + 2 && fakeDailyCompletions.count == 0);
        NSUInteger retryBase = fakeDailyRequests.count;
        clot_reminder_set(600, 9, 90);
        assert(clot_reminder_status() == 1);
        fakeExpectRequest(@"clot.daily.sun", 600, 1, 90, retryBase + 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        fakeExpectRequest(@"clot.daily.sat", 600, 7, 90, retryBase + 2);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2 && fakeDailyCompletions.count == 0);

        // Cancel during group submission clears all ids and ignores late completions.
        NSUInteger cancelBase = fakeDailyRequests.count;
        clot_reminder_set(600, 8, 85);
        assert(clot_reminder_status() == 1);
        fakeExpectRequest(@"clot.daily.mon", 600, 2, 85, cancelBase + 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        fakeExpectRequest(@"clot.daily.tue", 600, 3, 85, cancelBase + 2);
        assert(fakeDailyCompletions.count == 1);
        removes = fakeRemoveCalls;
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        fakeExpectRemovalClearedAll(removes);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == cancelBase + 2 && fakeDailyCompletions.count == 0);
        assert(fakeRemoveCalls >= removes + 2);

        // Losing permission during a group add discards all accepted days.
        acceptReminder(600, 8, 85);
        NSUInteger lossBase = fakeDailyRequests.count;
        clot_reminder_set(600, 9, 85);
        fakeExpectRequest(@"clot.daily.sun", 600, 1, 85, lossBase + 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        fakeExpectRequest(@"clot.daily.sat", 600, 7, 85, lossBase + 2);
        fake.authorizationStatus = UNAuthorizationStatusDenied;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 1);
        removes = fakeRemoveCalls;
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 0 && fakeDailyCompletions.count == 0);
        fakeExpectRemovalClearedAll(removes);
        assert(fakeDailyRequests.count == lossBase + 2);
        fake.authorizationStatus = UNAuthorizationStatusAuthorized;
        fake.alertSetting = UNNotificationSettingEnabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 2);
        acceptReminder(600, 0, 85);

        // Invalid inputs are ignored without touching the scheduled reminder.
        adds = fakeDailyRequests.count;
        removes = fakeRemoveCalls;
        for (NSNumber *bad in @[@(-2), @(-5), @1, @4, @1436, @1439, @1440, @2000]) {
            clot_reminder_set(bad.longLongValue, 0, 0);
            assert(clot_reminder_status() == 2);
            assert(fakeDailyRequests.count == adds);
            assert(fakeDailyCompletions.count == 0);
            assert(fakeRemoveCalls == removes);
        }
        for (NSNumber *bad in @[@(-2), @(-1), @10, @11, @100]) {
            clot_reminder_set(600, bad.longLongValue, 85);
            assert(clot_reminder_status() == 2);
            assert(fakeDailyRequests.count == adds);
            assert(fakeDailyCompletions.count == 0);
            assert(fakeRemoveCalls == removes);
        }
        for (NSNumber *bad in @[@(-95), @(-1), @1, @75, @79, @84, @86, @89, @91, @94, @96, @100, @160]) {
            clot_reminder_set(600, 0, bad.longLongValue);
            assert(clot_reminder_status() == 2);
            assert(fakeDailyRequests.count == adds);
            assert(fakeDailyCompletions.count == 0);
            assert(fakeRemoveCalls == removes);
        }
        // Cancellation must be exactly (-1, 0, 0).
        for (NSArray<NSNumber *> *bad in @[
                @[@(-1), @1, @0],
                @[@(-1), @0, @80],
                @[@(-1), @1, @85],
                @[@(-1), @(-1), @0],
                @[@(-2), @0, @0],
                @[@(-1), @0, @(-1)]]) {
            clot_reminder_set(bad[0].longLongValue, bad[1].longLongValue, bad[2].longLongValue);
            assert(clot_reminder_status() == 2);
            assert(fakeDailyRequests.count == adds);
            assert(fakeDailyCompletions.count == 0);
            assert(fakeRemoveCalls == removes);
        }

        // Changes while adding coalesce to the latest complete tuple after the first completion.
        clot_reminder_set(65, 0, 0);
        assert(clot_reminder_status() == 1);
        NSUInteger coalesceAdds = fakeDailyRequests.count;
        fakeExpectDaily(65, 0, 0, coalesceAdds);
        clot_reminder_set(125, 2, 80);
        clot_reminder_set(185, 5, 95);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds);
        drain();
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds + 1);
        fakeExpectDaily(185, 5, 95, coalesceAdds + 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        assert(fakeDailyCompletions.count == 0);

        // A target-only edit starts an add; later target and weekday edits coalesce into it.
        NSUInteger editAdds = fakeDailyRequests.count;
        clot_reminder_set(185, 5, 80);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == editAdds + 1);
        fakeExpectDaily(185, 5, 80, editAdds + 1);
        clot_reminder_set(185, 5, 85);
        clot_reminder_set(185, 2, 85);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == editAdds + 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == editAdds + 2);
        fakeExpectDaily(185, 2, 85, editAdds + 2);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        assert(fakeDailyCompletions.count == 0);

        // Disabling with an add pending removes the pending request and ignores its late completion.
        removes = fakeRemoveCalls;
        NSUInteger pendingAdds = fakeDailyRequests.count + 1;
        clot_reminder_set(245, 2, 80);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == pendingAdds);
        fakeExpectDaily(245, 2, 80, pendingAdds);
        assert(fakeDailyCompletions.count == 1);
        // Invalid cancellations must not cancel or remove the pending request.
        NSUInteger pendingRemoves = fakeRemoveCalls;
        clot_reminder_set(-1, 1, 0);
        clot_reminder_set(-1, 0, 80);
        clot_reminder_set(-1, 1, 85);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == pendingAdds);
        assert(fakeDailyCompletions.count == 1);
        assert(fakeRemoveCalls == pendingRemoves);
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == pendingAdds);
        assert(fakeDailyCompletions.count == 0);
        assert(fakeRemoveCalls > removes);

        // A failed replacement removes any old request and reports failure; retrying the same tuple recovers.
        acceptReminder(300, 3, 90);
        removes = fakeRemoveCalls;
        NSUInteger replaceAdd = fakeDailyRequests.count + 1;
        clot_reminder_set(305, 4, 95);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == replaceAdd);
        fakeExpectDaily(305, 4, 95, replaceAdd);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily([NSError errorWithDomain:@"clot.test" code:1 userInfo:nil]);
        assert(clot_reminder_status() == 1);
        drain();
        assert(clot_reminder_status() == -1);
        assert(fakeRemoveCalls > removes);
        assert(fakeDailyRequests.count == replaceAdd);
        assert(fakeDailyCompletions.count == 0);
        NSUInteger recoveryAdd = fakeDailyRequests.count + 1;
        clot_reminder_set(305, 4, 95);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == recoveryAdd);
        fakeExpectDaily(305, 4, 95, recoveryAdd);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        removes = fakeRemoveCalls;
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        drain();
        assert(fakeRemoveCalls > removes);

        // An off/on sequence at the same tuple still requires a new submission.
        adds = fakeDailyRequests.count;
        clot_reminder_set(540, 0, 0);
        assert(clot_reminder_status() == 1);
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        clot_reminder_set(540, 0, 0);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == adds + 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == adds + 2);
        fakeExpectDaily(540, 0, 0, adds + 2);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);

        // Re-enabling while the old add is in flight with a different reminder also resubmits.
        adds = fakeDailyRequests.count;
        clot_reminder_set(540, 0, 0);
        assert(clot_reminder_status() == 1);
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);
        clot_reminder_set(540, 6, 80);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == adds + 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == adds + 2);
        fakeExpectDaily(540, 6, 80, adds + 2);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        clot_reminder_set(-1, 0, 0);
        assert(clot_reminder_status() == 0);

        // Losing permission during an add discards the replacement.
        acceptReminder(560, 4, 80);
        adds = fakeDailyRequests.count;
        clot_reminder_set(565, 4, 85);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == adds + 1);
        fake.authorizationStatus = UNAuthorizationStatusDenied;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 1);
        removes = fakeRemoveCalls;
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 0);
        assert(fakeRemoveCalls > removes);
        assert(fakeDailyRequests.count == adds + 1);
        assert(fakeDailyCompletions.count == 0);

        // Denied, not-determined and invalid authorization never schedule or queue.
        NSUInteger gatedAdds = fakeDailyRequests.count;
        fake.authorizationStatus = UNAuthorizationStatusDenied;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 1);
        clot_reminder_set(600, 3, 85);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);
        assert(fakeDailyCompletions.count == 0);
        fake.authorizationStatus = UNAuthorizationStatusAuthorized;
        fake.alertSetting = UNNotificationSettingEnabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 2);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);

        fake.authorizationStatus = UNAuthorizationStatusNotDetermined;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 0);
        clot_reminder_set(600, 0, 80);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);
        assert(fakeDailyCompletions.count == 0);

        fake.authorizationStatus = (UNAuthorizationStatus)99;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == -2);
        clot_reminder_set(600, 0, 95);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);
        assert(fakeDailyCompletions.count == 0);

        assert(prompts == basePrompts && deliveries == baseDeliveries);
        assert(fakeDailyCompletions.count == 0);
        countdownTests();
        planTests();
        puts("offline notification bridge passed");
    }
}
