/// tla-ts src/prover/smt/instances.ts

func getSetStAxioms(_ name: String, _ free: [String], _ body: String, _ variable: String) -> [Axiom]
{
  let set = call(name, ["a"] + free)
  return [
    axiom(
      "SetStDef", [],
      forall(
        free + ["a", "x"],
        "(= (\(mem) x \(set)) (and (\(mem) x a) \(replaceToken(body, variable, "x"))))",
        [["(\(mem) x \(set))"], ["(\(mem) x a)", set]]))
  ]
}

func getSetOfAxioms(
  _ name: String, _ free: [String], _ element: String, _ bound: [String]
) -> [Axiom] {
  let count = bound.count
  let sets = getNames("a", count)
  let variables = getNames("y", count)
  var value = element
  for (index, variable) in bound.enumerated() {
    value = replaceToken(value, variable, variables[index])
  }
  let set = call(name, sets + free)
  let guards = variables.enumerated().map { index, variable in
    "(\(mem) \(variable) \(sets[index]))"
  }
  let single = count == 1 ? ["a"] : sets
  let asserted = call(name, single + free)
  return [
    axiom(
      "SetOfIntro", [.number(count)],
      forall(
        free + sets + variables,
        "(=> \(conjoin(guards)) (\(mem) \(value) \(set)))",
        [[value, set], [set] + guards])),
    axiom(
      "SetOfElim", [.number(count)],
      forall(
        free + sets + ["x"],
        "(=> (\(mem) x \(set)) (exists (\(getBinders(variables))) \(conjoin(guards + ["(= x \(value))"]))))",
        [["(\(mem) x \(set))"]])),
    axiom(
      "AssertIsSetOf", [.number(count)],
      forall(free + single, "(\(isSetOf) \(asserted))", [[asserted]])),
  ]
}

func getFunctionAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String, _ axioms: Set<String>
) -> [Axiom] {
  let value = call(name, ["a"] + free)
  let result = replaceToken(body, variable, "x")
  let typingKey = getAxiomKey(axiom("FunTyping", [], nil))
  var typing: [Axiom] = []
  if axioms.contains(typingKey) {
    typing = [
      axiom(
        "FunTyping", [],
        forall(
          free + ["a", "b"],
          "(=> (forall ((x Idv)) (=> (\(mem) x a) (\(mem) \(result) b))) (\(mem) \(value) (\(funSet) a b)))",
          [[value, "(\(funSet) a b)"]]))
    ]
  }
  return [
    axiom(
      "FunConstrIsafcn", [],
      forall(free + ["a"], "(\(funIsafcn) \(value))", [[value]])),
    axiom(
      "FunDomDef", [],
      forall(free + ["a"], "(= (\(funDom) \(value)) a)", [[value]])),
    axiom(
      "FunAppDef", [],
      forall(
        free + ["a", "x"],
        "(=> (\(mem) x a) (= (\(funApp) \(value) x) \(result)))",
        [["(\(funApp) \(value) x)"], ["(\(mem) x a)", value]])),
  ] + typing
}

func getChooseAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String
) -> [Axiom] {
  [
    axiom(
      "ChooseDef", [],
      forall(
        free + ["x"],
        "(=> \(replaceToken(body, variable, "x")) \(replaceToken(body, variable, call(name, free))))"
      ))
  ]
}

func getSelectSeqAxioms(
  _ name: String, _ free: [String], _ body: String, _ variable: String, _ isArithmetic: Bool
) -> [Axiom] {
  func select(_ sequence: String) -> String { call(name, [sequence] + free) }
  func test(_ term: String) -> String { replaceToken(body, variable, term) }
  let appended = select("(\(append) s x)")
  return [
    axiom(
      "SeqSelectseqTyping", [],
      forall(
        free + ["a", "s"],
        "(=> (\(mem) s (\(seq) a)) (\(mem) \(select("s")) (\(seq) a)))",
        [["(\(mem) s (\(seq) a))", select("s")]])),
    axiom(
      "SeqSelectseqLen", [],
      forall(
        free + ["s"],
        "(=> (\(mem) (\(len) s) \(natSet)) \(isArithmetic ? "(<= (\(projInt) (\(len) \(select("s")))) (\(projInt) (\(len) s)))" : "(\(intLteq) (\(len) \(select("s"))) (\(len) s))"))",
        [[select("s")]])),
    axiom(
      "SeqSelectseqNil", [],
      forall(free, "(= \(select(tuple0)) \(tuple0))")),
    axiom(
      "SeqSelectseqApp", [],
      forall(
        free + ["s", "x"],
        "(=> (\(mem) x (\(funDom) \(select("s")))) \(test("(\(funApp) \(select("s")) x)")))",
        [["(\(funApp) \(select("s")) x)"]])),
    axiom(
      "SeqSelectseqAppend", [],
      forall(
        free + ["s", "x"],
        "(and (=> \(test("x")) (= \(appended) (\(append) \(select("s")) x))) (=> (not \(test("x"))) (= \(appended) \(select("s")))))",
        [[appended]])),
  ]
}
