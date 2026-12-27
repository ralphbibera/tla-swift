private let ptlBinary: [ObligationBuiltin: String] = [
  .conj: "&", .disj: "|", .implies: "->", .equiv: "<->",
]

private let ptlUnary: [ObligationBuiltin: String] = [
  .neg: "~", .boxTrue: "always", .boxFalse: "always", .diamond: "sometime", .prime: "next",
]

private let ptlTrueText = "(cc | ~ cc)"

private func ptlRenameOptionalDeclarations(_ scope: ObligationScope?, _ expression: Expr?) throws
  -> Expr?
{
  guard let expression else { return nil }
  return try ptlRenameDeclarations(scope, expression)
}

private func ptlRenameSequent(_ scope: ObligationScope?, _ sequent: Sequent) throws -> Sequent {
  var current = scope
  var context: [Hyp] = []
  context.reserveCapacity(sequent.context.count)
  for hyp in sequent.context {
    let renamed: Hyp
    switch hyp.kind {
    case .fresh(let name, let shape, let level, let domain, let visibility):
      let prefix = LEVEL_PREFIXES[level] ?? "Unknown"
      renamed = Hyp(
        kind: .fresh(
          name: "\(prefix)_\(name)_", shape: shape, level: level,
          domain: try ptlRenameOptionalDeclarations(current, domain),
          domainVisibility: visibility),
        location: hyp.location)
    case .flex(let name):
      renamed = Hyp(kind: .flex("VARIABLE_\(name)_"), location: hyp.location)
    case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
      if case .operator(_, let body, let flag) = definition.kind {
        var replacement = definition
        if visibility == .hidden {
          let level = try getLevelInfo(current, body).level
          replacement.kind = .operator(
            "\(LEVEL_NUMBER_PREFIXES[level])_\(definition.name)_", body, flag)
        } else {
          let renamedBody = try ptlRenameDeclarations(current, body)
          let level = try getLevelInfo(current, renamedBody).level
          replacement.kind = .operator(
            "\(LEVEL_NUMBER_PREFIXES[level])_\(definition.name)_", renamedBody, flag)
        }
        renamed = Hyp(
          kind: .defn(
            definition: replacement, whereDefined: whereDefined, visibility: visibility,
            isLocal: isLocal, isConstnessUnset: isConstnessUnset),
          location: hyp.location)
      } else {
        renamed = hyp
      }
    case .fact(let expression, let visibility, let time, let useLocation):
      if visibility == .hidden {
        renamed = hyp
      } else {
        renamed = Hyp(
          kind: .fact(
            expression: try ptlRenameDeclarations(current, expression),
            visibility: visibility, time: time, useLocation: useLocation),
          location: hyp.location)
      }
    }
    context.append(renamed)
    current = adjoin(current, renamed)
  }
  return Sequent(
    context: context, active: try ptlRenameDeclarations(current, sequent.active))
}

private func ptlRenameDeclarations(_ scope: ObligationScope?, _ expression: Expr) throws -> Expr {
  if case .sequent(let inner) = expression.kind {
    return Expr(
      .sequent(try ptlRenameSequent(scope, inner)),
      location: expression.location, isAtomic: expression.isAtomic)
  }
  var failure: Error?
  let mapped = mapScoped(
    scope, expression,
    { scope, inner in
      do { return try ptlRenameDeclarations(scope, inner) } catch {
        failure = error
        return inner
      }
    },
    adjoin, hyps: "all")
  if let failure { throw failure }
  switch mapped.kind {
  case .lambda(let params, let body):
    let renamedParams = params.map { param in
      ObligationParam(
        name: "Unknown_\(param.name)_", shape: param.shape, location: param.location)
    }
    return Expr(
      .lambda(renamedParams, body), location: mapped.location, isAtomic: mapped.isAtomic)
  case .quant(let quantifier, let bounds, let body):
    let renamedBounds = bounds.map { bound -> ObligationBound in
      var renamed = bound
      renamed.name = "\(LEVEL_PREFIXES[bound.level] ?? "Unknown")_\(bound.name)_"
      return renamed
    }
    return Expr(
      .quant(quantifier, renamedBounds, body),
      location: mapped.location, isAtomic: mapped.isAtomic)
  case .fcn(let bounds, let body):
    let renamedBounds = bounds.map { bound -> ObligationBound in
      var renamed = bound
      renamed.name = "\(LEVEL_PREFIXES[bound.level] ?? "Unknown")_\(bound.name)_"
      return renamed
    }
    return Expr(
      .fcn(renamedBounds, body), location: mapped.location, isAtomic: mapped.isAtomic)
  case .setOf(let element, let bounds):
    let renamedBounds = bounds.map { bound -> ObligationBound in
      var renamed = bound
      renamed.name = "\(LEVEL_PREFIXES[bound.level] ?? "Unknown")_\(bound.name)_"
      return renamed
    }
    return Expr(
      .setOf(element, renamedBounds), location: mapped.location, isAtomic: mapped.isAtomic)
  case .choose(let name, let domain, let body):
    return Expr(
      .choose("CONSTANT_\(name)_", domain, body),
      location: mapped.location, isAtomic: mapped.isAtomic)
  case .setSt(let name, let domain, let body):
    return Expr(
      .setSt("CONSTANT_\(name)_", domain, body),
      location: mapped.location, isAtomic: mapped.isAtomic)
  default:
    return mapped
  }
}

private func ptlPrepareHyps(_ scope: ObligationScope?, _ expression: Expr) throws -> Expr {
  if case .sequent = expression.kind {
    // handled below
  } else {
    var failure: Error?
    let mapped = mapScoped(
      scope, expression,
      { scope, inner in
        do { return try ptlPrepareHyps(scope, inner) } catch {
          failure = error
          return inner
        }
      },
      adjoin, hyps: "all")
    if let failure { throw failure }
    return mapped
  }
  guard case .sequent(let sequent) = expression.kind else { return expression }
  var innerScope = scope
  var substitution: Substitution = shift(0)
  var context: [Hyp] = []
  context.reserveCapacity(sequent.context.count)

  func push(_ hyp: Hyp) {
    let prepared: Hyp
    if case .fact(let factExpr, let visibility, let time, let useLocation) = hyp.kind,
      visibility == .visible, time == .always
    {
      prepared = Hyp(
        kind: .fact(
          expression: applyBuiltin(.boxTrue, [factExpr], from: factExpr),
          visibility: visibility, time: time, useLocation: useLocation),
        location: hyp.location)
    } else {
      prepared = hyp
    }
    context.append(prepared)
    innerScope = adjoin(innerScope, prepared)
  }

  for original in sequent.context {
    let hyp = try substituteHyp(substitution, original)
    if case .fresh(let name, let shape, let level, let domain, let domainVisibility) = hyp.kind,
      let domain
    {
      let preparedDomain = try ptlPrepareHyps(innerScope, domain)
      push(
        Hyp(
          kind: .fresh(
            name: name, shape: shape, level: level, domain: nil,
            domainVisibility: domainVisibility),
          location: hyp.location))
      let shiftedDomain = try shiftExpr(1, preparedDomain)
      let membership = applyBuiltin(
        .mem,
        [placeAt(.ix(1), from: preparedDomain), shiftedDomain], from: preparedDomain)
      push(
        Hyp(
          kind: .fact(
            expression: membership, visibility: domainVisibility,
            time: level == .constant ? getTime(innerScope, shiftedDomain) : .now,
            useLocation: nil),
          location: hyp.location))
      substitution = .compose(outer: shift(1), inner: bumpBy(1, substitution))
      continue
    }
    if case .fact(let factExpr, let visibility, let time, let useLocation) = hyp.kind,
      visibility == .visible
    {
      push(
        Hyp(
          kind: .fact(
            expression: try ptlPrepareHyps(innerScope, factExpr), visibility: visibility,
            time: time, useLocation: useLocation),
          location: hyp.location))
    } else {
      push(hyp)
    }
    substitution = bumpBy(1, substitution)
  }
  let active = try substituteExpr(substitution, sequent.active)
  return Expr(
    .sequent(
      Sequent(
        context: context, active: try ptlPrepareHyps(innerScope, active))),
    location: expression.location, isAtomic: expression.isAtomic)
}

private func ptlRemoveTrue(_ expression: Expr) -> Expr? {
  if case .internal(.true) = expression.kind { return nil }
  if case .list(let bullet, let items) = expression.kind, bullet != .or {
    var kept: [Expr] = []
    for item in items {
      if let item = ptlRemoveTrue(item) { kept.append(item) }
    }
    if kept.count <= 1 { return kept.first }
    return Expr(
      .list(.and, kept), location: expression.location, isAtomic: expression.isAtomic)
  }
  if case .apply(let op, let args) = expression.kind,
    case .internal(.conj) = op.kind, args.count == 2
  {
    let left = ptlRemoveTrue(args[0])
    let right = ptlRemoveTrue(args[1])
    if let left, let right {
      return Expr(
        .apply(op, [left, right]), location: expression.location,
        isAtomic: expression.isAtomic)
    }
    return left ?? right
  }
  return expression
}

func encodePtl(_ sequent: Sequent) throws -> String {
  func printExpr(_ hyps: [Hyp], _ expression: Expr, _ isOutermost: Bool = false) -> String {
    func recurse(_ inner: Expr) -> String { printExpr(hyps, inner) }
    switch expression.kind {
    case .internal(let builtin):
      if builtin == .true { return ptlTrueText }
      if builtin == .false { return "(cc & ~ cc)" }
    case .apply(let op, let args):
      if case .internal(let builtin) = op.kind {
        if let binary = ptlBinary[builtin], args.count == 2 {
          return "(\(recurse(args[0])) \(binary) \(recurse(args[1])))"
        }
        if let unary = ptlUnary[builtin], args.count == 1 {
          return "(\(unary) \(recurse(args[0])))"
        }
      }
    case .list(let bullet, let items):
      if items.isEmpty { return ptlTrueText }
      let junction = bullet == .or ? "|" : "&"
      var result = recurse(items[items.count - 1])
      for item in items.dropLast().reversed() {
        result = "(\(recurse(item)) \(junction) \(result))"
      }
      return result
    case .sequent(let innerSequent):
      var inner = hyps
      var facts: [String] = []
      for hyp in innerSequent.context {
        if case .fact(let factExpr, let visibility, _, _) = hyp.kind,
          visibility == .visible
        {
          if let fact = isOutermost ? ptlRemoveTrue(factExpr) : factExpr {
            facts.append(printExpr(inner, fact))
          }
        }
        inner.append(hyp)
      }
      let goal = printExpr(inner, innerSequent.active)
      return facts.isEmpty ? goal : "(\(facts.joined(separator: " & ")) -> \(goal))"
    default:
      break
    }
    return getHashName(hyps, expression)
  }

  let deferred = getDeferredHiddenTable(sequent)
  var inputSequent = sequent
  if let deferred {
    _ = try getOrigLevelInfos(deferred.origContext)
    var context = sequent.context
    for index in context.indices {
      let origIndex = deferred.outToOrig[index]
      if origIndex < 0 { continue }
      let hyp = context[index]
      if case .defn(let definition, _, _, _, _) = hyp.kind,
        case .operator = definition.kind
      {
        context[index] = try materializeDeferredHyp(deferred, index, hyp)
      }
    }
    inputSequent = Sequent(context: context, active: sequent.active)
  }
  let renamed = try ptlRenameDeclarations(nil, Expr(.sequent(inputSequent)))
  let expanded = expandAction(expandLeadsto(expandFairness(renamed)))
  let prepared = try ptlPrepareHyps(nil, expanded)
  return "not (\(printExpr([], prepared, true)))"
}
