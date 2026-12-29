/// tla-ts src/prover/smt/axioms.ts

struct RecordFields {
  var suffix: String
  var fields: [String]
}

let typedOperators: [String: (String, Int)] = [
  "IntPlus": ("+", 2),
  "IntMinus": ("-", 2),
  "IntTimes": ("*", 2),
  "IntUminus": ("-", 1),
  "IntQuotient": ("div", 2),
  "IntRemainder": ("mod", 2),
  "IntLteq": ("<=", 2),
]

func getTyping(_ name: String) -> Axiom {
  guard let operatorSpec = typedOperators[name] else {
    return axiom("Typing", [], nil, "Typing T\(name)")
  }
  let op = operatorSpec.0
  let arity = operatorSpec.1
  let isGuarded = op == "div" || op == "mod"
  let variables = arity == 1 ? ["x1"] : isGuarded ? ["x", "y"] : ["x1", "x2"]
  let left = call(tla(name), variables.map { "(\(castInt) \($0))" })
  let right: String
  if op == "<=" {
    right = "(<= \(variables.joined(separator: " ")))"
  } else {
    right = "(\(castInt) (\(op) \(variables.joined(separator: " "))))"
  }
  let equality = "(= \(left) \(right))"
  let formula = forall(
    variables, isGuarded ? "(=> (> y 0) \(equality))" : equality, [[left]], "Int")
  return axiom(
    "Typing", [.number(typedSymbols.firstIndex(of: "T\(name)") ?? -1)], formula,
    "Typing T\(name)")
}

func getEnumeration(_ count: Int) -> [Axiom] {
  let symbol = tla("SetEnum_\(count)")
  let elements = getNames("a", count)
  let set = call(symbol, elements)
  let elim = axiom(
    "EnumDefElim", [.number(count)],
    forall(
      elements + ["x"],
      count == 0
        ? "(not (\(mem) x \(set)))"
        : "(=> (\(mem) x \(set)) \(disjoin(elements.map { "(= x \($0))" })))",
      [["(\(mem) x \(set))"]]))
  if count == 0 { return [elim] }
  let intro = axiom(
    "EnumDefIntro", [.number(count)],
    forall(
      elements,
      conjoin(elements.map { "(\(mem) \($0) \(set))" }),
      [[set]]))
  return [intro, elim]
}

func getNumeral(_ value: Int, _ isArithmetic: Bool) -> String {
  isArithmetic ? "(\(castInt) \(value))" : tla("IntLit_\(value)")
}

func getIntegers(_ count: Int, _ isArithmetic: Bool) -> [String] {
  (0..<max(0, count)).map { getNumeral($0 + 1, isArithmetic) }
}

func getFieldKeys(_ fields: [String]) -> [String] {
  fields.map { tla("StrLit_\($0)") }
}

private func getComponentExcepts(
  _ prefix: String, _ args: [AxiomArgument], _ symbol: String, _ keys: [String]
) -> [Axiom] {
  let elements = getNames("x", keys.count)
  return keys.enumerated().map { index, key in
    let updated = "(\(funExcept) \(call(symbol, elements)) \(key) x)"
    let replaced = elements.enumerated().map { position, element in
      position == index ? "x" : element
    }
    return axiom(
      "\(prefix)Except",
      args + [.number(index + 1)],
      forall(elements + ["x"], "(= \(updated) \(call(symbol, replaced)))", [[updated]]))
  }
}

func getTupleExcepts(_ count: Int, _ isArithmetic: Bool) -> [Axiom] {
  getComponentExcepts(
    "Tup", [.number(count)], tla("Tuple_\(count)"), getIntegers(count, isArithmetic))
}

func getRecordExcepts(_ record: RecordFields) -> [Axiom] {
  getComponentExcepts(
    "Rec", [.array(record.fields.map { .string($0) })], tla("Record_\(record.suffix)"),
    getFieldKeys(record.fields))
}

private func getComponentFunction(
  _ prefix: String, _ args: [AxiomArgument], _ symbol: String, _ keys: [String]
) -> [Axiom] {
  let elements = getNames("x", keys.count)
  let value = call(symbol, elements)
  let isafcn = axiom(
    "\(prefix)Isafcn", args,
    forall(elements, "(\(funIsafcn) \(value))", [[value]]))
  if keys.isEmpty { return [isafcn] }
  return [
    isafcn,
    axiom(
      "\(prefix)DomDef", args,
      forall(
        elements,
        "(= (\(funDom) \(value)) \(call(tla("SetEnum_\(keys.count)"), keys)))",
        [[value]])),
    axiom(
      "\(prefix)AppDef", args,
      forall(
        elements,
        conjoin(
          keys.enumerated().map { index, key in
            "(= (\(funApp) \(value) \(key)) \(elements[index]))"
          }),
        [[value]])),
  ]
}

func getTupleAxioms(_ count: Int, _ isExcept: Bool, _ isArithmetic: Bool) -> [Axiom] {
  let symbol = tla("Tuple_\(count)")
  let elements = getNames("x", count)
  let value = call(symbol, elements)
  var result = getComponentFunction(
    "Tup", [.number(count)], symbol, getIntegers(count, isArithmetic))
  result.append(
    axiom(
      "SeqTupTyping", [.number(count)],
      forall(
        ["a"] + elements,
        count == 0
          ? "(\(mem) \(value) (\(seq) a))"
          : "(=> \(conjoin(elements.map { "(\(mem) \($0) a)" })) (\(mem) \(value) (\(seq) a)))",
        [elements.map { "(\(mem) \($0) a)" } + [value]])))
  result.append(
    axiom(
      "SeqTupLen", [.number(count)],
      forall(
        elements, "(= (\(len) \(value)) \(getNumeral(count, isArithmetic)))", [[value]])))
  if isExcept { result.append(contentsOf: getTupleExcepts(count, isArithmetic)) }
  return result
}

func getRecordAxioms(_ record: RecordFields, _ isExcept: Bool) -> [Axiom] {
  var result = getComponentFunction(
    "Rec", [.array(record.fields.map { .string($0) })], tla("Record_\(record.suffix)"),
    getFieldKeys(record.fields))
  if isExcept { result.append(contentsOf: getRecordExcepts(record)) }
  return result
}

func getComponentSet(
  _ name: String, _ args: [AxiomArgument], _ set: String, _ value: String,
  _ keys: [String], _ variable: String
) -> [Axiom] {
  let sets = getNames("s", keys.count)
  let elements = getNames("x", keys.count)
  let members = call(set, sets)
  let built = call(value, elements)
  let projections = keys.map { "(\(funApp) \(variable) \($0))" }
  return [
    axiom(
      "\(name)Intro", args,
      forall(
        sets + elements,
        "(=> \(conjoin(elements.enumerated().map { index, element in "(\(mem) \(element) \(sets[index]))" })) (\(mem) \(built) \(members)))",
        [[built, members]])),
    axiom(
      "\(name)Elim", args,
      forall(
        sets + [variable],
        "(=> (\(mem) \(variable) \(members)) \(conjoin(["(= \(variable) \(call(value, projections)))"] + projections.enumerated().map { index, projection in "(\(mem) \(projection) \(sets[index]))" })))",
        [["(\(mem) \(variable) \(members))"]])),
  ]
}
