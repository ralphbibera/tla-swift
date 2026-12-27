import Foundation

enum MutationMode {
  case use
  case hide
}

enum ModuleUnitKind {
  case constants([(name: String, shape: Int)])
  case recursives([(name: String, shape: Int)])
  case variables([String])
  case definition(
    definition: Defn, whereDefined: ObligationWhereDefined, visibility: ObligationVisibility,
    isLocal: Bool)
  case axiom(name: String?, expression: Expr)
  case theorem(name: String?, sequent: Sequent, axiomCount: Int, proof: Proof)
  case submod(Mule)
  case mutate(mode: MutationMode, usable: Usable)
  case anoninst(instance: InstanceDefinition, isLocal: Bool)
}

struct ModuleUnit {
  var kind: ModuleUnitKind
  var location: Locus?
}

struct Mule {
  var name: String
  var extendees: [String]
  var extendeeLocations: [Locus]?
  var body: [ModuleUnit]
  var isImportant: Bool
  var isStandard: Bool?
  var depth: Int?
  var location: Locus?
}

private func defineBuiltin(_ arity: Int, _ name: String, _ builtin: ObligationBuiltin) -> ModuleUnit {
  let body: Expr
  if arity == 0 {
    body = Expr(.internal(builtin))
  } else {
    body = Expr(
      .lambda(
        (0..<arity).map { ObligationParam(name: "x\($0 + 1)", shape: 0, location: nil) },
        Expr(
          .apply(
            Expr(.internal(builtin)),
            (0..<arity).map { Expr(.ix(arity - $0)) }))))
  }
  return ModuleUnit(
    kind: .definition(
      definition: Defn(kind: .operator(name, body, false), location: nil),
      whereDefined: .builtin, visibility: .visible, isLocal: false),
    location: nil)
}

private let naturalUnits: [ModuleUnit] = [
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

private let integerUnits: [ModuleUnit] =
  naturalUnits + [defineBuiltin(0, "Int", .int), defineBuiltin(1, "-.", .uminus)]

private let realUnits: [ModuleUnit] =
  integerUnits + [
    defineBuiltin(0, "Real", .real), defineBuiltin(2, "/", .ratio),
    defineBuiltin(0, "Infinity", .infinity),
  ]

private let sequenceUnits: [ModuleUnit] = [
  defineBuiltin(1, "Seq", .seq),
  defineBuiltin(1, "Len", .len),
  defineBuiltin(2, "BSeq", .bseq),
  defineBuiltin(2, "\\o", .cat),
  defineBuiltin(2, "Append", .append),
  defineBuiltin(1, "Head", .head),
  defineBuiltin(1, "Tail", .tail),
  defineBuiltin(3, "SubSeq", .subseq),
  defineBuiltin(2, "SelectSeq", .selectSeq),
]

private let tlcUnits: [ModuleUnit] = [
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

private func getStandardModule(_ name: String, _ body: [ModuleUnit]) -> Mule {
  Mule(
    name: name, extendees: [], extendeeLocations: nil, body: body, isImportant: false,
    isStandard: true, depth: nil, location: nil)
}

let STANDARD_MODULES: [String: Mule] = Dictionary(
  uniqueKeysWithValues: [
    getStandardModule("Naturals", naturalUnits),
    getStandardModule("Integers", integerUnits),
    getStandardModule("Reals", realUnits),
    getStandardModule("Sequences", sequenceUnits),
    getStandardModule("TLC", tlcUnits),
  ].map { ($0.name, $0) })

func getUnitHyps(_ unit: ModuleUnit) -> [Hyp] {
  let location = unit.location
  switch unit.kind {
  case .constants(let declarations):
    return declarations.map { declaration in
      var hyp = getFresh(declaration.name, .constant, shape: declaration.shape)
      hyp.location = location
      return hyp
    }
  case .recursives(let declarations):
    return declarations.map { declaration in
      getDefinitionHyp(
        Defn(
          kind: .recursive(declaration.name, declaration.shape), location: location),
        .user, .hidden, false, location)
    }
  case .variables(let names):
    return names.map { Hyp(kind: .flex($0), location: location) }
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    return [
      getDefinitionHyp(definition, whereDefined, visibility, isLocal, location)
    ]
  case .axiom(let name, let expression):
    if let name {
      return getNamedFact(name, expression, location)
    }
    return [getFact(expression, .hidden, .always, location)]
  case .theorem(let name, let sequent, let axiomCount, _):
    let shifted = unsafeSubstituteSequent(
      shift(-axiomCount),
      Sequent(
        context: Array(sequent.context.dropFirst(axiomCount)), active: sequent.active))
    let expression = placeAt(exprifySequent(shifted), location: location)
    if let name {
      return getNamedFact(name, expression, location)
    }
    return [getFact(expression, .hidden, .always, location)]
  case .mutate(let mode, let usable):
    if mode == .use {
      return usable.facts.enumerated().map { index, fact in
        getFact(unsafeShiftExpr(index, fact), .visible, .always, location)
      }
    }
    return []
  case .submod, .anoninst:
    return []
  }
}

func getHypSize(_ unit: ModuleUnit) -> Int {
  switch unit.kind {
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
      Defn(kind: .operator(name, expression, false), location: location), .user, .visible, false,
      location),
    getFact(Expr(.ix(1), location: location), .hidden, .always, location),
  ]
}

private func getExports(_ module: Mule) -> [ModuleUnit] {
  module.body.flatMap { unit -> [ModuleUnit] in
    switch unit.kind {
    case .definition(let definition, let whereDefined, let visibility, let isLocal):
      return [
        ModuleUnit(
          kind: .definition(
            definition: definition, whereDefined: isLocal ? .builtin : whereDefined,
            visibility: visibility, isLocal: isLocal),
          location: unit.location)
      ]
    case .mutate:
      return []
    case .theorem(let name, let sequent, let axiomCount, _):
      return [
        ModuleUnit(
          kind: .theorem(
            name: name, sequent: sequent, axiomCount: axiomCount,
            proof: Proof(.omitted(.elsewhere), props: ProofProps(location: unit.location))),
          location: unit.location)
      ]
    case .submod(let submodule):
      var copy = submodule
      copy.body = getExports(submodule)
      return [ModuleUnit(kind: .submod(copy), location: unit.location)]
    default:
      return [unit]
    }
  }
}

func flatten(
  _ modules: [String: Mule], _ module: Mule, _ seen: Set<String>,
  extending: Set<String>? = nil
) -> Mule {
  let extending = extending ?? [module.name]
  var seen = seen
  var extensionUnits: [ModuleUnit] = []
  for name in module.extendees {
    if seen.contains(name) { continue }
    if extending.contains(name) { obligationFail("Stack overflow") }
    guard let extended = modules[name] else {
      obligationFail("Module \"\(name)\" unknown")
    }
    extensionUnits.append(
      contentsOf: getExports(
        flatten(modules, extended, seen, extending: extending.union([name]))))
    seen.insert(name)
  }
  let combined = (extensionUnits + module.body).map { unit -> ModuleUnit in
    if case .submod(let submodule) = unit.kind {
      return ModuleUnit(
        kind: .submod(flatten(modules, submodule, [])), location: unit.location)
    }
    return unit
  }
  var result = module
  result.body = combined
  return result
}

private func isInstanceDefinition(_ instance: InstanceDefinition) -> Bool {
  true
}

private func collectDependencies(
  _ module: Mule, _ dependencies: inout [String: Locus?]
) {
  var submodules: [String: Mule] = [:]
  func addDependency(_ name: String, _ location: Locus?) {
    if dependencies[name] == nil { dependencies[name] = location }
  }
  func addExtendees(_ module: Mule) {
    if let locations = module.extendeeLocations {
      for index in module.extendees.indices where index < locations.count {
        addDependency(module.extendees[index], locations[index])
      }
    } else {
      for name in module.extendees { addDependency(name, nil) }
    }
  }
  func addInstance(_ instance: InstanceDefinition) {
    addDependency(instance.module, instance.location)
    for substitution in instance.substitutions {
      visitExpression(substitution.expression)
    }
  }
  func visitBound(_ bound: ObligationBound) {
    if case .domain(let expression) = bound.domain { visitExpression(expression) }
  }
  func visitDefinition(_ definition: Defn) {
    switch definition.kind {
    case .recursive: break
    case .operator(_, let body, _), .bpragma(_, let body, _):
      visitExpression(body)
    case .instance(_, let instance):
      addInstance(instance)
    }
  }
  func visitHyp(_ hyp: Hyp) {
    switch hyp.kind {
    case .fresh(_, _, _, let domain, _):
      if let domain { visitExpression(domain) }
    case .flex: break
    case .defn(let definition, _, _, _, _):
      visitDefinition(definition)
    case .fact(let expression, _, _, _):
      visitExpression(expression)
    }
  }
  func visitSequent(_ sequent: Sequent) {
    for hyp in sequent.context { visitHyp(hyp) }
    visitExpression(sequent.active)
  }
  func visitProof(_ proof: Proof) {
    switch proof.kind {
    case .obvious, .omitted, .error:
      break
    case .by(let usable, _):
      visitUsable(usable)
    case .steps(let steps, let qed):
      for step in steps { visitStep(step) }
      visitProof(qed.proof)
    }
  }
  func visitUsable(_ usable: Usable) {
    for fact in usable.facts { visitExpression(fact) }
  }
  func visitStep(_ step: Step) {
    switch step.kind {
    case .hide(let usable):
      visitUsable(usable)
    case .define(let definitions):
      for definition in definitions { visitDefinition(definition) }
    case .assert(let sequent, let proof), .suffices(let sequent, let proof):
      visitSequent(sequent)
      visitProof(proof)
    case .pcase(let expression, let proof):
      visitExpression(expression)
      visitProof(proof)
    case .pick(let bounds, let expression, let proof):
      for bound in bounds { visitBound(bound) }
      visitExpression(expression)
      visitProof(proof)
    case .use(let usable, _):
      visitUsable(usable)
    case .have(let expression):
      visitExpression(expression)
    case .take(let bounds):
      for bound in bounds { visitBound(bound) }
    case .witness(let expressions):
      for expression in expressions { visitExpression(expression) }
    case .forget:
      break
    }
  }
  func visitExpression(_ expression: Expr) {
    switch expression.kind {
    case .ix, .opaque, .internal, .string, .num, .at:
      return
    case .lambda(let params, let body):
      _ = params
      visitExpression(body)
    case .sequent(let sequent):
      visitSequent(sequent)
    case .bang(let inner, let selectors):
      visitExpression(inner)
      for selector in selectors {
        switch selector {
        case .instance(let args), .label(_, let args):
          for arg in args { visitExpression(arg) }
        default: break
        }
      }
    case .apply(let op, let args):
      visitExpression(op)
      for arg in args { visitExpression(arg) }
    case .with(let inner, _):
      visitExpression(inner)
    case .ifExpr(let condition, let consequent, let alternative):
      visitExpression(condition)
      visitExpression(consequent)
      visitExpression(alternative)
    case .list(_, let items):
      for item in items { visitExpression(item) }
    case .letExpr(let definitions, let body):
      for definition in definitions { visitDefinition(definition) }
      visitExpression(body)
    case .quant(_, let bounds, let body):
      for bound in bounds { visitBound(bound) }
      visitExpression(body)
    case .tquant(_, _, let body):
      visitExpression(body)
    case .choose(_, let domain, let body):
      if let domain { visitExpression(domain) }
      visitExpression(body)
    case .setSt(_, let domain, let body):
      visitExpression(domain)
      visitExpression(body)
    case .setOf(let element, let bounds):
      visitExpression(element)
      for bound in bounds { visitBound(bound) }
    case .setEnum(let elements):
      for element in elements { visitExpression(element) }
    case .product(let factors):
      for factor in factors { visitExpression(factor) }
    case .tuple(let elements):
      for element in elements { visitExpression(element) }
    case .fcn(let bounds, let body):
      for bound in bounds { visitBound(bound) }
      visitExpression(body)
    case .fcnApp(let function, let args):
      visitExpression(function)
      for arg in args { visitExpression(arg) }
    case .arrow(let domain, let range):
      visitExpression(domain)
      visitExpression(range)
    case .rect(let fields), .record(let fields):
      for field in fields { visitExpression(field.value) }
    case .except(let function, let specs):
      visitExpression(function)
      for spec in specs {
        for point in spec.trail {
          if case .apply(let expression) = point { visitExpression(expression) }
        }
        visitExpression(spec.value)
      }
    case .dot(let inner, _):
      visitExpression(inner)
    case .sub(_, let action, let subscriptExpr), .tsub(_, let action, let subscriptExpr):
      visitExpression(action)
      visitExpression(subscriptExpr)
    case .fair(_, let subscriptExpr, let action):
      visitExpression(subscriptExpr)
      visitExpression(action)
    case .caseExpr(let arms, let other):
      for arm in arms {
        visitExpression(arm.condition)
        visitExpression(arm.body)
      }
      if let other { visitExpression(other) }
    case .parens(let inner, _):
      visitExpression(inner)
    }
  }
  func visitUnit(_ unit: ModuleUnit) {
    switch unit.kind {
    case .mutate(.hide, _):
      return
    case .submod(let submodule):
      submodules[submodule.name] = submodule
      addExtendees(submodule)
      for item in submodule.body { visitUnit(item) }
    case .constants, .recursives, .variables:
      return
    case .definition(let definition, _, _, _):
      visitDefinition(definition)
    case .axiom(_, let expression):
      visitExpression(expression)
    case .theorem(_, let sequent, _, let proof):
      visitSequent(sequent)
      visitProof(proof)
    case .mutate(.use, let usable):
      visitUsable(usable)
    case .anoninst(let instance, _):
      addInstance(instance)
    }
  }
  for unit in module.body { visitUnit(unit) }
  for name in submodules.keys { dependencies[name] = nil }
  addExtendees(module)
  // Preserve explicit nil entries for added extendees/submodules the same way as the reference set.
  for name in module.extendees where dependencies[name] == nil {
    dependencies[name] = nil
  }
}

func getDependencies(_ module: Mule) -> (
  dependencies: [String], locations: [String: Locus?], submodules: [String: Mule]
) {
  var locations: [String: Locus?] = [:]
  collectDependencies(module, &locations)
  var submodules: [String: Mule] = [:]
  func collectSubmodules(_ module: Mule) {
    for unit in module.body {
      if case .submod(let submodule) = unit.kind {
        submodules[submodule.name] = submodule
        collectSubmodules(submodule)
      }
    }
  }
  collectSubmodules(module)
  // Submodules are removed from the dependency list.
  for name in submodules.keys { locations.removeValue(forKey: name) }
  return (locations.keys.sorted(by: compareNames), locations, submodules)
}

func compareNames(_ left: String, _ right: String) -> Bool {
  left < right
}

private func substituteUsable(_ substitution: Substitution, _ usable: Usable) -> Usable {
  Usable(
    facts: unsafeSubstituteExprs(substitution, usable.facts),
    defs: usable.defs.map { definition in
      switch definition.kind {
      case .dvar:
        return definition
      case .dx(let index):
        let substituted = unsafeSubstituteExpr(substitution, Expr(.ix(index)))
        guard case .ix(let newIndex) = substituted.kind else {
          obligationFail("substitution produced bad definition")
        }
        var copy = definition
        copy.kind = .dx(newIndex)
        return copy
      }
    })
}

func substituteUnit(_ substitution: Substitution, _ unit: ModuleUnit) -> ModuleUnit {
  if isIdentitySubstitution(substitution) { return unit }
  switch unit.kind {
  case .constants, .recursives, .variables:
    return unit
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    let substituted = unsafeSubstituteDefn(substitution, definition)
    return ModuleUnit(
      kind: .definition(
        definition: substituted, whereDefined: whereDefined, visibility: visibility,
        isLocal: isLocal),
      location: unit.location)
  case .axiom(let name, let expression):
    let substituted = unsafeSubstituteExpr(substitution, expression)
    if substituted === expression { return unit }
    return ModuleUnit(kind: .axiom(name: name, expression: substituted), location: unit.location)
  case .theorem(let name, let sequent, let axiomCount, let proof):
    let substituted = unsafeSubstituteSequent(substitution, sequent)
    return ModuleUnit(
      kind: .theorem(name: name, sequent: substituted, axiomCount: axiomCount, proof: proof),
      location: unit.location)
  case .submod(var submodule):
    var body = submodule.body
    substituteUnitsInPlace(substitution, &body)
    submodule.body = body
    return ModuleUnit(kind: .submod(submodule), location: unit.location)
  case .mutate(let mode, let usable):
    return ModuleUnit(
      kind: .mutate(mode: mode, usable: substituteUsable(substitution, usable)),
      location: unit.location)
  case .anoninst(let instance, let isLocal):
    var copy = instance
    copy.substitutions = instance.substitutions.map { entry in
      var next = entry
      next.expression = unsafeSubstituteExpr(substitution, entry.expression)
      return next
    }
    return ModuleUnit(kind: .anoninst(instance: copy, isLocal: isLocal), location: unit.location)
  }
}

func substituteUnitsInPlace(
  _ substitution: Substitution, _ units: inout [ModuleUnit], start: Int = 0
) {
  if isIdentitySubstitution(substitution) { return }
  var current = substitution
  for index in start..<units.count {
    let unit = units[index]
    let next = bumpBy(getHypSize(unit), current)
    units[index] = substituteUnit(current, unit)
    current = next
  }
}

struct NamedSequent {
  var hyps: [Hyp]
  var sequent: Sequent
}

func bindTheoremName(
  _ name: String?, _ sequent: Sequent, _ location: Locus?
) -> NamedSequent {
  guard let name else { return NamedSequent(hyps: [], sequent: sequent) }
  return NamedSequent(
    hyps: [
      getDefinitionHyp(
        Defn(
          kind: .operator(
            name, placeAt(exprifySequent(sequent), location: location), false),
          location: location),
        .proof(.always), .visible, false, location)
    ],
    sequent: unsafeSubstituteSequent(shift(1), sequent))
}
