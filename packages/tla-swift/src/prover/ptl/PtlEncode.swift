/// tla-ts src/prover/ptl/encode.ts

private func ptlRenameSequent(_ scope: ProofScope?, _ sequent: Sequent) throws -> Sequent {
  var inner = scope
  var context: [Hyp] = []
  for hyp in sequent.context {
    let renamed: Hyp
    switch hyp.core {
    case .fresh(var fresh):
      fresh.name = "\(prepLevelPrefixes[fresh.level] ?? "Unknown")_\(fresh.name)_"
      fresh.domain = try fresh.domain.map { try renameDeclarations(inner, $0) }
      renamed = hyp.with(.fresh(fresh))
    case .flex(let name):
      renamed = hyp.with(.flex(name: "VARIABLE_\(name)_"))
    case .defn(var defnHyp):
      guard case .operator(let name, let oldBody, let shouldBindSelf) = defnHyp.definition.core
      else {
        renamed = hyp
        break
      }
      if defnHyp.visibility == .hidden {
        let levelIdx = try getLevelInfo(inner, oldBody).level
        let level =
          levelNumberPrefixes.indices.contains(levelIdx)
          ? levelNumberPrefixes[levelIdx] : ""
        defnHyp.definition = defnHyp.definition.with(
          .operator(name: "\(level)_\(name)_", body: oldBody, shouldBindSelf: shouldBindSelf))
        renamed = hyp.with(.defn(defnHyp))
      } else {
        let body = try renameDeclarations(inner, oldBody)
        let levelIdx = try getLevelInfo(inner, body).level
        let level =
          levelNumberPrefixes.indices.contains(levelIdx)
          ? levelNumberPrefixes[levelIdx] : ""
        defnHyp.definition = defnHyp.definition.with(
          .operator(name: "\(level)_\(name)_", body: body, shouldBindSelf: shouldBindSelf))
        renamed = hyp.with(.defn(defnHyp))
      }
    case .fact(var fact):
      if fact.visibility == .hidden {
        renamed = hyp
      } else {
        fact.expression = try renameDeclarations(inner, fact.expression)
        renamed = hyp.with(.fact(fact))
      }
    }
    inner = adjoin(inner, renamed)
    context.append(renamed)
  }
  return Sequent(context: context, active: try renameDeclarations(inner, sequent.active))
}

private func renameDeclarations(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
  if case .sequent(let inner) = expression.core {
    return expression.with(.sequent(try ptlRenameSequent(scope, inner)))
  }
  let mapped = try mapScoped(scope, expression, renameDeclarations, { adjoin($0, $1) }, "all")
  switch mapped.core {
  case .lambda(let params, let body):
    let renamedParams = params.map { param in
      var param = param
      param.name = "Unknown_\(param.name)_"
      return param
    }
    return mapped.with(.lambda(params: renamedParams, body: body))
  case .quant(let quantifier, let bounds, let body):
    let renamedBounds = bounds.map { bound in
      var bound = bound
      bound.name = "\(prepLevelPrefixes[bound.level] ?? "Unknown")_\(bound.name)_"
      return bound
    }
    return mapped.with(.quant(quantifier, bounds: renamedBounds, body: body))
  case .fcn(let bounds, let body):
    let renamedBounds = bounds.map { bound in
      var bound = bound
      bound.name = "\(prepLevelPrefixes[bound.level] ?? "Unknown")_\(bound.name)_"
      return bound
    }
    return mapped.with(.fcn(bounds: renamedBounds, body: body))
  case .setOf(let element, let bounds):
    let renamedBounds = bounds.map { bound in
      var bound = bound
      bound.name = "\(prepLevelPrefixes[bound.level] ?? "Unknown")_\(bound.name)_"
      return bound
    }
    return mapped.with(.setOf(element: element, bounds: renamedBounds))
  case .choose(let name, let domain, let body):
    return mapped.with(.choose(name: "CONSTANT_\(name)_", domain: domain, body: body))
  case .setSt(let name, let domain, let body):
    return mapped.with(.setSt(name: "CONSTANT_\(name)_", domain: domain, body: body))
  default:
    return mapped
  }
}

private func prepareHyps(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
  guard case .sequent(let innerSequent) = expression.core else {
    return try mapScoped(scope, expression, prepareHyps, { adjoin($0, $1) }, "all")
  }
  var innerScope = scope
  var substitution: ObligationSubstitution = shift(0)
  var context: [Hyp] = []
  func push(_ hyp: Hyp) {
    let prepared: Hyp
    if case .fact(var fact) = hyp.core, fact.visibility == .visible, fact.time == .always {
      fact.expression = applyBuiltin(.boxTrue, [fact.expression], fact.expression.props)
      prepared = hyp.with(.fact(fact))
    } else {
      prepared = hyp
    }
    context.append(prepared)
    innerScope = adjoin(innerScope, prepared)
  }
  for original in innerSequent.context {
    let hyp = try substituteHyp(substitution, original)
    guard case .fresh(var fresh) = hyp.core, let rawDomain = fresh.domain else {
      if case .fact(var fact) = hyp.core, fact.visibility == .visible {
        fact.expression = try prepareHyps(innerScope, fact.expression)
        push(hyp.with(.fact(fact)))
      } else {
        push(hyp)
      }
      substitution = bumpBy(1, substitution)
      continue
    }
    let domain = try prepareHyps(innerScope, rawDomain)
    fresh.domain = nil
    push(hyp.with(.fresh(fresh)))
    let shiftedDomain = try shiftExpr(1, domain)
    let factTime: Time = fresh.level == .constant ? getTime(innerScope, shiftedDomain) : .now
    push(
      Hyp(
        .fact(
          FactHyp(
            expression: applyBuiltin(
              .mem, [placeAt(.ix(1), domain.props), shiftedDomain], domain.props),
            visibility: fresh.domainVisibility,
            time: factTime,
            useLocation: hyp.location)),
        hyp.location))
    substitution = .compose(outer: shift(1), inner: bumpBy(1, substitution))
  }
  let active = try substituteExpr(substitution, innerSequent.active)
  return expression.with(
    .sequent(Sequent(context: context, active: try prepareHyps(innerScope, active))))
}

private let ptlBinary: [ProofBuiltin: String] = [
  .conj: "&",
  .disj: "|",
  .implies: "->",
  .equiv: "<->",
]

private let ptlUnary: [ProofBuiltin: String] = [
  .neg: "~",
  .boxTrue: "always",
  .boxFalse: "always",
  .diamond: "sometime",
  .prime: "next",
]

private func removeTrue(_ expression: Expr) -> Expr? {
  if case .internal(.true) = expression.core { return nil }
  if case .list(let bullet, let items) = expression.core, bullet != .or {
    let kept = items.compactMap(removeTrue)
    if kept.count <= 1 { return kept.first }
    return expression.with(.list(.and, items: kept))
  }
  guard case .apply(let op, let args) = expression.core,
    case .internal(.conj) = op.core,
    args.count == 2
  else { return expression }
  let left = removeTrue(args[0])
  let right = removeTrue(args[1])
  if let left, let right { return expression.with(.apply(operator: op, args: [left, right])) }
  return left ?? right
}

private let ptlTrueText = "(cc | ~ cc)"

private func ptlPrint(_ hyps: [Hyp], _ expression: Expr, _ isOutermost: Bool = false) throws
  -> String
{
  func recurse(_ inner: Expr) throws -> String { try ptlPrint(hyps, inner) }
  switch expression.core {
  case .internal(let builtin):
    if builtin == .true { return ptlTrueText }
    if builtin == .false { return "(cc & ~ cc)" }
  case .apply(let op, let args):
    guard case .internal(let builtin) = op.core else { break }
    if args.count == 2, let binary = ptlBinary[builtin] {
      return "(\(try recurse(args[0])) \(binary) \(try recurse(args[1])))"
    }
    if args.count == 1, let unary = ptlUnary[builtin] {
      return "(\(unary) \(try recurse(args[0])))"
    }
  case .list(let bullet, let items):
    if items.isEmpty { return ptlTrueText }
    let junction = bullet == .or ? "|" : "&"
    let printed = try items.map(recurse)
    var acc = printed[printed.count - 1]
    for index in stride(from: printed.count - 2, through: 0, by: -1) {
      acc = "(\(printed[index]) \(junction) \(acc))"
    }
    return acc
  case .sequent(let innerSequent):
    var inner = hyps
    var facts: [String] = []
    for hyp in innerSequent.context {
      let fact: Expr?
      if case .fact(let factHyp) = hyp.core, factHyp.visibility == .visible {
        fact = isOutermost ? removeTrue(factHyp.expression) : factHyp.expression
      } else {
        fact = nil
      }
      if let fact { facts.append(try ptlPrint(inner, fact)) }
      inner.append(hyp)
    }
    let goal = try ptlPrint(inner, innerSequent.active)
    return facts.isEmpty ? goal : "(\(facts.joined(separator: " & ")) -> \(goal))"
  default:
    break
  }
  return try getHashName(hyps, expression)
}

func encodePtl(_ sequent: Sequent) throws -> String {
  let deferred = deferredHiddenMap.get(sequent)
  var inputSequent = sequent
  if let deferred {
    _ = try getOrigLevelInfos(deferred.origContext)
    var context = sequent.context
    for index in context.indices {
      let origIdx = Int(deferred.outToOrig[index])
      if origIdx < 0 { continue }
      let hyp = context[index]
      if case .defn(let defnHyp) = hyp.core, case .operator = defnHyp.definition.core {
        context[index] = try materializeDeferredHyp(deferred, index, hyp)
      }
    }
    inputSequent = Sequent(context: context, active: sequent.active)
  }
  let renamed = try renameDeclarations(nil, Expr(.sequent(inputSequent)))
  let prepared = try prepareHyps(nil, expandAction(expandLeadsto(expandFairness(renamed))))
  return "not (\(try ptlPrint([], prepared, true)))"
}
