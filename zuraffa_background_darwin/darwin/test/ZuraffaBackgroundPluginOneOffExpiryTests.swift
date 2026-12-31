import XCTest
import Foundation

#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// Regression for issue #221 (arrrrny/zuraffa_flutter): a one-off wakeup must
/// never report success without running its work — on expiry AND on work
/// completion. The OS retries a one-off only via a new submit before
/// `setTaskCompleted(false)`, so a one-off that did not complete success is
/// resubmitted with its stored constraints; a periodic keeps its park
/// (checkpointed, no retry burned). `FlutterMethodNotImplemented` must not be
/// treated as a Dart acknowledgement.
///
/// Drives the REAL plugin internals (`completesSuccess`, `needsResubmit`,
/// `isAckedResult`) — the file's convention of exposing internal pure helpers
/// as test seams. The OS-scheduled handler bodies (the expiration closure and
/// the resubmit submit) need a device/simulator (BGTaskScheduler), which is
/// what the macOS lane runs; the decisions and the ack predicate are pure and
/// pinned here. The host-runnable red/green is the Dart contract test
/// (`test/oneoff_expiry_contract_test.dart`), which asserts the same helpers
/// and the expiration source.
final class ZuraffaBackgroundPluginOneOffExpiryTests: XCTestCase {
  // MARK: - One-off success is only "work ran + ledger acked" (#221)

  func testOneOffCompletesSuccessOnlyWhenWorkRanAndAcked() {
    XCTAssertTrue(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: false, outcome: .completed, acked: true),
                  "a one-off whose work ran and the ledger acked completes success")
    XCTAssertFalse(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: false, outcome: .completed, acked: false),
                   "an unacked one-off must not complete success (ledger write failed)")
    XCTAssertFalse(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: false, outcome: .checkpointedForForeground, acked: true),
                   "a parked one-off (no work run) must not complete success")
    XCTAssertFalse(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: false, outcome: .requiresUserAuth, acked: true),
                   "a requires-auth one-off must not complete success")
    XCTAssertFalse(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: false, outcome: .failedRetryable, acked: true),
                   "a failed one-off must not complete success")
  }

  func testPeriodicStillParksWithoutBurningRetry() {
    // Periodic semantics preserved: checkpointed/requires-auth park success when
    // acked (next occurrence pre-scheduled; no resubmit, no retry burned).
    XCTAssertTrue(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: true, outcome: .checkpointedForForeground, acked: true))
    XCTAssertTrue(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: true, outcome: .requiresUserAuth, acked: true))
    XCTAssertTrue(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: true, outcome: .completed, acked: true))
    XCTAssertFalse(ZuraffaBackgroundPlugin.completesSuccess(isPeriodic: true, outcome: .completed, acked: false),
                   "an unacked periodic still fails rather than completing success (fix #6)")
  }

  // MARK: - One-off failure resubmits before completing false (#221)

  func testOneOffFailureResubmitsBeforeCompletingFalse() {
    XCTAssertTrue(ZuraffaBackgroundPlugin.needsResubmit(isPeriodic: false, success: false),
                  "a one-off that did not complete must resubmit before completing false")
    XCTAssertFalse(ZuraffaBackgroundPlugin.needsResubmit(isPeriodic: false, success: true),
                   "a one-off that completed success must not resubmit")
  }

  func testPeriodicDoesNotResubmit() {
    XCTAssertFalse(ZuraffaBackgroundPlugin.needsResubmit(isPeriodic: true, success: false),
                   "a periodic keeps its pre-scheduled cadence and needs no resubmit")
  }

  // MARK: - Ack predicate (#182 restored; #221 acceptance item 2)

  func testFlutterMethodNotImplementedIsNotAcked() {
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(FlutterMethodNotImplemented),
                   "FlutterMethodNotImplemented must not be treated as an ack")
  }

  func testErrorsAreNotAcked() {
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(
      FlutterError(code: "LEDGER_THREW", message: "ledger write failed", details: nil)),
      "FlutterError must not ack")
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(
      NSError(domain: "zuraffa_background", code: 1, userInfo: nil)),
      "NSError must not ack")
  }

  func testNonErrorResultIsAcked() {
    XCTAssertTrue(ZuraffaBackgroundPlugin.isAckedResult(nil), "a nil (success) result acks")
    XCTAssertTrue(ZuraffaBackgroundPlugin.isAckedResult(42), "any non-error result acks")
  }
}