import XCTest

@testable import TLA

final class SmtArithmeticTests: XCTestCase {
  func testUntypedSpecs() throws {
    let expectations: [(String, String, [String], [String])] = [
      (
        "NatSet", "(declare-fun smt__TLA____NatSet () Idv)", ["IntSet", "IntLit_0", "IntLteq"],
        ["NatSetDef []"]
      ),
      (
        "IntPlus", "(declare-fun smt__TLA____IntPlus (Idv Idv) Idv)", ["Mem", "IntSet", "NatSet"],
        ["IntPlusTyping []", "NatPlusTyping []"]
      ),
      (
        "IntTimes", "(declare-fun smt__TLA____IntTimes (Idv Idv) Idv)",
        ["Mem", "IntSet", "NatSet"], ["IntTimesTyping []", "NatTimesTyping []"]
      ),
      (
        "IntMinus", "(declare-fun smt__TLA____IntMinus (Idv Idv) Idv)", ["Mem", "IntSet"],
        ["IntMinusTyping []"]
      ),
      (
        "IntUminus", "(declare-fun smt__TLA____IntUminus (Idv) Idv)", ["Mem", "IntSet"],
        ["IntUminusTyping []"]
      ),
      (
        "IntQuotient", "(declare-fun smt__TLA____IntQuotient (Idv Idv) Idv)",
        ["Mem", "IntSet", "NatSet", "IntLit_0"], ["IntQuotientTyping []"]
      ),
      (
        "IntRemainder", "(declare-fun smt__TLA____IntRemainder (Idv Idv) Idv)",
        ["Mem", "IntSet", "NatSet", "IntLit_0", "IntLit_1", "IntRange", "IntMinus"],
        ["IntRemainderTyping []"]
      ),
      (
        "IntExp", "(declare-fun smt__TLA____IntExp (Idv Idv) Idv)",
        ["Mem", "IntSet", "IntLteq", "IntLit_0", "IntLit_1"], ["IntExpTyping []"]
      ),
      (
        "IntLteq", "(declare-fun smt__TLA____IntLteq (Idv Idv) Bool)", ["Mem", "IntSet"],
        ["LteqReflexive []", "LteqTransitive []", "LteqAntisym []"]
      ),
      (
        "Seq", "(declare-fun smt__TLA____Seq (Idv) Idv)",
        [
          "Mem", "Len", "FunIsafcn", "FunDom", "FunApp", "IntSet", "NatSet", "IntRange", "IntLteq",
          "IntLit_1",
        ], ["SeqSetIntro []", "SeqSetElim1 []", "SeqSetElim2 []"]
      ),
      (
        "Len", "(declare-fun smt__TLA____Len (Idv) Idv)",
        ["Mem", "FunDom", "IntRange", "NatSet", "IntLit_1"], ["SeqLenDef []"]
      ),
      (
        "Cat", "(declare-fun smt__TLA____Cat (Idv Idv) Idv)",
        ["Mem", "Seq", "Len", "FunApp", "IntSet", "NatSet", "IntPlus", "IntLteq", "IntLit_1"],
        ["SeqCatTyping []", "SeqCatLen []", "SeqCatApp1 []", "SeqCatApp2 []"]
      ),
      (
        "Append", "(declare-fun smt__TLA____Append (Idv Idv) Idv)",
        ["Mem", "Seq", "Len", "FunApp", "IntSet", "NatSet", "IntPlus", "IntLteq", "IntLit_1"],
        ["SeqAppendTyping []", "SeqAppendLen []", "SeqAppendApp1 []", "SeqAppendApp2 []"]
      ),
      (
        "Head", "(declare-fun smt__TLA____Head (Idv) Idv)", ["FunApp", "IntLit_1"],
        ["SeqHeadDef []"]
      ),
      (
        "Tail", "(declare-fun smt__TLA____Tail (Idv) Idv)",
        [
          "Mem", "Seq", "Len", "FunApp", "IntSet", "NatSet", "IntPlus", "IntLteq", "IntMinus",
          "IntLit_0", "IntLit_1",
        ], ["SeqTailTyping []", "SeqTailLen []", "SeqTailApp []"]
      ),
      (
        "SubSeq", "(declare-fun smt__TLA____SubSeq (Idv Idv Idv) Idv)",
        [
          "Mem", "Seq", "Len", "FunApp", "IntSet", "IntPlus", "IntMinus", "IntLteq", "IntLit_0",
          "IntLit_1",
        ], ["SeqSubseqTyping []", "SeqSubseqLen []", "SeqSubseqApp []"]
      ),
    ]
    for (name, declaration, deps, keys) in expectations {
      guard let spec = try getUntypedSpec(name) else { return XCTFail(name) }
      XCTAssertEqual(spec.declaration, declaration, name)
      XCTAssertEqual(spec.deps, deps, name)
      XCTAssertEqual(spec.axioms.map(\.key), keys, name)
    }
    XCTAssertNil(try getUntypedSpec("Other"))
  }

  func testFormulas() throws {
    XCTAssertEqual(
      try getUntypedSpec("NatSet")?.axioms[0].formula,
      "(forall ((x Idv)) (! (= (smt__TLA____Mem x smt__TLA____NatSet) (and (smt__TLA____Mem x smt__TLA____IntSet) (smt__TLA____IntLteq smt__TLA____IntLit__0 x))) :pattern ((smt__TLA____Mem x smt__TLA____NatSet))))"
    )
    let plus = try getUntypedSpec("IntPlus")?.axioms ?? []
    XCTAssertEqual(
      plus[0].formula,
      "(forall ((x Idv) (y Idv)) (! (=> (and (smt__TLA____Mem x smt__TLA____IntSet) (smt__TLA____Mem y smt__TLA____IntSet)) (smt__TLA____Mem (smt__TLA____IntPlus x y) smt__TLA____IntSet)) :pattern ((smt__TLA____IntPlus x y))))"
    )
    XCTAssertEqual(
      plus[1].formula,
      "(forall ((x Idv) (y Idv)) (! (=> (and (smt__TLA____Mem x smt__TLA____NatSet) (smt__TLA____Mem y smt__TLA____NatSet)) (smt__TLA____Mem (smt__TLA____IntPlus x y) smt__TLA____NatSet)) :pattern ((smt__TLA____IntPlus x y))))"
    )
    let seq = try getUntypedSpec("Seq")?.axioms ?? []
    XCTAssertEqual(seq[1].label, "SetSetElim1")
    XCTAssertEqual(seq[2].label, "SetSetElim2")
    XCTAssertEqual(
      seq[1].formula,
      "(forall ((a Idv) (s Idv)) (! (=> (smt__TLA____Mem s (smt__TLA____Seq a)) (and (smt__TLA____FunIsafcn s) (smt__TLA____Mem (smt__TLA____Len s) smt__TLA____NatSet) (= (smt__TLA____FunDom s) (smt__TLA____IntRange smt__TLA____IntLit__1 (smt__TLA____Len s))))) :pattern ((smt__TLA____Mem s (smt__TLA____Seq a)))))"
    )
  }
}
