import XCTest
@testable import TLA

final class ReporterTests: XCTestCase {
  func testRepeatedWarningKeepsTLCSecondOccurrence() {
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.warn(Code.exceptAppliedToUnknownField, ["line 1", "line 1"])
    reporter.warn(Code.exceptAppliedToUnknownField, ["line 1", "line 1"])
    reporter.warn(Code.exceptAppliedToUnknownField, ["line 1", "line 1"])
    XCTAssertEqual(
      output,
      "Warning: The EXCEPT was applied to non-existing fields of the value at\nline 1\n(Use the -nowarning option to disable this warning.)\n"
        + "Warning: The EXCEPT was applied to non-existing fields of the value at\nline 1\n")
  }

  func testToolWarningIsDeduplicated() {
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.isToolMode = true
    reporter.warn(Code.wrongTupleFieldName, ["1"])
    reporter.warn(Code.wrongTupleFieldName, ["1"])
    XCTAssertEqual(
      output,
      "@!@!@STARTMSG 2141:3 @!@!@\nTuple field name 1 is not an integer.\n@!@!@ENDMSG 2141 @!@!@\n")
  }

  func testPlainRenderingUnderToolGlobalAddsEndError() {
    let reporter = Reporter { _ in }
    reporter.isToolMode = true
    XCTAssertEqual(
      reporter.wrap(Code.invariantViolatedBehavior, .error, "broken", tool: false),
      "Error: broken\n--End Error.")
    XCTAssertEqual(
      reporter.wrap(Code.invariantViolatedBehavior, .error, "broken"),
      "@!@!@STARTMSG 2110:1 @!@!@\nbroken\n@!@!@ENDMSG 2110 @!@!@")
  }

  func testWarningAsErrorUsesErrorSeverityAndCallback() {
    var output = ""
    var fatal: Int?
    let reporter = Reporter { output += $0 }
    reporter.errorCodes = [Code.invariantConstantLevel]
    reporter.onWarningAsError = { fatal = $0 }
    reporter.warn(Code.invariantConstantLevel, ["K", "TRUE"])
    XCTAssertEqual(fatal, Code.invariantConstantLevel)
    XCTAssertTrue(output.hasPrefix("Error: The invariant K is a constant-level formula"))
  }

  func testBugSeverityPrefixAndMarker() {
    var output = ""
    let reporter = Reporter { output += $0 }
    reporter.report(Code.ppParsingValue, .tlcBug, ["value", "reason"])
    XCTAssertEqual(output, "TLC Bug: error while parsing value\nreason\n")
    reporter.isToolMode = true
    reporter.report(Code.ppParsingValue, .tlcBug, ["value", "reason"])
    XCTAssertTrue(output.contains("@!@!@STARTMSG 2000:2 @!@!@\n"))
  }

  func testProbabilityUsesJavaDoubleFormatting() {
    XCTAssertEqual(Reporter.formatProbability(1.4e-9), "1.4E-9")
    XCTAssertEqual(Reporter.formatProbability(1.0e-10), "1.0E-10")
    XCTAssertEqual(Reporter.formatProbability(0.001), "0.001")
    XCTAssertEqual(Reporter.formatProbability(1.0e-4), "1.0E-4")
  }

  func testSuccessVariantAndUnresolvedPlaceholder() {
    let reporter = Reporter { _ in }
    XCTAssertTrue(reporter.format(Code.success, ["val = 1.0E-5"]).hasSuffix("val = 1.0E-5"))
    XCTAssertTrue(
      reporter.format(Code.success, ["val = 1.0E-5", "val = 2.0E-5"]).hasSuffix(
        "calculated (optimistic):  val = 1.0E-5\n  based on the actual fingerprints:  val = 2.0E-5"))
    XCTAssertEqual(reporter.format(Code.stateNotCompletelySpecifiedNext, []),
      "Successor state is not completely specified by the next-state action.\n")
    XCTAssertEqual(reporter.format(Code.stateNotCompletelySpecifiedNext, ["x"]),
      "Successor state is not completely specified by the next-state action.\n")
    XCTAssertEqual(reporter.format(Code.invariantViolatedInitial, ["I"]),
      "Invariant I is violated by the initial state:\n%2%")
  }
}
