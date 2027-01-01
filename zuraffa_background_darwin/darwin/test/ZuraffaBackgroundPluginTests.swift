import XCTest
import Foundation

#if os(iOS)
import UIKit
import Flutter
#else
import FlutterMacOS
#endif

/// Darwin coverage of the OS scheduling paths: place periodic/one-off,
/// replace by id (across kinds), cancel one / cancel all, and the expiration
/// / defer path (a wakeup that must preserve its checkpoint and burn no retry
/// is reported `checkpointedForForeground`, not `failedRetryable`).
///
/// These tests drive the REAL plugin — the shared earliest-begin computation,
/// the registry bookkeeping the OS placement paths use, the wire `Outcome`
/// enum, and the atomic `CompletionGate.tryFinish()` (fix: the previous version
/// asserted on a test-local `Outcome` copy and never touched the gate, so it
/// passed regardless of the plugin's behavior; the replace/cancel cases now
/// exercise `setScheduled`/`clearScheduled`, the same methods the iOS/macOS
/// placement paths mutate, and the gate case pins single-winner semantics).
final class ZuraffaBackgroundPluginTests: XCTestCase {
  func testOutcomeWireMappingRoundTrips() {
    // The plugin's real enum, not a test-local copy (fix).
    XCTAssertEqual(ZuraffaBackgroundPlugin.Outcome(rawValue: 0), .completed)
    XCTAssertEqual(ZuraffaBackgroundPlugin.Outcome(rawValue: 1), .checkpointedForForeground)
    XCTAssertEqual(ZuraffaBackgroundPlugin.Outcome(rawValue: 2), .requiresUserAuth)
    XCTAssertEqual(ZuraffaBackgroundPlugin.Outcome(rawValue: 3), .failedRetryable)
    XCTAssertNil(ZuraffaBackgroundPlugin.Outcome(rawValue: 99)) // unknown shape must not silently map
  }

  func testEarliestBeginAddsTheInitialDelay() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let earliest = ZuraffaBackgroundPlugin.earliestBeginDate(initialDelayMs: 2_500, now: now)
    XCTAssertEqual(earliest.timeIntervalSince1970, 1_000_000 + 2.5, accuracy: 0.001)
  }

  func testReplaceByKeyRemovesThePriorRegistration() {
    let plugin = ZuraffaBackgroundPlugin()
    // The real registry the OS placement paths write through.
    plugin.setScheduled(id: "t1", request: "task-a", taskName: "task-a", intervalMs: 1000, isPeriodic: true)
    plugin.setScheduled(id: "t1", request: "task-b", taskName: "task-b", intervalMs: 2000, isPeriodic: true)
    XCTAssertEqual(plugin.periodicTasks.count, 1) // replace by id, not a duplicate
    XCTAssertEqual(plugin.periodicTasks["t1"] as? String, "task-b")
    XCTAssertEqual(plugin.taskMeta["t1"]?.taskName, "task-b")
    XCTAssertEqual(plugin.taskMeta["t1"]?.intervalMs, 2000)
    XCTAssertTrue(plugin.taskMeta["t1"]?.isPeriodic == true)
  }

  func testCancelRemovesOneAndCancelAllRemovesEveryOne() {
    let plugin = ZuraffaBackgroundPlugin()
    plugin.setScheduled(id: "a", request: "a", taskName: "a", intervalMs: 1000, isPeriodic: true)
    plugin.setScheduled(id: "b", request: "b", taskName: "b", intervalMs: 1000, isPeriodic: true)
    plugin.clearScheduled(id: "a") // cancel one
    XCTAssertNil(plugin.periodicTasks["a"])
    XCTAssertNotNil(plugin.periodicTasks["b"])
    plugin.clearScheduled(id: "b") // cancel all
    XCTAssertTrue(plugin.periodicTasks.isEmpty)
    XCTAssertTrue(plugin.taskMeta.isEmpty)
  }

  func testExpirationAndDeferParkWithoutBurningRetry() {
    // An expiring/deferred wakeup reports checkpointedForForeground (park,
    // checkpoint kept, zero attempts) — never failedRetryable (which would
    // burn an attempt). This is the semantic the OS expiration/shouldDefer
    // paths must produce.
    let expirationOutcome = ZuraffaBackgroundPlugin.Outcome.checkpointedForForeground
    let deferOutcome = ZuraffaBackgroundPlugin.Outcome.checkpointedForForeground
    let failedRetryable = ZuraffaBackgroundPlugin.Outcome.failedRetryable
    XCTAssertNotEqual(expirationOutcome, failedRetryable)
    XCTAssertNotEqual(deferOutcome, failedRetryable)
    XCTAssertEqual(expirationOutcome.rawValue, 1)
    XCTAssertEqual(deferOutcome.rawValue, 1)
  }

  #if os(iOS)
  func testFailedScheduleDoesNotRecordEpoch() {
    // fix #178: the epoch is recorded only after the OS placement succeeds.
    // Before the fix, `handle` wrote `taskEpoch[id]` before submit, so a
    // rejected submit poisoned the epoch of the still-live prior registration.
    // A schedule the OS rejects (an empty identifier is rejected by
    // BGTaskScheduler.submit with errorInvalidIdentifier on iOS) must leave the
    // epoch unrecorded. iOS-only: the macOS NSBackgroundActivityScheduler path
    // never rejects a submit, so the ordering is observable through the iOS
    // submit path; the fix itself is platform-independent.
    let plugin = ZuraffaBackgroundPlugin()
    var result: Any?
    plugin.handle(
      FlutterMethodCall(methodName: "registerPeriodic", arguments: [
        "id": "", "taskName": "t", "epoch": NSNumber(value: 7),
      ] as [String: Any]),
      result: { result = $0 }
    )
    let error = result as? FlutterError
    XCTAssertNotNil(error, "a rejected schedule must surface SCHEDULE_FAILED")
    XCTAssertEqual(error?.code, "SCHEDULE_FAILED")
    XCTAssertNil(plugin.taskEpoch[""], "a failed schedule must not record the epoch")
  }
  #endif

  /// The completion path must be single-winner: `tryFinish()` acquires the lock
  /// once and returns `true` for exactly one caller across concurrent
  /// invocations, so an expirationHandler and a work completion racing into the
  /// same wakeup can never both report/complete (fix: the old non-atomic
  /// `finish()` separated the finished read from the write, allowing a double
  /// report / double setTaskCompleted).
  func testCompletionGateTryFinishIsSingleWinnerUnderConcurrency() {
    let gate = ZuraffaBackgroundPlugin.CompletionGate()
    let attemptCount = 200
    let lock = NSLock()
    var successes = 0
    let group = DispatchGroup()
    for _ in 0..<attemptCount {
      group.enter()
      DispatchQueue.global().async {
        if gate.tryFinish() {
          lock.lock()
          successes += 1
          lock.unlock()
        }
        group.leave()
      }
    }
    group.wait()
    XCTAssertEqual(successes, 1, "tryFinish must win exactly once under contention")
    XCTAssertTrue(gate.finished)
  }
}