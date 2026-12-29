import XCTest

@testable import TLA

final class DepthFirstTests: XCTestCase {
  private struct Outcome {
    let code: Int
    let exit: Int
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
    let effectiveConfig = checksDeadlock ? config : "\(config)\nCHECK_DEADLOCK FALSE"
    var options = CheckOptions(source: .text(source), config: .text(effectiveConfig))
    options.isContinued = continuesAfterViolation
    var output = ""
    let dfidOptions = DepthFirstOptions(check: options, maxDepth: maxDepth) { event in
      switch event {
      case .message(_, _, let message, _):
        output += "\(message)\n"
      case .state(let number, let text, _):
        output += "State \(number): \(text)\n"
      case .success(_, let actual):
        output += "based on the actual fingerprints:  val = \(self.formatProbability(actual))\n"
      case .nestedExpressions, .coverage, .traceSpec:
        break
      }
    }
    let code = try checkDepthFirst(dfidOptions)
    let exit = code == 0 ? ExitStatus.success : getMessageExitStatus(code)
    return Outcome(code: code, exit: exit, output: output)
  }

  private func formatProbability(_ value: Double) -> String {
    if value == 0 { return "0.0" }
    let text = String(format: "%.1E", value)
    return text.replacingOccurrences(of: "E-0", with: "E-").replacingOccurrences(
      of: "E+0", with: "E+")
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
    XCTAssertEqual(outcome.code, MessageCode.invariantViolatedBehavior, outcome.output)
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
    XCTAssertEqual(outcome.code, MessageCode.invariantViolatedInitial, outcome.output)
    XCTAssertEqual(outcome.exit, 12)
    XCTAssertTrue(
      outcome.output.contains("Invariant Inv is violated by the initial state"), outcome.output)
    XCTAssertFalse(outcome.output.contains("Finished computing initial states"), outcome.output)
  }

  func testConstantPostconditionIsRejected() throws {
    do {
      _ = try check(
        "C == TRUE\nVARIABLE x\nInit == x = 0\nNext == x' = x",
        config: "INIT Init\nNEXT Next\nPOSTCONDITION C", maxDepth: 4)
      XCTFail("expected TlaConfigError")
    } catch let error as TlaConfigError {
      XCTAssertEqual(getErrorExitCode(error), ExitStatus.configParseError)
      XCTAssertTrue(try error.message.contains("cannot be a constant"))
    }
  }

  func testDeadlockIsDetectedOnceTheLeafIsDeepEnough() throws {
    let outcome = try check(
      "VARIABLE x\nInit == x = 0\nNext == x < 2 /\\ x' = x + 1",
      maxDepth: 4)
    XCTAssertEqual(outcome.code, MessageCode.deadlockReached, outcome.output)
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
    XCTAssertEqual(outcome.code, MessageCode.initialStateIncomplete, outcome.output)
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
