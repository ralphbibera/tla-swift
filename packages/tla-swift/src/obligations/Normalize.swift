import Foundation

final class LatestModulesBox {
  var modules: [String: Mule]
  init(_ modules: [String: Mule] = [:]) { self.modules = modules }
}

struct Pipeline {
  var anonymizer: Anonymizer
  var simplify: ([Hyp], Expr, Proof, ObligationTime) throws -> Proof
  var salts: Counter
  var latestModules: LatestModulesBox
  var onWarning: Warn
}

private func lambdifyTheorem(
  _ pipeline: Pipeline, _ scope: ObligationScope?, _ name: String?, _ sequent: Sequent
) -> Sequent {
  do {
    let result = try lambdify(
      pipeline.anonymizer.expr, pipeline.onWarning, scope, Expr(.sequent(sequent)),
      .lambdifyAll)
    guard case .sequent(let lambdified) = result.kind else {
      throw TlapmBugError()
    }
    return lambdified
  } catch let error as TlaProofError where error.failure != nil {
    let location = sequent.active.location
    let message = "\(error.failure ?? error.message)\nCould not instantiate the theorem \(name.map { "named: \($0), " } ?? "")at: \(getLocationText(location))"
    pipeline.onWarning(
      ObligationWarning(
        text: "\(getAtPrefix(location))[ERROR]\(message)", channel: .stdout, locus: nil))
    pipeline.onWarning(
      ObligationWarning(text: message, channel: .toolboxOnly, locus: nil))
    return Sequent(context: [], active: getTrue(sequent.active))
  } catch {
    obligationFail("\(error)")
  }
}

private func lambdifyUnit(
  _ pipeline: Pipeline, _ scope: ObligationScope?, _ unit: ModuleUnit
) throws -> ModuleUnit {
  switch unit.kind {
  case .theorem(let name, let sequent, let axiomCount, let proof):
    return ModuleUnit(
      kind: .theorem(
        name: name, sequent: lambdifyTheorem(pipeline, scope, name, sequent),
        axiomCount: axiomCount, proof: proof),
      location: unit.location)
  case .definition(let definition, let whereDefined, let visibility, let isLocal):
    guard let body = definition.body else { return unit }
    let lambdified = try lambdify(
      pipeline.anonymizer.expr, pipeline.onWarning, scope, body, .lambdifyAll)
    let updated = Defn(
      kind: .operator(definition.name, lambdified, false), location: definition.location)
    return ModuleUnit(
      kind: .definition(
        definition: updated, whereDefined: whereDefined, visibility: visibility,
        isLocal: isLocal),
      location: unit.location)
  default:
    return unit
  }
}

private func lambdifyUnits(
  _ pipeline: Pipeline, _ scope: ObligationScope?, _ units: [ModuleUnit]
) throws -> (ObligationScope?, [ModuleUnit]) {
  var current = scope
  var result: [ModuleUnit] = []
  for unit in units {
    if case .submod(let module) = unit.kind {
      let (inner, body) = try lambdifyUnits(pipeline, current, module.body)
      var copy = module
      copy.body = body
      result.append(ModuleUnit(kind: .submod(copy), location: unit.location))
      current = inner
      continue
    }
    let lambdified = try lambdifyUnit(pipeline, current, unit)
    current = adjoinAll(current, getUnitHyps(lambdified))
    result.append(lambdified)
  }
  return (current, result)
}

private func applyParameters(
  _ units: [ModuleUnit], _ substitutes: [String: Expr]
) throws -> [ModuleUnit] {
  var body: [ModuleUnit] = []
  var outPos: [Int] = []
  var exprs: [ExprKind?] = []
  var inLen = 0
  var outLen = 0
  var isIdentity = true
  for unit in units {
    switch unit.kind {
    case .constants(let declarations):
      for declaration in declarations {
        let name = declaration.name
        guard let substitute = substitutes[name] else {
          obligationFail("Parameter \(name) has no substitute")
        }
        outPos.append(-1)
        exprs.append(stripProps(substitute).kind)
        inLen += 1
        isIdentity = false
      }
      continue
    case .variables(let names):
      for name in names {
        guard let substitute = substitutes[name] else {
          obligationFail("Parameter \(name) has no substitute")
        }
        outPos.append(-1)
        exprs.append(stripProps(substitute).kind)
        inLen += 1
        isIdentity = false
      }
      continue
    default:
      break
    }
    let sub = Substitution.table(
      TableSubstitution(
        inLen: inLen, outLen: outLen, outPos: outPos, exprs: exprs,
        tailDelta: outLen - inLen, isIdentity: isIdentity))
    let mapped = isIdentity ? unit : (try substituteUnit(sub, unit))
    body.append(mapped)
    let count = getHypSize(mapped)
    for k in 0..<count {
      outPos.append(outLen + k)
      exprs.append(nil)
    }
    inLen += count
    outLen += count
  }
  return body
}

private func getLocalSubstitution(
  _ count: Int, _ argumentCount: Int, _ location: Locus?
) -> Substitution {
  if count == 0 && argumentCount == 0 { return shift(0) }
  let args = (0..<argumentCount).map { index in
    Expr(.ix(argumentCount - index), location: location)
  }
  return .local(count: count, args: args, location: location)
}

private func addParameters(_ expression: Expr, _ args: [String]) -> Expr {
  let params = args.map { ObligationParam(name: $0, shape: 0, location: nil) }
  if case .lambda(let existing, let body) = expression.kind {
    return Expr(.lambda(params + existing, body), location: expression.location, isAtomic: expression.isAtomic)
  }
  return args.isEmpty
    ? expression
    : Expr(.lambda(params, expression), location: expression.location, isAtomic: expression.isAtomic)
}

private func localize(
  _ pipeline: Pipeline, _ units: [ModuleUnit], _ prefix: String,
  _ instance: InstanceDefinition, _ isLocal: Bool, _ location: Locus?
) throws -> [ModuleUnit] {
  func getLocalizedName(_ name: String) -> String {
    prefix.isEmpty ? name : "\(prefix)!\(name)"
  }
  let argumentCount = instance.args.count
  var body: [ModuleUnit] = []
  var size = 0
  var isComplained = argumentCount == 0
  func complain(_ text: String) {
    if isComplained { return }
    isComplained = true
    pipeline.onWarning(ObligationWarning(text: text, channel: .stderr, locus: nil))
  }
  var units = units
  for index in units.indices {
    let unit = units[index]
    func localizeExpr(_ expression: Expr) throws -> Expr {
      addParameters(
        try substituteExpr(getLocalSubstitution(size, argumentCount, location), expression),
        instance.args)
    }
    switch unit.kind {
    case .definition(let definition, let whereDefined, let visibility, let unitIsLocal):
      guard let definitionBody = definition.body else { obligationFail("Module.Elab.localize") }
      let name = unitIsLocal
        ? "\(definition.name)$\(getUnique(pipeline.salts))" : definition.name
      let updated = Defn(
        kind: .operator(getLocalizedName(name), try localizeExpr(definitionBody), false),
        location: definition.location)
      body.append(
        ModuleUnit(
          kind: .definition(
            definition: updated,
            whereDefined: unitIsLocal ? .builtin : whereDefined,
            visibility: visibility, isLocal: unitIsLocal || isLocal),
          location: unit.location))
      size += 1
    case .axiom(let name, let expression):
      complain(
        "\(getLocusPrefix(location))Instancing produces parametric axioms.\nSuch axioms will be forcibly hidden and cannot be cited.\n(This warning appears at-most once per INSTANCE declaration.)")
      let updated = ModuleUnit(
        kind: .axiom(
          name: name.map(getLocalizedName), expression: try localizeExpr(expression)),
        location: unit.location)
      body.append(updated)
      size += getHypSize(updated)
    case .theorem(let name, let sequent, let axiomCount, _):
      complain(
        "\(getAtPrefix(location))Warning: Instancing produces parametric theorems.\nSuch theorems will be forcibly hidden and cannot be cited.\n(This warning appears at-most once per INSTANCE declaration.)")
      let expression = try localizeExpr(
        Expr(exprifySequent(sequent), location: unit.location))
      let updatedSequent: Sequent
      if case .sequent(let inner) = expression.kind {
        updatedSequent = inner
      } else {
        updatedSequent = Sequent(context: [], active: expression)
      }
      body.append(
        ModuleUnit(
          kind: .theorem(
            name: name.map(getLocalizedName), sequent: updatedSequent,
            axiomCount: axiomCount,
            proof: Proof(.omitted(.elsewhere), props: ProofProps(location: unit.location))),
          location: unit.location))
      size += 1
    case .mutate(let mode, let usable):
      if mode == .use {
        substituteUnitsInPlace(shift(-usable.facts.count), &units, start: index + 1)
      }
    case .submod:
      continue
    default:
      obligationFail("Module.Elab.localize")
    }
  }
  return body
}

private func localizeAxioms(_ units: [ModuleUnit]) throws -> [ModuleUnit] {
  var body: [ModuleUnit] = []
  var units = units
  for index in units.indices {
    let unit = units[index]
    guard case .axiom(let name, let expression) = unit.kind else {
      body.append(unit)
      continue
    }
    let location = unit.location
    if let name {
      body.append(
        ModuleUnit(
          kind: .definition(
            definition: Defn(
              kind: .operator(name, expression, false), location: location),
            whereDefined: .proof(.always), visibility: .visible, isLocal: false),
          location: location))
    }
    let hyp = getFact(
      name == nil
        ? (try shiftExpr(1, expression))
        : Expr(.ix(2), location: location),
      .visible, .always, location)
    var distance = 0
    for offset in (index + 1)..<units.count {
      let next = units[offset]
      let size = distance
      distance += getHypSize(next)
      guard case .theorem(let theoremName, let sequent, let axiomCount, let proof) =
        next.kind else { continue }
      let substituted = try substituteSequent(shift(1), sequent)
      let intros = try substituteHyp(shift(size), hyp)
      units[offset] = ModuleUnit(
        kind: .theorem(
          name: theoremName,
          sequent: Sequent(context: [intros] + substituted.context, active: substituted.active),
          axiomCount: axiomCount + 1, proof: proof),
        location: next.location)
    }
    substituteUnitsInPlace(shift(-1), &units, start: index + 1)
  }
  return body
}

private func getParameters(_ module: Mule) -> Set<String> {
  var result: Set<String> = []
  for unit in module.body {
    switch unit.kind {
    case .constants(let declarations):
      for declaration in declarations { result.insert(declaration.name) }
    case .variables(let names):
      for name in names { result.insert(name) }
    default:
      break
    }
  }
  return result
}

private func instantiate(
  _ pipeline: Pipeline, _ modules: [String: Mule], _ scope: ObligationScope?,
  _ instance: InstanceDefinition, _ isLocal: Bool, _ prefix: String, _ location: Locus?
) throws -> [ModuleUnit] {
  guard let module = modules[instance.module] else {
    obligationBugFail("Module.Elab.anon#defns")
  }
  let parameters = getParameters(module)
  for substitution in instance.substitutions {
    if !parameters.contains(substitution.name) {
      pipeline.onWarning(
        ObligationWarning(
          text:
            "\(getLocusPrefix(substitution.location))Parameter \(substitution.name) occurs in the statement `INSTANCE \(instance.module) WITH`, and is not declared in the module \(instance.module)\n",
          channel: .toolbox, locus: nil))
      obligationBugFail("Module.Elab.instance_substitutes_declared_identifiers")
    }
  }
  let instanceScope = adjoinAll(
    scope, instance.args.map { getFresh($0, .unknown) })
  var substitutes: [String: Expr] = [:]
  for substitution in instance.substitutions {
    substitutes[substitution.name] = substitution.expression
  }
  for name in parameters.sorted(by: compareNames) {
    if substitutes[name] != nil { continue }
    if findNamed(instanceScope, name) == nil {
      let message = "Required parameter \(name) for module \(instance.module) could not be inferred."
      pipeline.onWarning(
        ObligationWarning(
          text: "\(getLocusPrefix(instance.instanceLocation))\(message)\n",
          channel: .toolbox, locus: nil))
      obligationBugFail("Module.Elab.complete_with_statement_params")
    }
    substitutes[name] = Expr(.opaque(name), location: location)
  }
  var anonymized: [String: Expr] = [:]
  for (name, expression) in substitutes {
    anonymized[name] = try pipeline.anonymizer.expr(instanceScope, expression)
  }
  let depthShift = shift((instanceScope?.size ?? 0) - (module.depth ?? 0))
  var body = module.body.map { unit -> ModuleUnit in
    if case .theorem(let name, let sequent, let axiomCount, let proof) = unit.kind {
      return ModuleUnit(
        kind: .theorem(
          name: name, sequent: sequent, axiomCount: axiomCount,
          proof: Proof(.omitted(.implicit), props: ProofProps(location: proof.location))),
        location: unit.location)
    }
    return unit
  }
  substituteUnitsInPlace(depthShift, &body)
  let (_, lambdified) = try lambdifyUnits(pipeline, instanceScope, body)
  return try localizeAxioms(
    localize(
      pipeline, try applyParameters(lambdified, anonymized), prefix, instance, isLocal, location))
}

func expandInstance(
  _ pipeline: Pipeline, _ scope: ObligationScope?, _ definition: Defn
) throws -> [Defn] {
  guard case .instance(let name, let instance) = definition.kind else { return [] }
  let moduleName = instance.module
  if pipeline.latestModules.modules[moduleName] == nil {
    pipeline.onWarning(
      ObligationWarning(
        text: "\(getLocusPrefix(instance.location))Module \(jsonString(moduleName)) unknown\n",
        channel: .toolbox, locus: nil))
    obligationBugFail("Module.Elab.anon#defns")
  }
  var units = try instantiate(
    pipeline, pipeline.latestModules.modules, scope, instance, true, name, definition.location)
  var definitions: [Defn] = []
  var index = 0
  while index < units.count {
    let unit = units[index]
    if case .definition(let definition, _, _, _) = unit.kind {
      definitions.append(definition)
      index += 1
      continue
    }
    substituteUnitsInPlace(shift(-getHypSize(unit)), &units, start: index + 1)
    index += 1
  }
  return definitions
}

@_optimize(none)
func normalize(
  _ pipeline: Pipeline, _ modules: inout [String: Mule], _ scope: ObligationScope?, _ module: Mule
) throws -> Mule {
  var pipeline = pipeline
  var body: [ModuleUnit] = []
  var current = scope
  func emit(_ unit: ModuleUnit) {
    body.append(unit)
    current = adjoinAll(current, getUnitHyps(unit))
  }
  func isRedundant(_ name: String?) -> Bool {
    guard let name else { return false }
    return findNamed(current, name) != nil
  }
  struct QueueEntry {
    var unit: ModuleUnit
    var isAnonymized: Bool
  }
  var queue = module.body.map { QueueEntry(unit: $0, isAnonymized: false) }
  var index = 0
  while index < queue.count {
    let entry = queue[index]
    let unit = entry.unit
    func expand(_ instance: InstanceDefinition, _ isLocal: Bool, _ prefix: String) throws {
      let units = try instantiate(
        pipeline, modules, current, instance, isLocal, prefix, unit.location)
      let inserted = units.map { QueueEntry(unit: $0, isAnonymized: true) }
      queue.insert(contentsOf: inserted, at: index + 1)
    }
    switch unit.kind {
    case .anoninst(let instance, let isLocal):
      try expand(instance, isLocal, "")
      index += 1
      continue
    case .definition(let definition, let whereDefined, let visibility, let isLocal):
      if case .instance(let name, let instance) = definition.kind {
        try expand(instance, isLocal, name)
        index += 1
        continue
      }
      let anonymized: Defn
      if case .recursive = definition.kind {
        anonymized = definition
      } else if entry.isAnonymized {
        anonymized = definition
      } else {
        anonymized = try pipeline.anonymizer.defn(current, definition)
      }
      let normalizedUnit = ModuleUnit(
        kind: .definition(
          definition: anonymized, whereDefined: whereDefined, visibility: visibility,
          isLocal: isLocal),
        location: unit.location)
      if case .recursive = definition.kind {
        emit(normalizedUnit)
        index += 1
        continue
      }
      let hyp = getUnitHyps(normalizedUnit)[0]
      if let found = findNamed(current, definition.name),
        case .defn(let foundDefinition, _, _, _, _) = found.hyp.kind
      {
        let isMerged: Bool
        if case .recursive = foundDefinition.kind {
          isMerged = true
        } else {
          isMerged = try isEqualHypShifted(hyp, found.hyp, found.depth + 1)
        }
        if isMerged {
          if index + 1 < queue.count && queue[index + 1].isAnonymized {
            var sub: Substitution = consSubstitution(
              Expr(.ix(found.depth + 1), location: unit.location), shift(0))
            var k = index + 1
            while k < queue.count && queue[k].isAnonymized {
              let inner = queue[k]
              let next = bumpBy(getHypSize(inner.unit), sub)
              queue[k].unit = try substituteUnit(sub, inner.unit)
              sub = next
              k += 1
            }
          }
          index += 1
          continue
        }
      }
      emit(normalizedUnit)
      index += 1
      continue
    case .recursives, .constants, .variables:
      emit(unit)
      index += 1
      continue
    case .axiom(let name, let expression):
      if isRedundant(name) {
        index += 1
        continue
      }
      pipeline.latestModules.modules = modules
      emit(
        ModuleUnit(
          kind: .axiom(
            name: name,
            expression: try pipeline.anonymizer.expr(current, expression)),
          location: unit.location))
      index += 1
      continue
    case .theorem(let name, let sequent, let axiomCount, let proof):
      let isDuplicate = isRedundant(name)
      let newName = isDuplicate ? "(redundant)\(name ?? "")" : name
      let newProof: Proof =
        isDuplicate
        ? Proof(.obvious, props: ProofProps(location: proof.location)) : proof
      pipeline.latestModules.modules = modules
      let anonymizedSequent = try pipeline.anonymizer.sequent(current, sequent)
      let binding = bindTheoremName(newName, anonymizedSequent, unit.location)
      var bindingHyps = binding.hyps
      for i in bindingHyps.indices {
        if case .defn(let d, let w, let v, let l, _) = bindingHyps[i].kind {
          bindingHyps[i].kind = .defn(
            definition: d, whereDefined: w, visibility: v, isLocal: l,
            isConstnessUnset: true)
        }
      }
      let proofScope = adjoinAll(
        adjoinAll(current, bindingHyps), binding.sequent.context)
      let anonymized = try pipeline.anonymizer.proof(proofScope, newProof)
      let proofContext: [Hyp]?
      if module.isImportant, case .omitted = anonymized.kind {
        proofContext = nil
      } else if module.isImportant, case .error = anonymized.kind {
        proofContext = nil
      } else if module.isImportant {
        proofContext = getScopeHyps(proofScope)
      } else {
        proofContext = nil
      }
      let simplified: Proof
      if let proofContext {
        let time = getScopeTime([], proofContext, .always)
        let inner = try pipeline.simplify(
          proofContext, binding.sequent.active, anonymized, time)
        simplified = try checkEnabledAxioms(proofContext, inner, pipeline.onWarning)
      } else {
        simplified = anonymized
      }
      emit(
        ModuleUnit(
          kind: .theorem(
            name: newName, sequent: anonymizedSequent, axiomCount: axiomCount,
            proof: simplified),
          location: unit.location))
      index += 1
      continue
    case .mutate(let mode, let usable):
      pipeline.latestModules.modules = modules
      let anonymizedUsable = try pipeline.anonymizer.usable(current, usable)
      emit(
        ModuleUnit(
          kind: .mutate(mode: mode, usable: anonymizedUsable), location: unit.location))
      if mode == .hide && module.isImportant {
        let context = getScopeHyps(current)
        let hidden = hideModule(context, anonymizedUsable, pipeline.onWarning)
        current = adjoinAll(nil, hidden)
      }
      index += 1
      continue
    case .submod(let submodule):
      emit(
        ModuleUnit(
          kind: .submod(try normalize(pipeline, &modules, current, submodule)),
          location: unit.location))
      index += 1
      continue
    }
  }
  var normalized = module
  normalized.body = body
  normalized.depth = scope?.size ?? 0
  if pipeline.latestModules.modules.count == modules.count {
    pipeline.latestModules.modules = modules
  }
  modules[module.name] = normalized
  return normalized
}
