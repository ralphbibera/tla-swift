import Foundation

func getSetStAxioms(_ name: String, _ free: [String], _ body: String, _ variable: String) -> [SmtAxiom] {
  let set = call(name, ["a"] + free)
  return [
    axiom(
      "SetStDef", [],
      forall(
        free + ["a", "x"],
        "(= (\(MEM) x \(set)) (and (\(MEM) x a) \(replaceToken(body, variable, "x"))))",
        [["(\(MEM) x \(set))"], ["(\(MEM) x a)", set]]))
  ]
}

func getSetOfAxioms(
  _ name: String, _ free: [String], _ element: String, _ bound: [String]
) -> [SmtAxiom] {
  let count = bound.count
  let sets = getSmtNames("a", count)
  let variables = getSmtNames("y", count)
  var value = element
  for (index, variable) in bound.enumerated() {
    value = replaceToken(value, variable, variables[index])
  }
  let set = call(name, sets + free)
  let guards = variables.enumerated().map { index, variable in
    "(\(MEM) \(variable) \(sets[index]))"
  }
  let single = count == 1 ? ["a"] : sets
  let asserted = call(name, single + free)
  return [
    axiom(
      "SetOfIntro", [.number(count)],
      forall(
        free + sets + variables,
        "(=> \(conjoin(guards)) (\(MEM) \(value) \(set)))",
        [[value, set], [set] + guards])),
    axiom(
      "SetOfElim", [.number(count)],
      forall(
        free + sets + ["x"],
        "(=> (\(MEM) x \(set)) (exists (\(getBinders(variables))) \(conjoin(guards + ["(= x \(value))"]))))",
        [["(\(MEM) x \(set))"]])),
    axiom(
      "AssertIsSetOf", [.number(count)],
      forall(free + single, "(\(IS_SET_OF) \(asserted))", [[asserted]])),
  ]
}

func getFunctionAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String, _ axioms: Set<String>
) -> [SmtAxiom] {
  let value = call(name, ["a"] + free)
  let result = replaceToken(body, variable, "x")
  let typingKey = getAxiomKey(axiom("FunTyping", [], nil))
  var typing: [SmtAxiom] = []
  if axioms.contains(typingKey) {
    typing = [
      axiom(
        "FunTyping", [],
        forall(
          free + ["a", "b"],
          "(=> (forall ((x Idv)) (=> (\(MEM) x a) (\(MEM) \(result) b))) (\(MEM) \(value) (\(FUN_SET) a b)))",
          [[value, "(\(FUN_SET) a b)"]]))
    ]
  }
  return [
    axiom(
      "FunConstrIsafcn", [],
      forall(free + ["a"], "(\(FUN_ISAFCN) \(value))", [[value]])),
    axiom(
      "FunDomDef", [],
      forall(free + ["a"], "(= (\(FUN_DOM) \(value)) a)", [[value]])),
    axiom(
      "FunAppDef", [],
      forall(
        free + ["a", "x"],
        "(=> (\(MEM) x a) (= (\(FUN_APP) \(value) x) \(result)))",
        [["(\(FUN_APP) \(value) x)"], ["(\(MEM) x a)", value]])),
  ] + typing
}

func getChooseAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String
) -> [SmtAxiom] {
  [
    axiom(
      "ChooseDef", [],
      forall(
        free + ["x"],
        "(=> \(replaceToken(body, variable, "x")) \(replaceToken(body, variable, call(name, free))))"))
  ]
}

func getSelectSeqAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String, _ isArithmetic: Bool
) -> [SmtAxiom] {
  func select(_ sequence: String) -> String { call(name, [sequence] + free) }
  func test(_ term: String) -> String { replaceToken(body, variable, term) }
  let appended = select("(\(APPEND) s x)")
  return [
    axiom(
      "SeqSelectseqTyping", [],
      forall(
        free + ["a", "s"],
        "(=> (\(MEM) s (\(SEQ) a)) (\(MEM) \(select("s")) (\(SEQ) a)))",
        [["(\(MEM) s (\(SEQ) a))", select("s")]])),
    axiom(
      "SeqSelectseqLen", [],
      forall(
        free + ["s"],
        "(=> (\(MEM) (\(LEN) s) \(NAT_SET)) \(isArithmetic ? "(<= (\(PROJ_INT) (\(LEN) \(select("s")))) (\(PROJ_INT) (\(LEN) s)))" : "(\(INT_LTEQ) (\(LEN) \(select("s"))) (\(LEN) s))"))",
        [[select("s")]])),
    axiom(
      "SeqSelectseqNil", [],
      forall(free, "(= \(select(TUPLE_0)) \(TUPLE_0))")),
    axiom(
      "SeqSelectseqApp", [],
      forall(
        free + ["s", "x"],
        "(=> (\(MEM) x (\(FUN_DOM) \(select("s")))) \(test("(\(FUN_APP) \(select("s")) x)")))",
        [["(\(FUN_APP) \(select("s")) x)"]])),
    axiom(
      "SeqSelectseqAppend", [],
      forall(
        free + ["s", "x"],
        "(and (=> \(test("x")) (= \(appended) (\(APPEND) \(select("s")) x))) (=> (not \(test("x"))) (= \(appended) \(select("s")))))",
        [[appended]])),
  ]
}
