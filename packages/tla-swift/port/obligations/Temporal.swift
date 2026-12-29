/// tla-ts src/obligations/temporal.ts

private func isApplied(_ expression: Expr, _ builtins: [ProofBuiltin]) -> Bool {
  guard case .apply(let op, _) = expression.core, case .internal(let builtin) = op.core else {
    return false
  }
  return builtins.contains(builtin)
}

private func applyUnchanged(_ expression: Expr) -> Expr {
  applyBuiltin(.unchanged, [expression], expression.props)
}

private func getEquality(_ expression: Expr) -> Expr {
  let prime = applyBuiltin(.prime, [expression], expression.props)
  return applyBuiltin(.eq, [prime, expression], expression.props)
}

func rewriteUnchanged(_ expression: Expr) -> Expr {
  func flatten(_ inner: Expr) -> [Expr] {
    if case .tuple(let elements) = inner.core { return elements.flatMap(flatten) }
    return [inner]
  }
  let items = flatten(expression)
  if items.isEmpty { return getTrue(expression.props) }
  if items.count == 1 { return getEquality(items[0]) }
  return placeAt(.list(.and, items: items.map(getEquality)), expression.props)
}

private func rewrite(_ match: @escaping (Expr, (Expr) -> Expr) -> Expr?) -> (Expr) -> Expr {
  TemporalRewriter(match).recurse
}

private final class TemporalRewriter {
  private let match: (Expr, (Expr) -> Expr) -> Expr?

  init(_ match: @escaping (Expr, (Expr) -> Expr) -> Expr?) {
    self.match = match
  }

  func recurse(_ expression: Expr) -> Expr {
    match(expression, recurse) ?? mapChildren(expression, recurse)
  }
}

let expandLeadsto = rewrite { expression, recurse in
  guard isBuiltinApply(expression, .leadsto), case .apply(_, let args) = expression.core,
    let left = args.first, args.indices.contains(1)
  else { return nil }
  let antecedent = recurse(left)
  let consequent = applyBuiltin(.diamond, [recurse(args[1])], expression.props)
  let implication = applyBuiltin(.implies, [antecedent, consequent], expression.props)
  return applyBuiltin(.boxTrue, [implication], expression.props)
}

let expandFairness = rewrite { expression, _ in
  guard case .fair(let fairness, let subscriptExpr, let action) = expression.core else {
    return nil
  }
  let sub = placeAt(.sub(.dia, action: action, subscript: subscriptExpr), action.props)
  let enabled = applyBuiltin(.enabled, [sub], action.props)
  let outer: ProofBuiltin = fairness == .weak ? .diamond : .boxTrue
  let inner: ProofBuiltin = fairness == .weak ? .boxTrue : .diamond
  let antecedent = applyBuiltin(outer, [applyBuiltin(inner, [enabled], action.props)], action.props)
  let tsub = placeAt(.tsub(.dia, action: action, subscript: subscriptExpr), action.props)
  let consequent = applyBuiltin(.boxTrue, [tsub], action.props)
  return applyBuiltin(.implies, [antecedent, consequent], action.props)
}

let expandAction = rewrite { expression, recurse in
  let modal: Modal
  let oldAction: Expr
  let oldSubscript: Expr
  switch expression.core {
  case .sub(let kind, let action, let subscriptExpr),
    .tsub(let kind, let action, let subscriptExpr):
    (modal, oldAction, oldSubscript) = (kind, action, subscriptExpr)
  default:
    return nil
  }
  let action = recurse(oldAction)
  let subscriptExpr = recurse(oldSubscript)
  let step: Expr
  if modal == .box {
    step = applyBuiltin(.disj, [action, applyUnchanged(subscriptExpr)], expression.props)
  } else {
    let negation = applyBuiltin(.neg, [applyUnchanged(subscriptExpr)], expression.props)
    step = applyBuiltin(.conj, [action, negation], expression.props)
  }
  if case .sub = expression.core { return step }
  return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], expression.props)
}

private let expandUnchanged = rewrite { expression, _ in
  guard isBuiltinApply(expression, .unchanged), case .apply(_, let args) = expression.core,
    let arg = args.first
  else { return nil }
  return rewriteUnchanged(arg)
}

private let temporalBuiltins: Set<ProofBuiltin> = [
  .prime, .strongPrime, .leadsto, .enabled, .unchanged, .cdot, .actplus, .boxTrue, .boxFalse,
  .diamond,
]

func isConstantDefinition(_ body: Expr, _ getScope: () -> ProofScope?) -> Bool {
  isConstant(getScope(), body)
}

private func isConstantHypAt(_ scope: ProofScope?, _ hyp: Hyp, _ boundDepth: Int) -> Bool {
  switch hyp.core {
  case .fresh(let fresh):
    return fresh.level == .constant
      && (fresh.domain.map { isConstantAt(scope, $0, boundDepth) } ?? true)
  case .defn(let defn):
    guard case .operator(_, let body, _) = defn.definition.core else { return false }
    return isConstantAt(scope, body, boundDepth)
  case .fact(let fact):
    return isConstantAt(scope, fact.expression, boundDepth)
  case .flex:
    return false
  }
}

private func isConstantListAt(_ scope: ProofScope?, _ items: [Expr], _ boundDepth: Int) -> Bool {
  for item in items {
    if !isConstantAt(scope, item, boundDepth) { return false }
  }
  return true
}

private func isConstantAt(_ scope: ProofScope?, _ expression: Expr, _ boundDepth: Int) -> Bool {
  switch expression.core {
  case .ix(let index):
    if index <= boundDepth { return true }
    guard let found = getScopeAt(scope, index &- boundDepth &- 1) else { return false }
    if case .fresh(let fresh) = found.hyp.core { return fresh.level == .constant }
    guard case .defn(let defn) = found.hyp.core,
      case .operator(_, let body, _) = defn.definition.core, !defn.isConstnessUnset
    else { return false }
    return isConstantAt(found.rest, body, 0)
  case .opaque, .string, .num, .at:
    return true
  case .internal(let builtin):
    return !temporalBuiltins.contains(builtin)
  case .tquant, .sub, .tsub, .fair:
    return false
  case .lambda(let params, let body):
    return isConstantAt(scope, body, boundDepth + params.count)
  case .sequent(let sequent):
    var curScope = scope
    if boundDepth > 0 {
      for _ in 0..<boundDepth { curScope = adjoin(curScope, dummyConstFresh) }
    }
    for hyp in sequent.context {
      if !isConstantHypAt(curScope, hyp, 0) { return false }
      curScope = adjoin(curScope, hyp)
    }
    return isConstantAt(curScope, sequent.active, 0)
  case .bang(let inner, _), .with(let inner, _), .dot(let inner, _), .parens(let inner, _):
    return isConstantAt(scope, inner, boundDepth)
  case .apply(let op, let args):
    return isConstantAt(scope, op, boundDepth) && isConstantListAt(scope, args, boundDepth)
  case .letIn(let definitions, let body):
    var curScope = scope
    if boundDepth > 0 {
      for _ in 0..<boundDepth { curScope = adjoin(curScope, dummyConstFresh) }
    }
    for definition in definitions {
      guard case .operator(_, let inner, _) = definition.core,
        isConstantAt(curScope, inner, 0)
      else { return false }
      curScope = adjoin(curScope, getLocalDefn(definition))
    }
    return isConstantAt(curScope, body, 0)
  case .quant(_, let bounds, let body), .fcn(let bounds, let body), .setOf(let body, let bounds):
    for bound in bounds {
      if case .domain(let domain) = bound.domain, !isConstantAt(scope, domain, boundDepth) {
        return false
      }
    }
    return isConstantAt(scope, body, boundDepth + bounds.count)
  case .choose(_, let domain, let body):
    return (domain.map { isConstantAt(scope, $0, boundDepth) } ?? true)
      && isConstantAt(scope, body, boundDepth + 1)
  case .setSt(_, let domain, let body):
    return isConstantAt(scope, domain, boundDepth) && isConstantAt(scope, body, boundDepth + 1)
  case .ifThenElse(let condition, let consequent, let alternative):
    return isConstantAt(scope, condition, boundDepth)
      && isConstantAt(scope, consequent, boundDepth)
      && isConstantAt(scope, alternative, boundDepth)
  case .list(_, let items):
    return isConstantListAt(scope, items, boundDepth)
  case .tuple(let elements), .setEnum(let elements):
    return isConstantListAt(scope, elements, boundDepth)
  case .product(let factors):
    return isConstantListAt(scope, factors, boundDepth)
  case .fcnApp(let function, let args):
    return isConstantAt(scope, function, boundDepth) && isConstantListAt(scope, args, boundDepth)
  case .rect(let fields), .record(let fields):
    for field in fields {
      if !isConstantAt(scope, field.value, boundDepth) { return false }
    }
    return true
  case .arrow(let domain, let range):
    return isConstantAt(scope, domain, boundDepth) && isConstantAt(scope, range, boundDepth)
  case .except(let function, let specs):
    if !isConstantAt(scope, function, boundDepth) { return false }
    for spec in specs {
      for point in spec.trail {
        if case .apply(let inner) = point, !isConstantAt(scope, inner, boundDepth) { return false }
      }
      if !isConstantAt(scope, spec.value, boundDepth) { return false }
    }
    return true
  case .caseOf(let arms, let other):
    for arm in arms {
      if !isConstantAt(scope, arm.condition, boundDepth)
        || !isConstantAt(scope, arm.body, boundDepth)
      {
        return false
      }
    }
    return other.map { isConstantAt(scope, $0, boundDepth) } ?? true
  }
}

private let dummyConstFresh = getFresh("", .constant)

func isConstant(_ scope: ProofScope?, _ expression: Expr) -> Bool {
  isConstantAt(scope, expression, 0)
}

private func isClosed(_ scope: ProofScope?, _ expression: Expr, _ isBox: Bool) -> Bool {
  if isConstant(scope, expression) { return true }
  if case .internal(let builtin) = expression.core {
    return [ProofBuiltin.eq, .neq, .unchanged, .true, .false].contains(builtin)
  }
  if case .list(_, let items) = expression.core {
    return items.allSatisfy { isClosed(scope, $0, isBox) }
  }
  if case .sequent(let sequent) = expression.core {
    let context = sequent.context
    // Deviation from tlapm: b91fb6c looks only at what a sequent proves, so PTL turns a fact that holds under an assumption about one state into an invariant. tlapm fixed it in d7d7247.
    if context.contains(where: { hyp in
      switch hyp.core {
      case .fact: return true
      case .fresh(let fresh): return fresh.domain != nil
      default: return false
      }
    }) {
      return false
    }
    return isClosed(adjoinAll(scope, context), sequent.active, isBox)
  }
  guard case .apply(_, let args) = expression.core else { return false }
  if isApplied(expression, [.boxTrue, .boxFalse]) && isBox { return true }
  if isApplied(expression, [.diamond]) && !isBox { return true }
  if args.count == 1 && isApplied(expression, [.boxTrue, .boxFalse, .diamond, .prime]) {
    return isClosed(scope, args[0], isBox)
  }
  if args.count == 1 && isApplied(expression, [.neg]) { return isClosed(scope, args[0], !isBox) }
  if args.count == 2 && isApplied(expression, [.conj, .disj]) {
    return isClosed(scope, args[0], isBox) && isClosed(scope, args[1], isBox)
  }
  if args.count == 2 && isApplied(expression, [.implies]) {
    return isClosed(scope, args[0], !isBox) && isClosed(scope, args[1], isBox)
  }
  if args.count == 2 && isApplied(expression, [.equiv]) {
    return [true, false].allSatisfy { isFlipped in
      isClosed(scope, args[0], isBox != isFlipped) && isClosed(scope, args[1], isBox == isFlipped)
    }
  }
  // Deviation from tlapm: b91fb6c takes any operator of closed arguments as closed, also one that negates them. tlapm fixed it in d7d7247.
  return false
}

func getTime(_ scope: ProofScope?, _ expression: Expr) -> Time {
  if isConstantAt(scope, expression, 0) { return .always }
  return isClosed(
    scope, expandLeadsto(expandFairness(expandAction(expandUnchanged(expression)))), true)
    ? .always : .now
}

func getScopeTime(_ outer: [Hyp], _ context: [Hyp], _ time: Time) -> Time {
  if time == .now { return time }
  var scope: ProofScope?
  for index in context.indices {
    let hyp = context[index]
    if case .fact(let fact) = hyp.core, fact.time == .now { return .now }
    guard case .fresh(let fresh) = hyp.core, let domain = fresh.domain else { continue }
    if scope == nil { scope = adjoinAll(nil, outer) }
    // Deviation from tlapm: b91fb6c ignores the bound of NEW, so PTL takes f \in {x} as true in every state. tlapm fixed it in f8e0a45, which also rejects constant bounds.
    if !isConstant(adjoinAll(scope, Array(context.prefix(index))), domain) { return .now }
  }
  return time
}
