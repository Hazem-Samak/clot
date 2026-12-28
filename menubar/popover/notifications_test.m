// Compile the bridge against an in-memory center. This executable must never
// obtain the process notification center, prompt the user or post a real alert.
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>
#include <assert.h>

static NSUInteger prompts, deliveries;
static void (^answer)(BOOL, NSError *);
static void (^settingsReply)(UNNotificationSettings *);
static NSMutableArray *fakeDailyRequests, *fakeDailyCompletions;
static NSUInteger fakeRemoveCalls;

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
    if ([request.identifier isEqual:@"clot.daily"]) {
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
    assert(!request.trigger);
    assert([request.identifier isEqual:@"clot.low"]);
    assert([request.content.title isEqual:@"Low battery"]);
    assert([request.content.body isEqual:@"20% remaining."]);
    deliveries++;
    completion(nil);
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers {
    fakeRemoveCalls++;
    assert(identifiers.count == 1);
    assert([identifiers.firstObject isEqual:@"clot.daily"]);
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

static void fakeExpectDaily(NSInteger minutes, NSInteger weekday, NSInteger target, NSUInteger total) {
    assert(fakeDailyRequests.count == total);
    UNNotificationRequest *request = fakeDailyRequests.lastObject;
    assert([request.identifier isEqual:@"clot.daily"]);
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

static void acceptReminder(int64_t minute, int64_t weekday, int64_t target) {
    NSUInteger total = fakeDailyRequests.count + 1;
    clot_reminder_set(minute, weekday, target);
    assert(clot_reminder_status() == 1);
    fakeExpectDaily(minute, weekday, target, total);
    assert(fakeDailyCompletions.count == 1);
    fakeReleaseDaily(nil);
    drain();
    assert(clot_reminder_status() == 2);
    assert(fakeDailyCompletions.count == 0);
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
    for (NSNumber *bad in @[@(-2), @(-1), @8, @9, @100])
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
    NSUInteger removesBefore = fakeRemoveCalls;
    clot_reminder_set(605, 0, 85);
    assert(clot_reminder_status() == 1 && submitting);
    assert(fakeDailyRequests.count == addsBefore + 1);
    fakeExpectDaily(605, 0, 85, addsBefore + 1);
    expectMinutesLeft(utc, monNine, 605, 0, 85, -1);
    expectMinutesLeft(utc, monNine, 600, 0, 85, -1);
    assert(fakeRemoveCalls == removesBefore && fakeDailyCompletions.count == 1);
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

    expectMinutesLeft(utc, nil, 540, 0, 85, -1);
    expectMinutesLeft(nil, monNine, 540, 0, 85, -1);
    assert(clot_reminder_minutes_left(-1, 0, 0) == -1);
    assert(prompts == baselinePrompts && deliveries == baselineDeliveries);
    assert(fakeDailyCompletions.count == 0);
    clot_reminder_set(-1, 0, 0);
    assert(clot_reminder_status() == 0);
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
        for (NSNumber *bad in @[@(-2), @(-1), @8, @9, @100]) {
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
        puts("offline notification bridge passed");
    }
}
