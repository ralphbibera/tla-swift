import XCTest

@testable import TLA

final class SameTests: XCTestCase {
  private var directory: URL!
  private var sourcePath: String!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    sourcePath = directory.appendingPathComponent("functions.swift").path
    let source = """
      func sum(x: Int) -> Int { return x + x }
      func doubled(x: Int) -> Int { return 2 * x }
      func less(x: Int) -> Bool { return x < 0 }
      func atMost(x: Int) -> Bool { return x <= 0 }
      func overflowing(x: Int) -> Int { return x + 2147483647 }
      func alsoOverflowing(x: Int) -> Int { return x + 2147483647 }
      func unsupported(x: Int) -> Int { return abs(x) }
      func boolParameter(x: Bool) -> Bool { return x }
      """
    try source.write(toFile: sourcePath, atomically: true, encoding: .utf8)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func reference(_ name: String) -> String { "\(sourcePath!):\(name)" }

  func testProvesEqualRewritesOverTheFiniteDomain() {
    let output = SameCommand.run(arguments: [reference("sum"), reference("doubled")])
    XCTAssertEqual(output.status, 0)
    XCTAssertEqual(
      output.stdout,
      "same: sum and doubled do the same for every input\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testFindsBoundaryDifference() {
    let output = SameCommand.run(arguments: [reference("less"), reference("atMost")])
    XCTAssertEqual(output.status, 12)
    XCTAssertEqual(
      output.stdout,
      "different: less and atMost differ for (0)\n  less returns false\n  atMost returns true\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testRefusesIntegerOverflowInsteadOfWrapping() {
    let output = SameCommand.run(
      arguments: [reference("overflowing"), reference("alsoOverflowing")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.hasPrefix("TlaComparisonError: "), output.stderr)
    XCTAssertTrue(output.stderr.contains("integer overflow"), output.stderr)
  }

  func testRefusesUnsupportedConstructAndNamesIt() {
    let output = SameCommand.run(arguments: [reference("unsupported"), reference("unsupported")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("doesn't model the call abs"), output.stderr)
  }

  func testRefusesDifferentParameterTypes() {
    let output = SameCommand.run(
      arguments: [reference("sum"), reference("boolParameter")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("they take different types for x"), output.stderr)
  }

  func testUsageAndMissingFunctionExit255() {
    let usage = SameCommand.run(arguments: [reference("sum")])
    XCTAssertEqual(usage.status, 255)
    XCTAssertTrue(usage.stderr.contains("Usage: tla same"), usage.stderr)

    let missing = SameCommand.run(arguments: [reference("sum"), reference("missing")])
    XCTAssertEqual(missing.status, 255)
    XCTAssertTrue(missing.stderr.contains("has no top-level function missing"), missing.stderr)
  }
}
