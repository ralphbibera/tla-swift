import XCTest
@testable import TLA

final class DepthFirstTests: XCTestCase {
  private struct Outcome {
    let code: Int
    let exit: Int32
    let output: String
  }

  private func check(
    _ body: String,
    config: String = "INIT Init\nNEXT Next",
    maxDepth: Int,
    checksDeadlock: Bool = true,
    continuesAfterViolation: Bool = false
  ) throws -> Outcome {
    let source = "---- MODULE DfidCase ----\nEXTENDS Naturals\n\(body)\n====\n"
    let loader = ModuleLoader { name in
      name == "DfidCase" ? source : StandardModules.read(name)
    }
    let module = try loader.load("DfidCase")
    let specification = try Specification(module: module, config: try Config.parse(config))
    var options = CheckOptions()
    options.checksDeadlock = checksDeadlock
    options.continuesAfterViolation = continuesAfterViolation
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = DepthFirstChecker(specification, options, reporter, maxDepth: maxDepth).run()
    return Outcome(code: code, exit: ExitStatus.get(for: code), output: output)
  }

  func testInvariantHoldsAndCyclicSpecSucceeds() throws {
    let outcome = try check(
      "VARIABLES x, y\nInit == x = 0 /\\ y = 0\n"
        + "Next == x' = 1 - x /\\ y' = y\nInv == x \\in {0, 1}",
      config: "INIT Init\nNEXT Next\nINVARIANT Inv",
      maxDepth: 5)
    XCTAssertEqual(outcome.code, 0, outcome.output)
    XCTAssertEqual(outcome.exit, 0)
    XCTAssertTrue(outcome.output.contains("2 distinct states found"), outcome.output)
    XCTAssertTrue(outcome.output.contains("No error has been found"), outcome.output)
  }

  func testInvariantViolationIsDetectedOnSuccessor() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x' = x + 1\nInv == x < 2",
      config: "INIT Init\nNEXT Next\nINVARIANT Inv",
      maxDepth: 4)
    XCTAssertEqual(outcome.code, Code.invariantViolatedBehavior, outcome.output)
    XCTAssertEqual(outcome.exit, 12)
    XCTAssertTrue(outcome.output.contains("Invariant Inv is violated."), outcome.output)
    XCTAssertTrue(outcome.output.contains("The behavior up to this point is:"), outcome.output)
    XCTAssertTrue(outcome.output.contains("x = 2"), outcome.output)
  }

  func testInitialInvariantViolationStopsBeforeDeepening() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x' = x + 1\nInv == x < 0",
      config: "INIT Init\nNEXT Next\nINVARIANT Inv",
      maxDepth: 2)
    XCTAssertEqual(outcome.code, Code.invariantViolatedInitial, outcome.output)
    XCTAssertEqual(outcome.exit, 12)
    XCTAssertTrue(
      outcome.output.contains("Invariant Inv is violated by the initial state"), outcome.output)
    XCTAssertFalse(outcome.output.contains("Finished computing initial states"), outcome.output)
  }

  func testConstantPostconditionIsRejected() throws {
    let outcome = try check(
      "C == TRUE\nVARIABLE x\nInit == x = 0\nNext == x' = x",
      config: "INIT Init\nNEXT Next\nPOSTCONDITION C", maxDepth: 4)
    XCTAssertEqual(outcome.code, Code.configIdMustNotBeConstant, outcome.output)
    XCTAssertEqual(outcome.exit, 151)
    XCTAssertTrue(outcome.output.contains("cannot be a constant"), outcome.output)
  }

  func testDeadlockIsDetectedOnceTheLeafIsDeepEnough() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x < 2 /\\ x' = x + 1",
      maxDepth: 4)
    XCTAssertEqual(outcome.code, Code.deadlockReached, outcome.output)
    XCTAssertEqual(outcome.exit, 11)
    XCTAssertTrue(outcome.output.contains("Deadlock reached."), outcome.output)
    XCTAssertTrue(outcome.output.contains("The behavior up to this point is:"), outcome.output)
  }

  func testCheckDeadlockFalseSuppressesDeadlock() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x < 2 /\\ x' = x + 1",
      config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE",
      maxDepth: 5,
      checksDeadlock: false)
    XCTAssertEqual(outcome.code, 0, outcome.output)
    XCTAssertFalse(outcome.output.contains("Deadlock reached."), outcome.output)
  }

  func testDepthLimitStopsBeforeReachingDeadlockedLeaf() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x < 2 /\\ x' = x + 1",
      maxDepth: 3)
    XCTAssertEqual(outcome.code, 0, outcome.output)
    XCTAssertFalse(outcome.output.contains("Deadlock reached."), outcome.output)
  }

  func testIncompleteInitialStateIsRejected() throws {
    let outcome = try check(
      "VARIABLES x, y\nInit == x = 3\nNext == x' = x /\\ y' = y",
      maxDepth: 2)
    XCTAssertEqual(outcome.code, Code.stateNotCompletelySpecifiedInitial, outcome.output)
    XCTAssertEqual(outcome.exit, 255)
    XCTAssertTrue(
      outcome.output.contains("State is not completely specified by the initial predicate"),
      outcome.output)
    XCTAssertTrue(outcome.output.contains("y = null"), outcome.output)
  }

  func testNoNextActionReportsSuccessInsteadOfDeadlock() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0",
      config: "INIT Init",
      maxDepth: 2)
    XCTAssertEqual(outcome.code, 0, outcome.output)
    XCTAssertEqual(outcome.exit, 0)
    XCTAssertFalse(outcome.output.contains("Deadlock reached."), outcome.output)
    XCTAssertTrue(outcome.output.contains("No error has been found"), outcome.output)
  }

  func testContinuesAfterInvariantViolationStillReportsExitCode() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x' = x + 1\nInv == x < 1",
      config: "INIT Init\nNEXT Next\nINVARIANT Inv",
      maxDepth: 4,
      continuesAfterViolation: true)
    XCTAssertEqual(outcome.exit, 12)
    XCTAssertTrue(outcome.output.contains("Invariant Inv is violated."), outcome.output)
  }

  func testDFIDActualFingerprintProbabilityPrintsRoundedScale() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x' = (x + 1) % 3",
      maxDepth: 10)
    XCTAssertEqual(outcome.exit, 0, outcome.output)
    XCTAssertTrue(
      outcome.output.contains("based on the actual fingerprints:  val = 3.7E-19"),
      outcome.output)
  }

  func testInfiniteRecursionReportsStackOverflowInsteadOfCrashing() throws {
    let outcome = try check(
      "VARIABLE x\nRECURSIVE F(_)\nF(n) == F(n + 1)\nInit == x = 0\nNext == x' = F(0)",
      maxDepth: 3)
    XCTAssertEqual(outcome.exit, 255, outcome.output)
    XCTAssertTrue(
      outcome.output.contains("This was a Java StackOverflowError."), outcome.output)
  }

  func testRecursiveOperatorRecursionReportsStackOverflow() throws {
    let outcome = try check(
      "VARIABLE x\nRECURSIVE G(_)\nG(n) == G(n - 1)\nInit == x = 0\nNext == x' = G(1)",
      maxDepth: 3)
    XCTAssertEqual(outcome.exit, 255, outcome.output)
    XCTAssertTrue(
      outcome.output.contains("This was a Java StackOverflowError."), outcome.output)
  }

  func testRecursiveFunctionRecursionReportsStackOverflow() throws {
    let outcome = try check(
      "VARIABLE x\nF[n \\in Nat] == F[n + 1]\nInit == x = 0\nNext == x' = F[0]",
      maxDepth: 3)
    XCTAssertEqual(outcome.exit, 255, outcome.output)
    XCTAssertTrue(
      outcome.output.contains("This was a Java StackOverflowError."), outcome.output)
  }
}
