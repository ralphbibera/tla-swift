import XCTest

@testable import TLA

final class SwiftSourceTests: XCTestCase {
  private let counterSource = """
    var count: Int = 0

    /// @always
    func nonNegative() -> Bool { return count >= 0 }

    /// @always
    func atMostThree() -> Bool { return count <= 3 }

    func increment() {
      if count >= 3 { return }
      count += 1
    }

    func decrement() {
      if count <= 0 { return }
      count -= 1
    }
    """

  func testCounterCompilesAndChecks() throws {
    let contract = try SwiftSourceCompiler.compile(source: counterSource, moduleName: "Counter")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("---- MODULE Counter ----"))
    XCTAssertTrue(output.module.contains("(~(count >= 3))"))
    XCTAssertTrue(output.module.contains("count' = (count + 1)"))
    XCTAssertTrue(output.module.contains("ModuleTypes =="))
    XCTAssertTrue(output.config.contains("INVARIANT nonNegative"))
    XCTAssertTrue(output.config.contains("INVARIANT atMostThree"))
    XCTAssertTrue(output.config.contains("INVARIANT ModuleTypes"))
    XCTAssertTrue(output.config.contains("CHECK_DEADLOCK FALSE"))

    var transcript = ""
    let status = try contract.check(reporter: Reporter { transcript += $0 })
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("No error has been found."), transcript)
  }

  func testRaceViolatesInvariant() throws {
    let source = """
      var value: Int = 0
      var leftRead: Int = 0
      var rightRead: Int = 0
      var leftPending: Bool = false
      var rightPending: Bool = false
      var leftBegan: Bool = false
      var rightBegan: Bool = false
      var writes: Int = 0

      /// @always
      func writesReflectValue() -> Bool { return writes != 2 || value == 2 }

      func beginLeft() {
        if leftBegan { return }
        leftBegan = true
        leftRead = value
        leftPending = true
      }

      func beginRight() {
        if rightBegan { return }
        rightBegan = true
        rightRead = value
        rightPending = true
      }

      func commitLeft() {
        if !leftPending { return }
        value = leftRead + 1
        leftPending = false
        writes += 1
      }

      func commitRight() {
        if !rightPending { return }
        value = rightRead + 1
        rightPending = false
        writes += 1
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Race")
    var transcript = ""
    let status = try contract.check(reporter: Reporter { transcript += $0 })
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant writesReflectValue is violated."), transcript)
  }

  func testNegativeAndMultipleInitialValues() throws {
    let source = """
      var x: Int = -5
      var flag: Bool = true
      var label: String = "ok"
      func stay() {
        let next = x
        x = next
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Initial")
    XCTAssertEqual(contract.initial.count, 3)
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("x = (-5)"))
    XCTAssertTrue(output.module.contains("flag = TRUE"))
    XCTAssertTrue(output.module.contains("label = \"ok\""))
    XCTAssertTrue(output.module.contains("(x \\in Int)"))
    XCTAssertTrue(output.module.contains("(flag \\in BOOLEAN)"))
    XCTAssertTrue(output.module.contains("(label \\in STRING)"))
  }

  func testRejectsTypeErrorsWithPositions() {
    assertError(
      "var x: Int = 0\nfunc bad() {\n  x = \"oops\"\n}\n",
      line: 3, column: 3, message: "cannot assign String to state variable 'x' of type Int")
    assertError(
      "var x: Int = 0\nfunc bad() {\n  guard x else { return }\n  x += 1\n}\n",
      line: 3, column: 3, message: "guard condition must be Bool, found Int")
    assertError(
      "var x: Int = 0\nfunc bad() -> Bool { return x }\nfunc step() { x = 0 }\n",
      line: 2, column: 6, message: "invariant 'bad' must return Bool, found Int")
    assertError(
      "var x: Int = 0\nfunc bad() { x = true }\n",
      line: 2, column: 14, message: "cannot assign Bool to state variable 'x' of type Int")
    assertError(
      "var x: Int = true\n",
      line: 1, column: 5, message: "initial value of type Bool does not match declared type Int")
    assertError(
      "let x: Int = 0\nfunc step() { x = 1 }\n",
      line: 2, column: 15, message: "cannot assign to immutable state variable 'x'")
  }

  func testRejectsDivisionAndUnsupportedSyntax() {
    assertError(
      "var x: Int = 0\nfunc step() {\n  x = x / 2\n}\n",
      line: 3, column: 9, message: "operator '/' is not supported")
    assertError(
      "var x: Int = 0\nfunc step() {\n  x /= 2\n}\n",
      line: 3, column: 5, message: "operator '/=' is not supported")
    assertError(
      "import Foundation\nvar x: Int = 0\n",
      line: 1, column: 1, message: "unsupported top-level declaration 'import'")
    assertError(
      "var x: Int = 0\nfunc step(a: Int) {}\n",
      line: 2, column: 6, message: "function parameters are not supported yet")
    assertError(
      "var x: Int = 0\nfunc step() {\n  let y = foo()\n  x = 1\n}\n",
      line: 3, column: 7, message: "unknown function 'foo'")
  }

  func testRejectsMisplacedAndUnknownTags() {
    assertError(
      "var x: Int = 0\n/// @always\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@always requires a function returning Bool")
    assertError(
      "var x: Int = 0\n/// @eventually\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@eventually requires a function returning Bool")
    assertError(
      "var x: Int = 0\n/// @alwaysEventually\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@alwaysEventually requires a function returning Bool")
    assertError(
      "var x: Int = 0\n/// @eventuallyAlways\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@eventuallyAlways requires a function returning Bool")
    assertError(
      "var x: Int = 0\n/// @fair\nfunc done() -> Bool { return x == 0 }\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@fair applies only to an action function")
    assertError(
      "var x: Int = 0\n/// @strongFair\nfunc done() -> Bool { return x == 0 }\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "@strongFair applies only to an action function")
    assertError(
      "var x: Int = 0\n/// @tla.module Nope\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "unsupported doc tag @tla.module")
    assertError(
      "var x: Int = 0\n/// @leadsTo other\nfunc done() -> Bool { return x == 0 }\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "unsupported doc tag @leadsTo")
    assertError(
      "var x: Int = 0\n/// @fair extra\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "doc tag @fair takes no argument")
  }


  func testPrivateHelpersInlineWithReturnValues() throws {
    let passing = """
      var count: Int = 0
      private func next(_ value: Int) -> Int {
        let incremented = value + 1
        return incremented
      }
      fileprivate func same(_ value: Int) -> Int {
        return value
      }
      private func atMost(_ value: Int, _ limit: Int) -> Bool {
        return value <= limit
      }
      func increment() {
        if count >= 3 { return }
        count = same(next(count))
      }
      func atMostThree() -> Bool { return atMost(count, 3) }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "Helpers")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertFalse(moduleText.contains("next =="), moduleText)
    XCTAssertFalse(moduleText.contains("same =="), moduleText)
    XCTAssertTrue(moduleText.contains("count' = (count + 1)"), moduleText)

    let failing = """
      var count: Int = 0
      private func add(_ left: Int, _ right: Int) -> Int {
        return left + right
      }
      func bump() {
        count = add(count, 1)
      }
      func belowTwo() -> Bool { return count < 2 }
      """
    let (_, failingStatus, failingTranscript, _) = try check(failing, module: "HelperFails")
    XCTAssertEqual(failingStatus, 12, failingTranscript)
    XCTAssertTrue(failingTranscript.contains("Invariant belowTwo is violated."), failingTranscript)

    assertError(
      "var x: Int = 0\nprivate func id(_ value: Int) -> Int { return value }\nfunc step() { x = id() }\n",
      line: 3, column: 15, message: "function 'id' takes 1 argument(s), found 0")
  }


  func testUntaggedBoolFunctionIsInvariant() throws {
    let passing = """
      var count: Int = 0
      func step() {
        if count >= 2 { return }
        count += 1
      }
      func small() -> Bool { return count < 3 }
      """
    let (contract, status, transcript, moduleText) = try check(passing, module: "Invariant")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("small =="), moduleText)
    let config = try contract.translate().config
    XCTAssertTrue(config.contains("INVARIANT small"), config)

    let failing = """
      var count: Int = 0
      func step() {
        count += 1
      }
      func small() -> Bool { return count < 2 }
      """
    let (_, failingStatus, failingTranscript, _) = try check(failing, module: "InvariantFails")
    XCTAssertEqual(failingStatus, 12, failingTranscript)
    XCTAssertTrue(failingTranscript.contains("Invariant small is violated."), failingTranscript)

    assertError(
      "var x: Int = 0\nfunc mixed() -> Bool {\n  x = 1\n  return true\n}\n",
      line: 2, column: 6,
      message: "returns Bool and changes state")
  }


  func testStateWithoutValueStartsAtTypeDomain() throws {
    let passing = """
      var flag: Bool

      func flip() {
        flag = !flag
      }
      func tautology() -> Bool { return flag || !flag }
      """
    let (contract, status, transcript, moduleText) = try check(passing, module: "DomainInit")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("flag \\in BOOLEAN"), moduleText)
    XCTAssertTrue(contract.initialDomains["flag"] == "BOOLEAN")

    let failing = """
      var flag: Bool

      func noop() {
        flag = flag
      }
      func neverTrue() -> Bool { return !flag }
      """
    let (_, failingStatus, failingTranscript, _) = try check(failing, module: "DomainInitFails")
    XCTAssertEqual(failingStatus, 12, failingTranscript)
    XCTAssertTrue(failingTranscript.contains("Invariant neverTrue is violated"), failingTranscript)

    let typed = try SwiftSourceCompiler.compile(
      source: "var n: Int\nfunc stay() { n = n }\n", moduleName: "TypedOnly")
    let typedOutput = try typed.translate()
    XCTAssertTrue(typedOutput.module.contains("n \\in Int"), typedOutput.module)

    assertError(
      "let flag: Bool\nfunc noop() {}\n",
      line: 1, column: 5, message: "immutable state variable 'flag' needs an initial value")
    assertError(
      "var flag\nfunc noop() {}\n",
      line: 1, column: 5, message: "state variable 'flag' needs a type or an initial value")
  }

  private func check(_ source: String, module: String) throws -> (Contract, Int32, String, String) {
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: module)
    let moduleText = try contract.translate().module
    var transcript = ""
    let status = try contract.check(reporter: Reporter { transcript += $0 })
    return (contract, status, transcript, moduleText)
  }

  func testEventuallyPropertyAndFairness() throws {
    let passing = """
      var count: Int = 0
      /// @fair
      func increment() {
        if count >= 3 { return }
        count += 1
      }
      /// @eventually
      func reachesThree() -> Bool { return count == 3 }
      """
    let (contract, status, transcript, moduleText) = try check(passing, module: "Eventually")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("reachesThree == <>((count = 3))"), moduleText)
    XCTAssertTrue(moduleText.contains("Spec == Init /\\ [][Next]_vars /\\ WF_vars(increment)"), moduleText)
    let config = try contract.translate().config
    XCTAssertTrue(config.contains("SPECIFICATION Spec"), config)
    XCTAssertTrue(config.contains("PROPERTY reachesThree"), config)

    let withoutFairness = passing.replacingOccurrences(of: "/// @fair\n", with: "")
    XCTAssertEqual(try check(withoutFairness, module: "NoFair").1, 13)

    let unreachable = """
      var count: Int = 0
      /// @fair
      func toggle() {
        if count == 0 { count = 1 } else { count = 0 }
      }
      /// @eventually
      func reachesTwo() -> Bool { return count == 2 }
      """
    XCTAssertEqual(try check(unreachable, module: "EventuallyFails").1, 13)
  }

  func testAlwaysEventuallyProperty() throws {
    let passing = """
      var count: Int = 0
      /// @fair
      func toggle() {
        if count == 0 { count = 1 } else { count = 0 }
      }
      /// @alwaysEventually
      func seesOne() -> Bool { return count == 1 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "AlwaysEventually")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("seesOne == []<>((count = 1))"), moduleText)

    let failing = """
      var count: Int = 0
      /// @fair
      func toggle() {
        if count == 0 { count = 1 } else { count = 0 }
      }
      /// @alwaysEventually
      func reachesTwo() -> Bool { return count == 2 }
      """
    XCTAssertEqual(try check(failing, module: "AlwaysEventuallyFails").1, 13)
  }

  func testEventuallyAlwaysProperty() throws {
    let passing = """
      var count: Int = 0
      /// @fair
      func increment() {
        if count >= 3 { return }
        count += 1
      }
      /// @eventuallyAlways
      func reachesThree() -> Bool { return count == 3 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "EventuallyAlways")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("reachesThree == <>[]((count = 3))"), moduleText)

    let failing = """
      var count: Int = 0
      /// @fair
      func toggle() {
        if count == 0 { count = 1 } else { count = 0 }
      }
      /// @eventuallyAlways
      func one() -> Bool { return count == 1 }
      """
    XCTAssertEqual(try check(failing, module: "EventuallyAlwaysFails").1, 13)
  }

  func testStrongFairnessTranslation() throws {
    let source = """
      var count: Int = 0
      /// @fair
      func weak() {
        if count < 1 { count += 1 }
      }
      /// @strongFair
      func strong() {
        count = 0
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Fairness")
    let moduleText = try contract.translate().module
    XCTAssertTrue(moduleText.contains("WF_vars(weak)"), moduleText)
    XCTAssertTrue(moduleText.contains("SF_vars(strong)"), moduleText)
    let (_, status, transcript, _) = try check(source, module: "FairnessCheck")
    XCTAssertEqual(status, 0, transcript)
  }

  private func assertError(
    _ source: String, line: Int, column: Int, message: String,
    file: StaticString = #filePath, testLine: UInt = #line
  ) {
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: source, moduleName: "Bad"),
      file: file, line: testLine
    ) { error in
      guard let sourceError = error as? SwiftSourceError else {
        return XCTFail("expected SwiftSourceError, got \(error)", file: file, line: testLine)
      }
      XCTAssertEqual(sourceError.line, line, sourceError.description, file: file, line: testLine)
      XCTAssertEqual(
        sourceError.column, column, sourceError.description, file: file, line: testLine)
      XCTAssertTrue(
        sourceError.message.contains(message), sourceError.message, file: file, line: testLine)
    }
  }
}
