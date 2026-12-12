import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let localAlerts = SyncIssuePresenter()
  private let remoteNotifications = AppleRemoteNotifications()
  private(set) lazy var backgroundSync = OperationsBackgroundSync(
    localAlerts: localAlerts, remoteNotifications: remoteNotifications
  )

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    backgroundSync.register()
    localAlerts.remoteNotifications = remoteNotifications
    UNUserNotificationCenter.current().delegate = localAlerts
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    bindOperationsStorage(to: messenger)
    bindShareRecipientOrdering(to: messenger)
    backgroundSync.bindForeground(to: messenger)
    localAlerts.bind(to: messenger)
  }

  func acceptNotificationResponse(_ response: UNNotificationResponse) {
    localAlerts.acceptNotificationResponse(response)
  }

  override func application(
    _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    remoteNotifications.receivedApnsToken(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    remoteNotifications.failedApnsRegistration()
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func application(
    _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard userInfo["notificationId"] != nil, userInfo["recipientUserId"] != nil else {
      super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
      return
    }
    backgroundSync.receiveRemoteNotification(userInfo, completion: completionHandler)
  }
}

private func bindShareRecipientOrdering(to messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(
    name: "nags.operations/recipient-order",
    binaryMessenger: messenger,
    codec: FlutterStandardMethodCodec.sharedInstance(),
    taskQueue: messenger.makeBackgroundTaskQueue?()
  )
  channel.setMethodCallHandler { call, result in
    guard call.method == "groupRoster" else {
      result(FlutterMethodNotImplemented)
      return
    }
    result(groupShareRecipients(call.arguments as? [String: Any]))
  }
}

private struct ShareRecipient {
  let id: String
  let name: String
  let employeeId: String
}

private func groupShareRecipients(_ arguments: [String: Any]?) -> [[String: Any]]? {
  guard let localeTag = arguments?["locale"] as? String,
    let rows = arguments?["recipients"] as? [[String: String]]
  else { return nil }
  let locale = Locale(identifier: localeTag)
  var recipients: [ShareRecipient] = []
  for row in rows {
    guard let id = row["id"], let name = row["name"], let employeeId = row["employeeId"]
    else { return nil }
    recipients.append(ShareRecipient(
      id: id,
      name: name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping,
      employeeId: employeeId
    ))
  }

  func compare(_ first: String, _ second: String) -> ComparisonResult {
    first.compare(second, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
  }

  let ordered = recipients.sorted { first, second in
    let name = compare(first.name, second.name)
    if name != .orderedSame { return name == .orderedAscending }
    let code = compare(first.employeeId, second.employeeId)
    if code != .orderedSame { return code == .orderedAscending }
    return first.id.utf16.lexicographicallyPrecedes(second.id.utf16)
  }
  let groups = Dictionary(grouping: ordered) { recipient -> String in
    guard let scalar = recipient.name.unicodeScalars.first else { return "#" }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
      return String(scalar).uppercased(with: locale)
    default:
      return "#"
    }
  }
  let letters = groups.keys.sorted { first, second in
    if first == "#" { return false }
    if second == "#" { return true }
    let order = compare(first, second)
    return order == .orderedSame
      ? first.utf16.lexicographicallyPrecedes(second.utf16)
      : order == .orderedAscending
  }
  return letters.map { ["letter": $0, "ids": groups[$0, default: []].map(\.id)] }
}

func bindOperationsStorage(to messenger: FlutterBinaryMessenger) {
  let storage = FlutterMethodChannel(name: "nags.operations/storage", binaryMessenger: messenger)
  storage.setMethodCallHandler { call, result in
    guard call.method == "privateDirectory" else {
      result(FlutterMethodNotImplemented)
      return
    }
    do {
      result(try operationsPrivateDirectory().path)
    } catch {
      result(FlutterError(
        code: "directory_unavailable", message: "Private storage is unavailable.", details: nil
      ))
    }
  }
}

func isOperationsScope(_ scope: String) -> Bool {
  scope.utf8.count == 64 && scope.utf8.allSatisfy {
    (48...57).contains($0) || (97...102).contains($0)
  }
}

func operationsPrivateDirectory() throws -> URL {
  let manager = FileManager.default
  var directory = try manager.url(
    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
  ).appendingPathComponent("NAGSOperations", isDirectory: true)
  try manager.createDirectory(at: directory, withIntermediateDirectories: true)
  var attributes = URLResourceValues()
  attributes.isExcludedFromBackup = true
  try directory.setResourceValues(attributes)
  return directory
}

final class SyncIssuePresenter: NSObject, UNUserNotificationCenterDelegate {
  private struct TapReceipt: Codable {
    let lastID: String?
    let pendingID: String?
  }

  private let center = UNUserNotificationCenter.current()
  private let defaults = UserDefaults.standard
  private let channelName = "nags.operations/alerts"
  private let pendingTapKey = "nags.sync-issue.pending.scope"
  private let prefix = "nags.sync-issue."
  private var activeScope: String?
  private var alerts: FlutterMethodChannel?
  weak var remoteNotifications: AppleRemoteNotifications?

  func bind(to messenger: FlutterBinaryMessenger) {
    let settings = FlutterMethodChannel(name: "nags.operations/settings", binaryMessenger: messenger)
    settings.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(false)
        return
      }
      switch call.method {
      case "notificationPermission":
        self.permission { result($0) }
      case "requestNotificationPermission":
        self.center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
          DispatchQueue.main.async { result(granted) }
        }
      case "openNotificationSettings":
        self.openSettings(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    alerts = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, let args = call.arguments as? [String: Any],
        let scope = args["scope"] as? String, isOperationsScope(scope)
      else {
        result(call.method == "peekTap" ? nil : false)
        return
      }
      switch call.method {
      case "activate":
        self.activeScope = scope
        result(true)
      case "deactivate":
        if self.activeScope == scope { self.activeScope = nil }
        result(true)
      case "clear":
        self.dismiss(scope)
        if self.activeScope == scope { self.activeScope = nil }
        result(self.removePendingTap(scope))
      case "dismissAlert":
        self.dismiss(scope)
        result(true)
      case "peekTap":
        result(self.activeScope == scope ? self.peekTap(scope) : nil)
      case "ackTap":
        guard self.activeScope == scope, let tapID = args["tapId"] as? String else {
          result(false)
          return
        }
        result(self.removePendingTap(scope, expecting: tapID))
      case "postSyncIssue":
        self.post(scope, arguments: args, allowed: { [weak self] in
          self?.activeScope == scope
        }, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func bindHeadless(
    to messenger: FlutterBinaryMessenger, scope: String, admitted: @escaping () -> Bool
  ) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "postSyncIssue", "dismissAlert":
        guard let self, let args = call.arguments as? [String: Any],
          let requestedScope = args["scope"] as? String, isOperationsScope(requestedScope),
          requestedScope == scope, admitted()
        else { return result(false) }
        if call.method == "postSyncIssue" {
          self.post(scope, arguments: args, allowed: admitted, result: result)
        } else {
          self.dismiss(scope)
          result(true)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  private func post(
    _ scope: String, arguments: [String: Any], allowed: @escaping () -> Bool,
    result: @escaping FlutterResult
  ) {
    guard allowed(), let title = arguments["title"] as? String,
      let message = arguments["message"] as? String
    else { return result(false) }
    permission { [weak self] status in
      guard let self, allowed(), status == "allowed" else {
        result(false)
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = message
      content.sound = .default
      content.userInfo = ["scope": scope, "tapId": UUID().uuidString]
      let request = UNNotificationRequest(identifier: self.prefix + scope, content: content, trigger: nil)
      self.center.add(request) { error in
        DispatchQueue.main.async {
          if !allowed() {
            self.dismiss(scope)
            result(false)
          } else {
            result(error == nil)
          }
        }
      }
    }
  }

  private func dismiss(_ scope: String) {
    let identifiers = [prefix + scope]
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
  }

  private func tapReceiptURL(_ scope: String) throws -> URL {
    try operationsPrivateDirectory().appendingPathComponent("sync-tap-\(scope).json")
  }

  private func readTap(_ scope: String) throws -> TapReceipt {
    do {
      let data = try Data(contentsOf: tapReceiptURL(scope))
      return try JSONDecoder().decode(TapReceipt.self, from: data)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      let legacy = defaults.string(forKey: pendingTapKey) == scope ? "legacy" : nil
      return TapReceipt(lastID: legacy, pendingID: legacy)
    }
  }

  private func writeTap(_ receipt: TapReceipt, scope: String) throws {
    let data = try JSONEncoder().encode(receipt)
    try data.write(to: tapReceiptURL(scope), options: .atomic)
    if defaults.string(forKey: pendingTapKey) == scope {
      defaults.removeObject(forKey: pendingTapKey)
    }
  }

  private func peekTap(_ scope: String) -> String? {
    (try? readTap(scope))?.pendingID
  }

  private func removePendingTap(_ scope: String, expecting tapID: String? = nil) -> Bool {
    do {
      let receipt = try readTap(scope)
      if let tapID, receipt.pendingID != tapID { return false }
      if receipt.pendingID != nil {
        try writeTap(TapReceipt(lastID: receipt.lastID, pendingID: nil), scope: scope)
      }
      return true
    } catch {
      return false
    }
  }

  private func permission(_ callback: @escaping (String) -> Void) {
    center.getNotificationSettings { settings in
      let status: String
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: status = "allowed"
      case .notDetermined: status = "prompt"
      default: status = "blocked"
      }
      DispatchQueue.main.async { callback(status) }
    }
  }

  private func openSettings(_ result: @escaping FlutterResult) {
    let link: String
    if #available(iOS 16.0, *) {
      link = UIApplication.openNotificationSettingsURLString
    } else {
      link = UIApplication.openSettingsURLString
    }
    guard let url = URL(string: link) else {
      result(false)
      return
    }
    UIApplication.shared.open(url) { opened in result(opened) }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    DispatchQueue.main.async {
      let request = notification.request
      if let willPresent = self.remoteNotifications?.willPresent(request) {
        completionHandler(willPresent ? [.banner, .list, .sound] : [])
        return
      }
      guard let scope = request.content.userInfo["scope"] as? String,
        request.identifier == self.prefix + scope, self.activeScope == scope
      else {
        completionHandler([])
        return
      }
      completionHandler([.banner, .list, .sound])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      defer { completionHandler() }
      self.acceptNotificationResponse(response)
    }
  }

  @MainActor fileprivate func acceptNotificationResponse(_ response: UNNotificationResponse) {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
    let notification = response.notification
    let request = notification.request
    if remoteNotifications?.consumeTap(request) == true { return }
    guard
      let scope = request.content.userInfo["scope"] as? String, isOperationsScope(scope),
      request.identifier == prefix + scope
    else { return }
    let tapID = request.content.userInfo["tapId"] as? String
      ?? "legacy-\(notification.date.timeIntervalSinceReferenceDate)"
    do {
      let receipt = try readTap(scope)
      if receipt.lastID != tapID {
        try writeTap(TapReceipt(lastID: tapID, pendingID: tapID), scope: scope)
      }
      alerts?.invokeMethod("syncIssueTapped", arguments: nil)
    } catch {
      // Do not acknowledge to Flutter before the receipt has been persisted.
    }
  }
}
