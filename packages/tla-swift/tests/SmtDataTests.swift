import XCTest
@testable import TLA

final class SmtDataTests: XCTestCase {
  private func makeState() -> SmtCollectState {
    SmtCollectState(
      encoding: SmtEncoding(),
      isCompact: false,
      recordFields: ["a$b": SmtRecordFields(suffix: "a$b", fields: ["a", "b"])],
      setTypes: [:], strings: [], stringSymbols: [], integers: [], integerSymbols: [],
      isFunConstr: false, isFunSet: false, isExcept: false, tuples: [], records: [],
      anonymous: [:])
  }

  func testStaticAndSpecialSymbols() throws {
    var state = makeState()
    let mem = try getSymbolSpec("Mem", &state)
    XCTAssertEqual(mem.declaration, "(declare-fun smt__TLA____Mem (Idv Idv) Bool)")
    XCTAssertEqual(mem.deps, ["SetExtTrigger"])
    XCTAssertEqual(mem.axioms.map(\.key), ["SetExt []"])
    XCTAssertEqual(
      mem.axioms[0].formula,
      "(forall ((x Idv) (y Idv)) (! (=> (forall ((z Idv)) (= (smt__TLA____Mem z x) (smt__TLA____Mem z y))) (= x y)) :pattern ((smt__TLA____SetExtTrigger x y))))")
    let choose = try getSymbolSpec("Choose", &state)
    XCTAssertEqual(choose.declaration, "; omitted declaration of 'TLA__Choose' (second-order)")
    XCTAssertEqual(choose.deps, [])
    XCTAssertEqual(choose.axioms.map(\.key), ["ChooseDef []"])

    let setEnum = try getSymbolSpec("SetEnum_1", &state)
    XCTAssertEqual(setEnum.declaration, "(declare-fun smt__TLA____SetEnum__1 (Idv) Idv)")
    XCTAssertEqual(setEnum.axioms.map(\.key), ["EnumDefIntro [1]", "EnumDefElim [1]"])

    let tuple = try getSymbolSpec("Tuple_2", &state)
    XCTAssertEqual(tuple.declaration, "(declare-fun smt__TLA____Tuple__2 (Idv Idv) Idv)")
    XCTAssertEqual(
      tuple.deps, ["FunIsafcn", "FunDom", "FunApp", "SetEnum_2", "Cast_Int", "Mem", "Seq", "Len"])
    let product = try getSymbolSpec("Product_2", &state)
    XCTAssertEqual(
      product.deps, ["Mem", "Tuple_2", "FunApp", "Cast_Int", "Proj_Int"])
    let setOf = try getSymbolSpec("SetOf_1", &state)
    XCTAssertEqual(setOf.deps, ["Mem", "IsSetOf"])
    XCTAssertEqual(
      setOf.axioms.map(\.key),
      ["SetOfIntro [1]", "SetOfElim [1]", "AssertIsSetOf [1]", "CompareSetOfTrigger []"])
  }

  func testLiteralAndRecordState() throws {
    var state = makeState()
    let str1 = try getSymbolSpec("StrLit_abc", &state)
    XCTAssertEqual(str1.declaration, "(declare-fun smt__TLA____StrLit__abc () Idv)")
    XCTAssertEqual(str1.axioms[0].key, "StrLitIsstr [\"abc\"]")
    let str2 = try getSymbolSpec("StrLit_a b", &state)
    XCTAssertEqual(str2.declaration, "(declare-fun smt__TLA____StrLit__aspace__b () Idv)")
    XCTAssertEqual(str2.axioms.map(\.key), [
      "StrLitIsstr [\"a b\"]", "StrLitDistinct [\"a b\",\"abc\"]",
    ])
    let int0 = try getSymbolSpec("IntLit_0", &state)
    XCTAssertEqual(int0.axioms.map(\.key), ["IntLitIsint [\"0n\"]", "IntLitZeroCmp [\"0n\"]"])
    let int5 = try getSymbolSpec("IntLit_5", &state)
    XCTAssertEqual(int5.axioms.map(\.key), [
      "IntLitIsint [\"5n\"]", "IntLitZeroCmp [\"5n\"]", "IntLitDistinct [\"0n\",\"5n\"]",
    ])
    _ = try getSymbolSpec("Tuple_2", &state)
    let trig = try getSymbolSpec("TrigEq_Set$Idv$", &state)
    XCTAssertEqual(trig.declaration, "(declare-fun smt__TLA____TrigEq__Setdollarsign__Idvdollarsign__ (Idv Idv) Bool)")
    XCTAssertEqual(trig.axioms.map(\.key), ["ExtTrigEqDef [[2,[1,0]]]", "ExtTrigEqTrigger [[1,0]]"])
    let record = try getSymbolSpec("Record_a$b", &state)
    XCTAssertEqual(
      record.deps,
      ["FunIsafcn", "FunDom", "FunApp", "SetEnum_2", "StrLit_a", "StrLit_b"])
    let recordSet = try getSymbolSpec("RecordSet_a$b", &state)
    XCTAssertEqual(
      recordSet.axioms.map(\.key), ["RecSetIntro [[\"a\",\"b\"]]", "RecSetElim [[\"a\",\"b\"]]"])
    let funSet = try getSymbolSpec("FunSet", &state)
    XCTAssertEqual(funSet.axioms.map(\.key), ["FunSetIntro []", "FunSetElim1 []", "FunSetElim2 []"])
    let funFcn = try getSymbolSpec("FunFcn", &state)
    XCTAssertEqual(funFcn.axioms.map(\.key), ["FunConstrIsafcn []", "FunTyping []"])
    XCTAssertEqual(state.strings, ["abc", "a b"])
    XCTAssertEqual(state.stringSymbols, [
      "smt__TLA____StrLit__abc", "smt__TLA____StrLit__aspace__b",
    ])
    XCTAssertEqual(state.integers, ["0", "5"])
    XCTAssertEqual(state.integerSymbols, [
      "smt__TLA____IntLit__0", "smt__TLA____IntLit__5",
    ])
    XCTAssertEqual(state.tuples, [2])
    XCTAssertEqual(state.records.count, 1)
    XCTAssertTrue(state.isFunConstr)
    XCTAssertTrue(state.isFunSet)
  }

  func testUntypedSpecsWhenNotArithmetic() throws {
    var state = makeState()
    state.encoding.isArithmetic = false
    let nat = try getSymbolSpec("NatSet", &state)
    XCTAssertEqual(nat.declaration, "(declare-fun smt__TLA____NatSet () Idv)")
    XCTAssertEqual(nat.deps, ["IntSet", "IntLit_0", "IntLteq"])
    XCTAssertEqual(nat.axioms.map(\.key), ["NatSetDef []"])
    let plus = try getSymbolSpec("IntPlus", &state)
    XCTAssertEqual(plus.axioms.map(\.key), ["IntPlusTyping []", "NatPlusTyping []"])
  }

  func testCompactAndExtensions() throws {
    var compact = makeState()
    compact.isCompact = true
    _ = try getSymbolSpec("StrLit_abc", &compact)
    let second = try getSymbolSpec("StrLit_a b", &compact)
    XCTAssertEqual(second.axioms.map(\.key), ["StrLitIsstr [\"a b\"]"])
    var noExt = makeState()
    noExt.encoding.isSetExtensional = false
    let mem = try getSymbolSpec("Mem", &noExt)
    XCTAssertEqual(mem.deps, [])
    XCTAssertTrue(mem.axioms.isEmpty)
    let setOf = try getSymbolSpec("SetOf_1", &noExt)
    XCTAssertEqual(setOf.deps, ["Mem"])
    XCTAssertEqual(setOf.axioms.map(\.key), ["SetOfIntro [1]", "SetOfElim [1]"])
    var unknown = makeState()
    XCTAssertThrowsError(try getSymbolSpec("DoesNotExist", &unknown))
  }
}
