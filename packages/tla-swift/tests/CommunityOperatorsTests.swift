import Foundation
import XCTest

@testable import TLA

final class CommunityOperatorsTests: XCTestCase {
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

  private func evaluate(_ expression: String, extends: String) -> (Int, String) {
    let modules = extends.contains("TLC") ? extends : "\(extends), TLC"
    let source = """
      ---- MODULE M ----
      EXTENDS \(modules)
      ASSUME PrintT(\(expression))
      ====
      """
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "community-tests-\(UUID().uuidString)")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: dir) }
      let specPath = dir.appendingPathComponent("M.tla").path
      let cfgPath = dir.appendingPathComponent("M.cfg").path
      try source.write(toFile: specPath, atomically: true, encoding: .utf8)
      try "".write(toFile: cfgPath, atomically: true, encoding: .utf8)
      let modulesDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("modules").path
      let overrides = OrderedSet([
        "Bitwise", "BagsExt", "CBOR", "CSV", "Combinatorics", "DyadicRationals",
        "FiniteSetsExt", "Functions", "Graphs", "GraphViz", "IOUtils", "Json",
        "SequencesExt", "Statistics", "SVG", "UndirectedGraphs", "VectorClocks",
      ])
      let java = JavaProperties(
        systemProperties: OrderedMap(), libraries: [dir.path, modulesDir],
        overriddenModules: overrides)
      return try captureStdout {
        try checkSpecs(["-config", cfgPath, specPath], java)
      }
    } catch {
      XCTFail("\(expression): \(error)")
      return (-1, "\(error)")
    }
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

  func testLazyKSubsetOperators() {
    let (symbolicStatus, symbolicOutput) = evaluate("kSubset(1, 1..64)", extends: "FiniteSetsExt")
    XCTAssertEqual(symbolicStatus, 0, symbolicOutput)
    XCTAssertTrue(
      symbolicOutput.contains("{s \\in SUBSET (1..64) : Cardinality(s) = 1}"), symbolicOutput)

    let (countStatus, countOutput) = evaluate(
      """
      <<Cardinality(kSubset(2, 1..100)),
        Cardinality(kSubset(15, 1..30)),
        IsFiniteSet(kSubset(2, Nat)),
        IsFiniteSet(kSubset(0, Nat)),
        <<{1, 2} \\in kSubset(2, Nat), {1, -2} \\in kSubset(2, Nat), {} \\in kSubset(0, Nat)>>,
        kSubset(2, 1..3) = {{1, 2}, {1, 3}, {2, 3}},
        kSubset(0, Nat) = kSubset(0, Int),
        SUBSET {} = kSubset(0, 1..3),
        kSubset(2, Nat) = kSubset(2, Nat),
        kSubset(2, Nat) = kSubset(3, Nat)>>
      """, extends: "FiniteSetsExt")
    XCTAssertEqual(countStatus, 0, countOutput)
    for expected in [
      "4950", "155117520", "FALSE", "TRUE",
      "<<TRUE, FALSE, TRUE>>", "TRUE", "TRUE", "TRUE", "TRUE", "FALSE",
    ] {
      XCTAssertTrue(countOutput.contains(expected), "Missing \(expected) in \(countOutput)")
    }

    let (setStatus, setOutput) = evaluate(
      """
      <<UNION kSubset(2, 1..4),
        kSubset(2, 1..3) \\cup kSubset(1, 1..3),
        kSubset(2, 1..3) \\ {{1, 2}},
        kSubset(2, 1..3) \\cap SUBSET {1, 2}>>
      """, extends: "FiniteSetsExt")
    XCTAssertEqual(setStatus, 0, setOutput)
    for expected in [
      "{1, 2, 3, 4}", "{{1}, {2}, {3}, {1, 2}, {1, 3}, {2, 3}}",
      "{{1, 3}, {2, 3}}", "{{1, 2}}",
    ] {
      XCTAssertTrue(setOutput.contains(expected), "Missing \(expected) in \(setOutput)")
    }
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
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules")
    let spec = try? createEnvironment(
      try parseConfig(""),
      EnvironmentOptions(
        source: .text("---- MODULE M ----\nEXTENDS IOUtils\n===="),
        loadModule: { name in
          let path = modulesDir.appendingPathComponent("\(name).tla").path
          return FileManager.default.fileExists(atPath: path)
            ? try? String(contentsOfFile: path, encoding: .utf8) : nil
        },
        overriddenModules: OrderedSet(["IOUtils"]),
        print: { _ in },
        files: FileSystem()))
    let env = spec?.environment
    XCTAssertNotNil(env.flatMap { $0.builtins.get(getRootKey("atoi", $0)) })
    XCTAssertNil(env.flatMap { $0.builtins.get(getRootKey("IOExec", $0)) })
  }

  func testMixedSetLiteralErrorsInsideBuiltinOverrides() {
    let (bagStatus, bagOutput) = evaluate(
      #"BagCardinality({1, "a"})"#, extends: "Bags")
    XCTAssertEqual(bagStatus, 10, bagOutput)
    XCTAssertTrue(
      bagOutput.contains(
        "public static tlc2.value.impl.IntValue tlc2.module.Bags.BagCardinality(tlc2.value.impl.Value)"
      )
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
