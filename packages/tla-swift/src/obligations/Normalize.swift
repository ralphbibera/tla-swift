/// tla-ts src/obligations/normalize.ts
final class Pipeline {
  var anonymizer: Anonymizer
  var simplify: ([Hyp], Expr, ObligationProof, Time) throws -> ObligationProof
  var salts: Counter
  var latestModules: OrderedMap<String, Mule>
  var onWarning: Warn

  init(
    anonymizer: Anonymizer,
    simplify: @escaping ([Hyp], Expr, ObligationProof, Time) throws -> ObligationProof,
    salts: Counter, latestModules: OrderedMap<String, Mule>, onWarning: @escaping Warn
  ) {
    self.anonymizer = anonymizer
    self.simplify = simplify
    self.salts = salts
    self.latestModules = latestModules
    self.onWarning = onWarning
  }
}

private func lambdifyTheorem(
  _ pipeline: Pipeline, _ scope: ProofScope?, _ name: String?, _ sequent: Sequent
) throws -> Sequent {
  do {
    let lambdified = try lambdify(
      pipeline.anonymizer, pipeline.onWarning, scope, Expr(.sequent(sequent)))
    guard case .sequent(let inner) = lambdified.core else { throw TlapmBugError() }
    return inner
  } catch let error as TlaProofError {
    guard let failure = error.failure else { throw error }
    let location = sequent.active.location
    let named = name.map { "named: \($0), " } ?? ""
    let message =
      "\(failure)\nCould not instantiate the theorem \(named)at: \(getLocationText(location))"
    pipeline.onWarning(
      ObligationWarning(
        text: "\(getAtPrefix(location))[ERROR]\(message)", channel: .stdout, locus: nil))
    pipeline.onWarning(ObligationWarning(text: message, channel: .toolboxOnly, locus: nil))
    return Sequent(context: [], active: getTrue(sequent.active.props))
  }
}

private func lambdifyUnit(
  _ pipeline: Pipeline, _ scope: ProofScope?, _ unit: ObligationModuleUnit
) throws -> ObligationModuleUnit {
  switch unit.core {
  case .theorem(let name, let sequent, let count, let proof):
    let sequent = try lambdifyTheorem(pipeline, scope, name, sequent)
    return ObligationModuleUnit(
      core: .theorem(name: name, sequent: sequent, axiomCount: count, proof: proof),
      location: unit.location)
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    let core: DefnCore
    switch definition.core {
    case .operator(let name, let body, let shouldBindSelf):
      let body = try lambdify(pipeline.anonymizer, pipeline.onWarning, scope, body)
      core = .operator(name: name, body: body, shouldBindSelf: shouldBindSelf)
    case .bpragma(let name, let body, let methods):
      let body = try lambdify(pipeline.anonymizer, pipeline.onWarning, scope, body)
      core = .bpragma(name: name, body: body, methods: methods)
    default: return unit
    }
    return ObligationModuleUnit(
      core: .definition(
        definition: definition.with(core), whereDefined: whereDefined, visibility: visibility,
        isLocal: isLocal),
      location: unit.location
    )
  default: return unit
  }
}

private func lambdifyUnits(
  _ pipeline: Pipeline, _ scope: ProofScope?, _ units: [ObligationModuleUnit]
) throws -> (ProofScope?, [ObligationModuleUnit]) {
  try mapAccumulate(scope, units) { current, unit in
    if case .submod(var module) = unit.core {
      let (inner, body) = try lambdifyUnits(pipeline, current, module.body)
      module.body = body
      return (inner, ObligationModuleUnit(core: .submod(module: module), location: unit.location))
    }
    let lambdified = try lambdifyUnit(pipeline, current, unit)
    return (adjoinAll(current, try getUnitHyps(lambdified)), lambdified)
  }
}

private func applyParameters(
  _ units: [ObligationModuleUnit], _ substitutes: OrderedMap<String, Expr>
) throws -> [ObligationModuleUnit] {
  var body: [ObligationModuleUnit] = []
  var outPos: [Int] = []
  var exprs: [ExprCore?] = []
  var inLen = 0
  var outLen = 0
  var isIdentity = true
  for unit in units {
    let names: [String]
    switch unit.core {
    case .constants(let declarations): names = declarations.map(\.name)
    case .variables(let variables): names = variables
    default:
      let sub = TableSubstitution(
        inLen: inLen, outLen: outLen, outPos: outPos, exprs: exprs,
        tailDelta: outLen &- inLen, isIdentity: isIdentity
      )
      let mapped = isIdentity ? unit : try substituteUnit(.table(sub), unit)
      body.append(mapped)
      let count = getHypSize(mapped)
      for k in 0..<count {
        outPos.append(outLen &+ k)
        exprs.append(nil)
      }
      inLen &+= count
      outLen &+= count
      continue
    }
    let count = getHypSize(unit)
    for offset in 0..<count {
      let name = names[offset]
      guard let substitute = substitutes.get(name) else {
        throw TlaProofError("Parameter \(name) has no substitute")
      }
      outPos.append(~0)
      exprs.append(stripProps(substitute))
      inLen &+= 1
      isIdentity = false
    }
  }
  return body
}

private func getLocalSubstitution(_ count: Int, _ argumentCount: Int, _ location: Locus?)
  -> ObligationSubstitution
{
  if count == 0 && argumentCount == 0 { return shift(0) }
  let args = (0..<argumentCount).map {
    placeAt(.ix(argumentCount &- $0), ExprProps(location: location))
  }
  return .local(count: count, args: args, location: location)
}

private func addParameters(_ expression: Expr, _ args: [String]) -> Expr {
  let params = args.map { ProofParam(name: $0, shape: 0) }
  if case .lambda(let existing, let body) = expression.core {
    return expression.with(.lambda(params: params + existing, body: body))
  }
  return args.isEmpty
    ? expression : placeAt(.lambda(params: params, body: expression), expression.props)
}

private func localize(
  _ pipeline: Pipeline, _ units: [ObligationModuleUnit], _ prefix: String,
  _ instance: InstanceDefinition,
  _ isLocal: Bool, _ location: Locus?
) throws -> [ObligationModuleUnit] {
  try Localizer(pipeline, units, prefix, instance, isLocal, location).run()
}

private final class Localizer {
  private let pipeline: Pipeline
  private var units: [ObligationModuleUnit]
  private let prefix: String
  private let instance: InstanceDefinition
  private let isLocal: Bool
  private let location: Locus?
  private let argumentCount: Int
  private var body: [ObligationModuleUnit] = []
  private var size = 0
  private var isComplained: Bool

  init(
    _ pipeline: Pipeline, _ units: [ObligationModuleUnit], _ prefix: String,
    _ instance: InstanceDefinition,
    _ isLocal: Bool, _ location: Locus?
  ) {
    self.pipeline = pipeline
    self.units = units
    self.prefix = prefix
    self.instance = instance
    self.isLocal = isLocal
    self.location = location
    argumentCount = instance.args.count
    isComplained = argumentCount == 0
  }

  private func getLocalizedName(_ name: String) -> String {
    prefix.isEmpty ? name : "\(prefix)!\(name)"
  }

  private func complain(_ text: String) {
    if isComplained { return }
    isComplained = true
    pipeline.onWarning(ObligationWarning(text: text, channel: .stderr, locus: nil))
  }

  private func localizeExpr(_ expression: Expr) throws -> Expr {
    try addParameters(
      substituteExpr(getLocalSubstitution(size, argumentCount, location), expression), instance.args
    )
  }

  func run() throws -> [ObligationModuleUnit] {
    for index in units.indices {
      let unit = units[index]
      switch unit.core {
      case .definition(let definition, let whereDefined, let visibility, let unitIsLocal):
        let core: DefnCore
        switch definition.core {
        case .operator(let rawName, let expression, let shouldBindSelf):
          let name = unitIsLocal ? "\(rawName)$\(getUnique(pipeline.salts))" : rawName
          core = .operator(
            name: getLocalizedName(name), body: try localizeExpr(expression),
            shouldBindSelf: shouldBindSelf)
        case .bpragma(let rawName, let expression, let methods):
          let name = unitIsLocal ? "\(rawName)$\(getUnique(pipeline.salts))" : rawName
          core = .bpragma(
            name: getLocalizedName(name), body: try localizeExpr(expression), methods: methods)
        default:
          throw TlaProofError("Module.Elab.localize")
        }
        body.append(
          ObligationModuleUnit(
            core: .definition(
              definition: definition.with(core),
              whereDefined: unitIsLocal ? .builtin : whereDefined,
              visibility: visibility, isLocal: unitIsLocal || isLocal
            ),
            location: unit.location
          )
        )
        size &+= 1
      case .axiom(let name, let expression):
        complain(
          "\(getLocusPrefix(location))Instancing produces parametric axioms.\nSuch axioms will be forcibly hidden and cannot be cited.\n(This warning appears at-most once per INSTANCE declaration.)"
        )
        let axiom = ObligationModuleUnit(
          core: .axiom(name: name.map(getLocalizedName), expression: try localizeExpr(expression)),
          location: unit.location
        )
        body.append(axiom)
        size &+= getHypSize(axiom)
      case .theorem(let name, let sequent, let axiomCount, _):
        complain(
          "\(getAtPrefix(location))Warning: Instancing produces parametric theorems.\nSuch theorems will be forcibly hidden and cannot be cited.\n(This warning appears at-most once per INSTANCE declaration.)"
        )
        let expression = try localizeExpr(
          placeAt(exprifySequent(sequent), ExprProps(location: unit.location)))
        let localized: Sequent
        if case .sequent(let inner) = expression.core {
          localized = inner
        } else {
          localized = Sequent(context: [], active: expression)
        }
        let proof = ObligationProof(.omitted(.elsewhere), ProofProps(location: unit.location))
        body.append(
          ObligationModuleUnit(
            core: .theorem(
              name: name.map(getLocalizedName), sequent: localized, axiomCount: axiomCount,
              proof: proof),
            location: unit.location
          )
        )
        size &+= 1
      case .mutate(let mode, let usable):
        if mode == .use {
          try substituteUnitsInPlace(shift(-usable.facts.count), &units, index + 1)
        }
      case .submod:
        continue
      default:
        throw TlaProofError("Module.Elab.localize")
      }
    }
    return body
  }
}

private func localizeAxioms(_ source: [ObligationModuleUnit]) throws -> [ObligationModuleUnit] {
  var units = source
  var body: [ObligationModuleUnit] = []
  for index in units.indices {
    let unit = units[index]
    guard case .axiom(let name, let expression) = unit.core else {
      body.append(unit)
      continue
    }
    let location = unit.location
    if let name {
      let definition = Defn(
        .operator(name: name, body: expression, shouldBindSelf: false), location)
      body.append(
        ObligationModuleUnit(
          core: .definition(
            definition: definition, whereDefined: .proof(time: .always), visibility: .visible,
            isLocal: false),
          location: location
        )
      )
    }
    let fact =
      name == nil ? try shiftExpr(1, expression) : placeAt(.ix(2), ExprProps(location: location))
    let hyp = getFact(fact, .visible, .always, location)
    var distance = 0
    for offset in (index + 1)..<units.count {
      let next = units[offset]
      let size = distance
      distance &+= getHypSize(next)
      guard case .theorem(let name, let original, let count, let proof) = next.core else {
        continue
      }
      let sequent = try substituteSequent(shift(1), original)
      let context = [try substituteHyp(shift(size), hyp)] + sequent.context
      units[offset] = ObligationModuleUnit(
        core: .theorem(
          name: name, sequent: Sequent(context: context, active: sequent.active),
          axiomCount: count &+ 1, proof: proof
        ),
        location: next.location
      )
    }
    try substituteUnitsInPlace(shift(-1), &units, index + 1)
  }
  return body
}

private func getParameters(_ module: Mule) -> OrderedSet<String> {
  OrderedSet(
    module.body.flatMap { unit -> [String] in
      switch unit.core {
      case .constants(let declarations): return declarations.map(\.name)
      case .variables(let names): return names
      default: return []
      }
    })
}

private func instantiate(
  _ pipeline: Pipeline, _ modules: OrderedMap<String, Mule>, _ scope: ProofScope?,
  _ instance: InstanceDefinition, _ isLocal: Bool, _ prefix: String, _ location: Locus?
) throws -> [ObligationModuleUnit] {
  guard let module = modules.get(instance.module) else {
    throw TlaProofError("Module \"\(instance.module)\" unknown")
  }
  let parameters = getParameters(module)
  for substitution in instance.substitutions {
    if !parameters.has(substitution.name) {
      pipeline.onWarning(
        ObligationWarning(
          text:
            "\(getLocusPrefix(substitution.location))Parameter \(substitution.name) occurs in the statement `INSTANCE \(instance.module) WITH`, and is not declared in the module \(instance.module)\n",
          channel: .toolbox, locus: nil
        )
      )
      let failure = "Module.Elab.instance_substitutes_declared_identifiers"
      throw TlaProofError(failure, failure: failure)
    }
  }
  let instanceScope = adjoinAll(scope, instance.args.map { getFresh($0, .unknown) })
  let substitutes = OrderedMap(instance.substitutions.map { (key: $0.name, value: $0.expression) })
  for name in try ArraySort.sort(parameters.items, compareNames) {
    if substitutes.has(name) { continue }
    if findNamed(instanceScope, name) == nil {
      let message =
        "Required parameter \(name) for module \(instance.module) could not be inferred."
      pipeline.onWarning(
        ObligationWarning(
          text: "\(getLocusPrefix(instance.instanceLocation))\(message)\n", channel: .toolbox,
          locus: nil)
      )
      throw TlaProofError(message, failure: "Module.Elab.complete_with_statement_params")
    }
    substitutes.set(name, placeAt(.opaque(name), ExprProps(location: location)))
  }
  let anonymized = try OrderedMap(
    substitutes.entries.map { entry in
      (key: entry.key, value: try pipeline.anonymizer.expr(instanceScope, entry.value))
    })
  let depthShift = shift((instanceScope?.size ?? 0) &- (module.depth ?? 0))
  var body = module.body.map { unit in
    guard case .theorem(let name, let sequent, let count, let proof) = unit.core else {
      return unit
    }
    let omitted = ObligationProof(.omitted(.implicit), ProofProps(location: proof.props.location))
    return ObligationModuleUnit(
      core: .theorem(name: name, sequent: sequent, axiomCount: count, proof: omitted),
      location: unit.location)
  }
  try substituteUnitsInPlace(depthShift, &body)
  let (_, lambdified) = try lambdifyUnits(pipeline, instanceScope, body)
  return try localizeAxioms(
    localize(pipeline, applyParameters(lambdified, anonymized), prefix, instance, isLocal, location)
  )
}

func expandInstance(_ pipeline: Pipeline, _ scope: ProofScope?, _ definition: Defn) throws -> [Defn]
{
  guard case .instance(let prefix, let instance) = definition.core else { throw TlapmBugError() }
  let name = instance.module
  if !pipeline.latestModules.has(name) {
    pipeline.onWarning(
      ObligationWarning(
        text: "\(getLocusPrefix(instance.location))Module \(toJsonText(name)) unknown\n",
        channel: .toolbox, locus: nil
      )
    )
    throw TlaProofError("Module \(toJsonText(name)) unknown", failure: "Module.Elab.anon#defns")
  }
  var units = try instantiate(
    pipeline, pipeline.latestModules, scope, instance, true, prefix, definition.location)
  var definitions: [Defn] = []
  for index in units.indices {
    let unit = units[index]
    guard case .definition(let definition, _, _, _) = unit.core else {
      try substituteUnitsInPlace(shift(-getHypSize(unit)), &units, index + 1)
      continue
    }
    definitions.append(definition)
  }
  return definitions
}

func normalize(
  _ pipeline: Pipeline, _ modules: OrderedMap<String, Mule>, _ scope: ProofScope?, _ module: Mule
) throws -> Mule {
  try Normalizer(pipeline, modules, scope, module).run()
}

private final class Normalizer {
  private let pipeline: Pipeline
  private let modules: OrderedMap<String, Mule>
  private let scope: ProofScope?
  private let module: Mule
  private var body: [ObligationModuleUnit] = []
  private var current: ProofScope?
  private var queue: [(unit: ObligationModuleUnit, isAnonymized: Bool)]

  init(
    _ pipeline: Pipeline, _ modules: OrderedMap<String, Mule>, _ scope: ProofScope?, _ module: Mule
  ) {
    self.pipeline = pipeline
    self.modules = modules
    self.scope = scope
    self.module = module
    current = scope
    queue = module.body.map { ($0, false) }
  }

  private func emit(_ unit: ObligationModuleUnit) throws {
    body.append(unit)
    current = adjoinAll(current, try getUnitHyps(unit))
  }

  private func isRedundant(_ name: String?) -> Bool {
    name.map { findNamed(current, $0) != nil } ?? false
  }

  private func expand(
    _ instance: InstanceDefinition, _ isLocal: Bool, _ prefix: String, _ index: Int
  ) throws {
    let units = try instantiate(
      pipeline, modules, current, instance, isLocal, prefix, queue[index].unit.location)
    queue.insert(contentsOf: units.map { ($0, true) }, at: index + 1)
  }

  func run() throws -> Mule {
    var index = 0
    while index < queue.count {
      let unit = queue[index].unit
      defer { index += 1 }
      switch unit.core {
      case .anoninst(let instance, let isLocal):
        try expand(instance, isLocal, "", index)
      case .definition(let definition, let whereDefined, let visibility, let isLocal):
        try normalizeDefinition(unit, definition, whereDefined, visibility, isLocal, index)
      case .recursives, .constants, .variables:
        try emit(unit)
      case .axiom(let name, let expression):
        if isRedundant(name) { continue }
        pipeline.latestModules = modules
        let expression = try pipeline.anonymizer.expr(current, expression)
        try emit(
          ObligationModuleUnit(
            core: .axiom(name: name, expression: expression), location: unit.location)
        )
      case .theorem(let name, let sequent, let count, let proof):
        try normalizeTheorem(unit, name, sequent, count, proof)
      case .mutate(let mode, let usable):
        pipeline.latestModules = modules
        let usable = try pipeline.anonymizer.usable(current, usable)
        try emit(
          ObligationModuleUnit(core: .mutate(mode: mode, usable: usable), location: unit.location))
        if mode == .hide && module.isImportant {
          let context = getScopeHyps(current)
          let hidden = try hideModule(context, usable, pipeline.onWarning)
          if zip(hidden, context).contains(where: { $0.0 !== $0.1 }) {
            current = adjoinAll(nil, hidden)
          }
        }
      case .submod(let submodule):
        let normalized = try normalize(pipeline, modules, current, submodule)
        try emit(ObligationModuleUnit(core: .submod(module: normalized), location: unit.location))
      }
    }
    var normalized = module
    normalized.body = body
    normalized.depth = scope?.size ?? 0
    if pipeline.latestModules === modules { pipeline.latestModules = modules.copy() }
    modules.set(module.name, normalized)
    return normalized
  }

  private func normalizeDefinition(
    _ unit: ObligationModuleUnit, _ definition: Defn, _ whereDefined: WhereDefined,
    _ visibility: Visibility,
    _ isLocal: Bool, _ index: Int
  ) throws {
    if case .instance(let name, let instance) = definition.core {
      try expand(instance, isLocal, name, index)
      return
    }
    let isRecursive: Bool
    if case .recursive = definition.core { isRecursive = true } else { isRecursive = false }
    let anonymized =
      isRecursive || queue[index].isAnonymized
      ? definition : try pipeline.anonymizer.defn(current, definition)
    let normalized = ObligationModuleUnit(
      core: .definition(
        definition: anonymized, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal
      ),
      location: unit.location
    )
    if isRecursive {
      try emit(normalized)
      return
    }
    let hyp = try required(getUnitHyps(normalized).first)
    if let found = findNamed(current, definition.name), case .defn(let foundDefn) = found.hyp.core {
      let isMerged: Bool
      if case .recursive = foundDefn.definition.core {
        isMerged = true
      } else {
        isMerged = try isEqualHypShifted(hyp, found.hyp, found.depth &+ 1)
      }
      if isMerged {
        if index + 1 < queue.count && queue[index + 1].isAnonymized {
          let expr = placeAt(.ix(found.depth &+ 1), ExprProps(location: unit.location))
          var sub = consSubstitution(expr, shift(0))
          var k = index + 1
          while k < queue.count && queue[k].isAnonymized {
            let entry = queue[k]
            let next = bumpBy(getHypSize(entry.unit), sub)
            queue[k].unit = try substituteUnit(sub, entry.unit)
            sub = next
            k += 1
          }
        }
        return
      }
    }
    try emit(normalized)
  }

  private func normalizeTheorem(
    _ unit: ObligationModuleUnit, _ rawName: String?, _ original: Sequent, _ count: Int,
    _ rawProof: ObligationProof
  ) throws {
    let isDuplicate = isRedundant(rawName)
    let name = isDuplicate ? rawName.map { "(redundant)\($0)" } : rawName
    let proof =
      isDuplicate
      ? ObligationProof(.obvious, ProofProps(location: rawProof.props.location)) : rawProof
    pipeline.latestModules = modules
    let sequent = try pipeline.anonymizer.sequent(current, original)
    let binding = try bindTheoremName(name, sequent, unit.location)
    let bindingHyps = binding.hyps.map { hyp in
      guard case .defn(var definition) = hyp.core else { return hyp }
      definition.isConstnessUnset = true
      return hyp.with(.defn(definition))
    }
    let proofScope = adjoinAll(adjoinAll(current, bindingHyps), binding.sequent.context)
    let anonymized = try pipeline.anonymizer.proof(proofScope, proof)
    let proofContext: [Hyp]?
    switch anonymized.core {
    case .omitted, .error: proofContext = nil
    default: proofContext = module.isImportant ? getScopeHyps(proofScope) : nil
    }
    let simplified: ObligationProof
    if let proofContext {
      simplified = try checkEnabledAxioms(
        proofContext,
        pipeline.simplify(
          proofContext, binding.sequent.active, anonymized, getScopeTime([], proofContext, .always)),
        pipeline.onWarning
      )
    } else {
      simplified = anonymized
    }
    try emit(
      ObligationModuleUnit(
        core: .theorem(name: name, sequent: sequent, axiomCount: count, proof: simplified),
        location: unit.location)
    )
  }
}
