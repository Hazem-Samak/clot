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
        puts("offline notification bridge passed");
    }
}
