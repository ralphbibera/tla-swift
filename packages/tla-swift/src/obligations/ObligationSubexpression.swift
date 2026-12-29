/// tla-ts src/obligations/subexpression.ts
import Foundation

private struct Resolution {
  var params: [ProofParam]
  var definitions: [Defn]
  var expression: Expr
}

private struct LabelMatch {
  var context: [Hyp]
  var expression: Expr
  var indices: [ProofLabelIndex]
}

nonisolated(unsafe) private let unresolved = Expr(.opaque("$Bad"))

private func isUnresolved(_ expression: Expr) -> Bool {
  if case .opaque(let name) = expression.core { return name == "$Bad" }
  return false
}

private func stripParensAndAtomic(_ expression: Expr) throws -> Expr {
  let mapped: Expr
  if case .parens(let inner, _) = expression.core {
    mapped = try stripParensAndAtomic(inner)
  } else {
    mapped = try mapChildren(expression, stripParensAndAtomic)
  }
  if !mapped.isAtomic { return mapped }
  var props = mapped.props
  props.isAtomic = false
  return Expr(mapped.core, props)
}

private func stripParens(_ expression: Expr) throws -> Expr {
  if case .letIn(let definitions, let body) = expression.core {
    return placeAt(.letIn(definitions: definitions, body: try stripParens(body)), body.props)
  }
  if case .parens(let inner, _) = expression.core {
    return try stripParens(inner)
  }
  return try mapChildren(expression, stripParens)
}

private func hasNegativeIndex(_ expression: Expr) -> Bool {
  if case .ix(let index) = expression.core { return index <= 0 }
  return getChildren(expression).contains(where: hasNegativeIndex)
}

private func findLabel(_ expression: Expr, _ label: String, _ context: [Hyp]) -> LabelMatch? {
  func search(_ inner: Expr, _ innerContext: [Hyp]? = nil) -> LabelMatch? {
    findLabel(inner, label, innerContext ?? context)
  }
  func searchBounds(_ bounds: [ProofBound], _ body: Expr) -> LabelMatch? {
    for bound in bounds {
      if case .domain(let expression) = bound.domain, let found = search(expression) {
        return found
      }
    }
    return search(body, context + bounds.map(getBoundFresh))
  }
  switch expression.core {
  case .parens(let inner, let form):
    guard case .xlabel(let formLabel, let indices) = form else {
      return search(inner)
    }
    if formLabel == label {
      return LabelMatch(
        context: context, expression: inner,
        indices: indices)
    }
    return nil
  case .lambda(let params, let body):
    return search(body, context + params.map(getParamFresh))
  case .letIn(let definitions, let body):
    var inner = context
    for definition in definitions {
      switch definition.core {
      case .operator(_, let body, _), .bpragma(_, let body, _):
        if let found = search(body, inner) { return found }
      default: break
      }
      inner.append(
        Hyp(
          .defn(
            DefnHyp(
              definition: definition, whereDefined: .builtin, visibility: .visible, isLocal: true)))
      )
    }
    return search(body, inner)
  case .quant(_, let bounds, let body):
    return searchBounds(bounds, body)
  case .fcn(let bounds, let body):
    return searchBounds(bounds, body)
  case .setOf(let element, let bounds):
    return searchBounds(bounds, element)
  case .tquant(_, let names, let body):
    return search(body, context + names.map { Hyp(.flex(name: $0)) })
  case .choose(let name, let domain, let body):
    if let domain, let found = search(domain) { return found }
    return search(body, context + [getFresh(name, .constant)])
  case .setSt(let name, let domain, let body):
    if let found = search(domain) { return found }
    return search(body, context + [getFresh(name, .constant)])
  case .sequent(let sequent):
    var inner = context
    for hyp in sequent.context {
      guard case .fact(let fact) = hyp.core else { return nil }
      if let found = search(fact.expression, inner) { return found }
      inner.append(hyp)
    }
    return search(sequent.active, inner)
  default:
    for child in getChildren(expression) {
      if let found = search(child) { return found }
    }
    return nil
  }
}

private func getReversal(_ count: Int, _ paramCount: Int) -> ObligationSubstitution {
  consAll(
    (0..<count).map { Expr(.ix($0 + 1)) },
    shift(count + paramCount))
}

private func getIndices(_ count: Int) -> [Expr] {
  (0..<count).map { Expr(.ix(count - $0)) }
}

private func warnArity(_ onWarning: Warn, _ location: Locus?, _ message: String) {
  onWarning(getErrorNote(location, message))
  // tlapm's Errors.set takes the message from Printf, which keeps the @ of Format's @\n.
  var units = Array(message.utf16)
  if let first = units.firstIndex(of: 10) { units.insert(64, at: first) }
  let marker = String(decoding: units, as: UTF16.self)
  onWarning(getErrorSetting(location, marker))
}

private func instantiate(_ onWarning: Warn, _ expression: Expr, _ args: [Expr]) throws -> Expr {
  switch expression.core {
  case .quant(_, let bounds, let body), .fcn(let bounds, let body), .setOf(let body, let bounds):
    if bounds.count != args.count {
      let expected = bounds.count
      let message =
        "Arity mismatch in subexpression instance.\nExpected \(expected) argument\(expected == 1 ? "" : "s"), but found\(args.count < expected ? " only" : "") \(args.count)."
      warnArity(onWarning, expression.location, message)
      throw TlaProofError(message, failure: "Expr.Deref.deref_inst")
    }
    return try substituteExpr(consAll(args, shift(0)), body)
  case .tquant(let quantifier, let names, let body):
    return try instantiate(
      onWarning,
      placeAt(
        .quant(
          quantifier,
          bounds: names.map {
            ProofBound(name: $0, level: .state, domain: .noDomain, location: nil)
          }, body: body),
        expression.props),
      args)
  case .lambda(let params, let body):
    return try instantiate(
      onWarning,
      placeAt(
        .quant(
          .forall,
          bounds: params.map {
            ProofBound(name: $0.name, level: .unknown, domain: .noDomain, location: nil)
          }, body: body),
        expression.props),
      args)
  case .setSt(_, _, let body), .choose(_, _, let body):
    if args.count != 1 {
      let message =
        "Arity mismatch in subexpression instance.\nExpected 1 argument, but found \(args.count)."
      warnArity(onWarning, expression.location, message)
      throw TlaProofError(message, failure: "Expr.Deref.deref_inst")
    }
    return try substituteExpr(consAll(args, shift(0)), body)
  default:
    try warnError(onWarning, expression.location, "Cannot instantiate non-binding expression")
    throw TlaProofError(
      "Cannot instantiate non-binding expression", failure: "Expr.Deref.deref_inst")
  }
}

private func abstract(_ onWarning: Warn, _ definitionCount: Int, _ expression: Expr) throws -> (
  [ProofParam], Expr
) {
  let params: [ProofParam]
  switch expression.core {
  case .quant(_, let bounds, _):
    params = bounds.map { ProofParam(name: $0.name, shape: 0, location: nil) }
  case .fcn(let bounds, _):
    params = bounds.map { ProofParam(name: $0.name, shape: 0, location: nil) }
  case .setOf(_, let bounds):
    params = bounds.map { ProofParam(name: $0.name, shape: 0, location: nil) }
  case .tquant(_, let names, _):
    params = names.map { ProofParam(name: $0, shape: 0, location: nil) }
  case .lambda(let lambdaParams, _):
    params = lambdaParams
  case .setSt(let name, _, _), .choose(let name, _, _):
    params = [ProofParam(name: name, shape: 0, location: nil)]
  default:
    try warnError(
      onWarning, expression.location,
      "Cannot abstract over bound variables in a non-binding expression")
    throw TlaProofError(
      "Cannot abstract over bound variables in a non-binding expression",
      failure: "Expr.Deref.deref_at")
  }
  let shifted = try substituteExpr(getReversal(definitionCount, params.count), expression)
  return (params, try instantiate(onWarning, shifted, getIndices(params.count)))
}

private func getNumbered(
  _ onWarning: Warn, _ expression: Expr, _ position: Int, _ origin: Expr, _ message: String
) throws -> ([Defn], Expr) {
  func checkAtMost(_ count: Int) throws {
    if position <= count { return }
    try warnError(onWarning, origin.location, message)
    throw TlaProofError(message, failure: "Expr.Deref.deref_num")
  }
  func pick(_ items: [Expr]) throws -> Expr {
    try checkAtMost(items.count)
    let index = position &- 1
    guard items.indices.contains(index) else { throw TlapmBugError() }
    return items[index]
  }
  if case .with(let inner, _) = expression.core {
    return try getNumbered(onWarning, inner, position, origin, message)
  }
  let result: Expr
  switch expression.core {
  case .sequent(let sequent):
    try checkAtMost(sequent.context.count + 1)
    let index = position &- 1
    let hyp = sequent.context.indices.contains(index) ? sequent.context[index] : nil
    let factExpression: Expr
    if let hyp {
      if case .fact(let fact) = hyp.core {
        factExpression = fact.expression
      } else {
        let hypMessage = "subexpression reference does not resolve to an expression"
        try warnError(onWarning, expression.location, hypMessage)
        throw TlaProofError(hypMessage, failure: "Expr.Deref.deref_num")
      }
    } else {
      factExpression = sequent.active
    }
    let shifted = try substituteExpr(shift(0 &- index), factExpression)
    if hasNegativeIndex(shifted) {
      onWarning(
        getErrorNote(
          expression.location,
          "subexpression of ASSUME/PROVE uses identifiers declared therein\nTlapm does not handle yet such subexpression namings."
        ))
      let innerMessage =
        "Subexpression of ASSUME/PROVE uses identifiers declared therein\n\nTlapm does not handle yet such subexpression namings."
      onWarning(getErrorSetting(expression.location, innerMessage))
      throw TlaProofError(innerMessage, failure: "Expr.Deref.deref_num")
    }
    result = shifted
  case .apply(_, let args):
    result = try pick(args)
  case .ifThenElse(let condition, let consequent, let alternative):
    result = try pick([condition, consequent, alternative])
  case .list(_, let items):
    result = try pick(items)
  case .setEnum(let elements), .tuple(let elements):
    result = try pick(elements)
  case .product(let factors):
    result = try pick(factors)
  case .letIn(_, let body):
    try checkAtMost(1)
    result = body
  case .quant(_, let bounds, _), .setOf(_, let bounds), .fcn(let bounds, _):
    result = try pick(
      bounds.compactMap { bound -> Expr? in
        if case .domain(let expr) = bound.domain { return expr }
        return nil
      })
  case .choose(_, let domain, _):
    guard let domain else {
      let emptyMessage = "Expression has no subexpressions"
      try warnError(onWarning, expression.location, emptyMessage)
      throw TlaProofError(emptyMessage, failure: "Expr.Deref.deref_num")
    }
    result = try pick([domain])
  case .setSt(_, let domain, _):
    result = try pick([domain])
  case .arrow(let domain, let range):
    result = try pick([domain, range])
  case .fcnApp(let function, let args):
    let argument = args.count == 1 ? args[0] : placeAt(.tuple(args), expression.props)
    result = try pick([function, argument])
  case .rect(let fields), .record(let fields):
    result = try pick(fields.map(\.value))
  case .dot(let inner, let field):
    result = try pick([inner, placeAt(.string(field), expression.props)])
  case .except(let function, let specs):
    result = try pick([function] + specs.map(\.value))
  case .sub(_, let action, let subscriptExpr), .tsub(_, let action, let subscriptExpr):
    result = try pick([action, subscriptExpr])
  case .fair(_, let subscriptExpr, let action):
    result = try pick([subscriptExpr, action])
  case .caseOf(let arms, let other):
    var items = arms.map { arm in
      placeAt(.tuple([arm.condition, arm.body]), arm.body.props)
    }
    if let other {
      items.append(
        placeAt(.tuple([unresolved, other]), other.props))
    }
    result = try pick(items)
  default:
    let emptyMessage = "Expression has no subexpressions"
    try warnError(onWarning, expression.location, emptyMessage)
    throw TlaProofError(emptyMessage, failure: "Expr.Deref.deref_num")
  }
  if isUnresolved(result) {
    let badMessage = "Cannot resolve subexpression reference !\(position)"
    try warnError(onWarning, expression.location, badMessage)
    throw TlaProofError(badMessage, failure: "Expr.Deref.deref_num")
  }
  if case .letIn(let definitions, _) = expression.core {
    return (definitions, result)
  }
  return ([], result)
}

private func permute(_ indices: [Int], _ args: [Expr]) throws -> [Expr] {
  let count = indices.count
  var current = indices
  for offset in stride(from: count - 1, through: 0, by: -1) {
    if current.contains(count - offset) { continue }
    current = current.map { index in index + offset < count ? index : index - 1 }
  }
  return try current.map {
    let index = count &- $0
    guard args.indices.contains(index) else { throw TlapmBugError() }
    return args[index]
  }
}

private func resolveLabel(
  _ onWarning: Warn, _ definitionCount: Int, _ expression: Expr, _ label: String,
  _ labelArgs: [Expr]
) throws -> Resolution {
  guard let found = findLabel(expression, label, []) else {
    onWarning(getErrorNote(expression.location, "Could not find label \(label)"))
    return Resolution(params: [], definitions: [], expression: unresolved)
  }
  let indices = found.indices
  if indices.count != labelArgs.count && !labelArgs.isEmpty {
    let plural = indices.count == 1 ? "" : "s"
    let message =
      "Expected \(indices.count) argument\(plural) for labelled reference !\(label), but found \(labelArgs.count)"
    try warnError(onWarning, found.expression.location, message)
    throw TlaProofError(message, failure: "Expr.Deref.deref_lsub")
  }
  let params =
    labelArgs.isEmpty
    ? indices.map { ProofParam(name: $0.name, shape: 0, location: nil) } : []
  let args = labelArgs.isEmpty ? getIndices(indices.count) : labelArgs
  var reified = found.expression
  for hyp in found.context.reversed() {
    switch hyp.core {
    case .defn(let defn):
      reified = placeAt(.letIn(definitions: [defn.definition], body: reified), reified.props)
    case .fresh(let fresh):
      let bound = ProofBound(name: fresh.name, level: .constant, domain: .noDomain, location: nil)
      reified = placeAt(.quant(.forall, bounds: [bound], body: reified), reified.props)
    default:
      reified = try substituteExpr(shift(-1), reified)
    }
  }
  let shifted = try substituteExpr(getReversal(definitionCount, params.count), reified)
  var definitions: [Defn] = []
  var body = shifted
  var remaining = try permute(indices.map(\.index), args)
  while !remaining.isEmpty {
    if case .letIn(let definitionList, let inner) = body.core, definitionList.count == 1 {
      definitions.append(definitionList[0])
      body = inner
      remaining = try remaining.map { try substituteExpr(shift(1), $0) }
      continue
    }
    guard case .quant(_, let bounds, let inner) = body.core, bounds.count == 1 else {
      throw TlapmBugError(
        "File \"src/expr/e_deref.ml\", line 477, characters 21-33: Assertion failed")
    }
    body = try substituteExpr(consSubstitution(remaining[0], shift(0)), inner)
    remaining.removeFirst()
  }
  return Resolution(params: params, definitions: definitions, expression: body)
}

private func resolveLetOperator(
  _ onWarning: Warn, _ definitionCount: Int, _ expression: Expr, _ label: String,
  _ args: [Expr]
) throws -> Resolution {
  guard case .letIn(let definitions, _) = expression.core else {
    let message = "not a LET expression"
    try warnError(onWarning, expression.location, message)
    throw TlaProofError(message, failure: "Expr.Deref.deref_letop")
  }
  guard
    let index = definitions.firstIndex(where: { definition in
      if case .operator(let name, _, _) = definition.core { return name == label }
      return false
    })
  else {
    let message = "no definition of operator \(label)"
    try warnError(onWarning, expression.location, message)
    throw TlaProofError(message, failure: "Expr.Deref.deref_letop")
  }
  let definition = definitions[index]
  guard case .operator(_, let body, _) = definition.core else {
    let message = "no definition of operator \(label)"
    try warnError(onWarning, expression.location, message)
    throw TlaProofError(message, failure: "Expr.Deref.deref_letop")
  }
  let labelled: Expr
  if case .lambda(let params, let lambdaBody) = body.core {
    let indices = params.enumerated().map { position, param in
      ProofLabelIndex(name: param.name, index: params.count - position)
    }
    let parens = placeAt(
      .parens(lambdaBody, form: .xlabel(label: label, indices: indices)), lambdaBody.props)
    labelled = body.with(.lambda(params: params, body: parens))
  } else {
    labelled = placeAt(.parens(body, form: .xlabel(label: label, indices: [])), body.props)
  }
  return try resolveLabel(
    onWarning, definitionCount,
    placeAt(.letIn(definitions: Array(definitions[..<index]), body: labelled), body.props),
    label, args)
}

private func resolveSelectors(
  _ onWarning: Warn, _ hyps: [Hyp], _ isLabel: Bool, _ state: Resolution,
  _ selectors: [ProofSelector]
) throws -> Expr {
  guard let selector = selectors.first else {
    let withDefinitions =
      state.definitions.isEmpty
      ? state.expression
      : placeAt(
        .letIn(definitions: state.definitions, body: state.expression), state.expression.props)
    let abstracted =
      state.params.isEmpty
      ? withDefinitions
      : placeAt(.lambda(params: state.params, body: withDefinitions), withDefinitions.props)
    let stripped = try stripParensAndAtomic(abstracted)
    var props = stripped.props
    props.isAtomic = true
    return Expr(stripped.core, props)
  }
  let rest = Array(selectors.dropFirst())
  if state.expression.isAtomic {
    try warnError(onWarning, state.expression.location, "Expression has no subexpressions")
    return unresolved
  }
  let expression = isLabel ? state.expression : try stripParens(state.expression)
  let count = state.definitions.count
  var next: Resolution
  var nextRest = rest
  var nextIsLabel = false
  func resolveNumbered(_ position: Int, _ message: String) throws -> Resolution {
    let (definitions, inner) = try getNumbered(
      onWarning, expression, position, state.expression, message)
    return Resolution(params: [], definitions: definitions, expression: inner)
  }
  switch selector {
  case .down:
    if case .letIn = expression.core, let label = rest.first,
      case .label(let labelName, let labelArgs) = label, isLabel
    {
      let resolution = try resolveLetOperator(
        onWarning, count, expression, labelName, labelArgs)
      next = resolution
      nextRest = Array(rest.dropFirst())
      nextIsLabel = true
    } else if isLabel {
      next = Resolution(params: [], definitions: [], expression: expression)
      nextIsLabel = false
    } else {
      onWarning(getErrorSetting(expression.location, "!: is forbidden for this expression.\n"))
      let scope =
        hyps
        + state.definitions.map {
          Hyp(
            .defn(
              DefnHyp(
                definition: $0, whereDefined: .user, visibility: .visible, isLocal: true)))
        }
      onWarning(
        getErrorNote(
          expression.location,
          "!: is forbidden for this expression:\n\(renderDoc(try printExpression(scope, expression)))"
        ))
      throw TlaProofError("!: is forbidden for this expression.\n", failure: "Expr.Deref.deref: !:")
    }
  case .number(let value):
    next = try resolveNumbered(value, "Cannot resolve !\(value)")
  case .left:
    next = try resolveNumbered(1, "Cannot resolve !<<")
  case .right:
    next = try resolveNumbered(2, "Cannot resolve !>>")
  case .instance(let args):
    next = Resolution(
      params: [], definitions: [],
      expression: try instantiate(onWarning, expression, args))
  case .label(let label, let args):
    let resolution: Resolution
    if case .letIn = expression.core, !isLabel {
      resolution = try resolveLetOperator(onWarning, count, expression, label, args)
    } else {
      resolution = try resolveLabel(onWarning, count, expression, label, args)
    }
    next = resolution
    nextIsLabel = true
  case .at:
    let (params, inner) = try abstract(onWarning, count, expression)
    next = Resolution(params: params, definitions: [], expression: inner)
  }
  let mappedRest = try nextRest.map { item in
    try mapSelectorArgs(item) { try substituteExpr(shift(next.definitions.count), $0) }
  }
  return try resolveSelectors(
    onWarning, hyps, nextIsLabel,
    Resolution(
      params: state.params + next.params,
      definitions: state.definitions + next.definitions,
      expression: next.expression),
    mappedRest)
}

private func getInitialResolution(_ onWarning: Warn, _ `operator`: Expr, _ args: [Expr]) throws
  -> Resolution
{
  if !args.isEmpty {
    return Resolution(
      params: [], definitions: [], expression: try instantiate(onWarning, `operator`, args))
  }
  guard case .lambda = `operator`.core else {
    return Resolution(params: [], definitions: [], expression: `operator`)
  }
  let (params, expression) = try abstract(onWarning, 0, `operator`)
  return Resolution(params: params, definitions: [], expression: expression)
}

func resolveSubexpression(
  _ onWarning: Warn, _ hyps: [Hyp], _ `operator`: Expr, _ args: [Expr], _ selectors: [ProofSelector]
) throws -> Expr {
  let result = try resolveSelectors(
    onWarning, hyps, true, try getInitialResolution(onWarning, `operator`, args), selectors)
  if isUnresolved(result) {
    let message = "Could not resolve subexpression reference"
    try warnError(onWarning, `operator`.location, message)
    throw TlaProofError(message, failure: "Expr.Anon: 2")
  }
  return result
}
