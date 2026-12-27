import Foundation

private func smtBuiltin(_ builtin: ObligationBuiltin, _ args: [Expr]) -> Expr {
  applyBuiltin(builtin, args, from: AT_NOWHERE)
}

private func variable(_ index: Int) -> Expr {
  Expr(.ix(index))
}

private func getUnbounded(_ name: String) -> ObligationBound {
  ObligationBound(name: name, level: .constant, domain: .noDomain, location: nil)
}

private func mapHypExpressions(_ hyp: Hyp, _ map: (Expr) -> Expr) -> Hyp {
  mapHyp(hyp, map, "all")
}

private func elimNotmem(_ expression: Expr) -> Expr {
  let inner = mapChildren(expression, elimNotmem)
  if case .apply(_, let args) = inner.kind, getBuiltin(inner) == .notmem {
    let replacement = smtBuiltin(.neg, [smtBuiltin(.mem, args)])
    return placeAt(replacement.kind, from: inner)
  }
  return inner
}

private func shiftExprForced(_ amount: Int, _ expression: Expr) -> Expr {
  do {
    return try shiftExpr(amount, expression)
  } catch {
    preconditionFailure("shiftExpr received an invalid internal expression: \(error)")
  }
}

private func substituteExprForced(_ substitution: Substitution, _ expression: Expr) -> Expr {
  do {
    return try substituteExpr(substitution, expression)
  } catch {
    preconditionFailure("substituteExpr received an invalid internal expression: \(error)")
  }
}

private func substituteHypForced(_ substitution: Substitution, _ hyp: Hyp) -> Hyp {
  do {
    return try substituteHyp(substitution, hyp)
  } catch {
    preconditionFailure("substituteHyp received an invalid internal hypothesis: \(error)")
  }
}

private func elimBoundsQuantifier(_ expression: Expr) -> Expr {
  guard case .quant(let quantifier, let bounds, let bodyExpression) = expression.kind else {
    return expression
  }
  let count = bounds.count
  var domains: [Expr?] = []
  for bound in bounds {
    switch bound.domain {
    case .domain(let domainExpression):
      domains.append(shiftExprForced(count, elimBounds(domainExpression)))
    case .ditto:
      domains.append(domains.last ?? nil)
    case .noDomain:
      domains.append(nil)
    }
  }
  var memberships: [Expr] = []
  for (index, domain) in domains.enumerated() {
    if let domain {
      memberships.append(smtBuiltin(.mem, [variable(count - index), domain]))
    }
  }
  let body = elimBounds(bodyExpression)
  let mappedBounds = bounds.map { bound -> ObligationBound in
    var copy = bound
    copy.domain = .noDomain
    return copy
  }
  if memberships.isEmpty {
    return Expr(
      .quant(quantifier, mappedBounds, body), location: expression.location,
      isAtomic: expression.isAtomic)
  }
  let guarded: Expr
  if quantifier == .exists {
    guarded = Expr(.list(.and, memberships + [body]))
  } else {
    let antecedent: Expr = memberships.count == 1
      ? memberships[0] : Expr(.list(.and, memberships))
    guarded = smtBuiltin(.implies, [antecedent, body])
  }
  return Expr(
    .quant(quantifier, mappedBounds, guarded), location: expression.location,
    isAtomic: expression.isAtomic)
}

private func makeTableSubstitution(
  inLen: Int, outLen: Int, outPos: [Int], tailDelta: Int, isIdentity: Bool
) -> Substitution {
  .table(
    TableSubstitution(
      inLen: inLen, outLen: outLen, outPos: outPos, exprs: [], tailDelta: tailDelta,
      isIdentity: isIdentity))
}

private func elimBoundsSequent(_ sequent: Sequent) -> Sequent {
  let hyps = sequent.context
  let count = hyps.count
  var context: [Hyp] = []
  var outPos = [Int](repeating: 0, count: count)
  var outLen = 0
  var isIdentity = true
  for index in 0..<count {
    let hyp = hyps[index]
    let sub = makeTableSubstitution(
      inLen: index, outLen: outLen, outPos: outPos, tailDelta: outLen - index,
      isIdentity: isIdentity)
    outPos[index] = outLen
    var hasDomain = false
    var domainValue: Expr?
    var freshName = ""
    var freshShape = 0
    var freshLevel = ObligationLevel.constant
    var freshVisibility = ObligationVisibility.hidden
    if case .fresh(let name, let shape, let level, let domain, let visibility) = hyp.kind,
      let domain
    {
      hasDomain = true
      domainValue = domain
      freshName = name
      freshShape = shape
      freshLevel = level
      freshVisibility = visibility
    }
    if !hasDomain {
      let mapped = isIdentity ? hyp : substituteHypForced(sub, hyp)
      context.append(mapHypExpressions(mapped, elimBounds))
      outLen += 1
      continue
    }
    let domain = elimBounds(
      isIdentity ? domainValue! : substituteExprForced(sub, domainValue!))
    let fact = Hyp(
      kind: .fact(
        expression: smtBuiltin(
          .mem, [variable(1), shiftExprForced(1, domain)]),
        visibility: freshVisibility, time: .now, useLocation: nil))
    context.append(
      Hyp(
        kind: .fresh(
          name: freshName, shape: freshShape, level: freshLevel, domain: nil,
          domainVisibility: freshVisibility),
        location: hyp.location))
    context.append(fact)
    outLen += 2
    isIdentity = false
  }
  let finalSub = makeTableSubstitution(
    inLen: count, outLen: outLen, outPos: outPos, tailDelta: outLen - count,
    isIdentity: isIdentity)
  let active = elimBounds(
    isIdentity ? sequent.active : substituteExprForced(finalSub, sequent.active))
  return Sequent(context: context, active: active)
}

private func elimBounds(_ expression: Expr) -> Expr {
  if case .quant = expression.kind {
    return elimBoundsQuantifier(expression)
  }
  if case .sequent(let sequent) = expression.kind {
    return Expr(
      .sequent(elimBoundsSequent(sequent)), location: expression.location,
      isAtomic: expression.isAtomic)
  }
  if case .choose(let name, let domain?, let body) = expression.kind {
    let membership = smtBuiltin(
      .mem, [variable(1), shiftExprForced(1, elimBounds(domain))])
    return Expr(
      .choose(name, nil, smtBuiltin(.conj, [membership, elimBounds(body)])),
      location: expression.location, isAtomic: expression.isAtomic)
  }
  return mapChildren(expression, elimBounds)
}

private func isSet(_ expression: Expr) -> Bool {
  switch expression.kind {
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

private func invertPolarity(_ polarity: SmtPolarity) -> SmtPolarity {
  switch polarity {
  case .positive: return .negative
  case .negative: return .positive
  case .neither: return .neither
  }
}

private func getExtensional(
  _ connective: ObligationBuiltin, _ left: Expr, _ right: Expr
) -> Expr {
  Expr(
    .quant(
      .forall, [getUnbounded("x")],
      smtBuiltin(
        connective,
        [
          smtBuiltin(.mem, [variable(1), shiftExprForced(1, left)]),
          smtBuiltin(.mem, [variable(1), shiftExprForced(1, right)]),
        ])))
}

private func visitLogic(
  _ visit: (SmtPolarity, Expr) -> Expr, _ polarity: SmtPolarity, _ expression: Expr
) -> Expr {
  if case .sequent(let sequent) = expression.kind {
    let context = sequent.context.map { hyp in
      mapHypExpressions(hyp) { inner in visit(invertPolarity(polarity), inner) }
    }
    let active = visit(polarity, sequent.active)
    return Expr(
      .sequent(Sequent(context: context, active: active)), location: expression.location,
      isAtomic: expression.isAtomic)
  }
  if case .apply(let op, let args) = expression.kind {
    switch getBuiltin(expression) {
    case .implies?:
      return Expr(
        .apply(op, [visit(invertPolarity(polarity), args[0]), visit(polarity, args[1])]),
        location: expression.location, isAtomic: expression.isAtomic)
    case .equiv?:
      let replacement = smtBuiltin(
        .conj,
        [
          smtBuiltin(
            .implies, [visit(invertPolarity(polarity), args[0]), visit(polarity, args[1])]),
          smtBuiltin(
            .implies, [visit(invertPolarity(polarity), args[1]), visit(polarity, args[0])]),
        ])
      return placeAt(replacement.kind, from: expression)
    case .neg?:
      return Expr(
        .apply(op, [visit(invertPolarity(polarity), args[0])]), location: expression.location,
        isAtomic: expression.isAtomic)
    default:
      return Expr(
        .apply(op, args.map { visit(.neither, $0) }), location: expression.location,
        isAtomic: expression.isAtomic)
    }
  }
  return mapChildren(expression) { inner in visit(polarity, inner) }
}

private func applyExtVisit(_ polarity: SmtPolarity, _ expression: Expr) -> Expr {
  if case .apply(let op, let args) = expression.kind, args.count == 2 {
    let left = args[0]
    let right = args[1]
    let isSetEquality = isSet(left) || isSet(right)
    let kind = getBuiltin(expression)
    if kind == .eq && polarity == .positive && isSetEquality {
      let extensional = getExtensional(
        .equiv, applyExtVisit(polarity, left), applyExtVisit(polarity, right))
      return placeAt(extensional.kind, from: expression)
    }
    if kind == .neq && polarity == .negative && isSetEquality {
      let extensional = getExtensional(
        .equiv, applyExtVisit(polarity, left), applyExtVisit(polarity, right))
      let replacement = smtBuiltin(.neg, [extensional])
      return placeAt(replacement.kind, from: expression)
    }
    if kind == .subseteq && polarity == .positive {
      let extensional = getExtensional(
        .implies, applyExtVisit(polarity, left), applyExtVisit(polarity, right))
      return placeAt(extensional.kind, from: expression)
    }
    if kind == .conj || kind == .disj {
      return Expr(
        .apply(op, [applyExtVisit(polarity, left), applyExtVisit(polarity, right)]),
        location: expression.location, isAtomic: expression.isAtomic)
    }
  }
  return visitLogic(applyExtVisit, polarity, expression)
}

private let SET_LIMIT = 10

private func getMembership(
  _ polarity: SmtPolarity, _ element: Expr, _ set: Expr
) -> Expr? {
  func visit(_ inner: Expr) -> Expr { simplifySetVisit(polarity, inner) }
  func mem(_ left: Expr, _ right: Expr) -> Expr { smtBuiltin(.mem, [left, right]) }
  switch set.kind {
  case .setEnum(let elements):
    if elements.isEmpty { return Expr(.internal(.false)) }
    let left = visit(element)
    let equalities = elements.map { smtBuiltin(.eq, [left, visit($0)]) }
    return equalities.count == 1 ? equalities[0] : Expr(.list(.or, equalities))
  case .setSt(let name, let domainExpr, let bodyExpr):
    _ = name
    let left = visit(element)
    let domain = visit(domainExpr)
    let body = visit(bodyExpr)
    return smtBuiltin(
      .conj,
      [
        mem(left, domain),
        substituteExprForced(consSubstitution(left, shift(0)), body),
      ])
  case .setOf(let elementExpr, let bounds):
    let left = visit(element)
    var domains: [Expr] = []
    for bound in bounds {
      switch bound.domain {
      case .domain(let domainExpression):
        domains.append(visit(domainExpression))
      default:
        if let last = domains.last { domains.append(last) }
      }
    }
    let count = bounds.count
    var items: [Expr] = [
      smtBuiltin(.eq, [shiftExprForced(count, left), visit(elementExpr)])
    ]
    for (index, domain) in domains.enumerated() {
      items.append(mem(variable(count - index), shiftExprForced(count, domain)))
    }
    return Expr(
      .quant(
        .exists, bounds.map { getUnbounded($0.name) },
        Expr(.list(.and, items))))
  case .arrow(let domainExpr, let rangeExpr):
    let left = visit(element)
    let domain = visit(domainExpr)
    let range = visit(rangeExpr)
    let isafcn = Expr(.apply(Expr(.opaque("IsAFcn")), [left]))
    let domainEq = smtBuiltin(.eq, [smtBuiltin(.domain, [left]), domain])
    let quant = Expr(
      .quant(
        .forall, [getUnbounded("x")],
        smtBuiltin(
          .implies,
          [
            mem(variable(1), shiftExprForced(1, domain)),
            mem(
              Expr(.fcnApp(shiftExprForced(1, left), [variable(1)])),
              shiftExprForced(1, range)),
          ])))
    return Expr(.list(.and, [isafcn, domainEq, quant]))
  case .product(let factors):
    let left = visit(element)
    let visitedFactors = factors.map(visit)
    func component(_ index: Int) -> Expr {
      Expr(
        .fcnApp(
          left,
          [Expr(.num(String(index + 1), ""))]))
    }
    var items: [Expr] = [
      smtBuiltin(
        .eq,
        [
          left,
          Expr(.tuple(visitedFactors.enumerated().map { index, _ in component(index) })),
        ])
    ]
    for (index, factor) in visitedFactors.enumerated() {
      items.append(mem(component(index), factor))
    }
    return Expr(.list(.and, items))
  case .rect(let fields):
    let left = visit(element)
    let visitedFields = fields.map { ObligationField(name: $0.name, value: visit($0.value)) }
    func dot(_ field: String) -> Expr { Expr(.dot(left, field)) }
    var items: [Expr] = [
      smtBuiltin(
        .eq,
        [
          left,
          Expr(.record(visitedFields.map { ObligationField(name: $0.name, value: dot($0.name)) })),
        ])
    ]
    for field in visitedFields {
      items.append(mem(dot(field.name), field.value))
    }
    return Expr(.list(.and, items))
  case .internal(let builtin):
    if builtin != .nat { return nil }
    return smtBuiltin(
      .conj,
      [
        mem(visit(element), Expr(.internal(.int))),
        smtBuiltin(.lteq, [Expr(.num("0", "")), visit(element)]),
      ])
  case .apply(_, let args):
    let kind = getBuiltin(set)
    if kind == .subset && args.count == 1 {
      return Expr(
        .quant(
          .forall, [getUnbounded("v")],
          smtBuiltin(
            .implies,
            [
              mem(variable(1), shiftExprForced(1, visit(element))),
              mem(variable(1), shiftExprForced(1, visit(args[0]))),
            ])))
    }
    if kind == .union && args.count == 1 {
      return Expr(
        .quant(
          .exists, [getUnbounded("v")],
          smtBuiltin(
            .conj,
            [
              mem(variable(1), shiftExprForced(1, visit(args[0]))),
              mem(shiftExprForced(1, visit(element)), variable(1)),
            ])))
    }
    if args.count != 2 { return nil }
    let left = visit(element)
    if kind == .cup {
      return smtBuiltin(.disj, [mem(left, visit(args[0])), mem(left, visit(args[1]))])
    }
    if kind == .cap {
      return smtBuiltin(.conj, [mem(left, visit(args[0])), mem(left, visit(args[1]))])
    }
    if kind == .setminus {
      return smtBuiltin(
        .conj,
        [
          mem(left, visit(args[0])),
          smtBuiltin(.neg, [mem(left, visit(args[1]))]),
        ])
    }
    if kind == .range {
      return Expr(
        .list(
          .and,
          [
            mem(left, Expr(.internal(.int))),
            smtBuiltin(.lteq, [visit(args[0]), left]),
            smtBuiltin(.lteq, [left, visit(args[1])]),
          ]))
    }
    return nil
  default:
    return nil
  }
}

private func simplifySetVisit(_ polarity: SmtPolarity, _ expression: Expr) -> Expr {
  if case .apply(let op, let args) = expression.kind, args.count == 2 {
    let left = args[0]
    let right = args[1]
    let kind = getBuiltin(expression)
    if kind == .mem, let membership = getMembership(polarity, left, right) {
      return placeAt(membership.kind, from: expression)
    }
    let isSetEquality = isSet(left) || isSet(right)
    if kind == .eq && polarity == .positive && isSetEquality {
      let extensional = getExtensional(
        .equiv, simplifySetVisit(polarity, left), simplifySetVisit(polarity, right))
      return placeAt(extensional.kind, from: expression)
    }
    if kind == .neq && polarity == .negative && isSetEquality {
      let extensional = getExtensional(
        .equiv, simplifySetVisit(polarity, left), simplifySetVisit(polarity, right))
      let replacement = smtBuiltin(.neg, [extensional])
      return placeAt(replacement.kind, from: expression)
    }
    if kind == .subseteq && polarity == .positive {
      let extensional = getExtensional(
        .implies, simplifySetVisit(polarity, left), simplifySetVisit(polarity, right))
      return placeAt(extensional.kind, from: expression)
    }
    _ = op
  }
  return visitLogic(simplifySetVisit, polarity, expression)
}

func simplifySets(_ sequent: Sequent, _ rewriteLevel: Int) -> Sequent {
  if rewriteLevel == 0 { return sequent }
  let bounded = elimBoundsSequent(
    Sequent(
      context: sequent.context.map { mapHypExpressions($0, elimNotmem) },
      active: elimNotmem(sequent.active)))
  let root = Expr(.sequent(bounded))
  let simplified: Expr
  if rewriteLevel == 1 {
    simplified = applyExtVisit(.positive, root)
  } else {
    var current = root
    for _ in 0..<SET_LIMIT {
      current = simplifySetVisit(.positive, current)
    }
    simplified = current
  }
  if case .sequent(let result) = simplified.kind { return result }
  return bounded
}
