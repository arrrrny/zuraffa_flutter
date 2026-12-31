import XCTest
import Foundation

#if os(iOS)
import UIKit

/// Issue #174 regression: the plugin must fail closed with the typed
/// UNREGISTERED_ID error when Dart schedules an identifier whose handler was
/// not registered pre-launch, instead of calling BGTaskScheduler.register
/// after launch (which terminates the app). Driven through the plugin's real
/// registry and the real gate decision; the OS scheduling itself needs a
/// device/simulator, which is what the issue's Verify step runs.
final class ZuraffaBackgroundPluginRegistrationGateTests: XCTestCase {
  func testUnregisteredIdIsRejectedWithUNREGISTERED_ID() {
    let plugin = ZuraffaBackgroundPlugin()
    let error = plugin.unregisteredIDError(for: "com.example.not-pre-registered")
    XCTAssertNotNil(error)
    XCTAssertEqual(error?.code, "UNREGISTERED_ID")
    XCTAssertNotNil(error?.message)
    XCTAssertTrue(error?.message?.contains("registerTaskIdentifiers") == true)
  }

  func testPreRegisteredIdIsNotRejected() {
    let plugin = ZuraffaBackgroundPlugin()
    plugin.registeredHandlers.insert("com.example.pre-registered") // as the pre-launch hook would
    XCTAssertNil(plugin.unregisteredIDError(for: "com.example.pre-registered"))
  }

  /// The pre-launch hook validates Info.plist BGTaskSchedulerPermittedIdentifiers
  /// and refuses ids it cannot register (the test bundle lists none), so a
  /// misconfigured app fails at the hook instead of crashing at the first wakeup.
  func testHookRejectsIdentifiersNotPermittedInInfoPlist() {
    let plugin = ZuraffaBackgroundPlugin()
    XCTAssertThrowsError(try plugin.registerTaskIdentifiers(["com.example.anything"]))
  }
}
#endif