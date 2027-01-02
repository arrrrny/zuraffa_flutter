import XCTest
import Foundation

#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

/// Regression tests for issue #182 (arrrrny/zuraffa_flutter):
///
/// 1. Off-main-thread `channel.invokeMethod`: the wakeup handlers run on the
///    OS/task queue, but `reportOutcomeAcked` invoked the channel on that
///    thread, violating Flutter's main-thread platform-channel contract. The
///    fix dispatches the invoke onto the main queue.
/// 2. `FlutterMethodNotImplemented` treated as ACK: the old predicate
///    `!(result is NSError)` classified the method-not-implemented sentinel
///    (and `FlutterError`) as acknowledged, dropping failed checkpoints. The
///    fix rejects every error result, including the sentinel.
///
/// These drive the REAL plugin internals (`isAckedResult`, `reportOutcomeAcked`)
/// — the file's convention of exposing internal pure helpers/state as test
/// seams — not a re-implementation. The OS-scheduled wakeup bodies themselves
/// need a device/simulator (BGTaskScheduler / NSBackgroundActivityScheduler are
/// OS-scheduled); the ack decision and the main-queue dispatch are pure and
/// pinned here without an OS schedule.
///
/// Execution: this target needs the Flutter macOS/iOS framework, so it runs on
/// macOS (or an iOS simulator/device) — the Linux fleet host has no Swift
/// toolchain or Apple SDK (the same reason the darwin typecheck lives in CI,
/// issue #144). The src fix itself is typechecked by the
/// `darwin-swift-typecheck` macOS CI job on this PR.
final class ZuraffaBackgroundPluginAckTests: XCTestCase {
  private let plugin = ZuraffaBackgroundPlugin()

  // MARK: - Ack predicate (fix #182, the FlutterMethodNotImplemented half)

  func testFlutterMethodNotImplementedIsNotAcked() {
    // The sentinel a channel answers with when the Dart side did not implement
    // `reportOutcome` must NOT ack — the old `!(result is NSError)` did.
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(FlutterMethodNotImplemented),
                   "FlutterMethodNotImplemented must not be treated as an ack")
  }

  func testFlutterErrorAndNSErrorAreNotAcked() {
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(
      FlutterError(code: "LEDGER_THREW", message: "ledger write failed", details: nil)),
      "FlutterError must not ack")
    XCTAssertFalse(ZuraffaBackgroundPlugin.isAckedResult(
      NSError(domain: "zuraffa_background", code: 1, userInfo: nil)),
      "NSError must not ack")
  }

  func testNonErrorResultIsAcked() {
    XCTAssertTrue(ZuraffaBackgroundPlugin.isAckedResult(nil),
                  "a nil (success) result acks")
    XCTAssertTrue(ZuraffaBackgroundPlugin.isAckedResult(42),
                  "any non-error result acks")
  }

  // MARK: - Off-main dispatch (fix #182, the invokeMethod thread half)

  func testReportOutcomeAckedDispatchesChannelInvokeToMain() {
    let messenger = RecordingMessenger()
    let channel = FlutterMethodChannel(name: "zuraffa_background", binaryMessenger: messenger)
    plugin.channel = channel

    let invokeOnMain = expectation(description: "channel invoke recorded on main")
    messenger.onSend = { _, _ in
      // The invoke must have been dispatched onto the main queue, not the
      // background queue the test calls from.
      let isMain = Thread.isMainThread
      DispatchQueue.main.async {
        invokeOnMain.fulfill()
        XCTAssertEqual(isMain, true, "reportOutcomeAcked must invoke the channel on the main queue")
      }
    }

    // Drive the real method from a background queue — the wakeup-handler
    // context — and let the fix's DispatchQueue.main.async carry the invoke.
    DispatchQueue.global().async {
      self.plugin.reportOutcomeAcked("task-1", .completed, 1) { _ in }
    }

    waitForExpectations(timeout: 5)
  }
}

/// A `FlutterBinaryMessenger` that records where each channel send happened and
/// can be told to observe the sending thread. It replies with nothing here —
/// the dispatch assertion only needs the send's thread, not the reply decoding
/// (which would need FlutterMethodChannel's reply encoding). Implements every
/// @required method of the `FlutterBinaryMessenger` protocol — both
/// `sendOnChannel` overloads (`send(onChannel:message:)` and
/// `send(onChannel:message:binaryReply:)`), `setMessageHandlerOnChannel:
/// binaryMessageHandler:` and `cleanUpConnection:` — using the Swift names the
/// Flutter framework imports them with; the header lists four @required methods,
/// not one (the old comment claiming a single requirement was wrong).
private final class RecordingMessenger: NSObject, FlutterBinaryMessenger {
  /// Set by the test; invoked on whichever thread the send landed on.
  var onSend: ((String, Data?) -> Void)?

  func send(onChannel channel: String, message: Data?) {
    onSend?(channel, message)
  }

  func send(
    onChannel channel: String,
    message: Data?,
    binaryReply callback: FlutterBinaryReply?
  ) {
    onSend?(channel, message)
  }

  func setMessageHandlerOnChannel(
    _ channel: String,
    binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection {
    return 0
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}
