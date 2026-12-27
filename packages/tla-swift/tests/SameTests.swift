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
      func lessFour(x: Int) -> Bool { return x < 4 }
      func lessFive(x: Int) -> Bool { return x < 5 }
      func lessMillion(x: Int) -> Bool { return x < 1000000 }
      func lessMillionInclusive(x: Int) -> Bool { return x <= 1000000 }
      func minusOne(x: Int) -> Int { return (x + 1) - 1 }
      func identity(x: Int) -> Int { return x }
      func overlapping(x: Int) -> Int { return x + 2147483647 }
      func alsoOverlapping(x: Int) -> Int { return x + 2147483647 }
      func absIf(x: Int) -> Int { if x < 0 { return -x }; return x }
      func absTernary(x: Int) -> Int { return x < 0 ? -x : x }
      func incrementTwice(x: Int) -> Int { let y = x + 1; return y * 2 }
      func twiceIncrement(x: Int) -> Int { return 2 * (x + 1) }
      func textIsA(x: String) -> Bool { return x == "a" }
      func textIsAlsoA(x: String) -> Bool { return x == "a" }
      func unsupported(x: Int) -> Int { return abs(x) }
      func doubleHit(x: Int) -> Int { if x > 0 && x < 20000 && x * 2 == 24690 { return 1 }; return 0 }
      func neverHit(x: Int) -> Int { return 0 }
      func above(x: Int) -> Bool { return x / 2 > 1200000000 }
      func never(x: Int) -> Bool { return false }
      func tooBig(x: Int) -> Bool { return x > 3000000000 }
      func int32TimesTwo(x: Int32) -> Int32 { return x * 2 }
      func int32PlusSelf(x: Int32) -> Int32 { return x + x }
      func int32MinusOne(x: Int32) -> Int32 { return (x + 1) - 1 }
      func int32Identity(x: Int32) -> Int32 { return x }
      func divideByZero(x: Int) -> Int { return x / 0 }
      func divideByZeroToo(x: Int) -> Int { return x / 0 }
      func boolParameter(x: Bool) -> Bool { return x }
      func boolNotNot(x: Bool) -> Bool { return !(!x) }
      """
    try source.write(toFile: sourcePath, atomically: true, encoding: .utf8)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func reference(_ name: String) -> String { "\(sourcePath!):\(name)" }

  private func requireZ3() throws {
    let lookup = findSolvers(ProcessInfo.processInfo.environment)[.z3]
    guard let lookup, lookup.kind == "installed" else {
      throw XCTSkip("Z3 is not installed")
    }
  }

  func testProvesEqualRewritesOverTheWholeIntDomain() throws {
    try requireZ3()
    let output = SameCommand.run(arguments: [reference("sum"), reference("doubled")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: sum and doubled do the same for every input\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testProvesIfAndLocalLetEquality() throws {
    try requireZ3()
    let conditional = SameCommand.run(
      arguments: [reference("absIf"), reference("absTernary")])
    XCTAssertEqual(conditional.status, 0, conditional.stderr)
    XCTAssertEqual(
      conditional.stdout,
      "same: absIf and absTernary do the same for every input\n")
    XCTAssertEqual(conditional.stderr, "")

    let localLet = SameCommand.run(
      arguments: [reference("incrementTwice"), reference("twiceIncrement")])
    XCTAssertEqual(localLet.status, 0, localLet.stderr)
    XCTAssertEqual(
      localLet.stdout,
      "same: incrementTwice and twiceIncrement do the same for every input\n")
  }

  func testProvesBoolFunctionsExhaustively() {
    let output = SameCommand.run(
      arguments: [reference("boolParameter"), reference("boolNotNot")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: boolParameter and boolNotNot do the same for every input\n")
  }

  func testUsesSolverCounterexampleOutsideSampledValues() throws {
    try requireZ3()
    let output = SameCommand.run(
      arguments: [reference("doubleHit"), reference("neverHit")])
    XCTAssertEqual(output.status, 12, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "different: doubleHit and neverHit differ for (12345)\n  doubleHit returns 1\n  neverHit returns 0\n")
  }

  func testUsesRealIntWidthAndLargeLiterals() {
    let division = SameCommand.run(arguments: [reference("above"), reference("never")])
    XCTAssertEqual(division.status, 12, division.stderr)
    XCTAssertTrue(
      division.stdout.contains("9223372036854775807") || division.stdout.contains("3000000000"),
      division.stdout)

    let literal = SameCommand.run(arguments: [reference("tooBig"), reference("never")])
    XCTAssertEqual(literal.status, 12, literal.stderr)
    XCTAssertTrue(literal.stdout.contains("differ for (3000000001)"), literal.stdout)
  }

  func testUsesInt32BoundsForInt32() {
    let same = SameCommand.run(
      arguments: [reference("int32TimesTwo"), reference("int32PlusSelf")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("int32MinusOne"), reference("int32Identity")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (2147483647)"), different.stdout)
  }

  func testFindsBoundaryDifference() {
    let output = SameCommand.run(arguments: [reference("less"), reference("atMost")])
    XCTAssertEqual(output.status, 12)
    XCTAssertEqual(
      output.stdout,
      "different: less and atMost differ for (0)\n  less returns false\n  atMost returns true\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testFindsDifferenceAtLiteralBoundary() {
    let nearby = SameCommand.run(arguments: [reference("lessFour"), reference("lessFive")])
    XCTAssertEqual(nearby.status, 12)
    XCTAssertEqual(
      nearby.stdout,
      "different: lessFour and lessFive differ for (4)\n  lessFour returns false\n  lessFive returns true\n")

    let large = SameCommand.run(
      arguments: [reference("lessMillion"), reference("lessMillionInclusive")])
    XCTAssertEqual(large.status, 12)
    XCTAssertTrue(large.stdout.contains("differ for (1000000)"), large.stdout)
  }

  func testTracksIntegerOverflowAsATrap() throws {
    try requireZ3()
    let difference = SameCommand.run(
      arguments: [reference("minusOne"), reference("identity")])
    XCTAssertEqual(difference.status, 12, difference.stderr)
    XCTAssertTrue(difference.stdout.contains("differ for (9223372036854775807)"), difference.stdout)
    XCTAssertTrue(difference.stdout.contains("minusOne traps"), difference.stdout)

    let same = SameCommand.run(
      arguments: [reference("overlapping"), reference("alsoOverlapping")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout,
      "same: overlapping and alsoOverlapping do the same for every input\n")
  }

  func testDivisionByZeroIsATrapForBothFunctions() {
    let output = SameCommand.run(
      arguments: [reference("divideByZero"), reference("divideByZeroToo")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: divideByZero and divideByZeroToo do the same for every input\n")
  }

  func testRefusesStringEqualityWithoutAProof() {
    let output = SameCommand.run(
      arguments: [reference("textIsA"), reference("textIsAlsoA")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("no difference was found for String"), output.stderr)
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
