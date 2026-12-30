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
    XCTAssertTrue(output.config.contains("INVARIANT nonNegative"))
    XCTAssertTrue(output.config.contains("INVARIANT atMostThree"))
    XCTAssertFalse(output.config.contains("INVARIANT ModuleTypes"))
    XCTAssertTrue(output.config.contains("CHECK_DEADLOCK FALSE"))

    let (status, transcript) = try runContractCheck(contract)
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
    let (status, transcript) = try runContractCheck(contract)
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
      "var x: Int = 0\nfunc step(x: Int) {}\n",
      line: 2, column: 6, message: "parameter 'x' shadows a state variable")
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
      "var x: Int = 0\n/// @eventualy\nfunc done() -> Bool { return x == 0 }\nfunc step() { x = 1 }\n",
      line: 2, column: 5, message: "Unknown tag: @eventualy")
    assertError(
      "var x: Int = 0\n/// @initially\nfunc step() { x = 1 }\n",
      line: 2, column: 5,
      message: "Remove @initially: call exit() at the top level where the model may not start")
    assertError(
      "var x: Int = 0\n/// @terminating\nfunc step() { x = 1 }\n",
      line: 2, column: 5,
      message: "Remove @terminating: call exit() in an action where the model may stop")
    assertError(
      "var x: Int = 0\n/// @noDeadlock\nfunc step() { x = 1 }\n",
      line: 2, column: 5,
      message:
        "Remove @noDeadlock: export an action that only calls exit(), so the model may stop in any state"
    )
    assertError(
      "var x: Int = 0\n/// @postcondition\nfunc step() { x = 1 }\n",
      line: 2, column: 5,
      message: "Remove @postcondition: tla-ts doesn't check a function after the search")
    assertError(
      "var x: Int = 0\n/// @leadsTo other\nfunc done() -> Bool { return x == 0 }\nfunc step() { x = 1 }\n",
      line: 3, column: 6, message: "@leadsTo names an unknown function: other")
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

  func testUnknownTagThatIsNotATypoIsIgnored() throws {
    let source = """
      var count: Int = 0
      /// @unrelated tag kept by another tool
      func increment() {
        if count < 1 { count += 1 }
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "IgnoredTag")
    XCTAssertFalse(try contract.translate().config.contains("INVARIANT increment"))
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)
  }

  func testLeadsToProperty() throws {
    let passing = """
      var count: Int = 0
      /// @fair
      func increment() {
        if count < 2 { count += 1 }
      }
      func isTwo() -> Bool { return count == 2 }
      /// @leadsTo isTwo
      func isOne() -> Bool { return count == 1 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "LeadsTo")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("isOne == ((count = 1)) ~> ((count = 2))"), moduleText)
    XCTAssertFalse(moduleText.contains("isTwo =="), moduleText)

    let failing = """
      var count: Int = 0
      /// @fair
      func increment() {
        if count < 2 { count += 1 }
      }
      func isThree() -> Bool { return count == 3 }
      /// @leadsTo isThree
      func isOne() -> Bool { return count == 1 }
      """
    XCTAssertEqual(try check(failing, module: "LeadsToFails").1, 13)
  }

  func testTypeDomainsAndBounds() throws {
    let source = """
      enum Mode {
        case off, on
      }
      struct Point {
        var x: Int
        var y: Bool
      }
      var b: Bool
      var n: Int
      var s: String
      var m: Mode
      var maybe: Int?
      var list: [Bool]
      var set: Set<Bool>
      var map: [Bool: Bool]
      var point: Point
      var pair: (Bool, Int)
      func noop() {
        b = b
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Domains")
    let moduleText = try contract.translate().module
    XCTAssertTrue(moduleText.contains("b \\in BOOLEAN"), moduleText)
    XCTAssertTrue(moduleText.contains("n \\in -3..3"), moduleText)
    XCTAssertTrue(moduleText.contains("s \\in {\"\", \"a\", \"b\"}"), moduleText)
    XCTAssertTrue(moduleText.contains("m \\in {\"off\", \"on\"}"), moduleText)
    XCTAssertTrue(moduleText.contains("maybe \\in ((-3..3) \\cup {Null})"), moduleText)
    XCTAssertTrue(
      moduleText.contains("list \\in UNION {[1..n2 -> (BOOLEAN)] : n2 \\in 0..3}"), moduleText)
    XCTAssertTrue(moduleText.contains("set \\in SUBSET (BOOLEAN)"), moduleText)
    XCTAssertTrue(
      moduleText.contains(
        "map \\in UNION {[keys -> (BOOLEAN)] : keys \\in SUBSET (BOOLEAN)}"), moduleText)
    XCTAssertTrue(moduleText.contains("point \\in [x : -3..3, y : BOOLEAN]"), moduleText)
    XCTAssertTrue(moduleText.contains("pair \\in ((BOOLEAN) \\X (-3..3))"), moduleText)

    let optionalPassing = """
      var maybe: Int?
      func noop() {}
      func always() -> Bool { return true }
      """
    let (_, optionalStatus, optionalTranscript, _) = try check(
      optionalPassing, module: "DomainOptional")
    XCTAssertEqual(optionalStatus, 0, optionalTranscript)

    let passing = """
      var n: Int
      func noop() {}
      func bounded() -> Bool { return n >= -3 && n <= 3 }
      """
    let (_, status, transcript, _) = try check(passing, module: "DomainBounds")
    XCTAssertEqual(status, 0, transcript)

    let failing = """
      var n: Int
      func noop() {}
      func nonPositive() -> Bool { return n <= 0 }
      """
    let (_, failingStatus, failingTranscript, _) = try check(failing, module: "DomainBoundsFail")
    XCTAssertEqual(failingStatus, 12, failingTranscript)

    assertError(
      "var x: Double\nfunc noop() {}\n",
      line: 1, column: 5, message: "unsupported type 'Double'")
  }

  func testConstraintAndActionConstraint() throws {
    let constrained = """
      var count: Int = 0
      func increment() {
        count += 1
      }
      /// @constraint
      func small() -> Bool { return count < 3 }
      func notNegative() -> Bool { return count >= 0 }
      """
    let (contract, status, transcript, moduleText) = try check(constrained, module: "Constraint")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("small == (count < 3)"), moduleText)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
    let config = try contract.translate().config
    XCTAssertTrue(config.contains("CONSTRAINT small"), config)

    let constraintFails = """
      var count: Int = 0
      func increment() {
        count += 1
      }
      /// @constraint
      func small() -> Bool { return count < 3 }
      func notTwo() -> Bool { return count != 2 }
      """
    XCTAssertEqual(try check(constraintFails, module: "ConstraintFails").1, 12)

    let actionConstrained = """
      var count: Int = 0
      func jump() {
        if count < 2 { count += 2 }
      }
      /// @actionConstraint
      func oneStep() -> Bool { return count < 2 }
      func notNegative() -> Bool { return count >= 0 }
      """
    let (actionContract, actionStatus, actionTranscript, actionModule) = try check(
      actionConstrained, module: "ActionConstraint")
    XCTAssertEqual(actionStatus, 0, actionTranscript)
    XCTAssertTrue(actionModule.contains("oneStep == (count' < 2)"), actionModule)
    XCTAssertTrue(actionTranscript.contains("1 distinct states found"), actionTranscript)
    let actionConfig = try actionContract.translate().config
    XCTAssertTrue(actionConfig.contains("ACTION_CONSTRAINT oneStep"), actionConfig)

    let actionConstraintFails = """
      var count: Int = 0
      func step() {
        if count < 3 { count += 1 }
      }
      /// @actionConstraint
      func oneStep() -> Bool { return count < 3 }
      func notTwo() -> Bool { return count != 2 }
      """
    XCTAssertEqual(try check(actionConstraintFails, module: "ActionConstraintFails").1, 12)
  }

  func testAlwaysWithPreviousState() throws {
    let passing = """
      var count: Int = 0
      func step() {
        if count < 2 { count += 1 }
      }
      /// @always
      func neverDecreases(before: (count: Int)) -> Bool { return count >= before.count }
      """
    let (contract, status, transcript, moduleText) = try check(
      passing, module: "ActionProperty")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      moduleText.contains("neverDecreases == [][(count' >= count)]_vars"), moduleText)
    XCTAssertTrue(try contract.translate().config.contains("PROPERTY neverDecreases"))

    let failing = """
      var count: Int = 0
      func step() {
        if count < 2 { count += 1 }
      }
      func reset() {
        if count == 2 { count = 0 }
      }
      /// @always
      func neverDecreases(before: (count: Int)) -> Bool { return count >= before.count }
      """
    XCTAssertEqual(try check(failing, module: "ActionPropertyFails").1, 13)
  }

  func testViewProjection() throws {
    let passing = """
      var count: Int = 0
      var nonce: Bool = false
      func step() {
        nonce = !nonce
        if count < 2 { count += 1 }
      }
      /// @view
      func view() -> Int { return count }
      /// @always
      func notNegative() -> Bool { return count >= 0 }
      """
    let (contract, status, transcript, moduleText) = try check(passing, module: "View")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("view == count"), moduleText)
    let config = try contract.translate().config
    XCTAssertTrue(config.contains("VIEW view"), config)

    let failing = """
      var count: Int = 0
      func step() {
        if count < 2 { count += 1 }
      }
      /// @view
      func view() -> Int { return count }
      func atMostOne() -> Bool { return count <= 1 }
      """
    XCTAssertEqual(try check(failing, module: "ViewFails").1, 12)
  }

  func testSymmetricEnum() throws {
    let passing = """
      /// @symmetric
      enum Color {
        case red, green
      }
      var color: Color = "red"
      func toggle() {
        color = color == "red" ? "green" : "red"
      }
      /// @always
      func known() -> Bool { return color == "red" || color == "green" }
      """
    let (contract, status, transcript, moduleText) = try check(passing, module: "Symmetric")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("SymmetricPerms == Permutations({red, green})"), moduleText)
    let config = try contract.translate().config
    XCTAssertTrue(config.contains("SYMMETRY SymmetricPerms"), config)

    let failing = """
      /// @symmetric
      enum Color {
        case red, green
      }
      var color: Color = "red"
      var count: Int = 0
      func toggle() {
        color = color == "red" ? "green" : "red"
        count = 1
      }
      /// @always
      func zero() -> Bool { return count == 0 }
      """
    XCTAssertEqual(try check(failing, module: "SymmetricFails").1, 12)
  }

  func testRefinesAbstractSpec() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "swift-refines-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let abstractSource = """
      ---- MODULE AbstractCounter ----
      EXTENDS Integers
      VARIABLES count
      Init == count = 0
      Next == count' = IF count < 2 THEN count + 1 ELSE count
      ====
      """
    try abstractSource.write(
      to: directory.appendingPathComponent("AbstractCounter.tla"), atomically: true, encoding: .utf8
    )

    let passingSource = """
      var count: Int = 0
      func step() {
        if count < 2 { count += 1 }
      }
      /// @refines ./AbstractCounter.tla
      func refinesCounter() -> (count: Int) { return (count: count) }
      """
    let passingFile = directory.appendingPathComponent("Concrete.swift")
    try passingSource.write(to: passingFile, atomically: true, encoding: .utf8)
    let contract = try SwiftSourceCompiler.compile(file: passingFile)
    let moduleText = try contract.translate().module
    XCTAssertTrue(moduleText.contains("RefinementMap1 == [count |-> count]"), moduleText)
    XCTAssertTrue(
      moduleText.contains("INSTANCE AbstractCounter WITH count <- RefinementMap1.count"), moduleText
    )
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)

    let failingSource = """
      var count: Int = 0
      func step() {
        if count < 3 { count += 1 }
      }
      /// @refines ./AbstractCounter.tla
      func refinesCounter() -> (count: Int) { return (count: count) }
      """
    let failingFile = directory.appendingPathComponent("ConcreteFails.swift")
    try failingSource.write(to: failingFile, atomically: true, encoding: .utf8)
    let failingContract = try SwiftSourceCompiler.compile(file: failingFile)
    let (failingStatus, failingTranscript) = try runContractCheck(failingContract)
    XCTAssertEqual(failingStatus, 13, failingTranscript)
  }

  func testModelFileNameDropsTLASuffix() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "swift-model-name-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("Counter.tla.swift")
    try """
    var count: Int = 0
    func step() { count += 1 }
    /// @always
    func small() -> Bool { return count < 2 }
    """.write(to: file, atomically: true, encoding: .utf8)
    let contract = try SwiftSourceCompiler.compile(file: file)
    XCTAssertTrue(try contract.translate().module.contains("---- MODULE Counter ----"))
  }

  func testClassInstanceStoredAsRecordStateVariable() throws {
    let passing = """
      final class Account {
        var balance: Int = 2

        func withdraw(amount: Int) {
          self.balance -= amount
        }
      }

      var account = Account()

      func withdraw(amount: Int) {
        if amount < 1 || amount > 2 { return }
        if account.balance < amount { return }
        account.withdraw(amount: amount)
      }

      func noOverdraft() -> Bool { return account.balance >= 0 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "ClassPass")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("account = [balance |-> 2]"), moduleText)

    let failing = """
      final class Account {
        var balance: Int = 2

        func withdraw(amount: Int) {
          self.balance -= amount
        }
      }

      var account = Account()

      func withdraw(amount: Int) {
        if amount < 1 || amount > 2 { return }
        account.withdraw(amount: amount)
      }

      func noOverdraft() -> Bool { return account.balance >= 0 }
      """
    XCTAssertEqual(try check(failing, module: "ClassFails").1, 12)
  }

  func testExportedClassCreatesInstanceMethodsAsActionsAndInvariants() throws {
    let passing = """
      final class Counter {
        var count: Int = 0

        func increment() {
          if self.count < 2 { self.count += 1 }
        }

        func withinBounds() -> Bool {
          return self.count <= 2
        }
      }
      """
    let (contract, status, transcript, moduleText) = try check(
      passing, module: "ExportedClass")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("Counter_this = [count |-> 0]"), moduleText)
    XCTAssertTrue(moduleText.contains("Counter_increment =="), moduleText)
    XCTAssertTrue(try contract.translate().config.contains("INVARIANT Counter_withinBounds"))

    let failing = """
      final class Counter {
        var count: Int = 0

        func increment() {
          if self.count < 2 { self.count += 1 }
        }

        func atMostOne() -> Bool {
          return self.count <= 1
        }
      }
      """
    XCTAssertEqual(try check(failing, module: "ExportedClassFails").1, 12)
  }

  func testActorCreatesInstanceMethodsAsActionsAndInvariants() throws {
    let passing = """
      actor Counter {
        var count: Int = 0

        func increment() {
          if self.count < 2 { self.count += 1 }
        }

        func withinBounds() -> Bool {
          return self.count <= 2
        }
      }
      """
    let (contract, status, transcript, moduleText) = try check(
      passing, module: "ActorCounter")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("Counter_this = [count |-> 0]"), moduleText)
    XCTAssertTrue(moduleText.contains("Counter_increment =="), moduleText)
    XCTAssertTrue(try contract.translate().config.contains("INVARIANT Counter_withinBounds"))

    let failing = """
      actor Counter {
        var count: Int = 0

        func increment() {
          count += 1
        }

        func atMostOne() -> Bool {
          return count <= 1
        }
      }
      """
    let (_, status2, transcript2, _) = try check(failing, module: "ActorCounterFails")
    XCTAssertEqual(status2, 12, transcript2)
    XCTAssertTrue(transcript2.contains("Invariant Counter_atMostOne is violated."), transcript2)
  }

  func testExportedClassStopsAfterThousandStates() throws {
    let source = """
      final class Counter {
        var count: Int = 0

        func increment() {
          if self.count < 1005 { self.count += 1 }
        }
      }
      """
    let (_, status, transcript, _) = try check(source, module: "ClassLimit")
    XCTAssertEqual(status, 75, transcript)
    XCTAssertTrue(transcript.contains("more than 1,000 states"), transcript)
  }

  func testCatchRunsForConditionallyThrowingHelper() throws {
    let source = """
      var count: Int = 3
      var caught: Bool = false

      private func take(_ n: Int) throws {
        if n <= 0 { throw Failure.bad }
        count -= n
      }

      func attempt(_ n: Int) {
        do { try take(n) } catch { caught = true }
      }

      func neverCaught() -> Bool { return !caught }
      """
    let (_, status, transcript, _) = try check(source, module: "ConditionalCatch")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("caught = TRUE"), transcript)
  }

  func testThrowInOneBranchSkipsRemainingStatements() throws {
    let passing = """
      var count: Int = 0

      func step() {
        if count > 0 { return }
        if count == 0 {
          count = 1
          throw Error.zero
        }
        count += 1
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let (_, status, transcript, _) = try check(passing, module: "ThrowRemaining")
    XCTAssertEqual(status, 0, transcript)

    let failing = passing.replacingOccurrences(
      of: "func atMostOne() -> Bool { return count <= 1 }",
      with: "func unchanged() -> Bool { return count == 0 }")
    let (_, failStatus, failTranscript, _) = try check(failing, module: "ThrowRemainingFail")
    XCTAssertEqual(failStatus, 12)
    XCTAssertTrue(failTranscript.contains("count = 1"), failTranscript)
  }

  func testGenericFunctionAndStructUseConcreteTypes() throws {
    let functionPassing = """
      var count: Int = 0

      private func identity<T>(_ value: T) -> T {
        return value
      }

      func step() {
        if count < 2 { count = identity(count) + 1 }
      }

      func atMostTwo() -> Bool { return count <= 2 }
      """
    let (_, functionStatus, functionTranscript, _) = try check(
      functionPassing, module: "GenericFunction")
    XCTAssertEqual(functionStatus, 0, functionTranscript)

    let functionFailing = functionPassing.replacingOccurrences(
      of: "func atMostTwo() -> Bool { return count <= 2 }",
      with: "func belowTwo() -> Bool { return count < 2 }")
    XCTAssertEqual(try check(functionFailing, module: "GenericFunctionFail").1, 12)

    let structPassing = """
      struct Box<T> {
        var value: T
      }

      var box: Box<Int> = Box<Int>(value: 1)

      func increment() {
        if box.value < 2 { box.value += 1 }
      }

      func atMostTwo() -> Bool { return box.value <= 2 }
      """
    let (_, structStatus, structTranscript, _) = try check(
      structPassing, module: "GenericStruct")
    XCTAssertEqual(structStatus, 0, structTranscript)

    let structFailing = structPassing.replacingOccurrences(
      of: "func atMostTwo() -> Bool { return box.value <= 2 }",
      with: "func belowTwo() -> Bool { return box.value < 2 }")
    XCTAssertEqual(try check(structFailing, module: "GenericStructFail").1, 12)
  }

  func testGenericConstraintsAndWhereClauses() throws {
    let source = """
      struct Box<T: Equatable> where T: Hashable {
        var value: T
      }
      private func same<T>(_ a: T, _ b: T) -> Bool where T: Equatable {
        return a == b
      }
      var box: Box<Int> = Box<Int>(value: 1)
      var flag: Bool = false
      func toggle() { flag = !flag }
      func checks() -> Bool {
        return same(1, 1) && box.value == 1
      }
      """
    let (_, status, transcript, _) = try check(source, module: "GenericConstraints")
    XCTAssertEqual(status, 0, transcript)
  }

  func testGenericConstraintRejectsNonconformingType() {
    assertError(
      """
      struct NotEq { var x: Int }
      private func same<T: Equatable>(_ a: T, _ b: T) -> Bool { return true }
      var n: Int = 0
      func check() -> Bool { return same(NotEq(x: n), NotEq(x: n)) }
      """,
      line: 4, column: 6,
      message: "type 'NotEq' does not satisfy constraint 'Equatable' for 'T'")
  }

  func testProtocolExtensionDefaultMethods() throws {
    let source = """
      var progress: Int = 0
      protocol Runner {
        func tick()
      }
      extension Runner {
        func tick() {
          if progress < 1 { progress += 1 }
        }
      }
      class Counter: Runner {
        var value: Int = 0
      }
      var counter = Counter()
      var done: Bool = false
      func step() {
        if !done {
          counter.tick()
          done = true
        }
      }
      func atMostOne() -> Bool { return progress <= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "ExtensionDefault")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testTypeAliasDefaultArgumentsAndInout() throws {
    let source = """
      typealias Count = Int
      private func add(_ value: Count, _ amount: Count = 2) -> Count {
        return value + amount
      }
      private func bump(_ value: inout Count) {
        value += 1
      }
      var total: Count = 0
      var done: Bool = false
      func step() {
        if !done {
          total = add(total)
          bump(&total)
          done = true
        }
      }
      func atMostThree() -> Bool { return total <= 3 }
      func checks() -> Bool { return add(1) == 3 && add(1, 4) == 5 }
      """
    let (_, status, transcript, _) = try check(source, module: "AliasDefaultsInout")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testStaticMembersAndComputedProperties() throws {
    let source = """
      struct Box {
        var value: Int
        var doubled: Int { return self.value * 2 }
        static func triple(_ x: Int) -> Int { return x * 3 }
        static let offset: Int = 4
      }
      var box: Box = Box(value: 2)
      var total: Int = 0
      var done: Bool = false
      func step() {
        if !done {
          total = Box.triple(box.doubled) + Box.offset
          done = true
        }
      }
      func checks() -> Bool {
        return Box.triple(2) == 6 && box.doubled == 4 && Box.offset == 4 && total <= 20
      }
      """
    let (_, status, transcript, _) = try check(source, module: "StaticComputed")
    XCTAssertEqual(status, 0, transcript)
  }

  func testNestedTypesAndClassComputedProperties() throws {
    let source = """
      class Counter {
        var value: Int = 0
        var doubled: Int { return self.value * 2 }
      }
      struct Outer {
        struct Inner { var x: Int }
        enum Kind { case one; case two }
      }
      var counter = Counter()
      var inner: Outer.Inner = Outer.Inner(x: 1)
      var kind: Outer.Kind = .one
      func step() { if counter.value < 1 { counter.value += 1 } }
      func check() -> Bool {
        return counter.doubled <= 2 && inner.x == 1 && kind == .one
      }
      """
    let (_, status, transcript, _) = try check(source, module: "NestedComputed")
    XCTAssertEqual(status, 0, transcript)
  }

  func testUnusedGenericsAreSkippedWithNote() throws {
    let source = """
      struct Unused<T> {
        var value: T
      }

      func genericAction<T>(_ value: T) {
      }

      var count: Int = 0

      func step() {
        if count < 1 { count += 1 }
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "UnusedGenerics")
    XCTAssertTrue(
      contract.notes.contains { $0.contains("generic struct 'Unused' is skipped") },
      contract.notes.joined(separator: "\n"))
    XCTAssertTrue(
      contract.notes.contains { $0.contains("generic function 'genericAction' is skipped") },
      contract.notes.joined(separator: "\n"))
    let (_, status, transcript, _) = try check(source, module: "UnusedGenerics")
    XCTAssertEqual(status, 0, transcript)
  }

  func testClosuresCompileInline() throws {
    let passing = """
      var values: [Int] = [1, 2, 3]
      var numbers: Set<Int> = [2, 4]
      var map: [Int: Int] = [1: 2, 2: 4]
      var flag: Bool = false

      func toggle() {
        flag = !flag
      }

      func checks() -> Bool {
        return values.first { $0 > 1 } == 2
          && numbers.map { $0 * 2 }.count == 2
          && numbers.filter { $0 > 2 }.count == 1
          && numbers.contains { $0 == 4 }
          && numbers.allSatisfy { $0 > 1 }
          && numbers.reduce(0) { $0 + $1 } == 6
          && numbers.sorted { $0 < $1 }.count == 2
          && map.map { key, value in key + value }.count == 2
          && map.filter { key, value in value > 2 }.count == 1
          && map.contains { key, value in key == 2 }
          && map.reduce(0) { acc, pair in acc + 1 } == 2
      }
      """
    let (_, status, transcript, _) = try check(passing, module: "Closures")
    XCTAssertEqual(status, 0, transcript)

    let failing = passing.replacingOccurrences(
      of: "values.first { $0 > 1 } == 2",
      with: "values.map { $0 * 2 }.reduce(0) { $0 + $1 } == 13")
    XCTAssertEqual(try check(failing, module: "ClosuresFail").1, 12)
  }

  func testClosuresPassedToHelpersAndCollectionMethods() throws {
    let source = """
      private func double(_ value: Int) -> Int { return value * 2 }
      private func apply(_ value: Int, _ transform: (Int) -> Int) -> Int {
        return transform(value)
      }
      private func twice(_ transform: (Int) -> Int, _ value: Int) -> Int {
        let first: Int = transform(value)
        return transform(first)
      }
      private func mapAll(_ values: [Int], _ transform: (Int) -> Int) -> [Int] {
        return values.map(transform)
      }
      private func less(_ a: Int, _ b: Int) -> Bool { return a < b }
      var values: [Int] = [1, 3, 2]
      var numbers: Set<Int> = [1, 3]
      var flag: Bool = false
      func toggle() { flag = !flag }
      func checks() -> Bool {
        return apply(2) { $0 + 3 } == 5
          && apply(3, double) == 6
          && twice({ $0 + 1 }, 2) == 4
          && values.map(double).count == 3
          && mapAll(values) { $0 * 2 }.count == 3
          && values.firstIndex(where: { $0 > 1 }) == 1
          && values.firstIndex { $0 > 9 } == nil
          && values.count(where: { $0 > 1 }) == 2
          && values.min(by: { $0 < $1 }) == 1
          && values.max(by: less) == 3
          && Set(values.map { $0 * 2 }).contains(6)
          && numbers.count { $0 > 1 } == 1
          && numbers.min { $0 < $1 } == 1
      }
      """
    let (_, status, transcript, _) = try check(source, module: "ClosuresExtra")
    XCTAssertEqual(status, 0, transcript)
  }

  func testClosureArgumentTypesAreChecked() {
    assertError(
      """
      var values: [Int] = [1, 2]
      func wrong() -> Bool {
        return values.count { $0 } == 2
      }
      """,
      line: 2, column: 6, message: "count closure must return Bool, found Int")
    assertError(
      """
      private func apply(_ value: Int, _ transform: (Int) -> Int) -> Int {
        return transform(value)
      }
      var flag: Bool = false
      func bad() -> Bool {
        return apply(2) { true } == 1
      }
      """,
      line: 5, column: 6, message: "closure returns Bool, expected Int")
  }

  func testForEachFoldsCollectionIntoState() throws {
    let source = """
      var values: [Int] = [1, 2, 3]
      var total: Int = 0
      var active: Bool = true
      func addAll() {
        if active {
          values.forEach { total += $0 }
          active = false
        }
      }
      func atMostSix() -> Bool { return total <= 6 }
      """
    let (_, status, transcript, module) = try check(source, module: "ForEachFold")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
    XCTAssertTrue(module.contains("FoldSeq("), module)
    let failing = source.replacingOccurrences(
      of: "func atMostSix() -> Bool { return total <= 6 }",
      with: "func atMostSix() -> Bool { return total < 6 }")
    let (_, failingStatus, failingTranscript, _) = try check(failing, module: "ForEachFoldFail")
    XCTAssertEqual(failingStatus, 12, failingTranscript)
    XCTAssertTrue(failingTranscript.contains("total = 6"), failingTranscript)
  }

  func testProtocolConcreteCallsAndExistentialRefusal() throws {
    let passing = """
      protocol Counted {
        func bump()
      }

      final class Counter: Counted {
        var count: Int = 0

        func bump() {
          if self.count < 2 { self.count += 1 }
        }
      }

      var counter = Counter()

      func advance() {
        counter.bump()
      }

      func atMostTwo() -> Bool { return counter.count <= 2 }
      """
    let (_, status, transcript, _) = try check(passing, module: "ProtocolConcrete")
    XCTAssertEqual(status, 0, transcript)

    let failing = passing.replacingOccurrences(
      of: "if self.count < 2 { self.count += 1 }",
      with: "if self.count < 3 { self.count += 1 }"
    )
    .replacingOccurrences(
      of: "func atMostTwo() -> Bool { return counter.count <= 2 }",
      with: "func atMostTwo() -> Bool { return counter.count <= 1 }")
    XCTAssertEqual(try check(failing, module: "ProtocolFail").1, 12)

    let existential = """
      protocol Counted {
        func bump()
      }

      class Counter: Counted {
        var count: Int = 0

        func bump() {
          if self.count < 1 { self.count += 1 }
        }
      }

      var count: Int = 0

      func advance(item: any Counted) {
        count = 1
      }

      func atMostOne() -> Bool { return count <= 1 }
      """
    let (_, existentialStatus, existentialTranscript, _) = try check(
      existential, module: "ProtocolExistential")
    XCTAssertEqual(existentialStatus, 0, existentialTranscript)

    assertError(
      """
      protocol Counted {
        func bump()
      }

      var count: Int = 0

      func advance(item: Counted) {
        count = 1
      }

      func atMostOne() -> Bool { return count <= 1 }
      """,
      line: 7, column: 6,
      message: "protocol type 'Counted' is not supported")
  }

  func testEscapingClosureIsRefused() throws {
    assertError(
      """
      var values: [Int] = [1]

      func keep() {
        let f = { $0 + 1 }
        values = values.map(f)
      }
      """,
      line: 4, column: 7,
      message: "escaping closures are not supported")
  }

  func testEmptyDictionaryInitializerIsAFunction() throws {
    let source = """
      var table: [Bool: Bool] = [:]

      func setKey(_ key: Bool) {
        table[key] = true
      }

      func atMostTwoKeys() -> Bool { return table.count <= 2 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "EmptyDict")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      moduleText.contains("table = [dictionaryKey \\in {} |-> dictionaryKey]"), moduleText)
  }

  func testDictionaryReadMissingKeyIsNull() throws {
    let source = """
      var counts: [String: Int] = [:]

      func setA() {
        counts["a"] = 1
      }

      func missingB() -> Bool { return counts["b"] != 1 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "DictRead")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      moduleText.contains("IF \"b\" \\in DOMAIN counts THEN counts[\"b\"] ELSE Null"),
      moduleText)
  }

  func testForceUnwrapMissingKeyIsATrap() throws {
    let source = """
      var counts: [String: Int] = [:]

      func readMissing() {
        let value = counts["b"]!
        counts["a"] = value
      }
      """
    let (_, status, transcript, _) = try check(source, module: "DictUnwrapTrap")
    XCTAssertNotEqual(status, 0)
    XCTAssertTrue(transcript.contains("Attempted to access index 1 of tuple"), transcript)
    XCTAssertTrue(transcript.contains("counts = <<>>"), transcript)
  }

  func testDictionaryUpdateAddsNewKeys() throws {
    let source = """
      var table: [Bool: Bool] = [true: false]

      func setKey(_ key: Bool) {
        table[key] = !key
      }

      func atMostTwoKeys() -> Bool { return table.count <= 2 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "DictUpdate")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftDictKey"), moduleText)
  }

  func testNestedDictionaryUpdatesUseDistinctBinders() throws {
    let source = """
      var buckets: [String: Int] = ["a": 0]

      func put(key: String, value: Int) {
        if key != "a" || buckets[key]! > 5 { return }
        buckets[key] = buckets[key]! + 1
        if value > 0 { buckets[key] = value }
      }

      func small() -> Bool { return buckets.count == 1 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "NestedDictUpdate")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftDictKey1"), moduleText)
  }

  func testAliasingClassInstanceUpdatesTheSharedInstance() throws {
    let passing = """
      final class Account {
        var balance: Int = 2
      }

      var account = Account()
      var alias = account

      func spend() {
        if alias.balance > 0 { alias.balance -= 1 }
      }

      func noOverdraft() -> Bool { return account.balance >= 0 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "AliasPass")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftHeap_Account"), moduleText)

    let failing = passing.replacingOccurrences(
      of: "return account.balance >= 0",
      with: "return account.balance >= 2")
    XCTAssertEqual(try check(failing, module: "AliasFail").1, 12)
  }

  func testThrowInsideLoopStopsTheLoop() throws {
    let passing = """
      var n: Int = 0

      func step() {
        if n > 0 { return }
        var i = 0
        while i < 2 {
          i += 1
          if i == 2 { throw Error.stop }
          n += 1
        }
      }

      /// @always
      func ok() -> Bool { return n <= 1 }
      """
    let (_, status, transcript, _) = try check(passing, module: "LoopThrow")
    XCTAssertEqual(status, 0, transcript)
  }

  func testThrowInsideLoopIsCaughtAfterTheLoop() throws {
    let passing = """
      var n: Int = 0
      var c: Int = 0

      func step() {
        if n > 0 { return }
        var i = 0
        do {
          while i < 3 {
            i += 1
            if i == 2 { throw Error.stop }
            n += 1
          }
        } catch {
          c += 1
        }
      }

      /// @always
      func ok() -> Bool { return (n == 0 && c == 0) || (n == 1 && c == 1) }
      """
    let (_, status, transcript, _) = try check(passing, module: "LoopCatch")
    XCTAssertEqual(status, 0, transcript)
  }

  func testThrowInsideLoopIsCaughtInTheSameIteration() throws {
    let passing = """
      var n: Int = 0
      var c: Int = 0

      func step() {
        if n > 0 { return }
        var i = 0
        while i < 2 {
          i += 1
          do {
            if i == 2 { throw Error.stop }
            n += 1
          } catch {
            c += 1
          }
        }
      }

      /// @always
      func ok() -> Bool { return (n == 0 && c == 0) || (n == 1 && c == 1) }
      """
    let (_, status, transcript, _) = try check(passing, module: "LoopCatchInner")
    XCTAssertEqual(status, 0, transcript)
  }

  func testThrowAfterStateChangeKeepsTheChange() throws {
    let failing = """
      var balance: Int = 2

      func withdraw(amount: Int) throws {
        if amount < 1 || amount > 2 { return }
        balance -= amount
        if balance < 0 { throw Error.insufficient }
      }

      func noOverdraft() -> Bool { return balance >= 0 }
      """
    let (_, status, transcript, _) = try check(failing, module: "ThrowAction")
    XCTAssertEqual(status, 12)
    XCTAssertTrue(transcript.contains("balance = -1"), transcript)
  }

  func testThrowBeforeStateChangeActsAsPrecondition() throws {
    let passing = """
      var balance: Int = 2

      func withdraw(amount: Int) throws {
        if amount < 1 || amount > 2 { return }
        if amount > balance { throw Error.insufficient }
        balance -= amount
      }

      func noOverdraft() -> Bool { return balance >= 0 }
      """
    let (_, status, transcript, _) = try check(passing, module: "ThrowGuard")
    XCTAssertEqual(status, 0, transcript)
  }

  func testTryCatchRunsCatchHandlerAfterThrow() throws {
    let passing = """
      var balance: Int = 2
      var caught: Bool = false

      private func take() throws {
        throw Error.insufficient
      }

      func step() {
        if !caught {
          do {
            try take()
          } catch {
            caught = true
            balance -= 1
          }
        }
      }

      func safe() -> Bool { return balance >= 0 }
      """
    let (_, status, transcript, _) = try check(passing, module: "TryCatchPass")
    XCTAssertEqual(status, 0, transcript)

    let failing = passing.replacingOccurrences(
      of: "func safe() -> Bool { return balance >= 0 }",
      with: "func safe() -> Bool { return balance >= 2 }")
    let (_, failStatus, failTranscript, _) = try check(failing, module: "TryCatchFail")
    XCTAssertEqual(failStatus, 12)
    XCTAssertTrue(failTranscript.contains("caught = TRUE"), failTranscript)
  }

  private func check(_ source: String, module: String) throws -> (Contract, Int32, String, String) {
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: module)
    let moduleText = try contract.translate().module
    let (status, transcript) = try runContractCheck(contract)
    return (contract, status, transcript, moduleText)
  }

  private func runContractCheck(_ contract: Contract) throws -> (Int32, String) {
    let result = try contract.check()
    var lines: [String] = []
    if let failure = result.failure {
      lines.append(failure.message)
      if let initial = failure.initialState {
        lines.append(try formatState(initial))
      }
      for (index, step) in failure.trace.enumerated() {
        lines.append("State \(index + 1): <\(step.label ?? step.action ?? "Initial predicate")>")
        lines.append(try step.text ?? formatState(step.state))
      }
    } else if let violation = result.violation {
      switch result.status {
      case .invariantViolation:
        lines.append("Invariant \(violation.name) is violated.")
      case .deadlock:
        lines.append("Error: Deadlock reached.")
      case .livenessViolation:
        lines.append("Action property \(violation.name) is violated.")
      default:
        lines.append("\(result.status.rawValue): \(violation.name)")
      }
      for (index, step) in violation.trace.enumerated() {
        lines.append("State \(index + 1): <\(step.label ?? step.action ?? "Initial predicate")>")
        lines.append(try step.text ?? formatState(step.state))
      }
    } else if result.status == .success {
      lines.append("Model checking completed. No error has been found.")
    }
    lines.append(
      "\(result.generatedStates) states generated, \(result.distinctStates) distinct states found, \(result.queuedStates) states left on queue."
    )
    let status = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
    return (status, lines.joined(separator: "\n"))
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
    XCTAssertTrue(
      moduleText.contains("Spec == Init /\\ [][Next]_vars /\\ WF_vars(increment)"), moduleText)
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

  func testActionParameters() throws {
    let passing = """
      var count: Int = 0
      func add(by amount: Int) {
        if count + amount <= 3 && count + amount >= -3 { count += amount }
      }
      func bounded() -> Bool { return count >= -3 && count <= 3 }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "ActionParameters")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("add(amount) =="), moduleText)
    XCTAssertTrue(
      moduleText.contains("Next == (\\E amount \\in -3..3 : add(amount))"), moduleText)

    let fairSource = """
      var count: Int = 0
      /// @fair
      func set(to value: Int) { count = value }
      func nonNegative() -> Bool { return count >= 0 }
      """
    let fairContract = try SwiftSourceCompiler.compile(
      source: fairSource, moduleName: "ActionParametersFair")
    let fairModule = try fairContract.translate().module
    XCTAssertTrue(
      fairModule.contains("setStep == \\E value \\in -3..3 : set(value)"), fairModule)
    XCTAssertTrue(
      fairModule.contains("\\A value \\in -3..3 : WF_vars(set(value))"), fairModule)

    let failing = """
      var count: Int = 0
      func add(by amount: Int) {
        count += amount
      }
      func bounded() -> Bool { return count >= -3 && count <= 3 }
      """
    XCTAssertEqual(try check(failing, module: "ActionParametersFail").1, 12)
  }

  func testStructEnumTupleAndOptionalState() throws {
    let passing = """
      enum Mode {
        case off, on
      }
      struct Point {
        var x: Int
        var y: Bool
      }
      var mode: Mode = .off
      var point: Point = Point(x: 0, y: false)
      var pair: (Int, Bool) = (0, false)
      var maybe: Int?
      var count: Int = 0
      func advance() {
        switch mode {
        case .off:
          mode = .on
          point.x = 1
          pair.0 = 1
        case .on:
          mode = .off
          point.y = true
          pair.1 = true
        default:
          mode = .off
        }
      }
      func fill() {
        if let value = maybe {
          count = value
        } else {
          maybe = 1
          point.y = true
        }
      }
      func guarded() {
        guard let value = maybe else { return }
        if value <= 2 { count = value + 1 }
      }
      func clear() {
        maybe = nil
      }
      func read() {
        if point.y && pair.1 { count = point.x }
      }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "CompositeState")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("[point EXCEPT !.x = 1]"), moduleText)
    XCTAssertTrue(moduleText.contains("[pair EXCEPT ![1] = 1]"), moduleText)
    XCTAssertTrue(moduleText.contains("maybe' = Null"), moduleText)
    XCTAssertTrue(moduleText.contains("IF (maybe /= Null) THEN"), moduleText)
    XCTAssertTrue(moduleText.contains("point.y"), moduleText)
    XCTAssertTrue(moduleText.contains("point.x"), moduleText)
    XCTAssertTrue(moduleText.contains("pair[2]"), moduleText)

    let failing = """
      struct Point {
        var x: Int
      }
      var point: Point = Point(x: 0)
      func bad() {
        point.x = 4
      }
      func bounded() -> Bool { return point.x <= 3 }
      """
    XCTAssertEqual(try check(failing, module: "CompositeStateFails").1, 12)
  }

  func testOptionalStringNilCollisionCheck() throws {
    let passing = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNamed() -> Bool { return name != nil }
      """
    let (_, status, transcript, _) = try check(passing, module: "NilStringPass")
    XCTAssertEqual(status, 0, transcript)

    let failing = """
      var name: String? = "Nil"

      func setName(value: String) {
        name = value
      }

      func isNil() -> Bool { return name == nil }
      """
    let (_, failStatus, failTranscript, _) = try check(failing, module: "NilStringFail")
    XCTAssertEqual(failStatus, 12, failTranscript)
  }

  func testCollectionState() throws {
    let passing = """
      var xs: [Bool] = [true]
      var s: Set<Bool> = [true]
      var d: [Bool: Bool] = [true: false]
      var n: Int = 0
      func arrStep() {
        if xs.isEmpty {
          xs.append(true)
        } else if xs.count < 3 {
          xs.append(false)
          xs[0] = true
          if xs.contains(false) { n = xs.count }
        } else {
          xs.removeFirst()
        }
      }
      func setStep() {
        if s.contains(true) { s.remove(true) } else { s.insert(true) }
        if s.isEmpty { n = 0 } else { n = s.count }
      }
      func dictStep() {
        let value = d[true]!
        d[true] = !value
        if d.isEmpty { n = 2 } else { n = d.count }
      }
      func shrink() {
        if xs.count == 2 { xs.removeLast() }
      }
      func readFirst() {
        if !xs.isEmpty {
          let first = xs[0]
          if first { n = 1 } else { n = 0 }
        }
      }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "Collections")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("Append(xs, TRUE)"), moduleText)
    XCTAssertTrue(moduleText.contains("Tail(xs)"), moduleText)
    XCTAssertTrue(moduleText.contains("SubSeq(xs, 1, Len(xs) - 1)"), moduleText)
    XCTAssertTrue(moduleText.contains("![0 + 1] = TRUE"), moduleText)
    XCTAssertTrue(moduleText.contains("xs[(0 + 1)]"), moduleText)
    XCTAssertTrue(moduleText.contains("\\E i \\in DOMAIN"), moduleText)
    XCTAssertTrue(moduleText.contains("(s \\cup {TRUE})"), moduleText)
    XCTAssertTrue(moduleText.contains("(s \\ {TRUE})"), moduleText)
    XCTAssertTrue(moduleText.contains("Cardinality((IF (TRUE \\in s)"), moduleText)
    XCTAssertTrue(moduleText.contains("d[TRUE]"), moduleText)
    XCTAssertTrue(
      moduleText.contains("[TlaSwiftDictKey \\in DOMAIN d \\cup {TRUE}"), moduleText)
    XCTAssertTrue(moduleText.contains("Cardinality(DOMAIN"), moduleText)

    let outOfRange = """
      var xs: [Int] = [1, 2]
      func bad() {
        xs[5] = 3
      }
      """
    XCTAssertNotEqual(try check(outOfRange, module: "CollectionOutOfRange").1, 0)
  }

  func testMutableLocalsAndForLoops() throws {
    let passing = """
      var count: Int = 0
      func sum() {
        var total = 0
        for i in 0...2 {
          total += i
        }
        count = total
      }
      """
    let (_, status, transcript, moduleText) = try check(passing, module: "ForLoops")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("(((0 + 0) + 1) + 2)"), moduleText)

    let runtime = """
      var count: Int = 0
      /// @range(0...3)
      func sum(limit: Int) {
        var total = 0
        for i in 0...limit { total += i }
        count = total
      }
      """
    let (_, runtimeStatus, runtimeTranscript, runtimeModule) = try check(
      runtime, module: "RuntimeForLoops")
    XCTAssertEqual(runtimeStatus, 0, runtimeTranscript)
    XCTAssertTrue(runtimeModule.contains("RECURSIVE SwiftLoop1"), runtimeModule)

    let arrayLoop = """
      var items: [Int] = [1, 2, 3]
      var total: Int = 0
      func sumItems() {
        var result = 0
        for item in items { result += item }
        total = result
      }
      """
    let (_, arrayStatus, arrayTranscript, arrayModule) = try check(
      arrayLoop, module: "ArrayLoop")
    XCTAssertEqual(arrayStatus, 0, arrayTranscript)
    XCTAssertTrue(arrayModule.contains("RECURSIVE SwiftLoop1"), arrayModule)
    XCTAssertTrue(arrayModule.contains("Len(swiftLoopSnap_0)"), arrayModule)
  }

  func testStrideReversedAndIndicesLoops() throws {
    let strideSource = """
      var total: Int = 0
      func sumEven(limit: Int) {
        var result = 0
        for i in stride(from: 0, to: limit, by: 2) { result += i }
        total = result
      }
      """
    let (_, strideStatus, strideTranscript, strideModule) = try check(
      strideSource, module: "StrideLoop")
    XCTAssertEqual(strideStatus, 0, strideTranscript)
    XCTAssertTrue(strideModule.contains("swiftLoopIndex + swiftLoopSnap_1"), strideModule)

    let reversedSource = """
      var items: [Int] = [1, 2, 3]
      var first: Int = 0
      func takeReversedFirst() {
        var seen = 0
        for item in items.reversed() {
          if seen == 0 { first = item }
          seen += 1
        }
      }
      """
    let (_, reversedStatus, reversedTranscript, reversedModule) = try check(
      reversedSource, module: "ReversedLoop")
    XCTAssertEqual(reversedStatus, 0, reversedTranscript)
    XCTAssertTrue(reversedModule.contains("swiftLoopIndex < 1"), reversedModule)

    let indicesSource = """
      var items: [Int] = [1, 2, 3]
      var total: Int = 0
      func sumIndices() {
        var result = 0
        for i in items.indices { result += i }
        total = result
      }
      """
    let (_, indicesStatus, indicesTranscript, indicesModule) = try check(
      indicesSource, module: "IndicesLoop")
    XCTAssertEqual(indicesStatus, 0, indicesTranscript)
    XCTAssertTrue(indicesModule.contains("swiftLoopIndex >= swiftLoopSnap_0"), indicesModule)

    let whereSource = """
      var items: [Int] = [1, 2, 3, 4]
      var total: Int = 0
      func sumLarge() {
        var result = 0
        for item in items where item > 2 { result += item }
        total = result
      }
      """
    let (_, whereStatus, whereTranscript, whereModule) = try check(
      whereSource, module: "WhereLoop")
    XCTAssertEqual(whereStatus, 0, whereTranscript)
    XCTAssertTrue(whereModule.contains("IF (swiftLoopIndex"), whereModule)
  }

  func testRefusesUnknownDeclarationAttribute() {
    let source = """
      var count: Int = 0
      @UnsupportedAttribute
      func increment() { count += 1 }
      """
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: source, moduleName: "Attribute")
    ) { error in
      XCTAssertTrue(
        "\(error)".contains("attribute @UnsupportedAttribute is not supported"), "\(error)")
      XCTAssertTrue("\(error)".hasPrefix("2:2:"), "\(error)")
    }
    let tagNamed = """
      var count: Int = 0
      @always
      func atMostThree() -> Bool { return count <= 3 }
      """
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: tagNamed, moduleName: "TagAttribute")
    ) { error in
      XCTAssertTrue(
        "\(error)".contains("write `/// @always` above the function"), "\(error)")
    }
    let invariantNamed = """
      var count: Int = 0
      @invariant
      func atMostThree() -> Bool { return count <= 3 }
      """
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: invariantNamed, moduleName: "InvariantAttribute")
    ) { error in
      XCTAssertTrue(
        "\(error)".contains("write `/// @always` above the function"), "\(error)")
    }
    let allowed = """
      var count: Int = 0
      @discardableResult
      @inlinable
      func increment() -> Int { count += 1; return count }
      """
    XCTAssertNoThrow(
      try SwiftSourceCompiler.compile(source: allowed, moduleName: "AllowedAttribute"))
  }

  func testWhileLoopInActionIsCompiled() throws {
    let source = """
      var count: Int = 0
      func loop() { while count < 3 { count += 1 } }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "WhileLoop")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("SwiftLoop"))
  }

  func testSkipsFunctionsWithUnlistableParameterTypes() throws {
    let source = """
      var count: Int = 0
      func good() { if count < 3 { count += 1 } }
      func bad(value: Double) { count = 0 }
      """
    let (contract, status, transcript, moduleText) = try check(source, module: "Skips")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertEqual(contract.skippedFunctions.map(\.name), ["bad"])
    XCTAssertTrue(
      contract.skippedFunctions[0].reason.contains("parameter 'value'"),
      contract.skippedFunctions[0].reason)
    XCTAssertTrue(contract.skippedFunctions[0].reason.contains("Double"))
    XCTAssertFalse(moduleText.contains("bad"))

    let allSkipped = """
      var count: Int = 0
      func bad(value: Double) { count = 0 }
      """
    let allContract = try SwiftSourceCompiler.compile(source: allSkipped, moduleName: "AllSkipped")
    XCTAssertEqual(allContract.skippedFunctions.count, 1)
    XCTAssertEqual(allContract.exportedFunctionCount, 1)
  }

  func testSkipsFunctionsWithTooManyArgumentLists() throws {
    let source = """
      var count: Int = 0
      func takeThree(a: [Int], b: [Int], c: [Int]) { count = 1 }
      func good() { count = 2 }
      """
    let (contract, status, transcript, _) = try check(source, module: "ArgumentLists")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertEqual(contract.skippedFunctions.map(\.name), ["takeThree"])
    XCTAssertEqual(
      contract.skippedFunctions[0].reason,
      "its parameters make 64,000,000 argument lists, more than the 1,000,000 it lists")
  }

  func testSuccessfulRunReportsBounds() throws {
    let source = """
      var x: Int = 0
      var xs: [Int] = []
      func step(_ n: Int) {
        if x < 3 && n > 0 { x = n }
        if xs.count < 3 { xs.append(1) }
      }
      /// @always
      func ok() -> Bool { return x >= 0 && x <= 3 && xs.count <= 3 }
      """
    let (contract, status, transcript, _) = try check(source, module: "BoundNotes")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("No error has been found."), transcript)
    XCTAssertTrue(
      contract.notes.contains("TLA-swift calls step with numbers in -3..3"),
      contract.notes.description)
    XCTAssertTrue(
      contract.notes.contains("TLA-swift checked for x numbers in -3..3"),
      contract.notes.description)
    XCTAssertTrue(
      contract.notes.contains(
        "TLA-swift checked for xs numbers in -3..3 and arrays up to length 3"),
      contract.notes.description)
  }

  func testNarrowsStructParametersWithMoreThanAMillionValues() throws {
    let source = """
      struct Span {
        var a: Int
        var b: Int
        var c: Int
        var d: Int
        var e: Int
        var f: Int
        var g: Int
        var h: Int
      }
      var seen: Int = 0
      func check(span: Span) { seen = 1 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Narrow")
    XCTAssertEqual(contract.actions.count, 1)
    XCTAssertTrue(contract.actions[0].parameters[0].domain.contains("-1..1"))
    XCTAssertEqual(
      contract.notes,
      [
        "TLA-swift calls check with numbers in Span as -1..1",
        "TLA-swift checked for seen numbers in -3..3",
      ])

    let fields = (0..<20).map { "  var f\($0): Int" }.joined(separator: "\n")
    let wide = """
      struct Wide {
      \(fields)
      }
      var seen: Int = 0
      func check(wide: Wide) { seen = 1 }
      """
    let wideContract = try SwiftSourceCompiler.compile(source: wide, moduleName: "Wide")
    XCTAssertEqual(wideContract.skippedFunctions.map(\.name), ["check"])
    XCTAssertEqual(
      wideContract.skippedFunctions[0].reason,
      "its parameter 'wide' takes values TLA-swift can't list: Wide isn't finite: it has 1,048,576 values with numbers as 0..1, more than the 1,000,000 TLA-swift lists"
    )
  }

  func testTruncatingDivisionAndOverflow() throws {
    let division = """
      var count: Int = 1
      func divide() {
        if count == 1 { count = -3 / 2 } else { count = 1 }
      }
      func valid() -> Bool { return count == 1 || count == -1 }
      """
    let (_, status, transcript, moduleText) = try check(division, module: "SwiftDivision")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftDiv"), moduleText)

    let remainder = """
      var count: Int = 0
      func mod() { count = (-3 % 2) + 2 }
      func valid() -> Bool { return count == 0 || count == 1 }
      """
    XCTAssertEqual(try check(remainder, module: "SwiftRemainder").1, 0)

    let overflow = """
      var count: Int = 0
      func overflow() { count = 2147483647 + 1 }
      """
    XCTAssertNotEqual(try check(overflow, module: "SwiftOverflow").1, 0)

    let divideByZero = """
      var count: Int = 0
      func divide() { count = 1 / 0 }
      """
    XCTAssertNotEqual(try check(divideByZero, module: "SwiftDivideByZero").1, 0)
  }

  func testDeadlockCheckingOption() throws {
    let source = """
      var count: Int = 0
      func start() {
        if count >= 1 { return }
        count += 1
      }
      """
    var contract = try SwiftSourceCompiler.compile(source: source, moduleName: "DeadlockOption")
    let (initialStatus, initialTranscript) = try runContractCheck(contract)
    XCTAssertEqual(initialStatus, 0, initialTranscript)
    contract.checksDeadlock = true
    let (deadlockStatus, deadlockTranscript) = try runContractCheck(contract)
    XCTAssertEqual(deadlockStatus, 11, deadlockTranscript)
  }

  func testStateIsNotLimitedToInitialDomainList() throws {
    let source = """
      var balance: Int = 0
      func deposit() {
        if balance >= 5 { return }
        balance += 1
      }
      func atMostFive() -> Bool { return balance <= 5 }
      """
    let (_, status, transcript, _) = try check(source, module: "GrowingState")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("6 distinct states found"), transcript)
  }

  func testAssociatedEnumSwitchAndBindings() throws {
    let source = """
      enum Phase {
        case idle
        case retrying(attempts: Int)
        case done
      }
      var phase: Phase = .retrying(attempts: 1)
      func step() {
        switch phase {
        case .retrying(let attempts):
          if attempts < 3 { phase = .retrying(attempts: attempts + 1) } else { phase = .done }
        case .idle:
          phase = .retrying(attempts: 1)
        case .done:
          phase = .done
        }
      }
      func ifCase() {
        if case let .done = phase {
          phase = .idle
        }
      }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "Phases")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("5 distinct states found"), transcript)
    XCTAssertTrue(moduleText.contains("tag"), moduleText)
    XCTAssertTrue(moduleText.contains("attempts"), moduleText)
  }

  func testAssociatedEnumBugLosesRetryCount() throws {
    let source = """
      enum Phase {
        case idle
        case retrying(attempts: Int)
        case done
      }
      var phase: Phase = .retrying(attempts: 1)

      func retry() {
        guard case let .retrying(attempts) = phase else { return }
        if attempts >= 3 { phase = .done } else { phase = .retrying(attempts: 0) }
      }

      /// @always
      func retriesAdvance() -> Bool { return phase != .retrying(attempts: 0) }
      """
    let (_, status, transcript, _) = try check(source, module: "RetryBug")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant retriesAdvance is violated."), transcript)
    XCTAssertTrue(transcript.contains("retrying"), transcript)
  }

  func testAssociatedEnumRefusals() {
    assertError(
      """
      enum Phase { case retrying(attempts: Int); case done }
      var phase: Phase = .done
      func step() {
        switch phase {
        case .retrying(let first, let second):
          phase = .done
        case .done:
          phase = .done
        }
      }
      """,
      line: 4, column: 3, message: "pattern for 'retrying' needs 1 binding(s), found 2")
    assertError(
      """
      enum Phase { case retrying(attempts: Int); case done }
      var phase: Phase = .done
      func step() {
        phase = .retrying(attempts: "bad")
      }
      """,
      line: 4, column: 3, message: "associated value 1 of 'retrying' has type String, expected Int")
  }

  func testProtocolExistentialsUseTaggedRecords() throws {
    let source = """
      protocol P {
        func step()
      }
      class A: P {
        var x: Int = 0
        func step() { if self.x < 1 { self.x += 1 } }
      }
      class B: P {
        var y: Bool = false
        func step() { self.y = true }
      }
      var firstCounter = A()
      var secondCounter = B()
      var item: any P = A()
      func tick() { item.step() }
      func swap() { item = B() }
      func ok() -> Bool { return true }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "ProtocolAny")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("4 distinct states found"), transcript)
    XCTAssertTrue(moduleText.contains("tag |->"), moduleText)
    XCTAssertTrue(moduleText.contains("item.tag = \"A\""), moduleText)
  }

  func testProtocolExistentialBugCallsWrongConformer() throws {
    let source = """
      protocol P {
        func bump()
      }
      class Counter: P {
        var field: Int = 0
        func bump() {
          if self.field < 2 {
            self.field += 1
          }
          count += 1
        }
      }
      var count: Int = 0
      var item: any P = Counter()
      func advance() {
        item.bump()
      }
      /// @always
      func atMostTwo() -> Bool { return count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "ProtocolBug")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant atMostTwo is violated."), transcript)
    XCTAssertTrue(transcript.contains("tag |-> \"Counter\""), transcript)
  }

  func testProtocolExistentialRefusesNonconformingType() {
    assertError(
      """
      protocol P {
        func bump()
      }
      class Good: P {
        var count: Int = 0
        func bump() { self.count += 1 }
      }
      class Bad {
        var count: Int = 0
      }
      var item: any P = Good()
      func advance() {
        item = Bad()
      }
      func ok() -> Bool { return true }
      """,
      line: 13, column: 3, message: "type 'Bad' does not conform to protocol 'P'")
  }

  func testOrdinaryEnumPatternAndSwitchProblem() throws {
    let source = """
      enum Order: Equatable {
        case pending(retries: Int)
        case paid
        case failed(reason: String)
      }
      var order: Order = .pending(retries: 0)
      func retry() {
        if case .pending(let retries) = order, retries < 3 {
          order = .pending(retries: retries + 1)
        }
      }
      func pay() { if case .pending = order { order = .paid } }
      func bounded() -> Bool {
        switch order {
        case .pending(let r): return r <= 2
        default: return true
        }
      }
      """
    let (_, status, transcript, _) = try check(source, module: "OrdinaryEnum")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant bounded is violated."), transcript)
    XCTAssertTrue(transcript.contains("retries |-> 3"), transcript)
  }

  func testOrdinaryCartCollectionProblem() throws {
    let source = """
      struct Item { let id: Int; var qty: Int }
      var cart: [Item] = []
      func add(id: Int) {
        guard id >= 1 && id <= 2 else { return }
        if let index = cart.firstIndex(where: { $0.id == id }) {
          if cart[index].qty < 2 { cart[index].qty += 1 }
        } else {
          cart.append(Item(id: id, qty: 1))
        }
      }
      func remove(id: Int) { cart.removeAll { $0.id == id } }
      func unique() -> Bool { return Set(cart.map { $0.id }).count == cart.count }
      """
    let (_, status, transcript, _) = try check(source, module: "OrdinaryCart")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("13 distinct states found"), transcript)
  }

  func testOrdinaryQueueTrapProblem() throws {
    let source = """
      var queue: [Int] = []
      func push(_ x: Int) { guard (0...1).contains(x), queue.count < 3 else { return }; queue.insert(x, at: 0) }
      func pop() -> Int? { return queue.popLast() }
      func drop() { queue.removeFirst() }
      func ok() -> Bool { return queue.count <= 3 }
      """
    let (_, status, transcript, _) = try check(source, module: "OrdinaryQueue")
    XCTAssertNotEqual(status, 0)
    XCTAssertTrue(transcript.contains("Tail to the empty sequence"), transcript)
    XCTAssertTrue(transcript.contains("queue = <<>>"), transcript)
  }

  func testOrdinaryClassRateLimiterProblem() throws {
    let source = """
      import Foundation
      final class RateLimiter {
        private var tokens = 2
        private(set) var allowed = 0
        func acquire() -> Bool {
          guard tokens > 0 else { return false }
          tokens -= 1
          allowed += 1
          return true
        }
        func refill() { tokens = min(tokens + 1, 2) }
      }
      let limiter = RateLimiter()
      func neverNegative() -> Bool { return limiter.allowed <= 3 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "OrdinaryLimiter")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant neverNegative is violated."), transcript)
    XCTAssertTrue(transcript.contains("allowed |-> 4"), transcript)
    XCTAssertTrue(moduleText.contains("limiter_acquire =="), moduleText)
  }

  func testDictionaryDefaultSubscriptReads() throws {
    let source = """
      var counts: [String: Int] = ["a": 2]
      var value: Int = 0
      func step() {
        if value < 2 {
          value = counts["a", default: 0] + counts["b", default: 3]
        }
      }
      func bounded() -> Bool { return value <= 5 }
      """
    let (_, status, transcript, _) = try check(source, module: "DictionaryDefaultRead")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testOptionalChainingReadsMember() throws {
    let source = """
      struct Box { var value: Int }
      var box: Box? = Box(value: 2)
      var result: Int = 0
      func step() { if result == 0 { result = box?.value ?? 0 } }
      func clear() {
        if result == 2 {
          box = nil
          result = box?.value ?? 1
        }
      }
      func bounded() -> Bool { return result >= 0 && result <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "OptionalChaining")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
  }

  func testDeferStatementRunsAtBlockExit() throws {
    let source = """
      var value: Int = 0
      func step() {
        if value < 2 {
          defer { value += 1 }
        }
      }
      func bounded() -> Bool { return value <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "DeferStatement")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
  }

  func testLocalClassProtocolAndValueMethods() throws {
    let source = """
      protocol CounterLike {
        func bump()
        func label() -> String
      }
      final class Counter: CounterLike {
        var score: Int = 0
        func bump() { if self.score < 1 { self.score += 1 } }
        func label() -> String { return "counter" }
      }
      var count: Int = 0
      var label: String = ""
      private func name(_ item: any CounterLike) -> String { return item.label() }
      func step() {
        let c = Counter()
        c.bump()
        label = name(c)
        count = c.score
      }
      func bounded() -> Bool { return count <= 1 && (label == "" || label == "counter") }
      """
    let (_, status, transcript, _) = try check(source, module: "LocalClassProtocol")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testGuardReturnValueInHelper() throws {
    let source = """
      var x: Int = 0
      private func score(_ value: Int) -> Int {
        guard value > 0 else { return 7 }
        return value
      }
      func set() { x = score(-1) }
      func ok() -> Bool { return x == 0 || x == 7 }
      """
    let (_, status, transcript, _) = try check(source, module: "GuardReturn")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testUnboundedStringLabelCanBreakInvariant() throws {
    let source = """
      var label: String = "none"
      func finish(_ s: String) { label = s }
      /// @always
      func known() -> Bool { return label == "none" || label == "ok" }
      """
    let (_, status, transcript, _) = try check(source, module: "KnownLabel")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant known is violated."), transcript)
  }

  func testOrdinarySetAndDictionaryProblem() throws {
    let source = """
      var names: Set<String> = []
      var log: [String: Int] = [:]
      func join(_ name: String) { names.insert(name); log[name, default: 0] += 1 }
      func leave(_ name: String) { names.remove(name) }
      func ok() -> Bool { return names.allSatisfy { log[$0] != nil } && log.values.allSatisfy { $0 < 3 } }
      """
    let (_, status, transcript, _) = try check(source, module: "OrdinaryLog")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant ok is violated."), transcript)
    XCTAssertTrue(transcript.contains("a |-> 3"), transcript)
  }

  func testNoisyLinesAreIgnoredAndStringDomainIsBounded() throws {
    let source = """
      import Foundation
      struct S {
        /// A doc comment
        let value: Int
      }
      /// another doc
      final class Box {
        private(set) var count = 0
        /// docs
        func bump() { count += 1 }
      }
      extension Box {
        var doubled: Int { count * 2 }
      }
      var box = Box()
      var seen: Int = 0
      #if DEBUG
      let debugOnly = 1
      #endif
      @discardableResult
      func bump() {
        print("bump")
        box.bump()
        seen += 1
      }
      func namedAda(name: String) { if name == "ada" { seen = 2 } }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Noisy")
    let output = try contract.translate()
    XCTAssertTrue(
      contract.notes.contains("TLA-swift ignores print and logging calls"),
      contract.notes.description)
    XCTAssertTrue(
      output.module.contains("name \\in {\"\", \"a\", \"b\"}"), output.module)
    XCTAssertTrue(output.module.contains("box' = [box EXCEPT !.count"), output.module)
  }

  func testStandardLibraryArrayMethodsCompile() throws {
    let source = """
      var xs: [Int] = [1, 2]
      var seen: Int = 0
      func run() {
        if xs.count != 2 { return }
        xs.append(contentsOf: [3])
        xs.insert(2, at: 1)
        xs.remove(at: 2)
        xs.swapAt(0, 1)
        let p = xs.popLast()
        let first = xs.first
        let last = xs.last
        seen = 1
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "StdlibArray")
    let moduleText = try contract.translate().module
    XCTAssertTrue(moduleText.contains("\\o"), moduleText)
    XCTAssertTrue(moduleText.contains("SubSeq"), moduleText)
    XCTAssertTrue(moduleText.contains("TlaSwiftRemoveIndex"), moduleText)
  }

  func testStandardLibrarySetDictionaryStringAndIntMethods() throws {
    let source = """
      var s: Set<Int> = [1]
      var xs: [Int] = [1, 2]
      var d: [String: Int] = ["a": 1]
      var flag: Bool = false
      func run() {
        if flag { return }
        let inserted = s.insert(2)
        let removed = s.remove(1)
        let diff = s.symmetricDifference(Set([3]))
        let first = xs.first
        let last = xs.last
        let text = "hi"
        flag = inserted.0 && removed != nil && diff.contains(3) && first != nil && last != nil
          && text.count == 2 && !text.isEmpty && text.hasPrefix("h") && text.hasSuffix("i")
          && text + "!" == "hi!" && d.keys.contains("a") && d.values.contains(1)
          && abs(-2) == 2 && 4.isMultiple(of: 2)
      }
      """
    let (_, status, transcript, _) = try check(source, module: "StdlibOther")
    XCTAssertEqual(status, 0, transcript)
  }

  func testUnsupportedSwiftConstructsExplainTheReplacement() {
    assertError(
      "var x: Int = 0\nfunc step() { let f = { x = 1 }; f() }\n",
      line: 2, column: 27, message: "closures cannot assign values")
    assertError(
      "func +(a: Int, b: Int) -> Int { return a + b }\n",
      line: 1, column: 6, message: "operator declarations are not supported")
    assertError(
      "func sum(_ xs: Int...) -> Int { return 1 }\nvar x: Int = 0\n",
      line: 1, column: 19, message: "variadic parameters are not supported")
    assertError(
      "var x: Int = 0\nfunc step() { switch x { case 1: x = 2 default: x = 0 } }\n",
      line: 2, column: 31, message: "switch over non-enum values is not supported")
    assertError(
      "var x: Int = 0\nvar y: Int { return x + 1 }\n",
      line: 2, column: 12, message: "computed properties are not supported")
    assertError(
      "var x: Widget = 0\n",
      line: 1, column: 5, message: "unsupported type 'Widget'")
  }

  func testOrdinaryClassGuardsAndEarlyReturns() throws {
    let source = """
      final class Box {
        var x: Int = 0
        var y: Int = 0
        func step() {
          if x == 0 {
            if y == 0 { x = 1 }
            return
          }
          y = 1
        }
      }
      let box = Box()
      func run() { box.step() }
      /// @always
      func inBounds() -> Bool { return box.x <= 1 && box.y <= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "EarlyReturns")
    XCTAssertEqual(status, 0, transcript)
  }

  func testTrailingCommasInLiterals() throws {
    let source = """
      struct Point { var x: Int; var y: Int }
      var xs: [Int] = [
        1,
        2,
      ]
      var table: [Int: Int] = [
        1: 2,
      ]
      let p = Point(x: 1, y: 2)
      func step() { if xs.count < 3 { xs.append(3) } }
      /// @always
      func bounded() -> Bool { return xs.count <= 3 && table.count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "TrailingCommas")
    XCTAssertEqual(status, 0, transcript)
  }

  func testDiscardedResultStillMutatesState() throws {
    let source = """
      final class Counter {
        var n: Int = 0
        func bump() -> Bool {
          guard n < 2 else { return false }
          n += 1
          return true
        }
      }
      let counter = Counter()
      func step() { _ = counter.bump() }
      /// @always
      func bounded() -> Bool { return counter.n <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "DiscardResult")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
  }

  func testMutatingValueMethodCallPersistsState() throws {
    let source = """
      final class Account {
        var balance: Int = 2
        func withdraw(_ amount: Int) -> Bool {
          guard amount > 0 && amount <= balance else { return false }
          balance -= amount
          return true
        }
      }
      let account = Account()
      func withdrawOne() { guard account.withdraw(1) else { return } }
      /// @always
      func noOverdraft() -> Bool { return account.balance >= 0 }
      """
    let (_, status, transcript, _) = try check(source, module: "Withdraw")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
  }

  func testValueMethodWithLocalMutationAndImplicitSelfCall() throws {
    let source = """
      final class Clamp {
        var limit: Int = 2
        func bounded(_ value: Int) -> Int {
          var result = value
          if result > limit { result = limit }
          return result
        }
        func apply() {
          guard canApply() else { return }
          limit = bounded(5)
        }
        func canApply() -> Bool { return limit > 0 }
      }
      let clamp = Clamp()
      var seen: Int = 0
      func run() { clamp.apply(); seen = clamp.limit }
      /// @always
      func inRange() -> Bool { return seen <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "ValueMethod")
    XCTAssertEqual(status, 0, transcript)
  }

  func testClassFieldCollectionsMutate() throws {
    let source = """
      struct Seat { var occupied: Bool }
      final class Row {
        var seats: [Seat] = [Seat(occupied: false), Seat(occupied: false)]
        var stack: [Int] = []
        var reserved: Set<Int> = []
        var flags: [Int: Bool] = [1: false]
        func book(_ i: Int) {
          guard i >= 0 && i < 2 && !seats[i].occupied else { return }
          seats[i].occupied = true
          stack.append(i)
          reserved.insert(i)
          flags[i, default: false] = true
        }
        func pop() {
          guard let value = stack.popLast() else { return }
          seats[value].occupied = false
          reserved.remove(value)
        }
        func clear() {
          stack.removeAll()
          reserved.removeAll()
        }
      }
      let row = Row()
      func bookSeat(_ i: Int) { row.book(i) }
      func popSeat() { row.pop() }
      func clearRow() { row.clear() }
      /// @always
      func bounded() -> Bool { return row.stack.count <= 2 && row.reserved.count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "FieldCollections")
    XCTAssertEqual(status, 0, transcript)
  }

  func testInvariantLocalBindingsAndLoop() throws {
    let source = """
      struct Slice { var start: Int; var end: Int }
      final class Pager {
        var items: [Int] = [1, 2]
        var page: Int = 0
        func current() -> Slice {
          let start = page * 2
          return Slice(start: start, end: start)
        }
      }
      let pager = Pager()
      func resetPage() { pager.page = 0 }
      /// @always
      func valid() -> Bool {
        let slice = pager.current()
        return slice.start == 0
      }
      """
    let (_, status, transcript, _) = try check(source, module: "InvariantBindings")
    XCTAssertEqual(status, 0, transcript)

    let looped = """
      var xs: [Int] = [1, 1]
      func reset() { xs = [1, 1] }
      /// @always
      func unique() -> Bool {
        var seen: Set<Int> = []
        for x in xs { if seen.contains(x) { return false }; seen.insert(x) }
        return true
      }
      """
    let (_, loopStatus, loopTranscript, _) = try check(looped, module: "LoopedInvariant")
    XCTAssertEqual(loopStatus, 12, loopTranscript)
    XCTAssertTrue(loopTranscript.contains("Invariant unique is violated"), loopTranscript)
  }

  func testClassMethodLoopBoundsAndFieldsCompile() throws {
    let source = """
      final class Walker {
        var xs: [Int] = [1, 2]
        var total: Int = 0
        func step() {
          for i in 0..<xs.count {
            if total < 2 { total += 1 }
          }
        }
      }
      let walker = Walker()
      func run() { walker.step() }
      /// @always
      func bounded() -> Bool { return walker.total <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "ClassLoop")
    XCTAssertEqual(status, 0, transcript)
  }

  func testTaggedStateChangingBoolIsNeverAnAction() {
    let message =
      "function 'small' returns Bool and changes state; use a Void action or an invariant that changes no state"
    let tagged = [
      "/// @always", "/// @eventually", "/// @alwaysEventually", "/// @eventuallyAlways",
      "/// @constraint", "/// @actionConstraint", "/// @view", "/// @refines ./Abstract.tla",
    ]
    for tag in tagged {
      let source = "var count: Int = 0\n\(tag)\nfunc small() -> Bool { count = 0; return true }\n"
      assertError(source, line: 3, column: 6, message: message)
    }
    let leadsTo = """
      var count: Int = 0
      func isZero() -> Bool { return count == 0 }
      /// @leadsTo isZero
      func small() -> Bool { count = 0; return true }
      """
    assertError(leadsTo, line: 4, column: 6, message: message)
  }

  func testStateChangingBoolThroughHelperIsRejectedOnProperty() {
    let source = """
      var count: Int = 0
      private func change() { count = 0 }
      /// @always
      func small() -> Bool { change(); return true }
      """
    assertError(
      source, line: 4, column: 6,
      message:
        "function 'small' returns Bool and changes state; use a Void action or an invariant that changes no state"
    )
  }

  func testUntaggedStateChangingBoolRemainsAnAction() throws {
    let source = """
      var count: Int = 0
      func bump() -> Bool {
        count = 1
        return true
      }
      func bounded() -> Bool { return count <= 1 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "UntaggedBoolAction")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(moduleText.contains("bump == TRUE"), moduleText)
    XCTAssertTrue(moduleText.contains("bounded == (count <= 1)"), moduleText)
  }

  func testLateGuardKeepsEarlierStateChanges() throws {
    let source = """
      var x: Int = 0
      func step() {
        x = 1
        guard x == 2 else { return }
        x = 3
      }
      /// @always
      func bounded() -> Bool { return x <= 3 }
      """
    let (_, status, transcript, _) = try check(source, module: "LateGuard")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testReturnInsideLoopStopsIteration() throws {
    let action = """
      var total: Int = 0
      func step() {
        for i in 0..<3 {
          if total >= 2 { return }
          total += 1
        }
      }
      /// @always
      func bounded() -> Bool { return total <= 2 }
      """
    let (_, actionStatus, actionTranscript, _) = try check(action, module: "LoopReturn")
    XCTAssertEqual(actionStatus, 0, actionTranscript)
    XCTAssertTrue(actionTranscript.contains("2 distinct states found"), actionTranscript)

    let method = """
      final class Scanner {
        var xs: [Int] = [1, 2, 3]
        var found: Int = 0
        func find(_ target: Int) {
          for i in 0..<xs.count {
            if xs[i] == target { found = xs[i]; return }
          }
        }
      }
      let scanner = Scanner()
      func search(_ target: Int) { scanner.find(target) }
      /// @always
      func bounded() -> Bool { return scanner.found >= 0 && scanner.found <= 3 }
      """
    let (_, methodStatus, methodTranscript, _) = try check(method, module: "MethodLoopReturn")
    XCTAssertEqual(methodStatus, 0, methodTranscript)
  }

  func testBreakAndContinueInLoop() throws {
    let source = """
      var total: Int = 0
      func step() {
        if total >= 2 { return }
        for i in 0..<5 {
          if i == 3 { break }
          if i == 1 { continue }
          total += 1
        }
      }
      /// @always
      func bounded() -> Bool { return total <= 2 && (total == 0 || total == 2) }
      """
    let (_, status, transcript, _) = try check(source, module: "BreakContinue")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testLabeledLoopBreakAndContinue() throws {
    let source = """
      var total: Int = 0
      func step() {
        if total >= 2 { return }
        outer: for i in 0..<4 {
          for j in 0..<4 {
            if i == 1 && j == 1 { break outer }
            if i == 0 && j == 1 { continue outer }
            total += 1
          }
        }
      }
      /// @always
      func bounded() -> Bool { return total <= 2 && (total == 0 || total == 2) }
      """
    let (_, status, transcript, _) = try check(source, module: "LabeledLoops")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testWhileAndRepeatWhileActions() throws {
    let whileSource = """
      var count: Int = 0
      func step() {
        while count < 2 { count += 1 }
      }
      /// @always
      func bounded() -> Bool { return count <= 2 }
      """
    let (_, whileStatus, whileTranscript, _) = try check(whileSource, module: "WhileLoop")
    XCTAssertEqual(whileStatus, 0, whileTranscript)
    XCTAssertTrue(whileTranscript.contains("2 distinct states found"), whileTranscript)

    let repeatSource = """
      var total: Int = 0
      func step() {
        if total >= 2 { return }
        repeat { total += 1 } while total < 2
      }
      /// @always
      func bounded() -> Bool { return total <= 2 }
      """
    let (_, repeatStatus, repeatTranscript, _) = try check(repeatSource, module: "RepeatWhile")
    XCTAssertEqual(repeatStatus, 0, repeatTranscript)
    XCTAssertTrue(repeatTranscript.contains("2 distinct states found"), repeatTranscript)
  }

  func testEnumeratedZipAndDictionaryLoops() throws {
    let source = """
      var total: Int = 0
      func addAll() {
        if total != 0 { return }
        for (i, x) in [1, 1].enumerated() {
          total += i + x
        }
        for (a, b) in zip([1, 2], [1, 2]) {
          total += a + b
        }
        let table: [Int: Int] = [1: 1, 2: 1]
        var dictSum = 0
        for (k, v) in table {
          dictSum += k + v
        }
        total += dictSum
      }
      /// @always
      func bounded() -> Bool { return total <= 14 }
      """
    let (_, status, transcript, _) = try check(source, module: "TupleLoops")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testThrowingValueHelperInExpression() throws {
    let source = """
      enum Failure { case bad }
      var x: Int = 0
      private func parse(_ n: Int) throws -> Int {
        if n < 0 { throw Failure.bad }
        return n * 2
      }
      func step(_ n: Int) {
        do {
          let value = try parse(n)
          x = value
        } catch {
          x = 0
        }
      }
      /// @always
      func bounded() -> Bool { return x == 0 || x == 2 || x == 4 || x == 6 }
      """
    let (_, status, transcript, _) = try check(source, module: "ThrowingValueHelper")
    XCTAssertEqual(status, 0, transcript)
  }

  func testBitwiseOperators() throws {
    let source = """
      var flags: Int = 0
      func step() {
        if flags != 0 { return }
        flags = ((6 & 3) | (1 ^ 2)) + (~0 & -1) + (8 >> 1) + (1 << 3)
      }
      /// @always
      func bounded() -> Bool { return flags == 0 || flags == 14 }
      """
    let (_, status, transcript, _) = try check(source, module: "BitwiseOp")
    XCTAssertEqual(status, 0, transcript)
  }

  func testWhileLoopRunsPastOneHundredTurns() throws {
    let source = """
      var n: Int = 0
      func run() {
        var i = 0
        while i < 150 { i += 1 }
        n = i
      }
      /// @always
      func ok() -> Bool { return n != 150 }
      """
    let (_, status, transcript, _) = try check(source, module: "While150")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("n = 150"), transcript)
  }

  func testInfiniteWhileLoopFailsEvaluation() throws {
    let source = """
      var n: Int = 0
      func spin() { while n >= 0 { n = 0 } }
      /// @always
      func ok() -> Bool { return n == 0 }
      """
    let (_, status, transcript, _) = try check(source, module: "InfiniteWhile")
    XCTAssertNotEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("did not end after 10000 turns"), transcript)
  }

  func testSetFirstElementRefusalExplainsOrder() {
    let source = """
      var ids: Set<Int> = [1, 2]
      func find() -> Int {
        for i in ids { return i }
        return 0
      }
      """
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: source, moduleName: "SetOrder")
    ) { error in
      XCTAssertTrue(
        "\(error)".contains("the order of a Set is not defined"), "\(error)")
    }
  }

  func testHelperWithLocalLoopReturnsValue() throws {
    let source = """
      func countToThree(_ a: Int) -> Int {
        var i = a
        while i < 3 { i += 1 }
        return i
      }
      var x: Int = 0
      func step() {
        if x == 0 { x = countToThree(0) }
      }
      /// @always
      func ok() -> Bool { return x == 0 || x == 3 }
      """
    let (_, status, transcript, _) = try check(source, module: "HelperWhile")
    XCTAssertEqual(status, 0, transcript)
  }

  func testOptionalAssignmentInfersNilBranch() throws {
    let source = """
      var value: Int? = nil
      func step(_ n: Int) {
        if n <= 0 || value != nil { return }
        value = n > 0 ? n : nil
      }
      /// @always
      func ok() -> Bool { return value == nil || value! >= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "OptionalBranch")
    XCTAssertEqual(status, 0, transcript)
  }

  func testNestedLabelledLoopsWithEarlyReturn() throws {
    let source = """
      var hits: Int = 0
      func scan(_ x: Int) {
        hits = 0
        outer: for i in 0..<3 {
          for j in 0..<3 {
            if i * j == x { hits += 10; continue outer }
            if i + j > 3 { break outer }
            hits += 1
          }
        }
        if hits > 100 { return }
        hits += 1
      }
      /// @always
      func ok() -> Bool { return hits <= 100 && hits >= 0 && hits != 11 }
      """
    let (_, status, transcript, _) = try check(source, module: "NestedLabelledEarly")
    XCTAssertEqual(status, 0, transcript)
  }

  func testStructMethodsComputedPropertiesAndExtensions() throws {
    let source = """
      struct Meter {
        var value: Int
        var doubled: Int { return value * 2 }
        mutating func bump() { if value < 2 { value += 1 } }
        func score() -> Int { return value + 1 }
      }
      extension Meter {
        var tripled: Int { return value * 3 }
        mutating func lower() { if value > 0 { value -= 1 } }
      }
      var meter: Meter = Meter(value: 0)
      var total: Int = 0
      func step() {
        if total >= 10 { return }
        meter.bump()
        meter.lower()
        total = meter.score() + meter.doubled + meter.tripled
      }
      /// @always
      func ok() -> Bool { return meter.value >= 0 && meter.value <= 2 && total >= 0 && total <= 10 }
      """
    let (_, status, transcript, _) = try check(source, module: "ValueStructMethods")
    XCTAssertEqual(status, 0, transcript)
  }

  func testGenericConstructorsInferTypeArguments() throws {
    let source = """
      struct Box<T> { var value: T; var label: String }
      struct Pair<A, B> { var first: A; var second: B }
      var box: Box<Int> = Box(value: 0, label: "a")
      var pair: Pair<Int, Int> = Pair(first: 1, second: 2)
      var count: Int = 0
      func step() {
        if box.value < 3 { box.value += 1 }
        count = box.value + pair.first
      }
      /// @always
      func ok() -> Bool { return count >= 0 && count <= 5 && box.label == "a" && pair.second == 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "InferredGeneric")
    XCTAssertEqual(status, 0, transcript)
  }

  func testNestedOptionalChainsOutsideNilCoalescing() throws {
    let source = """
      struct City { var zip: Int? }
      struct Address { var city: City? }
      struct User { var address: Address? }
      var user: User = User(address: nil)
      var found: Int = 0
      func save(_ n: Int) {
        if n < 1 || n > 2 || found > 0 { return }
        user.address = Address(city: City(zip: n))
      }
      func read() {
        if let z = user.address?.city?.zip { found = z } else { found = 0 }
      }
      /// @always
      func ok() -> Bool { return found >= 0 && found <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "NestedOptionalChain")
    XCTAssertEqual(status, 0, transcript)
  }

  func testIfVarCopyMutatesLocalStruct() throws {
    let source = """
      struct Bucket { var values: [Int] }
      var buckets: [String: Bucket] = ["x": Bucket(values: [])]
      var top: Int = 0
      func push(_ n: Int) {
        if n < 1 || n > 2 { return }
        if var b = buckets["x"] {
          if b.values.count < 2 {
            b.values.append(n)
            buckets["x"] = b
            top = b.values.count
          }
        }
      }
      /// @always
      func ok() -> Bool { return top >= 0 && top <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "IfVarCopy")
    XCTAssertEqual(status, 0, transcript)
  }

  func testForceUnwrapFieldAssignmentAndNestedSubscript() throws {
    let source = """
      struct Item { var count: Int }
      struct Cart { var item: Item? }
      struct Record { var value: Int }
      struct Registry {
        struct Entry { var value: Int }
        var records: [String: Record]
      }
      var cart: Cart = Cart(item: Item(count: 0))
      var registry: Registry = Registry(records: ["a": Record(value: 0)])
      var total: Int = 0
      func step() {
        if total >= 4 { return }
        if cart.item!.count < 2 { cart.item!.count += 1 }
        if var r = registry.records["a"] {
          if r.value < 2 {
            r.value += 1
            registry.records["a"] = r
            total = r.value
          }
        }
      }
      /// @always
      func ok() -> Bool { return total >= 0 && total <= 2 && cart.item!.count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "FieldAssignments")
    XCTAssertEqual(status, 0, transcript)
  }

  func testLocalSlotShadowsStateVariable() throws {
    let source = """
      struct Basket { var items: [Int] }
      extension Basket {
        var total: Int {
          var sum = 0
          for x in items { sum += x }
          return sum
        }
      }
      var basket: Basket = Basket(items: [])
      var sum: Int = 0
      func add(_ n: Int) {
        if n < 1 || n > 1 || basket.items.count >= 2 { return }
        basket.items.append(n)
        sum = basket.total
      }
      /// @always
      func ok() -> Bool { return sum >= 0 && sum <= 2 && basket.items.count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "LocalShadowState")
    XCTAssertEqual(status, 0, transcript)
  }

  func testValueHelperWithLoopAndEarlyReturn() throws {
    let source = """
      final class Leaderboard {
        var scores: [Int] = []
        var top: Int = 0
        func record(_ score: Int) {
          guard score >= 1 && score <= 2 && scores.count < 3 else { return }
          scores.append(score)
          top = best()
        }
        func best() -> Int {
          var bestValue = 0
          for value in scores {
            if value > bestValue { bestValue = value }
          }
          return bestValue
        }
      }
      let board = Leaderboard()
      func addScore(_ score: Int) { board.record(score) }
      /// @always
      func bounded() -> Bool { return board.top <= 2 && board.scores.count <= 3 }
      """
    let (_, status, transcript, _) = try check(source, module: "HelperLoop")
    XCTAssertEqual(status, 0, transcript)
  }

  func testInvariantLoopAndLocalSet() throws {
    let passing = """
      var xs: [Int] = []
      func add(_ x: Int) {
        if x >= 1 && x <= 2 && !xs.contains(x) && xs.count < 3 { xs.append(x) }
      }
      /// @always
      func unique() -> Bool {
        var seen: Set<Int> = []
        for x in xs {
          if seen.contains(x) { return false }
          seen.insert(x)
        }
        return true
      }
      """
    let (_, status, transcript, _) = try check(passing, module: "InvariantLoop")
    XCTAssertEqual(status, 0, transcript)

    let failing = passing.replacingOccurrences(
      of: "!xs.contains(x) && ", with: "")
    let (_, failStatus, failTranscript, _) = try check(failing, module: "InvariantLoopFail")
    XCTAssertEqual(failStatus, 12, failTranscript)
    XCTAssertTrue(failTranscript.contains("Invariant unique is violated."), failTranscript)
  }

  func testStructDefaultMemberwiseAndOwnInitializers() throws {
    let source = """
      struct Counter {
        var value: Int = 0
        var step: Int = 1
        let label: String = "count"
      }
      struct Pair {
        var a: Int
        var b: Int
        init(start: Int) {
          self.a = start
          self.b = start + 1
        }
        mutating func advance() {
          self.a += 1
          self.b += 1
        }
      }
      var counter = Counter()
      var pair = Pair(start: 1)
      func tick() {
        if counter.value < 2 { counter.value += counter.step }
        if pair.b < 3 { pair.advance() }
      }
      /// @always
      func bounded() -> Bool {
        return counter.value <= 2 && counter.label == "count"
          && pair.b == pair.a + 1 && pair.a >= 1 && pair.a <= 2
      }
      """
    let (_, status, transcript, _) = try check(source, module: "StructInitializers")
    XCTAssertEqual(status, 0, transcript)
  }

  func testEnumMethodsAndRawValues() throws {
    let source = """
      enum Priority: Int {
        case low = 1
        case medium = 2
        case high = 3
        var next: Priority {
          switch self {
          case .low: return .medium
          case .medium: return .high
          case .high: return .high
          }
        }
        func label() -> String {
          switch self {
          case .low: return "low"
          case .medium: return "medium"
          case .high: return "high"
          }
        }
      }
      var level = Priority.low
      var points = 0
      func promote() {
        level = level.next
        points += level.rawValue
        if points > 6 {
          level = .low
          points = 0
        }
      }
      /// @always
      func bounded() -> Bool {
        return points <= 6 && level.label().count > 0
      }
      """
    let (_, status, transcript, _) = try check(source, module: "EnumMembers")
    XCTAssertEqual(status, 0, transcript)
  }

  func testAsyncRaceAcrossAwaitIsDetected() throws {
    let source = """
      var balance: Int = 1
      var paid: Int = 0
      private func charge() async {}
      func buy() async {
        if balance >= 1 {
          await charge()
          balance -= 1
          paid += 1
        }
      }
      /// @always
      func nonNegative() -> Bool { return balance >= 0 }
      """
    let (_, status, transcript, _) = try check(source, module: "AsyncRace")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant nonNegative is violated."), transcript)
  }

  func testActorMethodCanReenterAcrossAwait() throws {
    let source = """
      actor Bank {
        var balance: Int = 1
        private func audit() async {}
        func withdraw() async {
          guard balance >= 1 else { return }
          await audit()
          balance -= 1
        }
        func nonNegative() -> Bool { return balance >= 0 }
      }
      """
    let (_, status, transcript, _) = try check(source, module: "ActorReentry")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant Bank_nonNegative is violated."), transcript)
  }

  func testAsyncAwaitInLargerExpressionEvaluatesOperandsFirst() throws {
    let source = """
      var n: Int = 0
      func bump() async -> Int { n += 1; return 1 }
      func go() async { if n < 2 { n = n + (await bump()) } }
      /// @always
      func ok() -> Bool { return n != 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "AwaitOrder")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant ok is violated."), transcript)
  }

  func testAsyncAwaitCoversBothAsyncLetReads() throws {
    let source = """
      var n: Int = 0
      func one() async -> Int { return 1 }
      func go() async {
        async let a = one()
        async let b = one()
        n = await a + b
      }
      /// @always
      func ok() -> Bool { return n == 0 || n == 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "AwaitSum")
    XCTAssertEqual(status, 0, transcript)
  }

  func testAsyncLetStartsChildAndWaitsAtScopeEnd() throws {
    let source = """
      var x: Int = 0
      private func inc() async -> Int { x += 1; return x }
      func go() async {
        async let a = inc()
        x += 1
      }
      /// @always
      func ok() -> Bool { return x <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "AsyncLetRace")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant ok is violated."), transcript)
  }

  func testTaskClosureStartsDetachedCall() throws {
    let source = """
      var n: Int = 0
      private func f() async { n += 1 }
      func g() async {
        Task { await f() }
        n += 1
      }
      /// @always
      func ok() -> Bool { return n <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "TaskSpawn")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant ok is violated."), transcript)
  }

  func testAsyncMixedLoopRunsSyncTurnsWithoutInterleaving() throws {
    let source = """
      var n: Int = 0
      var started: Bool = false
      func go() async {
        if started { return }
        started = true
        var i: Int = 0
        while i < 3 {
          i += 1
          if i == 2 { continue }
          await Task.yield()
          n = n + 1
        }
      }
      /// @always
      func ok() -> Bool { return n <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "MixedLoop")
    XCTAssertEqual(status, 0, transcript)
    let failing = source.replacingOccurrences(of: "return n <= 2", with: "return n <= 1")
    let (_, badStatus, badTranscript, _) = try check(failing, module: "MixedLoopBad")
    XCTAssertEqual(badStatus, 12, badTranscript)
  }

  func testAsyncSyncActorSpanIsAtomic() throws {
    let source = """
      actor A {
        var x: Int = 0
        var done1: Bool = false
        var done2: Bool = false
        func one() async {
          if done1 { return }
          done1 = true
          let v = x
          x = v + 1
        }
        func two() async {
          if done2 { return }
          done2 = true
          let v = x
          x = v + 1
        }
      }
      let a = A()
      /// @always
      func ok() -> Bool { return a.x <= 2 && (a.x != 2 || (a.done1 && a.done2)) }
      """
    let (_, status, transcript, _) = try check(source, module: "AtomicSpan")
    XCTAssertEqual(status, 0, transcript)
    let racing = """
      actor A {
        var x: Int = 0
        var done1: Bool = false
        var done2: Bool = false
        private func pause() async {}
        func one() async {
          if done1 { return }
          done1 = true
          let v = x
          await pause()
          x = v + 1
        }
        func two() async {
          if done2 { return }
          done2 = true
          let v = x
          await pause()
          x = v + 1
        }
      }
      let a = A()
      /// @always
      func ok() -> Bool { return a.x != 1 }
      """
    let (_, raceStatus, raceTranscript, _) = try check(racing, module: "AtomicSpanRace")
    XCTAssertEqual(raceStatus, 12, raceTranscript)
    XCTAssertTrue(raceTranscript.contains("Invariant ok is violated."), raceTranscript)
  }

  func testAsyncCollectionLoopsCopyTheirInputAndIterate() throws {
    let source = """
      var total: Int = 0
      var done: Bool = false
      func go() async {
        if done { return }
        done = true
        let a: [Int] = [1, 2, 3]
        for x in a {
          total = total + x
          await Task.yield()
        }
        let d: [Int: Int] = [1: 10, 2: 20]
        for (k, v) in d {
          total = total + k + v
        }
        for (i, x) in a.enumerated() {
          total = total + i * x
        }
        for i in a.indices {
          total = total + i
        }
      }
      /// @always
      func ok() -> Bool { return total <= 50 }
      """
    let (_, status, transcript, _) = try check(source, module: "CollectionLoop")
    XCTAssertEqual(status, 0, transcript)
    let wrongBound = source.replacingOccurrences(
      of: "return total <= 50", with: "return total <= 49")
    let (_, wrongStatus, wrongTranscript, _) = try check(wrongBound, module: "CollectionLoopBad")
    XCTAssertEqual(wrongStatus, 12, wrongTranscript)
  }

  func testAsyncSetLoopExploresEveryOrder() throws {
    let source = """
      var out: Int = 0
      var done: Bool = false
      func go() async {
        if done { return }
        done = true
        let s: Set<Int> = [1, 2, 3]
        for x in s {
          out = out * 10 + x
          await Task.yield()
        }
      }
      /// @always
      func ok() -> Bool { return out != 123 }
      """
    let (_, status, transcript, _) = try check(source, module: "SetLoopOrder")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant ok is violated."), transcript)
  }

  func testAsyncUnsupportedConcurrencyFormsExplainRefusal() throws {
    let cases: [(String, String)] = [
      (
        "func go() async { await withTaskGroup(of: Void.self) { group in } }",
        "withTaskGroup is not supported"
      ),
      (
        "func one() async {}\nfunc go() async { for await x in one() {} }",
        "for await is not supported"
      ),
      ("func go() async { Task { } }", "Task closures support one awaited call"),
    ]
    for (source, expected) in cases {
      XCTAssertThrowsError(
        try SwiftSourceCompiler.compile(source: source, moduleName: "ConcurrencyRefusal")
      ) { error in
        XCTAssertTrue("\(error)".contains(expected), "\(error)")
      }
    }
  }

  func testAsyncActorMethodWithReturnValueIsExported() throws {
    let source = """
      actor Cache {
        var stored: Int = 0
        var fetches: Int = 0
        func load() async -> Int { return 2 }
        func get() async -> Int {
          if stored != 0 { return stored }
          fetches += 1
          let v = await load()
          stored = v
          return v
        }
      }
      let cache = Cache()
      /// @always
      func once() -> Bool { return cache.fetches <= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "ActorValueReturn")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant once is violated."), transcript)
  }

  func testAsyncCallLimitAndIsolationRefusal() throws {
    let source = """
      var inside: Int = 0
      func w() async {}
      func enter() async {
        inside += 1
        await w()
        inside -= 1
      }
      /// @always
      func ok() -> Bool { return inside < 3 }
      """
    let two = try SwiftSourceCompiler.compile(source: source, moduleName: "TwoCalls")
    XCTAssertTrue(
      two.notes.contains(
        "TLA-swift checked for at most 2 calls of each async function at the same time"))
    XCTAssertFalse(two.notes.contains { $0.contains("asyncFrame_") })
    let three = try SwiftSourceCompiler.compile(
      source: source, moduleName: "ThreeCalls", calls: 3)
    XCTAssertTrue(
      three.notes.contains(
        "TLA-swift checked for at most 3 calls of each async function at the same time"))

    let sharedClass = """
      final class Bank {
        var balance: Int = 1
        func take() async { balance -= 1 }
      }
      let bank = Bank()
      /// @always
      func ok() -> Bool { return bank.balance >= 0 }
      """
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: sharedClass, moduleName: "SharedClass")
    ) { error in
      XCTAssertTrue(
        (error as? SwiftSourceError)?.message.contains("non-isolated class 'Bank'") == true)
    }
    let isolated = sharedClass.replacingOccurrences(
      of: "final class Bank", with: "@MainActor final class Bank")
    XCTAssertNoThrow(
      try SwiftSourceCompiler.compile(source: isolated, moduleName: "IsolatedClass"))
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
