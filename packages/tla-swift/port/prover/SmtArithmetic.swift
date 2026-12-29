/// tla-ts src/prover/smt/arithmetic.ts

private let zero = tla("IntLit_0")
private let one = tla("IntLit_1")
private let sequenceDeps = [
  "Mem", "Seq", "Len", "FunApp", "IntSet", "NatSet", "IntPlus", "IntLteq",
]

private func getTyping(_ name: String, _ op: String, _ set: String) -> Axiom {
  axiom(
    name, [],
    "(forall ((x Idv) (y Idv)) (! (=> (and (\(mem) x \(set)) (\(mem) y \(set))) (\(mem) (\(op) x y) \(set))) :pattern ((\(op) x y))))"
  )
}

func getUntypedSpec(_ name: String) throws -> SymbolSpec? {
  let symbol = tla(name)
  func fixed(
    _ arity: Int, _ deps: [String], _ axioms: [Axiom], _ sort: String = "Idv"
  ) -> SymbolSpec {
    SymbolSpec(declaration: declare(symbol, arity, sort), deps: deps, axioms: axioms)
  }
  switch name {
  case "NatSet":
    return fixed(
      0, ["IntSet", "IntLit_0", "IntLteq"],
      [
        axiom(
          "NatSetDef", [],
          "(forall ((x Idv)) (! (= (\(mem) x \(natSet)) (and (\(mem) x \(intSet)) (\(intLteq) \(zero) x))) :pattern ((\(mem) x \(natSet)))))"
        )
      ])
  case "IntPlus", "IntTimes":
    let typing = name == "IntPlus" ? "Plus" : "Times"
    return fixed(
      2, ["Mem", "IntSet", "NatSet"],
      [
        getTyping("Int\(typing)Typing", symbol, intSet),
        getTyping("Nat\(typing)Typing", symbol, natSet),
      ])
  case "IntMinus":
    return fixed(
      2, ["Mem", "IntSet"],
      [getTyping("IntMinusTyping", symbol, intSet)])
  case "IntUminus":
    return fixed(
      1, ["Mem", "IntSet"],
      [
        axiom(
          "IntUminusTyping", [],
          "(forall ((x Idv)) (! (=> (\(mem) x \(intSet)) (\(mem) (\(symbol) x) \(intSet))) :pattern ((\(symbol) x))))"
        )
      ])
  // Deviation from tlapm: its axioms put -1 \div 1 in Nat, and 1 % 0 in 0..-1.
  case "IntQuotient", "IntRemainder":
    let isQuotient = name == "IntQuotient"
    let value = "(\(symbol) x y)"
    let deps =
      isQuotient
      ? ["Mem", "IntSet", "NatSet", "IntLit_0"]
      : ["Mem", "IntSet", "NatSet", "IntLit_0", "IntLit_1", "IntRange", "IntMinus"]
    let body =
      isQuotient
      ? "(and (\(mem) \(value) \(intSet)) (=> (\(mem) x \(natSet)) (\(mem) \(value) \(natSet))))"
      : "(\(mem) \(value) (\(intRange) \(zero) (\(intMinus) y \(one))))"
    return fixed(
      2, deps,
      [
        axiom(
          "\(name)Typing", [],
          "(forall ((x Idv) (y Idv)) (! (=> (and (\(mem) x \(intSet)) (\(mem) y \(natSet)) (distinct y \(zero))) \(body)) :pattern (\(value))))"
        )
      ])
  case "IntExp":
    return fixed(
      2, ["Mem", "IntSet", "IntLteq", "IntLit_0", "IntLit_1"],
      [
        axiom(
          "IntExpTyping", [],
          "(forall ((x Idv) (y Idv)) (! (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(intLteq) \(zero) y) (or (distinct x \(zero)) (\(intLteq) \(one) y))) (\(mem) (\(symbol) x y) \(intSet))) :pattern ((\(symbol) x y))))"
        )
      ])
  case "IntLteq":
    return fixed(
      2, ["Mem", "IntSet"],
      [
        axiom(
          "LteqReflexive", [],
          "(forall ((x Idv)) (=> (\(mem) x \(intSet)) (\(intLteq) x x)))"),
        axiom(
          "LteqTransitive", [],
          "(forall ((x Idv) (y Idv) (z Idv)) (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(mem) z \(intSet)) (\(intLteq) x y) (\(intLteq) y z)) (\(intLteq) x z)))"
        ),
        axiom(
          "LteqAntisym", [],
          "(forall ((x Idv) (y Idv)) (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(intLteq) x y) (\(intLteq) y x)) (= x y)))"
        ),
      ], "Bool")
  // tlapm labels SeqSetElim1 and SeqSetElim2 SetSetElim1 and SetSetElim2.
  case "Seq":
    return fixed(
      1,
      [
        "Mem", "Len", "FunIsafcn", "FunDom", "FunApp", "IntSet", "NatSet", "IntRange", "IntLteq",
        "IntLit_1",
      ],
      [
        axiom(
          "SeqSetIntro", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(funIsafcn) s) (\(mem) (\(len) s) \(natSet)) (forall ((i Idv)) (= (\(mem) i (\(funDom) s)) (and (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(len) s))))) (forall ((i Idv)) (=> (and (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(len) s))) (\(mem) (\(funApp) s i) a)))) (\(mem) s (\(seq) a))) :pattern ((\(mem) s (\(seq) a)))))"
        ),
        axiom(
          "SeqSetElim1", [],
          "(forall ((a Idv) (s Idv)) (! (=> (\(mem) s (\(seq) a)) (and (\(funIsafcn) s) (\(mem) (\(len) s) \(natSet)) (= (\(funDom) s) (\(intRange) \(one) (\(len) s))))) :pattern ((\(mem) s (\(seq) a)))))",
          "SetSetElim1"),
        axiom(
          "SeqSetElim2", [],
          "(forall ((a Idv) (s Idv) (i Idv)) (! (=> (and (\(mem) s (\(seq) a)) (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(len) s))) (\(mem) (\(funApp) s i) a)) :pattern ((\(mem) s (\(seq) a)) (\(funApp) s i))))",
          "SetSetElim2"),
      ])
  case "Len":
    return fixed(
      1, ["Mem", "FunDom", "IntRange", "NatSet", "IntLit_1"],
      [
        axiom(
          "SeqLenDef", [],
          "(forall ((s Idv) (z Idv)) (=> (and (\(mem) z \(natSet)) (= (\(funDom) s) (\(intRange) \(one) z))) (= (\(len) s) z)))"
        )
      ])
  case "Cat":
    return fixed(
      2, sequenceDeps + ["IntLit_1"],
      [
        axiom(
          "SeqCatTyping", [],
          "(forall ((a Idv) (s Idv) (t Idv)) (! (=> (and (\(mem) s (\(seq) a)) (\(mem) t (\(seq) a))) (\(mem) (\(cat) s t) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(cat) s t)) :pattern ((\(mem) t (\(seq) a)) (\(cat) s t))))"
        ),
        axiom(
          "SeqCatLen", [],
          "(forall ((s Idv) (t Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet))) (= (\(len) (\(cat) s t)) (\(intPlus) (\(len) s) (\(len) t)))) :pattern ((\(cat) s t))))"
        ),
        axiom(
          "SeqCatApp1", [],
          "(forall ((s Idv) (t Idv) (i Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet)) (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(len) s))) (= (\(funApp) (\(cat) s t) i) (\(funApp) s i))) :pattern ((\(funApp) (\(cat) s t) i)) :pattern ((\(cat) s t) (\(funApp) s i))))"
        ),
        axiom(
          "SeqCatApp2", [],
          "(forall ((s Idv) (t Idv) (i Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet)) (\(mem) i \(intSet)) (\(intLteq) i (\(intPlus) (\(len) s) (\(len) t))) (\(intLteq) (\(len) s) i) (distinct (\(len) s) i)) (= (\(funApp) (\(cat) s t) i) (\(funApp) t (\(intMinus) i (\(len) s))))) :pattern ((\(funApp) (\(cat) s t) i))))"
        ),
      ])
  case "Append":
    return fixed(
      2, sequenceDeps + ["IntLit_1"],
      [
        axiom(
          "SeqAppendTyping", [],
          "(forall ((a Idv) (s Idv) (x Idv)) (! (=> (and (\(mem) s (\(seq) a)) (\(mem) x a)) (\(mem) (\(append) s x) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(append) s x))))"
        ),
        axiom(
          "SeqAppendLen", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(mem) (\(len) s) \(natSet)) (= (\(len) (\(append) s x)) (\(intPlus) (\(len) s) \(one)))) :pattern ((\(append) s x))))"
        ),
        axiom(
          "SeqAppendApp1", [],
          "(forall ((s Idv) (x Idv) (i Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(len) s))) (= (\(funApp) (\(append) s x) i) (\(funApp) s i))) :pattern ((\(funApp) (\(append) s x) i)) :pattern ((\(append) s x) (\(funApp) s i))))"
        ),
        axiom(
          "SeqAppendApp2", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(mem) (\(len) s) \(natSet)) (= (\(funApp) (\(append) s x) (\(intPlus) (\(len) s) \(one))) x)) :pattern ((\(append) s x))))"
        ),
      ])
  case "Head":
    return fixed(
      1, ["FunApp", "IntLit_1"],
      [
        axiom(
          "SeqHeadDef", [],
          "(forall ((s Idv)) (! (= (\(head) s) (\(funApp) s \(one))) :pattern ((\(head) s))))")
      ])
  case "Tail":
    return fixed(
      1, sequenceDeps + ["IntMinus", "IntLit_0", "IntLit_1"],
      [
        axiom(
          "SeqTailTyping", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(mem) s (\(seq) a)) (distinct (\(len) s) \(zero))) (\(mem) (\(tail) s) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(tail) s))))"
        ),
        axiom(
          "SeqTailLen", [],
          "(forall ((s Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (distinct (\(len) s) \(zero))) (= (\(len) (\(tail) s)) (\(intMinus) (\(len) s) \(one)))) :pattern ((\(tail) s))))"
        ),
        axiom(
          "SeqTailApp", [],
          "(forall ((s Idv) (i Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (distinct (\(len) s) \(zero)) (\(mem) i \(intSet)) (\(intLteq) \(one) i) (\(intLteq) i (\(intMinus) (\(len) s) \(one)))) (= (\(funApp) (\(tail) s) i) (\(funApp) s (\(intPlus) i \(one))))) :pattern ((\(funApp) (\(tail) s) i))))"
        ),
      ])
  case "SubSeq":
    return fixed(
      3,
      [
        "Mem", "Seq", "Len", "FunApp", "IntSet", "IntPlus", "IntMinus", "IntLteq", "IntLit_0",
        "IntLit_1",
      ],
      [
        axiom(
          "SeqSubseqTyping", [],
          "(forall ((a Idv) (s Idv) (x Idv) (y Idv)) (! (=> (or (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(intLteq) y x) (distinct y x)) (and (\(mem) s (\(seq) a)) (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(intLteq) \(one) x) (\(intLteq) y (\(len) s)))) (\(mem) (\(subSeq) s x y) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(subSeq) s x y))))"
        ),
        axiom(
          "SeqSubseqLen", [],
          "(forall ((s Idv) (x Idv) (y Idv)) (! (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet))) (and (=> (\(intLteq) x (\(intPlus) y \(one))) (= (\(len) (\(subSeq) s x y)) (\(intMinus) (\(intPlus) y \(one)) x))) (=> (not (\(intLteq) x (\(intPlus) y \(one)))) (= (\(len) (\(subSeq) s x y)) \(zero))))) :pattern ((\(subSeq) s x y))))"
        ),
        axiom(
          "SeqSubseqApp", [],
          "(forall ((s Idv) (x Idv) (y Idv) (z Idv)) (! (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(mem) z \(intSet)) (\(intLteq) \(one) x) (\(intLteq) \(one) z) (\(intLteq) z (\(intMinus) (\(intPlus) y \(one)) x))) (= (\(funApp) (\(subSeq) s x y) z) (\(funApp) s (\(intMinus) (\(intPlus) z x) \(one))))) :pattern ((\(funApp) (\(subSeq) s x y) z))))"
        ),
      ])
  default:
    return nil
  }
}
