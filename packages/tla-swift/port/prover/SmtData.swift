/// tla-ts src/prover/smt/data.ts

private let setOfIdv = Type.set(.idv)

struct SymbolSpec {
  var declaration: String?
  var deps: [String]
  var axioms: [Axiom]
}

final class CollectState {
  var encoding: SmtEncoding
  var isCompact: Bool
  let recordFields: OrderedMap<String, RecordFields>
  let setTypes: OrderedMap<String, Type>
  var strings: [String]
  var stringSymbols: [String]
  var integers: [String]
  var integerSymbols: [String]
  var isFunConstr: Bool
  var isFunSet: Bool
  var isExcept: Bool
  var tuples: [Int]
  var records: [RecordFields]
  let anonymous: OrderedMap<String, Int>

  init(_ encoding: SmtEncoding, _ isCompact: Bool, _ encoder: SmtEncoder) {
    self.encoding = encoding
    self.isCompact = isCompact
    recordFields = encoder.recordFields
    setTypes = encoder.setTypes
    strings = []
    stringSymbols = []
    integers = []
    integerSymbols = []
    isFunConstr = false
    isFunSet = false
    isExcept = false
    tuples = []
    records = []
    anonymous = encoder.anonymous
  }
}

private func getOmittedDeclaration(_ name: String) -> String {
  "; omitted declaration of 'TLA__\(name)' (second-order)"
}

private func getLiteralNames(_ count: Int) -> [String] {
  (0..<count).map { "IntLit_\($0 + 1)" }
}

private let sequenceDeps = ["Mem", "Seq", "Len", "FunApp", "NatSet", "Cast_Int", "Proj_Int"]
private let intExp = tla("IntExp")
private let subSeqRange = "(\(subSeq) s (\(castInt) x) (\(castInt) y))"

private func createSpec(_ declaration: String?, _ deps: [String], _ axioms: [Axiom]) -> SymbolSpec {
  SymbolSpec(declaration: declaration, deps: deps, axioms: axioms)
}

private func declareSpec(
  _ name: String, _ arity: Int, _ deps: [String], _ axioms: [Axiom], _ sort: String = "Idv"
) -> SymbolSpec {
  createSpec(declare(tla(name), arity, sort), deps, axioms)
}

private func getSetOperationDef(_ name: String, _ condition: String) -> Axiom {
  axiom(
    "\(name)Def", [],
    "(forall ((a Idv) (b Idv) (x Idv)) (! (= (\(mem) x (\(tla(name)) a b)) \(condition)) :pattern ((\(mem) x (\(tla(name)) a b))) :pattern ((\(mem) x a) (\(tla(name)) a b)) :pattern ((\(mem) x b) (\(tla(name)) a b))))"
  )
}

private func buildStaticSpecs() -> [String: SymbolSpec] {
  var specs: [String: SymbolSpec] = [:]
  func add(_ name: String, _ spec: SymbolSpec) { specs[name] = spec }
  add(
    "IntExp",
    declareSpec(
      "IntExp", 2,
      ["Mem", "IntSet", "Cast_Int", "TIntLteq", "TIntLit_0", "TIntLit_1"],
      [
        axiom(
          "IntExpTyping", [],
          "(forall ((x Idv) (y Idv)) (! (=> (and (\(mem) x \(intSet)) (\(mem) y \(intSet)) (\(intLteq) (\(castInt) 0) y) (or (distinct x (\(castInt) 0)) (\(intLteq) (\(castInt) 1) y))) (\(mem) (\(intExp) x y) \(intSet))) :pattern ((\(intExp) x y))))"
        )
      ]))
  add("Choose", createSpec(getOmittedDeclaration("Choose"), [], [axiom("ChooseDef", [], nil)]))
  add(
    "SubsetEq",
    declareSpec(
      "SubsetEq", 2, ["Mem"],
      [
        axiom(
          "SubsetEqIntro", [],
          "(forall ((x Idv) (y Idv)) (! (=> (forall ((z Idv)) (=> (\(mem) z x) (\(mem) z y))) (\(subsetEq) x y)) :pattern ((\(subsetEq) x y))))"
        ),
        axiom(
          "SubsetEqElim", [],
          "(forall ((x Idv) (y Idv) (z Idv)) (! (=> (and (\(subsetEq) x y) (\(mem) z x)) (\(mem) z y)) :pattern ((\(subsetEq) x y) (\(mem) z x))))"
        ),
      ], "Bool"))
  add(
    "Union",
    declareSpec(
      "Union", 1, ["Mem"],
      [
        axiom(
          "UnionIntro", [],
          "(forall ((a Idv) (x Idv) (y Idv)) (! (=> (and (\(mem) y a) (\(mem) x y)) (\(mem) x (\(union) a))) :pattern ((\(mem) y a) (\(mem) x (\(union) a))) :pattern ((\(mem) x y) (\(mem) x (\(union) a))) :pattern ((\(mem) y a) (\(mem) x y) (\(union) a))))"
        ),
        axiom(
          "UnionElim", [],
          "(forall ((a Idv) (x Idv)) (! (=> (\(mem) x (\(union) a)) (exists ((y Idv)) (and (\(mem) y a) (\(mem) x y)))) :pattern ((\(mem) x (\(union) a)))))"
        ),
      ]))
  add(
    "Subset",
    declareSpec(
      "Subset", 1, ["Mem", "SubsetEq"],
      [
        axiom(
          "SubsetDefAlt", [],
          "(forall ((a Idv) (x Idv)) (! (= (\(mem) x (\(subset) a)) (\(subsetEq) x a)) :pattern ((\(mem) x (\(subset) a))) :pattern ((\(subsetEq) x a) (\(subset) a))))"
        )
      ]))
  add(
    "Cup",
    declareSpec("Cup", 2, ["Mem"], [getSetOperationDef("Cup", "(or (\(mem) x a) (\(mem) x b))")]))
  add(
    "SetMinus",
    declareSpec(
      "SetMinus", 2, ["Mem"],
      [getSetOperationDef("SetMinus", "(and (\(mem) x a) (not (\(mem) x b)))")]))
  add(
    "NatSet",
    declareSpec(
      "NatSet", 0, ["IntSet", "TIntLit_0", "Cast_Int", "IntLteq"],
      [
        axiom(
          "NatSetDef", [],
          "(forall ((x Idv)) (! (= (\(mem) x \(natSet)) (and (\(mem) x \(intSet)) (\(intLteq) (\(castInt) 0) x))) :pattern ((\(mem) x \(natSet)))))"
        )
      ]))
  add(
    "IntRange",
    declareSpec(
      "IntRange", 2, ["Mem", "IntSet", "IntLteq"],
      [
        axiom(
          "IntRangeDef", [],
          "(forall ((a Idv) (b Idv) (x Idv)) (! (= (\(mem) x (\(intRange) a b)) (and (\(mem) x \(intSet)) (\(intLteq) a x) (\(intLteq) x b))) :pattern ((\(mem) x (\(intRange) a b)))))"
        )
      ]))
  add(
    "FunIsafcn",
    declareSpec(
      "FunIsafcn", 1, ["Mem", "FunDom", "FunFcn", "FunApp"],
      [
        axiom(
          "FunExt", [],
          "(forall ((f Idv) (g Idv)) (! (=> (and (\(funIsafcn) f) (\(funIsafcn) g) (= (\(funDom) f) (\(funDom) g)) (forall ((x Idv)) (=> (\(mem) x (\(funDom) f)) (= (\(funApp) f x) (\(funApp) g x))))) (= f g)) :pattern ((\(funIsafcn) f) (\(funIsafcn) g))))"
        )
      ], "Bool"))
  add("FunDom", declareSpec("FunDom", 1, ["FunFcn"], [axiom("FunDomDef", [], nil)]))
  add("FunApp", declareSpec("FunApp", 2, ["Mem", "FunFcn"], [axiom("FunAppDef", [], nil)]))
  // tlapm labels SeqSetElim1 and SeqSetElim2 SetSetElim1 and SetSetElim2.
  add(
    "Seq",
    declareSpec(
      "Seq", 1,
      [
        "Mem", "Len", "FunIsafcn", "FunDom", "FunApp", "IntSet", "NatSet", "IntRange", "Cast_Int",
        "Proj_Int",
      ],
      [
        axiom(
          "SeqSetIntro", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(funIsafcn) s) (>= (\(projInt) (\(len) s)) 0) (forall ((i Idv)) (= (\(mem) i (\(funDom) s)) (and (\(mem) i \(intSet)) (<= 1 (\(projInt) i)) (<= (\(projInt) i) (\(projInt) (\(len) s)))))) (forall ((i Int)) (=> (and (<= 1 i) (<= i (\(projInt) (\(len) s)))) (\(mem) (\(funApp) s (\(castInt) i)) a)))) (\(mem) s (\(seq) a))) :pattern ((\(mem) s (\(seq) a)))))"
        ),
        axiom(
          "SeqSetElim1", [],
          "(forall ((a Idv) (s Idv)) (! (=> (\(mem) s (\(seq) a)) (and (\(funIsafcn) s) (\(mem) (\(len) s) \(natSet)) (= (\(funDom) s) (\(intRange) (\(castInt) 1) (\(len) s))))) :pattern ((\(mem) s (\(seq) a)))))",
          "SetSetElim1"),
        axiom(
          "SeqSetElim2", [],
          "(forall ((a Idv) (s Idv) (i Int)) (! (=> (and (\(mem) s (\(seq) a)) (<= 1 i) (<= i (\(projInt) (\(len) s)))) (\(mem) (\(funApp) s (\(castInt) i)) a)) :pattern ((\(mem) s (\(seq) a)) (\(funApp) s (\(castInt) i)))))",
          "SetSetElim2"),
      ]))
  add(
    "Len",
    declareSpec(
      "Len", 1, ["FunDom", "IntRange", "Cast_Int"],
      [
        axiom(
          "SeqLenDef", [],
          "(forall ((s Idv) (z Int)) (=> (and (>= z 0) (= (\(funDom) s) (\(intRange) (\(castInt) 1) (\(castInt) z)))) (= (\(len) s) (\(castInt) z))))"
        )
      ]))
  add("BSeq", declareSpec("BSeq", 1, [], []))
  add(
    "Cat",
    declareSpec(
      "Cat", 2, sequenceDeps,
      [
        axiom(
          "SeqCatTyping", [],
          "(forall ((a Idv) (s Idv) (t Idv)) (! (=> (and (\(mem) s (\(seq) a)) (\(mem) t (\(seq) a))) (\(mem) (\(cat) s t) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(cat) s t)) :pattern ((\(mem) t (\(seq) a)) (\(cat) s t))))"
        ),
        axiom(
          "SeqCatLen", [],
          "(forall ((s Idv) (t Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet))) (= (\(len) (\(cat) s t)) (\(castInt) (+ (\(projInt) (\(len) s)) (\(projInt) (\(len) t)))))) :pattern ((\(cat) s t))))"
        ),
        axiom(
          "SeqCatApp1", [],
          "(forall ((s Idv) (t Idv) (i Int)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet)) (<= 1 i) (<= i (\(projInt) (\(len) s)))) (= (\(funApp) (\(cat) s t) (\(castInt) i)) (\(funApp) s (\(castInt) i)))) :pattern ((\(funApp) (\(cat) s t) (\(castInt) i))) :pattern ((\(cat) s t) (\(funApp) s (\(castInt) i)))))"
        ),
        axiom(
          "SeqCatApp2", [],
          "(forall ((s Idv) (t Idv) (i Int)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (\(mem) (\(len) t) \(natSet)) (<= i (+ (\(projInt) (\(len) s)) (\(projInt) (\(len) t)))) (< (\(projInt) (\(len) s)) i)) (= (\(funApp) (\(cat) s t) (\(castInt) i)) (\(funApp) t (\(castInt) (- i (\(projInt) (\(len) s))))))) :pattern ((\(funApp) (\(cat) s t) (\(castInt) i)))))"
        ),
      ]))
  add(
    "Append",
    declareSpec(
      "Append", 2, sequenceDeps,
      [
        axiom(
          "SeqAppendTyping", [],
          "(forall ((a Idv) (s Idv) (x Idv)) (! (=> (and (\(mem) s (\(seq) a)) (\(mem) x a)) (\(mem) (\(append) s x) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(append) s x))))"
        ),
        axiom(
          "SeqAppendLen", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(mem) (\(len) s) \(natSet)) (= (\(len) (\(append) s x)) (\(castInt) (+ (\(projInt) (\(len) s)) 1)))) :pattern ((\(append) s x))))"
        ),
        axiom(
          "SeqAppendApp1", [],
          "(forall ((s Idv) (x Idv) (i Int)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (<= 1 i) (<= i (\(projInt) (\(len) s)))) (= (\(funApp) (\(append) s x) (\(castInt) i)) (\(funApp) s (\(castInt) i)))) :pattern ((\(funApp) (\(append) s x) (\(castInt) i))) :pattern ((\(append) s x) (\(funApp) s (\(castInt) i)))))"
        ),
        axiom(
          "SeqAppendApp2", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(mem) (\(len) s) \(natSet)) (= (\(funApp) (\(append) s x) (\(castInt) (+ (\(projInt) (\(len) s)) 1))) x)) :pattern ((\(append) s x))))"
        ),
      ]))
  add(
    "Head",
    declareSpec(
      "Head", 1, ["FunApp", "Cast_Int"],
      [
        axiom(
          "SeqHeadDef", [],
          "(forall ((s Idv)) (! (= (\(head) s) (\(funApp) s (\(castInt) 1))) :pattern ((\(head) s))))"
        )
      ]))
  add(
    "Tail",
    declareSpec(
      "Tail", 1, sequenceDeps,
      [
        axiom(
          "SeqTailTyping", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(mem) s (\(seq) a)) (distinct (\(projInt) (\(len) s)) 0)) (\(mem) (\(tail) s) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) (\(tail) s))))"
        ),
        axiom(
          "SeqTailLen", [],
          "(forall ((s Idv)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (distinct (\(projInt) (\(len) s)) 0)) (= (\(len) (\(tail) s)) (\(castInt) (- (\(projInt) (\(len) s)) 1)))) :pattern ((\(tail) s))))"
        ),
        axiom(
          "SeqTailApp", [],
          "(forall ((s Idv) (i Int)) (! (=> (and (\(mem) (\(len) s) \(natSet)) (distinct (\(projInt) (\(len) s)) 0) (<= 1 i) (<= i (- (\(projInt) (\(len) s)) 1))) (= (\(funApp) (\(tail) s) (\(castInt) i)) (\(funApp) s (\(castInt) (+ i 1))))) :pattern ((\(funApp) (\(tail) s) (\(castInt) i)))))"
        ),
      ]))
  add(
    "SubSeq",
    declareSpec(
      "SubSeq", 3, ["Mem", "Seq", "Len", "FunApp", "IntSet", "Cast_Int", "Proj_Int"],
      [
        axiom(
          "SeqSubseqTyping", [],
          "(forall ((a Idv) (s Idv) (x Int) (y Int)) (! (=> (or (< y x) (and (\(mem) s (\(seq) a)) (<= 1 x) (<= y (\(projInt) (\(len) s))))) (\(mem) \(subSeqRange) (\(seq) a))) :pattern ((\(mem) s (\(seq) a)) \(subSeqRange))))"
        ),
        axiom(
          "SeqSubseqLen", [],
          "(forall ((s Idv) (x Int) (y Int)) (! (and (=> (<= x (+ y 1)) (= (\(len) \(subSeqRange)) (\(castInt) (- (+ y 1) x)))) (=> (> x (+ y 1)) (= (\(len) \(subSeqRange)) (\(castInt) 0)))) :pattern (\(subSeqRange))))"
        ),
        axiom(
          "SeqSubseqApp", [],
          "(forall ((s Idv) (x Int) (y Int) (z Int)) (! (=> (and (<= 1 x) (<= 1 z) (<= z (- (+ y 1) x))) (= (\(funApp) \(subSeqRange) (\(castInt) z)) (\(funApp) s (\(castInt) (- (+ z x) 1))))) :pattern ((\(funApp) \(subSeqRange) (\(castInt) z)))))"
        ),
      ]))
  add(
    "Cast_Int",
    createSpec(
      declare(tla("Cast_Int"), 1, "Idv", "Int"), ["Mem", "IntSet", "Proj_Int"],
      [
        axiom(
          "CastInjAlt", [.string("Int")],
          "(forall ((x Int)) (! (= x (\(projInt) (\(castInt) x))) :pattern ((\(castInt) x))))"),
        axiom(
          "TypeGuardIntro", [.string("Int")],
          "(forall ((z Int)) (! (\(mem) (\(castInt) z) \(intSet)) :pattern ((\(castInt) z))))"),
        axiom(
          "TypeGuardElim", [.string("Int")],
          "(forall ((x Idv)) (! (=> (\(mem) x \(intSet)) (= x (\(castInt) (\(projInt) x)))) :pattern ((\(mem) x \(intSet)))))"
        ),
      ]))
  add(
    "Cast_Bool",
    createSpec(
      declare(tla("Cast_Bool"), 1, "Idv", "Bool"), ["Mem", "BoolSet", "Tt_Idv"],
      [
        axiom(
          "CastInjAlt", [.string("Bool")],
          "(and (= (\(castBool) true) \(ttIdv)) (distinct (\(castBool) false) \(ttIdv)))"),
        axiom(
          "TypeGuardIntro", [.string("Bool")],
          "(forall ((z Bool)) (! (\(mem) (\(castBool) z) \(boolSet)) :pattern ((\(castBool) z))))"),
        axiom(
          "TypeGuardElim", [.string("Bool")],
          "(forall ((x Idv)) (! (=> (\(mem) x \(boolSet)) (or (= x (\(castBool) true)) (= x (\(castBool) false)))) :pattern ((\(mem) x \(boolSet)))))"
        ),
      ]))
  add("Proj_Int", createSpec(declare(tla("Proj_Int"), 1, "Int"), [], []))
  add("SetExtTrigger", declareSpec("SetExtTrigger", 2, [], [], "Bool"))
  add("IsSetOf", declareSpec("IsSetOf", 1, [], [], "Bool"))
  add("BoolSet", declareSpec("BoolSet", 0, [], []))
  add("StrSet", declareSpec("StrSet", 0, [], []))
  add("IntSet", declareSpec("IntSet", 0, [], []))
  add("Tt_Idv", declareSpec("Tt_Idv", 0, [], []))
  add("TIntLteq", createSpec(nil, ["IntLteq"], [getTyping("IntLteq")]))
  add("TIntLt", createSpec(nil, ["IntLteq"], [getTyping("IntLteq")]))
  add("TIntGteq", createSpec(nil, ["IntLteq"], [getTyping("IntLteq")]))
  add("TIntGt", createSpec(nil, ["IntLteq"], [getTyping("IntLteq")]))
  add("TIntPlus", createSpec(nil, ["IntPlus"], []))
  add("TIntMinus", createSpec(nil, ["IntMinus"], []))
  add("TIntTimes", createSpec(nil, ["IntTimes"], []))
  add("TIntUminus", createSpec(nil, ["IntUminus"], []))
  return specs
}

private let staticSpecs = buildStaticSpecs()

private let typedOperatorSpecs: [String: SymbolSpec] = {
  var specs: [String: SymbolSpec] = [:]
  for (name, typed) in typedOperators {
    specs[name] = declareSpec(
      name, typed.1, ["Cast_Int"], [getTyping(name)], name == "IntLteq" ? "Bool" : "Idv")
  }
  return specs
}()

private let tintLitSpec = createSpec(nil, [], [])

private let selectSeqArith = createSpec(
  getOmittedDeclaration("SelectSeq"),
  ["Mem", "Seq", "Len", "Append", "FunApp", "FunDom", "IntSet", "NatSet", "Tuple_0", "Proj_Int"],
  [
    axiom("SeqSelectseqTyping", [], nil),
    axiom("SeqSelectseqLen", [], nil),
    axiom("SeqSelectseqNil", [], nil),
    axiom("SeqSelectseqApp", [], nil),
    axiom("SeqSelectseqAppend", [], nil),
  ])

private let selectSeqNoArith = createSpec(
  getOmittedDeclaration("SelectSeq"),
  ["Mem", "Seq", "Len", "Append", "FunApp", "FunDom", "IntSet", "NatSet", "Tuple_0", "IntLteq"],
  selectSeqArith.axioms)

private let memSpecExt = declareSpec(
  "Mem", 2, ["SetExtTrigger"],
  [
    axiom(
      "SetExt", [],
      "(forall ((x Idv) (y Idv)) (! (=> (forall ((z Idv)) (= (\(mem) z x) (\(mem) z y))) (= x y)) :pattern ((\(setExtTrigger) x y))))"
    )
  ], "Bool")

private let memSpecNoExt = declareSpec("Mem", 2, [], [], "Bool")

private let capDefAxiom = getSetOperationDef("Cap", "(and (\(mem) x a) (\(mem) x b))")
private let capSpecExt = declareSpec(
  "Cap", 2, ["Mem", "SetEnum_0", "SetExtTrigger"],
  [
    capDefAxiom,
    axiom(
      "DisjointTrigger", [],
      "(forall ((x Idv) (y Idv)) (! (\(setExtTrigger) (\(cap) x y) \(tla("SetEnum_0"))) :pattern ((\(cap) x y))))"
    ),
  ])
private let capSpecNoExt = declareSpec("Cap", 2, ["Mem"], [capDefAxiom])

private let setStDefAxiom = axiom("SetStDef", [], nil)
private let setStSpecExt = createSpec(
  getOmittedDeclaration("SetSt"), ["Mem", "SetEnum_0", "SetExtTrigger"],
  [setStDefAxiom, axiom("EmptyComprehensionTrigger", [], nil)])
private let setStSpecNoExt = createSpec(
  getOmittedDeclaration("SetSt"), ["Mem"], [setStDefAxiom])

private let funTypingAxiom = axiom("FunTyping", [], nil)
private let funSetBaseAxioms = [
  axiom(
    "FunSetIntro", [],
    "(forall ((a Idv) (b Idv) (f Idv)) (! (=> (and (\(funIsafcn) f) (= (\(funDom) f) a) (forall ((x Idv)) (=> (\(mem) x a) (\(mem) (\(funApp) f x) b)))) (\(mem) f (\(funSet) a b))) :pattern ((\(mem) f (\(funSet) a b)))))"
  ),
  axiom(
    "FunSetElim1", [],
    "(forall ((a Idv) (b Idv) (f Idv)) (! (=> (\(mem) f (\(funSet) a b)) (and (\(funIsafcn) f) (= (\(funDom) f) a))) :pattern ((\(mem) f (\(funSet) a b)))))"
  ),
  axiom(
    "FunSetElim2", [],
    "(forall ((a Idv) (b Idv) (f Idv) (x Idv)) (! (=> (and (\(mem) f (\(funSet) a b)) (\(mem) x a)) (\(mem) (\(funApp) f x) b)) :pattern ((\(mem) f (\(funSet) a b)) (\(mem) x a)) :pattern ((\(mem) f (\(funSet) a b)) (\(funApp) f x))))"
  ),
]
private let funSetBase = declareSpec(
  "FunSet", 2, ["Mem", "FunIsafcn", "FunDom", "FunApp"], funSetBaseAxioms)
private let funSetWithTyping = declareSpec(
  "FunSet", 2, funSetBase.deps, funSetBaseAxioms + [funTypingAxiom])

private let funConstrIsafcn = axiom("FunConstrIsafcn", [], nil)
private let funFcnBase = createSpec(
  getOmittedDeclaration("FunFcn"), ["FunIsafcn"], [funConstrIsafcn])
private let funFcnWithTyping = createSpec(
  funFcnBase.declaration, funFcnBase.deps, [funConstrIsafcn, funTypingAxiom])

private let funExceptUpdated = "(\(funExcept) f x y)"
private let funExceptBaseAxioms = [
  axiom(
    "FunExceptIsafcn", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (\(funIsafcn) \(funExceptUpdated)) :pattern (\(funExceptUpdated))))"
  ),
  axiom(
    "FunExceptDomDef", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (= (\(funDom) \(funExceptUpdated)) (\(funDom) f)) :pattern (\(funExceptUpdated))))"
  ),
  axiom(
    "FunExceptAppDef1", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (=> (\(mem) x (\(funDom) f)) (= (\(funApp) \(funExceptUpdated) x) y)) :pattern (\(funExceptUpdated))))"
  ),
  axiom(
    "FunExceptAppDef2", [],
    "(forall ((f Idv) (x Idv) (y Idv) (z Idv)) (! (=> (\(mem) z (\(funDom) f)) (and (=> (= z x) (= (\(funApp) \(funExceptUpdated) z) y)) (=> (distinct z x) (= (\(funApp) \(funExceptUpdated) z) (\(funApp) f z))))) :pattern ((\(funApp) \(funExceptUpdated) z)) :pattern (\(funExceptUpdated) (\(funApp) f z))))"
  ),
]
private let funExceptBase = declareSpec(
  "FunExcept", 3, ["Mem", "FunIsafcn", "FunDom", "FunApp"], funExceptBaseAxioms)

private func preResolveAxioms(_ axioms: [Axiom]) -> [Axiom] {
  axioms.map { entry in
    if let formula = entry.formula, entry.resolvedFormula == nil {
      return axiom(entry.name, entry.args, formula, entry.label, true)
    }
    return entry
  }
}

private let setEnumSpecs: [SymbolSpec] = (0..<9).map { n in
  declareSpec("SetEnum_\(n)", n, ["Mem"], preResolveAxioms(getEnumeration(n)))
}

private let tupleSpecsArith: [SymbolSpec] = (0..<9).map { count in
  declareSpec(
    "Tuple_\(count)", count,
    count == 0
      ? ["FunIsafcn", "Cast_Int", "Seq", "Len"]
      : ["FunIsafcn", "FunDom", "FunApp", "SetEnum_\(count)", "Cast_Int", "Mem", "Seq", "Len"],
    preResolveAxioms(getTupleAxioms(count, false, true)))
}

private let productSpecsArith: [SymbolSpec] = (0..<9).map { count in
  declareSpec(
    "Product_\(count)", count,
    ["Mem", "Tuple_\(count)", "FunApp", "Cast_Int", "Proj_Int"],
    preResolveAxioms(
      getComponentSet(
        "Product", [.number(count)], tla("Product_\(count)"), tla("Tuple_\(count)"),
        getIntegers(count, true), "t")))
}

private let intLit0Sym = tla("IntLit_0")
private let intLit1Sym = tla("IntLit_1")
private let strLitDeps = ["Mem", "StrSet"]
private let nonNegIsPosAxiom = axiom(
  "NonNegIsPos", [],
  "(forall ((x Idv)) (! (=> (and (\(intLteq) \(intLit0Sym) x) (distinct \(intLit0Sym) x)) (\(intLteq) \(intLit1Sym) x)) :pattern ((\(intLteq) \(intLit0Sym) x))))"
)

private func parseTrailingNonNegInt(_ name: String, _ prefixLen: Int) -> Int {
  let units = Array(name.utf16)
  if units.count <= prefixLen { return -1 }
  var value = 0
  for i in prefixLen..<units.count {
    let c = units[i]
    if c < 48 || c > 57 { return -1 }
    let (base, multiplyOverflow) = value.multipliedReportingOverflow(by: 10)
    let (next, addOverflow) = base.addingReportingOverflow(Int(c - 48))
    if multiplyOverflow || addOverflow { return -1 }
    value = next
  }
  return value
}

private let trigEqSetIdvSpec = declareSpec(
  "TrigEq_Set$Idv$", 2, ["SetExtTrigger"],
  [
    axiom(
      "ExtTrigEqDef", [getTypeKey(setOfIdv)],
      "(forall ((x Idv) (y Idv)) (! (= (\(tla("TrigEq_Set$Idv$")) x y) (= x y)) :pattern ((\(tla("TrigEq_Set$Idv$")) x y))))",
      "ExtTrigEqDef \(getTypeName(setOfIdv))", true),
    axiom(
      "ExtTrigEqTrigger", [getTypeKey(idv)],
      "(forall ((x Idv) (y Idv)) (! (\(setExtTrigger) x y) :pattern ((\(tla("TrigEq_Set$Idv$")) x y))))",
      "ExtTrigEqTrigger \(getTypeName(idv))", true),
  ], "Bool")

func getSymbolSpec(_ name: String, _ state: CollectState) throws -> SymbolSpec {
  if state.anonymous.size > 0, let anonymous = state.anonymous.get(name) {
    return declareSpec(name, anonymous, [], [])
  }
  let isArithmetic = state.encoding.isArithmetic
  if !isArithmetic, let untyped = try getUntypedSpec(name) { return untyped }
  if let known = staticSpecs[name] { return known }
  if let typed = typedOperatorSpecs[name] { return typed }
  switch name {
  case "Mem":
    return state.encoding.isSetExtensional ? memSpecExt : memSpecNoExt
  case "Cap":
    return state.encoding.isSetExtensional ? capSpecExt : capSpecNoExt
  case "SetSt":
    return state.encoding.isSetExtensional ? setStSpecExt : setStSpecNoExt
  case "SelectSeq":
    return isArithmetic ? selectSeqArith : selectSeqNoArith
  case "FunSet":
    state.isFunSet = true
    return state.isFunConstr ? funSetWithTyping : funSetBase
  case "FunFcn":
    state.isFunConstr = true
    return state.isFunSet ? funFcnWithTyping : funFcnBase
  case "FunExcept":
    state.isExcept = true
    if state.tuples.isEmpty && state.records.isEmpty { return funExceptBase }
    return createSpec(
      funExceptBase.declaration, funExceptBase.deps,
      funExceptBaseAxioms
        + state.tuples.flatMap { getTupleExcepts($0, isArithmetic) }
        + state.records.flatMap { getRecordExcepts($0) })
  default:
    break
  }
  if name.hasPrefix("StrLit_") {
    let value = String(decoding: name.utf16.dropFirst(7), as: UTF16.self)
    let symbol = tlaStrLit(value)
    var axioms = [
      groundAxiom(
        "StrLitIsstr", [.string(value)], "(\(mem) \(symbol) \(strSet))")
    ]
    if !state.isCompact {
      for (index, string) in state.strings.enumerated() {
        axioms.append(
          groundAxiom(
            "StrLitDistinct", [.string(value), .string(string)],
            "(distinct \(symbol) \(state.stringSymbols[index]))"))
      }
      state.strings.append(value)
    }
    state.stringSymbols.append(symbol)
    return createSpec(declare(symbol, 0), strLitDeps, axioms)
  }
  if name.hasPrefix("TIntLit_") { return tintLitSpec }
  if name.hasPrefix("SetEnum_") {
    let count = parseTrailingNonNegInt(name, 8)
    if count >= 0 {
      if count < setEnumSpecs.count { return setEnumSpecs[count] }
      return declareSpec(name, count, ["Mem"], getEnumeration(count))
    }
  }
  if name.hasPrefix("Tuple_") {
    let count = parseTrailingNonNegInt(name, 6)
    if count >= 0 {
      state.tuples.append(count)
      if isArithmetic && !state.isExcept && count < tupleSpecsArith.count {
        return tupleSpecsArith[count]
      }
      let indexes: [String]
      if isArithmetic {
        indexes = ["Cast_Int"]
      } else if count == 0 {
        indexes = ["IntLit_0"]
      } else {
        indexes = getLiteralNames(count)
      }
      let deps: [String]
      if count == 0 {
        deps = ["FunIsafcn"] + indexes + ["Seq", "Len"]
      } else {
        deps =
          ["FunIsafcn", "FunDom", "FunApp", "SetEnum_\(count)"] + indexes
          + ["Mem", "Seq", "Len"]
      }
      return declareSpec(
        name, count, deps, getTupleAxioms(count, state.isExcept, isArithmetic))
    }
  }
  if name.hasPrefix("Product_") {
    let count = parseTrailingNonNegInt(name, 8)
    if count >= 0 {
      if isArithmetic && count < productSpecsArith.count {
        return productSpecsArith[count]
      }
      let extra = isArithmetic ? ["Cast_Int", "Proj_Int"] : getLiteralNames(count)
      return declareSpec(
        name, count, ["Mem", "Tuple_\(count)", "FunApp"] + extra,
        getComponentSet(
          "Product", [.number(count)], tla(name), tla("Tuple_\(count)"),
          getIntegers(count, isArithmetic), "t"))
    }
  }
  if name.hasPrefix("SetOf_") {
    let count = parseTrailingNonNegInt(name, 6)
    if count >= 0 {
      let axioms = [
        axiom("SetOfIntro", [.number(count)], nil),
        axiom("SetOfElim", [.number(count)], nil),
      ]
      if !state.encoding.isSetExtensional {
        return createSpec(getOmittedDeclaration(name), ["Mem"], axioms)
      }
      return createSpec(
        getOmittedDeclaration(name), ["Mem", "IsSetOf"],
        axioms + [
          axiom("AssertIsSetOf", [.number(count)], nil),
          axiom(
            "CompareSetOfTrigger", [],
            forall(
              ["a", "b"], "(\(setExtTrigger) a b)",
              [
                ["(\(isSetOf) a)", "(\(isSetOf) b)"]
              ])),
        ])
    }
  }
  let symbol = tla(name)
  if name.hasPrefix("IntLit_") {
    let digits = name.utf16.dropFirst(7)
    if !digits.isEmpty && digits.allSatisfy({ $0 >= 48 && $0 <= 57 }) {
      let value = String(decoding: digits, as: UTF16.self)
      let bigVal = SmtBigInteger(value)
      let isPositivityNeeded = value == "0" && !isArithmetic
      var axioms = [
        groundAxiom("IntLitIsint", [.bigint(bigVal)], "(\(mem) \(symbol) \(intSet))"),
        groundAxiom(
          "IntLitZeroCmp", [.bigint(bigVal)],
          value == "0"
            ? "(\(intLteq) \(symbol) \(intLit0Sym))"
            : "(\(intLteq) \(intLit0Sym) \(symbol))"),
      ]
      for index in 0..<state.integers.count {
        axioms.append(
          groundAxiom(
            "IntLitDistinct",
            [.bigint(SmtBigInteger(state.integers[index])), .bigint(bigVal)],
            "(distinct \(state.integerSymbols[index]) \(symbol))"))
      }
      if isPositivityNeeded { axioms.append(nonNegIsPosAxiom) }
      state.integers.append(value)
      state.integerSymbols.append(symbol)
      return createSpec(
        declare(symbol, 0),
        ["Mem", "IntSet", "IntLit_0", "IntLteq"] + (isPositivityNeeded ? ["IntLit_1"] : []),
        axioms)
    }
  }
  if name.hasPrefix("TrigEq_") {
    let customType = state.setTypes.get(name)
    if customType == nil && name == "TrigEq_Set$Idv$" { return trigEqSetIdvSpec }
    let type = customType ?? setOfIdv
    let element: Type
    if case .set(let inner) = type { element = inner } else { element = idv }
    return declareSpec(
      name, 2, ["SetExtTrigger"],
      [
        axiom(
          "ExtTrigEqDef", [getTypeKey(type)],
          "(forall ((x Idv) (y Idv)) (! (= (\(symbol) x y) (= x y)) :pattern ((\(symbol) x y))))",
          "ExtTrigEqDef \(getTypeName(type))"),
        axiom(
          "ExtTrigEqTrigger", [getTypeKey(element)],
          "(forall ((x Idv) (y Idv)) (! (\(setExtTrigger) x y) :pattern ((\(symbol) x y))))",
          "ExtTrigEqTrigger \(getTypeName(element))"),
      ], "Bool")
  }
  if name.hasPrefix("Record_") {
    if let record = state.recordFields.get(
      String(decoding: name.utf16.dropFirst(7), as: UTF16.self))
    {
      let fields = record.fields
      state.records.append(record)
      return declareSpec(
        name, fields.count,
        [
          "FunIsafcn", "FunDom", "FunApp", "SetEnum_\(fields.count)",
        ] + fields.map { "StrLit_\($0)" },
        getRecordAxioms(record, state.isExcept))
    }
  }
  if name.hasPrefix("RecordSet_") {
    if let record = state.recordFields.get(
      String(decoding: name.utf16.dropFirst(10), as: UTF16.self))
    {
      let fields = record.fields
      let constructor = "Record_\(record.suffix)"
      return declareSpec(
        name, fields.count,
        ["Mem", constructor, "FunApp"] + fields.map { "StrLit_\($0)" },
        getComponentSet(
          "RecSet", [.array(fields.map { .string($0) })], symbol, tla(constructor),
          getFieldKeys(fields), "r"))
    }
  }
  throw TlaUnsupportedError("the symbol \(name)")
}
