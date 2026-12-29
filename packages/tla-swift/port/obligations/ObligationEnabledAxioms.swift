/// tla-ts src/obligations/enabled-axioms.ts

private final class CheckState {
  var context: [Hyp]
  var level: Int
  var hasDirective: Bool

  init(context: [Hyp], level: Int, hasDirective: Bool) {
    self.context = context
    self.level = level
    self.hasDirective = hasDirective
  }
}

private let dummyFact = getFact(atNowhere, .visible, .always, nil)

private func getTarget(_ context: [Hyp], _ index: Int, _ expression: Expr) -> Hyp? {
  guard case .ix(let offset) = expression.core else { return nil }
  let targetIndex = index &- offset
  return context.indices.contains(targetIndex) ? context[targetIndex] : nil
}

// Deviation from tlapm: Aliases can select ENABLEDaxioms regardless of their declaration name.
private func isDirective(_ context: [Hyp], _ index: Int, _ expression: Expr) -> Bool {
  if case .with(_, let method) = expression.core {
    return method.name == "enabledaxioms"
  }
  guard let citedHyp = getCitedDefinition(context, index, expression),
    case .defn(let cited) = citedHyp.core
  else { return false }
  switch cited.definition.core {
  case .operator(_, let body, _):
    if case .with(_, let method) = body.core {
      return cited.visibility == .visible && method.name == "enabledaxioms"
    }
    return false
  case .bpragma(_, _, let methods):
    let args: [Expr]?
    if case .apply(_, let callArgs) = expression.core { args = callArgs } else { args = nil }
    for settings in methods {
      var argumentIndex = 0
      var isEnabled = false
      for setting in settings {
        if setting.hint == "prover" {
          switch setting.value {
          case .default:
            if let args, args.indices.contains(argumentIndex),
              case .string(let value) = args[argumentIndex].core
            {
              isEnabled = value == "enabledaxioms"
            } else {
              isEnabled = false
            }
          case .string(let value):
            isEnabled = value == "enabledaxioms"
          case .float:
            isEnabled = false
          }
        }
        if case .default = setting.value { argumentIndex &+= 1 }
      }
      if isEnabled && argumentIndex == (args?.count ?? 0) { return true }
    }
    return false
  default:
    return false
  }
}

// Deviation from tlapm: a bare reference to an action is an action-level assumption too.
func getAssumptionLevel(_ context: [Hyp], _ stepLevels: [ObjectIdentifier: Int]? = nil) throws
  -> Int
{
  var scope: ProofScope?
  var level = 0
  for index in context.indices {
    let hyp = context[index]
    let previous = scope
    scope = adjoin(scope, hyp)
    guard case .fact(let fact) = hyp.core, fact.visibility == .visible else { continue }
    if case .at = fact.expression.core { continue }
    let target = getTarget(context, index, fact.expression)
    let proved: Int?
    if let target, case .defn(let defnHyp) = target.core {
      proved = stepLevels?[ObjectIdentifier(defnHyp.definition)]
    } else {
      proved = nil
    }
    let exprLevel = try proved ?? getExprLevel(previous, fact.expression)
    level = max(level, exprLevel)
  }
  return level
}

private func getDefn(_ hyp: Hyp) throws -> Defn {
  guard case .defn(let defnHyp) = hyp.core else { throw TlapmBugError() }
  return defnHyp.definition
}

private final class TheoremVisitor {
  private let onWarning: Warn
  private let isChecking: Bool
  var isUsed = false
  private var stepLevels: [ObjectIdentifier: Int] = [:]

  init(_ onWarning: @escaping Warn, _ isChecking: Bool) {
    self.onWarning = onWarning
    self.isChecking = isChecking
  }

  private func getLevels(_ innerContext: [Hyp], _ sequent: Sequent) throws -> (
    hyps: Int, sequent: Int
  ) {
    if !isChecking { return (0, 0) }
    let hyps = try getContextLevel(adjoinAll(nil, innerContext), sequent.context)
    let activeLevel = try getLevelInfo(hyps.scope, sequent.active).level
    return (hyps.level, max(hyps.level, activeLevel))
  }

  private func checkLeaf(
    _ state: CheckState, _ innerProof: ObligationProof, _ isOnly: Bool
  ) throws -> ObligationProof {
    if !isChecking {
      if !isUsed && (state.hasDirective || innerProof.props.method?.name == "enabledaxioms") {
        isUsed = true
      }
      return innerProof
    }
    let innerContext = state.context
    let isFound =
      innerProof.props.method?.name == "enabledaxioms"
      || innerContext.enumerated().contains { index, hyp in
        guard case .fact(let fact) = hyp.core, fact.visibility == .visible else { return false }
        return isDirective(innerContext, index, fact.expression)
      }
    if isOnly && !isFound {
      var props = innerProof.props
      props.isEnabledAxiomsSound = true
      return ObligationProof(innerProof.core, props)
    }
    let level = try getAssumptionLevel(innerContext, stepLevels)
    if !isOnly { state.level = max(state.level, level) }
    var props = innerProof.props
    if !isFound || level <= 1 {
      props.isEnabledAxiomsSound = true
      return ObligationProof(innerProof.core, props)
    }
    onWarning(
      getErrorNote(
        innerProof.props.location,
        "ENABLEDaxioms depends on assumption of expression level > 1"
      )
    )
    props.isEnabledAxiomsSound = false
    return ObligationProof(innerProof.core, props)
  }

  private func hasFactDirectiveInRange(_ hyps: [Hyp], _ from: Int) -> Bool {
    guard from < hyps.count else { return false }
    for index in from..<hyps.count {
      if case .fact(let fact) = hyps[index].core, isDirective(hyps, index, fact.expression) {
        return true
      }
    }
    return false
  }

  private func visitStep(_ state: CheckState, _ step: ObligationStep) throws -> ObligationStep {
    switch step.core {
    case .forget(let forgotten):
      let count = state.context.count
      for index in state.context.indices where index &+ forgotten < count {
        let hyp = state.context[index]
        if case .fact(var fact) = hyp.core, fact.visibility == .visible {
          fact.visibility = .hidden
          state.context[index] = hyp.with(.fact(fact))
        }
      }
      return step
    case .hide(let usable):
      state.context = try hideStep(state.context, usable, onWarning)
      return step
    case .assert(let sequent, let proof):
      let levels = try getLevels(state.context, sequent)
      let definition = try getStepDefinition(step, atNowhere, .always)
      let defn = try getDefn(definition)
      let baseLen = state.context.count
      let innerCtx = state.context + sequent.context + [dummyFact, definition, dummyFact]
      let inner = CheckState(
        context: innerCtx,
        level: 0,
        hasDirective: !isChecking
          && (state.hasDirective || hasFactDirectiveInRange(innerCtx, baseLen))
      )
      stepLevels[ObjectIdentifier(defn)] = levels.hyps
      let innerProof = try visitProof(inner, proof)
      state.level = inner.level < 2 ? inner.level : min(levels.sequent, inner.level)
      stepLevels[ObjectIdentifier(defn)] = state.level
      // Deviation from tlapm: hiding a literal leaves the anonymous assertion of that literal visible.
      let assertFact = getAssertionFact(step, .always)
      state.context.append(definition)
      state.context.append(assertFact)
      if !isChecking && !state.hasDirective, case .fact(let fact) = assertFact.core,
        isDirective(state.context, state.context.count &- 1, fact.expression)
      {
        state.hasDirective = true
      }
      return ObligationStep(.assert(sequent, proof: innerProof), step.props)
    case .suffices(let sequent, let proof):
      let levels = try getLevels(state.context, sequent)
      let definition = try getStepDefinition(step, atNowhere, .always)
      let defn = try getDefn(definition)
      let assertFact = getAssertionFact(step, .always)
      let innerCtx = state.context + [definition, assertFact]
      let innerHasDirective: Bool
      if !isChecking {
        if state.hasDirective {
          innerHasDirective = true
        } else if case .fact(let fact) = assertFact.core {
          innerHasDirective = isDirective(innerCtx, innerCtx.count &- 1, fact.expression)
        } else {
          innerHasDirective = false
        }
      } else {
        innerHasDirective = false
      }
      let inner = CheckState(context: innerCtx, level: 0, hasDirective: innerHasDirective)
      stepLevels[ObjectIdentifier(defn)] = levels.sequent
      let innerProof = try visitProof(inner, proof)
      // Deviation from tlapm: a nested SUFFICES must retain the enclosing proof's dependence on its QED.
      state.level = max(levels.sequent, inner.level)
      stepLevels[ObjectIdentifier(defn)] = levels.hyps
      let beforeLen = state.context.count
      for hyp in sequent.context { state.context.append(hyp) }
      state.context.append(dummyFact)
      state.context.append(definition)
      state.context.append(dummyFact)
      if !isChecking && !state.hasDirective && hasFactDirectiveInRange(state.context, beforeLen) {
        state.hasDirective = true
      }
      return ObligationStep(.suffices(sequent, proof: innerProof), step.props)
    case .use(let usable, _):
      let facts = usable.facts
      if usable.defs.isEmpty && facts.count == 1, let first = facts.first {
        let fact = getFact(first, .visible, .always, first.location)
        state.context.append(fact)
        if !isChecking && !state.hasDirective
          && isDirective(state.context, state.context.count &- 1, first)
        {
          state.hasDirective = true
        }
      } else {
        for _ in facts { state.context.append(dummyFact) }
      }
      return step
    case .define(let definitions):
      for definition in definitions { state.context.append(getDefineHyp(definition)) }
      return step
    default:
      throw TlapmBugError()
    }
  }

  func visitProof(_ state: CheckState, _ innerProof: ObligationProof) throws -> ObligationProof {
    switch innerProof.core {
    case .omitted, .error:
      return innerProof
    case .obvious:
      return try checkLeaf(state, innerProof, false)
    case .by(_, let isOnly):
      return try checkLeaf(state, innerProof, isOnly)
    case .steps(let original, let qed):
      let steps = try original.map { try visitStep(state, $0) }
      let nextQed = QedStep(try visitProof(state, qed.proof), qed.props)
      return ObligationProof(.steps(steps, qed: nextQed), innerProof.props)
    }
  }
}

private func visitTheorem(
  _ context: [Hyp], _ proof: ObligationProof, _ onWarning: @escaping Warn, _ isChecking: Bool
) throws -> (isUsed: Bool, proof: ObligationProof) {
  let visitor = TheoremVisitor(onWarning, isChecking)
  let state = CheckState(
    context: context,
    level: 0,
    hasDirective: !isChecking
      && {
        for index in context.indices {
          if case .fact(let fact) = context[index].core,
            isDirective(context, index, fact.expression)
          {
            return true
          }
        }
        return false
      }()
  )
  let visited = try visitor.visitProof(state, proof)
  return (visitor.isUsed, visited)
}

func checkEnabledAxioms(
  _ context: [Hyp], _ proof: ObligationProof, _ onWarning: @escaping Warn
) throws -> ObligationProof {
  try visitTheorem(context, proof, onWarning, false).isUsed
    ? try visitTheorem(context, proof, onWarning, true).proof
    : proof
}
