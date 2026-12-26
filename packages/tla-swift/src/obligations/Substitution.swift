import Foundation

final class TableSubstitution {
  let inLen: Int
  let outLen: Int
  let outPos: [Int]
  var exprs: [ExprKind?]
  let rawExprs: [Expr?]?
  let tailDelta: Int
  let isIdentity: Bool

  init(
    inLen: Int, outLen: Int, outPos: [Int], exprs: [ExprKind?], rawExprs: [Expr?]? = nil,
    tailDelta: Int, isIdentity: Bool
  ) {
    self.inLen = inLen
    self.outLen = outLen
    self.outPos = outPos
    self.exprs = exprs
    self.rawExprs = rawExprs
    self.tailDelta = tailDelta
    self.isIdentity = isIdentity
  }
}

indirect enum Substitution {
  case shift(Int)
  case local(count: Int, args: [Expr], location: Locus?)
  case cons(expression: Expr, rest: Substitution)
  case compose(outer: Substitution, inner: Substitution)
  case bump(amount: Int, rest: Substitution)
  case table(TableSubstitution)
}

func isIdentitySubstitution(_ substitution: Substitution) -> Bool {
  switch substitution {
  case .shift(let amount):
    return amount == 0
  case .table(let table):
    return table.isIdentity
  case .bump(_, let rest):
    if case .shift(let amount) = rest { return amount == 0 }
    return false
  default:
    return false
  }
}

func shift(_ amount: Int) -> Substitution {
  .shift(amount)
}

func consSubstitution(_ expression: Expr, _ rest: Substitution) -> Substitution {
  .cons(expression: expression, rest: rest)
}

func consAll(_ expressions: [Expr], _ rest: Substitution) -> Substitution {
  var result = rest
  for expression in expressions {
    result = consSubstitution(expression, result)
  }
  return result
}

func bumpBy(_ amount: Int, _ substitution: Substitution) -> Substitution {
  if amount == 0 { return substitution }
  if case .shift(let shiftAmount) = substitution, shiftAmount == 0 { return substitution }
  if case .bump(let bumpAmount, let rest) = substitution {
    return .bump(amount: bumpAmount + amount, rest: rest)
  }
  return .bump(amount: amount, rest: substitution)
}

private func makeShiftedIx(_ shifted: Int, from: Expr) -> Expr {
  if case .ix(let index) = from.kind, index == shifted { return from }
  return Expr(.ix(shifted), location: from.location, isAtomic: from.isAtomic)
}

private func applyIndexAt(
  _ substitution: Substitution, _ cutoff: Int, _ index: Int, _ from: Expr
) throws -> Expr {
  if index <= cutoff { return from }
  var current = substitution
  var idx = index - cutoff
  var outerShift = cutoff
  while true {
    switch current {
    case .shift(let amount):
      return makeShiftedIx(idx + amount + outerShift, from: from)
    case .local(let count, let args, let location):
      let parameter = idx - count
      if idx < 1 || parameter > args.count {
        return makeShiftedIx(idx + outerShift, from: from)
      }
      if parameter > 0 { return placeAt(.ix(parameter + outerShift), from: from) }
      if args.isEmpty { return placeAt(.ix(idx + outerShift), from: from) }
      let operatorExpr = placeAt(.ix(idx + args.count), location: location)
      let applied = placeAt(.apply(operatorExpr, args), from: from)
      return outerShift == 0 ? applied : try shiftAt(outerShift, 0, applied)
    case .cons(let expression, let rest):
      if idx == 1 {
        let expr = expression
        let shifted = outerShift == 0 ? expr : try shiftAt(outerShift, 0, expr)
        return placeAt(shifted.kind, from: from)
      }
      idx -= 1
      current = rest
    case .bump(let amount, let rest):
      if idx <= amount { return makeShiftedIx(idx + outerShift, from: from) }
      idx -= amount
      outerShift += amount
      current = rest
    case .table(let table):
      if idx > table.inLen {
        return makeShiftedIx(idx + table.tailDelta + outerShift, from: from)
      }
      let slot = table.inLen - idx
      let pos = table.outPos[slot]
      if pos >= 0 { return makeShiftedIx(table.outLen - pos + outerShift, from: from) }
      let core: ExprKind
      if let cached = table.exprs[slot] {
        core = cached
      } else {
        let raw = table.rawExprs![slot]!
        let slotOutLen = ~pos
        let computed: ExprKind
        if slotOutLen == slot {
          computed = raw.kind
        } else {
          let prefix = TableSubstitution(
            inLen: slot, outLen: slotOutLen, outPos: table.outPos, exprs: table.exprs,
            rawExprs: table.rawExprs, tailDelta: slotOutLen - slot, isIdentity: false)
          computed = try substituteExprAt(.table(prefix), 0, raw).kind
        }
        table.exprs[slot] = computed
        core = computed
      }
      let totalShift = table.outLen - ~pos + outerShift
      if totalShift == 0 { return placeAt(core, from: from) }
      return placeAt(try shiftAt(totalShift, 0, Expr(core)).kind, from: from)
    case .compose(let outer, let inner):
      if case .shift(let amount) = outer {
        outerShift += amount
        current = inner
        continue
      }
      let innerValue = try applyIndexAt(inner, 0, idx, from)
      let applied = try substituteExprAt(outer, 0, innerValue)
      return outerShift == 0 ? applied : try shiftAt(outerShift, 0, applied)
    }
  }
}

private enum Traversal {
  case shifting(Int)
  case substituting(Substitution)

  func index(_ cutoff: Int, _ index: Int, _ from: Expr) throws -> Expr {
    switch self {
    case .shifting(let amount):
      if index <= cutoff || amount == 0 { return from }
      return makeShiftedIx(index + amount, from: from)
    case .substituting(let substitution):
      return try applyIndexAt(substitution, cutoff, index, from)
    }
  }
}

private func shiftAt(_ amount: Int, _ cutoff: Int, _ expression: Expr) throws -> Expr {
  try transformExpr(.shifting(amount), cutoff, expression)
}

private func shiftExprsAt(_ amount: Int, _ cutoff: Int, _ expressions: [Expr]) throws -> [Expr] {
  try transformExprList(.shifting(amount), cutoff, expressions) ?? expressions
}

private func shiftBoundDomains(_ amount: Int, _ cutoff: Int, _ bounds: [ObligationBound]) throws
  -> [ObligationBound]
{
  try transformBoundDomains(.shifting(amount), cutoff, bounds) ?? bounds
}

private func transformSelector(
  _ mode: Traversal, _ cutoff: Int, _ selector: ObligationSelector
) throws -> ObligationSelector {
  switch selector {
  case .instance(let args):
    guard let mapped = try transformExprList(mode, cutoff, args) else { return selector }
    return .instance(mapped)
  case .label(let label, let args):
    guard let mapped = try transformExprList(mode, cutoff, args) else { return selector }
    return .label(label, mapped)
  default:
    return selector
  }
}

private func selectorArgsEqual(_ left: ObligationSelector, _ right: ObligationSelector) -> Bool {
  switch (left, right) {
  case (.instance(let l), .instance(let r)), (.label(_, let l), .label(_, let r)):
    return l.count == r.count && zip(l, r).allSatisfy { $0 === $1 }
  case (.down, .down), (.left, .left), (.right, .right), (.at, .at): return true
  case (.number(let l), .number(let r)): return l == r
  case (.label(let l, _), .label(let r, _)): return l == r
  default: return false
  }
}

private func transformExceptSpecs(
  _ mode: Traversal, _ cutoff: Int, _ specs: [ExceptSpec]
) throws -> [ExceptSpec]? {
  var result: [ExceptSpec]?
  for index in specs.indices {
    let spec = specs[index]
    let mappedValue = try transformExpr(mode, cutoff, spec.value)
    var mappedTrail: [ExceptPoint]?
    for pointIndex in spec.trail.indices {
      if case .apply(let expression) = spec.trail[pointIndex] {
        let mapped = try transformExpr(mode, cutoff, expression)
        if mapped !== expression {
          if mappedTrail == nil { mappedTrail = spec.trail }
          mappedTrail?[pointIndex] = .apply(mapped)
        }
      }
    }
    if mappedValue !== spec.value || mappedTrail != nil {
      if result == nil { result = specs }
      result?[index] = ExceptSpec(trail: mappedTrail ?? spec.trail, value: mappedValue)
    }
  }
  return result
}

private func transformFields(
  _ mode: Traversal, _ cutoff: Int, _ fields: [ObligationField]
) throws -> [ObligationField]? {
  var result: [ObligationField]?
  for index in fields.indices {
    let field = fields[index]
    let value = try transformExpr(mode, cutoff, field.value)
    if value !== field.value {
      if result == nil { result = fields }
      result?[index] = ObligationField(name: field.name, value: value)
    }
  }
  return result
}

private func transformExprList(
  _ mode: Traversal, _ cutoff: Int, _ expressions: [Expr]
) throws -> [Expr]? {
  var result: [Expr]?
  for index in expressions.indices {
    let mapped = try transformExpr(mode, cutoff, expressions[index])
    if mapped !== expressions[index] {
      if result == nil { result = expressions }
      result?[index] = mapped
    }
  }
  return result
}

private func transformBoundDomains(
  _ mode: Traversal, _ cutoff: Int, _ bounds: [ObligationBound]
) throws -> [ObligationBound]? {
  var result: [ObligationBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    guard case .domain(let domain) = bound.domain else { continue }
    let expression = try transformExpr(mode, cutoff, domain)
    if expression !== domain {
      if result == nil { result = bounds }
      result?[index].domain = .domain(expression)
    }
  }
  return result
}

private func transformDefnAt(
  _ mode: Traversal, _ cutoff: Int, _ definition: Defn
) throws -> Defn? {
  switch definition.kind {
  case .recursive:
    return nil
  case .operator(let name, let body, let bind):
    let mapped = try transformExpr(mode, cutoff, body)
    if mapped === body { return nil }
    return Defn(
      kind: .operator(name, mapped, bind), location: definition.location)
  case .bpragma(let name, let body, let methods):
    let mapped = try transformExpr(mode, cutoff, body)
    if mapped === body { return nil }
    return Defn(
      kind: .bpragma(name, mapped, methods), location: definition.location)
  case .instance(let name, let instance):
    let innerCutoff = cutoff + instance.args.count
    var mappedSubs: [InstanceSubstitution]?
    for index in instance.substitutions.indices {
      let entry = instance.substitutions[index]
      let expression = try transformExpr(mode, innerCutoff, entry.expression)
      if expression !== entry.expression {
        if mappedSubs == nil { mappedSubs = instance.substitutions }
        mappedSubs?[index] = InstanceSubstitution(
          name: entry.name, expression: expression, location: entry.location)
      }
    }
    guard let mappedSubs else { return nil }
    let updated = InstanceDefinition(
      args: instance.args, module: instance.module, substitutions: mappedSubs,
      location: instance.location, instanceLocation: instance.instanceLocation)
    return Defn(kind: .instance(name, updated), location: definition.location)
  }
}

private func transformHypAt(_ mode: Traversal, _ cutoff: Int, _ hyp: Hyp) throws -> Hyp? {
  switch hyp.kind {
  case .fresh(let name, let shape, let level, let domain, let domainVisibility):
    guard let domain else { return nil }
    let mapped = try transformExpr(mode, cutoff, domain)
    if mapped === domain { return nil }
    return Hyp(
      kind: .fresh(
        name: name, shape: shape, level: level, domain: mapped,
        domainVisibility: domainVisibility),
      location: hyp.location)
  case .flex:
    return nil
  case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
    guard let mapped = try transformDefnAt(mode, cutoff, definition) else { return nil }
    return Hyp(
      kind: .defn(
        definition: mapped, whereDefined: whereDefined, visibility: visibility,
        isLocal: isLocal, isConstnessUnset: isConstnessUnset),
      location: hyp.location)
  case .fact(let expression, let visibility, let time, let useLocation):
    let mapped = try transformExpr(mode, cutoff, expression)
    if mapped === expression { return nil }
    return Hyp(
      kind: .fact(
        expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
      location: hyp.location)
  }
}

private func transformSequentAt(_ mode: Traversal, _ cutoff: Int, _ sequent: Sequent) throws
  -> Sequent?
{
  var mappedContext: [Hyp]?
  for index in sequent.context.indices {
    let mapped = try transformHypAt(mode, cutoff + index, sequent.context[index])
    if let mapped {
      if mappedContext == nil { mappedContext = sequent.context }
      mappedContext?[index] = mapped
    }
  }
  let active = try transformExpr(mode, cutoff + sequent.context.count, sequent.active)
  if mappedContext == nil && active === sequent.active { return nil }
  return Sequent(context: mappedContext ?? sequent.context, active: active)
}

func normalizeApply(_ operatorExpr: Expr, _ args: [Expr]) throws -> ExprKind {
  if case .lambda(let params, let body) = operatorExpr.kind {
    if params.count != args.count { throw TlaProofError("Arity mismatch") }
    return try substituteExpr(consAll(args, shift(0)), body).kind
  }
  if case .apply(let innerOperator, let innerArgs) = operatorExpr.kind {
    return .apply(innerOperator, innerArgs + args)
  }
  return args.isEmpty ? operatorExpr.kind : .apply(operatorExpr, args)
}

private func makeApplyNormalized(
  _ mode: Traversal, _ cutoff: Int, _ expression: Expr, _ operatorExpr: Expr, _ args: [Expr]
) throws -> Expr {
  if !isLambdaOrApply(operatorExpr) && !args.isEmpty {
    return Expr(.apply(operatorExpr, args), location: expression.location, isAtomic: expression.isAtomic)
  }
  return placeAt(try normalizeApply(operatorExpr, args), from: expression)
}

private func isLambdaOrApply(_ expression: Expr) -> Bool {
  switch expression.kind {
  case .lambda, .apply: return true
  default: return false
  }
}

private func transformExpr(_ mode: Traversal, _ cutoff: Int, _ expression: Expr) throws -> Expr {
  switch expression.kind {
  case .internal, .opaque, .string, .num, .at:
    return expression
  case .ix(let index):
    return try mode.index(cutoff, index, expression)
  case .apply(let operatorExpr, let args):
    let mappedOperator = try transformExpr(mode, cutoff, operatorExpr)
    let mappedArgs = try transformExprList(mode, cutoff, args) ?? args
    if !isLambdaOrApply(mappedOperator) && !mappedArgs.isEmpty {
      if mappedOperator === operatorExpr
        && mappedArgs.elementsEqual(args, by: { $0 === $1 })
      {
        return expression
      }
      return Expr(
        .apply(mappedOperator, mappedArgs), location: expression.location,
        isAtomic: expression.isAtomic)
    }
    return try makeApplyNormalized(mode, cutoff, expression, mappedOperator, mappedArgs)
  case .bang(let inner, let selectors):
    let mappedInner = try transformExpr(mode, cutoff, inner)
    var mappedSelectors: [ObligationSelector]?
    for index in selectors.indices {
      let mapped = try transformSelector(mode, cutoff, selectors[index])
      if !selectorArgsEqual(mapped, selectors[index]) {
        if mappedSelectors == nil { mappedSelectors = selectors }
        mappedSelectors?[index] = mapped
      }
    }
    if mappedInner === inner && mappedSelectors == nil { return expression }
    return Expr(
      .bang(mappedInner, mappedSelectors ?? selectors), location: expression.location,
      isAtomic: expression.isAtomic)
  case .lambda(let params, let body):
    let mapped = try transformExpr(mode, cutoff + params.count, body)
    if mapped === body { return expression }
    return Expr(
      .lambda(params, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .letExpr(let definitions, let body):
    var mappedDefs: [Defn]?
    for index in definitions.indices {
      if let mapped = try transformDefnAt(mode, cutoff + index, definitions[index]) {
        if mappedDefs == nil { mappedDefs = definitions }
        mappedDefs?[index] = mapped
      }
    }
    let mappedBody = try transformExpr(mode, cutoff + definitions.count, body)
    if mappedDefs == nil && mappedBody === body { return expression }
    return Expr(
      .letExpr(mappedDefs ?? definitions, mappedBody), location: expression.location,
      isAtomic: expression.isAtomic)
  case .sequent(let sequent):
    guard let mapped = try transformSequentAt(mode, cutoff, sequent) else { return expression }
    return Expr(.sequent(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .with(let inner, let method):
    let mapped = try transformExpr(mode, cutoff, inner)
    if mapped === inner { return expression }
    return Expr(.with(mapped, method), location: expression.location, isAtomic: expression.isAtomic)
  case .dot(let inner, let field):
    let mapped = try transformExpr(mode, cutoff, inner)
    if mapped === inner { return expression }
    return Expr(.dot(mapped, field), location: expression.location, isAtomic: expression.isAtomic)
  case .parens(let inner, let form):
    let mapped = try transformExpr(mode, cutoff, inner)
    if mapped === inner { return expression }
    return Expr(
      .parens(mapped, form), location: expression.location, isAtomic: expression.isAtomic)
  case .ifExpr(let condition, let consequent, let alternative):
    let mappedCondition = try transformExpr(mode, cutoff, condition)
    let mappedConsequent = try transformExpr(mode, cutoff, consequent)
    let mappedAlternative = try transformExpr(mode, cutoff, alternative)
    if mappedCondition === condition && mappedConsequent === consequent
      && mappedAlternative === alternative
    {
      return expression
    }
    return Expr(
      .ifExpr(mappedCondition, mappedConsequent, mappedAlternative),
      location: expression.location, isAtomic: expression.isAtomic)
  case .list(let bullet, let items):
    guard let mapped = try transformExprList(mode, cutoff, items) else { return expression }
    return Expr(.list(bullet, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = try transformBoundDomains(mode, cutoff, bounds)
    let activeBounds = mappedBounds ?? bounds
    let mappedBody = try transformExpr(mode, cutoff + bounds.count, body)
    if mappedBounds == nil && mappedBody === body { return expression }
    return Expr(
      .quant(quantifier, activeBounds, mappedBody), location: expression.location,
      isAtomic: expression.isAtomic)
  case .fcn(let bounds, let body):
    let mappedBounds = try transformBoundDomains(mode, cutoff, bounds)
    let activeBounds = mappedBounds ?? bounds
    let mappedBody = try transformExpr(mode, cutoff + bounds.count, body)
    if mappedBounds == nil && mappedBody === body { return expression }
    return Expr(
      .fcn(activeBounds, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .tquant(let quantifier, let names, let body):
    let mapped = try transformExpr(mode, cutoff + names.count, body)
    if mapped === body { return expression }
    return Expr(
      .tquant(quantifier, names, mapped), location: expression.location,
      isAtomic: expression.isAtomic)
  case .choose(let name, let domain, let body):
    var mappedDomain: Expr?
    var domainChanged = false
    if let domain {
      let mapped = try transformExpr(mode, cutoff, domain)
      mappedDomain = mapped
      domainChanged = mapped !== domain
    }
    let mappedBody = try transformExpr(mode, cutoff + 1, body)
    if !domainChanged && mappedBody === body { return expression }
    return Expr(
      .choose(name, mappedDomain, mappedBody), location: expression.location,
      isAtomic: expression.isAtomic)
  case .setSt(let name, let domain, let body):
    let mappedDomain = try transformExpr(mode, cutoff, domain)
    let mappedBody = try transformExpr(mode, cutoff + 1, body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return Expr(
      .setSt(name, mappedDomain, mappedBody), location: expression.location,
      isAtomic: expression.isAtomic)
  case .setOf(let element, let bounds):
    let mappedBounds = try transformBoundDomains(mode, cutoff, bounds)
    let activeBounds = mappedBounds ?? bounds
    let mappedElement = try transformExpr(mode, cutoff + bounds.count, element)
    if mappedBounds == nil && mappedElement === element { return expression }
    return Expr(
      .setOf(mappedElement, activeBounds), location: expression.location,
      isAtomic: expression.isAtomic)
  case .setEnum(let elements):
    guard let mapped = try transformExprList(mode, cutoff, elements) else { return expression }
    return Expr(
      .setEnum(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .tuple(let elements):
    guard let mapped = try transformExprList(mode, cutoff, elements) else { return expression }
    return Expr(.tuple(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .arrow(let domain, let range):
    let mappedDomain = try transformExpr(mode, cutoff, domain)
    let mappedRange = try transformExpr(mode, cutoff, range)
    if mappedDomain === domain && mappedRange === range { return expression }
    return Expr(
      .arrow(mappedDomain, mappedRange), location: expression.location,
      isAtomic: expression.isAtomic)
  case .fcnApp(let function, let args):
    let mappedFunction = try transformExpr(mode, cutoff, function)
    let mappedArgs = try transformExprList(mode, cutoff, args) ?? args
    if mappedFunction === function && mappedArgs.elementsEqual(args, by: { $0 === $1 }) {
      return expression
    }
    return Expr(
      .fcnApp(mappedFunction, mappedArgs), location: expression.location,
      isAtomic: expression.isAtomic)
  case .product(let factors):
    guard let mapped = try transformExprList(mode, cutoff, factors) else { return expression }
    return Expr(.product(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .rect(let fields):
    guard let mapped = try transformFields(mode, cutoff, fields) else { return expression }
    return Expr(.rect(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .record(let fields):
    guard let mapped = try transformFields(mode, cutoff, fields) else { return expression }
    return Expr(.record(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .except(let function, let specs):
    let mappedFunction = try transformExpr(mode, cutoff, function)
    let mappedSpecs = try transformExceptSpecs(mode, cutoff, specs)
    if mappedFunction === function && mappedSpecs == nil { return expression }
    return Expr(
      .except(mappedFunction, mappedSpecs ?? specs), location: expression.location,
      isAtomic: expression.isAtomic)
  case .sub(let modal, let action, let subscriptExpr):
    let mappedAction = try transformExpr(mode, cutoff, action)
    let mappedSubscript = try transformExpr(mode, cutoff, subscriptExpr)
    if mappedAction === action && mappedSubscript === subscriptExpr { return expression }
    return Expr(
      .sub(modal, mappedAction, mappedSubscript), location: expression.location,
      isAtomic: expression.isAtomic)
  case .tsub(let modal, let action, let subscriptExpr):
    let mappedAction = try transformExpr(mode, cutoff, action)
    let mappedSubscript = try transformExpr(mode, cutoff, subscriptExpr)
    if mappedAction === action && mappedSubscript === subscriptExpr { return expression }
    return Expr(
      .tsub(modal, mappedAction, mappedSubscript), location: expression.location,
      isAtomic: expression.isAtomic)
  case .fair(let fairness, let subscriptExpr, let action):
    let mappedAction = try transformExpr(mode, cutoff, action)
    let mappedSubscript = try transformExpr(mode, cutoff, subscriptExpr)
    if mappedAction === action && mappedSubscript === subscriptExpr { return expression }
    return Expr(
      .fair(fairness, mappedSubscript, mappedAction), location: expression.location,
      isAtomic: expression.isAtomic)
  case .caseExpr(let arms, let other):
    var mappedArms: [(condition: Expr, body: Expr)]?
    for index in arms.indices {
      let arm = arms[index]
      let condition = try transformExpr(mode, cutoff, arm.condition)
      let body = try transformExpr(mode, cutoff, arm.body)
      if condition !== arm.condition || body !== arm.body {
        if mappedArms == nil { mappedArms = arms }
        mappedArms?[index] = (condition: condition, body: body)
      }
    }
    var mappedOther: Expr?
    if let other { mappedOther = try transformExpr(mode, cutoff, other) }
    if mappedArms == nil && mappedOther === other { return expression }
    return Expr(
      .caseExpr(mappedArms ?? arms, mappedOther), location: expression.location,
      isAtomic: expression.isAtomic)
  }
}

private func substituteExprsAt(
  _ substitution: Substitution, _ cutoff: Int, _ expressions: [Expr]
) throws -> [Expr] {
  try transformExprList(.substituting(substitution), cutoff, expressions) ?? expressions
}

private func substituteExprAt(
  _ substitution: Substitution, _ cutoff: Int, _ expression: Expr
) throws -> Expr {
  try transformExpr(.substituting(substitution), cutoff, expression)
}

private func substituteBoundDomains(
  _ substitution: Substitution, _ cutoff: Int, _ bounds: [ObligationBound]
) throws -> [ObligationBound] {
  try transformBoundDomains(.substituting(substitution), cutoff, bounds) ?? bounds
}

private func substituteDefnAt(
  _ substitution: Substitution, _ cutoff: Int, _ definition: Defn
) throws -> Defn {
  try transformDefnAt(.substituting(substitution), cutoff, definition) ?? definition
}

private func substituteHypAt(
  _ substitution: Substitution, _ cutoff: Int, _ hyp: Hyp
) throws -> Hyp {
  try transformHypAt(.substituting(substitution), cutoff, hyp) ?? hyp
}

private func substituteSequentAt(
  _ substitution: Substitution, _ cutoff: Int, _ sequent: Sequent
) throws -> Sequent {
  try transformSequentAt(.substituting(substitution), cutoff, sequent) ?? sequent
}

private func shiftDefnAt(_ amount: Int, _ cutoff: Int, _ definition: Defn) throws -> Defn {
  try transformDefnAt(.shifting(amount), cutoff, definition) ?? definition
}

private func shiftHypAt(_ amount: Int, _ cutoff: Int, _ hyp: Hyp) throws -> Hyp {
  try transformHypAt(.shifting(amount), cutoff, hyp) ?? hyp
}

private func shiftSequentAt(_ amount: Int, _ cutoff: Int, _ sequent: Sequent) throws -> Sequent {
  try transformSequentAt(.shifting(amount), cutoff, sequent) ?? sequent
}

func substituteExprs(_ substitution: Substitution, _ expressions: [Expr]) throws -> [Expr] {
  if case .table(let table) = substitution, table.isIdentity { return expressions }
  if case .shift(let amount) = substitution {
    return amount == 0 ? expressions : try shiftExprsAt(amount, 0, expressions)
  }
  if case .bump(let amount, let rest) = substitution, case .shift(let restAmount) = rest {
    return restAmount == 0 ? expressions : try shiftExprsAt(restAmount, amount, expressions)
  }
  return try substituteExprsAt(substitution, 0, expressions)
}

func substituteBounds(
  _ substitution: Substitution, _ bounds: [ObligationBound]
) throws -> (Substitution, [ObligationBound]) {
  let bumped = bumpBy(bounds.count, substitution)
  if case .shift(let amount) = substitution {
    return (
      bumped, amount == 0 ? bounds : try shiftBoundDomains(amount, 0, bounds)
    )
  }
  if case .bump(let amount, let rest) = substitution, case .shift(let restAmount) = rest {
    return (
      bumped, restAmount == 0 ? bounds : try shiftBoundDomains(restAmount, amount, bounds)
    )
  }
  return (bumped, try substituteBoundDomains(substitution, 0, bounds))
}

func substituteDefn(_ substitution: Substitution, _ definition: Defn) throws -> Defn {
  isIdentitySubstitution(substitution) ? definition : try substituteDefnAt(substitution, 0, definition)
}

func substituteHyp(_ substitution: Substitution, _ hyp: Hyp) throws -> Hyp {
  if case .table(let table) = substitution, table.isIdentity { return hyp }
  if case .shift(let amount) = substitution {
    return amount == 0 ? hyp : try shiftHypAt(amount, 0, hyp)
  }
  if case .bump(let amount, let rest) = substitution, case .shift(let restAmount) = rest {
    return restAmount == 0 ? hyp : try shiftHypAt(restAmount, amount, hyp)
  }
  return try substituteHypAt(substitution, 0, hyp)
}

func substituteSequent(_ substitution: Substitution, _ sequent: Sequent) throws -> Sequent {
  if case .table(let table) = substitution, table.isIdentity { return sequent }
  if case .shift(let amount) = substitution {
    return amount == 0 ? sequent : try shiftSequentAt(amount, 0, sequent)
  }
  if case .bump(let amount, let rest) = substitution, case .shift(let restAmount) = rest {
    return restAmount == 0 ? sequent : try shiftSequentAt(restAmount, amount, sequent)
  }
  return try substituteSequentAt(substitution, 0, sequent)
}

func substituteExpr(_ substitution: Substitution, _ expression: Expr) throws -> Expr {
  if case .table(let table) = substitution, table.isIdentity { return expression }
  if case .shift(let amount) = substitution {
    return amount == 0 ? expression : try shiftAt(amount, 0, expression)
  }
  if case .bump(let amount, let rest) = substitution, case .shift(let restAmount) = rest {
    return restAmount == 0 ? expression : try shiftAt(restAmount, amount, expression)
  }
  return try substituteExprAt(substitution, 0, expression)
}

func shiftExpr(_ amount: Int, _ expression: Expr) throws -> Expr {
  amount == 0 ? expression : try shiftAt(amount, 0, expression)
}
