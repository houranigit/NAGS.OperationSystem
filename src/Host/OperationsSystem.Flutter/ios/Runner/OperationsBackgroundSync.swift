import BackgroundTasks
import Flutter
import UIKit
import flutter_secure_storage_darwin

@MainActor final class OperationsBackgroundSync {
  private enum Outcome: String {
    case done, retry
  }

  private struct PendingClaim {
    let reply: FlutterResult
    let timeout: DispatchWorkItem
  }

  private final class Run {
    let scope: String
    let revision: Int
    let isHeadless: Bool
    let remote: AppleNotificationSignal?
    var processingTask: BGProcessingTask?
    var remoteCompletion: ((UIBackgroundFetchResult) -> Void)?
    var remoteDeadline: DispatchWorkItem?
    var remotePosted = false
    var assertion: UIBackgroundTaskIdentifier = .invalid
    var engine: FlutterEngine?
    var channel: FlutterMethodChannel?
    var alertChannel: FlutterMethodChannel?
    var gaveScope = false
    var stopRequested = false
    var completed = false

    init(
      scope: String, revision: Int, isHeadless: Bool,
      processingTask: BGProcessingTask? = nil, remote: AppleNotificationSignal? = nil
    ) {
      self.scope = scope
      self.revision = revision
      self.isHeadless = isHeadless
      self.processingTask = processingTask
      self.remote = remote
    }
  }

  private let channelName = "nags.operations/background-sync"
  private let localAlerts: SyncIssuePresenter
  private let remoteNotifications: AppleRemoteNotifications
  private let identifier = Bundle.main.bundleIdentifier.map { "\($0).operations-background-sync" }
  private let retryDelay: TimeInterval = 15 * 60
  private var registered = false
  private var submitted = false
  private var revision = 0
  private var foreground: FlutterMethodChannel?
  private var foregroundClaimed = false
  private var waitingClaims: [UUID: PendingClaim] = [:]
  private var run: Run?

  init(localAlerts: SyncIssuePresenter, remoteNotifications: AppleRemoteNotifications) {
    self.localAlerts = localAlerts
    self.remoteNotifications = remoteNotifications
  }

  func register() {
    guard let identifier else { return }
    registered = BGTaskScheduler.shared.register(
      forTaskWithIdentifier: identifier, using: DispatchQueue.main
    ) { [weak self] task in
      guard let self, let processing = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self.handle(processing)
    }
  }

  func bindForeground(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    // The single-scene app keeps its claimed engine across scene backgrounding.
    // A second engine must never take ownership without the first settling.
    guard foreground == nil else { return }
    foreground = channel
    remoteNotifications.bindForeground(
      to: messenger,
      ownsForeground: { [weak self] in self?.foregroundClaimed == true },
      admitted: { [weak self] in
        guard let self, let run = self.run, !run.isHeadless, !run.stopRequested
        else { return nil }
        return run.remote
      },
      posted: { [weak self] in self?.run?.remotePosted = true },
      confirmed: { [weak self] in self?.resumeRemoteNotifications() }
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(false) }
      switch call.method {
      case "claim":
        self.claim(result)
      case "schedule", "cancel":
        guard self.foregroundClaimed,
          let arguments = call.arguments as? [String: Any],
          let scope = arguments["scope"] as? String, isOperationsScope(scope)
        else { return result(false) }
        result(call.method == "schedule" ? self.schedule(scope) : self.cancel(scope))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func claim(_ result: @escaping FlutterResult) {
    if let run, run.isHeadless {
      let request = UUID()
      let timeout = DispatchWorkItem { [weak self] in
        self?.waitingClaims.removeValue(forKey: request)?.reply(false)
      }
      waitingClaims[request] = PendingClaim(reply: result, timeout: timeout)
      DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
      requestStop(run)
    } else {
      foregroundClaimed = true
      result(true)
    }
  }

  func receiveRemoteNotification(
    _ userInfo: [AnyHashable: Any], completion: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard let signal = remoteNotifications.enqueue(userInfo) else { return completion(.noData) }
    guard startRemote(signal, completion: completion) else { return completion(.noData) }
  }

  func resumeRemoteNotifications() {
    guard UIApplication.shared.applicationState == .active,
      let signal = remoteNotifications.next()
    else { return }
    _ = startRemote(signal, completion: nil)
  }

  private func startRemote(
    _ signal: AppleNotificationSignal, completion: ((UIBackgroundFetchResult) -> Void)?
  ) -> Bool {
    guard run == nil, UIApplication.shared.isProtectedDataAvailable,
      foreground == nil || foregroundClaimed
    else { return false }
    let work = Run(
      scope: signal.scope, revision: revision, isHeadless: !foregroundClaimed, remote: signal
    )
    work.remoteCompletion = completion
    let deadline = DispatchWorkItem { [weak self, weak work] in
      if let self, let work { self.expire(work) }
    }
    work.remoteDeadline = deadline
    run = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 24, execute: deadline)
    if work.isHeadless {
      startHeadless(work)
    } else {
      drainForeground(work)
    }
    return true
  }

  private func schedule(_ scope: String) -> Bool {
    do {
      try Data(scope.utf8).write(to: pendingScopeFile(), options: .atomic)
      revision &+= 1
      return submit()
    } catch {
      return false
    }
  }

  private func cancel(_ scope: String) -> Bool {
    do {
      try clearPendingScope(scope)
      return true
    } catch {
      return false
    }
  }

  private func pendingScopeFile() throws -> URL {
    try operationsPrivateDirectory().appendingPathComponent("background-sync-scope")
  }

  private func pendingScope() throws -> String? {
    do {
      let scope = try String(contentsOf: pendingScopeFile(), encoding: .utf8)
      return isOperationsScope(scope) ? scope : nil
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    }
  }

  private func clearPendingScope(_ scope: String) throws {
    guard try pendingScope() == scope else { return }
    try FileManager.default.removeItem(at: pendingScopeFile())
    revision &+= 1
    if let identifier { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
    submitted = false
  }

  @discardableResult private func submit(after delay: TimeInterval = 0) -> Bool {
    guard let identifier, registered else { return false }
    if submitted { return true }
    let request = BGProcessingTaskRequest(identifier: identifier)
    request.requiresNetworkConnectivity = true
    if delay > 0 { request.earliestBeginDate = Date(timeIntervalSinceNow: delay) }
    do {
      try BGTaskScheduler.shared.submit(request)
      submitted = true
      return true
    } catch {
      // Keep the scope for another launch or foreground scheduling attempt.
      return false
    }
  }

  private func handle(_ task: BGProcessingTask) {
    submitted = false
    do {
      guard let scope = try pendingScope() else {
        return task.setTaskCompleted(success: true)
      }
      guard UIApplication.shared.isProtectedDataAvailable else {
        submit(after: retryDelay)
        return task.setTaskCompleted(success: false)
      }
      // Keep a replacement request if the process is interrupted mid-drain.
      submit(after: retryDelay)
      guard run == nil, foreground == nil || foregroundClaimed else {
        return task.setTaskCompleted(success: false)
      }
      let work = Run(
        scope: scope, revision: revision, isHeadless: !foregroundClaimed, processingTask: task
      )
      run = work
      task.expirationHandler = { [weak self, weak work] in
        DispatchQueue.main.async {
          if let self, let work { self.expire(work) }
        }
      }
      if work.isHeadless {
        startHeadless(work)
      } else {
        drainForeground(work)
      }
    } catch {
      submit(after: retryDelay)
      task.setTaskCompleted(success: false)
    }
  }

  func prepareForBackground() {
    guard run == nil, foregroundClaimed, UIApplication.shared.isProtectedDataAvailable,
      let scope = try? pendingScope()
    else { return }
    submit()
    let work = Run(scope: scope, revision: revision, isHeadless: false)
    let assertion = UIApplication.shared.beginBackgroundTask(withName: "Finish saved operations") {
      [weak self, weak work] in
      if let self, let work { self.expire(work) }
    }
    guard assertion != .invalid else { return }
    work.assertion = assertion
    run = work
    drainForeground(work)
  }

  private func drainForeground(_ work: Run) {
    guard let foreground else { return finish(work, outcome: .retry) }
    let method = work.remote == nil ? "drain" : "remoteNotification"
    let arguments: [String: Any] = work.remote?.wire ?? ["scope": work.scope]
    foreground.invokeMethod(method, arguments: arguments) { [weak self, weak work] value in
      DispatchQueue.main.async {
        guard let self, let work else { return }
        self.finish(work, outcome: (value as? String).flatMap(Outcome.init(rawValue:)) ?? .retry)
      }
    }
  }

  private func startHeadless(_ work: Run) {
    let engine = FlutterEngine(name: "operations-background-sync", project: nil, allowHeadlessExecution: true)
    let entrypoint = work.remote == nil ? "operationsBackgroundSync" : "operationsRemoteNotification"
    guard engine.run(withEntrypoint: entrypoint) else {
      return finish(work, outcome: .retry)
    }
    work.engine = engine
    guard let registrar = engine.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") else {
      return finish(work, outcome: .retry)
    }
    FlutterSecureStorageDarwinPlugin.register(with: registrar)
    bindOperationsStorage(to: engine.binaryMessenger)
    func admitted() -> Bool {
      self.run === work && work.gaveScope && !work.stopRequested && !work.completed
    }
    if let signal = work.remote {
      work.alertChannel = remoteNotifications.bindHeadless(to: engine.binaryMessenger, admitted: {
        admitted() ? signal : nil
      }, posted: { work.remotePosted = true })
    } else {
      work.alertChannel = localAlerts.bindHeadless(
        to: engine.binaryMessenger, scope: work.scope, admitted: admitted
      )
    }
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: engine.binaryMessenger)
    work.channel = channel
    channel.setMethodCallHandler { [weak self, weak work] call, result in
      guard let self, let work, self.run === work, !work.completed else { return result(false) }
      switch call.method {
      case "nextScope":
        guard !work.gaveScope, !work.stopRequested else { return result(nil) }
        work.gaveScope = true
        result(work.scope)
      case "nextRemote":
        result(admitted() ? work.remote?.wire : nil)
      case "complete":
        guard let args = call.arguments as? [String: Any],
          let value = args["outcome"] as? String, let outcome = Outcome(rawValue: value)
        else { return result(false) }
        work.completed = true
        result(true)
        DispatchQueue.main.async { self.finish(work, outcome: outcome) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestStop(_ work: Run) {
    guard !work.stopRequested, !work.completed else { return }
    work.stopRequested = true
    if work.gaveScope {
      // An engine can have filesystem or Keychain work in flight outside Dart.
      // Wait for its settled completion before destroying it or granting claim.
      work.channel?.invokeMethod("requestStop", arguments: nil)
    } else {
      finish(work, outcome: .retry)
    }
  }

  private func expire(_ work: Run) {
    guard run === work else { return }
    if work.remote != nil {
      let completion = work.remoteCompletion
      work.remoteCompletion = nil
      completion?(.failed)
      if work.isHeadless { requestStop(work) } else { work.stopRequested = true }
      return
    }
    if work.isHeadless { requestStop(work) }
    endSystemTime(work, success: false)
  }

  private func endSystemTime(_ work: Run, success: Bool) {
    if let task = work.processingTask {
      work.processingTask = nil
      task.expirationHandler = nil
      task.setTaskCompleted(success: success)
    }
    if work.assertion != .invalid {
      UIApplication.shared.endBackgroundTask(work.assertion)
      work.assertion = .invalid
    }
  }

  private func finish(_ work: Run, outcome: Outcome) {
    guard run === work else { return }
    var success = outcome == .done
    if let signal = work.remote {
      work.remoteDeadline?.cancel()
      if success && !work.stopRequested { success = remoteNotifications.remove(signal) }
      let completion = work.remoteCompletion
      work.remoteCompletion = nil
      completion?(success ? (work.remotePosted ? .newData : .noData) : .failed)
    } else {
      if success, revision == work.revision {
        do {
          try clearPendingScope(work.scope)
        } catch {
          success = false
        }
      }
      if !success, revision == work.revision { submit(after: retryDelay) }
    }
    work.channel?.setMethodCallHandler(nil)
    work.alertChannel?.setMethodCallHandler(nil)
    work.engine?.destroyContext()
    run = nil
    endSystemTime(work, success: success)

    if !waitingClaims.isEmpty {
      foregroundClaimed = true
      let claims = waitingClaims.values
      waitingClaims.removeAll()
      for claim in claims {
        claim.timeout.cancel()
        claim.reply(true)
      }
    }
    if success && !work.stopRequested { resumeRemoteNotifications() }
  }
}
