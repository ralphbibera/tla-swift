import XCTest

@testable import TLA

final class ProofPortAndContractsPortTests: XCTestCase {
  func testUnitsEncodingAndTlaStrings() {
    XCTAssertTrue(isTlaString("hello\tworld\n"))
    XCTAssertFalse(isTlaString("café"))
    XCTAssertFalse(isTlaString("\u{0000}"))
    XCTAssertEqual(getUnitsOf(""), "<<>>")
    let cache = UnitsCache()
    let encoded = getUnitsOf("abc", cache)
    XCTAssertEqual(encoded, getUnitsOf("abc", cache))
    XCTAssertFalse(encoded.isEmpty)
  }

  func testProofRecursionPrintOperator() throws {
    let parsed = try parse("---- MODULE M ----\nInc(x) == x + 1\n====\n", .tlc)
    let definition = try XCTUnwrap(parsed.units.first?.definition)
    let printed = try printOperator(definition)
    XCTAssertEqual(printed, "Inc(x) == x + 1")
  }

  func testProofSliceExtractsReachableDefinitions() throws {
    let module = SliceModule(
      name: "M",
      text: """
        ---- MODULE M ----
        CONSTANT N
        VARIABLE x
        Helper(v) == v
        Init == x = Helper(N)
        Unused == 42
        ====
        """)
    let slice = try getSlice(
      [module],
      SliceOptions(roots: ["Init"], isCut: { _ in false }, replaced: OrderedMap()))
    XCTAssertEqual(slice.constants, ["N"])
    XCTAssertEqual(slice.variables, ["x"])
    XCTAssertTrue(slice.defined.has("Init"))
    XCTAssertTrue(slice.defined.has("Helper"))
    XCTAssertFalse(slice.defined.has("Unused"))
  }

  func testRefinementTypesPreserveFields() {
    let spec = RefinementJsTlaSpec(
      name: "Spec", source: "", config: "", loadModule: { _ in nil })
    let compiled = CompiledAbstractRefinement(spec: spec, variables: ["x"], hasView: false)
    let refinement = ModelRefinement(name: "Impl", target: "Spec", spec: nil)
    XCTAssertEqual(compiled.variables, ["x"])
    XCTAssertFalse(compiled.hasView)
    XCTAssertEqual(refinement.name, "Impl")
    XCTAssertEqual(refinement.target, "Spec")
  }

  func testTlaNamesValidationAndFreshNames() throws {
    XCTAssertTrue(try isFieldName("count_1"))
    XCTAssertFalse(try isFieldName("THEOREM"))
    XCTAssertTrue(try isDefinitionName("myOp"))
    XCTAssertFalse(try isDefinitionName("Seq"))
    XCTAssertEqual(try getFreshName("a-b", 0), "a_b")
    XCTAssertEqual(try getFreshName("123", 2), "v123_2")
    let names = try createNames(OrderedSet(["x"]))
    XCTAssertNotEqual(names.getFresh("x"), "x")
  }

  func testProofValuesSimplificationAndFormatting() {
    let flag = getApplication("Flag", [])
    let other = getApplication("Other", [])
    XCTAssertEqual(getNot(TRUE).text, FALSE.text)
    XCTAssertEqual(getNot(FALSE).text, TRUE.text)
    XCTAssertEqual(getAnd(TRUE, flag).text, flag.text)
    XCTAssertEqual(getAnd(FALSE, flag).text, FALSE.text)
    XCTAssertEqual(getOr(TRUE, flag).text, TRUE.text)
    XCTAssertEqual(getOr(FALSE, flag).text, flag.text)
    XCTAssertEqual(getChoice(flag, other, other).text, other.text)
    XCTAssertEqual(getTuple([flag, other]).text, "<<Flag(), Other()>>")
    XCTAssertEqual(getLength(flag).text, "Len(Flag())")
    XCTAssertEqual(pad(0), "")
    XCTAssertEqual(pad(3), "   ")
    XCTAssertEqual(proofValuesFormatValue(getConditional(flag, other, FALSE), 0), "IF Flag() THEN Other() ELSE FALSE")
  }

  func testContractLanguageHelpers() {
    XCTAssertTrue(isContractTlaString("ok\n"))
    XCTAssertFalse(isContractTlaString("é"))
    XCTAssertEqual(contractCollapseWhitespace("a\t \n  b"), "a b")
    XCTAssertEqual(contractSplitNonWord("foo.bar-baz_1!"), ["foo", "bar", "baz_1", ""])
  }

  func testContractReplayValueEquality() {
    let counterexample = ContractCounterexample(owner: "step", text: "step() returns 1")
    let replay = ContractReplay(
      names: ["step"], skipped: [], states: 2, counterexample: counterexample, problem: nil)
    XCTAssertEqual(replay.names, ["step"])
    XCTAssertEqual(replay.counterexample, counterexample)
    XCTAssertNil(replay.problem)
  }
}
