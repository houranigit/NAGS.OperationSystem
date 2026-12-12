using FirebaseAdmin.Messaging;
using Notifications.Contracts;
using Notifications.Domain.Devices;
using Notifications.Domain.Notifications;
using Notifications.Infrastructure.Push;
using Shouldly;

namespace Notifications.Application.UnitTests;

public sealed class FcmNotificationPusherTests
{
    private static readonly DateTimeOffset Now = new(2026, 7, 18, 12, 0, 0, TimeSpan.Zero);

    [Fact]
    public void Reminder_ttl_is_capped_at_sta()
    {
        var notification = Notification(
            NotificationKind.FlightReminder,
            new Dictionary<string, string>
            {
                ["scheduledArrivalUtc"] = Now.AddHours(2).ToString("O")
            });

        FcmNotificationPusher.ResolveTimeToLive(notification, Now).ShouldBe(TimeSpan.FromHours(2));
    }

    [Fact]
    public void Reminder_ttl_retains_the_normal_one_day_upper_bound()
    {
        var notification = Notification(
            NotificationKind.FlightReminder,
            new Dictionary<string, string>
            {
                ["scheduledArrivalUtc"] = Now.AddDays(2).ToString("O")
            });

        FcmNotificationPusher.ResolveTimeToLive(notification, Now).ShouldBe(TimeSpan.FromDays(1));
    }

    [Theory]
    [InlineData("2026-07-18T12:00:00.0000000+00:00")]
    [InlineData("not-a-timestamp")]
    public void Expired_or_malformed_reminder_is_not_eligible_for_fcm(string scheduledArrivalUtc)
    {
        var notification = Notification(
            NotificationKind.FlightReminder,
            new Dictionary<string, string> { ["scheduledArrivalUtc"] = scheduledArrivalUtc });

        FcmNotificationPusher.ResolveTimeToLive(notification, Now).ShouldBeNull();
    }

    [Fact]
    public void Other_notification_kinds_keep_the_normal_one_day_ttl()
    {
        var notification = Notification(
            NotificationKind.StaffAssignedToFlight,
            new Dictionary<string, string>
            {
                ["scheduledArrivalUtc"] = Now.AddMinutes(30).ToString("O")
            });

        FcmNotificationPusher.ResolveTimeToLive(notification, Now).ShouldBe(TimeSpan.FromDays(1));
    }

    [Fact]
    public void Apple_reminder_is_a_silent_hint_with_an_absolute_expiration()
    {
        var arrival = Now.AddMinutes(15);
        var recipient = Guid.NewGuid();
        var notification = Notification(NotificationKind.FlightReminder, new Dictionary<string, string>
        {
            ["scheduledArrivalUtc"] = arrival.ToString("O"),
            ["leadTimeMinutes"] = "15",
            ["flightNumber"] = "NG123",
            ["titleEn"] = "Private display text"
        });
        var ttl = FcmNotificationPusher.ResolveTimeToLive(notification, Now)!.Value;
        var message = FcmNotificationPusher.BuildMessage("installation", DevicePlatform.Ios, recipient, notification, Now, ttl);

        message.Fid.ShouldBe("installation");
        message.Android.ShouldBeNull();
        message.Notification.ShouldBeNull();
        var apns = message.Apns.ShouldNotBeNull();
        apns.Headers["apns-push-type"].ShouldBe("background");
        apns.Headers["apns-priority"].ShouldBe("5");
        apns.Headers["apns-expiration"].ShouldBe(arrival.ToUnixTimeSeconds().ToString());
        apns.Aps.ContentAvailable.ShouldBeTrue();
        apns.Aps.Alert.ShouldBeNull();
        var hint = message.Data.ShouldNotBeNull();
        hint.Count.ShouldBe(6);
        hint["notificationId"].ShouldBe(notification.Id.ToString());
        hint["recipientUserId"].ShouldBe(recipient.ToString());
        hint["scheduledArrivalUtc"].ShouldBe(arrival.ToString("O"));
        hint["leadTimeMinutes"].ShouldBe("15");
        hint.ShouldNotContainKey("flightNumber");
        hint.ShouldNotContainKey("titleEn");
    }

    [Fact]
    public void Android_retains_high_priority_data_and_reminder_ttl()
    {
        var ttl = TimeSpan.FromMinutes(15);
        var notification = Notification(NotificationKind.FlightReminder, new Dictionary<string, string>
        {
            ["scheduledArrivalUtc"] = Now.Add(ttl).ToString("O"),
            ["flightNumber"] = "NG123"
        });
        var message = FcmNotificationPusher.BuildMessage("installation", DevicePlatform.Android, Guid.NewGuid(), notification, Now, ttl);

        message.Fid.ShouldBe("installation");
        message.Apns.ShouldBeNull();
        message.Notification.ShouldBeNull();
        var android = message.Android.ShouldNotBeNull();
        android.Priority.ShouldBe(Priority.High);
        android.TimeToLive.ShouldBe(ttl);
        var data = message.Data.ShouldNotBeNull();
        data["titleEn"].ShouldBe(notification.TitleEn);
        data["flightNumber"].ShouldBe("NG123");
    }

    private static NotificationDto Notification(string kind, IReadOnlyDictionary<string, string> payload) =>
        new(
            Guid.NewGuid(),
            kind,
            "Title",
            "Body",
            "العنوان",
            "النص",
            payload,
            false,
            Now,
            null);
}
