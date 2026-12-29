/// tla-ts src/prover/prep/enabled-axioms.ts

private struct Rule {
  var name: String
  var left: Expr
  var right: Expr
}

private func makeTrueExpr() -> Expr {
  Expr(.internal(.true))
}

private func getOperands(_ expression: Expr, _ builtin: ProofBuiltin) -> [Expr]? {
  guard case .apply(let op, let args) = expression.core,
    case .internal(let actual) = op.core,
    actual == builtin,
    args.count == 2
  else { return nil }
  return args
}

private func getEnabled(_ expression: Expr) -> Expr? {
  guard case .apply(let op, let args) = expression.core,
    case .internal(.enabled) = op.core,
    args.count == 1
  else { return nil }
  return args[0]
}

private func getEnabledOperands(_ expression: Expr, _ builtin: ProofBuiltin) -> [Expr]? {
  guard let operands = getOperands(expression, builtin),
    let left = getEnabled(operands[0]),
    let right = getEnabled(operands[1])
  else { return nil }
  return [left, right]
}

private func getPrimedVariables(_ scope: ProofScope?, _ expression: Expr) throws
  -> OrderedSet<String>
{
  let names = OrderedSet<String>()
  func visit(_ state: (scope: ProofScope?, isPrimed: Bool), _ inner: Expr) throws -> Expr {
    let primed = (scope: state.scope, isPrimed: true)
    let builtin: ProofBuiltin?
    let args: [Expr]
    if case .apply(let op, let innerArgs) = inner.core {
      if case .internal(let b) = op.core { builtin = b } else { builtin = nil }
      args = innerArgs
    } else {
      builtin = nil
      args = []
    }
    let isSub: Bool
    if case .sub = inner.core { isSub = true } else { isSub = false }
    let isScoped =
      (builtin == .prime && args.count == 1)
      || builtin == .enabled
      || (builtin == .cdot && args.count == 2)
      || (builtin == .unchanged && args.count == 1)
      || isSub
    if isScoped && state.isPrimed { throw TlapmBugError() }
    if builtin == .prime && args.count == 1 {
      _ = try visit(primed, args[0])
    } else if builtin == .cdot && args.count == 2 {
      _ = try visit(state, args[1])
    } else if builtin == .unchanged && args.count == 1 {
      _ = try visit(primed, args[0])
    } else if case .sub(_, let action, let subscriptExpr) = inner.core {
      _ = try visit(state, action)
      _ = try visit(primed, subscriptExpr)
    } else if case .ix(let index) = inner.core {
      guard let hyp = getScopeAt(state.scope, index - 1)?.hyp else { throw TlapmBugError() }
      if case .flex(let name) = hyp.core, state.isPrimed { names.add(name) }
    } else if builtin != .enabled {
      _ = try mapScoped(state, inner, visit) { current, hyp in
        (scope: adjoin(current.scope, hyp), isPrimed: current.isPrimed)
      }
    }
    return inner
  }
  _ = try visit((scope: scope, isPrimed: false), expression)
  return names
}

private func isDisjoint(_ scope: ProofScope?, _ left: Expr, _ right: Expr) throws -> Bool {
  let leftNames = try getPrimedVariables(scope, left)
  let rightNames = try getPrimedVariables(scope, right)
  return rightNames.allSatisfy { !leftNames.has($0) }
}

private func getRule(_ scope: ProofScope?, _ goal: Expr) throws -> Rule? {
  func getLevelOf(_ expression: Expr) throws -> Int {
    try getLevelInfo(scope, expression).level
  }
  func assertActions(_ left: Expr, _ right: Expr) throws {
    if try (getLevelOf(left) > 2) || (getLevelOf(right) > 2) { throw TlapmBugError() }
  }
  let enabled = getEnabled(goal)
  if let enabled, let enabledDisjunction = getOperands(enabled, .disj) {
    try assertActions(enabledDisjunction[0], enabledDisjunction[1])
    return Rule(name: "abdisj_inverse", left: enabledDisjunction[0], right: enabledDisjunction[1])
  }
  if let disjunction = getEnabledOperands(goal, .disj) {
    try assertActions(disjunction[0], disjunction[1])
    return Rule(name: "abdisj", left: disjunction[0], right: disjunction[1])
  }
  if let enabled, let enabledConjunction = getOperands(enabled, .conj) {
    let left = enabledConjunction[0]
    let right = enabledConjunction[1]
    let isApart = try isDisjoint(scope, left, right)
    try assertActions(left, right)
    if !isApart { return nil }
    return Rule(
      name: (try getLevelOf(left)) == 2 ? "abconj_inverse" : "pconj_inverse",
      left: left, right: right)
  }
  if let conjunction = getEnabledOperands(goal, .conj) {
    return (try isDisjoint(scope, conjunction[0], conjunction[1]))
      ? Rule(name: "abconj", left: conjunction[0], right: conjunction[1])
      : nil
  }
  if let operands = getOperands(goal, .conj), let action = getEnabled(operands[1]) {
    return try (getLevelOf(operands[0]) <= 1) && (getLevelOf(action) <= 2)
      ? Rule(name: "pconj", left: operands[0], right: action)
      : nil
  }
  if let equivalence = getEnabledOperands(goal, .equiv) ?? getEnabledOperands(goal, .eq) {
    return Rule(name: "equiv", left: equivalence[0], right: equivalence[1])
  }
  guard let implication = getEnabledOperands(goal, .implies) else { return nil }
  return Rule(name: "implies", left: implication[0], right: implication[1])
}

// When no rule applies, tlapm records the obligation as not tried.
func implicationToEnabled(_ sequent: Sequent, _ locus: Locus?, _ onWarning: Warn) throws -> Sequent
{
  let goalScope = adjoinAll(nil, sequent.context)
  let rule = try getRule(goalScope, sequent.active)
  var isPremise = false
  var isLeftBoolean = false
  var isRightBoolean = false
  for (index, hyp) in sequent.context.enumerated() {
    guard let rule, case .fact(let factHyp) = hyp.core, factHyp.visibility == .visible else {
      continue
    }
    let amount = sequent.context.count - index
    let fact = factHyp.expression
    func isLeft(_ expression: Expr) throws -> Bool {
      try isEqualExpr(shiftExpr(amount, expression), rule.left)
    }
    func isRight(_ expression: Expr) throws -> Bool {
      try isEqualExpr(shiftExpr(amount, expression), rule.right)
    }
    func isPair(_ operands: [Expr]?, _ names: [String]) throws -> Bool {
      guard let operands else { return false }
      return try isLeft(operands[0]) && isRight(operands[1]) && names.contains(rule.name)
    }
    let enabled = getEnabled(fact)
    let enabledConjunction = enabled.flatMap { getOperands($0, .conj) }
    let enabledDisjunction = enabled.flatMap { getOperands($0, .disj) }
    let conjunction = getOperands(fact, .conj)
    let action = conjunction.flatMap { getEnabled($0[1]) }
    let factPair = conjunction.flatMap { pair in action.map { [pair[0], $0] } }
    let membership = getOperands(fact, .mem)
    let isBoolean: Bool
    if let membership, case .internal(.boolean) = membership[1].core {
      isBoolean = true
    } else {
      isBoolean = false
    }
    if try isPair(enabledConjunction, ["pconj"])
      || isPair(enabledDisjunction, ["abdisj"])
      || isPair(getEnabledOperands(fact, .disj), ["abdisj_inverse"])
      || isPair(enabledConjunction, ["abconj"])
      || isPair(getEnabledOperands(fact, .conj), ["abconj_inverse", "pconj_inverse"])
      || isPair(factPair, ["pconj_inverse"])
    {
      isPremise = true
    } else if try isPair(getOperands(fact, .equiv), ["equiv"]) {
      isPremise = true
      isLeftBoolean = true
      isRightBoolean = true
    } else if try isPair(getOperands(fact, .eq), ["equiv"]) {
      isPremise = true
    } else if let membership, isBoolean, try isLeft(membership[0]) {
      isLeftBoolean = true
    } else if let membership, isBoolean, try isRight(membership[0]) {
      isRightBoolean = true
    } else if try isPair(getOperands(fact, .implies), ["implies"]) {
      isPremise = true
    }
  }
  guard let rule, isPremise, isLeftBoolean, isRightBoolean else {
    throw TlaProverError("ENABLEDaxioms proof directive did not succeed.\n")
  }
  onWarning(
    ObligationWarning(text: "\(getAtPrefix(locus))[INFO]\nProved \(rule.name)\n", channel: .stdout))
  return Sequent(context: sequent.context, active: makeTrueExpr())
}
