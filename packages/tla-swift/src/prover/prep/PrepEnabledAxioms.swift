import Foundation

private var enabledAxiomError: Error?

private func recordEnabledError(_ error: Error) {
  if enabledAxiomError == nil { enabledAxiomError = error }
}

private func takeEnabledError() throws {
  if let error = enabledAxiomError {
    enabledAxiomError = nil
    throw error
  }
}

private struct EnabledAxiomRule {
  let name: String
  let left: Expr
  let right: Expr
}

private func getOperands(_ expression: Expr, _ builtin: ObligationBuiltin) -> [Expr]? {
  if case .apply(let op, let args) = expression.kind, case .internal(let b) = op.kind,
    b == builtin, args.count == 2
  {
    return args
  }
  return nil
}

private func getEnabled(_ expression: Expr) -> Expr? {
  if case .apply(let op, let args) = expression.kind, case .internal(let b) = op.kind,
    b == .enabled, args.count == 1
  {
    return args[0]
  }
  return nil
}

private func getEnabledOperands(_ expression: Expr, _ builtin: ObligationBuiltin) -> [Expr]? {
  guard let operands = getOperands(expression, builtin) else { return nil }
  guard let left = getEnabled(operands[0]), let right = getEnabled(operands[1]) else {
    return nil
  }
  return [left, right]
}

private struct PrimedVisitState {
  var scope: ObligationScope?
  var isPrimed: Bool
}

private func getPrimedVariables(_ scope: ObligationScope?, _ expression: Expr) -> Set<String> {
  var names = Set<String>()
  func visit(_ state: PrimedVisitState, _ inner: Expr) -> Expr {
    let primed = PrimedVisitState(scope: state.scope, isPrimed: true)
    var builtin: ObligationBuiltin? = nil
    var args: [Expr] = []
    if case .apply(let op, let applyArgs) = inner.kind {
      args = applyArgs
      if case .internal(let b) = op.kind { builtin = b }
    }
    var isSub = false
    if case .sub = inner.kind { isSub = true }
    let isScoped =
      (builtin == .prime && args.count == 1)
      || builtin == .enabled
      || (builtin == .cdot && args.count == 2)
      || (builtin == .unchanged && args.count == 1)
      || isSub
    if isScoped && state.isPrimed {
      recordEnabledError(TlapmBugError())
      return inner
    }
    if builtin == .prime && args.count == 1 {
      _ = visit(primed, args[0])
    } else if builtin == .cdot && args.count == 2 {
      _ = visit(state, args[1])
    } else if builtin == .unchanged && args.count == 1 {
      _ = visit(primed, args[0])
    } else if case .sub(_, let action, let subscriptExpr) = inner.kind {
      _ = visit(state, action)
      _ = visit(primed, subscriptExpr)
    } else if case .ix(let index) = inner.kind {
      guard let hyp = getScopeAt(state.scope, index - 1)?.hyp else {
        recordEnabledError(TlapmBugError())
        return inner
      }
      if case .flex(let name) = hyp.kind, state.isPrimed { names.insert(name) }
    } else if builtin != .enabled {
      _ = mapScoped(
        state, inner, visit,
        { current, hyp in
          PrimedVisitState(scope: adjoin(current.scope, hyp), isPrimed: current.isPrimed)
        })
    }
    return inner
  }
  _ = visit(PrimedVisitState(scope: scope, isPrimed: false), expression)
  return names
}

private func isDisjoint(_ scope: ObligationScope?, _ left: Expr, _ right: Expr) -> Bool {
  let leftNames = getPrimedVariables(scope, left)
  let rightNames = getPrimedVariables(scope, right)
  return rightNames.allSatisfy { !leftNames.contains($0) }
}

private func getRule(_ scope: ObligationScope?, _ goal: Expr) -> EnabledAxiomRule? {
  func getLevelOf(_ expression: Expr) -> Int {
    do {
      return try getLevelInfo(scope, expression).level
    } catch {
      recordEnabledError(error)
      return 0
    }
  }
  func assertActions(_ left: Expr, _ right: Expr) {
    if getLevelOf(left) > 2 || getLevelOf(right) > 2 {
      recordEnabledError(TlapmBugError())
    }
  }
  let enabled = getEnabled(goal)
  if let enabled, let enabledDisjunction = getOperands(enabled, .disj) {
    assertActions(enabledDisjunction[0], enabledDisjunction[1])
    return EnabledAxiomRule(
      name: "abdisj_inverse", left: enabledDisjunction[0], right: enabledDisjunction[1])
  }
  if let disjunction = getEnabledOperands(goal, .disj) {
    assertActions(disjunction[0], disjunction[1])
    return EnabledAxiomRule(name: "abdisj", left: disjunction[0], right: disjunction[1])
  }
  if let enabled, let enabledConjunction = getOperands(enabled, .conj) {
    let left = enabledConjunction[0]
    let right = enabledConjunction[1]
    let isApart = isDisjoint(scope, left, right)
    assertActions(left, right)
    if !isApart { return nil }
    return EnabledAxiomRule(
      name: getLevelOf(left) == 2 ? "abconj_inverse" : "pconj_inverse", left: left, right: right)
  }
  if let conjunction = getEnabledOperands(goal, .conj) {
    return isDisjoint(scope, conjunction[0], conjunction[1])
      ? EnabledAxiomRule(name: "abconj", left: conjunction[0], right: conjunction[1])
      : nil
  }
  let operands = getOperands(goal, .conj)
  let action = operands.flatMap { getEnabled($0[1]) }
  if let operands, let action {
    return getLevelOf(operands[0]) <= 1 && getLevelOf(action) <= 2
      ? EnabledAxiomRule(name: "pconj", left: operands[0], right: action)
      : nil
  }
  if let equivalence = getEnabledOperands(goal, .equiv) ?? getEnabledOperands(goal, .eq) {
    return EnabledAxiomRule(name: "equiv", left: equivalence[0], right: equivalence[1])
  }
  if let implication = getEnabledOperands(goal, .implies) {
    return EnabledAxiomRule(name: "implies", left: implication[0], right: implication[1])
  }
  return nil
}

func implicationToEnabled(_ sequent: Sequent, _ locus: Locus?, _ onWarning: @escaping Warn) throws
  -> Sequent
{
  let goalScope = adjoinAll(nil, sequent.context)
  let rule = getRule(goalScope, sequent.active)
  try takeEnabledError()
  var isPremise = false
  var isLeftBoolean = false
  var isRightBoolean = false
  for (index, hyp) in sequent.context.enumerated() {
    guard let rule else { continue }
    guard case .fact(let fact, let visibility, _, _) = hyp.kind, visibility == .visible else {
      continue
    }
    let amount = sequent.context.count - index
    func isLeft(_ expression: Expr) -> Bool {
      do {
        return try isEqualExpr(shiftExpr(amount, expression), rule.left)
      } catch {
        recordEnabledError(error)
        return false
      }
    }
    func isRight(_ expression: Expr) -> Bool {
      do {
        return try isEqualExpr(shiftExpr(amount, expression), rule.right)
      } catch {
        recordEnabledError(error)
        return false
      }
    }
    func isPair(_ operands: [Expr]?, _ names: [String]) -> Bool {
      guard let operands, operands.count >= 2 else { return false }
      return isLeft(operands[0]) && isRight(operands[1]) && names.contains(rule.name)
    }
    let enabled = getEnabled(fact)
    let enabledConjunction = enabled.flatMap { getOperands($0, .conj) }
    let conjunction = getOperands(fact, .conj)
    let action = conjunction.flatMap { getEnabled($0[1]) }
    let membership = getOperands(fact, .mem)
    var isBoolean = false
    if let membership, membership.count >= 2, case .internal(let b) = membership[1].kind,
      b == .boolean
    {
      isBoolean = true
    }
    if isPair(enabledConjunction, ["pconj"])
      || isPair(enabled.flatMap { getOperands($0, .disj) }, ["abdisj"])
      || isPair(getEnabledOperands(fact, .disj), ["abdisj_inverse"])
      || isPair(enabledConjunction, ["abconj"])
      || isPair(getEnabledOperands(fact, .conj), ["abconj_inverse", "pconj_inverse"])
      || isPair(conjunction.flatMap { c in action.map { [c[0], $0] } }, ["pconj_inverse"])
    {
      isPremise = true
    } else if isPair(getOperands(fact, .equiv), ["equiv"]) {
      isPremise = true
      isLeftBoolean = true
      isRightBoolean = true
    } else if isPair(getOperands(fact, .eq), ["equiv"]) {
      isPremise = true
    } else if let membership, isBoolean, isLeft(membership[0]) {
      isLeftBoolean = true
    } else if let membership, isBoolean, isRight(membership[0]) {
      isRightBoolean = true
    } else if isPair(getOperands(fact, .implies), ["implies"]) {
      isPremise = true
    }
  }
  try takeEnabledError()
  guard let rule, isPremise, isLeftBoolean, isRightBoolean else {
    throw TlaProverError("ENABLEDaxioms proof directive did not succeed.\n")
  }
  onWarning(
    ObligationWarning(
      text: "\(getAtPrefix(locus))[INFO]\nProved \(rule.name)\n", channel: .stdout, locus: nil))
  var result = sequent
  result.active = Expr(.internal(.true))
  return result
}
