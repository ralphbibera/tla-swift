import XCTest

@testable import TLA

final class SwiftReferenceModelTests: XCTestCase {
  func testSelfTransferThroughTwoNamesLosesMoneyAndFails() throws {
    let source = """
      final class Account { var balance: Int = 10 }
      var account = Account()
      var alias = account
      func transfer() {
        if account === alias && alias.balance > 0 { alias.balance -= 1 }
      }
      func conserved() -> Bool { return account.balance == 10 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "SelfTransfer")
    XCTAssertEqual(status, 12, transcript)
    XCTAssertTrue(transcript.contains("Invariant conserved is violated."), transcript)
    XCTAssertTrue(transcript.contains("account.balance = 9"), transcript)
    XCTAssertTrue(transcript.contains("alias === account"), transcript)
    XCTAssertFalse(transcript.contains("TlaSwiftHeap"), transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftHeap_Account"), moduleText)
  }

  func testSelfTransferUsingBothNamesKeepsTheBalance() throws {
    let source = """
      final class Account { var balance: Int = 10 }
      var account = Account()
      var alias = account
      func transfer() {
        if account === alias {
          account.balance -= 1
          alias.balance += 1
        }
      }
      func conserved() -> Bool { return account.balance == 10 }
      """
    let (_, status, transcript, _) = try check(source, module: "SelfTransferGood")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("2 states generated, 1 distinct states found"), transcript)
  }

  func testLinkedNodesKeepReferences() throws {
    let source = """
      final class Node { var value: Int = 0; var next: Node? = nil }
      var first = Node()
      var second = Node()
      func link() {
        if first.value == 0 {
          first.value = 1
          second.value = 2
          first.next = second
        }
      }
      func linked() -> Bool { return first.value <= 1 && second.value <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "Linked")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("3 states generated, 2 distinct states found"), transcript)
  }

  func testArrayCanHoldTheSameInstanceTwice() throws {
    let source = """
      final class Account { var balance: Int = 0 }
      var account = Account()
      var list = [account, account]
      func bump() { if account.balance < 2 { account.balance += 1 } }
      func listAgrees() -> Bool {
        return list[0].balance == account.balance && list[1].balance == account.balance
      }
      """
    let (_, status, transcript, _) = try check(source, module: "ArrayAlias")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("4 states generated, 3 distinct states found"), transcript)
  }

  func testChangingThroughEitherAliasNameChangesTheInstance() throws {
    let source = """
      final class Account { var balance: Int = 0 }
      var account = Account()
      let account2 = account
      func first() { if account.balance < 1 { account.balance += 1 } }
      func second() { if account2.balance < 2 { account2.balance += 1 } }
      func within() -> Bool { return account.balance <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "AliasNames")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("7 states generated, 3 distinct states found"), transcript)
  }

  func testCopiedStructSharesTheClassInstance() throws {
    let source = """
      final class Account { var balance: Int = 0 }
      struct Box { var account: Account }
      var account = Account()
      var first = Box(account: account)
      var second = first
      func bump() { if account.balance < 1 { account.balance += 1 } }
      func shared() -> Bool {
        return first.account.balance == second.account.balance
          && first.account.balance == account.balance
      }
      """
    let (_, status, transcript, _) = try check(source, module: "StructShare")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("3 states generated, 2 distinct states found"), transcript)
  }

  func testActionCreatesInstancesAndRenumbersReachableOnes() throws {
    let source = """
      final class Account { var balance: Int = 0 }
      var account = Account()
      func replace() {
        if account.balance == 0 {
          let next = Account()
          next.balance = 1
          account = next
        }
      }
      func within() -> Bool { return account.balance <= 1 }
      """
    let (_, status, transcript, moduleText) = try check(source, module: "CreateInstance")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("3 states generated, 2 distinct states found"), transcript)
    XCTAssertTrue(moduleText.contains("TlaSwiftCanonical"), moduleText)
  }

  func testInstanceBoundStopsCreation() throws {
    let source = """
      final class Node { var value: Int = 0; var next: Node? = nil }
      var head = Node()
      var count: Int = 0
      func add() {
        if count < 5 {
          let node = Node()
          node.next = head
          head = node
          count += 1
        }
      }
      func small() -> Bool { return count <= 5 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Bound")
    XCTAssertTrue(
      contract.notes.contains { $0.contains("at most 3 instances") },
      contract.notes.joined(separator: "\n"))
    let (status, transcript) = try runContractCheck(contract)
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("3 states generated, 3 distinct states found"), transcript)
  }

  func testWeakReferenceBecomesNilWhenTargetIsGone() throws {
    let source = """
      final class Node {
        var value: Int = 0
        weak var buddy: Node? = nil
      }
      var first = Node()
      var second = Node()
      var spare = Node()
      func swap() {
        if first.value == 0 {
          first.value = 1
          second.value = 1
          first.buddy = second
          second = spare
        }
      }
      func cleared() -> Bool { return first.value == 0 || first.buddy == nil }
      """
    let (_, status, transcript, _) = try check(source, module: "WeakRef")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("3 states generated, 2 distinct states found"), transcript)
  }

  func testDeinitAndSelfCaptureAreRefused() throws {
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(
        source: """
          final class Box {
            var value: Int = 0
            deinit { }
          }
          var box = Box()
          """, moduleName: "Deinit")
    ) { error in
      guard let error = error as? SwiftSourceError else { return XCTFail("\(error)") }
      XCTAssertEqual(error.line, 3)
      XCTAssertTrue(error.message.contains("deinit is not supported"), error.message)
    }

    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(
        source: """
          final class Box {
            var value: Int = 0
            func keep() {
              let capture = { self.value }
              value = 1
            }
          }
          var box = Box()
          func step() { box.keep() }
          """, moduleName: "Capture")
    ) { error in
      guard let error = error as? SwiftSourceError else { return XCTFail("\(error)") }
      XCTAssertTrue(error.message.contains("closures"), error.message)
    }
  }

  func testStructMemberUpdatesThroughSharedClassReference() throws {
    let source = """
      final class Cell { var value: Int = 0 }
      struct Box { var cell: Cell; var tag: Int }
      var cell = Cell()
      var box = Box(cell: cell, tag: 0)
      func decrement() { if box.cell.value < 2 { box.cell.value += 1 } }
      func small() -> Bool { return cell.value <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "StructPath")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("3 distinct states found"), transcript)
  }

  func testOptionalClassVariableSupportsBindingAndNil() throws {
    let source = """
      final class Node { var value: Int = 0; var next: Node? = nil }
      var first = Node()
      var maybe: Node? = first
      func walk() {
        if let node = maybe { if let next = node.next { maybe = next } else { maybe = nil } } else { maybe = first }
      }
      func within() -> Bool { return first.value <= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "OptionalClass")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testCanonicalRootsKeepArrayReferencesWhenOptionalIsNil() throws {
    let source = """
      final class Item { var value: Int = 0 }
      var current = Item()
      var latest: Item? = nil
      var items = [current]
      func add() {
        if items.count < 2 {
          let next = Item()
          next.value = 1
          latest = next
          items.append(next)
        }
      }
      func clear() { if let next = latest { if next.value < 2 { next.value += 1 } else { latest = nil } } }
      func small() -> Bool { return items.count <= 2 }
      """
    let (_, status, transcript, _) = try check(source, module: "CanonicalArray")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("4 distinct states found"), transcript)
  }

  func testSelfReferentialClassStateDomainDoesNotRecurse() throws {
    let source = """
      final class Node { var value: Int = 0; var next: Node? = nil }
      var first = Node()
      var second = Node()
      func link() { if first.next == nil { first.next = second; second.next = first } }
      func linked() -> Bool { return first.value <= 1 }
      """
    let (_, status, transcript, _) = try check(source, module: "Cycle")
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(transcript.contains("2 distinct states found"), transcript)
  }

  func testWeakReferencePassesAndFails() throws {
    let passing = """
      final class Node { var value: Int = 0; weak var buddy: Node? = nil }
      var first = Node()
      var second = Node()
      var spare = Node()
      func swap() {
        if first.value == 0 {
          first.value = 1
          second.value = 1
          first.buddy = second
          second = spare
        }
      }
      func valid() -> Bool { return first.value == 0 || first.buddy == nil }
      """
    XCTAssertEqual(try check(passing, module: "WeakPass").1, 0)
    let failing = passing.replacingOccurrences(
      of: "first.value == 0 || first.buddy == nil", with: "first.value == 0 || first.buddy != nil")
    XCTAssertEqual(try check(failing, module: "WeakFail").1, 12)
  }

  func testInheritanceOverrideAndSuperPassAndFail() throws {
    let passing = """
      class Base { var x: Int = 0; func bump() { self.x += 1 } }
      final class Child: Base { override func bump() { super.bump(); self.x += 1 } }
      var child = Child()
      func step() { if child.x < 3 { child.bump() } }
      func bounded() -> Bool { return child.x <= 4 }
      """
    XCTAssertEqual(try check(passing, module: "InheritPass").1, 0)
    let failing = passing.replacingOccurrences(of: "child.x <= 4", with: "child.x <= 3")
    XCTAssertEqual(try check(failing, module: "InheritFail").1, 12)
  }

  func testProtocolTypedClassPassesAndFails() throws {
    let passing = """
      protocol Store { func put(_ n: Int) }
      final class Memory: Store {
        var count: Int = 0
        func put(_ n: Int) { if n > 0 && self.count < 2 { self.count += 1 } }
      }
      var store: any Store = Memory()
      var saved: Int = 0
      func save() { if saved < 2 { store.put(1); saved += 1 } }
      func bounded() -> Bool { return saved <= 2 }
      """
    XCTAssertEqual(try check(passing, module: "ProtocolPass").1, 0)
    let failing = passing.replacingOccurrences(of: "saved <= 2", with: "saved <= 1")
    XCTAssertEqual(try check(failing, module: "ProtocolFail").1, 12)
  }

  func testStaticSharedInstancePassesAndFails() throws {
    let passing = """
      final class Store {
        static let shared = Store()
        var count: Int = 0
      }
      var store = Store.shared
      func step() { if store.count < 2 { store.count += 1 } }
      func bounded() -> Bool { return store.count <= 2 }
      """
    XCTAssertEqual(try check(passing, module: "StaticPass").1, 0)
    let failing = passing.replacingOccurrences(of: "store.count <= 2", with: "store.count <= 1")
    XCTAssertEqual(try check(failing, module: "StaticFail").1, 12)
  }

  func testLazyPropertyPassesAndFails() throws {
    let passing = """
      final class Store { lazy var cached: Int = 1; var count: Int = 0 }
      var store = Store()
      func step() { if store.cached < 2 && store.count < 2 { store.count += 1; store.cached = 2 } }
      func bounded() -> Bool { return store.cached <= 2 }
      """
    XCTAssertEqual(try check(passing, module: "LazyPass").1, 0)
    let failing = passing.replacingOccurrences(of: "store.cached <= 2", with: "store.cached <= 1")
    XCTAssertEqual(try check(failing, module: "LazyFail").1, 12)
  }

  func testDidSetPassesAndFails() throws {
    let passing = """
      final class Store {
        var count: Int = 0
        var changes: Int = 0
        var observed: Int = 0 { willSet { self.changes += 1 } didSet { self.changes += 1 } }
      }
      var store = Store()
      func step() {
        if store.count < 2 { store.count += 1; store.observed = store.count }
      }
      func bounded() -> Bool { return store.changes <= 4 }
      """
    XCTAssertEqual(try check(passing, module: "DidSetPass").1, 0)
    let failing = passing.replacingOccurrences(of: "store.changes <= 4", with: "store.changes <= 3")
    XCTAssertEqual(try check(failing, module: "DidSetFail").1, 12)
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
}
