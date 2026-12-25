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
        assert([request.content.title isEqual:@"Review your charge limit"]);
        assert(request.content.body.length > 0);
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

static void fakeExpectDaily(NSInteger minutes, NSUInteger total) {
    assert(fakeDailyRequests.count == total);
    UNNotificationRequest *request = fakeDailyRequests.lastObject;
    UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
    NSDateComponents *parts = trigger.dateComponents;
    assert(parts.hour == minutes / 60 && parts.minute == minutes % 60);
    assert(!parts.timeZone && parts.weekday == NSDateComponentUndefined);
    assert(parts.day == NSDateComponentUndefined && parts.month == NSDateComponentUndefined);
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

        // Valid schedule under status 3: midnight, delayed completion, then duplicate.
        clot_reminder_set(0);
        assert(clot_reminder_status() == 1);
        fakeExpectDaily(0, 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        assert(clot_reminder_status() == 1);
        drain();
        assert(clot_reminder_status() == 2);
        clot_reminder_set(0);
        assert(clot_reminder_status() == 2);
        assert(fakeDailyRequests.count == 1 && fakeDailyCompletions.count == 0);

        // Cancel from scheduled.
        NSUInteger removes = fakeRemoveCalls;
        clot_reminder_set(-1);
        assert(clot_reminder_status() == 0);
        drain();
        assert(fakeRemoveCalls > removes);

        // Valid schedule under status 2: 23:55.
        fake.alertSetting = UNNotificationSettingEnabled;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 2);
        clot_reminder_set(1435);
        assert(clot_reminder_status() == 1);
        fakeExpectDaily(1435, 2);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);

        // Invalid inputs are ignored without touching the scheduled reminder.
        NSUInteger adds = fakeDailyRequests.count;
        removes = fakeRemoveCalls;
        for (NSNumber *bad in @[@(-2), @(-5), @1, @4, @1436, @1439, @1440, @2000]) {
            clot_reminder_set(bad.longLongValue);
            assert(clot_reminder_status() == 2);
            assert(fakeDailyRequests.count == adds);
            assert(fakeDailyCompletions.count == 0);
            assert(fakeRemoveCalls == removes);
        }

        // Changes while adding coalesce to the latest minute after the first completion.
        clot_reminder_set(65);
        assert(clot_reminder_status() == 1);
        NSUInteger coalesceAdds = fakeDailyRequests.count;
        fakeExpectDaily(65, coalesceAdds);
        clot_reminder_set(125);
        clot_reminder_set(185);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds);
        drain();
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds + 1);
        fakeExpectDaily(185, coalesceAdds + 1);
        assert(fakeDailyCompletions.count == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        assert(fakeDailyCompletions.count == 0);

        // Disabling with an add pending removes the pending request and ignores its late completion.
        removes = fakeRemoveCalls;
        clot_reminder_set(245);
        assert(clot_reminder_status() == 1);
        assert(fakeDailyRequests.count == coalesceAdds + 2);
        fakeExpectDaily(245, coalesceAdds + 2);
        assert(fakeDailyCompletions.count == 1);
        clot_reminder_set(-1);
        assert(clot_reminder_status() == 0);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == coalesceAdds + 2);
        assert(fakeDailyCompletions.count == 0);
        assert(fakeRemoveCalls > removes);

        // Scheduling failure is reported; a later valid request recovers.
        NSError *failure = [NSError errorWithDomain:@"clot.test" code:1 userInfo:nil];
        clot_reminder_set(300);
        assert(clot_reminder_status() == 1);
        fakeExpectDaily(300, coalesceAdds + 3);
        removes = fakeRemoveCalls;
        fakeReleaseDaily(failure);
        assert(clot_reminder_status() == 1);
        drain();
        assert(clot_reminder_status() == -1);
        assert(fakeRemoveCalls > removes);
        clot_reminder_set(305);
        assert(clot_reminder_status() == 1);
        fakeExpectDaily(305, coalesceAdds + 4);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        removes = fakeRemoveCalls;
        clot_reminder_set(-1);
        assert(clot_reminder_status() == 0);
        drain();
        assert(fakeRemoveCalls > removes);

        // An off/on sequence at the same time still requires a new submission.
        adds = fakeDailyRequests.count;
        clot_reminder_set(540);
        clot_reminder_set(-1);
        clot_reminder_set(540);
        fakeReleaseDaily(nil);
        drain();
        fakeExpectDaily(540, adds + 2);
        assert(clot_reminder_status() == 1);
        fakeReleaseDaily(nil);
        drain();
        assert(clot_reminder_status() == 2);
        clot_reminder_set(-1);

        // Denied, not-determined and invalid authorization never schedule or queue.
        NSUInteger gatedAdds = fakeDailyRequests.count;
        fake.authorizationStatus = UNAuthorizationStatusDenied;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == 1);
        clot_reminder_set(600);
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
        clot_reminder_set(600);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);
        assert(fakeDailyCompletions.count == 0);

        fake.authorizationStatus = (UNAuthorizationStatus)99;
        clot_alert_check(false);
        settingsReply((id)fake);
        drain();
        assert(clot_alert_status() == -2);
        clot_reminder_set(600);
        assert(clot_reminder_status() == 0);
        assert(fakeDailyRequests.count == gatedAdds);
        assert(fakeDailyCompletions.count == 0);

        assert(prompts == basePrompts && deliveries == baseDeliveries);
        assert(fakeDailyCompletions.count == 0);
        puts("offline notification bridge passed");
    }
}
