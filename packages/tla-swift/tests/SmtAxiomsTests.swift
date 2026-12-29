import XCTest

@testable import TLA

final class SmtAxiomsTests: XCTestCase {
  func testTypingAndEnumerations() {
    let lteq = getTyping("IntLteq")
    XCTAssertEqual(lteq.key, "Typing [6]")
    XCTAssertEqual(lteq.label, "Typing TIntLteq")
    XCTAssertEqual(
      lteq.formula,
      "(forall ((x1 Int) (x2 Int)) (! (= (smt__TLA____IntLteq (smt__TLA____Cast__Int x1) (smt__TLA____Cast__Int x2)) (<= x1 x2)) :pattern ((smt__TLA____IntLteq (smt__TLA____Cast__Int x1) (smt__TLA____Cast__Int x2)))))"
    )
    let quotient = getTyping("IntQuotient")
    XCTAssertEqual(quotient.key, "Typing [4]")
    XCTAssertEqual(quotient.label, "Typing TIntQuotient")
    XCTAssertEqual(
      quotient.formula,
      "(forall ((x Int) (y Int)) (! (=> (> y 0) (= (smt__TLA____IntQuotient (smt__TLA____Cast__Int x) (smt__TLA____Cast__Int y)) (smt__TLA____Cast__Int (div x y)))) :pattern ((smt__TLA____IntQuotient (smt__TLA____Cast__Int x) (smt__TLA____Cast__Int y)))))"
    )
    let enum0 = getEnumeration(0)
    XCTAssertEqual(enum0.count, 1)
    XCTAssertEqual(enum0[0].key, "EnumDefElim [0]")
    XCTAssertEqual(
      enum0[0].formula,
      "(forall ((x Idv)) (! (not (smt__TLA____Mem x smt__TLA____SetEnum__0)) :pattern ((smt__TLA____Mem x smt__TLA____SetEnum__0))))"
    )
    let enum2 = getEnumeration(2)
    XCTAssertEqual(enum2.map(\.key), ["EnumDefIntro [2]", "EnumDefElim [2]"])
    XCTAssertEqual(
      enum2[0].formula,
      "(forall ((a1 Idv) (a2 Idv)) (! (and (smt__TLA____Mem a1 (smt__TLA____SetEnum__2 a1 a2)) (smt__TLA____Mem a2 (smt__TLA____SetEnum__2 a1 a2))) :pattern ((smt__TLA____SetEnum__2 a1 a2))))"
    )
    XCTAssertEqual(getNumeral(0, true), "(smt__TLA____Cast__Int 0)")
    XCTAssertEqual(getNumeral(3, false), "smt__TLA____IntLit__3")
    XCTAssertEqual(
      getIntegers(3, true),
      ["(smt__TLA____Cast__Int 1)", "(smt__TLA____Cast__Int 2)", "(smt__TLA____Cast__Int 3)"])
  }

  func testComponentSetsAndRecords() {
    let set = getComponentSet(
      "Product", [.number(2)], tla("Product_2"), tla("Tuple_2"), getIntegers(2, true), "t")
    XCTAssertEqual(set.map(\.key), ["ProductIntro [2]", "ProductElim [2]"])
    XCTAssertEqual(
      set[0].formula,
      "(forall ((s1 Idv) (s2 Idv) (x1 Idv) (x2 Idv)) (! (=> (and (smt__TLA____Mem x1 s1) (smt__TLA____Mem x2 s2)) (smt__TLA____Mem (smt__TLA____Tuple__2 x1 x2) (smt__TLA____Product__2 s1 s2))) :pattern ((smt__TLA____Tuple__2 x1 x2) (smt__TLA____Product__2 s1 s2))))"
    )
    let record = RecordFields(suffix: "a$b", fields: ["a", "b"])
    let axioms = getRecordAxioms(record, true)
    XCTAssertEqual(
      axioms.map(\.key),
      [
        "RecIsafcn [[\"a\",\"b\"]]", "RecDomDef [[\"a\",\"b\"]]", "RecAppDef [[\"a\",\"b\"]]",
        "RecExcept [[\"a\",\"b\"],1]", "RecExcept [[\"a\",\"b\"],2]",
      ])
    XCTAssertEqual(
      axioms[1].formula,
      "(forall ((x1 Idv) (x2 Idv)) (! (= (smt__TLA____FunDom (smt__TLA____Record__adollarsign__b x1 x2)) (smt__TLA____SetEnum__2 smt__TLA____StrLit__a smt__TLA____StrLit__b)) :pattern ((smt__TLA____Record__adollarsign__b x1 x2))))"
    )
  }
}
