import XCTest
@testable import TLA

final class SequencesExtTests: XCTestCase {
  // MARK: - Subsequences

  func testSubSeqsEnumeratesContiguousSubsequencesWithoutDuplicates() throws {
    assertValue(
      try SequencesExt.subSeqs(seq()),
      .set(EnumeratedSet([.emptyTuple], isNormalized: true)))
    assertValue(
      try SequencesExt.subSeqs(seq(int(1), int(1), int(1))),
      .set(
        EnumeratedSet(
          [
            .emptyTuple, seq(int(1)), seq(int(1), int(1)),
            seq(int(1), int(1), int(1)),
          ], isNormalized: true)))
    assertValue(
      try SequencesExt.subSeqs(seq(int(1), int(2), int(3), int(2))),
      .set(
        EnumeratedSet(
          [
            .emptyTuple, seq(int(1)), seq(int(2)), seq(int(3)),
            seq(int(1), int(2)), seq(int(2), int(3)), seq(int(3), int(2)),
            seq(int(1), int(2), int(3)), seq(int(2), int(3), int(2)),
            seq(int(1), int(2), int(3), int(2)),
          ], isNormalized: true)))
    assertError(
      try SequencesExt.subSeqs(int(1)),
      contains: "The first argument of SubSeqs should be a sequence")
  }

  func testAllSubSeqsEnumeratesEverySubsetInOriginalOrder() throws {
    assertValue(
      try SequencesExt.allSubSeqs(seq()),
      .set(EnumeratedSet([.emptyTuple], isNormalized: true)))
    assertValue(
      try SequencesExt.allSubSeqs(seq(int(1), int(2))),
      .set(
        EnumeratedSet(
          [.emptyTuple, seq(int(1)), seq(int(2)), seq(int(1), int(2))],
          isNormalized: true)))
    assertValue(
      try SequencesExt.allSubSeqs(seq(int(1), int(1))),
      .set(
        EnumeratedSet(
          [.emptyTuple, seq(int(1)), seq(int(1), int(1))], isNormalized: true)))
    let four = try SequencesExt.allSubSeqs(seq(int(1), int(2), int(3), int(4)))
    XCTAssertEqual(try four.size(), 16)
    assertError(
      try SequencesExt.allSubSeqs(str("abc")),
      contains: "The argument of AllSubSeqs should be a sequence")
  }

  func testSuffixesIncludesEmptyAndAllTrailingSubsequences() throws {
    assertValue(
      try SequencesExt.suffixes(seq()),
      .set(EnumeratedSet([.emptyTuple], isNormalized: true)))
    assertValue(
      try SequencesExt.suffixes(seq(int(1), int(2), int(3))),
      .set(
        EnumeratedSet(
          [
            .emptyTuple, seq(int(3)), seq(int(2), int(3)),
            seq(int(1), int(2), int(3)),
          ], isNormalized: true)))
    assertValue(
      try SequencesExt.suffixes(seq(int(1), int(1))),
      .set(
        EnumeratedSet(
          [.emptyTuple, seq(int(1)), seq(int(1), int(1))], isNormalized: true)))
    assertError(
      try SequencesExt.suffixes(int(2)),
      contains: "The argument of Suffixes should be a sequence")
  }

  // MARK: - Index Selection

  func testSelectInSeqReturnsTheFirstMatchingIndex() throws {
    assertValue(
      try SequencesExt.selectInSeq(seq(), predicate { _ in false }), int(0))
    assertValue(
      try SequencesExt.selectInSeq(seq(int(1), int(1), int(2)), equalsPredicate(int(1))),
      int(1))
    assertValue(
      try SequencesExt.selectInSeq(
        seq(int(1), int(1), int(2), int(2)), equalsPredicate(int(2))), int(3))
    assertValue(
      try SequencesExt.selectInSeq(seq(int(1), int(2)), equalsPredicate(int(3))), int(0))
  }

  func testSelectInSeqStopsTestingAtTheFirstMatch() throws {
    var visited: [Int32] = []
    let test = predicate { value in
      if case .integer(let number) = value { visited.append(number) }
      return true
    }
    assertValue(try SequencesExt.selectInSeq(seq(int(1), int(2), int(3)), test), int(1))
    XCTAssertEqual(visited, [1])
  }

  func testSelectInSeqRejectsNonSequencesAndNonBooleanPredicates() {
    assertError(
      try SequencesExt.selectInSeq(int(1), predicate { _ in true }),
      contains: "The first argument of SelectInSeq should be a sequence")
    assertError(
      try SequencesExt.selectInSeq(seq(int(1)), nonBooleanOperator()),
      contains: "The third argument of SelectInSeq should be a boolean-valued operator")
  }

  func testSelectLastInSeqReturnsTheHighestMatchingIndex() throws {
    assertValue(
      try SequencesExt.selectLastInSeq(seq(), predicate { _ in false }), int(0))
    assertValue(
      try SequencesExt.selectLastInSeq(seq(int(1), int(1), int(2)), equalsPredicate(int(1))),
      int(2))
    assertValue(
      try SequencesExt.selectLastInSeq(
        seq(int(1), int(1), int(2), int(2)), equalsPredicate(int(2))), int(4))
    assertError(
      try SequencesExt.selectLastInSeq(int(1), predicate { _ in true }),
      contains: "The first argument of SelectLastInSeq should be a sequence")
    assertError(
      try SequencesExt.selectLastInSeq(seq(int(1)), nonBooleanOperator()),
      contains: "The third argument of SelectLastInSeq should be a boolean-valued function")
  }

  func testSelectInSubSeqHonorsBoundsAndStopsAtFirstMatch() throws {
    assertValue(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2), int(3)), from: int(3), to: int(2),
        predicate { _ in true }),
      int(0))
    assertValue(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2), int(3), int(2)), from: int(2), to: int(3),
        equalsPredicate(int(2))),
      int(2))
    assertValue(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2), int(3), int(2)), from: int(3), to: int(3),
        equalsPredicate(int(2))),
      int(0))
    assertValue(
      try SequencesExt.selectInSubSeq(
        seq(), from: int(1), to: int(0), predicate { _ in true }),
      int(0))

    var visited: [Int32] = []
    let test = predicate { value in
      if case .integer(let number) = value { visited.append(number) }
      return false
    }
    _ = try SequencesExt.selectInSubSeq(
      seq(int(1), int(2), int(3), int(4)), from: int(2), to: int(3), test)
    XCTAssertEqual(visited, [2, 3])
  }

  func testSelectInSubSeqRejectsOutOfDomainBoundsAndWrongArgumentKinds() {
    assertError(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2)), from: int(0), to: int(1), predicate { _ in true }),
      contains: "must be in the domain")
    assertError(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2)), from: int(1), to: int(3), predicate { _ in true }),
      contains: "must be in the domain")
    assertError(
      try SequencesExt.selectInSubSeq(
        int(2), from: int(1), to: int(1), predicate { _ in true }),
      contains: "The first argument of SelectInSubSeq should be a sequence")
    assertError(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2)), from: str("a"), to: int(1), predicate { _ in true }),
      contains: "The second argument of SelectInSubSeq should be a natural")
    assertError(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2)), from: int(1), to: str("b"), predicate { _ in true }),
      contains: "The third argument of SelectInSubSeq should be a natural")
    assertError(
      try SequencesExt.selectInSubSeq(
        seq(int(1), int(2)), from: int(1), to: int(2), nonBooleanOperator()),
      contains: "The fourth argument of SelectInSubSeq should be a boolean-valued operator")
  }

  func testSelectLastInSubSeqHonorsBoundsAndScansBackward() throws {
    assertValue(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1), int(2), int(3), int(2)), from: int(2), to: int(3),
        equalsPredicate(int(2))),
      int(2))
    assertValue(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1), int(1), int(2)), from: int(1), to: int(3),
        equalsPredicate(int(1))),
      int(2))
    assertValue(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1)), from: int(5), to: int(3), predicate { _ in true }),
      int(0))
    assertValue(
      try SequencesExt.selectLastInSubSeq(
        seq(), from: int(1), to: int(0), predicate { _ in true }),
      int(0))

    var visited: [Int32] = []
    let test = predicate { value in
      if case .integer(let number) = value { visited.append(number) }
      return false
    }
    _ = try SequencesExt.selectLastInSubSeq(
      seq(int(1), int(2), int(3), int(4)), from: int(2), to: int(3), test)
    XCTAssertEqual(visited, [3, 2])

    assertError(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1), int(2)), from: int(0), to: int(1), predicate { _ in true }),
      contains: "must be in the domain")
    assertError(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1), int(2)), from: int(1), to: int(3), predicate { _ in true }),
      contains: "must be in the domain")
    assertError(
      try SequencesExt.selectLastInSubSeq(
        seq(int(1), int(2)), from: int(1), to: int(2), nonBooleanOperator()),
      contains: "The fourth argument of SelectLastInSubSeq should be a boolean-valued function")
  }

  func testIndexFirstSubSeqFindsTheLeftmostContiguousOccurrence() throws {
    assertValue(
      try SequencesExt.indexFirstSubSeq(
        seq(int(1)), in: seq(int(1), int(1), int(1))),
      int(1))
    assertValue(
      try SequencesExt.indexFirstSubSeq(
        seq(int(2), int(3)), in: seq(int(0), int(2), int(3), int(4))),
      int(2))
    assertValue(
      try SequencesExt.indexFirstSubSeq(seq(), in: seq(int(1), int(2))),
      int(1))
    assertError(
      try SequencesExt.indexFirstSubSeq(
        seq(int(1), int(3)), in: seq(int(1), int(2), int(3))),
      contains: "isn't a subsequence")
    assertError(
      try SequencesExt.indexFirstSubSeq(
        seq(int(1), int(2), int(3)), in: seq(int(1), int(2))),
      contains: "isn't a subsequence")
  }

  // MARK: - Subsequence Replacement

  func testReplaceSubSeqAtReplacesTheRequestedSlice() throws {
    assertValue(
      try SequencesExt.replaceSubSeqAt(
        int(2), seq(int(9)), seq(int(2), int(3)),
        seq(int(1), int(2), int(3), int(4))),
      seq(int(1), int(9), int(4)))
    assertValue(
      try SequencesExt.replaceSubSeqAt(
        int(3), seq(int(9)), seq(), seq(int(1), int(2))),
      seq(int(1), int(2), int(9)))
    assertError(
      try SequencesExt.replaceSubSeqAt(
        int(5), seq(int(9)), seq(int(1)), seq(int(1), int(2))),
      contains: "must be in the domain")
    assertError(
      try SequencesExt.replaceSubSeqAt(
        str("2"), seq(int(9)), seq(int(1)), seq(int(1), int(2))),
      contains: "The first argument of ReplaceSubSeqAt should be a natural")
  }

  func testReplaceFirstSubSeqReplacesStringsAndSequences() throws {
    assertValue(
      try SequencesExt.replaceFirstSubSeq(str("x"), str("b"), str("abcb")), str("axcb"))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(str("x"), str(""), str("abc")), str("xabc"))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(str(""), str("b"), str("abcb")), str("acb"))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(str("x"), str("q"), str("abcb")), str("abcb"))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(str("$1$&"), str("b"), str("bab")),
      str("$1$&ab"))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(
        seq(int(4), int(4)), seq(int(4)), seq(int(3), int(2), int(3), int(4))),
      seq(int(3), int(2), int(3), int(4), int(4)))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(
        seq(int(4)), seq(int(1), int(2)), seq(int(1), int(2), int(1), int(2))),
      seq(int(4), int(1), int(2)))
    assertValue(
      try SequencesExt.replaceFirstSubSeq(
        seq(int(4), int(4)), seq(), seq(int(3), int(2), int(3), int(4))),
      seq(int(4), int(4), int(3), int(2), int(3), int(4)))
    assertError(
      try SequencesExt.replaceFirstSubSeq(str("x"), seq(int(1)), seq(int(1))),
      contains: "should be a sequence")
  }

  func testReplaceAllSubSeqsReplacesNonOverlappingOccurrences() throws {
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("x"), str("b"), str("abcb")), str("axcx"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("x"), str(""), str("abc")), str("xaxbxc"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("x"), str(""), str("")), str("x"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str(""), str("b"), str("abcb")), str("ac"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("bb"), str("b"), str("bab")), str("bbabb"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("dd"), str("d"), str("dd")), str("dddd"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("dd"), str(""), str("abc")), str("ddaddbddc"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(str("aa"), str("aa"), str("aaaa")), str("aaaa"))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(
        seq(int(9)), seq(int(2)), seq(int(1), int(2), int(2))),
      seq(int(1), int(9), int(9)))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(
        seq(int(2), int(2)), seq(int(1), int(1)), seq(int(1), int(1), int(1))),
      seq(int(2), int(2), int(1)))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(
        seq(int(9)), seq(), seq(int(1), int(2))),
      seq(int(9), int(1), int(9), int(2)))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(seq(int(4)), seq(), seq()),
      seq(int(4)))
    assertValue(
      try SequencesExt.replaceAllSubSeqs(
        seq(int(2), int(2)), seq(int(1), int(1), int(1)),
        seq(int(1), int(1), int(1), int(1))),
      seq(int(2), int(2), int(1)))
  }

  // MARK: - Queries and Basic Editing

  func testContainsMatchesTLCValueEquality() throws {
    assertValue(try SequencesExt.contains(seq(), int(3)), .bool(false))
    assertValue(try SequencesExt.contains(seq(int(3), int(4)), int(4)), .bool(true))
    assertValue(try SequencesExt.contains(seq(int(1), int(2)), int(3)), .bool(false))
    assertValue(
      try SequencesExt.contains(
        seq(.set(EnumeratedSet([int(3)], isNormalized: true)), .set(EnumeratedSet([int(4)], isNormalized: true))),
        .set(EnumeratedSet([int(4)], isNormalized: true))),
      .bool(true))
    assertError(
      try SequencesExt.contains(int(1), int(1)),
      contains: "The argument of Contains should be a sequence")
  }

  func testIsPrefixAndIsSuffixCoverStringsAndSequences() throws {
    assertValue(try SequencesExt.isPrefix(str("ab"), str("abc")), .bool(true))
    assertValue(try SequencesExt.isPrefix(str("b"), str("abc")), .bool(false))
    assertValue(try SequencesExt.isPrefix(str(""), str("")), .bool(true))
    assertValue(
      try SequencesExt.isPrefix(seq(int(1), str("a")), seq(int(2))), .bool(false))
    assertValue(
      try SequencesExt.isPrefix(seq(int(1)), seq(int(1), int(2))), .bool(true))
    assertValue(
      try SequencesExt.isPrefix(seq(int(1), int(2), int(3)), seq(int(1), int(2))),
      .bool(false))
    assertError(
      try SequencesExt.isPrefix(seq(int(1)), str("a")),
      contains: "The second argument of IsPrefix should be a sequence")
    assertError(
      try SequencesExt.isPrefix(seq(str("a")), seq(int(1))),
      contains: "Attempted to check equality")
    assertValue(
      try SequencesExt.isSuffix(seq(int(3)), seq(int(1), int(2), int(3))), .bool(true))
    assertValue(
      try SequencesExt.isSuffix(seq(int(2), int(3)), seq(int(1), int(2), int(3))),
      .bool(true))
    assertValue(
      try SequencesExt.isSuffix(seq(int(3), int(2)), seq(int(1), int(2), int(3))),
      .bool(false))
    assertValue(
      try SequencesExt.isSuffix(seq(int(1), int(2), int(3)), seq(int(1), int(2), int(3))),
      .bool(true))
  }

  func testRemoveFirstAndRemoveFirstMatchRemoveOnlyOneOccurrence() throws {
    assertValue(try SequencesExt.removeFirst(seq(), int(1)), seq())
    assertValue(try SequencesExt.removeFirst(seq(int(1)), int(1)), seq())
    assertValue(
      try SequencesExt.removeFirst(seq(int(1), int(2), int(1)), int(1)),
      seq(int(2), int(1)))
    assertValue(
      try SequencesExt.removeFirst(seq(int(1), int(2)), int(3)),
      seq(int(1), int(2)))
    assertValue(
      try SequencesExt.removeFirstMatch(
        seq(int(1), int(2), int(1)), equalsPredicate(int(2))),
      seq(int(1), int(1)))
    assertValue(
      try SequencesExt.removeFirstMatch(
        seq(int(1), int(2), int(1)), equalsPredicate(int(5))),
      seq(int(1), int(2), int(1)))
    assertError(
      try SequencesExt.removeFirstMatch(seq(int(1)), nonBooleanOperator()),
      contains: "The second argument of RemoveFirstMatch should be a boolean-valued function")

    var visited: [Int32] = []
    let test = predicate { value in
      if case .integer(let number) = value {
        visited.append(number)
        return number == 2
      }
      return false
    }
    assertValue(
      try SequencesExt.removeFirstMatch(seq(int(1), int(2), int(1)), test),
      seq(int(1), int(1)))
    XCTAssertEqual(visited, [1, 2])
  }

  func testInsertRemoveReplaceFrontLastAndReverse() throws {
    assertValue(
      try SequencesExt.insertAt(seq(int(1), int(2), int(3)), int(1), int(9)),
      seq(int(9), int(1), int(2), int(3)))
    assertValue(
      try SequencesExt.insertAt(seq(int(1), int(2), int(3)), int(4), int(9)),
      seq(int(1), int(2), int(3), int(9)))
    assertError(
      try SequencesExt.insertAt(seq(int(1)), int(3), int(9)),
      contains: "out of bounds")
    assertValue(
      try SequencesExt.removeAt(seq(int(1), int(2), int(3)), int(2)),
      seq(int(1), int(3)))
    assertError(
      try SequencesExt.removeAt(seq(int(1)), int(0)),
      contains: "out of bounds")
    assertValue(
      try SequencesExt.replaceAt(seq(int(1), int(2), int(3)), int(2), int(9)),
      seq(int(1), int(9), int(3)))
    assertValue(try SequencesExt.front(seq()), seq())
    assertValue(try SequencesExt.front(seq(int(1))), seq())
    assertValue(
      try SequencesExt.front(seq(int(1), int(2), int(3))),
      seq(int(1), int(2)))
    assertValue(try SequencesExt.last(seq(int(1), int(2), int(3))), int(3))
    assertError(try SequencesExt.last(seq()), contains: "out of bounds")
    assertValue(
      try SequencesExt.reverse(seq(int(1), int(2), int(3))),
      seq(int(3), int(2), int(1)))
    assertValue(try SequencesExt.remove(seq(int(1), int(1), int(2)), int(1)), seq(int(2)))
    assertValue(
      try SequencesExt.replaceAll(seq(int(1), int(1), int(2)), int(1), int(9)),
      seq(int(9), int(9), int(2)))
  }

  // MARK: - Set Conversions, Prefix and Folds

  func testSetToSeqAndSetToSeqsMatchTLCOverrideOrder() throws {
    assertValue(
      try SequencesExt.setToSeq(.set(EnumeratedSet([int(3), int(1), int(2)], isNormalized: false))),
      seq(int(1), int(2), int(3)))
    assertValue(
      try SequencesExt.setToSeq(.set(EnumeratedSet([], isNormalized: true))),
      seq())
    let sequences = try SequencesExt.setToSeqs(
      .set(EnumeratedSet([int(1), int(2)], isNormalized: false)))
    XCTAssertEqual(try sequences.size(), 2)
    for expected in [seq(int(1), int(2)), seq(int(2), int(1))] {
      XCTAssertTrue(try sequences.enumerateNormalized().contains { try $0.isEqual(to: expected) })
    }
    assertValue(
      try SequencesExt.setToSeqs(.set(EnumeratedSet([], isNormalized: true))),
      .set(EnumeratedSet([seq()], isNormalized: true)))
    assertError(
      try SequencesExt.setToSeqs(int(1)),
      contains: "Applying SetToSeqs to the following value")
  }

  func testLongestCommonPrefixForSequencesAndStrings() throws {
    assertValue(
      try SequencesExt.longestCommonPrefix(
        .set(EnumeratedSet([seq(int(1), int(2), int(3)), seq(int(1), int(2))], isNormalized: false))),
      seq(int(1), int(2)))
    assertValue(
      try SequencesExt.longestCommonPrefix(
        .set(EnumeratedSet([seq(), seq(int(1))], isNormalized: false))),
      seq())
    assertValue(
      try SequencesExt.longestCommonPrefix(
        .set(EnumeratedSet([str("abc"), str("abd"), str("axy")], isNormalized: false))),
      str("a"))
    assertValue(
      try SequencesExt.longestCommonPrefix(
        .set(EnumeratedSet([str("abc"), str("ab")], isNormalized: false))),
      str("ab"))
    assertError(
      try SequencesExt.longestCommonPrefix(.set(EnumeratedSet([], isNormalized: true))),
      contains: "The argument of LongestCommonPrefix should be a non-empty set")
  }

  func testFoldOperatorsApplyInSequenceOrder() throws {
    let add = binaryOperation { [self] left, right in
      switch (left, right) {
      case (.integer(let a), .integer(let b)): return int(a + b)
      default: return int(0)
      }
    }
    let subtract = binaryOperation { [self] left, right in
      switch (left, right) {
      case (.integer(let a), .integer(let b)): return int(a - b)
      default: return int(0)
      }
    }
    let pair = binaryOperation { [self] left, right in seq(left, right) }
    assertValue(
      try SequencesExt.foldSeq(add, int(0), seq(int(1), int(2), int(3))), int(6))
    assertValue(
      try SequencesExt.foldLeft(subtract, int(10), seq(int(1), int(2), int(3))), int(4))
    assertValue(
      try SequencesExt.foldRight(subtract, seq(int(1), int(2), int(3)), int(10)), int(-8))
    assertValue(
      try SequencesExt.foldLeftDomain(add, int(0), seq(int(7), int(7), int(7))), int(6))
    assertValue(
      try SequencesExt.foldRightDomain(add, seq(int(7), int(7), int(7)), int(0)), int(6))
    assertValue(
      try SequencesExt.foldLeft(pair, seq(), seq(int(1), int(2))),
      seq(seq(seq(), int(1)), int(2)))
    assertValue(
      try SequencesExt.foldRight(pair, seq(int(1), int(2)), seq()),
      seq(int(1), seq(int(2), seq())))
    assertValue(
      try SequencesExt.foldLeft(add, int(5), seq()), int(5))
    assertValue(
      try SequencesExt.foldLeftDomain(add, int(5), seq()), int(5))
    assertError(
      try SequencesExt.foldSeq(add, int(0), int(1)),
      contains: "The third argument of FoldSeq should be a function")
    assertError(
      try SequencesExt.foldLeft(add, int(0), int(1)),
      contains: "The third argument of FoldLeft should be a sequence")
    assertError(
      try SequencesExt.foldRight(add, int(1), int(0)),
      contains: "The second argument of FoldRight should be a sequence")
  }

  // MARK: - Helpers

  private func int(_ value: Int32) -> Value { .integer(value) }

  private func str(_ text: String) -> Value { .string(text) }

  private func seq(_ elements: Value...) -> Value { .tuple(TupleValue(elements)) }

  private func operation(_ body: @escaping (BuiltinArguments) throws -> Value) -> Value {
    let definition = OperatorDefinition(
      name: "Test",
      parameters: [Symbol("x", .parameter, at: .unknown)],
      body: Expression(.name, [], at: .unknown),
      location: .unknown,
      module: "Test",
      isLocal: true)
    definition.builtin = body
    let closure = Closure(Evaluator(), definition.body, nil, nil, nil, [])
    return .operation(OperatorValue(definition: definition, closure: closure))
  }

  private func binaryOperation(_ body: @escaping (Value, Value) throws -> Value) -> Value {
    let definition = OperatorDefinition(
      name: "BinaryTest",
      parameters: [Symbol("x", .parameter, at: .unknown), Symbol("y", .parameter, at: .unknown)],
      body: Expression(.name, [], at: .unknown),
      location: .unknown,
      module: "Test",
      isLocal: true)
    definition.builtin = { arguments in try body(arguments[0], arguments[1]) }
    let closure = Closure(Evaluator(), definition.body, nil, nil, nil, [])
    return .operation(OperatorValue(definition: definition, closure: closure))
  }

  private func predicate(_ body: @escaping (Value) throws -> Bool) -> Value {
    operation { arguments in .bool(try body(arguments[0])) }
  }

  private func equalsPredicate(_ value: Value) -> Value {
    predicate { try $0.isEqual(to: value) }
  }

  private func nonBooleanOperator() -> Value {
    operation { _ in .integer(1) }
  }

  private func assertValue(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) {
    let equal = (try? actual.isEqual(to: expected)) ?? false
    XCTAssertTrue(
      equal, "\(actual.printed) is not equal to \(expected.printed)", file: file, line: line)
  }

  private func assertError(
    _ expression: @autoclosure () throws -> Value, contains expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
      guard let evaluation = error as? EvaluationError else {
        XCTFail("Expected EvaluationError, got \(error)", file: file, line: line)
        return
      }
      XCTAssertTrue(
        evaluation.message.contains(expected), evaluation.message, file: file, line: line)
    }
  }
}
