import Foundation
import XCTest

@testable import TLA

/// Programs that once passed although the compiled code breaks their rule, and the reverse.
final class SilSoundnessTests: XCTestCase {
  private func withFile<Result>(_ text: String, _ body: (String) throws -> Result) throws -> Result
  {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try body(file.path)
  }

  private func check(_ text: String) throws -> (result: CheckResult, notes: String) {
    let model = try withFile(text) { try compileSil([$0], calls: 6) }
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    let result = try checkSilSearch(options, model: model, check: parallelCheck, bounded: { _ in })
    return (result, model.notes.joined(separator: "\n"))
  }

  private let payment = """
    var balance = 0
    var fee = 1
    private func charge(_ b: inout Int) { b -= fee }
    func pay() { if balance > -3 { charge(&balance) } }
    /// @always
    func solvent() -> Bool { balance >= 0 }
    """

  func testInoutWriteSurvivesACallThatReadsAnotherGlobal() throws {
    XCTAssertEqual(try check(payment).result.violation?.name, "solvent")
    let fixed = payment.replacingOccurrences(of: "balance > -3", with: "balance >= fee")
    XCTAssertEqual(try check(fixed).result.status, .success)
  }

  func testProofSeesAnInoutWriteOfAPrivateFunction() throws {
    let proof = try withFile(payment) { try makeSilProof([$0], name: "Payment").source }
    // Older compilers write >= as the negation of <.
    XCTAssertTrue(
      proof.contains("(state_balance - state_fee) >= 0")
        || proof.contains("~((state_balance - state_fee) < 0)"), proof)
  }

  func testInoutWriteSurvivesACallThatUsesTheObject() throws {
    let result = try check(
      """
      final class Box {
        private(set) var total = 1
        private(set) var step = 1
        private func addInto(_ x: inout Int) { x += step }
        func grow() { addInto(&total) }
      }
      /// @always
      func small(_ b: Box) -> Bool { b.total < 3 }
      """
    ).result
    XCTAssertEqual(result.violation?.name, "small")
  }

  func testInoutWriteAndObjectWriteBothHappen() throws {
    let result = try check(
      """
      struct Wallet { var coins = 0 }
      final class Bank {
        private(set) var vault = Wallet()
        private(set) var moved = 0
        private func take(_ w: inout Wallet) { w.coins += 1; moved += 1 }
        func deposit() { if moved < 3 { take(&vault) } }
      }
      /// @always
      func sums(_ b: Bank) -> Bool { b.vault.coins == b.moved }
      """
    ).result
    XCTAssertEqual(result.status, .success)
  }

  func testOverlappingAccessToAPropertyIsRefused() throws {
    let source = """
      final class Box {
        private(set) var total = 1
        private func addInto(_ x: inout Int) { x += total }
        func double() { addInto(&total) }
      }
      /// @always
      func positive(_ b: Box) -> Bool { b.total > 0 }
      """
    XCTAssertThrowsError(try check(source)) {
      XCTAssertTrue("\($0)".contains("is given total by address"), "\($0)")
    }
  }

  func testPreconditionAfterACalleeChangedStateIsACrash() throws {
    let source = """
      var n = 0
      private func bump() { n += 1 }
      private func isOpen() -> Bool { n < 3 }
      func step() {
        bump()
        precondition(n < 3, "too many")
      }
      /// @always
      func small() -> Bool { n <= 5 }
      """
    XCTAssertTrue(
      try XCTUnwrap(check(source).result.failure).message.contains("Swift traps"))
    let guarded = source.replacingOccurrences(
      of: "  bump()\n  precondition(n < 3, \"too many\")",
      with: "  precondition(isOpen(), \"too many\")\n  bump()")
    XCTAssertEqual(try check(guarded).result.status, .success)
  }

  func testObserversAreSkippedWhenABorrowerThrows() throws {
    let push = """
      struct Bad: Error {}
      private func push(_ x: inout Int, _ fail: Bool) throws { x = 9; if fail { throw Bad() } }

      """
    for source in [
      """
      final class Tank {
        private(set) var level = 0 { didSet { if level > 5 { level = 5 } } }
        init() {}
        func go(_ fail: Bool) { try? push(&level, fail) }
      }
      /// @always
      func capped(_ t: Tank) -> Bool { t.level <= 5 }
      """,
      """
      struct Cup { var level = 0 { didSet { if level > 5 { level = 5 } } }; init() {} }
      struct Tank {
        private(set) var cup = Cup()
        init() {}
        mutating func go(_ fail: Bool) { try? push(&cup.level, fail) }
      }
      /// @always
      func capped(_ t: Tank) -> Bool { t.cup.level <= 5 }
      """,
      """
      struct Box {
        private var raw = 0
        init() {}
        var level: Int { get { raw } _modify { yield &raw; if raw > 5 { raw = 5 } } }
      }
      struct Tank {
        private(set) var box = Box()
        init() {}
        mutating func go(_ fail: Bool) { try? push(&box.level, fail) }
      }
      /// @always
      func capped(_ t: Tank) -> Bool { t.box.level <= 5 }
      """,
    ] {
      XCTAssertEqual(try check(push + source).result.violation?.name, "capped")
      let safe = push.replacingOccurrences(
        of: "x = 9; if fail { throw Bad() }", with: "if fail { throw Bad() }; x = 9")
      XCTAssertEqual(try check(safe + source).result.status, .success)
    }
  }

  func testAbsoluteValueOfTheSmallestIntegerTraps() throws {
    let source = """
      var level: Int8 = -128
      var magnitude: Int8 = 0
      func measure() { magnitude = abs(level) }
      /// @always
      func nonNegative() -> Bool { magnitude >= 0 }
      """
    XCTAssertTrue(
      try XCTUnwrap(check(source).result.failure).message.contains("Swift traps"))
    let near = source.replacingOccurrences(of: "-128", with: "-127")
    XCTAssertEqual(try check(near).result.status, .success)
    let wide = source.replacingOccurrences(of: "Int8", with: "Int")
    XCTAssertEqual(try check(wide).result.status, .success)
    let smallest = wide.replacingOccurrences(of: "-128", with: "Int.min")
    XCTAssertTrue(
      try XCTUnwrap(check(smallest).result.failure).message.contains("Swift traps"))
  }

  func testDeinitThatIsNotRunIsDisclosed() throws {
    let source = """
      var open = 0
      final class Handle { deinit { open -= 1 } }
      final class Plain { var items = [1] }
      func use() { if open > -3 { _ = Handle(); _ = Plain() } }
      /// @always
      func neverNegative() -> Bool { open >= 0 }
      """
    let notes = try check(source).notes
    XCTAssertTrue(notes.contains("NOT COVERED by this result: what Handle.deinit does"), notes)
    XCTAssertFalse(notes.contains("Plain"), notes)
  }

  func testStoredClosuresInAnArrayAreRefusedByName() throws {
    let source = """
      var counter = 0
      var handlers: [() -> Void] = []
      func register() { if handlers.count < 2 { handlers.append { counter += 1 } } }
      func fire() { if counter < 4 { for h in handlers { h() } } }
      /// @always
      func small() -> Bool { counter < 3 }
      """
    let failure = try XCTUnwrap(check(source).result.failure)
    XCTAssertTrue(failure.message.contains(silReachedMessage), failure.message)
    XCTAssertTrue(failure.message.contains("register()"), failure.message)
  }
}
