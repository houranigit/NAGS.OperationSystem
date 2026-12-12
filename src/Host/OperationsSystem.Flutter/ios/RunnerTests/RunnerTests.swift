import Testing
import Foundation
@testable import Runner

struct RunnerTests {
  private let scope = String(repeating: "a", count: 64)
  private let recipient = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
  private let id = "11111111-2222-4333-8444-555555555555"
  private let now: Int64 = 1_796_997_600_000

  private var payload: [AnyHashable: Any] {
    [
      "aps": ["content-available": 1],
      "notificationId": id,
      "recipientUserId": recipient,
      "kind": "FlightReminder",
      "createdAtUtc": "2026-12-11T13:30:00.0000001+00:00",
      "scheduledArrivalUtc": "2026-12-11T14:30:00.0000000+00:00",
      "leadTimeMinutes": "60",
      "titleEn": "Synthetic untrusted title",
      "bodyEn": "Synthetic untrusted body",
    ]
  }

  @Test func silentHintsCarryOnlyScopedInboxIdentity() throws {
    let signal = try #require(AppleNotificationSignal.parse(payload, now: now) {
      $0 == recipient ? scope : nil
    })
    #expect(signal.id == id)
    #expect(signal.scope == scope)
    #expect(signal.expiresAt == now + 1_800_000)
    #expect(Set(signal.wire.keys) == ["scope", "id", "kind", "createdAt", "expiresAt"])
  }

  @Test func wrongRecipientsExpiredRemindersAndVisiblePayloadsAreRejected() {
    #expect(AppleNotificationSignal.parse(payload, now: now) { _ in nil } == nil)
    var expired = payload
    expired["scheduledArrivalUtc"] = "2026-12-11T14:00:00Z"
    #expect(AppleNotificationSignal.parse(expired, now: now) { _ in scope } == nil)
    var visible = payload
    visible["aps"] = ["content-available": 1, "alert": "Synthetic untrusted title"]
    #expect(AppleNotificationSignal.parse(visible, now: now) { _ in scope } == nil)
  }
}
