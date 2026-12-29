/// tla-ts src/levels.ts, lines 3128-3359

func mergeLevels(_ data: LevelData, _ part: LevelData) {
  data.level = max(data.level, part.level)
  for param in part.params { data.params.add(param) }
  mergeConstraints(data, part)
}

func constrainConstants(_ data: LevelData, _ analyzer: LevelAnalyzer) {
  for param in data.params.items {
    if analyzer.constants.has(param) {
      putConstraint(data.constraints, param, actionLevel)
    }
  }
}

func analyzeAssumeProve(
  _ assumeProve: AssumeProve, _ scope: LevelScope, _ analyzer: LevelAnalyzer
) throws -> LevelData {
  let inner = scope.copy()
  var parts: [LevelData] = []
  for assumption in assumeProve.assumptions {
    switch assumption {
    case .newSymbol(let assumption):
      let set = try assumption.set.map { try analyzer.analyze($0, inner) }
      if let set, set.level == temporalLevel, let range = assumption.location.range {
        analyzer.errors.append(
          SanyError(
            location: formatRange(range),
            message: "Level error:\nTemporal formula used as set."))
      }
      let level = getNewSymbolLevel(assumption.level)
      inner.set(assumption.name, ScopeEntry(arity: assumption.arity, level: level))
      parts.append(set ?? createData(level))
    case .assumeProve(let nested):
      parts.append(try analyzeAssumeProve(nested, inner, analyzer))
    case .expression(let expression):
      parts.append(try analyzer.analyze(expression, inner))
    }
  }
  parts.append(try analyzer.analyze(assumeProve.conclusion, inner))
  let data = createData()
  for part in parts { mergeLevels(data, part) }
  func getParams(_ getPartParams: (LevelData) -> OrderedSet<String>) -> OrderedSet<String> {
    let params = OrderedSet(parts.flatMap { getPartParams($0).items })
    for assumption in assumeProve.assumptions {
      if case .newSymbol(let symbol) = assumption { params.delete(symbol.name) }
    }
    return params
  }
  data.allParams = getParams { $0.allParams }
  // Deviation from SANY: tla-swift keeps an ASSUME/PROVE's nonLeibnizParams, which AssumeProveNode#levelCheck and NewSymbNode#levelCheck drop, so SANY accepts F(a) == I(a)!T for THEOREM T == ASSUME TRUE PROVE w' = 0 and w <- a.
  data.nonLeibnizParams = getParams { $0.nonLeibnizParams }
  if parts.contains(where: hasAppliedParams) {
    data.appliedParams = getParams { $0.appliedParams ?? $0.params }
  }
  constrainConstants(data, analyzer)
  return data
}

func analyzeAssumption(_ expression: Expression, _ analyzer: LevelAnalyzer) throws -> LevelData {
  let data = createData()
  mergeLevels(data, try analyzer.analyze(expression, LevelScope()))
  // Deviation from SANY: AssumeNode#levelCheck passes its own empty level fields, so it never constrains the constants.
  constrainConstants(data, analyzer)
  return data
}

@discardableResult
func addNewSymbols(_ statement: TheoremStatement, _ scope: LevelScope) -> LevelScope {
  guard case .assumeProve(let assumeProve) = statement else { return scope }
  for assumption in assumeProve.assumptions {
    guard case .newSymbol(let symbol) = assumption else { continue }
    let level = getNewSymbolLevel(symbol.level)
    scope.set(symbol.name, ScopeEntry(arity: symbol.arity, level: level))
  }
  return scope
}

final class ProofChecker {
  private let analyzer: LevelAnalyzer
  private let instances: InstanceLevels
  private let instancer: String
  private var stepLevels: [ObjectIdentifier: Int] = [:]

  init(_ analyzer: LevelAnalyzer, _ instances: InstanceLevels, _ instancer: String) {
    self.analyzer = analyzer
    self.instances = instances
    self.instancer = instancer
  }

  func getData(_ expressions: [Expression], _ scope: LevelScope) throws -> LevelData {
    let data = createData()
    for expression in expressions {
      mergeLevels(data, try analyzer.analyze(expression, scope))
    }
    return data
  }

  func getStepData(_ step: ProofStep, _ scope: LevelScope) throws -> LevelData {
    let body = step.body
    if body.kind == .have || body.kind == .caseOf {
      return try getData([body.expression!], scope)
    }
    if body.kind == .witness {
      let data = try getData(body.expressions, scope)
      for param in data.params {
        putConstraint(data.constraints, param, actionLevel)
      }
      return data
    }
    if body.kind == .take {
      return try getData(body.bounds.map { $0.set }, scope)
    }
    if body.kind == .pick {
      return try getData([body.body!] + body.bounds.map { $0.set }, scope)
    }
    if body.kind != .assertion { return createData() }
    switch body.statement! {
    case .assumeProve(let assumeProve):
      return try analyzeAssumeProve(assumeProve, scope, analyzer)
    case .expression(let expression):
      return try getData([expression], scope)
    }
  }

  func getFactData(_ facts: [Fact], _ scope: LevelScope) throws -> LevelData {
    try getData(
      facts.compactMap { fact in
        if case .expression(let expression) = fact { return expression } else { return nil }
      },
      scope)
  }

  // Deviation from SANY: SANY reads a LabelNode's unset level field here, so it skips the proof of a labeled temporal goal.
  func checkTemporalGoal(_ proof: Proof?) -> [SanyError] {
    guard let proof, proof.kind == .steps else { return [] }
    return proof.steps.flatMap { step -> [SanyError] in
      let location = formatRange(step.statement)
      let isConstant = stepLevels[ObjectIdentifier(step)] == constantLevel
      if step.body.kind == .have || step.body.kind == .take || step.body.kind == .witness {
        return isConstant
          ? []
          : [
            SanyError(
              location: location,
              message: "Non-constant TAKE, WITNESS, or HAVE for temporal goal.")
          ]
      }
      if step.body.kind == .caseOf {
        return
          (isConstant
          ? []
          : [SanyError(location: location, message: "Non-constant CASE for temporal goal.")])
          + checkTemporalGoal(step.proof)
      }
      return step.body.kind == .qed ? checkTemporalGoal(step.proof) : []
    }
  }

  func checkProof(_ proof: Proof?, _ scope: LevelScope, _ data: LevelData? = nil) throws
    -> [SanyError]
  {
    func merge(_ part: LevelData) {
      if let data { mergeLevels(data, part) }
    }
    if let proof, proof.kind == .by {
      merge(try getFactData(proof.facts, scope))
      return splice(&analyzer.errors, 0)
    }
    guard let proof, proof.kind == .steps else { return [] }
    let inner = scope.copy()
    func checkInstance(_ instance: Instance) throws -> [SanyError] {
      for substitution in instance.substitutions {
        _ = try analyzer.toOperand(substitution.expression, inner)
      }
      let spliced = splice(&analyzer.errors, 0)
      let errors = spliced + (try instances.checkInstantiation(instance, instancer, inner))
      if data != nil, let substitutes = try instances.getSubstitutes(instance) {
        merge(
          try analyzer.analyzeInstance(
            substitutes, try instances.getModuleLevels(instance.module), inner))
        _ = splice(&analyzer.errors, 0)
      }
      return errors
    }
    // SANY's NonLeafProofNode#levelCheck checks the instances of a proof's definitions after its steps.
    var definedInstances: [Instance] = []
    var errors: [SanyError] = []
    for step in proof.steps {
      let body = step.body
      if body.kind == .useOrHide {
        merge(try getFactData(body.useOrHide!.facts, inner))
      }
      if body.kind == .instance {
        _ = try addInstanceDefinitions(instances, body.instance!, inner)
      }
      if body.kind == .define {
        for item in body.definitions {
          if case .instance(let instance) = item {
            definedInstances.append(instance)
            _ = try addInstanceDefinitions(instances, instance, inner)
            continue
          }
          if case .definition(let definition) = item {
            inner.set(definition.name, ScopeEntry(definition: definition, scope: inner))
            merge(try analyzer.analyzeDefinition(definition, inner))
          }
        }
      }
      let stepData = try getStepData(step, inner)
      merge(stepData)
      stepLevels[ObjectIdentifier(step)] = stepData.level
      let isTemporal = stepData.level == temporalLevel
      var pickErrors: [SanyError] = []
      if body.kind == .pick && !body.bounds.isEmpty && isTemporal {
        let nonConstant = try body.bounds.filter {
          try analyzer.analyze($0.set, inner).level != 0
        }
        pickErrors = nonConstant.flatMap { bound -> [SanyError] in
          if let range = bound.set.location.range {
            return [
              SanyError(
                location: formatRange(range), message: "Non-constant bound of temporal PICK.")
            ]
          }
          return []
        }
      }
      let isSuffices = body.kind == .assertion && body.isSuffices
      var stepErrors: [SanyError] = []
      stepErrors.append(contentsOf: splice(&analyzer.errors, 0))
      if body.kind == .instance {
        stepErrors.append(contentsOf: try checkInstance(body.instance!))
      }
      stepErrors.append(
        contentsOf: try checkProof(
          step.proof,
          body.kind == .assertion && !isSuffices
            ? addNewSymbols(body.statement!, inner.copy())
            : inner,
          data))
      stepErrors.append(contentsOf: pickErrors)
      if step.proof?.kind == .steps && isTemporal {
        stepErrors.append(contentsOf: checkTemporalGoal(step.proof))
      }
      if isSuffices { addNewSymbols(body.statement!, inner) }
      errors.append(contentsOf: stepErrors)
    }
    return errors + (try definedInstances.flatMap { try checkInstance($0) })
  }

  func checkTheoremProof(_ theorem: Theorem, _ data: LevelData? = nil) throws -> [SanyError] {
    try checkProof(
      theorem.proof,
      addNewSymbols(theorem.statement, LevelScope()),
      data)
  }

  func analyzeTheorem(_ theorem: Theorem) throws -> LevelData {
    let data = createData()
    mergeLevels(data, try analyzer.analyzeStatement(theorem.statement))
    _ = try checkTheoremProof(theorem, data)
    return data
  }
}
