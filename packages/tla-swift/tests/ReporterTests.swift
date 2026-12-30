import XCTest

@testable import TLA

final class ReporterTests: XCTestCase {
  private func captureStdout(_ body: () throws -> Void) throws -> String {
    var stdoutPipe: [Int32] = [0, 0]
    guard pipe(&stdoutPipe) == 0 else {
      try body()
      return ""
    }
    let savedStdout = dup(STDOUT_FILENO)
    fflush(stdout)
    dup2(stdoutPipe[1], STDOUT_FILENO)
    close(stdoutPipe[1])
    let result = Result { try body() }
    fflush(stdout)
    dup2(savedStdout, STDOUT_FILENO)
    close(savedStdout)
    let data = FileHandle(fileDescriptor: stdoutPipe[0], closeOnDealloc: true).readDataToEndOfFile()
    _ = try result.get()
    return String(decoding: data, as: UTF8.self)
  }

  func testRepeatedWarningKeepsTLCSecondOccurrence() throws {
    let printer = createMessagePrinter(MessagePrinterOptions(isTool: false))
    let warning = "The EXCEPT was applied to non-existing fields of the value at\nline 1"
    let output = try captureStdout {
      try printer.print(MessageCode.exceptAppliedToUnknownField, .warning, warning)
      try printer.print(MessageCode.exceptAppliedToUnknownField, .warning, warning)
      try printer.print(MessageCode.exceptAppliedToUnknownField, .warning, warning)
    }
    XCTAssertEqual(
      output,
      "Warning: The EXCEPT was applied to non-existing fields of the value at\nline 1\n(Use the -nowarning option to disable this warning.)\n"
        + "Warning: The EXCEPT was applied to non-existing fields of the value at\nline 1\n")
  }

  func testToolWarningIsDeduplicated() throws {
    let printer = createMessagePrinter(MessagePrinterOptions(isTool: true))
    let output = try captureStdout {
      try printer.print(2141, .warning, "Tuple field name 1 is not an integer.")
      try printer.print(2141, .warning, "Tuple field name 1 is not an integer.")
    }
    XCTAssertEqual(
      output,
      "@!@!@STARTMSG 2141:3 @!@!@\nTuple field name 1 is not an integer.\n@!@!@ENDMSG 2141 @!@!@\n")
  }

  func testPlainAndToolRenderingUseFormatMessage() {
    XCTAssertEqual(
      formatMessage(false, MessageCode.invariantViolatedBehavior, .error, "broken"),
      "Error: broken")
    XCTAssertEqual(
      formatMessage(true, MessageCode.invariantViolatedBehavior, .error, "broken"),
      "@!@!@STARTMSG 2110:1 @!@!@\nbroken\n@!@!@ENDMSG 2110 @!@!@")
  }

  func testWarningAsErrorThrowsWithCode() {
    let printer = createMessagePrinter(
      MessagePrinterOptions(
        isTool: false,
        errorCodes: [MessageCode.constantLevelInvariant]))
    XCTAssertThrowsError(
      try printer.print(
        MessageCode.constantLevelInvariant,
        .warning,
        "The invariant K is a constant-level formula")
    ) { error in
      guard let warningError = error as? TlaWarningAsError else {
        return XCTFail("Expected TlaWarningAsError, got \(error)")
      }
      XCTAssertEqual(warningError.code, MessageCode.constantLevelInvariant)
    }
  }

  func testBugSeverityPrefixAndMarker() {
    let plain = formatMessage(false, 2000, .tlcBug, "error while parsing value\nreason")
    XCTAssertEqual(plain, "TLC Bug: error while parsing value\nreason")
    let tool = formatMessage(true, 2000, .tlcBug, "error while parsing value\nreason")
    XCTAssertTrue(tool.hasPrefix("@!@!@STARTMSG 2000:2 @!@!@\n"), tool)
    XCTAssertTrue(tool.hasSuffix("\n@!@!@ENDMSG 2000 @!@!@"), tool)
  }

  func testProbabilityUsesJavaDoubleFormatting() throws {
    XCTAssertEqual(try formatProbability(1.4e-9), "1.4E-9")
    XCTAssertEqual(try formatProbability(1.0e-10), "1.0E-10")
    XCTAssertEqual(try formatProbability(0.001), ".001")
    XCTAssertEqual(try formatProbability(1.0e-4), "1.0E-4")
  }

  func testSuccessAndCodedMessageMatching() throws {
    let optimistic = try formatProbability(1.0e-5)
    let actual = try formatProbability(2.0e-5)
    XCTAssertEqual(optimistic, "1.0E-5")
    XCTAssertEqual(actual, "2.0E-5")
    XCTAssertEqual(
      getCodedMessage("The EXCEPT was applied to non-existing fields of the value at\nline 1")?
        .code,
      MessageCode.exceptAppliedToUnknownField)
    XCTAssertEqual(getCodedMessage("0^0 is undefined.")?.code, 2180)
  }
}
