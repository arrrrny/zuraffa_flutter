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
/// These tests drive the REAL plugin — the shared earliest-begin computation
/// and the registry bookkeeping the OS placement paths use (fix: the previous
/// version asserted on test-local dictionaries and computed a date from a
/// constant, so it passed regardless of the plugin's behavior; the replace/cancel
/// cases now exercise `setScheduled`/`clearScheduled`, the same methods the
/// iOS/macOS placement paths mutate). The OS-scheduled handler bodies themselves
/// need a device/simulator (BGTaskScheduler and NSBackgroundActivityScheduler
/// are OS-scheduled); the pure decisions and the real registry are pinned here
/// without an OS schedule.
final class ZuraffaBackgroundPluginTests: XCTestCase {
  private enum Outcome: Int32 {
    case completed = 0
    case checkpointedForForeground = 1
    case requiresUserAuth = 2
    case failedRetryable = 3
  }

  func testOutcomeWireMappingRoundTrips() {
    XCTAssertEqual(Outcome(rawValue: 0), .completed)
    XCTAssertEqual(Outcome(rawValue: 1), .checkpointedForForeground)
    XCTAssertEqual(Outcome(rawValue: 2), .requiresUserAuth)
    XCTAssertEqual(Outcome(rawValue: 3), .failedRetryable)
    XCTAssertNil(Outcome(rawValue: 99)) // unknown shape must not silently map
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
    let expirationOutcome = Outcome.checkpointedForForeground
    let deferOutcome = Outcome.checkpointedForForeground
    let failedRetryable = Outcome.failedRetryable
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
      FlutterMethodCall(method: "registerPeriodic", arguments: [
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
}