import Foundation

private let SET_OF_IDV = SmtType.set(.idv)

struct SmtSymbolSpec {
  var declaration: String?
  var deps: [String]
  var axioms: [SmtAxiom]
}

struct SmtCollectState {
  var encoding: SmtEncoding
  var isCompact: Bool
  var recordFields: [String: SmtRecordFields]
  var setTypes: [String: SmtType]
  var strings: [String]
  var stringSymbols: [String]
  var integers: [String]
  var integerSymbols: [String]
  var isFunConstr: Bool
  var isFunSet: Bool
  var isExcept: Bool
  var tuples: [Int]
  var records: [SmtRecordFields]
  var anonymous: [String: Int]
}

private func getOmittedDeclaration(_ name: String) -> String {
  "; omitted declaration of 'TLA__\(name)' (second-order)"
}

private func getLiteralNames(_ count: Int) -> [String] {
  (0..<count).map { "IntLit_\($0 + 1)" }
}

private let SEQUENCE_DEPS = ["Mem", "Seq", "Len", "FunApp", "NatSet", "Cast_Int", "Proj_Int"]
private let INT_EXP = tla("IntExp")
private let SUB_SEQ_RANGE = "(\(SUB_SEQ) s (\(CAST_INT) x) (\(CAST_INT) y))"

private func createSpec(_ declaration: String?, _ deps: [String], _ axioms: [SmtAxiom]) -> SmtSymbolSpec {
  SmtSymbolSpec(declaration: declaration, deps: deps, axioms: axioms)
}

private func declareSpec(
  _ name: String, _ arity: Int, _ deps: [String], _ axioms: [SmtAxiom], _ sort: String = "Idv"
) -> SmtSymbolSpec {
  createSpec(declare(tla(name), arity, sort), deps, axioms)
}

private func getSetOperationDef(_ name: String, _ condition: String) -> SmtAxiom {
  axiom(
    "\(name)Def", [],
    "(forall ((a Idv) (b Idv) (x Idv)) (! (= (\(MEM) x (\(tla(name)) a b)) \(condition)) :pattern ((\(MEM) x (\(tla(name)) a b))) :pattern ((\(MEM) x a) (\(tla(name)) a b)) :pattern ((\(MEM) x b) (\(tla(name)) a b))))")
}

@_optimize(none)
private func buildStaticSpecs() -> [String: SmtSymbolSpec] {
  var specs: [String: SmtSymbolSpec] = [:]
  func add(_ name: String, _ spec: SmtSymbolSpec) { specs[name] = spec }
  add(
    "IntExp",
    declareSpec(
      "IntExp", 2,
      ["Mem", "IntSet", "Cast_Int", "TIntLteq", "TIntLit_0", "TIntLit_1"],
      [
        axiom(
          "IntExpTyping", [],
          "(forall ((x Idv) (y Idv)) (! (=> (and (\(MEM) x \(INT_SET)) (\(MEM) y \(INT_SET)) (\(INT_LTEQ) (\(CAST_INT) 0) y) (or (distinct x (\(CAST_INT) 0)) (\(INT_LTEQ) (\(CAST_INT) 1) y))) (\(MEM) (\(INT_EXP) x y) \(INT_SET))) :pattern ((\(INT_EXP) x y))))")
      ]))
  add("Choose", createSpec(getOmittedDeclaration("Choose"), [], [axiom("ChooseDef", [], nil)]))
  add(
    "SubsetEq",
    declareSpec(
      "SubsetEq", 2, ["Mem"],
      [
        axiom(
          "SubsetEqIntro", [],
          "(forall ((x Idv) (y Idv)) (! (=> (forall ((z Idv)) (=> (\(MEM) z x) (\(MEM) z y))) (\(SUBSET_EQ) x y)) :pattern ((\(SUBSET_EQ) x y))))"),
        axiom(
          "SubsetEqElim", [],
          "(forall ((x Idv) (y Idv) (z Idv)) (! (=> (and (\(SUBSET_EQ) x y) (\(MEM) z x)) (\(MEM) z y)) :pattern ((\(SUBSET_EQ) x y) (\(MEM) z x))))"),
      ], "Bool"))
  add(
    "Union",
    declareSpec(
      "Union", 1, ["Mem"],
      [
        axiom(
          "UnionIntro", [],
          "(forall ((a Idv) (x Idv) (y Idv)) (! (=> (and (\(MEM) y a) (\(MEM) x y)) (\(MEM) x (\(UNION) a))) :pattern ((\(MEM) y a) (\(MEM) x (\(UNION) a))) :pattern ((\(MEM) x y) (\(MEM) x (\(UNION) a))) :pattern ((\(MEM) y a) (\(MEM) x y) (\(UNION) a))))"),
        axiom(
          "UnionElim", [],
          "(forall ((a Idv) (x Idv)) (! (=> (\(MEM) x (\(UNION) a)) (exists ((y Idv)) (and (\(MEM) y a) (\(MEM) x y)))) :pattern ((\(MEM) x (\(UNION) a)))))"),
      ]))
  add(
    "Subset",
    declareSpec(
      "Subset", 1, ["Mem", "SubsetEq"],
      [
        axiom(
          "SubsetDefAlt", [],
          "(forall ((a Idv) (x Idv)) (! (= (\(MEM) x (\(SUBSET) a)) (\(SUBSET_EQ) x a)) :pattern ((\(MEM) x (\(SUBSET) a))) :pattern ((\(SUBSET_EQ) x a) (\(SUBSET) a))))")
      ]))
  add("Cup", declareSpec("Cup", 2, ["Mem"], [getSetOperationDef("Cup", "(or (\(MEM) x a) (\(MEM) x b))")]))
  add(
    "SetMinus",
    declareSpec(
      "SetMinus", 2, ["Mem"],
      [getSetOperationDef("SetMinus", "(and (\(MEM) x a) (not (\(MEM) x b)))")]))
  add(
    "NatSet",
    declareSpec(
      "NatSet", 0, ["IntSet", "TIntLit_0", "Cast_Int", "IntLteq"],
      [
        axiom(
          "NatSetDef", [],
          "(forall ((x Idv)) (! (= (\(MEM) x \(NAT_SET)) (and (\(MEM) x \(INT_SET)) (\(INT_LTEQ) (\(CAST_INT) 0) x))) :pattern ((\(MEM) x \(NAT_SET)))))")
      ]))
  add(
    "IntRange",
    declareSpec(
      "IntRange", 2, ["Mem", "IntSet", "IntLteq"],
      [
        axiom(
          "IntRangeDef", [],
          "(forall ((a Idv) (b Idv) (x Idv)) (! (= (\(MEM) x (\(INT_RANGE) a b)) (and (\(MEM) x \(INT_SET)) (\(INT_LTEQ) a x) (\(INT_LTEQ) x b))) :pattern ((\(MEM) x (\(INT_RANGE) a b)))))")
      ]))
  add(
    "FunIsafcn",
    declareSpec(
      "FunIsafcn", 1, ["Mem", "FunDom", "FunFcn", "FunApp"],
      [
        axiom(
          "FunExt", [],
          "(forall ((f Idv) (g Idv)) (! (=> (and (\(FUN_ISAFCN) f) (\(FUN_ISAFCN) g) (= (\(FUN_DOM) f) (\(FUN_DOM) g)) (forall ((x Idv)) (=> (\(MEM) x (\(FUN_DOM) f)) (= (\(FUN_APP) f x) (\(FUN_APP) g x))))) (= f g)) :pattern ((\(FUN_ISAFCN) f) (\(FUN_ISAFCN) g))))")
      ], "Bool"))
  add("FunDom", declareSpec("FunDom", 1, ["FunFcn"], [axiom("FunDomDef", [], nil)]))
  add("FunApp", declareSpec("FunApp", 2, ["Mem", "FunFcn"], [axiom("FunAppDef", [], nil)]))
  add(
    "Seq",
    declareSpec(
      "Seq", 1,
      ["Mem", "Len", "FunIsafcn", "FunDom", "FunApp", "IntSet", "NatSet", "IntRange", "Cast_Int", "Proj_Int"],
      [
        axiom(
          "SeqSetIntro", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(FUN_ISAFCN) s) (>= (\(PROJ_INT) (\(LEN) s)) 0) (forall ((i Idv)) (= (\(MEM) i (\(FUN_DOM) s)) (and (\(MEM) i \(INT_SET)) (<= 1 (\(PROJ_INT) i)) (<= (\(PROJ_INT) i) (\(PROJ_INT) (\(LEN) s)))))) (forall ((i Int)) (=> (and (<= 1 i) (<= i (\(PROJ_INT) (\(LEN) s)))) (\(MEM) (\(FUN_APP) s (\(CAST_INT) i)) a)))) (\(MEM) s (\(SEQ) a))) :pattern ((\(MEM) s (\(SEQ) a)))))"),
        axiom(
          "SeqSetElim1", [],
          "(forall ((a Idv) (s Idv)) (! (=> (\(MEM) s (\(SEQ) a)) (and (\(FUN_ISAFCN) s) (\(MEM) (\(LEN) s) \(NAT_SET)) (= (\(FUN_DOM) s) (\(INT_RANGE) (\(CAST_INT) 1) (\(LEN) s))))) :pattern ((\(MEM) s (\(SEQ) a)))))",
          "SetSetElim1"),
        axiom(
          "SeqSetElim2", [],
          "(forall ((a Idv) (s Idv) (i Int)) (! (=> (and (\(MEM) s (\(SEQ) a)) (<= 1 i) (<= i (\(PROJ_INT) (\(LEN) s)))) (\(MEM) (\(FUN_APP) s (\(CAST_INT) i)) a)) :pattern ((\(MEM) s (\(SEQ) a)) (\(FUN_APP) s (\(CAST_INT) i)))))",
          "SetSetElim2"),
      ]))
  add(
    "Len",
    declareSpec(
      "Len", 1, ["FunDom", "IntRange", "Cast_Int"],
      [
        axiom(
          "SeqLenDef", [],
          "(forall ((s Idv) (z Int)) (=> (and (>= z 0) (= (\(FUN_DOM) s) (\(INT_RANGE) (\(CAST_INT) 1) (\(CAST_INT) z)))) (= (\(LEN) s) (\(CAST_INT) z))))")
      ]))
  add("BSeq", declareSpec("BSeq", 1, [], []))
  add(
    "Cat",
    declareSpec(
      "Cat", 2, SEQUENCE_DEPS,
      [
        axiom(
          "SeqCatTyping", [],
          "(forall ((a Idv) (s Idv) (t Idv)) (! (=> (and (\(MEM) s (\(SEQ) a)) (\(MEM) t (\(SEQ) a))) (\(MEM) (\(CAT) s t) (\(SEQ) a))) :pattern ((\(MEM) s (\(SEQ) a)) (\(CAT) s t)) :pattern ((\(MEM) t (\(SEQ) a)) (\(CAT) s t))))"),
        axiom(
          "SeqCatLen", [],
          "(forall ((s Idv) (t Idv)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (\(MEM) (\(LEN) t) \(NAT_SET))) (= (\(LEN) (\(CAT) s t)) (\(CAST_INT) (+ (\(PROJ_INT) (\(LEN) s)) (\(PROJ_INT) (\(LEN) t)))))) :pattern ((\(CAT) s t))))"),
        axiom(
          "SeqCatApp1", [],
          "(forall ((s Idv) (t Idv) (i Int)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (\(MEM) (\(LEN) t) \(NAT_SET)) (<= 1 i) (<= i (\(PROJ_INT) (\(LEN) s)))) (= (\(FUN_APP) (\(CAT) s t) (\(CAST_INT) i)) (\(FUN_APP) s (\(CAST_INT) i)))) :pattern ((\(FUN_APP) (\(CAT) s t) (\(CAST_INT) i))) :pattern ((\(CAT) s t) (\(FUN_APP) s (\(CAST_INT) i)))))"),
        axiom(
          "SeqCatApp2", [],
          "(forall ((s Idv) (t Idv) (i Int)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (\(MEM) (\(LEN) t) \(NAT_SET)) (<= i (+ (\(PROJ_INT) (\(LEN) s)) (\(PROJ_INT) (\(LEN) t)))) (< (\(PROJ_INT) (\(LEN) s)) i)) (= (\(FUN_APP) (\(CAT) s t) (\(CAST_INT) i)) (\(FUN_APP) t (\(CAST_INT) (- i (\(PROJ_INT) (\(LEN) s))))))) :pattern ((\(FUN_APP) (\(CAT) s t) (\(CAST_INT) i)))))"),
      ]))
  add(
    "Append",
    declareSpec(
      "Append", 2, SEQUENCE_DEPS,
      [
        axiom(
          "SeqAppendTyping", [],
          "(forall ((a Idv) (s Idv) (x Idv)) (! (=> (and (\(MEM) s (\(SEQ) a)) (\(MEM) x a)) (\(MEM) (\(APPEND) s x) (\(SEQ) a))) :pattern ((\(MEM) s (\(SEQ) a)) (\(APPEND) s x))))"),
        axiom(
          "SeqAppendLen", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(MEM) (\(LEN) s) \(NAT_SET)) (= (\(LEN) (\(APPEND) s x)) (\(CAST_INT) (+ (\(PROJ_INT) (\(LEN) s)) 1)))) :pattern ((\(APPEND) s x))))"),
        axiom(
          "SeqAppendApp1", [],
          "(forall ((s Idv) (x Idv) (i Int)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (<= 1 i) (<= i (\(PROJ_INT) (\(LEN) s)))) (= (\(FUN_APP) (\(APPEND) s x) (\(CAST_INT) i)) (\(FUN_APP) s (\(CAST_INT) i)))) :pattern ((\(FUN_APP) (\(APPEND) s x) (\(CAST_INT) i))) :pattern ((\(APPEND) s x) (\(FUN_APP) s (\(CAST_INT) i)))))"),
        axiom(
          "SeqAppendApp2", [],
          "(forall ((s Idv) (x Idv)) (! (=> (\(MEM) (\(LEN) s) \(NAT_SET)) (= (\(FUN_APP) (\(APPEND) s x) (\(CAST_INT) (+ (\(PROJ_INT) (\(LEN) s)) 1))) x)) :pattern ((\(APPEND) s x))))"),
      ]))
  add(
    "Head",
    declareSpec(
      "Head", 1, ["FunApp", "Cast_Int"],
      [
        axiom(
          "SeqHeadDef", [],
          "(forall ((s Idv)) (! (= (\(HEAD) s) (\(FUN_APP) s (\(CAST_INT) 1))) :pattern ((\(HEAD) s))))")
      ]))
  add(
    "Tail",
    declareSpec(
      "Tail", 1, SEQUENCE_DEPS,
      [
        axiom(
          "SeqTailTyping", [],
          "(forall ((a Idv) (s Idv)) (! (=> (and (\(MEM) s (\(SEQ) a)) (distinct (\(PROJ_INT) (\(LEN) s)) 0)) (\(MEM) (\(TAIL) s) (\(SEQ) a))) :pattern ((\(MEM) s (\(SEQ) a)) (\(TAIL) s))))"),
        axiom(
          "SeqTailLen", [],
          "(forall ((s Idv)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (distinct (\(PROJ_INT) (\(LEN) s)) 0)) (= (\(LEN) (\(TAIL) s)) (\(CAST_INT) (- (\(PROJ_INT) (\(LEN) s)) 1)))) :pattern ((\(TAIL) s))))"),
        axiom(
          "SeqTailApp", [],
          "(forall ((s Idv) (i Int)) (! (=> (and (\(MEM) (\(LEN) s) \(NAT_SET)) (distinct (\(PROJ_INT) (\(LEN) s)) 0) (<= 1 i) (<= i (- (\(PROJ_INT) (\(LEN) s)) 1))) (= (\(FUN_APP) (\(TAIL) s) (\(CAST_INT) i)) (\(FUN_APP) s (\(CAST_INT) (+ i 1))))) :pattern ((\(FUN_APP) (\(TAIL) s) (\(CAST_INT) i)))))"),
      ]))
  add(
    "SubSeq",
    declareSpec(
      "SubSeq", 3, ["Mem", "Seq", "Len", "FunApp", "IntSet", "Cast_Int", "Proj_Int"],
      [
        axiom(
          "SeqSubseqTyping", [],
          "(forall ((a Idv) (s Idv) (x Int) (y Int)) (! (=> (or (< y x) (and (\(MEM) s (\(SEQ) a)) (<= 1 x) (<= y (\(PROJ_INT) (\(LEN) s))))) (\(MEM) \(SUB_SEQ_RANGE) (\(SEQ) a))) :pattern ((\(MEM) s (\(SEQ) a)) \(SUB_SEQ_RANGE))))"),
        axiom(
          "SeqSubseqLen", [],
          "(forall ((s Idv) (x Int) (y Int)) (! (and (=> (<= x (+ y 1)) (= (\(LEN) \(SUB_SEQ_RANGE)) (\(CAST_INT) (- (+ y 1) x)))) (=> (> x (+ y 1)) (= (\(LEN) \(SUB_SEQ_RANGE)) (\(CAST_INT) 0)))) :pattern (\(SUB_SEQ_RANGE))))"),
        axiom(
          "SeqSubseqApp", [],
          "(forall ((s Idv) (x Int) (y Int) (z Int)) (! (=> (and (<= 1 x) (<= 1 z) (<= z (- (+ y 1) x))) (= (\(FUN_APP) \(SUB_SEQ_RANGE) (\(CAST_INT) z)) (\(FUN_APP) s (\(CAST_INT) (- (+ z x) 1))))) :pattern ((\(FUN_APP) \(SUB_SEQ_RANGE) (\(CAST_INT) z)))))"),
      ]))
  add(
    "Cast_Int",
    createSpec(
      declare(tla("Cast_Int"), 1, "Idv", "Int"), ["Mem", "IntSet", "Proj_Int"],
      [
        axiom(
          "CastInjAlt", [.string("Int")],
          "(forall ((x Int)) (! (= x (\(PROJ_INT) (\(CAST_INT) x))) :pattern ((\(CAST_INT) x))))"),
        axiom(
          "TypeGuardIntro", [.string("Int")],
          "(forall ((z Int)) (! (\(MEM) (\(CAST_INT) z) \(INT_SET)) :pattern ((\(CAST_INT) z))))"),
        axiom(
          "TypeGuardElim", [.string("Int")],
          "(forall ((x Idv)) (! (=> (\(MEM) x \(INT_SET)) (= x (\(CAST_INT) (\(PROJ_INT) x)))) :pattern ((\(MEM) x \(INT_SET)))))"),
      ]))
  add(
    "Cast_Bool",
    createSpec(
      declare(tla("Cast_Bool"), 1, "Idv", "Bool"), ["Mem", "BoolSet", "Tt_Idv"],
      [
        axiom(
          "CastInjAlt", [.string("Bool")],
          "(and (= (\(CAST_BOOL) true) \(TT_IDV)) (distinct (\(CAST_BOOL) false) \(TT_IDV)))"),
        axiom(
          "TypeGuardIntro", [.string("Bool")],
          "(forall ((z Bool)) (! (\(MEM) (\(CAST_BOOL) z) \(BOOL_SET)) :pattern ((\(CAST_BOOL) z))))"),
        axiom(
          "TypeGuardElim", [.string("Bool")],
          "(forall ((x Idv)) (! (=> (\(MEM) x \(BOOL_SET)) (or (= x (\(CAST_BOOL) true)) (= x (\(CAST_BOOL) false)))) :pattern ((\(MEM) x \(BOOL_SET)))))"),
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

private let STATIC_SPECS = buildStaticSpecs()

private let TYPED_OPERATOR_SPECS: [String: SmtSymbolSpec] = {
  var specs: [String: SmtSymbolSpec] = [:]
  for (name, typed) in TYPED_OPERATORS {
    specs[name] = declareSpec(
      name, typed.1, ["Cast_Int"], [getTyping(name)], name == "IntLteq" ? "Bool" : "Idv")
  }
  return specs
}()

private let TINT_LIT_SPEC = createSpec(nil, [], [])

private let SELECT_SEQ_ARITH = createSpec(
  getOmittedDeclaration("SelectSeq"),
  ["Mem", "Seq", "Len", "Append", "FunApp", "FunDom", "IntSet", "NatSet", "Tuple_0", "Proj_Int"],
  [
    axiom("SeqSelectseqTyping", [], nil),
    axiom("SeqSelectseqLen", [], nil),
    axiom("SeqSelectseqNil", [], nil),
    axiom("SeqSelectseqApp", [], nil),
    axiom("SeqSelectseqAppend", [], nil),
  ])

private let SELECT_SEQ_NO_ARITH = createSpec(
  getOmittedDeclaration("SelectSeq"),
  ["Mem", "Seq", "Len", "Append", "FunApp", "FunDom", "IntSet", "NatSet", "Tuple_0", "IntLteq"],
  SELECT_SEQ_ARITH.axioms)

private let MEM_SPEC_EXT = declareSpec(
  "Mem", 2, ["SetExtTrigger"],
  [
    axiom(
      "SetExt", [],
      "(forall ((x Idv) (y Idv)) (! (=> (forall ((z Idv)) (= (\(MEM) z x) (\(MEM) z y))) (= x y)) :pattern ((\(SET_EXT_TRIGGER) x y))))")
  ], "Bool")

private let MEM_SPEC_NO_EXT = declareSpec("Mem", 2, [], [], "Bool")

private let CAP_DEF_AXIOM = getSetOperationDef("Cap", "(and (\(MEM) x a) (\(MEM) x b))")
private let CAP_SPEC_EXT = declareSpec(
  "Cap", 2, ["Mem", "SetEnum_0", "SetExtTrigger"],
  [
    CAP_DEF_AXIOM,
    axiom(
      "DisjointTrigger", [],
      "(forall ((x Idv) (y Idv)) (! (\(SET_EXT_TRIGGER) (\(CAP) x y) \(tla("SetEnum_0"))) :pattern ((\(CAP) x y))))"),
  ])
private let CAP_SPEC_NO_EXT = declareSpec("Cap", 2, ["Mem"], [CAP_DEF_AXIOM])

private let SET_ST_DEF_AXIOM = axiom("SetStDef", [], nil)
private let SET_ST_SPEC_EXT = createSpec(
  getOmittedDeclaration("SetSt"), ["Mem", "SetEnum_0", "SetExtTrigger"],
  [SET_ST_DEF_AXIOM, axiom("EmptyComprehensionTrigger", [], nil)])
private let SET_ST_SPEC_NO_EXT = createSpec(
  getOmittedDeclaration("SetSt"), ["Mem"], [SET_ST_DEF_AXIOM])

private let FUN_TYPING_AXIOM = axiom("FunTyping", [], nil)
private let FUN_SET_BASE_AXIOMS = [
  axiom(
    "FunSetIntro", [],
    "(forall ((a Idv) (b Idv) (f Idv)) (! (=> (and (\(FUN_ISAFCN) f) (= (\(FUN_DOM) f) a) (forall ((x Idv)) (=> (\(MEM) x a) (\(MEM) (\(FUN_APP) f x) b)))) (\(MEM) f (\(FUN_SET) a b))) :pattern ((\(MEM) f (\(FUN_SET) a b)))))"),
  axiom(
    "FunSetElim1", [],
    "(forall ((a Idv) (b Idv) (f Idv)) (! (=> (\(MEM) f (\(FUN_SET) a b)) (and (\(FUN_ISAFCN) f) (= (\(FUN_DOM) f) a))) :pattern ((\(MEM) f (\(FUN_SET) a b)))))"),
  axiom(
    "FunSetElim2", [],
    "(forall ((a Idv) (b Idv) (f Idv) (x Idv)) (! (=> (and (\(MEM) f (\(FUN_SET) a b)) (\(MEM) x a)) (\(MEM) (\(FUN_APP) f x) b)) :pattern ((\(MEM) f (\(FUN_SET) a b)) (\(MEM) x a)) :pattern ((\(MEM) f (\(FUN_SET) a b)) (\(FUN_APP) f x))))"),
]
private let FUN_SET_BASE = declareSpec(
  "FunSet", 2, ["Mem", "FunIsafcn", "FunDom", "FunApp"], FUN_SET_BASE_AXIOMS)
private let FUN_SET_WITH_TYPING = declareSpec(
  "FunSet", 2, FUN_SET_BASE.deps, FUN_SET_BASE_AXIOMS + [FUN_TYPING_AXIOM])

private let FUN_CONSTR_ISAFCN = axiom("FunConstrIsafcn", [], nil)
private let FUN_FCN_BASE = createSpec(
  getOmittedDeclaration("FunFcn"), ["FunIsafcn"], [FUN_CONSTR_ISAFCN])
private let FUN_FCN_WITH_TYPING = createSpec(
  FUN_FCN_BASE.declaration, FUN_FCN_BASE.deps, [FUN_CONSTR_ISAFCN, FUN_TYPING_AXIOM])

private let FUN_EXCEPT_UPDATED = "(\(FUN_EXCEPT) f x y)"
private let FUN_EXCEPT_BASE_AXIOMS = [
  axiom(
    "FunExceptIsafcn", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (\(FUN_ISAFCN) \(FUN_EXCEPT_UPDATED)) :pattern (\(FUN_EXCEPT_UPDATED))))"),
  axiom(
    "FunExceptDomDef", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (= (\(FUN_DOM) \(FUN_EXCEPT_UPDATED)) (\(FUN_DOM) f)) :pattern (\(FUN_EXCEPT_UPDATED))))"),
  axiom(
    "FunExceptAppDef1", [],
    "(forall ((f Idv) (x Idv) (y Idv)) (! (=> (\(MEM) x (\(FUN_DOM) f)) (= (\(FUN_APP) \(FUN_EXCEPT_UPDATED) x) y)) :pattern (\(FUN_EXCEPT_UPDATED))))"),
  axiom(
    "FunExceptAppDef2", [],
    "(forall ((f Idv) (x Idv) (y Idv) (z Idv)) (! (=> (\(MEM) z (\(FUN_DOM) f)) (and (=> (= z x) (= (\(FUN_APP) \(FUN_EXCEPT_UPDATED) z) y)) (=> (distinct z x) (= (\(FUN_APP) \(FUN_EXCEPT_UPDATED) z) (\(FUN_APP) f z))))) :pattern ((\(FUN_APP) \(FUN_EXCEPT_UPDATED) z)) :pattern (\(FUN_EXCEPT_UPDATED) (\(FUN_APP) f z))))"),
]
private let FUN_EXCEPT_BASE = declareSpec(
  "FunExcept", 3, ["Mem", "FunIsafcn", "FunDom", "FunApp"], FUN_EXCEPT_BASE_AXIOMS)

private func preResolveAxioms(_ axioms: [SmtAxiom]) -> [SmtAxiom] {
  axioms.map { entry in
    if let formula = entry.formula, entry.resolvedFormula == nil {
      return axiom(entry.name, entry.args, formula, entry.label, true)
    }
    return entry
  }
}

private let SET_ENUM_SPECS: [SmtSymbolSpec] = (0..<9).map { n in
  declareSpec("SetEnum_\(n)", n, ["Mem"], preResolveAxioms(getEnumeration(n)))
}

private let TUPLE_SPECS_ARITH: [SmtSymbolSpec] = (0..<9).map { count in
  declareSpec(
    "Tuple_\(count)", count,
    count == 0
      ? ["FunIsafcn", "Cast_Int", "Seq", "Len"]
      : ["FunIsafcn", "FunDom", "FunApp", "SetEnum_\(count)", "Cast_Int", "Mem", "Seq", "Len"],
    preResolveAxioms(getTupleAxioms(count, false, true)))
}

private let PRODUCT_SPECS_ARITH: [SmtSymbolSpec] = (0..<9).map { count in
  declareSpec(
    "Product_\(count)", count,
    ["Mem", "Tuple_\(count)", "FunApp", "Cast_Int", "Proj_Int"],
    preResolveAxioms(
      getComponentSet(
        "Product", [.number(count)], tla("Product_\(count)"), tla("Tuple_\(count)"),
        getIntegers(count, true), "t")))
}

private let INT_LIT_0_SYM = tla("IntLit_0")
private let INT_LIT_1_SYM = tla("IntLit_1")
private let STR_LIT_DEPS = ["Mem", "StrSet"]
private let NON_NEG_IS_POS_AXIOM = axiom(
  "NonNegIsPos", [],
  "(forall ((x Idv)) (! (=> (and (\(INT_LTEQ) \(INT_LIT_0_SYM) x) (distinct \(INT_LIT_0_SYM) x)) (\(INT_LTEQ) \(INT_LIT_1_SYM) x)) :pattern ((\(INT_LTEQ) \(INT_LIT_0_SYM) x))))")

private func parseTrailingNonNegInt(_ name: String, _ prefixLen: Int) -> Int {
  let units = Array(name.utf16)
  if units.count <= prefixLen { return -1 }
  var value = 0
  for i in prefixLen..<units.count {
    let c = units[i]
    if c < 48 || c > 57 { return -1 }
    value = value * 10 + Int(c - 48)
  }
  return value
}

private let TRIG_EQ_SET_IDV_SPEC = declareSpec(
  "TrigEq_Set$Idv$", 2, ["SetExtTrigger"],
  [
    axiom(
      "ExtTrigEqDef", [getTypeKey(SET_OF_IDV)],
      "(forall ((x Idv) (y Idv)) (! (= (\(tla("TrigEq_Set$Idv$")) x y) (= x y)) :pattern ((\(tla("TrigEq_Set$Idv$")) x y))))",
      "ExtTrigEqDef \(getTypeName(SET_OF_IDV))", true),
    axiom(
      "ExtTrigEqTrigger", [getTypeKey(IDV)],
      "(forall ((x Idv) (y Idv)) (! (\(SET_EXT_TRIGGER) x y) :pattern ((\(tla("TrigEq_Set$Idv$")) x y))))",
      "ExtTrigEqTrigger \(getTypeName(IDV))", true),
  ], "Bool")

private let intLitNameRegex = try! NSRegularExpression(pattern: "^IntLit_(\\d+)$")

func getSymbolSpec(_ name: String, _ state: inout SmtCollectState) throws -> SmtSymbolSpec {
  if !state.anonymous.isEmpty, let anonymous = state.anonymous[name] {
    return declareSpec(name, anonymous, [], [])
  }
  let isArithmetic = state.encoding.isArithmetic
  if !isArithmetic, let untyped = getUntypedSpec(name) { return untyped }
  if let known = STATIC_SPECS[name] { return known }
  if let typed = TYPED_OPERATOR_SPECS[name] { return typed }
  switch name {
  case "Mem":
    return state.encoding.isSetExtensional ? MEM_SPEC_EXT : MEM_SPEC_NO_EXT
  case "Cap":
    return state.encoding.isSetExtensional ? CAP_SPEC_EXT : CAP_SPEC_NO_EXT
  case "SetSt":
    return state.encoding.isSetExtensional ? SET_ST_SPEC_EXT : SET_ST_SPEC_NO_EXT
  case "SelectSeq":
    return isArithmetic ? SELECT_SEQ_ARITH : SELECT_SEQ_NO_ARITH
  case "FunSet":
    state.isFunSet = true
    return state.isFunConstr ? FUN_SET_WITH_TYPING : FUN_SET_BASE
  case "FunFcn":
    state.isFunConstr = true
    return state.isFunSet ? FUN_FCN_WITH_TYPING : FUN_FCN_BASE
  case "FunExcept":
    state.isExcept = true
    if state.tuples.isEmpty && state.records.isEmpty { return FUN_EXCEPT_BASE }
    return createSpec(
      FUN_EXCEPT_BASE.declaration, FUN_EXCEPT_BASE.deps,
      FUN_EXCEPT_BASE_AXIOMS
        + state.tuples.flatMap { getTupleExcepts($0, isArithmetic) }
        + state.records.flatMap { getRecordExcepts($0) })
  default:
    break
  }
  if name.hasPrefix("StrLit_") {
    let value = String(name.dropFirst(7))
    let symbol = tlaStrLit(value)
    var axioms = [
      groundAxiom(
        "StrLitIsstr", [.string(value)], "(\(MEM) \(symbol) \(STR_SET))")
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
    return createSpec(declare(symbol, 0), STR_LIT_DEPS, axioms)
  }
  if name.hasPrefix("TIntLit_") { return TINT_LIT_SPEC }
  if name.hasPrefix("SetEnum_") {
    let count = parseTrailingNonNegInt(name, 8)
    if count >= 0 {
      if count < SET_ENUM_SPECS.count { return SET_ENUM_SPECS[count] }
      return declareSpec(name, count, ["Mem"], getEnumeration(count))
    }
  }
  if name.hasPrefix("Tuple_") {
    let count = parseTrailingNonNegInt(name, 6)
    if count >= 0 {
      state.tuples.append(count)
      if isArithmetic && !state.isExcept && count < TUPLE_SPECS_ARITH.count {
        return TUPLE_SPECS_ARITH[count]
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
        deps = ["FunIsafcn", "FunDom", "FunApp", "SetEnum_\(count)"] + indexes
          + ["Mem", "Seq", "Len"]
      }
      return declareSpec(
        name, count, deps, getTupleAxioms(count, state.isExcept, isArithmetic))
    }
  }
  if name.hasPrefix("Product_") {
    let count = parseTrailingNonNegInt(name, 8)
    if count >= 0 {
      if isArithmetic && count < PRODUCT_SPECS_ARITH.count {
        return PRODUCT_SPECS_ARITH[count]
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
            forall(["a", "b"], "(\(SET_EXT_TRIGGER) a b)", [
              ["(\(IS_SET_OF) a)", "(\(IS_SET_OF) b)"]
            ])),
        ])
    }
  }
  let symbol = tla(name)
  if name.hasPrefix("IntLit_") {
    let ns = name as NSString
    if let match = intLitNameRegex.firstMatch(
      in: name, range: NSRange(location: 0, length: ns.length))
    {
      let value = ns.substring(with: match.range(at: 1))
      let bigVal = Int64(value) ?? 0
      let isPositivityNeeded = value == "0" && !isArithmetic
      var axioms = [
        groundAxiom("IntLitIsint", [.bigint(bigVal)], "(\(MEM) \(symbol) \(INT_SET))"),
        groundAxiom(
          "IntLitZeroCmp", [.bigint(bigVal)],
          value == "0"
            ? "(\(INT_LTEQ) \(symbol) \(INT_LIT_0_SYM))"
            : "(\(INT_LTEQ) \(INT_LIT_0_SYM) \(symbol))"),
      ]
      for index in 0..<state.integers.count {
        axioms.append(
          groundAxiom(
            "IntLitDistinct",
            [.bigint(Int64(state.integers[index]) ?? 0), .bigint(bigVal)],
            "(distinct \(state.integerSymbols[index]) \(symbol))"))
      }
      if isPositivityNeeded { axioms.append(NON_NEG_IS_POS_AXIOM) }
      state.integers.append(value)
      state.integerSymbols.append(symbol)
      return createSpec(
        declare(symbol, 0),
        ["Mem", "IntSet", "IntLit_0", "IntLteq"] + (isPositivityNeeded ? ["IntLit_1"] : []),
        axioms)
    }
  }
  if name.hasPrefix("TrigEq_") {
    let customType = state.setTypes[name]
    if customType == nil && name == "TrigEq_Set$Idv$" { return TRIG_EQ_SET_IDV_SPEC }
    let type = customType ?? SET_OF_IDV
    let element: SmtType
    if case .set(let inner) = type { element = inner } else { element = IDV }
    return declareSpec(
      name, 2, ["SetExtTrigger"],
      [
        axiom(
          "ExtTrigEqDef", [getTypeKey(type)],
          "(forall ((x Idv) (y Idv)) (! (= (\(symbol) x y) (= x y)) :pattern ((\(symbol) x y))))",
          "ExtTrigEqDef \(getTypeName(type))"),
        axiom(
          "ExtTrigEqTrigger", [getTypeKey(element)],
          "(forall ((x Idv) (y Idv)) (! (\(SET_EXT_TRIGGER) x y) :pattern ((\(symbol) x y))))",
          "ExtTrigEqTrigger \(getTypeName(element))"),
      ], "Bool")
  }
  if name.hasPrefix("Record_") {
    if let record = state.recordFields[String(name.dropFirst(7))] {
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
    if let record = state.recordFields[String(name.dropFirst(10))] {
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
