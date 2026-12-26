import Foundation

private let ENABLED_DUMMY_FACT = getFact(AT_NOWHERE, .visible, .always, nil)

struct EnabledStepKey: Hashable {
  let name: String
  let location: Locus?
}

private func enabledStepKey(_ definition: Defn) -> EnabledStepKey {
  EnabledStepKey(name: definition.name, location: definition.location)
}

private func enabledStepName(_ step: Step) -> String {
  guard let number = step.step else { return "" }
  return getStepName(number)
}

private func enabledGetStepDefinition(
  _ step: Step, _ body: Expr, _ time: ObligationTime
) throws -> Hyp {
  guard let number = step.step else { throw TlapmBugError() }
  let definition = Defn(
    kind: .operator(getStepName(number), body, false), location: step.location)
  return getDefinitionHyp(
    definition, .proof(time), .visible, true, step.location)
}

private func enabledIsAnonymous(_ step: StepNumber?) -> Bool {
  if case .named(_, _, let isAnonymous) = step { return isAnonymous }
  return false
}

private func enabledGetAssertionFact(_ step: Step, _ time: ObligationTime) -> Hyp {
  let isSuffices: Bool
  if case .suffices = step.kind { isSuffices = true } else { isSuffices = false }
  let visibility: ObligationVisibility =
    isSuffices || enabledIsAnonymous(step.step) ? .visible : .hidden
  return getFact(
    Expr(.ix(1), location: step.location), visibility, time, step.location)
}

private func enabledGetDefineHyp(_ definition: Defn) -> Hyp {
  var hyp = getLocalDefn(definition)
  hyp.location = definition.location
  return hyp
}

private func enabledIsDomainMatch(_ fact: Expr, _ domain: Expr) throws -> Bool {
  guard isBuiltinApply(fact, .mem), case .apply(_, let args) = fact.kind, args.count == 2,
    case .ix(let index) = args[0].kind, index == 0
  else { return false }
  return try isEqualExpr(domain, args[1])
}

private func enabledSetDefinitions(
  _ context: [Hyp], _ definitions: [UseDef], _ visibility: ObligationVisibility
) throws -> [Hyp] {
  var result = context
  for definition in definitions {
    guard case .dx(let offset) = definition.kind else {
      if case .dvar(let name) = definition.kind {
        throw TlaProofError("Unknown definition \(name)")
      }
      throw TlaProofError("Unknown definition")
    }
    let index = result.count - offset
    guard index >= 0, index < result.count else { continue }
    guard case .defn(let defn, let whereDefined, _, let isLocal, let isConstnessUnset) =
      result[index].kind
    else { throw TlaProofError("Indicated point is not a definition") }
    if case .defn(_, _, let currentVisibility, _, _) = result[index].kind,
      currentVisibility == visibility
    { continue }
    result[index].kind = .defn(
      definition: defn, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal,
      isConstnessUnset: isConstnessUnset)
  }
  return result
}

private func enabledHideExpression(
  _ context: [Hyp], _ fact: Expr, _ onWarning: Warn
) throws -> [Hyp] {
  var isFound = false
  var current = fact
  var result = context
  for index in context.indices.reversed() {
    current = try shiftExpr(-1, current)
    let hyp = context[index]
    if case .fact(let expression, let visibility, let time, let useLocation) = hyp.kind,
      try isEqualExpr(expression, current)
    {
      isFound = true
      if visibility == .hidden { continue }
      result[index].kind = .fact(
        expression: expression, visibility: .hidden, time: time, useLocation: useLocation)
      continue
    }
    if case .fresh(let name, let shape, let level, let domain, let domainVisibility) = hyp.kind,
      let domain, try enabledIsDomainMatch(current, domain)
    {
      isFound = true
      if domainVisibility == .hidden { continue }
      result[index].kind = .fresh(
        name: name, shape: shape, level: level, domain: domain, domainVisibility: .hidden)
    }
  }
  if !isFound {
    let message = "This expression does not appear in the context and cannot be hidden."
    onWarning(getErrorNote(fact.location, "\(message)\n"))
    throw TlaProofError(message, failure: "proof.Gen.set_expr")
  }
  return result
}

private func enabledHideStep(
  _ context: [Hyp], _ usable: Usable, _ onWarning: Warn
) throws -> [Hyp] {
  var current = try enabledSetDefinitions(context, usable.defs, .hidden)
  for fact in usable.facts.reversed() {
    current = try enabledHideExpression(current, fact, onWarning)
  }
  return current
}

private struct CitedDefinition {
  let definition: Defn
  let visibility: ObligationVisibility
}

private func enabledGetCitedDefinition(
  _ context: [Hyp], _ index: Int, _ expression: Expr
) -> CitedDefinition? {
  let operatorExpr: Expr
  if case .apply(let op, _) = expression.kind { operatorExpr = op } else { operatorExpr = expression }
  guard case .ix(let operatorIndex) = operatorExpr.kind, operatorIndex >= 1 else { return nil }
  let targetIndex = index - operatorIndex
  guard targetIndex >= 0, targetIndex < context.count else { return nil }
  if case .defn(let definition, _, let visibility, _, _) = context[targetIndex].kind {
    return CitedDefinition(definition: definition, visibility: visibility)
  }
  return nil
}

private func isEnabledAxiomsDirective(
  _ context: [Hyp], _ index: Int, _ expression: Expr
) -> Bool {
  if case .with(_, let method) = expression.kind {
    return method.name == "enabledaxioms"
  }
  guard let cited = enabledGetCitedDefinition(context, index, expression) else { return false }
  let definition = cited.definition
  switch definition.kind {
  case .operator(_, let body, _):
    guard cited.visibility == .visible, case .with(_, let method) = body.kind else { return false }
    return method.name == "enabledaxioms"
  case .bpragma(_, _, let methods):
    let args: [Expr]?
    if case .apply(_, let callArgs) = expression.kind { args = callArgs } else { args = nil }
    for group in methods {
      var argumentIndex = 0
      var isEnabled = false
      for setting in group {
        if setting.hint == "prover" {
          if case .default = setting.value {
            if let args, argumentIndex < args.count,
              case .string(let text) = args[argumentIndex].kind
            {
              isEnabled = text == "enabledaxioms"
            } else {
              isEnabled = false
            }
          } else if case .string(let text) = setting.value {
            isEnabled = text == "enabledaxioms"
          } else {
            isEnabled = false
          }
        }
        if case .default = setting.value { argumentIndex += 1 }
      }
      if isEnabled && argumentIndex == (args?.count ?? 0) { return true }
    }
    return false
  default:
    return false
  }
}

func getAssumptionLevel(
  _ context: [Hyp], _ stepLevels: [EnabledStepKey: Int]? = nil
) throws -> Int {
  var scope: ObligationScope?
  var level = 0
  for index in context.indices {
    let hyp = context[index]
    let previous = scope
    scope = adjoin(scope, hyp)
    guard case .fact(let expression, let visibility, _, _) = hyp.kind,
      visibility == .visible
    else { continue }
    if case .at = expression.kind { continue }
    let target = enabledGetTarget(context, index, expression)
    var proved: Int?
    if let target, case .defn(let definition, _, _, _, _) = target.kind {
      proved = stepLevels?[enabledStepKey(definition)]
    }
    let expressionLevel = try proved ?? getExprLevel(previous, expression)
    level = max(level, expressionLevel)
  }
  return level
}

private func enabledGetTarget(
  _ context: [Hyp], _ index: Int, _ expression: Expr
) -> Hyp? {
  guard case .ix(let offset) = expression.kind else { return nil }
  let target = index - offset
  guard target >= 0, target < context.count else { return nil }
  return context[target]
}

private final class EnabledCheckState {
  var context: [Hyp]
  var level: Int
  var hasDirective: Bool

  init(context: [Hyp], level: Int, hasDirective: Bool) {
    self.context = context
    self.level = level
    self.hasDirective = hasDirective
  }
}

private func enabledVisitTheorem(
  _ initialContext: [Hyp], _ proof: Proof, _ onWarning: @escaping Warn, _ isChecking: Bool
) throws -> (isUsed: Bool, proof: Proof) {
  var isUsed = false
  var stepLevels: [EnabledStepKey: Int] = [:]

  func getLevels(
    _ innerContext: [Hyp], _ step: Step
  ) throws -> (hyps: Int, sequent: Int) {
    if !isChecking { return (0, 0) }
    let sequentValue: Sequent
    switch step.kind {
    case .assert(let s, _): sequentValue = s
    case .suffices(let s, _): sequentValue = s
    default: return (0, 0)
    }
    let hyps = try getContextLevel(adjoinAll(nil, innerContext), sequentValue.context)
    return (
      hyps.level,
      max(hyps.level, try getLevelInfo(hyps.scope, sequentValue.active).level)
    )
  }

  func hasFactDirectiveInRange(_ hyps: [Hyp], _ from: Int) -> Bool {
    guard from < hyps.count else { return false }
    for index in from..<hyps.count {
      let hyp = hyps[index]
      if case .fact(let expression, _, _, _) = hyp.kind,
        isEnabledAxiomsDirective(hyps, index, expression)
      { return true }
    }
    return false
  }

  func checkLeaf(_ state: EnabledCheckState, _ innerProof: Proof, _ isOnly: Bool) throws -> Proof {
    if !isChecking {
      if !isUsed
        && (state.hasDirective || innerProof.method?.name == "enabledaxioms")
      {
        isUsed = true
      }
      return innerProof
    }
    let innerContext = state.context
    var isFound = innerProof.method?.name == "enabledaxioms"
    if !isFound {
      for index in innerContext.indices {
        let hyp = innerContext[index]
        if case .fact(let expression, let visibility, _, _) = hyp.kind,
          visibility == .visible,
          isEnabledAxiomsDirective(innerContext, index, expression)
        {
          isFound = true
          break
        }
      }
    }
    if isOnly && !isFound {
      innerProof.isEnabledAxiomsSound = true
      return innerProof
    }
    let level = try getAssumptionLevel(innerContext, stepLevels)
    if !isOnly { state.level = max(state.level, level) }
    if !isFound || level <= 1 {
      innerProof.isEnabledAxiomsSound = true
      return innerProof
    }
    onWarning(
      getErrorNote(
        innerProof.location,
        "ENABLEDaxioms depends on assumption of expression level > 1"))
    innerProof.isEnabledAxiomsSound = false
    return innerProof
  }

  func visitStep(_ state: EnabledCheckState, _ step: Step) throws -> Step {
    switch step.kind {
    case .forget(let count):
      let contextCount = state.context.count
      for index in 0..<max(0, contextCount - count) {
        if case .fact(let expression, .visible, let time, let useLocation) =
          state.context[index].kind
        {
          state.context[index].kind = .fact(
            expression: expression, visibility: .hidden, time: time, useLocation: useLocation)
        }
      }
      return step
    case .hide(let usable):
      state.context = try enabledHideStep(state.context, usable, onWarning)
      return step
    case .assert(let sequent, let proof):
      let levels = try getLevels(state.context, step)
      let definition = try enabledGetStepDefinition(step, AT_NOWHERE, .always)
      let baseLen = state.context.count
      let innerContext =
        state.context + sequent.context + [ENABLED_DUMMY_FACT, definition, ENABLED_DUMMY_FACT]
      let inner = EnabledCheckState(
        context: innerContext,
        level: 0,
        hasDirective: !isChecking
          && (state.hasDirective || hasFactDirectiveInRange(innerContext, baseLen)))
      guard case .defn(let defn, _, _, _, _) = definition.kind else { throw TlapmBugError() }
      stepLevels[enabledStepKey(defn)] = levels.hyps
      let innerProof = try visitProof(inner, proof)
      state.level = inner.level < 2 ? inner.level : min(levels.sequent, inner.level)
      stepLevels[enabledStepKey(defn)] = state.level
      let assertFact = enabledGetAssertionFact(step, .always)
      state.context.append(definition)
      state.context.append(assertFact)
      if !isChecking && !state.hasDirective,
        case .fact(let expression, _, _, _) = assertFact.kind,
        isEnabledAxiomsDirective(
          state.context, state.context.count - 1, expression)
      {
        state.hasDirective = true
      }
      step.kind = .assert(sequent: sequent, proof: innerProof)
      return step
    case .suffices(let sequent, let proof):
      let levels = try getLevels(state.context, step)
      let definition = try enabledGetStepDefinition(step, AT_NOWHERE, .always)
      let assertFact = enabledGetAssertionFact(step, .always)
      let innerContext = state.context + [definition, assertFact]
      let inner = EnabledCheckState(
        context: innerContext,
        level: 0,
        hasDirective: !isChecking
          && (state.hasDirective
            || {
              if case .fact(let expression, _, _, _) = assertFact.kind {
                return isEnabledAxiomsDirective(innerContext, innerContext.count - 1, expression)
              }
              return false
            }()))
      guard case .defn(let defn, _, _, _, _) = definition.kind else { throw TlapmBugError() }
      stepLevels[enabledStepKey(defn)] = levels.sequent
      let innerProof = try visitProof(inner, proof)
      state.level = max(levels.sequent, inner.level)
      stepLevels[enabledStepKey(defn)] = levels.hyps
      let beforeLen = state.context.count
      state.context.append(contentsOf: sequent.context)
      state.context.append(contentsOf: [ENABLED_DUMMY_FACT, definition, ENABLED_DUMMY_FACT])
      if !isChecking && !state.hasDirective
        && hasFactDirectiveInRange(state.context, beforeLen)
      {
        state.hasDirective = true
      }
      step.kind = .suffices(sequent: sequent, proof: innerProof)
      return step
    case .use(let usable, let isOnly):
      let facts = usable.facts
      if usable.defs.isEmpty && facts.count == 1 {
        let fact = getFact(facts[0], .visible, .always, facts[0].location)
        state.context.append(fact)
        if !isChecking && !state.hasDirective,
          case .fact(let expression, _, _, _) = fact.kind,
          isEnabledAxiomsDirective(state.context, state.context.count - 1, expression)
        {
          state.hasDirective = true
        }
      } else {
        for _ in facts { state.context.append(ENABLED_DUMMY_FACT) }
      }
      return step
    case .define(let definitions):
      for definition in definitions {
        state.context.append(enabledGetDefineHyp(definition))
      }
      return step
    default:
      throw TlapmBugError()
    }
  }

  func visitProof(_ state: EnabledCheckState, _ innerProof: Proof) throws -> Proof {
    switch innerProof.kind {
    case .omitted, .error:
      return innerProof
    case .obvious:
      return try checkLeaf(state, innerProof, false)
    case .by(_, let isOnly):
      return try checkLeaf(state, innerProof, isOnly)
    case .steps(let steps, let qed):
      let mapped = try steps.map { try visitStep(state, $0) }
      let mappedQed = QedStep(
        proof: try visitProof(state, qed.proof), location: qed.location, step: qed.step,
        method: qed.method, isSuppressed: qed.isSuppressed)
      innerProof.kind = .steps(steps: mapped, qed: mappedQed)
      return innerProof
    }
  }

  let initial:
    EnabledCheckState
  if case .steps = proof.kind {
    initial = EnabledCheckState(
      context: initialContext, level: 0,
      hasDirective: !isChecking && hasFactDirectiveInRange(initialContext, 0))
  } else {
    initial = EnabledCheckState(
      context: initialContext, level: 0,
      hasDirective: !isChecking && hasFactDirectiveInRange(initialContext, 0))
  }
  let visited = try visitProof(initial, proof)
  return (isUsed, visited)
}

func checkEnabledAxioms(
  _ context: [Hyp], _ proof: Proof, _ onWarning: @escaping Warn
) throws -> Proof {
  let first = try enabledVisitTheorem(context, proof, onWarning, false)
  if first.isUsed {
    return try enabledVisitTheorem(context, proof, onWarning, true).proof
  }
  return proof
}
