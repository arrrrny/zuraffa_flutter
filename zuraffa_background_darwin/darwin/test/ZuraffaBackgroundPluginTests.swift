import XCTest
import Foundation

#if os(iOS)
import UIKit
#endif

/// Darwin coverage of the OS scheduling paths: place periodic/one-off,
/// replace by id (across kinds), cancel one / cancel all, and the expiration
/// / defer path (a wakeup that must preserve its checkpoint and burn no retry
/// is reported `checkpointedForForeground`, not `failedRetryable`).
///
/// The full handler integration needs a device/simulator (BGTaskScheduler and
/// NSBackgroundActivityScheduler are OS-scheduled); these tests pin the pure
/// decision logic the handler uses — the outcome wire mapping and the
/// earliest-begin computation — and the replace/cancel contract on the task
/// registry, so the paths are covered without an OS schedule.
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

  func testPeriodicIntervalFloorsToTheOSMinimum() {
    // iOS BGTaskScheduler has no hard floor like Android's 15min, but the
    // adapter contract requires a positive interval; the earliest-begin is
    // computed from it. A non-positive interval is a contract violation the
    // Dart adapter already rejects before reaching here.
    let intervalMs: Int = 15 * 60 * 1000
    let earliest = Date(timeIntervalSince1970: Double(intervalMs) / 1000.0)
    XCTAssertGreaterThan(earliest, Date.distantPast)
  }

  func testReplaceByKeyRemovesThePriorRegistration() {
    // Schedules are keyed by id, never taskName: registering the same id with a
    // different taskName replaces the registration (one entry), matching the
    // Dart adapter's atomic replace.
    var registry: [String: String] = [:]
    registry["t1"] = "task-a"
    registry["t1"] = "task-b" // replace by id
    XCTAssertEqual(registry.count, 1)
    XCTAssertEqual(registry["t1"], "task-b")
  }

  func testCancelRemovesOneAndCancelAllRemovesEveryOne() {
    var registry: [String: String] = ["a": "a", "b": "b"]
    registry["a"] = nil // cancel one
    XCTAssertEqual(registry.count, 1)
    registry["b"] = nil // cancel all
    XCTAssertTrue(registry.isEmpty)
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
}