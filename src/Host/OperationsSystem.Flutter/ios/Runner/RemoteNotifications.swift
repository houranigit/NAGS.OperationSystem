import CryptoKit
import Flutter
import UIKit
import UserNotifications

#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
import FirebaseCore
import FirebaseMessaging
#endif

struct AppleNotificationSignal: Codable, Equatable {
  let scope: String
  let id: String
  let kind: String
  let createdAt: String
  let expiresAt: Int64

  var wire: [String: Any] {
    ["scope": scope, "id": id, "kind": kind, "createdAt": createdAt, "expiresAt": expiresAt]
  }

  static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000) }

  static func guid(_ value: Any?) -> String? {
    guard let text = value as? String else { return nil }
    return UUID(uuidString: text)?.uuidString.lowercased()
  }

  private static func timestamp(_ raw: Any?) -> Int64? {
    guard let value = raw as? String else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return Int64(date.timeIntervalSince1970 * 1_000) }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value).map { Int64($0.timeIntervalSince1970 * 1_000) }
  }

  static func parse(
    _ payload: [AnyHashable: Any], now: Int64 = AppleNotificationSignal.now(),
    scopeForRecipient: (String) -> String?
  ) -> Self? {
    let kinds = [
      "StaffAssignedToFlight", "EmployeeInvitedToFlight", "FlightScheduleUpdated",
      "FlightSubmissionUpdated", "FlightReminder", "FlightSharedWithEmployee", "FlightSharedWithStation",
    ]
    guard let aps = payload["aps"] as? [String: Any], aps["content-available"] as? Int == 1,
      aps["alert"] == nil, aps["sound"] == nil, aps["badge"] == nil,
      let recipient = guid(payload["recipientUserId"]), let scope = scopeForRecipient(recipient),
      isOperationsScope(scope), let id = guid(payload["notificationId"]),
      let kind = payload["kind"] as? String, kinds.contains(kind),
      let createdAt = payload["createdAtUtc"] as? String,
      let created = timestamp(createdAt), created <= now + 300_000
    else { return nil }

    var expiresAt = created + 86_400_000
    if kind == "FlightReminder" {
      guard let arrival = timestamp(payload["scheduledArrivalUtc"]),
        let lead = payload["leadTimeMinutes"] as? String, (Int(lead) ?? 0) > 0
      else { return nil }
      expiresAt = min(expiresAt, arrival)
    }
    guard expiresAt > now else { return nil }
    return Self(scope: scope, id: id, kind: kind, createdAt: createdAt, expiresAt: expiresAt)
  }
}

@MainActor final class AppleRemoteNotifications {
  private struct Registration: Codable {
    let scope: String
    let recipientHash: String
    let fid: String
  }

  private struct Receipt: Codable {
    let signal: AppleNotificationSignal
    let tapId: String
    let flightId: String?
    var posted = false

    var wire: [String: String] {
      var values = ["tapId": tapId, "notificationId": signal.id]
      values["flightId"] = flightId
      return values
    }
  }

  private struct State: Codable {
    var origins: [String: String] = [:]
    var deviceId: String?
    var registration: Registration?
    var pending: [AppleNotificationSignal] = []
    var receipts: [String: Receipt] = [:]
    var taps: [String: Receipt] = [:]
    var lastTap: [String: String] = [:]
  }

  static let channelName = "nags.operations/remote-notifications"
  private static let prefix = "nags.employee-notification."
  private let center = UNUserNotificationCenter.current()
  private lazy var provider = ApplePushProvider.configured()
  private var foreground: FlutterMethodChannel?
  private var active: (scope: String, recipientHash: String)?

  func bindForeground(
    to messenger: FlutterBinaryMessenger,
    ownsForeground: @escaping () -> Bool,
    admitted: @escaping () -> AppleNotificationSignal?,
    posted: @escaping () -> Void,
    confirmed: @escaping () -> Void
  ) {
    guard foreground == nil else { return }
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    foreground = channel
    provider?.onRegistration = { [weak self] in
      self?.foreground?.invokeMethod("registrationChanged", arguments: nil)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, ownsForeground(), let args = call.arguments as? [String: Any],
        let scope = args["scope"] as? String, isOperationsScope(scope)
      else { return result(nil) }
      switch call.method {
      case "prepare":
        result(self.prepare(scope: scope, args: args))
      case "confirm":
        let registered = self.confirm(scope: scope, fid: args["fid"] as? String)
        result(registered)
        if registered { confirmed() }
      case "stop":
        result(self.stop(scope: scope, unregister: args["unregister"] as? Bool == true))
      case "peekTap":
        result(self.peek(scope: scope)?.wire)
      case "ackTap":
        result(self.acknowledge(scope: scope, tap: args["tapId"] as? String))
      case "post":
        self.admitPost(args: args, admitted: admitted, posted: posted, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func bindHeadless(
    to messenger: FlutterBinaryMessenger,
    admitted: @escaping () -> AppleNotificationSignal?,
    posted: @escaping () -> Void
  ) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "post", let args = call.arguments as? [String: Any]
      else { return result(FlutterMethodNotImplemented) }
      self.admitPost(args: args, admitted: admitted, posted: posted, result: result)
    }
    return channel
  }

  func receivedApnsToken(_ token: Data) {
    guard active != nil else { return }
    provider?.receivedApnsToken(token)
  }
  func failedApnsRegistration() { provider?.failedApnsRegistration() }

  private func prepare(scope: String, args: [String: Any]) -> [String: String]? {
    guard let provider, args["origin"] as? String == provider.origin,
      let recipient = AppleNotificationSignal.guid(args["recipient"]),
      var state = try? read()
    else { return nil }
    let key = provider.namespace
    guard state.origins[key] == nil || state.origins[key] == provider.origin else { return nil }
    state.origins[key] = provider.origin
    let deviceId = state.deviceId ?? UUID().uuidString.lowercased()
    state.deviceId = deviceId
    let recipientHash = hash(recipient)
    let previous = state.registration
    if previous?.scope != scope || previous?.recipientHash != recipientHash {
      if let previous { clear(scope: previous.scope, state: &state) }
    }
    guard (try? write(state)) != nil else { return nil }
    if let previous, previous.scope != scope || previous.recipientHash != recipientHash {
      dismiss(scope: previous.scope)
    }
    active = (scope, recipientHash)
    provider.register()
    return [
      "fid": provider.fid ?? state.registration?.fid ?? "",
      "deviceId": deviceId,
      "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
    ]
  }

  private func confirm(scope: String, fid: String?) -> Bool {
    guard let provider, let fid, !fid.isEmpty, let active, active.scope == scope,
      var state = try? read(), pinned(state),
      fid == (provider.fid ?? state.registration?.fid)
    else { return false }
    state.registration = Registration(scope: scope, recipientHash: active.recipientHash, fid: fid)
    return (try? write(state)) != nil
  }

  private func clear(scope: String, state: inout State) {
    if state.registration?.scope == scope { state.registration = nil }
    state.pending.removeAll { $0.scope == scope }
    state.receipts = state.receipts.filter { $0.value.signal.scope != scope }
    state.taps.removeValue(forKey: scope)
    state.lastTap.removeValue(forKey: scope)
  }

  private func stop(scope: String, unregister: Bool) -> String? {
    let wasActive = active?.scope == scope
    if wasActive { active = nil }
    guard var state = try? read() else {
      dismiss(scope: scope)
      if unregister && wasActive { provider?.unregister() }
      return nil
    }
    let fid = state.registration?.scope == scope ? state.registration?.fid : nil
    clear(scope: scope, state: &state)
    try? write(state)
    dismiss(scope: scope)
    if unregister && (wasActive || fid != nil) { provider?.unregister() }
    return fid
  }

  /// Stores only the scoped Inbox ID and expiry. The leased session reads the display content.
  func enqueue(_ payload: [AnyHashable: Any]) -> AppleNotificationSignal? {
    guard var state = try? read(), pinned(state), let registration = state.registration,
      let signal = AppleNotificationSignal.parse(payload, scopeForRecipient: {
        hash($0) == registration.recipientHash ? registration.scope : nil
      })
    else { return nil }
    let now = AppleNotificationSignal.now()
    if state.receipts[identifier(signal)]?.posted == true { return nil }
    state.pending.removeAll { $0.expiresAt <= now || $0.id == signal.id }
    state.pending.append(signal)
    state.pending = Array(state.pending.suffix(32))
    guard (try? write(state)) != nil else { return nil }
    return signal
  }

  func next() -> AppleNotificationSignal? {
    guard let state = try? read() else { return nil }
    return state.pending.first { accepts($0, state: state) }
  }

  func remove(_ signal: AppleNotificationSignal) -> Bool {
    guard var state = try? read() else { return false }
    state.pending.removeAll { $0 == signal }
    return (try? write(state)) != nil
  }

  private func accepts(_ signal: AppleNotificationSignal, state: State) -> Bool {
    pinned(state) && state.registration?.scope == signal.scope &&
      signal.expiresAt > AppleNotificationSignal.now()
  }

  private func pinned(_ state: State) -> Bool {
    guard let provider else { return false }
    return state.origins[provider.namespace] == provider.origin
  }

  private func admitPost(
    args: [String: Any],
    admitted: @escaping () -> AppleNotificationSignal?,
    posted: @escaping () -> Void,
    result: @escaping FlutterResult
  ) {
    guard let signal = admitted(), args["scope"] as? String == signal.scope,
      args["id"] as? String == signal.id
    else { return result("retry") }

    center.getNotificationSettings { [weak self] settings in
      let enabled: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: enabled = true
      default: enabled = false
      }
      DispatchQueue.main.async {
        guard let self, admitted() == signal else { return result("retry") }
        guard enabled else { return result("done") }
        self.post(signal, args: args, admitted: admitted, posted: posted, result: result)
      }
    }
  }

  private func post(
    _ signal: AppleNotificationSignal, args: [String: Any],
    admitted: @escaping () -> AppleNotificationSignal?,
    posted: @escaping () -> Void, result: @escaping FlutterResult
  ) {
    guard var state = try? read() else { return result("retry") }
    guard accepts(signal, state: state),
      let title = boundedText(args["title"], length: 160),
      let body = boundedText(args["body"], length: 480)
    else { return result("done") }
    let key = identifier(signal)
    if state.receipts[key]?.posted == true { return result("done") }
    let receipt = Receipt(
      signal: signal, tapId: state.receipts[key]?.tapId ?? UUID().uuidString.lowercased(),
      flightId: AppleNotificationSignal.guid(args["flightId"])
    )
    state.receipts = state.receipts.filter { $0.value.signal.expiresAt > AppleNotificationSignal.now() }
    state.receipts[key] = receipt
    guard (try? write(state)) != nil else { return result("retry") }

    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.userInfo = ["scope": signal.scope, "id": signal.id, "tapId": receipt.tapId]
    let request = UNNotificationRequest(identifier: key, content: content, trigger: nil)
    center.add(request) { [weak self] error in
      let failed = error != nil
      DispatchQueue.main.async {
        guard let self, var current = try? self.read() else { return result("retry") }
        guard self.accepts(signal, state: current), admitted() == signal else {
          self.center.removePendingNotificationRequests(withIdentifiers: [key])
          self.center.removeDeliveredNotifications(withIdentifiers: [key])
          return result("retry")
        }
        guard !failed else { return result("retry") }
        current.receipts[key]?.posted = true
        guard (try? self.write(current)) != nil else { return result("retry") }
        posted()
        result("done")
      }
    }
  }

  func willPresent(_ request: UNNotificationRequest) -> Bool? {
    guard request.identifier.hasPrefix(Self.prefix) else { return nil }
    guard let state = try? read(), let receipt = receipt(for: request, state: state)
    else { return false }
    return active?.scope == receipt.signal.scope
  }

  func consumeTap(_ request: UNNotificationRequest) -> Bool {
    guard request.identifier.hasPrefix(Self.prefix) else { return false }
    guard var state = try? read(), let receipt = receipt(for: request, state: state) else { return true }
    let scope = receipt.signal.scope
    if state.lastTap[scope] != receipt.tapId {
      state.lastTap[scope] = receipt.tapId
      state.taps[scope] = receipt
      guard (try? write(state)) != nil else { return true }
    }
    foreground?.invokeMethod("remoteTapped", arguments: nil)
    return true
  }

  private func receipt(for request: UNNotificationRequest, state: State) -> Receipt? {
    guard let receipt = state.receipts[request.identifier], accepts(receipt.signal, state: state),
      request.content.userInfo["scope"] as? String == receipt.signal.scope,
      request.content.userInfo["id"] as? String == receipt.signal.id,
      request.content.userInfo["tapId"] as? String == receipt.tapId
    else { return nil }
    return receipt
  }

  private func peek(scope: String) -> Receipt? {
    guard let state = try? read(), let receipt = state.taps[scope],
      accepts(receipt.signal, state: state)
    else { return nil }
    return receipt
  }

  private func acknowledge(scope: String, tap: String?) -> Bool {
    guard let tap, peek(scope: scope)?.tapId == tap, var state = try? read() else { return false }
    state.taps.removeValue(forKey: scope)
    return (try? write(state)) != nil
  }

  private func dismiss(scope: String) {
    let prefix = Self.prefix + scope + "."
    center.getPendingNotificationRequests { [weak self] requests in
      let identifiers = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
      DispatchQueue.main.async {
        guard let self, self.active?.scope != scope else { return }
        self.center.removePendingNotificationRequests(withIdentifiers: identifiers)
      }
    }
    center.getDeliveredNotifications { [weak self] notifications in
      let identifiers = notifications.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
      DispatchQueue.main.async {
        guard let self, self.active?.scope != scope else { return }
        self.center.removeDeliveredNotifications(withIdentifiers: identifiers)
      }
    }
  }

  private func identifier(_ signal: AppleNotificationSignal) -> String {
    Self.prefix + signal.scope + "." + signal.id
  }

  private func boundedText(_ value: Any?, length: Int) -> String? {
    guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty
    else { return nil }
    return String(text.prefix(length))
  }

  private func hash(_ source: String) -> String {
    SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func stateFile() throws -> URL {
    try operationsPrivateDirectory().appendingPathComponent("employee-notifications.json")
  }

  private func read() throws -> State {
    do {
      return try JSONDecoder().decode(State.self, from: Data(contentsOf: stateFile()))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
      return State()
    }
  }

  private func write(_ state: State) throws {
    try JSONEncoder().encode(state).write(to: stateFile(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}

/// The default unsigned project compiles without linking or configuring Firebase.
@MainActor private final class ApplePushProvider: NSObject {
  let origin: String
  let namespace: String
  var onRegistration: (() -> Void)?
  private(set) var fid: String?
  private var requestingApns = false
  private var registering = false

  private init(origin: String, namespace: String) {
    self.origin = origin
    self.namespace = namespace
  }

  static func configured() -> ApplePushProvider? {
    #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
    let info = Bundle.main.infoDictionary ?? [:]
    guard let origin = info["NAGSRemotePushApiOrigin"] as? String, let url = URLComponents(string: origin),
      url.scheme == "https", let host = url.host, !host.isEmpty, host == host.lowercased(),
      url.port != 443, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, url.path.isEmpty,
      let project = info["NAGSRemotePushProjectId"] as? String, !project.isEmpty,
      info["FirebaseMessagingInstallationIdEnabled"] as? Bool == true,
      info["FirebaseMessagingAutoInitEnabled"] as? Bool == false,
      info["FirebaseAppDelegateProxyEnabled"] as? Bool == false,
      (info["UIBackgroundModes"] as? [String])?.contains("remote-notification") == true,
      let file = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
      let options = FirebaseOptions(contentsOfFile: file),
      options.bundleID == Bundle.main.bundleIdentifier, options.projectID == project
    else { return nil }
    if let existing = FirebaseApp.app() {
      guard existing.options.googleAppID == options.googleAppID, existing.options.projectID == project
      else { return nil }
    } else {
      FirebaseApp.configure(options: options)
    }
    let provider = ApplePushProvider(origin: origin, namespace: options.googleAppID)
    Messaging.messaging().delegate = provider
    return provider
    #else
    return nil
    #endif
  }

  func register() {
    #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
    guard !registering else { return }
    guard UIApplication.shared.isRegisteredForRemoteNotifications,
      Messaging.messaging().apnsToken != nil
    else {
      if !requestingApns {
        requestingApns = true
        UIApplication.shared.registerForRemoteNotifications()
      }
      return
    }
    registering = true
    Messaging.messaging().register { [weak self] _ in
      DispatchQueue.main.async { self?.registering = false }
    }
    #endif
  }

  func receivedApnsToken(_ token: Data) {
    #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
    requestingApns = false
    Messaging.messaging().apnsToken = token
    register()
    #endif
  }

  func failedApnsRegistration() { requestingApns = false }

  func unregister() {
    #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
    fid = nil
    requestingApns = false
    UIApplication.shared.unregisterForRemoteNotifications()
    Messaging.messaging().unregister { _ in }
    #endif
  }
}

#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
extension ApplePushProvider: MessagingDelegate {
  nonisolated func messaging(_ messaging: Messaging, didReceiveRegistration installationId: String?) {
    guard let installationId, !installationId.isEmpty else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.fid != installationId else { return }
      self.fid = installationId
      self.onRegistration?()
    }
  }
}
#endif
