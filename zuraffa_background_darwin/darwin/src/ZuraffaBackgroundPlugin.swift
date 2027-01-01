#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif
import Foundation

#if os(iOS)
import BackgroundTasks
import UIKit
#endif

/// The Darwin method-channel entry point: iOS BGTaskScheduler and macOS
/// NSBackgroundActivityScheduler behind one channel (`zuraffa_background`).
///
/// The Dart side (`MethodChannelZfaBackgroundPlatform` in `zuraffa_background`)
/// places/removes wakeups through this channel; finished wakeups are reported
/// back to Dart (`reportOutcome`) so the adapter's checkpoint ledger records
/// them, and a wakeup asks Dart to run the app's work through the `runWork`
/// entrypoint when no native hook is installed. The work hook (`workHandler`)
/// is an optional native fast path; when unset the Dart entrypoint runs the
/// app's work, and a wakeup with neither parks for the foreground tier
/// (`checkpointedForForeground`) without burning the retry budget.
///
/// Schedules are keyed by the task id (never the task name). iOS maps periodic
/// wakeups to `BGAppRefreshTaskRequest` (short fetches) or `BGProcessingTaskRequest`
/// (network/power constraints needing a longer budget) and re-schedules the next
/// periodic occurrence on start/completion; macOS maps to
/// `NSBackgroundActivityScheduler` (`repeats`, `interval`,
/// `qualityOfService`, `shouldDefer`). The Dart adapter is authoritative for
/// the registry/ledger; this target places/removes the OS registration and
/// reports outcomes.
public final class ZuraffaBackgroundPlugin: NSObject, FlutterPlugin {
  internal var channel: FlutterMethodChannel?
  private var workHandler: ((_ taskId: String, _ taskName: String) -> Int)?
  // id -> the live OS request/handle (observed by the Darwin test suite).
  internal var periodicTasks: [String: Any] = [:]
  // id -> the runtime schedule the handlers resolve (never the first
  // registration's capture, so a replacement is honored on the next fire).
  internal var taskMeta: [String: (taskName: String, intervalMs: Int, isPeriodic: Bool)] = [:]
  // Identifiers whose handler is registered — by the pre-launch hook only
  // (issue #174); a second registration for the same identifier terminates
  // the app, so it happens once per id, before launch.
  internal var registeredHandlers: Set<String> = []
  // id -> the registration epoch the live work reports with (mcp:88); a stale
  // report from a superseded/cancelled registration is rejected by Dart.
  // Internal so the Darwin test suite can assert it (like periodicTasks/taskMeta).
  internal var taskEpoch: [String: Int] = [:]
  // id -> the channel of the Flutter engine whose ledger owns the id (PR #202
  // review): the handler registry stays shared, but a later register(with:)
  // on another engine must not redirect an earlier engine's wakeups — every
  // native-to-Dart call routes through the owning engine's channel.
  private var idChannels: [String: FlutterMethodChannel] = [:]
  // Serializes the resubmit ownership check-and-submit with a registration
  // change: a stale wakeup must not replace a newer request or alter its
  // earliest-begin. Held by the register path (place/schedule + epoch) and by
  // resubmitOneOff; the platform-specific schedule funcs are only reached
  // through these two lock holders.
  private let registrationLock = NSLock()

  /// The Dart wire enum indices (BackgroundRunOutcomeWire) — keep in sync.
  /// Internal so the Darwin test suite asserts against the plugin's real enum
  /// (fix: no test-local copy that could drift).
  internal enum Outcome: Int32 {
    case completed = 0
    case checkpointedForForeground = 1
    case requiresUserAuth = 2
    case failedRetryable = 3
  }

  /// Gates the single run/report/completion path for a wakeup: expiration and
  /// the work completion must not both report or complete the task twice.
  /// `tryFinish()` is the single atomic arbiter — exactly one caller wins.
  internal final class CompletionGate {
    private let lock = NSLock()
    private var _finished = false
    var finished: Bool {
      lock.lock(); defer { lock.unlock() }
      return _finished
    }
    /// Atomically marks the gate finished. Returns `true` for the caller that
    /// wins the race (the one completion path) and `false` if it had already
    /// finished (expiration or a prior work completion won).
    @discardableResult
    func tryFinish() -> Bool {
      lock.lock(); defer { lock.unlock() }
      if _finished { return false }
      _finished = true
      return true
    }
  }

  /// The earliest begin date: `now` plus the initial delay. Shared by the iOS
  /// recurrence and the macOS first-fire so both compute it the same way
  /// (fix: `Date.timeIntervalSince1970` is an instance property, not static).
  /// Internal so the Darwin test suite exercises the real computation.
  static func earliestBeginDate(initialDelayMs: Int, now: Date = Date()) -> Date {
    now.addingTimeInterval(TimeInterval(initialDelayMs) / 1000.0)
  }

  /// Registry bookkeeping shared by the OS placement paths and the Darwin test
  /// suite (fix: tests drive the plugin's real registry, not a test-local
  /// dictionary).
  internal func setScheduled(id: String, request: Any, taskName: String, intervalMs: Int, isPeriodic: Bool) {
    periodicTasks[id] = request
    taskMeta[id] = (taskName, intervalMs, isPeriodic)
  }

  internal func clearScheduled(id: String) {
    periodicTasks[id] = nil
    taskMeta[id] = nil
  }

  /// The single plugin instance the channel and the pre-launch hook share
  /// (issue #174): the hook must populate the same handler registry the
  /// channel consults, or post-launch scheduling would miss it.
  private static let shared = ZuraffaBackgroundPlugin()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = shared
    // Construct the channel from the registrar's binary messenger and register a
    // forwarding closure (fix: FlutterMethodCallHandler is a callback type, not
    // a protocol, so it cannot be a conformance; setMethodCallHandler takes a
    // callback, not a plugin instance).
    #if os(macOS)
    let messenger = registrar.messenger
#else
    let messenger = registrar.messenger()
#endif
    let channel = FlutterMethodChannel(name: "zuraffa_background", binaryMessenger: messenger)
    plugin.channel = channel
    channel.setMethodCallHandler { call, result in plugin.handle(call, result: result, channel: channel) }
  }

  // MARK: - Method channel (Dart -> native)

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, channel: FlutterMethodChannel? = nil) {
    let args = call.arguments as? [String: Any]
    // PR #202 review: the channel that received the call is the engine whose
    // ledger is scheduling; bind each id to it so a later register(with:) on
    // another engine cannot redirect this engine's wakeups.
    let boundChannel = channel ?? self.channel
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
        let epoch = (args["epoch"] as? NSNumber)?.intValue ?? 0
        registrationLock.lock()
        defer { registrationLock.unlock() }
        #if os(iOS)
        // Issue #174 gate: never register lazily post-launch — an id whose
        // handler was not registered pre-launch fails closed with
        // UNREGISTERED_ID instead of making iOS terminate the app.
        if let error = unregisteredIDError(for: id) { return result(error) }
        if let boundChannel = boundChannel { idChannels[id] = boundChannel }
        try schedulePeriodic(id: id, taskName: taskName, intervalMs: intervalMs,
          initialDelayMs: initialDelayMs, requiresNetwork: requiresNetwork,
          requiresUnmetered: requiresUnmetered, requiresCharging: requiresCharging,
          backoff: backoff)
        #elseif os(macOS)
        try schedulePeriodicDarwin(id: id, taskName: taskName, intervalMs: intervalMs,
          initialDelayMs: initialDelayMs, requiresCharging: requiresCharging, backoff: backoff)
        #endif
        // Recorded only after the OS placement succeeds: a rejected submit must
        // not poison the epoch of the still-live prior registration (fix #178).
        // The epoch is recorded under the same lock as the placement, so a
        // resubmit's ownership check-and-submit is serialized with it.
        taskEpoch[id] = epoch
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
        let epoch = (args["epoch"] as? NSNumber)?.intValue ?? 0
        let requiresUnmetered = args["requiresUnmetered"] as? Bool ?? false
        registrationLock.lock()
        defer { registrationLock.unlock() }
        #if os(iOS)
        // Issue #174 gate: same fail-closed UNREGISTERED_ID as registerPeriodic.
        if let error = unregisteredIDError(for: id) { return result(error) }
        if let boundChannel = boundChannel { idChannels[id] = boundChannel }
        try scheduleOneOff(id: id, taskName: taskName, initialDelayMs: initialDelayMs,
          requiresNetwork: requiresNetwork, requiresUnmetered: requiresUnmetered, requiresCharging: requiresCharging, backoff: backoff)
        #elseif os(macOS)
        try scheduleOneOffDarwin(id: id, taskName: taskName, initialDelayMs: initialDelayMs,
          requiresCharging: requiresCharging, backoff: backoff)
        #endif
        // Recorded only after the OS placement succeeds: a rejected submit must
        // not poison the epoch of the still-live prior registration (fix #178).
        // The epoch is recorded under the same lock as the placement, so a
        // resubmit's ownership check-and-submit is serialized with it.
        taskEpoch[id] = epoch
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
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Outcome reporting and work (native -> Dart, and the work entrypoint)

  /// The channel of the engine whose ledger owns `id` (PR #202 review): the
  /// shared plugin instance keeps the handler registry shared, but a later
  /// `register(with:)` on another engine must not redirect this id's wakeups.
  private func routingChannel(for id: String) -> FlutterMethodChannel? {
    idChannels[id] ?? self.channel
  }

  private func reportOutcome(_ taskId: String, _ code: Outcome, _ epoch: Int) {
    let target = routingChannel(for: taskId)
    // Main-queue dispatch: Flutter's platform-channel threading contract.
    DispatchQueue.main.async {
      target?.invokeMethod("reportOutcome", arguments: ["id": taskId, "outcome": code.rawValue, "epoch": epoch])
    }
  }

/// Ack predicate (fix #182): the Dart ledger acknowledges a report with a
  /// non-error result. `FlutterError` and `NSError` are non-acks, and so is
  /// the `FlutterMethodNotImplemented` sentinel a channel answers with when the
  /// Dart side did not implement `reportOutcome` — treating that sentinel as
  /// an ack would drop failed checkpoints and complete a wakeup as success.
  /// Internal pure so the Darwin test suite pins the exact predicate (the
  /// file's convention: internal pure helpers are test seams).
  static func isAckedResult(_ result: Any?) -> Bool {
    !(result is FlutterError) && !(result is NSError) && (result as AnyObject) !== FlutterMethodNotImplemented
  }

  /// Ack-aware outcome reporting (fix #6, #182): invokes the channel with a
  /// result callback on the MAIN queue — Flutter's platform-channel threading
  /// contract; the wakeup handlers run on the OS/task queue — and reports
  /// whether the Dart ledger acknowledged the write, so the caller completes
  /// the wakeup only after the ledger recorded it and can retry when it did
  /// not. The Dart side acks (success) after recording and errors (non-ack)
  /// if the ledger write threw; a stale report is acked but not recorded. A
  /// non-ack (including `FlutterMethodNotImplemented`) => the caller
  /// retries/defers rather than completing as success.
  internal func reportOutcomeAcked(_ taskId: String, _ code: Outcome, _ epoch: Int, completion: @escaping (Bool) -> Void) {
    // Main-queue dispatch: Flutter's platform-channel threading contract
    // (fix #182 — the wakeup handlers run off-main; invoking the channel off
    // main violates the contract). Mirrors the existing `reportOutcome` dispatch.
    DispatchQueue.main.async {
      guard let target = self.routingChannel(for: taskId) else { completion(false); return }
      target.invokeMethod("reportOutcome", arguments: ["id": taskId, "outcome": code.rawValue, "epoch": epoch]) { result in
        completion(Self.isAckedResult(result))
      }
    }
  }

  /// Runs a wakeup's work: the native hook when installed, else the Dart
  /// `runWork` entrypoint (fix: a reachable work hook — the app-facing Dart
  /// layer implements `onRunWork`). No engine/channel or a Dart side that did
  /// not implement it parks for the foreground tier (genuinely unconfigured).
  private func runWork(id: String, taskName: String, completion: @escaping (Outcome) -> Void) {
    if let handler = workHandler {
      completion(Outcome(rawValue: Int32(handler(id, taskName))) ?? .checkpointedForForeground)
      return
    }
    guard let target = routingChannel(for: id) else {
      completion(.checkpointedForForeground)
      return
    }
    // The channel invocation runs on the main queue (Flutter's platform-channel
    // threading contract); the synchronous native workHandler above stays off it.
    DispatchQueue.main.async {
      target.invokeMethod("runWork", arguments: ["id": id, "taskName": taskName]) { result in
        if let code = result as? Int, let outcome = Outcome(rawValue: Int32(code)) {
          completion(outcome)
        } else {
          completion(.checkpointedForForeground)
        }
      }
    }
  }

  /// #221: whether a wakeup completes success. A periodic parks on
  /// checkpointed/requires-user-auth (its next occurrence is pre-scheduled, so
  /// no retry is burned) and needs the ledger acked (fix #6); a one-off
  /// completes success ONLY when the work actually ran (.completed) and the
  /// ledger acked — a parked, requires-auth, or unacked one-off is a failure
  /// that must be resubmitted, never consumed as success.
  internal static func completesSuccess(isPeriodic: Bool, outcome: Outcome, acked: Bool) -> Bool {
    guard acked else { return false }
    if isPeriodic {
      return outcome == .completed || outcome == .checkpointedForForeground || outcome == .requiresUserAuth
    }
    return outcome == .completed
  }

  /// #221: whether a wakeup must be resubmitted before completing false. The
  /// OS retries a one-off only via a new submit before `setTaskCompleted(false)`
  /// and a one-off has no next occurrence, so any one-off that did not complete
  /// success is resubmitted with its stored constraints; a periodic keeps its
  /// pre-scheduled cadence and needs no resubmit.
  internal static func needsResubmit(isPeriodic: Bool, success: Bool) -> Bool {
    !isPeriodic && !success
  }

  // MARK: - iOS (BGTaskScheduler)

  #if os(iOS)
  /// Builds the OS request. One-off or constrained work uses a processing
  /// request (which carries the network/power constraints); an unconstrained
  /// periodic uses an app-refresh request. (fix: the old code set non-existent
  /// request properties and always used app-refresh.)
  private func makeRequest(id: String, taskName: String, intervalMs: Int, initialDelayMs: Int, oneOff: Bool, requiresNetwork: Bool, requiresUnmetered: Bool, requiresCharging: Bool, backoff: Int) -> BGTaskRequest {
    let constrained = requiresNetwork || requiresUnmetered || requiresCharging
    let request: BGTaskRequest
    if oneOff || constrained {
      let processing = BGProcessingTaskRequest(identifier: id)
      processing.requiresNetworkConnectivity = requiresNetwork || requiresUnmetered
      processing.requiresExternalPower = requiresCharging
      request = processing
    } else {
      request = BGAppRefreshTaskRequest(identifier: id)
    }
    request.earliestBeginDate = Self.earliestBeginDate(initialDelayMs: initialDelayMs)
    // backoff/taskName are declarations the adapter owns; the next occurrence
    // carries the interval.
    _ = backoff
    _ = taskName
    return request
  }

  /// Registers the id's handler ONCE (a second registration for the same
  /// identifier terminates the app) with a type-erased handler that dispatches
  /// on the scheduled task type, so a one-off never depends on a prior
  /// periodic registration. Pre-launch hook path only (issue #174): the channel
  /// never registers lazily — scheduling an unregistered id fails closed with
  /// UNREGISTERED_ID instead.
  private func registerHandler(for id: String) throws {
    guard registeredHandlers.insert(id).inserted else { return }
    BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { [weak self] task in
      guard let self else { return }
      if let processing = task as? BGProcessingTask {
        self.handleProcessing(task: processing, id: id)
      } else if let refresh = task as? BGAppRefreshTask {
        self.handlePeriodic(task: refresh, id: id)
      }
    }
  }

  /// Pre-launch registration hook (issue #174): call from
  /// `AppDelegate.didFinishLaunchingWithOptions` BEFORE it returns, e.g.
  ///   do {
  ///     try ZuraffaBackgroundPlugin.registerTaskIdentifiers(["com.example.fetch"])
  ///   } catch {
  ///     // didFinishLaunchingWithOptions cannot propagate the error: log it and
  ///     // continue — a rejected id fails closed later (UNREGISTERED_ID)
  ///     // instead of terminating the app.
  ///   }
  /// Registers each id's BGTaskScheduler handler while the app is still
  /// launching. An id missing from Info.plist's
  /// BGTaskSchedulerPermittedIdentifiers is rejected (thrown) — registering or
  /// scheduling it after launch would make iOS terminate the app.
  public static func registerTaskIdentifiers(_ ids: [String]) throws {
    try shared.registerTaskIdentifiers(ids)
  }

  /// Instance form the static hook delegates to (and the tests drive); the
  /// plugin's real registry is the source of truth.
  internal func registerTaskIdentifiers(_ ids: [String]) throws {
    let permitted = permittedIdentifiers()
    let rejected = ids.filter { !permitted.contains($0) }
    guard rejected.isEmpty else {
      throw NSError(domain: "zuraffa_background", code: 2, userInfo: [NSLocalizedDescriptionKey: "not permitted in Info.plist BGTaskSchedulerPermittedIdentifiers: \(rejected.joined(separator: ", "))"])
    }
    for id in ids { try registerHandler(for: id) }
  }

  /// Info.plist BGTaskSchedulerPermittedIdentifiers, cached after first read.
  private func permittedIdentifiers() -> Set<String> {
    if let cached = _permittedIdentifiers { return cached }
    let ids = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]) ?? []
    _permittedIdentifiers = Set(ids)
    return _permittedIdentifiers!
  }

  private var _permittedIdentifiers: Set<String>?

  /// The issue #174 gate: nil when the id's handler was registered pre-launch,
  /// else the typed UNREGISTERED_ID FlutterError. The channel returns it (instead
  /// of lazily calling BGTaskScheduler.register, which terminates the app) when
  /// Dart schedules an unregistered identifier after launch.
  internal func unregisteredIDError(for id: String) -> FlutterError? {
    guard !registeredHandlers.contains(id) else { return nil }
    return FlutterError(code: "UNREGISTERED_ID", message: "Task id \"\(id)\" was not registered before launch: call ZuraffaBackgroundPlugin.registerTaskIdentifiers([\(id)]) from AppDelegate.didFinishLaunchingWithOptions and list the id in Info.plist BGTaskSchedulerPermittedIdentifiers before scheduling.", details: nil)
  }

  private func schedulePeriodic(id: String, taskName: String, intervalMs: Int, initialDelayMs: Int, requiresNetwork: Bool, requiresUnmetered: Bool, requiresCharging: Bool, backoff: Int) throws {
    // Precondition (issue #174 gate): the id's handler was registered
    // pre-launch; the channel enforces it and returns UNREGISTERED_ID otherwise.
    let request = makeRequest(id: id, taskName: taskName, intervalMs: intervalMs, initialDelayMs: initialDelayMs, oneOff: false, requiresNetwork: requiresNetwork, requiresUnmetered: requiresUnmetered, requiresCharging: requiresCharging, backoff: backoff)
    // Submit under the same id; BGTaskScheduler.submit replaces an existing
    // request with the same identifier, so a rejected submit leaves the prior
    // registration intact (fix #8: preserve the accepted request on
    // replacement failure) — no cancel-then-submit window. The handler stays
    // registered once (re-registering terminates the app).
    try BGTaskScheduler.shared.submit(request)
    setScheduled(id: id, request: request, taskName: taskName, intervalMs: intervalMs, isPeriodic: true)
    // The id is now known to Dart: run any task retained from a cold launch.
    flushRetained(id: id)
  }

  private func scheduleOneOff(id: String, taskName: String, initialDelayMs: Int, requiresNetwork: Bool, requiresUnmetered: Bool, requiresCharging: Bool, backoff: Int) throws {
    // Precondition (issue #174 gate): the id's handler was registered
    // pre-launch; the channel enforces it and returns UNREGISTERED_ID otherwise.
    let request = makeRequest(id: id, taskName: taskName, intervalMs: 0, initialDelayMs: initialDelayMs, oneOff: true, requiresNetwork: requiresNetwork, requiresUnmetered: requiresUnmetered, requiresCharging: requiresCharging, backoff: backoff)
    // Submit under the same id; BGTaskScheduler.submit replaces an existing
    // request with the same identifier, so a rejected submit leaves the prior
    // registration intact (fix #8: preserve the accepted request on
    // replacement failure) — no cancel-then-submit window. The handler stays
    // registered once (re-registering terminates the app).
    try BGTaskScheduler.shared.submit(request)
    setScheduled(id: id, request: request, taskName: taskName, intervalMs: 0, isPeriodic: false)
    flushRetained(id: id)
  }

  // id -> consecutive parked resubmits, for the bounded increasing delay (a
  // fixed 1s resubmit loop would re-fire the same parked result forever when
  // no handler is installed or the task needs user auth).
  private var oneOffParkedResubmits: [String: Int] = [:]

  /// Resubmits a one-off with the constraints of its stored request and a fresh
  /// earliest-begin so the OS retries the work (fix #221: the OS retries a
  /// one-off only via a new submit before setTaskCompleted(false), and a one-off
  /// has no next occurrence). Rebuilds rather than reusing the stored request
  /// object because a retry needs a valid, non-stale earliest-begin.
  ///
  /// Takes the caller's `fireEpoch` and verifies the caller still owns the
  /// registration (`taskEpoch[id] == fireEpoch` and a stored request is present)
  /// before rebuilding or submitting, so a superseded run cannot replace a newer
  /// registration or alter its earliest-begin (review finding @5111422849). The
  /// check-and-submit runs under `registrationLock`, the same lock the register
  /// path holds, so it is serialized with registration changes. Returns whether
  /// a replacement is live; when the fresh submit is rejected it re-submits the
  /// stored request as recovery (preserving its constraints) and, if that is
  /// rejected too, keeps the stored request rather than dropping it and returns
  /// false — the caller records the ledger (review finding @5111422861; the
  /// Dart adapter does not re-place on failedRetryable, so the native re-submit
  /// is the re-placement). Applies a bounded increasing delay for repeated
  /// parked outcomes so a one-off that cannot finish in the background does not
  /// resubmit on a tight 1s loop (review finding @5111422868).
  @discardableResult
  private func resubmitOneOff(id: String, fireEpoch: Int, outcome: Outcome) -> Bool {
    registrationLock.lock()
    defer { registrationLock.unlock() }
    // Ownership gate: a stale run (superseded registration) must not replace a
    // newer request or alter its earliest-begin.
    guard taskEpoch[id] == fireEpoch,
          let stored = periodicTasks[id] as? BGProcessingTaskRequest else { return false }
    let parked = outcome == .checkpointedForForeground || outcome == .requiresUserAuth
    var delayMs = 1_000
    if parked {
      let n = (oneOffParkedResubmits[id] ?? 0) + 1
      oneOffParkedResubmits[id] = n
      switch n {
      case 1: delayMs = 1_000
      case 2: delayMs = 5_000
      case 3: delayMs = 30_000
      default: delayMs = 300_000 // capped; bounded retries
      }
    } else {
      oneOffParkedResubmits[id] = nil
    }
    let next = BGProcessingTaskRequest(identifier: id)
    next.requiresNetworkConnectivity = stored.requiresNetworkConnectivity
    next.requiresExternalPower = stored.requiresExternalPower
    next.earliestBeginDate = Self.earliestBeginDate(initialDelayMs: delayMs, now: Date())
    do {
      try BGTaskScheduler.shared.submit(next)
      periodicTasks[id] = next
      return true
    } catch {
      // Recovery: re-submit the stored request (preserves its constraints) so
      // a rejected replacement does not drop the wakeup (review finding
      // @5111422861). If that is rejected too, keep the stored request rather
      // than deleting it and report false; the caller records the ledger.
      do {
        try BGTaskScheduler.shared.submit(stored)
        periodicTasks[id] = stored
        return true
      } catch {
        periodicTasks[id] = stored
        return false
      }
    }
  }

  // Delivered tasks whose id has no runtime meta yet (cold launch before the
  // app re-registered the id): retained and run once the meta is restored, so
  // a request that survived process termination still executes after relaunch
  // (PR #202 review). Each expires on its own if the meta never arrives.
  private var retainedPeriodicTasks: [String: BGAppRefreshTask] = [:]
  private var retainedProcessingTasks: [String: BGProcessingTask] = [:]

  private func retainPeriodic(task: BGAppRefreshTask, id: String) {
    task.expirationHandler = { [weak self, weak task] in
      guard let self, let task else { return }
      self.retainedPeriodicTasks[id] = nil
      task.setTaskCompleted(success: false)
    }
    self.retainedPeriodicTasks[id] = task
  }

  private func retainProcessing(task: BGProcessingTask, id: String) {
    task.expirationHandler = { [weak self, weak task] in
      guard let self, let task else { return }
      self.retainedProcessingTasks[id] = nil
      task.setTaskCompleted(success: false)
    }
    self.retainedProcessingTasks[id] = task
  }

  /// Run what was retained for `id` once the app re-registered it: the same
  /// path a live fire takes, including the next-occurrence resubmission.
  private func flushRetained(id: String) {
    if let task = self.retainedPeriodicTasks.removeValue(forKey: id) {
      handlePeriodic(task: task, id: id)
    }
    if let task = self.retainedProcessingTasks.removeValue(forKey: id) {
      handleProcessing(task: task, id: id)
    }
  }

  private func handlePeriodic(task: BGAppRefreshTask, id: String) {
    guard let meta = taskMeta[id] else {
      // Cold launch before the app re-registered the id: retain the delivered
      // task and run it once the meta is restored instead of completing it
      // false (PR #202 review).
      retainPeriodic(task: task, id: id)
      return
    }
    guard meta.isPeriodic else {
      task.setTaskCompleted(success: false)
      return
    }
    let fireEpoch = taskEpoch[id] ?? 0
    // Re-schedule the next occurrence FIRST so a crash mid-work does not lose
    // the cadence; the interval is read fresh from the runtime meta (fix: do
    // not retain the first registration's interval). Submitted WITHOUT a prior
    // cancel: submit replaces a same-id request, so a rejected submit leaves
    // the prior registration intact (no cancel-then-submit window that could
    // lose the existing request on a rejected submit).
    let next = BGAppRefreshTaskRequest(identifier: id)
    next.earliestBeginDate = Self.earliestBeginDate(initialDelayMs: meta.intervalMs, now: Date())
    do {
      try BGTaskScheduler.shared.submit(next)
      periodicTasks[id] = next
    } catch {
      // Submission rejected: do not record a request the OS did not accept
      // (it would show as scheduled with no accepted request). Report
      // failedRetryable so the Dart adapter re-places the wakeup (recovery);
      // the current occurrence is retried rather than silently dropped.
      periodicTasks[id] = nil
      taskMeta[id] = nil
      self.reportOutcome(id, .failedRetryable, fireEpoch)
      task.setTaskCompleted(success: false)
      return
    }

    // Run and report ONCE: the expirationHandler and the work completion race
    // and both funnel through the atomic gate — only the first wins, so a
    // wakeup can never report twice or complete twice (fix: tryFinish is the
    // single arbiter; the old code separated the finished read from the finish
    // write and could double-report). runWork is invoked directly (no obsolete
    // begin-handler API, which does not exist on BGTask); the task is completed
    // by whichever path wins the gate.
    let gate = CompletionGate()
    task.expirationHandler = { [weak self, weak task] in
      guard let self, let task else { return }
      guard gate.tryFinish() else { return }
      self.reportOutcome(id, .checkpointedForForeground, fireEpoch) // park, checkpoint kept, no retry burned
      task.setTaskCompleted(success: true)
    }
    self.runWork(id: id, taskName: meta.taskName) { outcome in
      guard gate.tryFinish() else { return }
      self.reportOutcomeAcked(id, outcome, fireEpoch) { acked in
        let success = outcome == .completed || outcome == .checkpointedForForeground || outcome == .requiresUserAuth
        if acked {
          task.setTaskCompleted(success: success)
        } else {
          // Ledger not acknowledged (write failed): fail the task so the OS
          // retries it rather than completing as success (fix #6).
          task.setTaskCompleted(success: false)
        }
      }
    }
  }

  private func handleProcessing(task: BGProcessingTask, id: String) {
    guard let meta = taskMeta[id] else {
      // Cold launch before the app re-registered the id: retain (PR #202 review).
      retainProcessing(task: task, id: id)
      return
    }
    let fireEpoch = taskEpoch[id] ?? 0
    // A periodic processing task (network/charging constrained) must reschedule
    // its next occurrence with the preserved constraints and the current
    // interval before running work, so the cadence survives (fix: the old guard
    // rejected every periodic processing task and it completed unfinished).
    // Submitted WITHOUT a prior cancel: submit replaces a same-id request, so a
    // rejected submit leaves the prior registration intact (no cancel window).
    if meta.isPeriodic, let stored = periodicTasks[id] as? BGProcessingTaskRequest {
      let next = BGProcessingTaskRequest(identifier: id)
      next.requiresNetworkConnectivity = stored.requiresNetworkConnectivity
      next.requiresExternalPower = stored.requiresExternalPower
      next.earliestBeginDate = Self.earliestBeginDate(initialDelayMs: meta.intervalMs, now: Date())
      do {
        try BGTaskScheduler.shared.submit(next)
        periodicTasks[id] = next
      } catch {
        // Submission rejected: do not record an unscheduled registration.
        // Report failedRetryable so the Dart adapter re-places the wakeup
        // (recovery); the current occurrence is retried, not silently dropped.
        periodicTasks[id] = nil
        taskMeta[id] = nil
        self.reportOutcome(id, .failedRetryable, fireEpoch)
        task.setTaskCompleted(success: false)
        return
      }
    }
    // Run and report ONCE through the atomic gate — exactly one of
    // expirationHandler / work completion reports and completes the task (fix:
    // tryFinish is the single arbiter; the old code could double-report).
    let gate = CompletionGate()
    task.expirationHandler = { [weak self, weak task] in
      guard let self, let task else { return }
      guard gate.tryFinish() else { return }
      if meta.isPeriodic {
        // Periodic park: checkpoint kept, no retry burned, cadence preserved.
        self.reportOutcome(id, .checkpointedForForeground, fireEpoch)
        task.setTaskCompleted(success: true)
      } else {
        // One-off expiry (#221): the request is consumed whether or not the
        // work ran. Resubmit with the stored constraints first (the OS retries
        // a one-off only via a new submit before setTaskCompleted(false)), then
        // report failure and complete false — never success for a consumed
        // one-off that did not run. resubmitOneOff returns whether a
        // replacement is live and, on a rejected fresh submit, re-submits the
        // stored request as recovery (review finding @5111422861); the ledger
        // report below records the failed attempt either way (the Dart adapter
        // does not re-place on it — the native re-submit is the re-placement).
        self.resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: .checkpointedForForeground)
        self.reportOutcome(id, .failedRetryable, fireEpoch)
        task.setTaskCompleted(success: false)
      }
    }
    self.runWork(id: id, taskName: meta.taskName) { outcome in
      guard gate.tryFinish() else { return }
      self.reportOutcomeAcked(id, outcome, fireEpoch) { acked in
        // #221: a one-off completes success only when the work ran (.completed)
        // and the ledger acked; a parked/requires-auth one-off, or an unacked
        // one, is a failure resubmitted with its stored constraints before
        // completing false — never consumed as success. Periodic keeps its park
        // semantics (next occurrence pre-scheduled; no resubmit needed) and is
        // unacked-failed as before (fix #6).
        let success = Self.completesSuccess(isPeriodic: meta.isPeriodic, outcome: outcome, acked: acked)
        if success {
          // A one-off that completed success must not leave a pending resubmit
          // that could re-run the work (review finding @5111422868: foreground
          // completion cancels the pending request) — and only when this wakeup
          // still owns the registration, so a superseded one cannot cancel a
          // newer re-registration. A periodic keeps its cadence.
          if !meta.isPeriodic, self.taskEpoch[id] == fireEpoch {
            self.cancel(id: id)
          }
          task.setTaskCompleted(success: true)
        } else {
          if Self.needsResubmit(isPeriodic: meta.isPeriodic, success: false) {
            // resubmitOneOff re-submits with the stored constraints and, on a
            // rejected fresh submit, re-submits the stored request as recovery
            // (review finding @5111422861); the ledger already records `outcome`
            // via reportOutcomeAcked above, and the native re-submit is the
            // re-placement (the Dart adapter does not re-place on it).
            self.resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: outcome)
          }
          task.setTaskCompleted(success: false)
        }
      }
    }
  }

  private func cancel(id: String) {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
    clearScheduled(id: id)
    taskEpoch[id] = nil
    // A cancelled id must not run a task retained from a cold launch.
    retainedPeriodicTasks[id] = nil
    retainedProcessingTasks[id] = nil
  }

  private func cancelAll() {
    // Scope to this plugin's periodic ids only — a blanket cancel-all would
    // wipe the host app's own BGTask registrations (fix).
    for id in periodicTasks.keys {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
    }
    periodicTasks.removeAll()
    taskMeta.removeAll()
    taskEpoch.removeAll()
    // A cancelled-all id must not run a task retained from a cold launch.
    retainedPeriodicTasks.removeAll()
    retainedProcessingTasks.removeAll()
  }
  #endif

  // MARK: - macOS (NSBackgroundActivityScheduler)

  #if os(macOS)
  private func activityScheduler(id: String, intervalMs: Int, repeats: Bool, initialDelayMs: Int) -> NSBackgroundActivityScheduler {
    let scheduler = NSBackgroundActivityScheduler(identifier: id)
    scheduler.repeats = repeats
    scheduler.qualityOfService = .background
    let interval = TimeInterval(max(intervalMs, 60_000)) / 1000.0 // seconds; >= 1 min practical
    if repeats {
      scheduler.interval = interval
    }
    // NSBackgroundActivityScheduler exposes no earliest-begin or constraint
    // API, so macOS cannot enforce initialDelay or the network/charging
    // constraints (disclosed limitation, not silently dropped): the cadence is
    // the closest equivalent the OS offers.
    _ = initialDelayMs
    return scheduler
  }

  private func schedulePeriodicDarwin(id: String, taskName: String, intervalMs: Int, initialDelayMs: Int, requiresCharging: Bool, backoff: Int) throws {
    // Replace by id: invalidate any prior scheduler so it cannot fire after the
    // new one takes over (fix: the old code leaked the previous
    // NSBackgroundActivityScheduler and could double-fire).
    (periodicTasks[id] as? NSBackgroundActivityScheduler)?.invalidate()
    let scheduler = activityScheduler(id: id, intervalMs: intervalMs, repeats: true, initialDelayMs: initialDelayMs)
    setScheduled(id: id, request: scheduler, taskName: taskName, intervalMs: intervalMs, isPeriodic: true)
    scheduler.schedule { [weak self, weak scheduler] completion in
      guard let self, let scheduler else {
        completion(.deferred)
        return
      }
      if scheduler.shouldDefer {
        // Defer cleanly: keep the checkpoint, retry on the next opportunity.
        self.reportOutcome(id, .checkpointedForForeground, self.taskEpoch[id] ?? 0)
        completion(.deferred)
        return
      }
      // Read the LIVE meta/epoch when firing, not the captured first
      // registration's, so a replacement is honored (fix: stale taskName/fireEpoch).
      let taskName = self.taskMeta[id]?.taskName ?? taskName
      let fireEpoch = self.taskEpoch[id] ?? 0
      self.runWork(id: id, taskName: taskName) { outcome in
        self.reportOutcomeAcked(id, outcome, fireEpoch) { acked in
          if acked {
            completion(.finished)
          } else {
            self.reportOutcome(id, .failedRetryable, fireEpoch)
            completion(.deferred)
          }
        }
      }
    }
  }

  private func scheduleOneOffDarwin(id: String, taskName: String, initialDelayMs: Int, requiresCharging: Bool, backoff: Int) throws {
    // Replace by id: invalidate any prior scheduler so it cannot fire after the
    // new one takes over (fix: the old code leaked the previous
    // NSBackgroundActivityScheduler).
    (periodicTasks[id] as? NSBackgroundActivityScheduler)?.invalidate()
    let scheduler = activityScheduler(id: id, intervalMs: 0, repeats: false, initialDelayMs: initialDelayMs)
    setScheduled(id: id, request: scheduler, taskName: taskName, intervalMs: 0, isPeriodic: false)
    scheduler.schedule { [weak self, weak scheduler] completion in
      guard let self, let scheduler else {
        completion(.deferred)
        return
      }
      if scheduler.shouldDefer {
        self.reportOutcome(id, .checkpointedForForeground, self.taskEpoch[id] ?? 0)
        completion(.deferred)
        return
      }
      // Read the LIVE meta/epoch when firing, not the captured first
      // registration's (fix: stale taskName/fireEpoch).
      let taskName = self.taskMeta[id]?.taskName ?? taskName
      let fireEpoch = self.taskEpoch[id] ?? 0
      self.runWork(id: id, taskName: taskName) { outcome in
        self.reportOutcomeAcked(id, outcome, fireEpoch) { acked in
          if acked {
            // #221 parity (review finding: apply the shared success rule on
            // macOS too, outside diff line 734): a one-off completes success
            // only when the work ran and the ledger acked; a parked /
            // requires-auth outcome defers instead of finishing, so the wakeup
            // is retried rather than consumed as success.
            let success = Self.completesSuccess(isPeriodic: false, outcome: outcome, acked: acked)
            completion(success ? .finished : .deferred)
          } else {
            self.reportOutcome(id, .failedRetryable, fireEpoch)
            completion(.deferred)
          }
        }
      }
    }
  }

  private func cancel(id: String) {
    (periodicTasks[id] as? NSBackgroundActivityScheduler)?.invalidate()
    clearScheduled(id: id)
    taskEpoch[id] = nil
  }

  private func cancelAll() {
    periodicTasks.values.forEach { ($0 as? NSBackgroundActivityScheduler)?.invalidate() }
    periodicTasks.removeAll()
    taskMeta.removeAll()
    taskEpoch.removeAll()
  }
  #endif

  // MARK: - Helpers

  private func requiredString(_ args: [String: Any], _ key: String) throws -> String {
    guard let value = args[key] as? String else { throw NSError(domain: "zuraffa_background", code: 1, userInfo: [NSLocalizedDescriptionKey: "missing \(key)"]) }
    return value
  }
}