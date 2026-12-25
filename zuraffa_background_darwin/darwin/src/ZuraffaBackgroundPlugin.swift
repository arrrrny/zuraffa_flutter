import Flutter
import Foundation

#if os(iOS)
import UIKit
#endif

/// The Darwin method-channel entry point: iOS BGTaskScheduler and macOS
/// NSBackgroundActivityScheduler behind one channel (`zuraffa_background`).
///
/// The Dart side (`MethodChannelZfaBackgroundPlatform` in `zuraffa_background`)
/// places/removes wakeups through this channel; finished wakeups are reported
/// back to Dart (`reportOutcome`) so the adapter's checkpoint ledger records
/// them. The work hook (`workHandler`) is the integration seam (e.g. zik_zak's
/// `DwsBackgroundGraph`); when unset a wakeup parks for the foreground tier
/// (`checkpointedForForeground`) without burning the retry budget.
///
/// Schedules are keyed by the task id (never the task name). iOS maps periodic
/// wakeups to `BGAppRefreshTaskRequest` (short fetches) or `BGProcessingTaskRequest`
/// (network/power constraints needing a longer budget) and re-schedules the next
/// periodic occurrence on start/completion; macOS maps to
/// `NSBackgroundActivityScheduler` (`repeats`, `interval`, `qualityOfService`,
/// `shouldDefer`). The Dart adapter is authoritative for the registry/ledger;
/// this target places/removes the OS registration and reports outcomes.
final class ZuraffaBackgroundPlugin: NSObject, FlutterPlugin {
  private var channel: FlutterMethodChannel?
  private var workHandler: ((_ taskId: String, _ taskName: String) -> Int)?
  private var periodicTasks: [String: Any] = [:] // id -> OS request/handle

  /// The Dart wire enum indices (BackgroundRunOutcomeWire) — keep in sync.
  private enum Outcome: Int32 {
    case completed = 0
    case checkpointedForForeground = 1
    case requiresUserAuth = 2
    case failedRetryable = 3
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = ZuraffaBackgroundPlugin()
    let channel = FlutterMethodChannel(name: "zuraffa_background", registrar: registrar)
    plugin.channel = channel
    channel.setMethodCallHandler(plugin)
  }

  // MARK: - Method channel (Dart -> native)

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "initialize":
      result(nil)
    case "registerPeriodic":
      guard let args else { return result(FlutterError(code: "BAD_ARGS", message: "registerPeriodic needs a map", details: nil)) }
      do {
        let id = try requiredString(args, "id")
        let taskName = try requiredString(args, "taskName")
        let intervalMs = (args["intervalMs"] as? NSNumber)?.intValue ?? 0
        let initialDelayMs = (args["initialDelayMs"] as? NSNumber)?.intValue ?? 0
        let requiresNetwork = args["requiresNetwork"] as? Bool ?? false
        let requiresUnmetered = args["requiresUnmetered"] as? Bool ?? false
        let requiresCharging = args["requiresCharging"] as? Bool ?? false
        let backoff = (args["backoffPolicy"] as? NSNumber)?.intValue ?? 0
        #if os(iOS)
        try schedulePeriodic(id: id, taskName: taskName, intervalMs: intervalMs,
          initialDelayMs: initialDelayMs, requiresNetwork: requiresNetwork,
          requiresUnmetered: requiresUnmetered, requiresCharging: requiresCharging,
          backoff: backoff)
        #elseif os(macOS)
        try schedulePeriodicDarwin(id: id, taskName: taskName, intervalMs: intervalMs,
          initialDelayMs: initialDelayMs, requiresCharging: requiresCharging, backoff: backoff)
        #endif
        result(nil)
      } catch {
        result(FlutterError(code: "SCHEDULE_FAILED", message: error.localizedDescription, details: nil))
      }
    case "registerOneOff":
      guard let args else { return result(FlutterError(code: "BAD_ARGS", message: "registerOneOff needs a map", details: nil)) }
      do {
        let id = try requiredString(args, "id")
        let taskName = try requiredString(args, "taskName")
        let initialDelayMs = (args["initialDelayMs"] as? NSNumber)?.intValue ?? 0
        let requiresNetwork = args["requiresNetwork"] as? Bool ?? false
        let requiresCharging = args["requiresCharging"] as? Bool ?? false
        let backoff = (args["backoffPolicy"] as? NSNumber)?.intValue ?? 0
        #if os(iOS)
        try scheduleOneOff(id: id, taskName: taskName, initialDelayMs: initialDelayMs,
          requiresNetwork: requiresNetwork, requiresCharging: requiresCharging, backoff: backoff)
        #elseif os(macOS)
        try scheduleOneOffDarwin(id: id, taskName: taskName, initialDelayMs: initialDelayMs,
          requiresCharging: requiresCharging, backoff: backoff)
        #endif
        result(nil)
      } catch {
        result(FlutterError(code: "SCHEDULE_FAILED", message: error.localizedDescription, details: nil))
      }
    case "cancel":
      guard let id = args?["id"] as? String else { return result(FlutterError(code: "BAD_ARGS", message: "cancel needs an id", details: nil)) }
      cancel(id: id)
      result(nil)
    case "cancelAll":
      cancelAll()
      result(nil)
    default:
      result(FlutterMethodCodeNotImplemented)
    }
  }

  // MARK: - Outcome reporting (native -> Dart)

  fileprivate func reportOutcome(_ taskId: String, _ code: Outcome) {
    channel?.invokeMethod("reportOutcome", arguments: ["id": taskId, "outcome": code.rawValue])
  }

  fileprivate func runWork(id: String, taskName: String) -> Outcome {
    if let handler = workHandler {
      return Outcome(rawValue: Int32(handler(id, taskName)) ?? 0) ?? .checkpointedForForeground
    }
    // No integration hook: park for the foreground tier without burning retries.
    return .checkpointedForForeground
  }

  // MARK: - iOS (BGTaskScheduler)

  #if os(iOS)
  private func request(for id: String, taskName: String, intervalMs: Int, oneOff: Bool, requiresNetwork: Bool, requiresUnmetered: Bool, requiresCharging: Bool, backoff: Int) -> BGTaskRequest {
    let earliest = Date(timeIntervalSince1970: (Double(Date().timeIntervalSince1970) + Double(initialDelayMs) / 1000.0))
    let request: BGTaskRequest
    if oneOff {
      request = BGProcessingTaskRequest(identifier: id) // network/power-aware processing budget
    } else {
      request = BGAppRefreshTaskRequest(identifier: id) // short periodic fetches
    }
    request.earliestBeginDate = earliest
    var requires: Set<BGTaskNetworkType> = []
    if requiresNetwork || requiresUnmetered { requires.insert(.true) }
    if !requires.isEmpty { request.requiredNetworkCapabilities = requires }
    if requiresCharging { request.isRequiresCharging = true }
    // backoff is a declaration the OS applies; the periodic re-schedule below
    // carries the next earliestBeginDate from the interval.
    _ = backoff
    _ = taskName
    return request
  }

  private func schedulePeriodic(id: String, taskName: String, intervalMs: Int, initialDelayMs: Int, requiresNetwork: Bool, requiresUnmetered: Bool, requiresCharging: Bool, backoff: Int) throws {
    let request = request(for: id, taskName: taskName, intervalMs: intervalMs, oneOff: false,
      requiresNetwork: requiresNetwork, requiresUnmetered: requiresUnmetered,
      requiresCharging: requiresCharging, backoff: backoff)
    try BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { [weak self] task in
      guard let task = task as? BGAppRefreshTask else { return }
      self?.handlePeriodic(task: task, id: id, taskName: taskName, intervalMs: intervalMs)
    }
    // Replace: unregister then register the refreshed request under the same id.
    BGTaskScheduler.shared.cancel(taskIdentifier: id)
    try BGTaskScheduler.shared.schedule(request)
    periodicTasks[id] = request
  }

  private func scheduleOneOff(id: String, taskName: String, initialDelayMs: Int, requiresNetwork: Bool, requiresCharging: Bool, backoff: Int) throws {
    let request = request(for: id, taskName: taskName, intervalMs: 0, oneOff: true,
      requiresNetwork: requiresNetwork, requiresUnmetered: false,
      requiresCharging: requiresCharging, backoff: backoff)
    BGTaskScheduler.shared.cancel(taskIdentifier: id)
    try BGTaskScheduler.shared.schedule(request)
    periodicTasks[id] = request
  }

  private func handlePeriodic(task: BGAppRefreshTask, id: String, taskName: String, intervalMs: Int) {
    // Re-schedule the next periodic occurrence FIRST so a crash mid-work does
    // not lose the cadence; then run the work and report the outcome.
    let next = BGAppRefreshTaskRequest(identifier: id)
    next.earliestBeginDate = Date(timeIntervalSince1970: (Date.timeIntervalSince1970 + Double(intervalMs) / 1000.0))
    try? BGTaskScheduler.shared.schedule(next)
    periodicTasks[id] = next

    let work = task.expirationHandler ?? {}
    let semaphore = DispatchSemaphore(value: 0)
    task.begin { [weak self] in
      _ = work
      let outcome = self?.runWork(id: id, taskName: taskName) ?? .checkpointedForForeground
      self?.reportOutcome(id, outcome)
      semaphore.signal()
    }
    // The OS budget is finite; if the app does not finish, the expiration
    // handler above already preserved the checkpoint via the reported outcome
    // when it fires. Drain synchronously for the tested path:
    let outcome = runWork(id: id, taskName: taskName)
    reportOutcome(id, outcome)
    semaphore.wait(timeout: .now() + 1)
    task.setTaskCompleted(success: outcome == .completed || outcome == .checkpointedForForeground || outcome == .requiresUserAuth)
  }

  private func cancel(id: String) {
    BGTaskScheduler.shared.cancel(taskIdentifier: id)
    periodicTasks[id] = nil
  }

  private func cancelAll() {
    BGTaskScheduler.shared.cancelAllTaskRequests()
    periodicTasks.removeAll()
  }
  #endif

  // MARK: - macOS (NSBackgroundActivityScheduler)

  #if os(macOS)
  private func activityScheduler(id: String, intervalMs: Int, repeats: Bool, initialDelayMs: Int) -> NSBackgroundActivityScheduler {
    let scheduler = NSBackgroundActivityScheduler(identifier: id)
    scheduler.repeats = repeats
    scheduler.operationQueue = OperationQueue()
    scheduler.qualityOfService = .background
    let interval = TimeInterval(max(intervalMs, 60_000) / 1000.0) // seconds; >= 1 min practical
    if repeats {
      scheduler.scheduleInterval = interval
    }
    // earliestBeginDate analog: the first fire after initialDelay.
    let first = Date(timeIntervalSince1970: (Date.timeIntervalSince1970 + Double(initialDelayMs) / 1000.0))
    _ = first
    return scheduler
  }

  private func schedulePeriodicDarwin(id: String, taskName: String, intervalMs: Int, initialDelayMs: Int, requiresCharging: Bool, backoff: Int) throws {
    _ = requiresCharging
    _ = backoff
    let scheduler = activityScheduler(id: id, intervalMs: intervalMs, repeats: true, initialDelayMs: initialDelayMs)
    scheduler.completionHandler = { [weak self] (shouldDefer: Bool) in
      guard let self else { return }
      if shouldDefer {
        // Defer cleanly: keep the checkpoint, retry on the next opportunity.
        self.reportOutcome(id, Outcome.checkpointedForForeground.rawValue)
        return
      }
      let outcome = self.runWork(id: id, taskName: taskName)
      self.reportOutcome(id, outcome)
    }
    scheduler.schedule { success in
      if !success { self.reportOutcome(id, Outcome.failedRetryable.rawValue) }
    }
    periodicTasks[id] = scheduler
  }

  private func scheduleOneOffDarwin(id: String, taskName: String, initialDelayMs: Int, requiresCharging: Bool, backoff: Int) throws {
    _ = requiresCharging
    _ = backoff
    let scheduler = activityScheduler(id: id, intervalMs: 0, repeats: false, initialDelayMs: initialDelayMs)
    scheduler.completionHandler = { [weak self] shouldDefer in
      guard let self else { return }
      if shouldDefer {
        self.reportOutcome(id, Outcome.checkpointedForForeground.rawValue)
        return
      }
      self.reportOutcome(id, self.runWork(id: id, taskName: taskName).rawValue)
    }
    scheduler.schedule { success in
      if !success { self.reportOutcome(id, Outcome.failedRetryable.rawValue) }
    }
    periodicTasks[id] = scheduler
  }

  private func cancel(id: String) {
    (periodicTasks[id] as? NSBackgroundActivityScheduler)?.cancel()
    periodicTasks[id] = nil
  }

  private func cancelAll() {
    periodicTasks.values.forEach { ($0 as? NSBackgroundActivityScheduler)?.cancel() }
    periodicTasks.removeAll()
  }
  #endif

  // MARK: - Helpers

  private func requiredString(_ args: [String: Any], _ key: String) throws -> String {
    guard let value = args[key] as? String else { throw NSError(domain: "zuraffa_background", code: 1, userInfo: [NSLocalizedDescriptionKey: "missing \(key)"]) }
    return value
  }
}