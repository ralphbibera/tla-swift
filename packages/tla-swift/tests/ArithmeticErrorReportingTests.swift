import Foundation
import XCTest

@testable import TLA

final class ArithmeticErrorReportingTests: XCTestCase {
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

  private func check(
    _ extends: String, _ body: String, config: String, status: Int, tool: Bool = false,
    maxSetSize: Int? = nil
  ) -> String {
    let source = """
      ---- MODULE M ----
      EXTENDS \(extends)
      \(body)
      ====
      """
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "arith-tests-\(UUID().uuidString)")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: dir) }
      let specPath = dir.appendingPathComponent("M.tla").path
      let cfgPath = dir.appendingPathComponent("M.cfg").path
      try source.write(toFile: specPath, atomically: true, encoding: .utf8)
      try config.write(toFile: cfgPath, atomically: true, encoding: .utf8)
      var args = ["-config", cfgPath]
      if tool { args.append("-tool") }
      if let maxSetSize { args += ["-maxSetSize", String(maxSetSize)] }
      args.append(specPath)
      let java = JavaProperties(systemProperties: OrderedMap(), libraries: [dir.path])
      let (result, output) = try captureStdout {
        try checkSpecs(args, java)
      }
      XCTAssertEqual(result, status, "\(body)\n\(output)")
      return output
    } catch {
      XCTFail("\(body): \(error)")
      return ""
    }
  }

  func testIntegersOverridesInheritedNaturalsOperators() {
    let output = check(
      "Integers", "ASSUME TRUE + 1 = 2", config: "", status: 10)
    XCTAssertTrue(output.contains("tlc2.module.Integers.Plus"), output)
    XCTAssertFalse(output.contains("tlc2.module.Naturals.Plus"), output)
  }

  func testNaturalsAndIntegersDivisionBothFloorAndOverflow() {
    _ = check("Naturals", #"ASSUME (0 - 1) \div 2 = 0 - 1"#, config: "", status: 0)
    let overflow = check(
      "Naturals", #"ASSUME (0 - 2147483647 - 1) \div (0 - 1) = 0 - 2147483647 - 1"#,
      config: "", status: 10)
    XCTAssertTrue(overflow.contains("Overflow when computing -2147483648 \\div -1"), overflow)
    _ = check("Integers", #"ASSUME (0 - 1) \div 2 = 0 - 1"#, config: "", status: 0)
  }

  func testInitialInvariantModuleErrorOmitsInitialState() {
    let output = check(
      "Integers",
      """
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      Inv == "a" >= 1
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 75, tool: true)
    XCTAssertTrue(output.contains("1000:1"), output)
    XCTAssertTrue(output.contains("2266:0"), output)
    XCTAssertFalse(output.contains("2102:1"), output)
  }

  func testInitialInvariantJavaOverrideReportsInitialState() {
    let output = check(
      "Integers",
      """
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      Inv == TRUE + 1 = 2
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 75, tool: true)
    XCTAssertTrue(output.contains("2102:1"), output)
    XCTAssertTrue(output.contains("While working on the initial state:"), output)
    XCTAssertTrue(output.contains("2154:0"), output)
    XCTAssertTrue(output.contains("tlc2.module.Integers.Plus"), output)
  }

  func testNextJavaOverrideWrapsUnexpectedException() {
    let output = check(
      "Integers",
      """
      VARIABLE x
      Init == x = 0
      Next == x' = 1 /\\ (TRUE + 1 = 2)
      """,
      config: "INIT Init\nNEXT Next", status: 75)
    XCTAssertTrue(output.contains("TLC threw an unexpected exception."), output)
    XCTAssertTrue(output.contains("The exception was a java.lang.RuntimeException"), output)
    XCTAssertTrue(output.contains("tlc2.module.Integers.Plus"), output)
  }

  func testNextModuleArgumentErrorReportsDirectly() {
    let output = check(
      "Integers",
      """
      VARIABLE x
      Init == x = 0
      Next == x' = 1 /\\ ("a" >= 1)
      """,
      config: "INIT Init\nNEXT Next", status: 255, tool: true)
    XCTAssertTrue(output.contains("2266:1"), output)
    XCTAssertFalse(output.contains("TLC threw an unexpected exception."), output)
  }

  func testNumeralAndDecimalAreRejectedAtStartup() {
    let big = check("Integers", "Test == 2147483648 = 0", config: "", status: 255)
    XCTAssertTrue(big.contains("TLC can't handle a number this big."), big)
    XCTAssertTrue(big.contains("2147483648"), big)
    let hex = check("Integers", #"Test == \hFFFFFFFF = 0"#, config: "", status: 255)
    XCTAssertTrue(hex.contains("TLC can't handle a number this big."), hex)
    XCTAssertTrue(hex.contains(#"\hFFFFFFFF"#), hex)
    let real = check("Integers", "Test == IF FALSE THEN 1.5 = 0 ELSE TRUE", config: "", status: 151)
    XCTAssertTrue(real.contains("TLC can't handle real numbers."), real)
    XCTAssertTrue(real.contains("1.5"), real)
  }

  func testCompareErrorDuringNextStateReplayExits75() {
    let output = check(
      "Integers, FiniteSets",
      """
      VARIABLE x
      Init == x = 0
      Test == Cardinality({Nat, STRING}) = 2
      Next == x' = 1 /\\ Test
      """,
      config: "INIT Init\nNEXT Next", status: 75)
    XCTAssertTrue(output.contains("Attempted to compare STRING with the value"), output)
  }

  func testEmptySetEqualityWithInfiniteSetReportsSetComparisonError() {
    let output = check("Integers", "ASSUME {} = Int", config: "", status: 10)
    XCTAssertTrue(
      output.contains("Attempted to check equality of the set {} with the value:"), output)
    XCTAssertTrue(output.contains("Int"), output)
  }

  func testLazyFunctionArityAndReducibleDomainErrors() {
    let arity = check(
      "Integers", "ASSUME [x, y \\in Nat |-> x + y][1, 2, 3] = 3", config: "", status: 10)
    XCTAssertTrue(arity.contains("does not match its formal parameter"), arity)
    let finiteArity = check(
      "Integers", "ASSUME [x, y \\in 1..2 |-> x + y][1, 2, 3] = 3", config: "", status: 10)
    XCTAssertTrue(finiteArity.contains("does not match its formal parameter"), finiteArity)
    let short = check(
      "Integers", "ASSUME [x, y \\in 1..2 |-> x + y][1] = 3", config: "", status: 10)
    XCTAssertTrue(short.contains("does not match its formal parameter"), short)
    let shortBadFirst = check(
      "Integers, TLC", "ASSUME ([x \\in {1}, y \\in {2} |-> x + y])[1 :> 2] = 3",
      config: "", status: 10)
    XCTAssertTrue(
      shortBadFirst.contains("the argument number 1 is:\n2\nwhich is not in the function's domain"),
      shortBadFirst)
    let eager = check(
      "Integers", "ASSUME DOMAIN [x \\in 1..2 |-> 1 \\div 0] = 1..2", config: "", status: 10)
    XCTAssertTrue(eager.contains("second argument of \\div is 0"), eager)
  }

  func testLazyLambdaApplicationKeepsDomainUnnormalized() {
    let output = check(
      "Integers, Bags", "ASSUME [x \\in {1, 2} |-> x][SetToBag({1})] = 1", config: "", status: 10)
    XCTAssertTrue(
      output.contains("Attempted to check equality of integer 1 with non-integer:"), output)
    XCTAssertTrue(output.contains("<<1>>"), output)
  }

  func testRecordSetFormattingChecksFieldsBeforeEmptiness() {
    let scalar = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      "ASSUME PrintT([f : (<<1, 2>>), g : (1)])", config: "", status: 10)
    XCTAssertTrue(
      scalar.contains("Attempted to compute the number of elements in the integer 1."), scalar)
    let mixed = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      #"ASSUME PrintT([f : ({}), g : ({1, "a"})])"#, config: "", status: 10)
    XCTAssertTrue(mixed.contains("Attempted to compare string \"a\" with non-string:\n1"), mixed)
  }

  func testProductFormattingUsesComponentSizesBeforeEnumeration() {
    let boolean = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      "ASSUME PrintT([f : (<<1, 2>>), g : (FALSE)])", config: "", status: 10)
    XCTAssertTrue(
      boolean.contains("Attempted to compute the number of elements in the boolean FALSE."), boolean
    )
    let empty = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      "ASSUME PrintT([f : ({}), g : (FALSE)])", config: "", status: 0)
    XCTAssertFalse(empty.contains("FALSE"), empty)
  }

  func testMixedSetNormalizesBeforeCompositeSetError() {
    let output = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      #"ASSUME PrintT(FALSE \ ({1, "a"}))"#, config: "", status: 10)
    XCTAssertTrue(output.contains("Attempted to compare string \"a\" with non-string:"), output)
  }

  func testFunctionApplicationComparesExtraTupleArguments() {
    let tuple = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      "ASSUME PrintT((SetToBag({1}))[<<1, 2>>])", config: "", status: 10)
    XCTAssertTrue(
      tuple.contains("Attempted to check equality of integer 1 with non-integer:"), tuple)
    let multi = check(
      "Integers, Sequences, FiniteSets, Bags, TLC",
      #"ASSUME PrintT(([x \in {1}, y \in {2} |-> x + y])[<<1, "a", {TRUE}>>])"#,
      config: "", status: 10)
    XCTAssertTrue(
      multi.contains("Attempted to check equality of integer 2 with non-integer:"), multi)
  }

  func testSetEmptinessNormalizesMixedSets() {
    let equality = check("Integers", #"ASSUME {} = {1, "a"}"#, config: "", status: 10)
    XCTAssertTrue(equality.contains("Attempted to compare string \"a\" with non-string:"), equality)
    let quantifier = check("Integers", #"ASSUME \E e \in {1, "a"} : TRUE"#, config: "", status: 10)
    XCTAssertTrue(
      quantifier.contains("Attempted to compare string \"a\" with non-string:"), quantifier)
  }

  func testNonEnumerableQuantifierBoundPrintsItsValue() {
    let output = check("Integers", "ASSUME \\E e \\in 1 : TRUE", config: "", status: 10)
    XCTAssertTrue(
      output.contains("TLC encountered a non-enumerable quantifier bound\n1.\n1"), output)
  }

  func testProductFormattingMatchesReferenceValidationOrder() {
    let extends = "Integers, Sequences, FiniteSets, Bags, TLC"
    let scalar = check(extends, #"ASSUME PrintT(1 \X Nat)"#, config: "", status: 10)
    XCTAssertTrue(
      scalar.contains("Attempted to compute the number of elements in the integer 1."), scalar)
    let trueFactor = check(extends, #"ASSUME PrintT(TRUE \X {})"#, config: "", status: 10)
    XCTAssertTrue(
      trueFactor.contains("Attempted to compute the number of elements in the boolean TRUE."),
      trueFactor)
    let emptyFirst = check(extends, #"ASSUME PrintT({} \X 5)"#, config: "", status: 0)
    XCTAssertTrue(emptyFirst.contains("\n{}\n"), emptyFirst)
    let mixed = check(extends, #"ASSUME PrintT(Nat \X {1, "a"})"#, config: "", status: 10)
    XCTAssertTrue(mixed.contains("Attempted to compare string \"a\" with non-string:\n1"), mixed)
    let bag = check(extends, "ASSUME PrintT(SetToBag({1}) \\X FALSE)", config: "", status: 10)
    XCTAssertTrue(
      bag.contains("Attempted to compute the number of elements in the boolean FALSE."), bag)
    let tuple = check(extends, "ASSUME PrintT(<<1, 2>> \\X {})", config: "", status: 10)
    XCTAssertTrue(tuple.contains("Shouldn't call isEmpty() on value <<1, 2>>"), tuple)
    let emptyTuple = check(extends, "ASSUME PrintT(<<>> \\X FALSE)", config: "", status: 10)
    XCTAssertTrue(emptyTuple.contains("Shouldn't call isEmpty() on value <<>>"), emptyTuple)
    let overflowFactor = check(
      extends, "ASSUME PrintT((SUBSET (1..40)) \\X {})", config: "", status: 10)
    XCTAssertTrue(
      overflowFactor.contains("Overflow when computing the number of elements in:\nSUBSET (1..40)"),
      overflowFactor)
    let largeUnexpanded = check(
      extends, "ASSUME PrintT((1..2000) \\X <<1, 2>>)", config: "", status: 0)
    XCTAssertTrue(largeUnexpanded.contains("\n(1..2000 \\X <<1, 2>>)\n"), largeUnexpanded)
    let emptyThenNested = check(
      extends, "ASSUME PrintT({} \\X [a: 2, b: {}])", config: "", status: 0)
    XCTAssertTrue(emptyThenNested.contains("\n{}\n"), emptyThenNested)
    let mixedSubset = check(
      extends, #"ASSUME PrintT({} \X SUBSET {1, "a"})"#, config: "", status: 10)
    XCTAssertTrue(
      mixedSubset.contains("Attempted to compare string \"a\" with non-string:\n1"), mixedSubset)
    let mixedSeq = check(
      extends, #"ASSUME PrintT(Seq({1, "a"}) \X {})"#, config: "", status: 10)
    XCTAssertTrue(
      mixedSeq.contains("Attempted to compare string \"a\" with non-string:\n1"), mixedSeq)
    let emptyDiffRecord = check(
      extends, #"ASSUME PrintT(ToString([n1: {}, n2: Nat \ {0}]))"#, config: "", status: 0)
    XCTAssertTrue(emptyDiffRecord.contains("\n\"{}\"\n"), emptyDiffRecord)
  }

  func testRecordSetFormattingMatchesReferenceValidationOrder() {
    let extends = "Integers, Sequences, FiniteSets, Bags, TLC"
    let emptyFirst = check(extends, "ASSUME PrintT([a: {}, b: 5])", config: "", status: 0)
    XCTAssertTrue(emptyFirst.contains("\n{}\n"), emptyFirst)
    let scalarFirst = check(extends, "ASSUME PrintT([a: 5, b: {}])", config: "", status: 10)
    XCTAssertTrue(
      scalarFirst.contains("Attempted to compute the number of elements in the integer 5."),
      scalarFirst)
  }

  func testProductSetFormattingChecksEmptinessBeforeEnumeration() {
    let output = check(
      "Integers, Bags, TLC", "ASSUME PrintT(SetToBag({1}) \\X {9})", config: "", status: 10)
    XCTAssertTrue(output.contains("Shouldn't call isEmpty() on value <<1>>"), output)
  }

  func testLargeIntervalDomainReportsRepresentableSize() {
    let output = check(
      "Integers, TLC", "ASSUME PrintT([x \\in (0 .. 2147483647) |-> 1])", config: "", status: 10)
    XCTAssertTrue(
      output.contains(
        "Size of interval value exceeds the maximum representable size (32bits): 0..2147483647."),
      output)
  }

  func testHugeIntervalFunctionAppliesFirstElement() {
    let output = check(
      "Integers, TLC",
      "ASSUME PrintT(DOMAIN [b \\in (21 .. 2147483647) |-> ([x \\in 1..2 |-> x])[b]])",
      config: "", status: 10)
    XCTAssertTrue(output.contains("In applying the function\n<<1, 2>>"), output)
  }

  func testCombineFunctionReportsFunctionConversionErrors() {
    let output = check(
      "Integers, TLC", "ASSUME PrintT(Nat @@ [x \\in Nat |-> x + 1])", config: "", status: 10)
    XCTAssertTrue(output.contains("CombineFcn"), output)
    XCTAssertTrue(output.contains("Attempted to compute the number of elements"), output)
  }

  func testSelectSequenceExpandsLazySetArguments() {
    let output = check(
      "Integers, Sequence, FiniteSets, TLC".replacingOccurrences(of: "Sequence", with: "Sequences"),
      "ASSUME PrintT(SelectSeq((UNION {<<3, 1, 2>>, {2, 1, 3}}), LAMBDA e : e > 0))",
      config: "", status: 10)
    XCTAssertTrue(output.contains("SelectSeq"), output)
    XCTAssertTrue(output.contains("Attempted to compare the set"), output)
  }

  func testQuantifierEvaluatesEveryBoundBeforeAnEmptyOne() {
    let output = check(
      "Integers",
      "ASSUME \\A x \\in {}, y \\in 1 \\div 0 .. 1 : TRUE",
      config: "", status: 10)
    XCTAssertTrue(output.contains("The second argument of \\div is 0."), output)
  }

  func testCombineFunctionsChecksMixedKeyTypes() {
    let output = check(
      "Integers, TLC",
      "ASSUME ((1 :> 2) @@ (\"a\" :> 3))[1] = 2",
      config: "", status: 10)
    XCTAssertTrue(output.contains("CombineFcn"), output)
    XCTAssertTrue(
      output.contains("Attempted to check equality of string \"a\" with non-string:"), output)
  }

  func testPrintTReportsFunctionDomainEnumerationError() {
    let output = check(
      "Integers, TLC",
      "ASSUME PrintT([x \\in UNION {1 .. 7, Nat \\ {}} |-> 1]) = TRUE",
      config: "", status: 10)
    XCTAssertTrue(output.contains("PrintT"), output)
    XCTAssertTrue(output.contains("Attempted to enumerate S \\ T when S:"), output)
  }

  func testCombineFunctionsRejectsANonFunctionFirstArgumentBeforeTheSecond() {
    let output = check(
      "Integers, TLC",
      "ASSUME PrintT(BOOLEAN @@ {1, \"a\"}) = TRUE",
      config: "", status: 10)
    XCTAssertTrue(output.contains("The first argument of @@ should be a function"), output)
  }

  func testCombineFunctionsNormalizesTheSetItRejects() {
    let output = check(
      "Integers, TLC", "ASSUME PrintT({1, \"a\"} @@ (1 :> 2)) = TRUE", config: "", status: 10)
    XCTAssertTrue(output.contains("CombineFcn"), output)
    XCTAssertTrue(output.contains("Attempted to compare string \"a\" with non-string:"), output)
  }

  func testMixedTypeSetComparisonNormalizesTheSet() {
    let output = check(
      "Integers", "ASSUME {1, \"a\"} = {1, \"a\"}", config: "", status: 10)
    XCTAssertTrue(output.contains("Attempted to compare string \"a\" with non-string:"), output)
  }

  func testViewFingerprintNormalizesTheStateFirst() {
    let output = check(
      "Naturals, TLC",
      """
      VARIABLE x
      V == x[1]
      Init == x = <<0, 0>>
      Next == x[1] = 0 /\\ x' = <<1, {{1}, Nat}>>
      """,
      config: "INIT Init\nNEXT Next\nVIEW V", status: 75)
    XCTAssertTrue(
      output.contains("Attempted to compare overridden value Nat with non-overridden value:"),
      output)
  }

  func testDeepNormalizeDescendsIntoFunctionSetsInState() {
    let output = check(
      "Integers, Sequences, FiniteSets, TLC",
      """
      VARIABLE x
      V == x[1]
      Init == x = <<0, 0>>
      Next == x[1] = 0 /\\ x' = <<1, [{1, "a"} -> {}]>>
      """,
      config: "INIT Init\nNEXT Next\nVIEW V", status: 75)
    XCTAssertTrue(output.contains("Attempted to compare string \"a\" with non-string:"), output)
  }

  func testIntervalSizeIsCheckedWhenComparingAndCheckingEmptiness() {
    let equal = check(
      "Integers", "ASSUME (0..2147483647) = (1..2)", config: "", status: 10)
    XCTAssertTrue(
      equal.contains("Size of interval value exceeds the maximum representable size"), equal)
    let quantified = check(
      "Integers", "ASSUME \\E p \\in (0..2147483647) \\X {1} : TRUE", config: "", status: 10)
    XCTAssertTrue(
      quantified.contains("Size of interval value exceeds the maximum representable size"),
      quantified)
  }

  func testProductEnumerationHonorsMaxSetSize() {
    let output = check(
      "Integers, FiniteSets",
      """
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Inv == \\A r \\in [a : 1..4, b : 1..4] : r.a > 0
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT Inv", status: 75, maxSetSize: 10)
    XCTAssertTrue(
      output.contains("Attempted to construct a set with too many elements (>10)."), output)
  }

  func testNonBooleanConstantAsInvariantFailsAtInitialState() {
    let output = check(
      "Integers",
      """
      VARIABLE x
      Init == x = 0
      Next == x' = 1
      I == 3
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT I", status: 75)
    XCTAssertTrue(output.contains("While working on the initial state:"), output)
    XCTAssertTrue(
      output.contains("TLC expected a boolean value, but did not find one. 3"), output)
    XCTAssertFalse(output.contains("is equal to 3"), output)
  }
}
