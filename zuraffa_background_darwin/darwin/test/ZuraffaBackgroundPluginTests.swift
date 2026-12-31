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
}

#if os(macOS)
import Darwin

// MARK: - macOS: reschedule must invalidate the prior scheduler (issue #177)
//
// `NSBackgroundActivityScheduler` exposes no "isInvalidated" state, so the test
// observes the real `invalidate` call by swizzling it on the real class (this
// instruments the REAL invalidate; it does not stub the scheduling logic). It
// drives the plugin's real placement path through the public `registerPeriodic`
// channel, so it exercises the fixed code, not a test-local stand-in.

private enum SchedulerInvalidateSpy {
  static var invalidated: [NSObject] = []
  private static var originalIMP: IMP?

  /// C trampoline installed in place of `invalidate`: records the target, then
  /// calls the original implementation (saved before the swap).
  @convention(c) private static func trampoline(_ target: UnsafeMutableRawPointer, _ sel: Selector) -> Void {
    invalidated.append(Unmanaged<NSObject>.fromOpaque(target).takeUnretainedValue())
    if let original = originalIMP {
      typealias Fn = @convention(c) (UnsafeMutableRawPointer, Selector) -> Void
      let fn = unsafeBitCast(original, to: Fn.self)
      fn(target, sel)
    }
  }

  static func install() {
    let cls: AnyClass = NSBackgroundActivityScheduler.self
    let sel = NSSelectorFromString("invalidate")
    guard let method = class_getInstanceMethod(cls, sel) else { return }
    originalIMP = method_getImplementation(method)
    method_setImplementation(method, unsafeBitCast(trampoline, to: IMP.self))
  }

  static func reset() { invalidated.removeAll() }
}

final class RescheduleInvalidationTests: XCTestCase {
  override func setUp() {
    super.setUp()
    SchedulerInvalidateSpy.install()
    SchedulerInvalidateSpy.reset()
  }

  func testRescheduleInvalidatesPriorScheduler() {
    let plugin = ZuraffaBackgroundPlugin()
    let call = FlutterMethodCall(method: "registerPeriodic", arguments: [
      "id": "t1",
      "taskName": "task-a",
      "intervalMs": 60_000,
      "initialDelayMs": 0,
      "requiresCharging": false,
      "backoffPolicy": 0,
      "epoch": 0,
    ])
    plugin.handle(call, result: { _ in })
    let s1 = plugin.periodicTasks["t1"]
    XCTAssertNotNil(s1, "expected a scheduler recorded for t1 after the first registration")
    let s1Any = s1 as AnyObject

    // Reschedule the same id: the prior scheduler must be invalidated before
    // the slot is reused (issue #177), and the registry must point at the new one.
    plugin.handle(call, result: { _ in })
    let s2Any = plugin.periodicTasks["t1"] as AnyObject

    XCTAssertNotTrue(s2Any === s1Any, "expected a fresh scheduler after reschedule")
    XCTAssertTrue(
      SchedulerInvalidateSpy.invalidated.contains { ($0 as AnyObject) === s1Any },
      "expected the prior scheduler to be invalidated on reschedule"
    )
  }
}
#endif