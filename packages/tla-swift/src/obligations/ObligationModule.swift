/// tla-ts src/obligations/module.ts

struct ObligationModuleDeclaration {
  var name: String
  var shape: Int
}

enum MutateMode: String {
  case use = "Use"
  case hide = "Hide"
}

enum ObligationModuleUnitCore {
  case constants(declarations: [ObligationModuleDeclaration])
  case recursives(declarations: [ObligationModuleDeclaration])
  case variables(names: [String])
  case definition(
    definition: Defn, whereDefined: WhereDefined, visibility: Visibility, isLocal: Bool)
  case axiom(name: String?, expression: Expr)
  case theorem(name: String?, sequent: Sequent, axiomCount: Int, proof: ObligationProof)
  case submod(module: Mule)
  case mutate(mode: MutateMode, usable: Usable)
  case anoninst(instance: InstanceDefinition, isLocal: Bool)
}

struct ObligationModuleUnit {
  var core: ObligationModuleUnitCore
  var location: Locus?
}

struct Mule {
  var name: String
  var extendees: [String]
  var extendeeLocations: [Locus]?
  var body: [ObligationModuleUnit]
  var isImportant: Bool
  var isStandard: Bool?
  var depth: Int?
  var location: Locus?
}

struct NamedSequent {
  var hyps: [Hyp]
  var sequent: Sequent
}

private func defineBuiltin(_ arity: Int, _ name: String, _ builtin: ProofBuiltin)
  -> ObligationModuleUnit
{
  let body: Expr
  if arity == 0 {
    body = Expr(.internal(builtin))
  } else {
    let params = (0..<arity).map { index in
      ProofParam(name: "x\(index + 1)", shape: 0, location: nil)
    }
    let args = (0..<arity).map { index in
      Expr(.ix(arity - index))
    }
    body = Expr(
      .lambda(params: params, body: Expr(.apply(operator: Expr(.internal(builtin)), args: args))))
  }
  return ObligationModuleUnit(
    core: .definition(
      definition: Defn(.operator(name: name, body: body, shouldBindSelf: false)),
      whereDefined: .builtin, visibility: .visible, isLocal: false),
    location: nil)
}

nonisolated(unsafe) private let naturals: [ObligationModuleUnit] = [
  defineBuiltin(0, "Nat", .nat),
  defineBuiltin(2, "+", .plus),
  defineBuiltin(2, "-", .minus),
  defineBuiltin(2, "*", .times),
  defineBuiltin(2, "^", .exp),
  defineBuiltin(2, "<", .lt),
  defineBuiltin(2, ">", .gt),
  defineBuiltin(2, "=<", .lteq),
  defineBuiltin(2, ">=", .gteq),
  defineBuiltin(2, "%", .remainder),
  defineBuiltin(2, "\\div", .quotient),
  defineBuiltin(2, "..", .range),
]

nonisolated(unsafe) private let integers: [ObligationModuleUnit] =
  naturals + [
    defineBuiltin(0, "Int", .int),
    defineBuiltin(1, "-.", .uminus),
  ]

nonisolated(unsafe) private let reals: [ObligationModuleUnit] =
  integers + [
    defineBuiltin(0, "Real", .real),
    defineBuiltin(2, "/", .ratio),
    defineBuiltin(0, "Infinity", .infinity),
  ]

nonisolated(unsafe) private let sequences: [ObligationModuleUnit] = [
  defineBuiltin(1, "Seq", .seq),
  defineBuiltin(1, "Len", .len),
  defineBuiltin(2, "BSeq", .bSeq),
  defineBuiltin(2, "\\o", .cat),
  defineBuiltin(2, "Append", .append),
  defineBuiltin(1, "Head", .head),
  defineBuiltin(1, "Tail", .tail),
  defineBuiltin(3, "SubSeq", .subSeq),
  defineBuiltin(2, "SelectSeq", .selectSeq),
]

nonisolated(unsafe) private let tlc: [ObligationModuleUnit] = [
  defineBuiltin(2, "Print", .print),
  defineBuiltin(1, "PrintT", .printT),
  defineBuiltin(2, "Assert", .assert),
  defineBuiltin(0, "JavaTime", .javaTime),
  defineBuiltin(1, "TLCGet", .tlcGet),
  defineBuiltin(2, "TLCSet", .tlcSet),
  defineBuiltin(2, ":>", .oneArg),
  defineBuiltin(2, "@@", .extend),
  defineBuiltin(1, "Permutations", .permutations),
  defineBuiltin(2, "SortSeq", .sortSeq),
  defineBuiltin(1, "RandomElement", .randomElement),
  defineBuiltin(0, "Any", .any),
  defineBuiltin(1, "ToString", .toString),
]

private func getStandardModule(_ name: String, _ body: [ObligationModuleUnit]) -> Mule {
  Mule(
    name: name, extendees: [], extendeeLocations: nil, body: body, isImportant: false,
    isStandard: true, depth: nil, location: nil)
}

nonisolated(unsafe) let obligationStandardModules: OrderedMap<String, Mule> = OrderedMap([
  (key: "Naturals", value: getStandardModule("Naturals", naturals)),
  (key: "Integers", value: getStandardModule("Integers", integers)),
  (key: "Reals", value: getStandardModule("Reals", reals)),
  (key: "Sequences", value: getStandardModule("Sequences", sequences)),
  (key: "TLC", value: getStandardModule("TLC", tlc)),
])

func getUnitHyps(_ unit: ObligationModuleUnit) throws -> [Hyp] {
  let location = unit.location
  switch unit.core {
  case .constants(let declarations):
    return declarations.map { declaration in
      let fresh = getFresh(declaration.name, .constant, declaration.shape)
      return Hyp(fresh.core, location)
    }
  case .recursives(let declarations):
    return declarations.map { declaration in
      getDefinitionHyp(
        Defn(.recursive(name: declaration.name, shape: declaration.shape), location),
        .user, .hidden, false, location)
    }
  case .variables(let names):
    return names.map { name in Hyp(.flex(name: name), location) }
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    return [getDefinitionHyp(definition, whereDefined, visibility, isLocal, location)]
  case .axiom(let name, let expression):
    guard let name else { return [getFact(expression, .hidden, .always, location)] }
    return getNamedFact(name, expression, location)
  case .theorem(let name, let sequent, let axiomCount, _):
    let sliced =
      axiomCount >= sequent.context.count
      ? [] : Array(sequent.context[max(0, axiomCount)...])
    let shifted = try substituteSequent(
      shift(0 &- axiomCount), Sequent(context: sliced, active: sequent.active))
    let expression = placeAt(exprifySequent(shifted), ExprProps(location: location))
    guard let name else { return [getFact(expression, .hidden, .always, location)] }
    return getNamedFact(name, expression, location)
  case .mutate(let mode, let usable):
    guard mode == .use else { return [] }
    return try usable.facts.enumerated().map { index, fact in
      getFact(try shiftExpr(index, fact), .visible, .always, location)
    }
  case .submod, .anoninst:
    return []
  }
}

func getHypSize(_ unit: ObligationModuleUnit) -> Int {
  switch unit.core {
  case .constants(let declarations), .recursives(let declarations):
    return declarations.count
  case .variables(let names):
    return names.count
  case .definition:
    return 1
  case .axiom(let name, _), .theorem(let name, _, _, _):
    return name == nil ? 1 : 2
  case .mutate(let mode, let usable):
    return mode == .use ? usable.facts.count : 0
  case .submod, .anoninst:
    return 0
  }
}

private func getNamedFact(_ name: String, _ expression: Expr, _ location: Locus?) -> [Hyp] {
  [
    getDefinitionHyp(
      Defn(.operator(name: name, body: expression, shouldBindSelf: false), location),
      .user, .visible, false, location),
    getFact(Expr(.ix(1), ExprProps(location: location)), .hidden, .always, location),
  ]
}

private func getExports(_ module: Mule) -> [ObligationModuleUnit] {
  var out: [ObligationModuleUnit] = []
  for unit in module.body {
    switch unit.core {
    case .definition(let definition, let whereDefined, let visibility, let isLocal):
      out.append(
        ObligationModuleUnit(
          core: .definition(
            definition: definition, whereDefined: isLocal ? .builtin : whereDefined,
            visibility: visibility, isLocal: isLocal),
          location: unit.location))
    case .mutate:
      break
    case .theorem(let name, let sequent, let axiomCount, _):
      out.append(
        ObligationModuleUnit(
          core: .theorem(
            name: name, sequent: sequent, axiomCount: axiomCount,
            proof: ObligationProof(.omitted(.elsewhere), ProofProps(location: unit.location))),
          location: unit.location))
    case .submod(var submodule):
      submodule.body = getExports(submodule)
      out.append(ObligationModuleUnit(core: .submod(module: submodule), location: unit.location))
    default:
      out.append(unit)
    }
  }
  return out
}

func flatten(
  _ modules: OrderedMap<String, Mule>, _ module: Mule, _ seen: OrderedSet<String>,
  _ extending: OrderedSet<String>? = nil
) throws -> Mule {
  let activeExtending = extending ?? OrderedSet([module.name])
  var extensionUnits: [ObligationModuleUnit] = []
  for name in module.extendees {
    if seen.has(name) { continue }
    if activeExtending.has(name) { throw TlapmBugError("Stack overflow") }
    guard let extended = modules.get(name) else {
      throw TlaProofError("Module \"\(name)\" unknown")
    }
    let nextExtending = OrderedSet(activeExtending.items)
    nextExtending.add(name)
    let flattened = try flatten(modules, extended, seen, nextExtending)
    extensionUnits.append(contentsOf: getExports(flattened))
    seen.add(name)
  }
  var body: [ObligationModuleUnit] = []
  let combined = extensionUnits + module.body
  body.reserveCapacity(combined.count)
  for unit in combined {
    if case .submod(let submodule) = unit.core {
      let flattened = try flatten(modules, submodule, OrderedSet())
      body.append(ObligationModuleUnit(core: .submod(module: flattened), location: unit.location))
    } else {
      body.append(unit)
    }
  }
  var result = module
  result.body = body
  return result
}

private enum DependencyWork {
  case expr(Expr)
  case defn(Defn)
  case hyp(Hyp)
  case sequent(Sequent)
  case bound(ProofBound)
  case selector(ProofSelector)
  case exceptPoint(ExceptPoint)
  case exceptSpec(ExceptSpec)
  case field(ProofField)
  case caseArm(ProofCaseArm)
  case instance(InstanceDefinition)
}

func getDependencies(_ module: Mule) throws
  -> (
    dependencies: [String], locations: OrderedMap<String, Locus?>,
    submodules: OrderedMap<String, Mule>
  )
{
  let dependencies = OrderedMap<String, Locus?>()
  func addDependency(_ name: String, _ location: Locus?) {
    if !dependencies.has(name) { dependencies.set(name, location) }
  }
  func addExtendees(_ extending: Mule) {
    for (index, name) in extending.extendees.enumerated() {
      let location =
        extending.extendeeLocations.flatMap { $0.indices.contains(index) ? $0[index] : nil }
      addDependency(name, location)
    }
  }
  let submodules = OrderedMap<String, Mule>()
  var pending: [DependencyWork] = []

  func drain() {
    while let item = pending.popLast() {
      switch item {
      case .instance(let instance):
        addDependency(instance.module, instance.location)
        for substitution in instance.substitutions.reversed() {
          pending.append(.expr(substitution.expression))
        }
      case .sequent(let sequent):
        pending.append(.expr(sequent.active))
        for hyp in sequent.context.reversed() { pending.append(.hyp(hyp)) }
      case .hyp(let hyp):
        switch hyp.core {
        case .fresh(let fresh):
          if let domain = fresh.domain { pending.append(.expr(domain)) }
        case .flex:
          break
        case .defn(let defn):
          pending.append(.defn(defn.definition))
        case .fact(let fact):
          pending.append(.expr(fact.expression))
        }
      case .defn(let defn):
        switch defn.core {
        case .recursive:
          break
        case .operator(_, let body, _), .bpragma(_, let body, _):
          pending.append(.expr(body))
        case .instance(_, let instance):
          pending.append(.instance(instance))
        }
      case .bound(let bound):
        if case .domain(let expression) = bound.domain { pending.append(.expr(expression)) }
      case .selector(let selector):
        switch selector {
        case .instance(let args), .label(_, let args):
          for arg in args.reversed() { pending.append(.expr(arg)) }
        default:
          break
        }
      case .exceptPoint(let point):
        if case .apply(let expression) = point { pending.append(.expr(expression)) }
      case .exceptSpec(let spec):
        pending.append(.expr(spec.value))
        for point in spec.trail.reversed() { pending.append(.exceptPoint(point)) }
      case .field(let field):
        pending.append(.expr(field.value))
      case .caseArm(let arm):
        pending.append(.expr(arm.body))
        pending.append(.expr(arm.condition))
      case .expr(let expression):
        pushExprChildren(expression, &pending)
      }
    }
  }

  func addInstances(_ unit: ObligationModuleUnit) {
    switch unit.core {
    case .constants, .recursives, .variables, .submod:
      break
    case .definition(let definition, _, _, _):
      pending.append(.defn(definition))
    case .axiom(_, let expression):
      pending.append(.expr(expression))
    case .theorem(_, let sequent, _, _):
      pending.append(.sequent(sequent))
    case .mutate(_, let usable):
      for fact in usable.facts.reversed() { pending.append(.expr(fact)) }
    case .anoninst(let instance, _):
      pending.append(.instance(instance))
    }
    drain()
  }

  func visit(_ unit: ObligationModuleUnit) {
    if case .mutate(let mode, _) = unit.core, mode == .hide { return }
    guard case .submod(let submodule) = unit.core else {
      addInstances(unit)
      return
    }
    submodules.set(submodule.name, submodule)
    addExtendees(submodule)
    for item in submodule.body { visit(item) }
  }

  for item in module.body { visit(item) }
  for entry in submodules.entries { dependencies.delete(entry.key) }
  addExtendees(module)
  let sorted = try ArraySort.sort(dependencies.entries.map(\.key), compareNames)
  return (dependencies: sorted, locations: dependencies, submodules: submodules)
}

private func pushExprChildren(_ expression: Expr, _ pending: inout [DependencyWork]) {
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at:
    break
  case .lambda(_, let body):
    pending.append(.expr(body))
  case .sequent(let sequent):
    pending.append(.sequent(sequent))
  case .bang(let inner, let selectors):
    for selector in selectors.reversed() { pending.append(.selector(selector)) }
    pending.append(.expr(inner))
  case .apply(let op, let args):
    for arg in args.reversed() { pending.append(.expr(arg)) }
    pending.append(.expr(op))
  case .with(let inner, _):
    pending.append(.expr(inner))
  case .ifThenElse(let condition, let consequent, let alternative):
    pending.append(.expr(alternative))
    pending.append(.expr(consequent))
    pending.append(.expr(condition))
  case .list(_, let items):
    for item in items.reversed() { pending.append(.expr(item)) }
  case .letIn(let definitions, let body):
    pending.append(.expr(body))
    for definition in definitions.reversed() { pending.append(.defn(definition)) }
  case .quant(_, let bounds, let body):
    pending.append(.expr(body))
    for bound in bounds.reversed() { pending.append(.bound(bound)) }
  case .tquant(_, _, let body):
    pending.append(.expr(body))
  case .choose(_, let domain, let body):
    pending.append(.expr(body))
    if let domain { pending.append(.expr(domain)) }
  case .setSt(_, let domain, let body):
    pending.append(.expr(body))
    pending.append(.expr(domain))
  // tlapm visits the bounds of a set comprehension before its element.
  case .setOf(let element, let bounds):
    pending.append(.expr(element))
    for bound in bounds.reversed() { pending.append(.bound(bound)) }
  case .setEnum(let elements), .tuple(let elements):
    for element in elements.reversed() { pending.append(.expr(element)) }
  case .product(let factors):
    for factor in factors.reversed() { pending.append(.expr(factor)) }
  case .fcn(let bounds, let body):
    pending.append(.expr(body))
    for bound in bounds.reversed() { pending.append(.bound(bound)) }
  case .fcnApp(let function, let args):
    for arg in args.reversed() { pending.append(.expr(arg)) }
    pending.append(.expr(function))
  case .arrow(let domain, let range):
    pending.append(.expr(range))
    pending.append(.expr(domain))
  case .rect(let fields), .record(let fields):
    for field in fields.reversed() { pending.append(.field(field)) }
  case .except(let function, let specs):
    for spec in specs.reversed() { pending.append(.exceptSpec(spec)) }
    pending.append(.expr(function))
  case .dot(let inner, _):
    pending.append(.expr(inner))
  case .sub(_, let action, let subscriptExpr), .tsub(_, let action, let subscriptExpr):
    pending.append(.expr(subscriptExpr))
    pending.append(.expr(action))
  case .fair(_, let subscriptExpr, let action):
    pending.append(.expr(action))
    pending.append(.expr(subscriptExpr))
  case .caseOf(let arms, let other):
    if let other { pending.append(.expr(other)) }
    for arm in arms.reversed() { pending.append(.caseArm(arm)) }
  case .parens(let inner, _):
    pending.append(.expr(inner))
  }
}

func compareNames(_ left: String, _ right: String) -> Int {
  let leftUnits = left.utf16
  let rightUnits = right.utf16
  var leftIndex = leftUnits.startIndex
  var rightIndex = rightUnits.startIndex
  while leftIndex < leftUnits.endIndex && rightIndex < rightUnits.endIndex {
    let l = leftUnits[leftIndex]
    let r = rightUnits[rightIndex]
    if l < r { return -1 }
    if l > r { return 1 }
    leftIndex = leftUnits.index(after: leftIndex)
    rightIndex = rightUnits.index(after: rightIndex)
  }
  if leftIndex < leftUnits.endIndex { return 1 }
  if rightIndex < rightUnits.endIndex { return -1 }
  return 0
}

private func substituteUsable(_ substitution: ObligationSubstitution, _ usable: Usable) throws
  -> Usable
{
  let facts = try substituteExprs(substitution, usable.facts)
  let defs = try usable.defs.map { def -> UseDef in
    guard case .dx(let index) = def.core else { return def }
    let substituted = try substituteExpr(substitution, Expr(.ix(index)))
    guard case .ix(let newIndex) = substituted.core else {
      throw TlaProofError("substitution produced bad definition")
    }
    return UseDef(core: .dx(index: newIndex), location: def.location)
  }
  return Usable(facts: facts, defs: defs)
}

func substituteUnit(_ substitution: ObligationSubstitution, _ unit: ObligationModuleUnit) throws
  -> ObligationModuleUnit
{
  if isIdentitySubstitution(substitution) { return unit }
  switch unit.core {
  case .constants, .recursives, .variables:
    return unit
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    let mapped = try substituteDefn(substitution, definition)
    if mapped === definition { return unit }
    return ObligationModuleUnit(
      core: .definition(
        definition: mapped, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal),
      location: unit.location)
  case .axiom(let name, let expression):
    let mapped = try substituteExpr(substitution, expression)
    if mapped === expression { return unit }
    return ObligationModuleUnit(
      core: .axiom(name: name, expression: mapped), location: unit.location)
  case .theorem(let name, let sequent, let axiomCount, let proof):
    let mapped = try substituteSequent(substitution, sequent)
    if mapped === sequent { return unit }
    return ObligationModuleUnit(
      core: .theorem(name: name, sequent: mapped, axiomCount: axiomCount, proof: proof),
      location: unit.location)
  case .submod(var submodule):
    var body = submodule.body
    try substituteUnitsInPlace(substitution, &body)
    submodule.body = body
    return ObligationModuleUnit(core: .submod(module: submodule), location: unit.location)
  case .mutate(let mode, let usable):
    return ObligationModuleUnit(
      core: .mutate(mode: mode, usable: try substituteUsable(substitution, usable)),
      location: unit.location)
  case .anoninst(var instance, let isLocal):
    instance.substitutions = try instance.substitutions.map { entry in
      var copy = entry
      copy.expression = try substituteExpr(substitution, entry.expression)
      return copy
    }
    return ObligationModuleUnit(
      core: .anoninst(instance: instance, isLocal: isLocal), location: unit.location)
  }
}

func substituteUnitsInPlace(
  _ substitution: ObligationSubstitution, _ units: inout [ObligationModuleUnit], _ start: Int = 0
) throws {
  if isIdentitySubstitution(substitution) { return }
  var current = substitution
  for index in max(0, start)..<units.count {
    let unit = units[index]
    let next = bumpBy(getHypSize(unit), current)
    units[index] = try substituteUnit(current, unit)
    current = next
  }
}

func bindTheoremName(_ name: String?, _ sequent: Sequent, _ location: Locus?) throws
  -> NamedSequent
{
  guard let name else { return NamedSequent(hyps: [], sequent: sequent) }
  return NamedSequent(
    hyps: [
      getDefinitionHyp(
        Defn(
          .operator(
            name: name, body: placeAt(exprifySequent(sequent), ExprProps(location: location)),
            shouldBindSelf: false),
          location),
        .proof(time: .always), .visible, false, location)
    ],
    sequent: try substituteSequent(shift(1), sequent))
}
