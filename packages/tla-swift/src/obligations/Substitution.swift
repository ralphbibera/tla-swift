/// tla-ts src/obligations/substitution.ts

final class TableSubstitution {
  var inLen: Int
  var outLen: Int
  var outPos: [Int]
  var exprs: [ExprCore?]
  var rawExprs: [Expr?]?
  var tailDelta: Int
  var isIdentity: Bool

  init(
    inLen: Int,
    outLen: Int,
    outPos: [Int],
    exprs: [ExprCore?],
    rawExprs: [Expr?]? = nil,
    tailDelta: Int,
    isIdentity: Bool
  ) {
    self.inLen = inLen
    self.outLen = outLen
    self.outPos = outPos
    self.exprs = exprs
    self.rawExprs = rawExprs
    self.tailDelta = tailDelta
    self.isIdentity = isIdentity
  }

  func setExpr(_ slot: Int, _ expr: ExprCore) {
    while exprs.count <= slot { exprs.append(nil) }
    exprs[slot] = expr
  }
}

indirect enum ObligationSubstitution {
  case shift(amount: Int)
  case local(count: Int, args: [Expr], location: Locus?)
  case cons(expression: Expr, rest: ObligationSubstitution)
  case compose(outer: ObligationSubstitution, inner: ObligationSubstitution)
  case bump(amount: Int, rest: ObligationSubstitution)
  case table(TableSubstitution)
}

func isLambdaOrApply(_ expression: Expr) -> Bool {
  switch expression.core {
  case .lambda, .apply: return true
  default: return false
  }
}

func isIdentitySubstitution(_ substitution: ObligationSubstitution) -> Bool {
  switch substitution {
  case .shift(let amount):
    return amount == 0
  case .table(let table):
    return table.isIdentity
  case .bump(_, .shift(let amount)):
    return amount == 0
  default:
    return false
  }
}

func shift(_ amount: Int) -> ObligationSubstitution {
  .shift(amount: amount)
}

func consSubstitution(_ expression: Expr, _ rest: ObligationSubstitution) -> ObligationSubstitution
{
  .cons(expression: expression, rest: rest)
}

func consAll(_ expressions: [Expr], _ rest: ObligationSubstitution) -> ObligationSubstitution {
  expressions.reduce(rest) { inner, expression in consSubstitution(expression, inner) }
}

func bumpBy(_ amount: Int, _ substitution: ObligationSubstitution) -> ObligationSubstitution {
  if amount == 0 { return substitution }
  if case .shift(let shiftAmount) = substitution, shiftAmount == 0 { return substitution }
  if case .bump(let existing, let rest) = substitution {
    return .bump(amount: existing + amount, rest: rest)
  }
  return .bump(amount: amount, rest: substitution)
}

private func makeShiftedIx(_ shifted: Int, _ from: Expr) -> Expr {
  if case .ix(let index) = from.core, index == shifted { return from }
  return Expr(.ix(shifted), from.props)
}

private func applyIndexAt(
  _ substitution: ObligationSubstitution,
  _ cutoff: Int,
  _ index: Int,
  _ from: Expr
) throws -> Expr {
  if index <= cutoff { return from }
  var current = substitution
  var idx = index - cutoff
  var outerShift = cutoff
  while true {
    switch current {
    case .shift(let amount):
      return makeShiftedIx(idx + amount + outerShift, from)
    case .local(let count, let args, let location):
      let parameter = idx - count
      if idx < 1 || parameter > args.count { return makeShiftedIx(idx + outerShift, from) }
      if parameter > 0 { return placeAt(.ix(parameter + outerShift), from.props) }
      if args.isEmpty { return placeAt(.ix(idx + outerShift), from.props) }
      let op = placeAt(.ix(idx + args.count), ExprProps(location: location))
      let applied = placeAt(.apply(operator: op, args: args), from.props)
      return outerShift == 0 ? applied : try shiftAt(outerShift, 0, applied)
    case .cons(let expression, let rest):
      if idx == 1 {
        let expr = stripProps(expression)
        let shifted = outerShift == 0 ? expr : try shiftAt(outerShift, 0, Expr(expr)).core
        return placeAt(shifted, from.props)
      }
      idx -= 1
      current = rest
    case .bump(let amount, let rest):
      if idx <= amount { return makeShiftedIx(idx + outerShift, from) }
      idx -= amount
      outerShift += amount
      current = rest
    case .table(let table):
      if idx > table.inLen {
        return makeShiftedIx(idx + table.tailDelta + outerShift, from)
      }
      let slot = table.inLen - idx
      let pos = table.outPos[slot]
      if pos >= 0 {
        return makeShiftedIx(table.outLen - pos + outerShift, from)
      }
      let expr: ExprCore
      if slot < table.exprs.count, let cached = table.exprs[slot] {
        expr = cached
      } else {
        guard let rawExprs = table.rawExprs, rawExprs.indices.contains(slot),
          let raw = rawExprs[slot]
        else {
          throw TlapmBugError()
        }
        let slotOutLen = ~pos
        if slotOutLen == slot {
          expr = stripProps(raw)
          table.setExpr(slot, expr)
        } else {
          let prefixSub = TableSubstitution(
            inLen: slot,
            outLen: slotOutLen,
            outPos: table.outPos,
            exprs: table.exprs,
            rawExprs: table.rawExprs,
            tailDelta: slotOutLen - slot,
            isIdentity: false
          )
          expr = stripProps(try substituteExprAt(.table(prefixSub), 0, raw))
          table.exprs = prefixSub.exprs
          table.setExpr(slot, expr)
        }
      }
      let totalShift = table.outLen - ~pos + outerShift
      let shifted = totalShift == 0 ? expr : try shiftAt(totalShift, 0, Expr(expr)).core
      return placeAt(shifted, from.props)
    case .compose(let outer, let inner):
      if case .shift(let amount) = outer {
        outerShift += amount
        current = inner
        continue
      }
      let innerExpr = try applyIndexAt(inner, 0, idx, from)
      let applied = try substituteExprAt(outer, 0, innerExpr)
      return outerShift == 0 ? applied : try shiftAt(outerShift, 0, applied)
    }
  }
}

private func shiftExprsAt(_ amount: Int, _ cutoff: Int, _ expressions: [Expr]) throws -> [Expr]? {
  var result: [Expr]?
  for index in expressions.indices {
    let mapped = try shiftAt(amount, cutoff, expressions[index])
    if mapped !== expressions[index] {
      if result == nil { result = expressions }
      result?[index] = mapped
    }
  }
  return result
}

private func shiftBoundDomains(
  _ amount: Int, _ cutoff: Int, _ bounds: [ProofBound]
) throws -> [ProofBound]? {
  var result: [ProofBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    guard case .domain(let oldExpression) = bound.domain else { continue }
    let expression = try shiftAt(amount, cutoff, oldExpression)
    if expression !== oldExpression {
      if result == nil { result = bounds }
      result?[index].domain = .domain(expression)
    }
  }
  return result
}

private func substituteBoundDomains(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ bounds: [ProofBound]
) throws -> [ProofBound]? {
  var result: [ProofBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    guard case .domain(let oldExpression) = bound.domain else { continue }
    let expression = try substituteExprAt(substitution, cutoff, oldExpression)
    if expression !== oldExpression {
      if result == nil { result = bounds }
      result?[index].domain = .domain(expression)
    }
  }
  return result
}

private func shiftDefnAt(_ amount: Int, _ cutoff: Int, _ definition: Defn) throws -> Defn {
  switch definition.core {
  case .recursive:
    return definition
  case .operator(let name, let oldBody, let shouldBindSelf):
    let body = try shiftAt(amount, cutoff, oldBody)
    return body === oldBody
      ? definition
      : definition.with(.operator(name: name, body: body, shouldBindSelf: shouldBindSelf))
  case .bpragma(let name, let oldBody, let methods):
    let body = try shiftAt(amount, cutoff, oldBody)
    return body === oldBody
      ? definition
      : definition.with(.bpragma(name: name, body: body, methods: methods))
  case .instance(let name, var instance):
    let innerCutoff = cutoff + instance.args.count
    let subs = instance.substitutions
    var mappedSubs: [ProofSubstitution]?
    for index in subs.indices {
      let entry = subs[index]
      let expression = try shiftAt(amount, innerCutoff, entry.expression)
      if expression !== entry.expression {
        if mappedSubs == nil { mappedSubs = subs }
        mappedSubs?[index].expression = expression
      }
    }
    guard let mappedSubs else { return definition }
    instance.substitutions = mappedSubs
    return definition.with(.instance(name: name, instance))
  }
}

private func shiftHypAt(_ amount: Int, _ cutoff: Int, _ hyp: Hyp) throws -> Hyp {
  switch hyp.core {
  case .fresh(var fresh):
    guard let oldDomain = fresh.domain else { return hyp }
    let domain = try shiftAt(amount, cutoff, oldDomain)
    if domain === oldDomain { return hyp }
    fresh.domain = domain
    return hyp.with(.fresh(fresh))
  case .flex:
    return hyp
  case .defn(var defn):
    let definition = try shiftDefnAt(amount, cutoff, defn.definition)
    if definition === defn.definition { return hyp }
    defn.definition = definition
    return hyp.with(.defn(defn))
  case .fact(var fact):
    let expression = try shiftAt(amount, cutoff, fact.expression)
    if expression === fact.expression { return hyp }
    fact.expression = expression
    return hyp.with(.fact(fact))
  }
}

private func shiftSequentAt(_ amount: Int, _ cutoff: Int, _ sequent: Sequent) throws -> Sequent {
  let context = sequent.context
  var mappedContext: [Hyp]?
  for index in context.indices {
    let mapped = try shiftHypAt(amount, cutoff + index, context[index])
    if mapped !== context[index] {
      if mappedContext == nil { mappedContext = context }
      mappedContext?[index] = mapped
    }
  }
  let active = try shiftAt(amount, cutoff + context.count, sequent.active)
  return mappedContext == nil && active === sequent.active
    ? sequent
    : Sequent(context: mappedContext ?? context, active: active)
}

private func shiftAt(_ amount: Int, _ cutoff: Int, _ expression: Expr) throws -> Expr {
  switch expression.core {
  case .internal, .opaque, .string, .num, .at:
    return expression
  case .ix(let index):
    if index <= cutoff || amount == 0 { return expression }
    return Expr(.ix(index + amount), expression.props)
  case .apply(let oldOperator, let oldArgs):
    let op = try shiftAt(amount, cutoff, oldOperator)
    let mappedArgs = try shiftExprsAt(amount, cutoff, oldArgs)
    let args = mappedArgs ?? oldArgs
    if !isLambdaOrApply(op) && !args.isEmpty {
      return op === oldOperator && mappedArgs == nil
        ? expression
        : expression.with(.apply(operator: op, args: args))
    }
    return placeAt(try normalizeApply(op, args), expression.props)
  case .bang(let oldInner, let selectors):
    let inner = try shiftAt(amount, cutoff, oldInner)
    var mappedSelectors: [ProofSelector]?
    for index in selectors.indices {
      if let mapped = try mapSelectorArgsScoped(
        (), selectors[index],
        { _, argument in
          try shiftAt(amount, cutoff, argument)
        })
      {
        if mappedSelectors == nil { mappedSelectors = selectors }
        mappedSelectors?[index] = mapped
      }
    }
    return inner === oldInner && mappedSelectors == nil
      ? expression
      : expression.with(.bang(inner, selectors: mappedSelectors ?? selectors))
  case .lambda(let params, let oldBody):
    let body = try shiftAt(amount, cutoff + params.count, oldBody)
    return body === oldBody ? expression : expression.with(.lambda(params: params, body: body))
  case .letIn(let definitions, let oldBody):
    var mappedDefs: [Defn]?
    for index in definitions.indices {
      let mapped = try shiftDefnAt(amount, cutoff + index, definitions[index])
      if mapped !== definitions[index] {
        if mappedDefs == nil { mappedDefs = definitions }
        mappedDefs?[index] = mapped
      }
    }
    let body = try shiftAt(amount, cutoff + definitions.count, oldBody)
    return mappedDefs == nil && body === oldBody
      ? expression
      : expression.with(.letIn(definitions: mappedDefs ?? definitions, body: body))
  case .sequent(let oldSequent):
    let sequent = try shiftSequentAt(amount, cutoff, oldSequent)
    return sequent === oldSequent ? expression : expression.with(.sequent(sequent))
  case .with(let oldInner, let method):
    let inner = try shiftAt(amount, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.with(inner, method: method))
  case .dot(let oldInner, let field):
    let inner = try shiftAt(amount, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.dot(inner, field: field))
  case .parens(let oldInner, let form):
    let inner = try shiftAt(amount, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.parens(inner, form: form))
  case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
    let condition = try shiftAt(amount, cutoff, oldCondition)
    let consequent = try shiftAt(amount, cutoff, oldConsequent)
    let alternative = try shiftAt(amount, cutoff, oldAlternative)
    return condition === oldCondition && consequent === oldConsequent
      && alternative === oldAlternative
      ? expression
      : expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
  case .list(let bullet, let oldItems):
    guard let items = try shiftExprsAt(amount, cutoff, oldItems) else { return expression }
    return expression.with(.list(bullet, items: items))
  case .quant(let quantifier, let oldBounds, let oldBody):
    let bounds = try shiftBoundDomains(amount, cutoff, oldBounds)
    let body = try shiftAt(amount, cutoff + oldBounds.count, oldBody)
    return bounds == nil && body === oldBody
      ? expression
      : expression.with(.quant(quantifier, bounds: bounds ?? oldBounds, body: body))
  case .fcn(let oldBounds, let oldBody):
    let bounds = try shiftBoundDomains(amount, cutoff, oldBounds)
    let body = try shiftAt(amount, cutoff + oldBounds.count, oldBody)
    return bounds == nil && body === oldBody
      ? expression
      : expression.with(.fcn(bounds: bounds ?? oldBounds, body: body))
  case .tquant(let quantifier, let names, let oldBody):
    let body = try shiftAt(amount, cutoff + names.count, oldBody)
    return body === oldBody
      ? expression
      : expression.with(.tquant(quantifier, names: names, body: body))
  case .choose(let name, let oldDomain, let oldBody):
    let domain = try oldDomain.map { try shiftAt(amount, cutoff, $0) }
    let body = try shiftAt(amount, cutoff + 1, oldBody)
    return domain === oldDomain && body === oldBody
      ? expression
      : expression.with(.choose(name: name, domain: domain, body: body))
  case .setSt(let name, let oldDomain, let oldBody):
    let domain = try shiftAt(amount, cutoff, oldDomain)
    let body = try shiftAt(amount, cutoff + 1, oldBody)
    return domain === oldDomain && body === oldBody
      ? expression
      : expression.with(.setSt(name: name, domain: domain, body: body))
  case .setOf(let oldElement, let oldBounds):
    let bounds = try shiftBoundDomains(amount, cutoff, oldBounds)
    let element = try shiftAt(amount, cutoff + oldBounds.count, oldElement)
    return bounds == nil && element === oldElement
      ? expression
      : expression.with(.setOf(element: element, bounds: bounds ?? oldBounds))
  case .setEnum(let oldElements):
    guard let elements = try shiftExprsAt(amount, cutoff, oldElements) else { return expression }
    return expression.with(.setEnum(elements))
  case .tuple(let oldElements):
    guard let elements = try shiftExprsAt(amount, cutoff, oldElements) else { return expression }
    return expression.with(.tuple(elements))
  case .arrow(let oldDomain, let oldRange):
    let domain = try shiftAt(amount, cutoff, oldDomain)
    let range = try shiftAt(amount, cutoff, oldRange)
    return domain === oldDomain && range === oldRange
      ? expression
      : expression.with(.arrow(domain: domain, range: range))
  case .fcnApp(let oldTarget, let oldArgs):
    let target = try shiftAt(amount, cutoff, oldTarget)
    let args = try shiftExprsAt(amount, cutoff, oldArgs)
    return target === oldTarget && args == nil
      ? expression
      : expression.with(.fcnApp(function: target, args: args ?? oldArgs))
  case .product(let oldFactors):
    guard let factors = try shiftExprsAt(amount, cutoff, oldFactors) else { return expression }
    return expression.with(.product(factors))
  case .rect(let fields):
    var mappedFields: [ProofField]?
    for index in fields.indices {
      let field = fields[index]
      let value = try shiftAt(amount, cutoff, field.value)
      if value !== field.value {
        if mappedFields == nil { mappedFields = fields }
        mappedFields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let mappedFields else { return expression }
    return expression.with(.rect(mappedFields))
  case .record(let fields):
    var mappedFields: [ProofField]?
    for index in fields.indices {
      let field = fields[index]
      let value = try shiftAt(amount, cutoff, field.value)
      if value !== field.value {
        if mappedFields == nil { mappedFields = fields }
        mappedFields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let mappedFields else { return expression }
    return expression.with(.record(mappedFields))
  case .except(let oldTarget, let oldSpecs):
    let target = try shiftAt(amount, cutoff, oldTarget)
    let specs = try mapExceptSpecsScoped((), oldSpecs) { _, inner in
      try shiftAt(amount, cutoff, inner)
    }
    return target === oldTarget && specs == nil
      ? expression
      : expression.with(.except(function: target, specs: specs ?? oldSpecs))
  case .sub(let modal, let oldAction, let oldSubscript):
    let action = try shiftAt(amount, cutoff, oldAction)
    let subscriptExpr = try shiftAt(amount, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.sub(modal, action: action, subscript: subscriptExpr))
  case .tsub(let modal, let oldAction, let oldSubscript):
    let action = try shiftAt(amount, cutoff, oldAction)
    let subscriptExpr = try shiftAt(amount, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.tsub(modal, action: action, subscript: subscriptExpr))
  case .fair(let fairness, let oldSubscript, let oldAction):
    let action = try shiftAt(amount, cutoff, oldAction)
    let subscriptExpr = try shiftAt(amount, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.fair(fairness, subscript: subscriptExpr, action: action))
  case .caseOf(let arms, let oldOther):
    var mappedArms: [ProofCaseArm]?
    for index in arms.indices {
      let arm = arms[index]
      let condition = try shiftAt(amount, cutoff, arm.condition)
      let body = try shiftAt(amount, cutoff, arm.body)
      if condition !== arm.condition || body !== arm.body {
        if mappedArms == nil { mappedArms = arms }
        mappedArms?[index] = ProofCaseArm(condition: condition, body: body)
      }
    }
    let other = try oldOther.map { try shiftAt(amount, cutoff, $0) }
    return mappedArms == nil && other === oldOther
      ? expression
      : expression.with(.caseOf(arms: mappedArms ?? arms, other: other))
  }
}

private func substituteExprsAt(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ expressions: [Expr]
) throws -> [Expr]? {
  var result: [Expr]?
  for index in expressions.indices {
    let mapped = try substituteExprAt(substitution, cutoff, expressions[index])
    if mapped !== expressions[index] {
      if result == nil { result = expressions }
      result?[index] = mapped
    }
  }
  return result
}

func substituteExprs(_ substitution: ObligationSubstitution, _ expressions: [Expr]) throws -> [Expr]
{
  switch substitution {
  case .table(let table) where table.isIdentity:
    return expressions
  case .shift(let amount):
    return amount == 0 ? expressions : (try shiftExprsAt(amount, 0, expressions) ?? expressions)
  case .bump(let amount, .shift(let restAmount)):
    return restAmount == 0
      ? expressions
      : (try shiftExprsAt(restAmount, amount, expressions) ?? expressions)
  default:
    return try substituteExprsAt(substitution, 0, expressions) ?? expressions
  }
}

func normalizeApply(_ op: Expr, _ args: [Expr]) throws -> ExprCore {
  switch op.core {
  case .lambda(let params, let body):
    if params.count != args.count { throw TlaProofError("Arity mismatch") }
    return stripProps(try substituteExpr(consAll(args, shift(0)), body))
  case .apply(let innerOp, let innerArgs):
    return .apply(operator: innerOp, args: innerArgs + args)
  default:
    return args.isEmpty ? stripProps(op) : .apply(operator: op, args: args)
  }
}

func substituteBounds(
  _ substitution: ObligationSubstitution, _ bounds: [ProofBound]
) throws -> (ObligationSubstitution, [ProofBound]) {
  let mapped: [ProofBound]?
  switch substitution {
  case .shift(let amount):
    mapped = amount == 0 ? nil : try shiftBoundDomains(amount, 0, bounds)
  case .bump(let amount, .shift(let restAmount)):
    mapped = restAmount == 0 ? nil : try shiftBoundDomains(restAmount, amount, bounds)
  default:
    mapped = try substituteBoundDomains(substitution, 0, bounds)
  }
  return (bumpBy(bounds.count, substitution), mapped ?? bounds)
}

private func substituteDefnAt(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ definition: Defn
) throws -> Defn {
  switch definition.core {
  case .recursive:
    return definition
  case .operator(let name, let oldBody, let shouldBindSelf):
    let body = try substituteExprAt(substitution, cutoff, oldBody)
    return body === oldBody
      ? definition
      : definition.with(.operator(name: name, body: body, shouldBindSelf: shouldBindSelf))
  case .bpragma(let name, let oldBody, let methods):
    let body = try substituteExprAt(substitution, cutoff, oldBody)
    return body === oldBody
      ? definition
      : definition.with(.bpragma(name: name, body: body, methods: methods))
  case .instance(let name, var instance):
    let innerCutoff = cutoff + instance.args.count
    let subs = instance.substitutions
    var mappedSubs: [ProofSubstitution]?
    for index in subs.indices {
      let entry = subs[index]
      let expression = try substituteExprAt(substitution, innerCutoff, entry.expression)
      if expression !== entry.expression {
        if mappedSubs == nil { mappedSubs = subs }
        mappedSubs?[index].expression = expression
      }
    }
    guard let mappedSubs else { return definition }
    instance.substitutions = mappedSubs
    return definition.with(.instance(name: name, instance))
  }
}

func substituteDefn(_ substitution: ObligationSubstitution, _ definition: Defn) throws -> Defn {
  isIdentitySubstitution(substitution)
    ? definition
    : try substituteDefnAt(substitution, 0, definition)
}

private func substituteHypAt(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ hyp: Hyp
) throws -> Hyp {
  switch hyp.core {
  case .fresh(var fresh):
    guard let oldDomain = fresh.domain else { return hyp }
    let domain = try substituteExprAt(substitution, cutoff, oldDomain)
    if domain === oldDomain { return hyp }
    fresh.domain = domain
    return hyp.with(.fresh(fresh))
  case .flex:
    return hyp
  case .defn(var defn):
    let definition = try substituteDefnAt(substitution, cutoff, defn.definition)
    if definition === defn.definition { return hyp }
    defn.definition = definition
    return hyp.with(.defn(defn))
  case .fact(var fact):
    let expression = try substituteExprAt(substitution, cutoff, fact.expression)
    if expression === fact.expression { return hyp }
    fact.expression = expression
    return hyp.with(.fact(fact))
  }
}

func substituteHyp(_ substitution: ObligationSubstitution, _ hyp: Hyp) throws -> Hyp {
  switch substitution {
  case .table(let table) where table.isIdentity:
    return hyp
  case .shift(let amount):
    return amount == 0 ? hyp : try shiftHypAt(amount, 0, hyp)
  case .bump(let amount, .shift(let restAmount)):
    return restAmount == 0 ? hyp : try shiftHypAt(restAmount, amount, hyp)
  default:
    return try substituteHypAt(substitution, 0, hyp)
  }
}

private func substituteSequentAt(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ sequent: Sequent
) throws -> Sequent {
  let context = sequent.context
  var mappedContext: [Hyp]?
  for index in context.indices {
    let mapped = try substituteHypAt(substitution, cutoff + index, context[index])
    if mapped !== context[index] {
      if mappedContext == nil { mappedContext = context }
      mappedContext?[index] = mapped
    }
  }
  let active = try substituteExprAt(substitution, cutoff + context.count, sequent.active)
  return mappedContext == nil && active === sequent.active
    ? sequent
    : Sequent(context: mappedContext ?? context, active: active)
}

func substituteSequent(_ substitution: ObligationSubstitution, _ sequent: Sequent) throws -> Sequent
{
  switch substitution {
  case .table(let table) where table.isIdentity:
    return sequent
  case .shift(let amount):
    return amount == 0 ? sequent : try shiftSequentAt(amount, 0, sequent)
  case .bump(let amount, .shift(let restAmount)):
    return restAmount == 0 ? sequent : try shiftSequentAt(restAmount, amount, sequent)
  default:
    return try substituteSequentAt(substitution, 0, sequent)
  }
}

private func substituteExprAt(
  _ substitution: ObligationSubstitution, _ cutoff: Int, _ expression: Expr
) throws -> Expr {
  switch expression.core {
  case .internal, .opaque, .string, .num, .at:
    return expression
  case .ix(let index):
    return try applyIndexAt(substitution, cutoff, index, expression)
  case .apply(let oldOperator, let oldArgs):
    let op = try substituteExprAt(substitution, cutoff, oldOperator)
    let mappedArgs = try substituteExprsAt(substitution, cutoff, oldArgs)
    let args = mappedArgs ?? oldArgs
    if !isLambdaOrApply(op) && !args.isEmpty {
      return op === oldOperator && mappedArgs == nil
        ? expression
        : expression.with(.apply(operator: op, args: args))
    }
    return placeAt(try normalizeApply(op, args), expression.props)
  case .bang(let oldInner, let selectors):
    let inner = try substituteExprAt(substitution, cutoff, oldInner)
    var mappedSelectors: [ProofSelector]?
    for index in selectors.indices {
      if let mapped = try mapSelectorArgsScoped(
        (), selectors[index],
        { _, argument in
          try substituteExprAt(substitution, cutoff, argument)
        })
      {
        if mappedSelectors == nil { mappedSelectors = selectors }
        mappedSelectors?[index] = mapped
      }
    }
    return inner === oldInner && mappedSelectors == nil
      ? expression
      : expression.with(.bang(inner, selectors: mappedSelectors ?? selectors))
  case .lambda(let params, let oldBody):
    let body = try substituteExprAt(substitution, cutoff + params.count, oldBody)
    return body === oldBody ? expression : expression.with(.lambda(params: params, body: body))
  case .letIn(let definitions, let oldBody):
    var mappedDefs: [Defn]?
    for index in definitions.indices {
      let mapped = try substituteDefnAt(substitution, cutoff + index, definitions[index])
      if mapped !== definitions[index] {
        if mappedDefs == nil { mappedDefs = definitions }
        mappedDefs?[index] = mapped
      }
    }
    let body = try substituteExprAt(substitution, cutoff + definitions.count, oldBody)
    return mappedDefs == nil && body === oldBody
      ? expression
      : expression.with(.letIn(definitions: mappedDefs ?? definitions, body: body))
  case .sequent(let oldSequent):
    let sequent = try substituteSequentAt(substitution, cutoff, oldSequent)
    return sequent === oldSequent ? expression : expression.with(.sequent(sequent))
  case .with(let oldInner, let method):
    let inner = try substituteExprAt(substitution, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.with(inner, method: method))
  case .dot(let oldInner, let field):
    let inner = try substituteExprAt(substitution, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.dot(inner, field: field))
  case .parens(let oldInner, let form):
    let inner = try substituteExprAt(substitution, cutoff, oldInner)
    return inner === oldInner ? expression : expression.with(.parens(inner, form: form))
  case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
    let condition = try substituteExprAt(substitution, cutoff, oldCondition)
    let consequent = try substituteExprAt(substitution, cutoff, oldConsequent)
    let alternative = try substituteExprAt(substitution, cutoff, oldAlternative)
    return condition === oldCondition && consequent === oldConsequent
      && alternative === oldAlternative
      ? expression
      : expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
  case .list(let bullet, let oldItems):
    guard let items = try substituteExprsAt(substitution, cutoff, oldItems) else {
      return expression
    }
    return expression.with(.list(bullet, items: items))
  case .quant(let quantifier, let oldBounds, let oldBody):
    let bounds = try substituteBoundDomains(substitution, cutoff, oldBounds)
    let body = try substituteExprAt(substitution, cutoff + oldBounds.count, oldBody)
    return bounds == nil && body === oldBody
      ? expression
      : expression.with(.quant(quantifier, bounds: bounds ?? oldBounds, body: body))
  case .fcn(let oldBounds, let oldBody):
    let bounds = try substituteBoundDomains(substitution, cutoff, oldBounds)
    let body = try substituteExprAt(substitution, cutoff + oldBounds.count, oldBody)
    return bounds == nil && body === oldBody
      ? expression
      : expression.with(.fcn(bounds: bounds ?? oldBounds, body: body))
  case .tquant(let quantifier, let names, let oldBody):
    let body = try substituteExprAt(substitution, cutoff + names.count, oldBody)
    return body === oldBody
      ? expression
      : expression.with(.tquant(quantifier, names: names, body: body))
  case .choose(let name, let oldDomain, let oldBody):
    let domain = try oldDomain.map { try substituteExprAt(substitution, cutoff, $0) }
    let body = try substituteExprAt(substitution, cutoff + 1, oldBody)
    return domain === oldDomain && body === oldBody
      ? expression
      : expression.with(.choose(name: name, domain: domain, body: body))
  case .setSt(let name, let oldDomain, let oldBody):
    let domain = try substituteExprAt(substitution, cutoff, oldDomain)
    let body = try substituteExprAt(substitution, cutoff + 1, oldBody)
    return domain === oldDomain && body === oldBody
      ? expression
      : expression.with(.setSt(name: name, domain: domain, body: body))
  case .setOf(let oldElement, let oldBounds):
    let bounds = try substituteBoundDomains(substitution, cutoff, oldBounds)
    let element = try substituteExprAt(substitution, cutoff + oldBounds.count, oldElement)
    return bounds == nil && element === oldElement
      ? expression
      : expression.with(.setOf(element: element, bounds: bounds ?? oldBounds))
  case .setEnum(let oldElements):
    guard let elements = try substituteExprsAt(substitution, cutoff, oldElements) else {
      return expression
    }
    return expression.with(.setEnum(elements))
  case .tuple(let oldElements):
    guard let elements = try substituteExprsAt(substitution, cutoff, oldElements) else {
      return expression
    }
    return expression.with(.tuple(elements))
  case .arrow(let oldDomain, let oldRange):
    let domain = try substituteExprAt(substitution, cutoff, oldDomain)
    let range = try substituteExprAt(substitution, cutoff, oldRange)
    return domain === oldDomain && range === oldRange
      ? expression
      : expression.with(.arrow(domain: domain, range: range))
  case .fcnApp(let oldTarget, let oldArgs):
    let target = try substituteExprAt(substitution, cutoff, oldTarget)
    let args = try substituteExprsAt(substitution, cutoff, oldArgs)
    return target === oldTarget && args == nil
      ? expression
      : expression.with(.fcnApp(function: target, args: args ?? oldArgs))
  case .product(let oldFactors):
    guard let factors = try substituteExprsAt(substitution, cutoff, oldFactors) else {
      return expression
    }
    return expression.with(.product(factors))
  case .rect(let fields):
    var mappedFields: [ProofField]?
    for index in fields.indices {
      let field = fields[index]
      let value = try substituteExprAt(substitution, cutoff, field.value)
      if value !== field.value {
        if mappedFields == nil { mappedFields = fields }
        mappedFields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let mappedFields else { return expression }
    return expression.with(.rect(mappedFields))
  case .record(let fields):
    var mappedFields: [ProofField]?
    for index in fields.indices {
      let field = fields[index]
      let value = try substituteExprAt(substitution, cutoff, field.value)
      if value !== field.value {
        if mappedFields == nil { mappedFields = fields }
        mappedFields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let mappedFields else { return expression }
    return expression.with(.record(mappedFields))
  case .except(let oldTarget, let oldSpecs):
    let target = try substituteExprAt(substitution, cutoff, oldTarget)
    let specs = try mapExceptSpecsScoped((), oldSpecs) { _, inner in
      try substituteExprAt(substitution, cutoff, inner)
    }
    return target === oldTarget && specs == nil
      ? expression
      : expression.with(.except(function: target, specs: specs ?? oldSpecs))
  case .sub(let modal, let oldAction, let oldSubscript):
    let action = try substituteExprAt(substitution, cutoff, oldAction)
    let subscriptExpr = try substituteExprAt(substitution, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.sub(modal, action: action, subscript: subscriptExpr))
  case .tsub(let modal, let oldAction, let oldSubscript):
    let action = try substituteExprAt(substitution, cutoff, oldAction)
    let subscriptExpr = try substituteExprAt(substitution, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.tsub(modal, action: action, subscript: subscriptExpr))
  case .fair(let fairness, let oldSubscript, let oldAction):
    let action = try substituteExprAt(substitution, cutoff, oldAction)
    let subscriptExpr = try substituteExprAt(substitution, cutoff, oldSubscript)
    return action === oldAction && subscriptExpr === oldSubscript
      ? expression
      : expression.with(.fair(fairness, subscript: subscriptExpr, action: action))
  case .caseOf(let arms, let oldOther):
    var mappedArms: [ProofCaseArm]?
    for index in arms.indices {
      let arm = arms[index]
      let condition = try substituteExprAt(substitution, cutoff, arm.condition)
      let body = try substituteExprAt(substitution, cutoff, arm.body)
      if condition !== arm.condition || body !== arm.body {
        if mappedArms == nil { mappedArms = arms }
        mappedArms?[index] = ProofCaseArm(condition: condition, body: body)
      }
    }
    let other = try oldOther.map { try substituteExprAt(substitution, cutoff, $0) }
    return mappedArms == nil && other === oldOther
      ? expression
      : expression.with(.caseOf(arms: mappedArms ?? arms, other: other))
  }
}

func substituteExpr(_ substitution: ObligationSubstitution, _ expression: Expr) throws -> Expr {
  switch substitution {
  case .table(let table) where table.isIdentity:
    return expression
  case .shift(let amount):
    return amount == 0 ? expression : try shiftAt(amount, 0, expression)
  case .bump(let amount, .shift(let restAmount)):
    return restAmount == 0 ? expression : try shiftAt(restAmount, amount, expression)
  default:
    return try substituteExprAt(substitution, 0, expression)
  }
}

func shiftExpr(_ amount: Int, _ expression: Expr) throws -> Expr {
  amount == 0 ? expression : try shiftAt(amount, 0, expression)
}
