import XCTest

@testable import TLA

final class SilProofTests: XCTestCase {
  private let options = TLA.ProveOptions(workers: 1, isCacheDisabled: true)
  private let solvent = """

    /// @always
    func solvent() -> Bool { balance >= 0 }
    """
  private func makeProof(_ source: String) throws -> SilProof {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    try Data(source.utf8).write(to: file)
    return try makeSilProof([file.path], name: "Program")
  }

  private func isProved(_ source: String) async throws -> Bool {
    let spec = try TLA.compile(source: makeProof(source).source, fileName: "Program.tla")
    let result = try await TLA.prove(spec, options: options)
    XCTAssertFalse(result.obligations.isEmpty)
    return result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial }
  }

  private func assertProved(_ source: String, line: UInt = #line) async throws {
    let isProved = try await isProved(source)
    XCTAssertTrue(isProved, source, line: line)
  }

  private func assertNotProved(_ source: String, line: UInt = #line) async throws {
    let isProved = try await isProved(source)
    XCTAssertFalse(isProved, source, line: line)
  }

  private func assertRefused(_ source: String, _ reason: String, line: UInt = #line) {
    XCTAssertThrowsError(try makeProof(source), source, line: line) { error in
      XCTAssertTrue(String(describing: error).contains(reason), "\(error)", line: line)
    }
  }

  // MARK: Global state

  func testInduction() async throws {
    try requireSolver()
    let source = """
      var balance = 0
      func deposit(_ n: Int) { if n > 0 { balance += n } }
      """
    let spec = try TLA.compile(source: source + solvent, fileName: "Ledger.swift")
    let result = try await TLA.prove(spec, options: options)
    XCTAssertTrue(result.obligations.contains { $0.status == .proved })
    XCTAssertTrue(result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial })
    try await assertNotProved(source.replacingOccurrences(of: "+=", with: "-=") + solvent)
    try await assertNotProved(source.replacingOccurrences(of: "= 0", with: "= -1") + solvent)
  }

  func testThrowKeepsWhatWasWritten() async throws {
    try requireSolver()
    let head = """
      enum Refusal: Error { case funds }
      private(set) var balance = 0
      func deposit(_ n: Int) { if n > 0 { balance += n } }

      """
    try await assertProved(
      head
        + """
        func withdraw(_ n: Int) throws {
          if n < 0 || n > balance { throw Refusal.funds }
          balance -= n
        }
        """ + solvent)
    try await assertNotProved(
      head
        + """
        func withdraw(_ n: Int) throws {
          if n < 0 { return }
          balance -= n
          if balance < 0 { throw Refusal.funds }
        }
        """ + solvent)
    // The caller drops the error and keeps the change.
    try await assertNotProved(
      head
        + """
        private func take(_ n: Int) throws { balance -= n; if balance < 0 { throw Refusal.funds } }
        func quiet(_ n: Int) { if n > 0 { try? take(n) } }
        """ + solvent)
  }

  func testEveryWriterOfTheStateIsCovered() async throws {
    try requireSolver()
    for writer in [
      "struct Bank { static func wipe() { balance = -5 } }",
      "extension Int { func wipe() { balance = self } }",
      "func make() -> () -> Void { { balance = -5 } }",
      "private func wipe() { balance = -5 }\nfunc make() -> () -> Void { wipe }",
      "func wipe() { defer { balance = -1 }; balance = 7 }",
      """
      protocol Runner { func run() }
      private struct Wiper: Runner { func run() { balance = -5 } }
      func make() -> any Runner { Wiper() }
      """,
      "var lowered: Int { get { balance } set { balance = newValue - 1 } }",
    ] {
      try await assertNotProved("private(set) var balance = 0\n" + writer + solvent)
    }
  }

  func testWritersThatCanNotBeFollowedAreNamed() throws {
    for (writer, reason) in [
      ("final class Bank { func wipe() { balance = -5 } }", "Bank.wipe()"),
      ("func wipe<T>(_ value: T) { balance = -5 }", "wipe<A>(_:)"),
      ("func wipe() async { balance = -5 }", "wipe()"),
      ("func wipe(_ n: Int) { var i = 0; while i < n { balance -= 1; i += 1 } }", "loops in wipe"),
      ("func wipe(_ n: Int) { if n > 0 { balance -= 1; wipe(n - 1) } }", "recursive"),
      ("func wipe() { withUnsafeMutablePointer(to: &balance) { $0.pointee = -5 } }", "wipe"),
      ("final class Hold { deinit { balance = -5 } }\nfunc make() -> Hold { Hold() }", "deinit"),
      (
        """
        private struct Hold: ~Copyable { let x = 1; deinit { balance = -5 } }
        func run() { let one = Hold(); _ = one.x }
        """, "deinit"
      ),
      ("func add(_ n: Int) { if Double(n) < 0.5 { balance = -1 } }", "floating-point"),
      ("func add(_ n: Int) { assert(n > 0); balance += n }", "release build"),
      ("func add(_ n: Int) { if n < 0 { assertionFailure() }; balance += n }", "release build"),
      ("func add(_ n: Int) { if UInt(bitPattern: n) > 3 { balance = -1 } }", "SilUlt in add"),
    ] {
      assertRefused("private(set) var balance = 0\n" + writer + solvent, reason)
    }
  }

  func testInitialValueMayBeComputedAfterOtherCalls() throws {
    for source in [
      "private(set) var a = 5\nprivate(set) var balance = a\nfunc set(_ n: Int) { a = n }",
      """
      private(set) var balance = 5
      private(set) var other: Int = { balance = -5; return 1 }()
      func touch() -> Int { other }
      """,
    ] {
      assertRefused(source + solvent, "the initial value of")
    }
  }

  func testInoutHelpersAndAccessorsThatTouchOtherState() async throws {
    try requireSolver()
    for source in [
      "private func charge(_ b: inout Int) { b -= fee }\nfunc pay() { charge(&balance) }",
      "private func charge(_ b: inout Int) { b -= fee; fee = 2 }\nfunc pay() { charge(&balance) }",
      """
      private func one(_ b: inout Int) { b -= fee; fee += 1 }
      private func two(_ b: inout Int) { one(&b); fee += 1 }
      func pay() { two(&balance) }
      """,
      """
      private func one() { balance -= 1; fee += 1 }
      private func two() { fee += 1; one() }
      func pay() { two(); fee += 1 }
      """,
      """
      private var view: Int {
        get { fee += 1; return balance }
        set { fee += 1; balance = newValue - fee }
      }
      func pay() { view += 1 }
      """,
    ] {
      let state = "private(set) var balance = 0\nprivate var fee = 1\n"
      try await assertNotProved(state + source + solvent)
    }
  }

  func testArithmeticIsExact() async throws {
    try requireSolver()
    let state = "private(set) var balance = 0\n"
    for source in [
      "func bump() { balance &+= 1 }",
      "func half(_ n: Int) { balance = n / 2 }",
      "func rest(_ n: Int) { balance = n % 3 }",
      "func cut(_ n: Int) { if n >= 0 { balance = Int(Int32(truncatingIfNeeded: n)) } }",
    ] {
      try await assertNotProved(state + source + solvent)
    }
    for source in [
      "func bump() { if balance < 100 { balance &+= 1 } }",
      "func half(_ n: Int) { if n > 0 { balance = n / 2 } }",
      "func rest(_ n: Int) { balance = n % 3 + 2 }",
      "let top = 9\nfunc set(_ n: Int) { balance = abs(n); if balance > top { balance = top } }",
      "func add(_ n: Int) { precondition(n > 0, \"bad \\(n)\"); balance += n }",
    ] {
      try await assertProved(state + source + solvent)
    }
  }

  func testLongCallsStaySmall() async throws {
    try requireSolver()
    let steps = String(repeating: "count += 1; balance += count; ", count: 4)
    try await assertProved(
      """
      private(set) var balance = 0
      private(set) var count = 0
      func go(_ n: Int) { if n > 0 { balance += n }; \(steps) }
      /// @always
      func solvent() -> Bool { balance >= 0 && count >= 0 }
      """)
  }

  func testStateThatOtherCodeCanSetIsNamed() throws {
    let rule = "\nfunc add() { balance += 1 }" + solvent
    XCTAssertEqual(
      try makeProof("var balance = 0" + rule).notes,
      ["NOT COVERED by this result: code outside that sets balance directly"])
    XCTAssertEqual(try makeProof("private(set) var balance = 0" + rule).notes, [])
  }

  func testRefusesArrayState() throws {
    assertRefused("var items: [Int] = []\nfunc empty() -> Bool { items.isEmpty }", "arrays")
  }
}
