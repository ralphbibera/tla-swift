import Foundation

private func deepen(_ depth: Int) -> Int { depth + 1 }

private func visitPositions(_ expression: Expr, _ count: Int, _ visit: (Int) -> Void) {
  func walk(_ depth: Int, _ inner: Expr) -> Expr {
    if case .ix(let index) = inner.kind {
      if index > depth { visit(count - (index - depth)) }
      return inner
    }
    return mapScoped(depth, inner, walk, { depth, _ in depth + 1 }, hyps: "all")
  }
  _ = walk(0, expression)
}

private func isRequired(_ hyp: Hyp) -> Bool {
  switch hyp.kind {
  case .defn: return false
  case .fresh(_, _, _, let domain, _): return domain != nil
  case .fact(_, let visibility, _, _): return visibility == .visible
  case .flex: return true
  }
}

private func isTrueName(_ hyp: Hyp) -> Bool {
  guard case .defn(let definition, _, _, _, _) = hyp.kind else { return false }
  switch definition.kind {
  case .operator(_, let body, _), .bpragma(_, let body, _):
    if case .internal(let builtin) = body.kind, builtin == .true { return true }
    return false
  default:
    return false
  }
}

func isStated(_ sequent: Sequent) -> Bool {
  let goal = sequent.active
  let context = sequent.context
  let count = context.count
  if case .ix(let index) = goal.kind {
    let named = count - index
    if named >= 0 && named < count {
      for position in (named + 1)..<count {
        let hyp = context[position]
        if case .fact(let expression, _, _, _) = hyp.kind,
          case .ix(let expressionIndex) = expression.kind,
          position - expressionIndex == named
        {
          return true
        }
      }
      return isTrueName(context[named])
    }
    return false
  }
  for position in 0..<count {
    let hyp = context[position]
    if case .fact(let expression, _, _, _) = hyp.kind,
      unsafeIsEqualExpr(unsafeShiftExpr(count - position, expression), goal)
    {
      return true
    }
  }
  return false
}

private func getOpaque(_ hyp: Hyp, _ scope: ObligationScope?) -> Hyp {
  guard case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset) = hyp.kind,
    visibility != .visible, case .operator(_, let body, let binds) = definition.kind
  else { return hyp }
  let params: [ObligationParam]
  if case .lambda(let lambdaParams, _) = body.kind {
    params = lambdaParams
  } else {
    params = []
  }
  if params.contains(where: { $0.shape > 0 }) || (unsafeGetExprLevel(scope, body)) > 0 {
    return hyp
  }
  var fresh = getFresh(definition.name, .constant, shape: params.count)
  fresh.location = hyp.location
  _ = whereDefined
  _ = isLocal
  _ = isConstnessUnset
  _ = binds
  return fresh
}

func pruneSequent(_ sequent: Sequent) -> Sequent {
  if isStated(sequent) {
    return Sequent(context: [], active: getTrue(sequent.active))
  }
  let context = sequent.context
  let count = context.count
  var referenced = Array(repeating: false, count: count)
  var kept = Array<Hyp?>(repeating: nil, count: count)
  func refer(_ position: Int) {
    if position >= 0 && position < count { referenced[position] = true }
  }
  visitPositions(sequent.active, count, refer)
  let createScope: ([Hyp], [Hyp]?) -> (state: ObligationScope?, context: [Hyp]) =
    createContextMap(initial: nil as ObligationScope?) { scope, hyp, _ in
      (adjoin(scope, hyp), hyp)
    }
  var scope = createScope(context, nil).state
  for position in stride(from: count - 1, through: 0, by: -1) {
    scope = scope?.rest
    let hyp = context[position]
    if !referenced[position] && !isRequired(hyp) { continue }
    let opaque = getOpaque(hyp, scope)
    kept[position] = opaque
    if let expression = getHypExpression(opaque) {
      visitPositions(expression, position, refer)
    }
  }
  var positions = Array(repeating: 0, count: count + 1)
  for position in 0..<count {
    positions[position + 1] = positions[position] + (kept[position] == nil ? 0 : 1)
  }
  func renumber(_ expression: Expr, _ limit: Int) -> Expr {
    func walk(_ depth: Int, _ inner: Expr) -> Expr {
      if case .ix(let index) = inner.kind {
        if index <= depth { return inner }
        let position = limit - (index - depth)
        return Expr(
          .ix(depth + positions[limit] - positions[position]), location: inner.location,
          isAtomic: inner.isAtomic)
      }
      return mapScoped(depth, inner, walk, { depth, _ in depth + 1 }, hyps: "all")
    }
    return walk(0, expression)
  }
  var hyps: [Hyp] = []
  for position in 0..<count {
    guard let hyp = kept[position] else { continue }
    hyps.append(mapHyp(hyp, { renumber($0, position) }, "all"))
  }
  return Sequent(context: hyps, active: renumber(sequent.active, count))
}
