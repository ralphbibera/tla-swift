/// tla-ts src/prover/smt/simplify.ts

private func builtin(_ builtin: ProofBuiltin, _ args: [Expr]) -> Expr {
  applyBuiltin(builtin, args, ExprProps())
}

private func variable(_ index: Int) -> Expr {
  Expr(.ix(index))
}

private func getUnbounded(_ name: String) -> ProofBound {
  ProofBound(name: name, level: .constant, domain: .noDomain, location: nil)
}

private func mapHypExpressions(_ hyp: Hyp, _ map: (Expr) throws -> Expr) throws -> Hyp {
  try mapHyp(hyp, map, "all")
}

private func elimNotmem(_ expression: Expr) throws -> Expr {
  let inner = try mapChildren(expression, elimNotmem)
  if case .apply(_, let args) = inner.core, getBuiltin(inner) == .notmem {
    let replacement = builtin(.neg, [builtin(.mem, args)])
    return placeAt(replacement.core, inner.props)
  }
  return inner
}

private func elimBoundsQuantifier(_ expression: Expr) throws -> Expr {
  guard case .quant(let quantifier, let bounds, let bodyExpression) = expression.core else {
    return expression
  }
  let count = bounds.count
  var domains: [Expr?] = []
  for bound in bounds {
    switch bound.domain {
    case .domain(let domainExpression):
      domains.append(try shiftExpr(count, try elimBounds(domainExpression)))
    case .ditto:
      domains.append(domains.last ?? nil)
    case .noDomain:
      domains.append(nil)
    }
  }
  var memberships: [Expr] = []
  for (index, domain) in domains.enumerated() {
    if let domain {
      memberships.append(builtin(.mem, [variable(count - index), domain]))
    }
  }
  let body = try elimBounds(bodyExpression)
  let mappedBounds = bounds.map { bound -> ProofBound in
    var copy = bound
    copy.domain = .noDomain
    return copy
  }
  if memberships.isEmpty {
    return expression.with(.quant(quantifier, bounds: mappedBounds, body: body))
  }
  let guarded: Expr
  if quantifier == .exists {
    guarded = Expr(.list(.and, items: memberships + [body]))
  } else {
    let antecedent: Expr =
      memberships.count == 1
      ? memberships[0] : Expr(.list(.and, items: memberships))
    guarded = builtin(.implies, [antecedent, body])
  }
  return expression.with(.quant(quantifier, bounds: mappedBounds, body: guarded))
}

private func makeTableSubstitution(
  _ inLen: Int, _ outLen: Int, _ outPos: [Int], _ tailDelta: Int, _ isIdentity: Bool
) -> ObligationSubstitution {
  .table(
    TableSubstitution(
      inLen: inLen, outLen: outLen, outPos: outPos, exprs: [], tailDelta: tailDelta,
      isIdentity: isIdentity))
}

private func elimBoundsSequent(_ sequent: Sequent) throws -> Sequent {
  let hyps = sequent.context
  let count = hyps.count
  var context: [Hyp] = []
  var outPos = [Int](repeating: 0, count: count)
  var outLen = 0
  var isIdentity = true
  for index in 0..<count {
    let hyp = hyps[index]
    outPos[index] = outLen
    let sub = makeTableSubstitution(index, outLen, outPos, outLen - index, isIdentity)
    guard case .fresh(var fresh) = hyp.core, let original = fresh.domain else {
      let mapped = isIdentity ? hyp : try substituteHyp(sub, hyp)
      context.append(try mapHypExpressions(mapped, elimBounds))
      outLen += 1
      continue
    }
    let domain = try elimBounds(isIdentity ? original : try substituteExpr(sub, original))
    let fact = Hyp(
      .fact(
        FactHyp(
          expression: builtin(.mem, [variable(1), try shiftExpr(1, domain)]),
          visibility: fresh.domainVisibility, time: .now, useLocation: nil)))
    fresh.domain = nil
    context.append(hyp.with(.fresh(fresh)))
    context.append(fact)
    outLen += 2
    isIdentity = false
  }
  let finalSub = makeTableSubstitution(count, outLen, outPos, outLen - count, isIdentity)
  let active = try elimBounds(
    isIdentity ? sequent.active : try substituteExpr(finalSub, sequent.active))
  return Sequent(context: context, active: active)
}

private func elimBounds(_ expression: Expr) throws -> Expr {
  if case .quant = expression.core {
    return try elimBoundsQuantifier(expression)
  }
  if case .sequent(let sequent) = expression.core {
    return expression.with(.sequent(try elimBoundsSequent(sequent)))
  }
  if case .choose(let name, let domain?, let body) = expression.core {
    let membership = builtin(
      .mem, [variable(1), try shiftExpr(1, try elimBounds(domain))])
    return expression.with(
      .choose(name: name, domain: nil, body: builtin(.conj, [membership, try elimBounds(body)])))
  }
  return try mapChildren(expression, elimBounds)
}

private func isSet(_ expression: Expr) -> Bool {
  switch expression.core {
  case .setEnum, .setSt, .setOf, .product, .arrow, .rect:
    return true
  case .internal(let builtin):
    return [.string, .boolean, .nat, .int].contains(builtin)
  case .apply(_, let args):
    guard args.count == 2, let builtin = getBuiltin(expression) else { return false }
    return [.cap, .cup, .setminus, .range].contains(builtin)
  default:
    return false
  }
}

private func invert(_ polarity: Polarity) -> Polarity {
  switch polarity {
  case .positive: return .negative
  case .negative: return .positive
  case .neither: return .neither
  }
}

private func getExtensional(
  _ connective: ProofBuiltin, _ left: Expr, _ right: Expr
) throws -> Expr {
  Expr(
    .quant(
      .forall, bounds: [getUnbounded("x")],
      body: builtin(
        connective,
        [
          builtin(.mem, [variable(1), try shiftExpr(1, left)]),
          builtin(.mem, [variable(1), try shiftExpr(1, right)]),
        ])))
}

private func visitLogic(
  _ visit: (Polarity, Expr) throws -> Expr, _ polarity: Polarity, _ expression: Expr
) throws -> Expr {
  if case .sequent(let sequent) = expression.core {
    let context = try sequent.context.map { hyp in
      try mapHypExpressions(hyp) { inner in try visit(invert(polarity), inner) }
    }
    let active = try visit(polarity, sequent.active)
    return expression.with(.sequent(Sequent(context: context, active: active)))
  }
  if case .apply(let op, let args) = expression.core {
    switch getBuiltin(expression) {
    case .implies?:
      return expression.with(
        .apply(
          operator: op, args: [try visit(invert(polarity), args[0]), try visit(polarity, args[1])]))
    case .equiv?:
      let replacement = builtin(
        .conj,
        [
          builtin(
            .implies, [try visit(invert(polarity), args[0]), try visit(polarity, args[1])]),
          builtin(
            .implies, [try visit(invert(polarity), args[1]), try visit(polarity, args[0])]),
        ])
      return placeAt(replacement.core, expression.props)
    case .neg?:
      return expression.with(.apply(operator: op, args: [try visit(invert(polarity), args[0])]))
    default:
      return expression.with(.apply(operator: op, args: try args.map { try visit(.neither, $0) }))
    }
  }
  return try mapChildren(expression, { inner in try visit(polarity, inner) })
}

// Deviation from tlapm: apply_ext raises an internal error on \subseteq.
private func applyExt(_ polarity: Polarity, _ expression: Expr) throws -> Expr {
  if case .apply(let op, let args) = expression.core, args.count == 2 {
    let left = args[0]
    let right = args[1]
    let isSetEquality = isSet(left) || isSet(right)
    let kind = getBuiltin(expression)
    if kind == .eq && polarity == .positive && isSetEquality {
      let extensional = try getExtensional(
        .equiv, try applyExt(polarity, left), try applyExt(polarity, right))
      return placeAt(extensional.core, expression.props)
    }
    if kind == .neq && polarity == .negative && isSetEquality {
      let extensional = try getExtensional(
        .equiv, try applyExt(polarity, left), try applyExt(polarity, right))
      let replacement = builtin(.neg, [extensional])
      return placeAt(replacement.core, expression.props)
    }
    if kind == .subseteq && polarity == .positive {
      let extensional = try getExtensional(
        .implies, try applyExt(polarity, left), try applyExt(polarity, right))
      return placeAt(extensional.core, expression.props)
    }
    if kind == .conj || kind == .disj {
      return expression.with(
        .apply(operator: op, args: [try applyExt(polarity, left), try applyExt(polarity, right)]))
    }
  }
  return try visitLogic(applyExt, polarity, expression)
}

private let setLimit = 10

private func getMembership(
  _ polarity: Polarity, _ element: Expr, _ set: Expr
) throws -> Expr? {
  func visit(_ inner: Expr) throws -> Expr { try simplifySet(polarity, inner) }
  func mem(_ left: Expr, _ right: Expr) -> Expr { builtin(.mem, [left, right]) }
  switch set.core {
  case .setEnum(let elements):
    if elements.isEmpty { return Expr(.internal(.false)) }
    let left = try visit(element)
    let equalities = try elements.map { builtin(.eq, [left, try visit($0)]) }
    return equalities.count == 1 ? equalities[0] : Expr(.list(.or, items: equalities))
  case .setSt(let name, let domainExpr, let bodyExpr):
    _ = name
    let left = try visit(element)
    let domain = try visit(domainExpr)
    let body = try visit(bodyExpr)
    return builtin(
      .conj,
      [
        mem(left, domain),
        try substituteExpr(consSubstitution(left, shift(0)), body),
      ])
  case .setOf(let elementExpr, let bounds):
    let left = try visit(element)
    var domains: [Expr] = []
    for bound in bounds {
      switch bound.domain {
      case .domain(let domainExpression):
        domains.append(try visit(domainExpression))
      default:
        if let last = domains.last { domains.append(last) }
      }
    }
    let count = bounds.count
    var items: [Expr] = [
      builtin(.eq, [try shiftExpr(count, left), try visit(elementExpr)])
    ]
    for (index, domain) in domains.enumerated() {
      // tlapm pairs the first domain with Ix 1, the last bound, so this pairs each with its own.
      items.append(mem(variable(count - index), try shiftExpr(count, domain)))
    }
    return Expr(
      .quant(
        .exists, bounds: bounds.map { getUnbounded($0.name) }, body: Expr(.list(.and, items: items))
      ))
  case .arrow(let domainExpr, let rangeExpr):
    let left = try visit(element)
    let domain = try visit(domainExpr)
    let range = try visit(rangeExpr)
    let isafcn = Expr(.apply(operator: Expr(.opaque("IsAFcn")), args: [left]))
    let domainEq = builtin(.eq, [builtin(.domain, [left]), domain])
    let quant = Expr(
      .quant(
        .forall, bounds: [getUnbounded("x")],
        body: builtin(
          .implies,
          [
            mem(variable(1), try shiftExpr(1, domain)),
            mem(
              Expr(.fcnApp(function: try shiftExpr(1, left), args: [variable(1)])),
              try shiftExpr(1, range)),
          ])))
    return Expr(.list(.and, items: [isafcn, domainEq, quant]))
  case .product(let factors):
    let left = try visit(element)
    let visitedFactors = try factors.map(visit)
    func component(_ index: Int) -> Expr {
      Expr(
        .fcnApp(
          function: left,
          args: [Expr(.num(integer: String(index + 1), fraction: ""))]))
    }
    var items: [Expr] = [
      builtin(
        .eq,
        [
          left,
          Expr(.tuple(visitedFactors.enumerated().map { index, _ in component(index) })),
        ])
    ]
    for (index, factor) in visitedFactors.enumerated() {
      items.append(mem(component(index), factor))
    }
    return Expr(.list(.and, items: items))
  case .rect(let fields):
    let left = try visit(element)
    let visitedFields = try fields.map { ProofField(name: $0.name, value: try visit($0.value)) }
    func dot(_ field: String) -> Expr { Expr(.dot(left, field: field)) }
    var items: [Expr] = [
      builtin(
        .eq,
        [
          left,
          Expr(.record(visitedFields.map { ProofField(name: $0.name, value: dot($0.name)) })),
        ])
    ]
    for field in visitedFields {
      items.append(mem(dot(field.name), field.value))
    }
    return Expr(.list(.and, items: items))
  case .internal(let kind):
    if kind != .nat { return nil }
    return builtin(
      .conj,
      [
        mem(try visit(element), Expr(.internal(.int))),
        builtin(.lteq, [Expr(.num(integer: "0", fraction: "")), try visit(element)]),
      ])
  case .apply(_, let args):
    let kind = getBuiltin(set)
    if kind == .subset && args.count == 1 {
      return Expr(
        .quant(
          .forall, bounds: [getUnbounded("v")],
          body: builtin(
            .implies,
            [
              mem(variable(1), try shiftExpr(1, try visit(element))),
              mem(variable(1), try shiftExpr(1, try visit(args[0]))),
            ])))
    }
    if kind == .union && args.count == 1 {
      return Expr(
        .quant(
          .exists, bounds: [getUnbounded("v")],
          body: builtin(
            .conj,
            [
              mem(variable(1), try shiftExpr(1, try visit(args[0]))),
              mem(try shiftExpr(1, try visit(element)), variable(1)),
            ])))
    }
    if args.count != 2 { return nil }
    let left = try visit(element)
    if kind == .cup {
      return builtin(.disj, [mem(left, try visit(args[0])), mem(left, try visit(args[1]))])
    }
    if kind == .cap {
      return builtin(.conj, [mem(left, try visit(args[0])), mem(left, try visit(args[1]))])
    }
    if kind == .setminus {
      return builtin(
        .conj,
        [
          mem(left, try visit(args[0])),
          builtin(.neg, [mem(left, try visit(args[1]))]),
        ])
    }
    if kind == .range {
      return Expr(
        .list(
          .and,
          items: [
            mem(left, Expr(.internal(.int))),
            builtin(.lteq, [try visit(args[0]), left]),
            builtin(.lteq, [left, try visit(args[1])]),
          ]))
    }
    return nil
  default:
    return nil
  }
}

// Deviation from tlapm: it writes only the first inclusion, which proves false equalities.
private func simplifySet(_ polarity: Polarity, _ expression: Expr) throws -> Expr {
  if case .apply(let op, let args) = expression.core, args.count == 2 {
    let left = args[0]
    let right = args[1]
    let kind = getBuiltin(expression)
    if kind == .mem, let membership = try getMembership(polarity, left, right) {
      return placeAt(membership.core, expression.props)
    }
    let isSetEquality = isSet(left) || isSet(right)
    if kind == .eq && polarity == .positive && isSetEquality {
      let extensional = try getExtensional(
        .equiv, try simplifySet(polarity, left), try simplifySet(polarity, right))
      return placeAt(extensional.core, expression.props)
    }
    if kind == .neq && polarity == .negative && isSetEquality {
      let extensional = try getExtensional(
        .equiv, try simplifySet(polarity, left), try simplifySet(polarity, right))
      let replacement = builtin(.neg, [extensional])
      return placeAt(replacement.core, expression.props)
    }
    if kind == .subseteq && polarity == .positive {
      let extensional = try getExtensional(
        .implies, try simplifySet(polarity, left), try simplifySet(polarity, right))
      return placeAt(extensional.core, expression.props)
    }
    _ = op
  }
  return try visitLogic(simplifySet, polarity, expression)
}

func simplifySets(_ sequent: Sequent, _ rewriteLevel: Int) throws -> Sequent {
  if rewriteLevel == 0 { return sequent }
  let bounded = try elimBoundsSequent(
    Sequent(
      context: try sequent.context.map { try mapHypExpressions($0, elimNotmem) },
      active: try elimNotmem(sequent.active)))
  let root = Expr(.sequent(bounded))
  let simplified: Expr
  if rewriteLevel == 1 {
    simplified = try applyExt(.positive, root)
  } else {
    var current = root
    for _ in 0..<setLimit {
      current = try simplifySet(.positive, current)
    }
    simplified = current
  }
  if case .sequent(let result) = simplified.core { return result }
  return bounded
}
