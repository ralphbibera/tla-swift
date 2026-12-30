import XCTest

@testable import TLA

final class SmtInstancesTests: XCTestCase {
  func testInstanceAxioms() {
    let setSt = getSetStAxioms("SetSt_1", ["a"], "(Mem x a)", "x")
    XCTAssertEqual(setSt.count, 1)
    XCTAssertEqual(
      setSt[0].formula,
      "(forall ((a Idv) (a Idv) (x Idv)) (! (= (smt__TLA____Mem x (SetSt_1 a a)) (and (smt__TLA____Mem x a) (Mem x a))) :pattern ((smt__TLA____Mem x (SetSt_1 a a))) :pattern ((smt__TLA____Mem x a) (SetSt_1 a a))))"
    )
    let setOf = getSetOfAxioms("SetOf_1", ["a"], "(x)", ["x"])
    XCTAssertEqual(setOf.map(\.key), ["SetOfIntro [1]", "SetOfElim [1]", "AssertIsSetOf [1]"])
    let choose = getChooseAxioms("Choose", ["a"], "(P x)", "x")
    XCTAssertEqual(
      choose[0].formula,
      "(forall ((a Idv) (x Idv)) (=> (P x) (P (Choose a))))")
    let key = getAxiomKey(axiom("FunTyping", [], nil))
    let withoutTyping = getFunctionAxioms("SetSt_1", ["a"], "(Mem x a)", "x", [])
    XCTAssertEqual(withoutTyping.count, 3)
    let withTyping = getFunctionAxioms("SetSt_1", ["a"], "(Mem x a)", "x", [key])
    XCTAssertEqual(withTyping.count, 4)
    XCTAssertEqual(withTyping[3].key, "FunTyping []")
    XCTAssertEqual(
      withTyping[3].formula,
      "(forall ((a Idv) (a Idv) (b Idv)) (! (=> (forall ((x Idv)) (=> (smt__TLA____Mem x a) (smt__TLA____Mem (Mem x a) b))) (smt__TLA____Mem (SetSt_1 a a) (smt__TLA____FunSet a b))) :pattern ((SetSt_1 a a) (smt__TLA____FunSet a b))))"
    )
    let select = getSelectSeqAxioms("SelectSeq", ["a"], "(P x)", "x", true)
    XCTAssertEqual(select.count, 5)
    XCTAssertEqual(
      select[2].formula,
      "(forall ((a Idv)) (= (SelectSeq smt__TLA____Tuple__0 a) smt__TLA____Tuple__0))")
  }
}
