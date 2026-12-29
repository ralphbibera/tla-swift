import Foundation
import XCTest

@testable import TLA

final class BagsTests: XCTestCase {
  private let emptyBag: Value = .object(createSortedFunction(ValueArray(), ValueArray()))

  private func bag(_ pairs: [(Int, Int)], isNormalized: Bool = true) -> Value {
    function(pairs.map { (Value.number($0.0), Value.number($0.1)) }, isNormalized: isNormalized)
  }

  private func function(_ pairs: [(Value, Value)], isNormalized: Bool = true) -> Value {
    let domain = ValueArray(pairs.map(\.0))
    let range = ValueArray(pairs.map(\.1))
    return .object(
      isNormalized ? createSortedFunction(domain, range) : createUnsortedFunction(domain, range))
  }

  private func set(_ elements: [Value], isNormalized: Bool = true) -> Value {
    let array = ValueArray(elements)
    return .object(isNormalized ? createSortedSet(array) : SetValue(array))
  }

  private func apply(_ name: String, _ arguments: [Value]) throws -> Value {
    guard let builtin = bagsOperators.first(where: { $0.name == name }) else {
      XCTFail("Missing Bags operator \(name)")
      return .boolean(false)
    }
    return try builtin.evaluate(ValueArray(arguments), nil)
  }

  private func assertValue(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let isEqual = try isEqualLikeTlc(actual, expected)
    if !isEqual {
      XCTFail("\(try formatValue(actual)) != \(try formatValue(expected))", file: file, line: line)
    }
  }

  private func caught(
    _ expression: @autoclosure () throws -> Value, file: StaticString = #filePath,
    line: UInt = #line
  ) -> String? {
    do {
      _ = try expression()
      XCTFail("Expected an error", file: file, line: line)
      return nil
    } catch let error as TlaEvaluationError {
      do {
        return try error.message
      } catch {
        XCTFail("Unexpected message error \(error)", file: file, line: line)
        return nil
      }
    } catch {
      XCTFail("Unexpected error \(error)", file: file, line: line)
      return nil
    }
  }

  private func constantOperator(_ result: Value) -> Value {
    .object(OperatorValue(name: "Map", arity: 1, javaClass: .opLambdaValue) { _ in result })
  }

  private func captureStdout(_ body: () throws -> Int) throws -> (Int, String) {
    fflush(stdout)
    let pipe = Pipe()
    let saved = dup(STDOUT_FILENO)
    dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    let status: Int
    do {
      status = try body()
    } catch {
      fflush(stdout)
      dup2(saved, STDOUT_FILENO)
      close(saved)
      try? pipe.fileHandleForWriting.close()
      throw error
    }
    fflush(stdout)
    dup2(saved, STDOUT_FILENO)
    close(saved)
    try? pipe.fileHandleForWriting.close()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return (status, String(decoding: data, as: UTF8.self))
  }

  func testEmptyBagAndEmptyCases() throws {
    let empty = try apply("EmptyBag", [])
    try assertValue(empty, emptyBag)
    try assertValue(try apply("SetToBag", [.object(emptySet)]), empty)
    try assertValue(try apply("BagUnion", [.object(emptySet)]), empty)
    try assertValue(try apply("BagToSet", [empty]), .object(emptySet))
    try assertValue(try apply("IsABag", [empty]), .boolean(true))
    try assertValue(try apply("BagCardinality", [empty]), .number(0))
    try assertValue(try apply("BagIn", [.number(1), empty]), .boolean(false))
    try assertValue(try apply("CopiesIn", [.number(1), empty]), .number(0))
    try assertValue(try apply("\\oplus", [empty, empty]), empty)
    try assertValue(try apply("\\ominus", [empty, empty]), empty)

    let only = bag([(1, 2)])
    try assertValue(try apply("BagUnion", [set([only])]), only)
  }

  func testMultiplicitiesAndCardinality() throws {
    let left = bag([(1, 2), (2, 1)])
    let right = bag([(1, 3), (3, 1)])
    let sum = try apply("\\oplus", [left, right])
    let expected = bag([(1, 5), (2, 1), (3, 1)])
    try assertValue(sum, expected)
    try assertValue(try apply("CopiesIn", [.number(1), sum]), .number(5))
    try assertValue(try apply("CopiesIn", [.number(2), sum]), .number(1))
    try assertValue(try apply("CopiesIn", [.number(4), sum]), .number(0))
    try assertValue(try apply("BagIn", [.number(1), sum]), .boolean(true))
    try assertValue(try apply("BagIn", [.number(4), sum]), .boolean(false))
    try assertValue(try apply("BagCardinality", [sum]), .number(7))

    let difference = try apply("\\ominus", [left, right])
    try assertValue(difference, bag([(2, 1)]))
    try assertValue(try apply("\\ominus", [left, left]), emptyBag)
    try assertValue(try apply("\\ominus", [left, bag([(1, 5)])]), bag([(2, 1)]))
    try assertValue(try apply("\\ominus", [emptyBag, left]), emptyBag)
  }

  func testBagUnionAddsCountsAndDeduplicatesTheSet() throws {
    let one = bag([(1, 2)])
    let two = bag([(1, 3), (2, 4)])
    let sumSet = Value.object(try createSet(ValueArray([one, two])))
    try assertValue(try apply("BagUnion", [sumSet]), bag([(1, 5), (2, 4)]))

    let duplicateSet = Value.object(try createSet(ValueArray([one, one])))
    try assertValue(try apply("BagUnion", [duplicateSet]), one)

    let singleNonBag = set([.number(1)])
    try assertValue(try apply("BagUnion", [singleNonBag]), .number(1))
  }

  func testBagToSetAndSetToBagNormalizeDomains() throws {
    let unsorted = bag([(3, 1), (1, 1), (2, 1)], isNormalized: false)
    let sortedSet = set([.number(1), .number(2), .number(3)])
    try assertValue(try apply("BagToSet", [unsorted]), sortedSet)

    let repeatedSet = Value.object(
      try createSet(ValueArray([.number(3), .number(1), .number(2), .number(2)])))
    try assertValue(try apply("SetToBag", [repeatedSet]), bag([(1, 1), (2, 1), (3, 1)]))

    let tuple: Value = .object(createTuple(ValueArray([.number(7), .number(8)])))
    try assertValue(try apply("BagToSet", [tuple]), .object(IntervalValue(1, 2)))
  }

  func testBagSubsetRelationUsesMultiplicity() throws {
    let small = bag([(1, 1), (2, 1)])
    let large = bag([(1, 2), (2, 1), (3, 4)])
    try assertValue(try apply("\\sqsubseteq", [small, large]), .boolean(true))
    try assertValue(try apply("\\sqsubseteq", [large, small]), .boolean(false))
    try assertValue(try apply("\\sqsubseteq", [large, large]), .boolean(true))
    try assertValue(try apply("\\sqsubseteq", [emptyBag, large]), .boolean(true))
    try assertValue(try apply("\\sqsubseteq", [small, emptyBag]), .boolean(false))
  }

  func testBagOfAllFoldsCounts() throws {
    let source = bag([(1, 2), (2, 3)])
    let allTrue = constantOperator(.boolean(true))
    let folded = try apply("BagOfAll", [allTrue, source])
    let expected = function([(.boolean(true), .number(5))])
    try assertValue(folded, expected)

    let identity = constantOperator(.number(1))
    let identityValue = try apply("BagOfAll", [identity, source])
    try assertValue(identityValue, function([(.number(1), .number(5))]))

    try assertValue(try apply("BagOfAll", [allTrue, emptyBag]), emptyBag)
  }

  func testIsABagRejectsNonBags() throws {
    let valid = bag([(1, 2)])
    let zero = function([(.number(1), .number(0))])
    let negative = function([(.number(1), .number(-1))])
    let nonInteger = function([(.number(1), .string(TlaString.get("many")))])
    try assertValue(try apply("IsABag", [valid]), .boolean(true))
    try assertValue(try apply("IsABag", [zero]), .boolean(false))
    try assertValue(try apply("IsABag", [negative]), .boolean(false))
    try assertValue(try apply("IsABag", [nonInteger]), .boolean(false))
    try assertValue(try apply("IsABag", [.number(1)]), .boolean(false))
    try assertValue(try apply("IsABag", [.boolean(true)]), .boolean(false))
  }

  func testBagInAndCopiesInValidateOnlyTheMatchedCount() throws {
    let odd = function([(.number(1), .string(TlaString.get("many")))])
    try assertValue(try apply("BagIn", [.number(2), odd]), .boolean(false))
    try assertValue(try apply("CopiesIn", [.number(2), odd]), .number(0))

    let bagInError = caught(try apply("BagIn", [.number(1), odd])) ?? ""
    XCTAssertTrue(bagInError.contains("The second argument of BagIn should be a bag"), bagInError)

    let copiesError = caught(try apply("CopiesIn", [.number(1), odd])) ?? ""
    XCTAssertTrue(
      copiesError.contains("The second argument of CopiesIn should be a bag"), copiesError)
  }

  func testWrongValueErrors() throws {
    let cardinalityError = caught(try apply("BagCardinality", [.number(1)])) ?? ""
    XCTAssertTrue(cardinalityError.contains("Applying BagCardinality"), cardinalityError)
    XCTAssertTrue(cardinalityError.contains("a function with a finite domain"), cardinalityError)

    let invalidBagError = caught(try apply("BagCardinality", [bag([(1, 0)])])) ?? ""
    XCTAssertTrue(invalidBagError.contains("Applying BagCardinality"), invalidBagError)
    XCTAssertTrue(invalidBagError.contains("a bag"), invalidBagError)

    let toSetError = caught(try apply("BagToSet", [.number(1)])) ?? ""
    XCTAssertTrue(toSetError.contains("Applying BagToSet"), toSetError)

    let fromSetError = caught(try apply("SetToBag", [.number(1)])) ?? ""
    XCTAssertTrue(fromSetError.contains("Applying BagToSet"), fromSetError)

    let subsetError = caught(try apply("\\sqsubseteq", [.number(1), bag([(1, 1)])])) ?? ""
    XCTAssertTrue(subsetError.contains("Applying \\sqsubseteq"), subsetError)
  }

  func testBagOperatorArgumentErrors() throws {
    let positive = bag([(1, 1)])
    let notABag = bag([(1, 0)])

    let cupError = caught(try apply("\\oplus", [notABag, positive])) ?? ""
    XCTAssertTrue(cupError.contains("The first argument of (+) should be a bag"), cupError)

    let cupSecondError = caught(try apply("\\oplus", [positive, .number(1)])) ?? ""
    XCTAssertTrue(
      cupSecondError.contains("The second argument of (+) should be a bag"), cupSecondError)

    let diffError = caught(try apply("\\ominus", [.number(1), positive])) ?? ""
    XCTAssertTrue(diffError.contains("The first argument of (-) should be a bag"), diffError)

    let diffSecondError = caught(try apply("\\ominus", [positive, .number(1)])) ?? ""
    XCTAssertTrue(
      diffSecondError.contains("The second argument of (-) should be a bag"), diffSecondError)

    let unionError =
      caught(
        try apply("BagUnion", [set([.number(1), .number(2)])])) ?? ""
    XCTAssertTrue(unionError.contains("Attempted to apply BagUnion"), unionError)

    let bagOfAllSecondError =
      caught(
        try apply("BagOfAll", [constantOperator(.boolean(true)), .number(1)])) ?? ""
    XCTAssertTrue(
      bagOfAllSecondError.contains(
        "The second argument of BagOfAll should be a function with a finite domain"),
      bagOfAllSecondError)

    let bagOfAllFirstError =
      caught(
        try apply("BagOfAll", [.number(1), positive])) ?? ""
    XCTAssertTrue(
      bagOfAllFirstError.contains("BagOfAll expects an operator as argument 1"), bagOfAllFirstError
    )
  }

  func testBagDiffValidatesCountsOnlyWhenKeysMatch() throws {
    let left = bag([(1, 1)])
    let unmatchedOddRight = function([(.number(2), .string(TlaString.get("many")))])
    try assertValue(try apply("\\ominus", [left, unmatchedOddRight]), left)

    let matchedOddRight = function([(.number(1), .string(TlaString.get("many")))])
    let error = caught(try apply("\\ominus", [left, matchedOddRight])) ?? ""
    XCTAssertTrue(error.contains("The second argument of (-) should be a bag"), error)
  }

  func testOverflowErrors() throws {
    let large = bag([(1, Int(Int32.max))])
    let one = bag([(1, 1)])
    let cupError = caught(try apply("\\oplus", [large, one])) ?? ""
    XCTAssertTrue(cupError.contains("Overflow when computing \(Int32.max)+1"), cupError)

    let cardinalityError =
      caught(
        try apply("BagCardinality", [bag([(1, Int(Int32.max)), (2, Int(Int32.max))])])) ?? ""
    XCTAssertTrue(cardinalityError.contains("Overflow when computing"), cardinalityError)

    let negative = bag([(1, Int(Int32.min))])
    let diffError = caught(try apply("\\ominus", [negative, one])) ?? ""
    XCTAssertTrue(diffError.contains("Overflow when computing \(Int32.min)-1"), diffError)
  }

  func testIsABagOfFunctionOverInfiniteSetReportsCardinalityError() throws {
    let source = """
      ---- MODULE BagsInfiniteFunction ----
      EXTENDS Bags, TLC, Naturals
      Test == IsABag([n \\in Nat |-> 1])
      ASSUME Test
      ====
      """
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "bags-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let specPath = dir.appendingPathComponent("BagsInfiniteFunction.tla").path
    let cfgPath = dir.appendingPathComponent("BagsInfiniteFunction.cfg").path
    try source.write(toFile: specPath, atomically: true, encoding: .utf8)
    try "".write(toFile: cfgPath, atomically: true, encoding: .utf8)
    let java = JavaProperties(systemProperties: OrderedMap(), libraries: [dir.path])
    let (result, output) = try captureStdout {
      try checkSpecs(["-config", cfgPath, specPath], java)
    }
    XCTAssertEqual(result, 10, output)
    XCTAssertTrue(
      output.contains("Attempted to compute the number of elements in the overridden value Nat."),
      output)
  }

  func testBuiltinsInstallOnTheBagsModuleOnly() throws {
    let names = [
      "EmptyBag", "IsABag", "BagCardinality", "BagIn", "CopiesIn", "\\oplus", "\\ominus",
      "BagUnion", "\\sqsubseteq", "BagOfAll", "BagToSet", "SetToBag",
    ]
    let installedNames = Set(bagsOperators.map(\.name))
    for name in names {
      XCTAssertTrue(installedNames.contains(name), "Missing \(name)")
    }
    let withBags = try createEnvironment(
      try parseConfig(""),
      EnvironmentOptions(
        source: .text("---- MODULE M ----\nEXTENDS Bags\n===="),
        print: { _ in },
        files: FileSystem()))
    for name in names {
      XCTAssertNotNil(
        withBags.environment.builtins.get(getRootKey(name, withBags.environment)),
        "Missing builtin \(name)")
    }
    let withoutBags = try createEnvironment(
      try parseConfig(""),
      EnvironmentOptions(
        source: .text("---- MODULE Other ----\nBagIn(a, b) == a = b\n===="),
        print: { _ in },
        files: FileSystem()))
    XCTAssertNil(
      withoutBags.environment.builtins.get(getRootKey("BagIn", withoutBags.environment)))
  }
}
