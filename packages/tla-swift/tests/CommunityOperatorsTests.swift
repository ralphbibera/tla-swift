import XCTest

@testable import TLA

final class CommunityOperatorsTests: XCTestCase {
  private func evaluate(_ expression: String, extends: String) -> (Int32, String) {
    let modules = extends.contains("TLC") ? extends : "\(extends), TLC"
    let source = """
      ---- MODULE M ----
      EXTENDS \(modules)
      ASSUME PrintT(\(expression))
      ====
      """
    var output = ""
    let result = ModelChecker.run(
      module: "M", config: "", options: .init(), reporter: Reporter { output += $0 }
    ) { $0 == "M" ? source : nil }
    return (result, output)
  }

  func testBitwiseOperatorsUseJavaIntSemantics() {
    let (status, output) = evaluate(
      #"<<5 & 3, 5 | 2, 5 ^^ 3, Not(5), shiftR(8, 1)>>"#, extends: "Bitwise")
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("<<1, 7, 6, 2, 4>>"), output)
  }

  func testFiniteSetsExtOperators() {
    let (status, output) = evaluate(
      """
      <<Quantify(1..5, LAMBDA a : a % 2 = 1),
        FoldSet(LAMBDA a, b : a + b, 0, 1..4),
        kSubset(2, 1..4)>>
      """, extends: "FiniteSetsExt")
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(
      output.contains("<<3, 10, {{1, 2}, {1, 3}, {1, 4}, {2, 3}, {2, 4}, {3, 4}}>>"), output)
  }

  func testFunctionsOperators() {
    let (status, output) = evaluate(
      """
      <<IsInjective([q \\in 1..3 |-> q * 2]),
        AntiFunction([q \\in 1..3 |-> q * 2]),
        FoldFunction(LAMBDA a, b : a + b, 0, [q \\in 1..3 |-> q])>>
      """, extends: "Functions")
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(
      output.contains("<<TRUE, (2 :> 1 @@ 4 :> 2 @@ 6 :> 3), 6>>"), output)
  }

  func testUndirectedGraphOperators() {
    let (status, output) = evaluate(
      """
      LET G == [node |-> {1, 2, 3}, edge |-> {{1, 2}, {2, 3}}]
      IN <<AreConnectedIn(1, 3, G), ConnectedComponents(G), Cardinality(SimplePath(G))>>
      """, extends: "Integers, Sequences, FiniteSets, UndirectedGraphs")
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("<<TRUE, {{1, 2, 3}}, 9>>"), output)
  }

  func testIUtilsAtoiAndEnvironment() {
    let (status, output) = evaluate(
      #"<<atoi("-17"), atoi("+42"), IOEnv.PATH # "">>"#,
      extends: "IOUtils")
    XCTAssertEqual(status, 0, output)
    XCTAssertTrue(output.contains("<<-17, 42, TRUE>>"), output)
    let module = try? ModuleLoader { StandardModules.read($0) }.load("IOUtils")
    let definitions = module?.definitions.compactMap { $0.definition }
    XCTAssertNotNil(definitions?.first { $0.name == "atoi" }?.builtin)
    XCTAssertNil(definitions?.first { $0.name == "IOExec" }?.builtin)
  }

  func testMixedSetLiteralErrorsInsideBuiltinOverrides() {
    let (bagStatus, bagOutput) = evaluate(
      #"BagCardinality({1, "a"})"#, extends: "Bags")
    XCTAssertEqual(bagStatus, 10, bagOutput)
    XCTAssertTrue(
      bagOutput.contains(
        "public static tlc2.value.impl.IntValue tlc2.module.Bags.BagCardinality(tlc2.value.impl.Value)")
        && bagOutput.contains("Attempted to compare string \"a\" with non-string:"),
      bagOutput)
    let (appendStatus, appendOutput) = evaluate(
      #"Append({1, "a"}, 9)"#, extends: "Sequences")
    XCTAssertEqual(appendStatus, 10, appendOutput)
    XCTAssertTrue(
      appendOutput.contains("Attempted to compare string \"a\" with non-string:"), appendOutput)
  }

  func testBagsOperators() {
    let (status, output) = evaluate(
      """
      LET A == SetToBag({1, 2})
          B == SetToBag({2, 3})
      IN <<BagCardinality(A), A (+) B, A (-) SetToBag({1}),
           BagIn(2, A), CopiesIn(2, A), BagToSet(A),
           IsABag(A), A \\sqsubseteq A (+) B,
           BagUnion({A, B}), BagOfAll(LAMBDA x : x + 1, A)>>
      """, extends: "Integers, Sequences, FiniteSets, Bags, TLC")
    XCTAssertEqual(status, 0, output)
    for expected in [
      "<< 2,", "<<1, 2, 1>>", "(2 :> 1)", "TRUE", "1", "{1, 2}",
      "(2 :> 1 @@ 3 :> 1) >>",
    ] {
      XCTAssertTrue(output.contains(expected), "Missing \(expected) in \(output)")
    }
  }
}
