import XCTest

@testable import TLA

final class SequencesExtTests: XCTestCase {
  private lazy var operators: [String: Builtin] = {
    let list = createSequencesOperators { _, _, _ in
      throw TlaEvaluationError("unexpected replacement fallback")
    }
    var table: [String: Builtin] = [:]
    for builtin in list { table[builtin.name] = builtin }
    return table
  }()

  private func callBuiltin(_ name: String, _ arguments: [Value]) throws -> Value {
    guard let builtin = operators[name] else {
      throw TlaEvaluationError("Missing builtin \(name)")
    }
    return try builtin.evaluate(ValueArray(arguments), nil)
  }

  private func runAssumption(_ body: String) -> (status: CheckStatus, message: String) {
    let source = """
      ---- MODULE SequencesExtProbe ----
      EXTENDS Naturals, Sequences, SequencesExt, FiniteSets
      \(body)
      ====
      """
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules")
    var options = CheckOptions(source: .text(source), config: .text(""))
    options.settings.overriddenModules = OrderedSet(["SequencesExt"])
    options.loadModule = { name in
      let path = modulesDir.appendingPathComponent("\(name).tla").path
      return FileManager.default.fileExists(atPath: path)
        ? try? String(contentsOfFile: path, encoding: .utf8) : nil
    }
    var printed = ""
    options.onPrint = { printed += $0 }
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      let message = result.failure?.message ?? result.violation?.message ?? printed
      return (result.status, message)
    } catch let error as TlaError {
      return (.error, (try? error.message) ?? "\(error)")
    } catch {
      return (.error, "\(error)")
    }
  }

  private func assertAssume(
    _ expression: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let outcome = runAssumption("ASSUME \(expression)")
    XCTAssertEqual(outcome.status, .success, outcome.message, file: file, line: line)
  }

  private func assertAssumeError(
    _ expression: String, contains expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let outcome = runAssumption("ASSUME \(expression)")
    XCTAssertNotEqual(outcome.status, .success, outcome.message, file: file, line: line)
    XCTAssertTrue(outcome.message.contains(expected), outcome.message, file: file, line: line)
  }

  // MARK: - Subsequences

  func testSubSeqsEnumeratesContiguousSubsequencesWithoutDuplicates() throws {
    assertAssume("SubSeqs(<<>>) = {<<>>}")
    assertAssume("SubSeqs(<<1, 1, 1>>) = {<<>>, <<1>>, <<1, 1>>, <<1, 1, 1>>}")
    assertAssume(
      "SubSeqs(<<1, 2, 3, 2>>) = {<<>>, <<1>>, <<2>>, <<3>>, <<1, 2>>, <<2, 3>>, <<3, 2>>, <<1, 2, 3>>, <<2, 3, 2>>, <<1, 2, 3, 2>>}"
    )
    assertAssumeError(
      "SubSeqs(1) = {}", contains: "The argument of Len should be a sequence")
  }

  func testAllSubSeqsEnumeratesEverySubsetInOriginalOrder() throws {
    assertValue(
      try callBuiltin("AllSubSeqs", [seq()]),
      try set([seq()]))
    assertValue(
      try callBuiltin("AllSubSeqs", [seq(int(1), int(2))]),
      try set([seq(), seq(int(1)), seq(int(2)), seq(int(1), int(2))]))
    assertValue(
      try callBuiltin("AllSubSeqs", [seq(int(1), int(1))]),
      try set([seq(), seq(int(1)), seq(int(1), int(1))]))
    let four = try callBuiltin("AllSubSeqs", [seq(int(1), int(2), int(3), int(4))])
    XCTAssertEqual(try getSortedFiniteElements(four).length, 16)
    assertError(
      try self.callBuiltin("AllSubSeqs", [str("abc")]),
      contains: "The argument of AllSubSeqs should be a sequence")
  }

  func testSuffixesIncludesEmptyAndAllTrailingSubsequences() throws {
    assertValue(
      try callBuiltin("Suffixes", [seq()]),
      try set([seq()]))
    assertValue(
      try callBuiltin("Suffixes", [seq(int(1), int(2), int(3))]),
      try set([seq(), seq(int(3)), seq(int(2), int(3)), seq(int(1), int(2), int(3))]))
    assertValue(
      try callBuiltin("Suffixes", [seq(int(1), int(1))]),
      try set([seq(), seq(int(1)), seq(int(1), int(1))]))
    assertError(
      try self.callBuiltin("Suffixes", [int(2)]),
      contains: "The argument of Suffixes should be a sequence")
  }

  // MARK: - Index Selection

  func testSelectInSeqReturnsTheFirstMatchingIndex() throws {
    assertValue(
      try callBuiltin("SelectInSeq", [seq(), predicate { _ in false }]), int(0))
    assertValue(
      try callBuiltin("SelectInSeq", [seq(int(1), int(1), int(2)), equalsPredicate(int(1))]),
      int(1))
    assertValue(
      try callBuiltin(
        "SelectInSeq", [seq(int(1), int(1), int(2), int(2)), equalsPredicate(int(2))]), int(3))
    assertValue(
      try callBuiltin("SelectInSeq", [seq(int(1), int(2)), equalsPredicate(int(3))]), int(0))
  }

  func testSelectInSeqStopsTestingAtTheFirstMatch() throws {
    var visited: [Int] = []
    let test = predicate { value in
      if case .number(let number) = value { visited.append(number) }
      return true
    }
    assertValue(try callBuiltin("SelectInSeq", [seq(int(1), int(2), int(3)), test]), int(1))
    XCTAssertEqual(visited, [1])
  }

  func testSelectInSeqRejectsNonSequencesAndNonBooleanPredicates() {
    assertError(
      try self.callBuiltin("SelectInSeq", [int(1), predicate { _ in true }]),
      contains: "The first argument of SelectInSeq should be a sequence")
    assertError(
      try self.callBuiltin("SelectInSeq", [seq(int(1)), nonBooleanOperator()]),
      contains: "The third argument of SelectInSeq should be a boolean-valued operator")
  }

  func testSelectLastInSeqReturnsTheHighestMatchingIndex() throws {
    assertValue(
      try callBuiltin("SelectLastInSeq", [seq(), predicate { _ in false }]), int(0))
    assertValue(
      try callBuiltin("SelectLastInSeq", [seq(int(1), int(1), int(2)), equalsPredicate(int(1))]),
      int(2))
    assertValue(
      try callBuiltin(
        "SelectLastInSeq", [seq(int(1), int(1), int(2), int(2)), equalsPredicate(int(2))]), int(4))
    assertError(
      try self.callBuiltin("SelectLastInSeq", [int(1), predicate { _ in true }]),
      contains: "The first argument of SelectLastInSeq should be a sequence")
    assertError(
      try self.callBuiltin("SelectLastInSeq", [seq(int(1)), nonBooleanOperator()]),
      contains: "The third argument of SelectLastInSeq should be a boolean-valued function")
  }

  func testSelectInSubSeqHonorsBoundsAndStopsAtFirstMatch() throws {
    assertValue(
      try callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2), int(3)), int(3), int(2), predicate { _ in true }]),
      int(0))
    assertValue(
      try callBuiltin(
        "SelectInSubSeq",
        [seq(int(1), int(2), int(3), int(2)), int(2), int(3), equalsPredicate(int(2))]),
      int(2))
    assertValue(
      try callBuiltin(
        "SelectInSubSeq",
        [seq(int(1), int(2), int(3), int(2)), int(3), int(3), equalsPredicate(int(2))]),
      int(0))
    assertValue(
      try callBuiltin("SelectInSubSeq", [seq(), int(1), int(0), predicate { _ in true }]),
      int(0))

    var visited: [Int] = []
    let test = predicate { value in
      if case .number(let number) = value { visited.append(number) }
      return false
    }
    _ = try callBuiltin(
      "SelectInSubSeq", [seq(int(1), int(2), int(3), int(4)), int(2), int(3), test])
    XCTAssertEqual(visited, [2, 3])
  }

  func testSelectInSubSeqRejectsOutOfDomainBoundsAndWrongArgumentKinds() {
    assertError(
      try self.callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2)), int(0), int(1), predicate { _ in true }]),
      contains: "must be in the domain")
    assertError(
      try self.callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2)), int(1), int(3), predicate { _ in true }]),
      contains: "must be in the domain")
    assertError(
      try self.callBuiltin("SelectInSubSeq", [int(2), int(1), int(1), predicate { _ in true }]),
      contains: "The first argument of SelectInSubSeq should be a sequence")
    assertError(
      try self.callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2)), str("a"), int(1), predicate { _ in true }]),
      contains: "The second argument of SelectInSubSeq should be a natural")
    assertError(
      try self.callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2)), int(1), str("b"), predicate { _ in true }]),
      contains: "The third argument of SelectInSubSeq should be a natural")
    assertError(
      try self.callBuiltin(
        "SelectInSubSeq", [seq(int(1), int(2)), int(1), int(2), nonBooleanOperator()]),
      contains: "The fourth argument of SelectInSubSeq should be a boolean-valued operator")
  }

  func testSelectLastInSubSeqHonorsBoundsAndScansBackward() throws {
    assertValue(
      try callBuiltin(
        "SelectLastInSubSeq",
        [seq(int(1), int(2), int(3), int(2)), int(2), int(3), equalsPredicate(int(2))]),
      int(2))
    assertValue(
      try callBuiltin(
        "SelectLastInSubSeq",
        [seq(int(1), int(1), int(2)), int(1), int(3), equalsPredicate(int(1))]),
      int(2))
    assertValue(
      try callBuiltin(
        "SelectLastInSubSeq", [seq(int(1)), int(5), int(3), predicate { _ in true }]),
      int(0))
    assertValue(
      try callBuiltin("SelectLastInSubSeq", [seq(), int(1), int(0), predicate { _ in true }]),
      int(0))

    var visited: [Int] = []
    let test = predicate { value in
      if case .number(let number) = value { visited.append(number) }
      return false
    }
    _ = try callBuiltin(
      "SelectLastInSubSeq", [seq(int(1), int(2), int(3), int(4)), int(2), int(3), test])
    XCTAssertEqual(visited, [3, 2])

    assertError(
      try self.callBuiltin(
        "SelectLastInSubSeq", [seq(int(1), int(2)), int(0), int(1), predicate { _ in true }]),
      contains: "must be in the domain")
    assertError(
      try self.callBuiltin(
        "SelectLastInSubSeq", [seq(int(1), int(2)), int(1), int(3), predicate { _ in true }]),
      contains: "must be in the domain")
    assertError(
      try self.callBuiltin(
        "SelectLastInSubSeq", [seq(int(1), int(2)), int(1), int(2), nonBooleanOperator()]),
      contains: "The fourth argument of SelectLastInSubSeq should be a boolean-valued function")
  }

  func testIndexFirstSubSeqFindsTheLeftmostContiguousOccurrence() {
    assertAssume("IndexFirstSubSeq(<<1>>, <<1, 1, 1>>) = 1")
    assertAssume("IndexFirstSubSeq(<<2, 3>>, <<0, 2, 3, 4>>) = 2")
    assertAssume("IndexFirstSubSeq(<<>>, <<1, 2>>) = 1")
    assertAssumeError(
      "IndexFirstSubSeq(<<1, 3>>, <<1, 2, 3>>) = 0", contains: "no element of S satisfied P.")
    assertAssumeError(
      "IndexFirstSubSeq(<<1, 2, 3>>, <<1, 2>>) = 0", contains: "no element of S satisfied P.")
  }

  // MARK: - Subsequence Replacement

  func testReplaceSubSeqAtReplacesTheRequestedSlice() {
    assertAssume("ReplaceSubSeqAt(2, <<9>>, <<2, 3>>, <<1, 2, 3, 4>>) = <<1, 9, 4>>")
    assertAssume("ReplaceSubSeqAt(3, <<9>>, <<>>, <<1, 2>>) = <<1, 2, 9>>")
    assertAssumeError(
      "ReplaceSubSeqAt(5, <<9>>, <<1>>, <<1, 2>>) = <<>>", contains: "must be in the domain")
    assertAssumeError(
      "ReplaceSubSeqAt(\"2\", <<9>>, <<1>>, <<1, 2>>) = <<>>",
      contains: "Cannot cast tlc2.value.impl.StringValue to tlc2.value.impl.IntValue")
  }

  func testReplaceFirstSubSeqReplacesStringsAndSequences() {
    assertAssume("ReplaceFirstSubSeq(\"x\", \"b\", \"abcb\") = \"axcb\"")
    assertAssume("ReplaceFirstSubSeq(\"x\", \"\", \"abc\") = \"xabc\"")
    assertAssume("ReplaceFirstSubSeq(\"\", \"b\", \"abcb\") = \"acb\"")
    assertAssume("ReplaceFirstSubSeq(\"x\", \"q\", \"abcb\") = \"abcb\"")
    assertAssume("ReplaceFirstSubSeq(\"$1$&\", \"b\", \"bab\") = \"$1$&ab\"")
    assertAssume(
      "ReplaceFirstSubSeq(<<4, 4>>, <<4>>, <<3, 2, 3, 4>>) = <<3, 2, 3, 4, 4>>")
    assertAssume(
      "ReplaceFirstSubSeq(<<4>>, <<1, 2>>, <<1, 2, 1, 2>>) = <<4, 1, 2>>")
    assertAssume(
      "ReplaceFirstSubSeq(<<4, 4>>, <<>>, <<3, 2, 3, 4>>) = <<4, 4, 3, 2, 3, 4>>")
    assertAssumeError(
      "ReplaceFirstSubSeq(\"x\", <<1>>, <<1>>) = <<>>", contains: "when s is not a sequence")
  }

  func testReplaceAllSubSeqsReplacesNonOverlappingOccurrences() {
    assertAssume("ReplaceAllSubSeqs(\"x\", \"b\", \"abcb\") = \"axcx\"")
    assertAssume("ReplaceAllSubSeqs(\"x\", \"\", \"abc\") = \"xaxbxc\"")
    assertAssume("ReplaceAllSubSeqs(\"x\", \"\", \"\") = \"x\"")
    assertAssume("ReplaceAllSubSeqs(\"\", \"b\", \"abcb\") = \"ac\"")
    assertAssume("ReplaceAllSubSeqs(\"bb\", \"b\", \"bab\") = \"bbabb\"")
    assertAssume("ReplaceAllSubSeqs(\"dd\", \"d\", \"dd\") = \"dddd\"")
    assertAssume("ReplaceAllSubSeqs(\"dd\", \"\", \"abc\") = \"ddaddbddc\"")
    assertAssume("ReplaceAllSubSeqs(\"aa\", \"aa\", \"aaaa\") = \"aaaa\"")
    assertAssume("ReplaceAllSubSeqs(<<9>>, <<2>>, <<1, 2, 2>>) = <<1, 9, 9>>")
    assertAssume("ReplaceAllSubSeqs(<<2, 2>>, <<1, 1>>, <<1, 1, 1>>) = <<2, 2, 1>>")
    assertAssume("ReplaceAllSubSeqs(<<9>>, <<>>, <<1, 2>>) = <<9, 1, 9, 2>>")
    assertAssume("ReplaceAllSubSeqs(<<4>>, <<>>, <<>>) = <<4>>")
    assertAssume(
      "ReplaceAllSubSeqs(<<2, 2>>, <<1, 1, 1>>, <<1, 1, 1, 1>>) = <<2, 2, 1>>")
  }

  // MARK: - Queries and Basic Editing

  func testContainsMatchesTLCValueEquality() throws {
    assertValue(try callBuiltin("Contains", [seq(), int(3)]), .boolean(false))
    assertValue(try callBuiltin("Contains", [seq(int(3), int(4)), int(4)]), .boolean(true))
    assertValue(try callBuiltin("Contains", [seq(int(1), int(2)), int(3)]), .boolean(false))
    assertValue(
      try callBuiltin("Contains", [seq(try set([int(3)]), try set([int(4)])), try set([int(4)])]),
      .boolean(true))
    assertError(
      try self.callBuiltin("Contains", [int(1), int(1)]),
      contains: "The argument of Contains should be a sequence")
  }

  func testIsPrefixAndIsSuffixCoverStringsAndSequences() throws {
    assertValue(try callBuiltin("IsPrefix", [str("ab"), str("abc")]), .boolean(true))
    assertValue(try callBuiltin("IsPrefix", [str("b"), str("abc")]), .boolean(false))
    assertValue(try callBuiltin("IsPrefix", [str(""), str("")]), .boolean(true))
    assertValue(try callBuiltin("IsPrefix", [seq(int(1), str("a")), seq(int(2))]), .boolean(false))
    assertValue(try callBuiltin("IsPrefix", [seq(int(1)), seq(int(1), int(2))]), .boolean(true))
    assertValue(
      try callBuiltin("IsPrefix", [seq(int(1), int(2), int(3)), seq(int(1), int(2))]),
      .boolean(false))
    assertError(
      try self.callBuiltin("IsPrefix", [seq(int(1)), str("a")]),
      contains: "Cannot invoke \"tlc2.value.impl.TupleValue.size()\" because \"<local3>\" is null")
    assertError(
      try self.callBuiltin("IsPrefix", [seq(str("a")), seq(int(1))]),
      contains: "Attempted to check equality")
    assertAssume("IsSuffix(<<3>>, <<1, 2, 3>>) = TRUE")
    assertAssume("IsSuffix(<<2, 3>>, <<1, 2, 3>>) = TRUE")
    assertAssume("IsSuffix(<<3, 2>>, <<1, 2, 3>>) = FALSE")
    assertAssume("IsSuffix(<<1, 2, 3>>, <<1, 2, 3>>) = TRUE")
  }

  func testRemoveFirstAndRemoveFirstMatchRemoveOnlyOneOccurrence() throws {
    assertValue(try callBuiltin("RemoveFirst", [seq(), int(1)]), seq())
    assertValue(try callBuiltin("RemoveFirst", [seq(int(1)), int(1)]), seq())
    assertValue(
      try callBuiltin("RemoveFirst", [seq(int(1), int(2), int(1)), int(1)]),
      seq(int(2), int(1)))
    assertValue(
      try callBuiltin("RemoveFirst", [seq(int(1), int(2)), int(3)]),
      seq(int(1), int(2)))
    assertValue(
      try callBuiltin("RemoveFirstMatch", [seq(int(1), int(2), int(1)), equalsPredicate(int(2))]),
      seq(int(1), int(1)))
    assertValue(
      try callBuiltin("RemoveFirstMatch", [seq(int(1), int(2), int(1)), equalsPredicate(int(5))]),
      seq(int(1), int(2), int(1)))
    assertError(
      try self.callBuiltin("RemoveFirstMatch", [seq(int(1)), nonBooleanOperator()]),
      contains: "The second argument of RemoveFirstMatch should be a boolean-valued function")

    var visited: [Int] = []
    let test = predicate { value in
      if case .number(let number) = value {
        visited.append(number)
        return number == 2
      }
      return false
    }
    assertValue(
      try callBuiltin("RemoveFirstMatch", [seq(int(1), int(2), int(1)), test]),
      seq(int(1), int(1)))
    XCTAssertEqual(visited, [1, 2])
  }

  func testInsertRemoveReplaceFrontLastAndReverse() {
    assertAssume("InsertAt(<<1, 2, 3>>, 1, 9) = <<9, 1, 2, 3>>")
    assertAssume("InsertAt(<<1, 2, 3>>, 4, 9) = <<1, 2, 3, 9>>")
    assertAssumeError(
      "InsertAt(<<1>>, 3, 9) = <<>>", contains: "must be in the domain of its first argument")
    assertAssume("RemoveAt(<<1, 2, 3>>, 2) = <<1, 3>>")
    assertAssume("RemoveAt(<<1>>, 0) = <<1>>")
    assertAssume("ReplaceAt(<<1, 2, 3>>, 2, 9) = <<1, 9, 3>>")
    assertAssume("Front(<<>>) = <<>>")
    assertAssume("Front(<<1>>) = <<>>")
    assertAssume("Front(<<1, 2, 3>>) = <<1, 2>>")
    assertAssume("Last(<<1, 2, 3>>) = 3")
    assertAssumeError("Last(<<>>) = 0", contains: "out of bounds")
    assertAssume("Reverse(<<1, 2, 3>>) = <<3, 2, 1>>")
    assertAssume("Remove(<<1, 1, 2>>, 1) = <<2>>")
    assertAssume("ReplaceAll(<<1, 1, 2>>, 1, 9) = <<9, 9, 2>>")
  }

  // MARK: - Set Conversions, Prefix and Folds

  func testSetToSeqAndSetToSeqsMatchTLCOverrideOrder() throws {
    assertValue(
      try callBuiltin("SetToSeq", [try set([int(3), int(1), int(2)])]),
      seq(int(1), int(2), int(3)))
    assertValue(
      try callBuiltin("SetToSeq", [.object(emptySet)]),
      seq())
    let sequences = try callBuiltin("SetToSeqs", [try set([int(1), int(2)])])
    let elements = try getSortedFiniteElements(sequences)
    XCTAssertEqual(elements.length, 2)
    for expected in [seq(int(1), int(2)), seq(int(2), int(1))] {
      XCTAssertTrue(try elements.contains { try isEqualLikeTlc($0, expected) })
    }
    assertValue(
      try callBuiltin("SetToSeqs", [.object(emptySet)]),
      try set([seq()]))
    assertError(
      try self.callBuiltin("SetToSeqs", [int(1)]),
      contains: "Applying SetToSeqs to the following value")
  }

  func testLongestCommonPrefixForSequencesAndStrings() throws {
    assertValue(
      try callBuiltin(
        "LongestCommonPrefix", [try set([seq(int(1), int(2), int(3)), seq(int(1), int(2))])]),
      seq(int(1), int(2)))
    assertValue(
      try callBuiltin("LongestCommonPrefix", [try set([seq(), seq(int(1))])]),
      seq())
    assertValue(
      try callBuiltin("LongestCommonPrefix", [try set([str("abc"), str("abd"), str("axy")])]),
      str("a"))
    assertValue(
      try callBuiltin("LongestCommonPrefix", [try set([str("abc"), str("ab")])]),
      str("ab"))
    assertError(
      try self.callBuiltin("LongestCommonPrefix", [.object(emptySet)]),
      contains: "The argument of LongestCommonPrefix should be a non-empty set")
  }

  func testFoldOperatorsApplyInSequenceOrder() throws {
    let add = binaryOperation { [self] left, right in
      switch (left, right) {
      case (.number(let a), .number(let b)): return int(a + b)
      default: return int(0)
      }
    }
    let subtract = binaryOperation { [self] left, right in
      switch (left, right) {
      case (.number(let a), .number(let b)): return int(a - b)
      default: return int(0)
      }
    }
    let pair = binaryOperation { [self] left, right in seq(left, right) }
    assertValue(
      try callBuiltin("FoldSeq", [add, int(0), seq(int(1), int(2), int(3))]), int(6))
    assertValue(
      try callBuiltin("FoldLeft", [subtract, int(10), seq(int(1), int(2), int(3))]), int(4))
    assertValue(
      try callBuiltin("FoldRight", [subtract, seq(int(1), int(2), int(3)), int(10)]), int(-8))
    assertValue(
      try callBuiltin("FoldLeftDomain", [add, int(0), seq(int(7), int(7), int(7))]), int(6))
    assertValue(
      try callBuiltin("FoldRightDomain", [add, seq(int(7), int(7), int(7)), int(0)]), int(6))
    assertValue(
      try callBuiltin("FoldLeft", [pair, seq(), seq(int(1), int(2))]),
      seq(seq(seq(), int(1)), int(2)))
    assertValue(
      try callBuiltin("FoldRight", [pair, seq(int(1), int(2)), seq()]),
      seq(int(1), seq(int(2), seq())))
    assertValue(
      try callBuiltin("FoldLeft", [add, int(5), seq()]), int(5))
    assertValue(
      try callBuiltin("FoldLeftDomain", [add, int(5), seq()]), int(5))
    assertError(
      try self.callBuiltin("FoldSeq", [add, int(0), int(1)]),
      contains: "The third argument of FoldFunction should be a function")
    assertError(
      try self.callBuiltin("FoldLeft", [add, int(0), int(1)]),
      contains: "The third argument of FoldLeft should be a sequence")
    assertError(
      try self.callBuiltin("FoldRight", [add, int(1), int(0)]),
      contains: "The second argument of FoldRight should be a sequence")
  }

  // MARK: - Helpers

  private func int(_ value: Int) -> Value { .number(value) }

  private func str(_ text: String) -> Value { .string(rankString(TlaString.get(text))) }

  private func seq(_ elements: Value...) -> Value {
    .object(createTuple(ValueArray(elements)))
  }

  private func set(_ elements: [Value]) throws -> Value {
    .object(try createSet(ValueArray(elements)))
  }

  private func operation(_ body: @escaping (ValueArray) throws -> Value) -> Value {
    .object(OperatorValue(name: "Test", arity: 1, javaClass: .opLambdaValue, call: body))
  }

  private func binaryOperation(_ body: @escaping (Value, Value) throws -> Value) -> Value {
    .object(
      OperatorValue(name: "BinaryTest", arity: 2, javaClass: .opLambdaValue) { arguments in
        try body(arguments[0], arguments[1])
      })
  }

  private func predicate(_ body: @escaping (Value) throws -> Bool) -> Value {
    operation { arguments in .boolean(try body(arguments[0])) }
  }

  private func equalsPredicate(_ value: Value) -> Value {
    predicate { try isEqualLikeTlc($0, value) }
  }

  private func nonBooleanOperator() -> Value {
    operation { _ in .number(1) }
  }

  private func assertValue(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) {
    let equal = (try? isEqualLikeTlc(actual, expected)) ?? false
    let actualText = (try? formatValue(actual)) ?? "\(actual)"
    let expectedText = (try? formatValue(expected)) ?? "\(expected)"
    XCTAssertTrue(
      equal, "\(actualText) is not equal to \(expectedText)", file: file, line: line)
  }

  private func assertError(
    _ expression: @autoclosure () throws -> Value, contains expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
      guard let evaluation = error as? TlaEvaluationError else {
        XCTFail("Expected TlaEvaluationError, got \(error)", file: file, line: line)
        return
      }
      let message = (try? evaluation.message) ?? ""
      XCTAssertTrue(message.contains(expected), message, file: file, line: line)
    }
  }
}
