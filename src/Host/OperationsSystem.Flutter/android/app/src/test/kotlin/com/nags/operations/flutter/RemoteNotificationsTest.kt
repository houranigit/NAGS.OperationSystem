package com.nags.operations.flutter

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class RemoteNotificationsTest {
    private val scope = "a".repeat(64)
    private val recipient = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    private val id = "11111111-2222-4333-8444-555555555555"
    private val now = Instant.parse("2026-12-11T14:00:00Z").toEpochMilli()
    private val input = mapOf(
        "notificationId" to id,
        "recipientUserId" to recipient,
        "kind" to "FlightReminder",
        "createdAtUtc" to "2026-12-11T13:30:00.0000001+00:00",
        "scheduledArrivalUtc" to "2026-12-11T14:30:00.0000000+00:00",
        "leadTimeMinutes" to "60",
        "titleEn" to "private inbox fixture title",
        "bodyEn" to "private inbox fixture body",
        "flightId" to "aaaaaaaa-1111-4222-8333-444444444444",
    )

    @Test
    fun only_enqueues_identifiers_for_the_registered_owner() {
        val accepted = RemoteNotificationSignal.fromFcm(input, { if (it == recipient) scope else null }, now)
        assertNotNull(accepted)
        assertEquals(
            mapOf(
                "scope" to scope,
                "id" to id,
                "kind" to "FlightReminder",
                "createdAt" to input.getValue("createdAtUtc"),
                "expiresAt" to Instant.parse("2026-12-11T14:30:00Z").toEpochMilli(),
            ),
            accepted!!.wire(),
        )
        assertNull(RemoteNotificationSignal.fromFcm(input, { null }, now))
        assertNull(RemoteNotificationSignal.fromFcm(input - "recipientUserId", { scope }, now))
    }

    @Test
    fun rejects_expired_or_malformed_reminders_and_unsupported_events() {
        for (data in listOf(
            input + ("notificationId" to "invalid"),
            input + ("kind" to "Other"),
            input + ("leadTimeMinutes" to "-30"),
            input + ("scheduledArrivalUtc" to "2026-12-11T14:00:00Z"),
            input + ("scheduledArrivalUtc" to "+999999999-12-31T23:59:59Z"),
            input + ("createdAtUtc" to "2026-12-11T14:10:00Z"),
        )) {
            assertNull(RemoteNotificationSignal.fromFcm(data, { scope }, now))
        }
    }

    @Test
    fun uses_the_native_flight_alert_artwork_for_every_supported_kind() {
        val assignment = RemoteNotificationAppearance(R.drawable.ic_notification_assignment, 0xFF007AFF.toInt())
        val reminder = RemoteNotificationAppearance(R.drawable.ic_notification_reminder, 0xFFC76A0A.toInt())
        val schedule = RemoteNotificationAppearance(R.drawable.ic_notification_schedule, 0xFF1689B9.toInt())
        val invitation = RemoteNotificationAppearance(R.drawable.ic_notification_invitation, 0xFF248A3D.toInt())
        val share = RemoteNotificationAppearance(R.drawable.ic_notification_share, 0xFF248A3D.toInt())
        val expected = mapOf(
            "StaffAssignedToFlight" to assignment,
            "FlightReminder" to reminder,
            "FlightScheduleUpdated" to schedule,
            "FlightSubmissionUpdated" to schedule,
            "EmployeeInvitedToFlight" to invitation,
            "FlightSharedWithEmployee" to share,
            "FlightSharedWithStation" to share,
        )

        for ((kind, appearance) in expected) {
            val signal = RemoteNotificationSignal.fromFcm(input + ("kind" to kind), { scope }, now)
            assertNotNull(kind, signal)
            assertEquals(kind, appearance, remoteNotificationAppearance(signal!!.kind))
        }
    }
}
