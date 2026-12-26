import Foundation

private func isApplied(_ expression: Expr, _ builtins: [ObligationBuiltin]) -> Bool {
  if case .apply(let op, _) = expression.kind,
    case .internal(let builtin) = op.kind, builtins.contains(builtin)
  {
    return true
  }
  return false
}

private func applyUnchanged(_ expression: Expr) -> Expr {
  applyBuiltin(.unchanged, [expression], from: expression)
}

private func getEquality(_ expression: Expr) -> Expr {
  applyBuiltin(
    .eq,
    [applyBuiltin(.prime, [expression], from: expression), expression],
    from: expression)
}

func rewriteUnchanged(_ expression: Expr) -> Expr {
  func flatten(_ inner: Expr) -> [Expr] {
    if case .tuple(let elements) = inner.kind { return elements.flatMap(flatten) }
    return [inner]
  }
  let items = flatten(expression)
  if items.isEmpty { return getTrue(expression) }
  if items.count == 1 { return getEquality(items[0]) }
  return placeAt(.list(.and, items.map(getEquality)), from: expression)
}

private func rewrite(_ match: @escaping (Expr, @escaping (Expr) -> Expr) -> Expr?) -> (Expr) -> Expr {
  func recurse(_ expression: Expr) -> Expr {
    if let result = match(expression, recurse) { return result }
    return mapChildren(expression, recurse)
  }
  return recurse
}

let expandLeadsto: (Expr) -> Expr = rewrite { expression, recurse in
  guard isBuiltinApply(expression, .leadsto), case .apply(_, let args) = expression.kind,
    args.count >= 2
  else { return nil }
  return applyBuiltin(
    .boxTrue,
    [
      applyBuiltin(
        .implies,
        [
          recurse(args[0]),
          applyBuiltin(.diamond, [recurse(args[1])], from: expression),
        ], from: expression)
    ], from: expression)
}

let expandFairness: (Expr) -> Expr = rewrite { expression, _ in
  guard case .fair(let fairness, let subscriptExpr, let action) = expression.kind else {
    return nil
  }
  let enabled = applyBuiltin(
    .enabled,
    [placeAt(.sub(.dia, action, subscriptExpr), from: action)],
    from: action)
  let outer: ObligationBuiltin = fairness == .weak ? .diamond : .boxTrue
  let inner: ObligationBuiltin = fairness == .weak ? .boxTrue : .diamond
  return applyBuiltin(
    .implies,
    [
      applyBuiltin(outer, [applyBuiltin(inner, [enabled], from: action)], from: action),
      applyBuiltin(
        .boxTrue,
        [placeAt(.tsub(.dia, action, subscriptExpr), from: action)],
        from: action),
    ], from: action)
}

let expandAction: (Expr) -> Expr = rewrite { expression, recurse in
  switch expression.kind {
  case .sub(let modal, let action, let subscriptExpr):
    let mappedAction = recurse(action)
    let mappedSubscript = recurse(subscriptExpr)
    let unchanged = applyUnchanged(mappedSubscript)
    if modal == .box {
      return applyBuiltin(.disj, [mappedAction, unchanged], from: expression)
    }
    return applyBuiltin(
      .conj,
      [mappedAction, applyBuiltin(.neg, [unchanged], from: expression)],
      from: expression)
  case .tsub(let modal, let action, let subscriptExpr):
    let mappedAction = recurse(action)
    let mappedSubscript = recurse(subscriptExpr)
    let unchanged = applyUnchanged(mappedSubscript)
    let step: Expr
    if modal == .box {
      step = applyBuiltin(.disj, [mappedAction, unchanged], from: expression)
    } else {
      step = applyBuiltin(
        .conj,
        [mappedAction, applyBuiltin(.neg, [unchanged], from: expression)],
        from: expression)
    }
    return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], from: expression)
  default:
    return nil
  }
}

private let expandUnchanged: (Expr) -> Expr = rewrite { expression, _ in
  guard isBuiltinApply(expression, .unchanged), case .apply(_, let args) = expression.kind,
    let argument = args.first
  else { return nil }
  return rewriteUnchanged(argument)
}

private let TEMPORAL_BUILTINS: Set<ObligationBuiltin> = [
  .prime, .strongPrime, .leadsto, .enabled, .unchanged, .cdot, .actplus, .boxTrue, .boxFalse,
  .diamond,
]

private let DUMMY_CONST_FRESH = getFresh("", .constant)

private func isConstantHypAt(
  _ scope: ObligationScope?, _ hyp: Hyp, _ boundDepth: Int
) -> Bool {
  switch hyp.kind {
  case .fresh(_, _, let level, let domain, _):
    return level == .constant && (domain == nil || isConstantAt(scope, domain!, boundDepth))
  case .defn(let definition, _, _, _, _):
    if case .operator(_, let body, _) = definition.kind {
      return isConstantAt(scope, body, boundDepth)
    }
    return false
  case .fact(let expression, _, _, _):
    return isConstantAt(scope, expression, boundDepth)
  case .flex:
    return false
  }
}

private func isConstantListAt(
  _ scope: ObligationScope?, _ items: [Expr], _ boundDepth: Int
) -> Bool {
  for item in items where !isConstantAt(scope, item, boundDepth) { return false }
  return true
}

private func isConstantAt(
  _ scope: ObligationScope?, _ expression: Expr, _ boundDepth: Int
) -> Bool {
  switch expression.kind {
  case .ix(let index):
    if index <= boundDepth { return true }
    guard let found = getScopeAt(scope, index - boundDepth - 1) else { return false }
    let hyp = found.hyp
    if case .fresh(_, _, let level, _, _) = hyp.kind { return level == .constant }
    guard case .defn(let definition, _, _, _, let isConstnessUnset) = hyp.kind,
      case .operator(_, let body, _) = definition.kind
    else { return false }
    if isConstnessUnset == true { return false }
    return isConstantAt(found.rest, body, 0)
  case .opaque, .string, .num, .at:
    return true
  case .internal(let builtin):
    return !TEMPORAL_BUILTINS.contains(builtin)
  case .tquant, .sub, .tsub, .fair:
    return false
  case .lambda(let params, let body):
    return isConstantAt(scope, body, boundDepth + params.count)
  case .sequent(let sequent):
    var currentScope = scope
    if boundDepth > 0 {
      for _ in 0..<boundDepth { currentScope = adjoin(currentScope, DUMMY_CONST_FRESH) }
    }
    for hyp in sequent.context {
      if !isConstantHypAt(currentScope, hyp, 0) { return false }
      currentScope = adjoin(currentScope, hyp)
    }
    return isConstantAt(currentScope, sequent.active, 0)
  case .bang(let inner, _), .with(let inner, _), .dot(let inner, _), .parens(let inner, _):
    return isConstantAt(scope, inner, boundDepth)
  case .apply(let op, let args):
    return isConstantAt(scope, op, boundDepth) && isConstantListAt(scope, args, boundDepth)
  case .letExpr(let definitions, let body):
    var currentScope = scope
    if boundDepth > 0 {
      for _ in 0..<boundDepth { currentScope = adjoin(currentScope, DUMMY_CONST_FRESH) }
    }
    for definition in definitions {
      guard case .operator(_, let definitionBody, _) = definition.kind,
        isConstantAt(currentScope, definitionBody, 0)
      else { return false }
      currentScope = adjoin(currentScope, getLocalDefn(definition))
    }
    return isConstantAt(currentScope, body, 0)
  case .quant(_, let bounds, let body):
    for bound in bounds {
      if case .domain(let domain) = bound.domain,
        !isConstantAt(scope, domain, boundDepth)
      {
        return false
      }
    }
    return isConstantAt(scope, body, boundDepth + bounds.count)
  case .setOf(let element, let bounds):
    for bound in bounds {
      if case .domain(let domain) = bound.domain,
        !isConstantAt(scope, domain, boundDepth)
      {
        return false
      }
    }
    return isConstantAt(scope, element, boundDepth + bounds.count)
  case .fcn(let bounds, let body):
    for bound in bounds {
      if case .domain(let domain) = bound.domain,
        !isConstantAt(scope, domain, boundDepth)
      {
        return false
      }
    }
    return isConstantAt(scope, body, boundDepth + bounds.count)
  case .choose(_, let domain, let body):
    return (domain == nil || isConstantAt(scope, domain!, boundDepth))
      && isConstantAt(scope, body, boundDepth + 1)
  case .setSt(_, let domain, let body):
    return isConstantAt(scope, domain, boundDepth)
      && isConstantAt(scope, body, boundDepth + 1)
  case .ifExpr(let condition, let consequent, let alternative):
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
    return isConstantAt(scope, function, boundDepth)
      && isConstantListAt(scope, args, boundDepth)
  case .rect(let fields), .record(let fields):
    for field in fields where !isConstantAt(scope, field.value, boundDepth) { return false }
    return true
  case .arrow(let domain, let range):
    return isConstantAt(scope, domain, boundDepth) && isConstantAt(scope, range, boundDepth)
  case .except(let function, let specs):
    if !isConstantAt(scope, function, boundDepth) { return false }
    for spec in specs {
      for point in spec.trail {
        if case .apply(let pointExpr) = point, !isConstantAt(scope, pointExpr, boundDepth) {
          return false
        }
      }
      if !isConstantAt(scope, spec.value, boundDepth) { return false }
    }
    return true
  case .caseExpr(let arms, let other):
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

func isConstantDefinition(
  _ body: Expr, _ getScope: () -> ObligationScope?
) -> Bool {
  isConstant(getScope(), body)
}

func isConstant(_ scope: ObligationScope?, _ expression: Expr) -> Bool {
  isConstantAt(scope, expression, 0)
}

private func isClosed(_ scope: ObligationScope?, _ expression: Expr, _ isBox: Bool) -> Bool {
  if isConstant(scope, expression) { return true }
  switch expression.kind {
  case .internal(let builtin):
    return [.eq, .neq, .unchanged, .true, .false].contains(builtin)
  case .list(_, let items):
    return items.allSatisfy { isClosed(scope, $0, isBox) }
  case .sequent(let sequent):
    if sequent.context.contains(where: { hyp in
      if case .fact = hyp.kind { return true }
      if case .fresh(_, _, _, let domain, _) = hyp.kind { return domain != nil }
      return false
    }) {
      return false
    }
    return isClosed(adjoinAll(scope, sequent.context), sequent.active, isBox)
  case .apply(_, let args):
    if isApplied(expression, [.boxTrue, .boxFalse]) && isBox { return true }
    if isApplied(expression, [.diamond]) && !isBox { return true }
    if args.count == 1
      && isApplied(expression, [.boxTrue, .boxFalse, .diamond, .prime])
    {
      return isClosed(scope, args[0], isBox)
    }
    if args.count == 1 && isApplied(expression, [.neg]) {
      return isClosed(scope, args[0], !isBox)
    }
    if args.count == 2 && isApplied(expression, [.conj, .disj]) {
      return isClosed(scope, args[0], isBox) && isClosed(scope, args[1], isBox)
    }
    if args.count == 2 && isApplied(expression, [.implies]) {
      return isClosed(scope, args[0], !isBox) && isClosed(scope, args[1], isBox)
    }
    if args.count == 2 && isApplied(expression, [.equiv]) {
      return isClosed(scope, args[0], !isBox) && isClosed(scope, args[1], isBox)
        && isClosed(scope, args[0], isBox) && isClosed(scope, args[1], !isBox)
    }
    return false
  default:
    return false
  }
}

func getTime(_ scope: ObligationScope?, _ expression: Expr) -> ObligationTime {
  if isConstantAt(scope, expression, 0) { return .always }
  let expanded = expandLeadsto(
    expandFairness(expandAction(expandUnchanged(expression))))
  return isClosed(scope, expanded, true) ? .always : .now
}

func getScopeTime(
  _ outer: [Hyp], _ context: [Hyp], _ time: ObligationTime
) -> ObligationTime {
  if time == .now { return time }
  var scope: ObligationScope?
  for index in context.indices {
    let hyp = context[index]
    if case .fact(_, _, let hypTime, _) = hyp.kind, hypTime == .now { return .now }
    if case .fresh(_, _, _, let domain, _) = hyp.kind, let domain {
      if scope == nil { scope = adjoinAll(nil, outer) }
      if !isConstant(adjoinAll(scope, Array(context[0..<index])), domain) { return .now }
    }
  }
  return time
}

func getScopeTime(
  outer: [Hyp], context: [Hyp]
) -> ObligationTime {
  getScopeTime(outer, context, .always)
}
