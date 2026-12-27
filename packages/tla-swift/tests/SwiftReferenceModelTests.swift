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
    XCTAssertTrue(transcript.contains("account = 1"), transcript)
    XCTAssertTrue(transcript.contains("alias = 1"), transcript)
    XCTAssertTrue(transcript.contains("[balance |-> 9]"), transcript)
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
    var transcript = ""
    let status = try contract.check(reporter: Reporter { transcript += $0 })
    XCTAssertEqual(status, 0, transcript)
    XCTAssertTrue(
      transcript.contains("7 states generated, 6 distinct states found"), transcript)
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

  func testDeinitInheritanceAndSelfCaptureAreRefused() throws {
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
          class Base { var x: Int = 0 }
          final class Child: Base { var y: Int = 0 }
          var child = Child()
          """, moduleName: "Inherit")
    ) { error in
      guard let error = error as? SwiftSourceError else { return XCTFail("\(error)") }
      XCTAssertTrue(error.message.contains("class inheritance"), error.message)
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

  private func check(_ source: String, module: String) throws -> (Contract, Int32, String, String) {
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: module)
    let moduleText = try contract.translate().module
    var transcript = ""
    let status = try contract.check(reporter: Reporter { transcript += $0 })
    return (contract, status, transcript, moduleText)
  }
}
