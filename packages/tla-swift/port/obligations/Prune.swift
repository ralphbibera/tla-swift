/// tla-ts src/obligations/prune.ts

private func deepen(_ depth: Int, _ _: Hyp) -> Int { depth &+ 1 }

private func visitPositions(_ expression: Expr, _ count: Int, _ visit: (Int) -> Void) throws {
  func walk(_ depth: Int, _ inner: Expr) throws -> Expr {
    guard case .ix(let index) = inner.core else {
      return try mapScoped(depth, inner, walk, deepen, "all")
    }
    if index > depth { visit(count &- (index &- depth)) }
    return inner
  }
  _ = try walk(0, expression)
}

private func isRequired(_ hyp: Hyp) -> Bool {
  switch hyp.core {
  case .defn:
    return false
  case .fresh(let fresh):
    return fresh.domain != nil
  case .fact(let fact):
    return fact.visibility == .visible
  case .flex:
    return true
  }
}

private func isTrueName(_ hyp: Hyp) -> Bool {
  guard case .defn(let defnHyp) = hyp.core else { return false }
  let body: Expr
  switch defnHyp.definition.core {
  case .operator(_, let inner, _), .bpragma(_, let inner, _): body = inner
  default: return false
  }
  if case .internal(.true) = body.core { return true }
  return false
}

/// Whether a fact states the goal, or the goal names TRUE, as the name of a proof method does.
func isStated(_ sequent: Sequent) throws -> Bool {
  let goal = sequent.active
  let context = sequent.context
  let count = context.count
  if case .ix(let index) = goal.core {
    let named = count &- index
    if named &+ 1 < count {
      for position in (named &+ 1)..<count {
        if case .fact(let fact) = context[position].core,
          case .ix(let factIndex) = fact.expression.core,
          position &- factIndex == named
        {
          return true
        }
      }
    }
    return context.indices.contains(named) && isTrueName(context[named])
  }
  let goalTag = exprKindTag(goal.core)
  for position in context.indices {
    guard case .fact(let fact) = context[position].core,
      exprKindTag(fact.expression.core) == goalTag
    else { continue }
    if try isEqualExpr(shiftExpr(count &- position, fact.expression), goal) {
      return true
    }
  }
  return false
}

private func exprKindTag(_ core: ExprCore) -> Int {
  switch core {
  case .ix: return 0
  case .opaque: return 1
  case .internal: return 2
  case .lambda: return 3
  case .sequent: return 4
  case .bang: return 5
  case .apply: return 6
  case .with: return 7
  case .ifThenElse: return 8
  case .list: return 9
  case .letIn: return 10
  case .quant: return 11
  case .tquant: return 12
  case .choose: return 13
  case .setSt: return 14
  case .setOf: return 15
  case .setEnum: return 16
  case .product: return 17
  case .tuple: return 18
  case .fcn: return 19
  case .fcnApp: return 20
  case .arrow: return 21
  case .rect: return 22
  case .record: return 23
  case .except: return 24
  case .dot: return 25
  case .sub: return 26
  case .tsub: return 27
  case .fair: return 28
  case .caseOf: return 29
  case .string: return 30
  case .num: return 31
  case .at: return 32
  case .parens: return 33
  }
}

private func getOpaque(_ hyp: Hyp, _ scope: ProofScope?) throws -> Hyp {
  guard case .defn(let defnHyp) = hyp.core,
    defnHyp.visibility != .visible,
    case .operator(let name, let body, _) = defnHyp.definition.core
  else {
    return hyp
  }
  let params: [ProofParam]
  if case .lambda(let lambdaParams, _) = body.core { params = lambdaParams } else { params = [] }
  if try params.contains(where: { $0.shape > 0 }) || getExprLevel(scope, body) > 0 {
    return hyp
  }
  return getFresh(name, .constant, params.count)
}

/// Drops the definitions, unbounded constants and hidden facts that neither the goal nor what the provers see refers to, and states a goal that a fact states as TRUE.
func pruneSequent(_ sequent: Sequent) throws -> Sequent {
  if try isStated(sequent) {
    return Sequent(context: [], active: getTrue(sequent.active.props))
  }
  let context = sequent.context
  let count = context.count
  var referenced = [UInt8](repeating: 0, count: count)
  var kept = [Hyp?](repeating: nil, count: count)
  func refer(_ position: Int) {
    if referenced.indices.contains(position) { referenced[position] = 1 }
  }
  try visitPositions(sequent.active, count, refer)
  var scope = adjoinAll(nil, context)
  for position in context.indices.reversed() {
    scope = scope?.rest
    let hyp = context[position]
    if referenced[position] == 0 && !isRequired(hyp) { continue }
    let opaque = try getOpaque(hyp, scope)
    kept[position] = opaque
    if let expression = getHypExpression(opaque) {
      try visitPositions(expression, position, refer)
    }
  }
  var positions = [Int32](repeating: 0, count: count &+ 1)
  for position in 0..<count {
    positions[position &+ 1] = positions[position] &+ (kept[position] == nil ? 0 : 1)
  }
  func renumber(_ expression: Expr, _ limit: Int) throws -> Expr {
    func walk(_ depth: Int, _ inner: Expr) throws -> Expr {
      guard case .ix(let index) = inner.core else {
        return try mapScoped(depth, inner, walk, deepen, "all")
      }
      if index <= depth { return inner }
      let position = limit &- (index &- depth)
      return inner.with(.ix(depth &+ Int(positions[limit] &- positions[position])))
    }
    return try walk(0, expression)
  }
  var newContext: [Hyp] = []
  for position in 0..<count {
    guard let hyp = kept[position] else { continue }
    newContext.append(try mapHyp(hyp, { inner in try renumber(inner, position) }, "all"))
  }
  return Sequent(context: newContext, active: try renumber(sequent.active, count))
}
