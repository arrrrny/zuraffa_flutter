// CI-only XCTest stub — NOT part of any app/test target and never executed.
//
// `swiftc -typecheck` cannot import XCTest: its assertions are C macros, and
// function-like macros are unsupported by the Swift importer, so typechecking
// the real framework (via -F) fails with "macro 'XCTAssertNotNil' unavailable:
// function like macros not supported". The darwin-swift-typecheck workflow
// builds this file as a module named `XCTest` and typechecks the real #174 gate
// test against it; the signatures mirror XCTest's so the real test body
// typechecks unchanged. Bodies are inert (fatalError) — typecheck only.
//
// Surface covered: XCTestCase plus the assertions used by the background-plugin
// tests (XCTAssertNotNil/Nil/True/False/Equal/ThrowsError plus
// XCTestExpectation/expectation/waitForExpectations) — enough to typecheck
// both the #174 gate test and the #182/#221 ack test.

import Foundation

open class XCTestCase {
  public init() {}
}

public func XCTAssertNotNil<T>(
  _ expression: @autoclosure () throws -> T?,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func XCTAssertNil<T>(
  _ expression: @autoclosure () throws -> T?,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func XCTAssertTrue(
  _ expression: @autoclosure () throws -> Bool,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func XCTAssertFalse(
  _ expression: @autoclosure () throws -> Bool,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func XCTAssertEqual<T: Equatable>(
  _ expression1: @autoclosure () throws -> T,
  _ expression2: @autoclosure () throws -> T,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func XCTAssertThrowsError<T>(
  _ expression: @autoclosure () throws -> T,
  _ message: @autoclosure () -> String = "",
  file: StaticString = #file,
  line: UInt = #line,
  handler: ((Error) -> Void)? = nil
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

open class XCTestExpectation {
  public init(_ description: String) {}
  public func fulfill() {}
}

public func expectation(description: String) -> XCTestExpectation {
  fatalError("CI XCTest stub — typecheck only, never executed")
}

public func waitForExpectations(
  timeout: TimeInterval,
  handler: (() -> Void)? = nil
) {
  fatalError("CI XCTest stub — typecheck only, never executed")
}
