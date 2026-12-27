import Foundation

struct ActionOptions {
  var isEnabled: Bool
  var isCdot: Bool
  var isAutoUse: Bool

  static let lambdifyAll = ActionOptions(isEnabled: true, isCdot: true, isAutoUse: true)
}

typealias ExprAnonymizer = (ObligationScope?, Expr) throws -> Expr

private final class FreshNames {
  var names: [String] = []
  let depth: Int
  init(depth: Int) { self.depth = depth }
}

private let ENABLED_WRAPPER = "EnabledWrapper"
private let CDOT_WRAPPER = "CdotWrapper"

private let NESTED_ENABLED =
  "Nested occurrence of the operator `ENABLED` found in scope of `\\cdot` when expanding `\\cdot`. Using the proof directive `ExpandENABLED` from the module `TLAPS` is expected to avoid this error.For example, writing `BY ExpandENABLED`."

private let NESTED_CDOT =
  "Nested occurrence of the operator `\\cdot` found in scope of `ENABLED` when expanding `ENABLED`. Using the proof directive `ExpandCdot` from the module `TLAPS` is expected to avoid this error."

private let NESTED_CDOT_GLUED = "\(NESTED_CDOT)For example, writing `BY ExpandCdot`."

private let NESTED_CDOT_SPACED = "\(NESTED_CDOT) For example, writing `BY ExpandCdot`."

private func actionBuiltin(_ expression: Expr) -> ObligationBuiltin? {
  if case .internal(let builtin) = expression.kind,
    builtin == .enabled || builtin == .cdot
  {
    return builtin
  }
  return nil
}

private func isWrapper(_ expression: Expr) -> Bool {
  if case .opaque(let name) = expression.kind {
    return name == ENABLED_WRAPPER || name == CDOT_WRAPPER
  }
  return false
}

private func isLambdified(_ expression: Expr) -> Bool {
  guard case .apply(let op, let args) = expression.kind, args.count == 1,
    case .lambda = args[0].kind
  else { return false }
  return actionBuiltin(op) != nil || isWrapper(op)
}

private func getInitialLevel(_ level: Int?) -> Int {
  level == nil ? 2 : min(2, level!)
}

private func getDecrementedLevel(_ level: Int?) -> Int? {
  level.map { max(1, $0 - 1) }
}

private func mapScopedThrowing<State>(
  _ state: State, _ expression: Expr, _ map: (State, Expr) throws -> Expr,
  _ bind: (State, Hyp) -> State
) throws -> Expr {
  var failure: Error?
  let mapped = mapScoped(
    state, expression,
    { innerState, innerExpression in
      if failure != nil { return innerExpression }
      do { return try map(innerState, innerExpression) } catch {
        failure = error
        return innerExpression
      }
    }, bind)
  if let failure { throw failure }
  return mapped
}

private func expandDefinitions(
  _ options: ActionOptions,
  _ onWarning: Warn,
  _ scope: ObligationScope?,
  _ expression: Expr,
  _ level: Int?
) throws -> Expr {
  func recurse(_ inner: Expr, _ innerLevel: Int? = nil) throws -> Expr {
    try expandDefinitions(
      options, onWarning, scope, inner, innerLevel ?? level)
  }
  if isLambdified(expression) { return expression }
  switch expression.kind {
  case .sub(let modal, let action, let subscriptExpr):
    return Expr(
      .sub(modal, try recurse(action), try recurse(subscriptExpr, getDecrementedLevel(level))),
      location: expression.location, isAtomic: expression.isAtomic)
  case .apply(let op, let args):
    if case .internal(let builtin) = op.kind {
      if builtin == .cdot && args.count == 2 {
        if level != nil && !options.isCdot {
          onWarning(getErrorNote(expression.location, NESTED_CDOT_GLUED))
          throw TlaProverError("Expr.Action")
        }
        let mappedArgs: [Expr]
        if options.isCdot {
          mappedArgs = [
            try recurse(args[0], getInitialLevel(level)), try recurse(args[1], 1),
          ]
        } else {
          mappedArgs = [try recurse(args[0]), try recurse(args[1])]
        }
        return Expr(
          .apply(op, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
      }
      if builtin == .enabled && args.count == 1 {
        if level != nil && !options.isEnabled {
          onWarning(getErrorNote(expression.location, NESTED_ENABLED))
          throw TlaProverError("Expr.Action")
        }
        let mapped: Expr
        if options.isEnabled {
          mapped = try recurse(args[0], getInitialLevel(level))
        } else {
          mapped = try recurse(args[0])
        }
        return Expr(
          .apply(op, [mapped]), location: expression.location, isAtomic: expression.isAtomic)
      }
      if (builtin == .prime || builtin == .unchanged) && args.count == 1 {
        return Expr(
          .apply(op, [try recurse(args[0], getDecrementedLevel(level))]),
          location: expression.location, isAtomic: expression.isAtomic)
      }
    }
  default:
    break
  }
  let head: Expr
  if case .apply(let op, _) = expression.kind, case .ix = op.kind { head = op } else {
    head = expression
  }
  guard case .ix(let headIndex) = head.kind else {
    return try mapScopedThrowing(
      scope, expression,
      { inner, child in try expandDefinitions(options, onWarning, inner, child, level) },
      adjoin)
  }
  guard let level else { return expression }
  let expressionLevel = try getLevelInfo(scope, expression).level
  let hyp = getHyp(scope, headIndex)
  func getDeclaration(_ name: String) -> String {
    "The operator `\(name)` is declared at:\n\(getLocationText(hyp.location))"
  }
  if case .fresh(let hypName, let hypShape, .unknown, _, _) = hyp.kind {
    onWarning(
      getErrorNote(
        expression.location,
        "Declared operator `\(hypName)` has unknown level and occurs within the scope of `ENABLED` or `\\cdot` where soundness requires expanding expressions of level >= \(level).\nIf a constant operator is substituted for this operator, then the expression that results from applying this declared operator has expression level \(expressionLevel).\n May need expansion. A declared operator cannot be expanded.\n\(getDeclaration(hypName))\n and has arity: \(hypShape)"
      ))
    throw TlapmBugError(
      "File \"src/expr/e_action.ml\", line 367, characters 20-26: Assertion failed")
  }
  if expressionLevel < level { return expression }
  if expressionLevel > 2 {
    throw TlapmBugError()
  }
  if case .fact = hyp.kind { throw TlapmBugError() }
  if case .flex = hyp.kind {
    guard case .ix = expression.kind else { throw TlapmBugError() }
    return expression
  }
  if case .fresh(let hypName, let hypShape, let hypLevel, _, _) = hyp.kind {
    let message =
      "The expression that results from applying the declared operator `\(hypName)` has expression level \(expressionLevel) within the scope of `ENABLED` or `\\cdot` where soundness requires expanding expressions of level >= \(level). A declared operator cannot be expanded.\n\(getDeclaration(hypName))\n and has level: \(levelNumber(hypLevel))\n and arity: \(hypShape)"
    onWarning(getErrorNote(expression.location, message))
    throw TlaProverError(message)
  }
  guard case .defn(let definition, _, _, _, _) = hyp.kind,
    case .operator(let definitionName, let definitionBody, _) = definition.kind
  else { throw TlapmBugError() }
  if !options.isAutoUse {
    let names: [String]
    if options.isEnabled && options.isCdot {
      names = [
        "the operators `ENABLED` and `\\cdot`",
        "the proof directives `ExpandENABLED` and `ExpandCdot`",
      ]
    } else if options.isEnabled {
      names = ["the operator `ENABLED`", "`ExpandENABLED` proof directive"]
    } else {
      names = ["the operator `\\cdot`", "`ExpandCdot` proof directive"]
    }
    let definitionBodyForLocation: Expr
    if case .lambda(_, let inner) = definitionBody.kind { definitionBodyForLocation = inner } else {
      definitionBodyForLocation = definitionBody
    }
    let message =
      "Hidden definition of operator `\(definitionName)` needs expansion for soundly expanding \(names[0]) (using rigid quantification).\nThe expansion of \(names[0]) has been activated with the \(names[1]) from the module `TLAPS`.\nThe operator `\(definitionName)` is defined at: \n\t\(getLocationText(definitionBodyForLocation.location))\nand the operator `\(definitionName)` occurs at: \n\t\(getLocationText(expression.location))\nUsing the proof directive `AutoUSE` from the module `TLAPS`, or `BY DEF \(definitionName)` is expected to avoid this error.\n"
    onWarning(getErrorNote(expression.location, message))
    throw TlaProverError(message)
  }
  onWarning(
    ObligationWarning(
      text: "\(getAtPrefix(expression.location))[INFO]: Auto-expanding the definition of operator:  \(definitionName)\n",
      channel: .stdout, locus: nil))
  let body = try substituteExpr(shift(headIndex), definitionBody)
  let expanded: Expr
  if case .apply(_, let args) = expression.kind {
    expanded = placeAt(try normalizeApply(body, args), from: body)
  } else {
    expanded = body
  }
  return try recurse(stripProps(expanded))
}

private func expandPropositional(_ expression: Expr) throws -> Expr {
  if case .apply(_, let args) = expression.kind, args.count == 1 {
    return rewriteUnchanged(args[0])
  }
  guard case .sub(let modal, let action, let subscriptExpr) = expression.kind else {
    throw TlapmBugError()
  }
  let unchanged = rewriteUnchanged(subscriptExpr)
  let second = modal == .box ? unchanged : applyBuiltin(.neg, [unchanged], from: expression)
  return applyBuiltin(
    modal == .box ? .disj : .conj, [action, second], from: expression)
}

private func getOcamlHash(_ text: String) -> Int {
  func rotate(_ value: UInt32, _ amount: UInt32) -> UInt32 {
    if amount == 0 { return value }
    return (value << amount) | (value >> (32 - amount))
  }
  func mix(_ hash: UInt32, _ data: UInt32) -> UInt32 {
    let word = rotate(rotate(data &* 0xcc9e2d51, 15) &* 0x1b873593, 13)
    return (hash ^ word) &* 5 &+ 0xe6546b64
  }
  let bytes = Array(text.utf8)
  let blocks = bytes.count - (bytes.count % 4)
  var hash: UInt32 = 0
  var index = 0
  while index < blocks {
    let data =
      UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8)
      | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
    hash = mix(hash, data)
    index += 4
  }
  var tail: UInt32 = 0
  for byte in bytes[blocks...].reversed() {
    tail = (tail << 8) | UInt32(byte)
  }
  if bytes.count > blocks { hash = mix(hash, tail) }
  hash ^= UInt32(bytes.count)
  hash = (hash ^ (hash >> 16)) &* 0x85ebca6b
  hash = (hash ^ (hash >> 13)) &* 0xc2b2ae35
  return Int((hash ^ (hash >> 16)) & 0x3fffffff)
}

private func getHashtblKeys(_ names: [String]) -> [String] {
  var buckets = Array(repeating: [String](), count: 16)
  for (index, name) in names.enumerated() {
    buckets[getOcamlHash(name) & (buckets.count - 1)].insert(name, at: 0)
    if index + 1 <= buckets.count * 2 { continue }
    var resized = Array(repeating: [String](), count: buckets.count * 2)
    for key in buckets.flatMap({ $0 }) {
      resized[getOcamlHash(key) & (resized.count - 1)].append(key)
    }
    buckets = resized
  }
  return buckets.flatMap { $0 }
}

private func bindVariables(
  _ options: ActionOptions,
  _ onWarning: Warn,
  _ current: FreshNames?,
  _ primed: FreshNames?,
  _ scope: ObligationScope?,
  _ expression: Expr
) throws -> Expr {
  let isInScope = current != nil || primed != nil
  func recurse(_ inner: Expr) throws -> Expr {
    try bindVariables(options, onWarning, current, primed, scope, inner)
  }
  func lambdifyOperator(_ op: Expr, _ args: [Expr]) throws -> Expr {
    let fresh = FreshNames(
      depth: max(current?.depth ?? 0, primed?.depth ?? 0) + 1)
    let first = try bindVariables(options, onWarning, current, fresh, scope, args[0])
    let second: Expr? = args.count > 1
      ? try bindVariables(options, onWarning, fresh, primed, scope, args[1]) : nil
    var bound = [first]
    if let second { bound.append(second) }
    let params = fresh.names.isEmpty ? ["r#0"] : getHashtblKeys(fresh.names)
    let lambda = Expr(
      .lambda(
        (["_"] + params).map { ObligationParam(name: $0, shape: 0, location: nil) },
        bound.count == 1 ? bound[0] : Expr(.list(.and, bound))))
    return placeAt(.apply(op, [lambda]), from: expression)
  }
  if isLambdified(expression) { return expression }
  if case .apply(let op, let args) = expression.kind,
    case .internal(let builtin) = op.kind
  {
    if (options.isEnabled && builtin == .enabled && args.count == 1)
      || (options.isCdot && builtin == .cdot && args.count == 2)
    {
      return try lambdifyOperator(op, args)
    }
    if builtin == .enabled && isInScope {
      onWarning(getErrorNote(expression.location, NESTED_ENABLED))
      throw TlaProverError("Expr.Action")
    }
    if builtin == .cdot && isInScope {
      onWarning(getErrorNote(expression.location, NESTED_CDOT_SPACED))
      throw TlaProverError("Expr.Action")
    }
    if builtin == .prime && args.count == 1 {
      let argument = try bindVariables(
        options, onWarning, primed, nil, scope, args[0])
      if primed != nil { return argument }
      return Expr(
        .apply(op, [argument]), location: expression.location, isAtomic: expression.isAtomic)
    }
    if builtin == .unchanged && isInScope {
      return try recurse(try expandPropositional(expression))
    }
  }
  if case .sub = expression.kind, isInScope {
    return try recurse(try expandPropositional(expression))
  }
  if case .ix(let index) = expression.kind {
    guard let current else { return expression }
    let hyp = getHyp(scope, index)
    if case .fact = hyp.kind { throw TlapmBugError() }
    guard case .flex(let hypName) = hyp.kind else { return expression }
    let name = "\(hypName)#enabled#prime\(current.depth)"
    if !current.names.contains(name) { current.names.append(name) }
    return placeAt(.opaque(name), from: expression)
  }
  if case .apply(let op, _) = expression.kind, case .opaque(let name) = op.kind {
    onWarning(
      getErrorNote(
        expression.location,
        "Named operator `\(name)` unexpected after anonymization."))
    throw TlapmBugError(
      "File \"src/expr/e_action.ml\", line 1048, characters 12-18: Assertion failed")
  }
  return try mapScopedThrowing(
    scope, expression,
    { inner, child in
      try bindVariables(options, onWarning, current, primed, inner, child)
    }, adjoin)
}

private func shiftIndices(
  _ substitution: Substitution, _ expression: Expr
) throws -> Expr {
  if case .apply(let op, let args) = expression.kind, actionBuiltin(op) != nil {
    guard args.count == 1, case .lambda(let params, let body) = args[0].kind else {
      throw TlapmBugError()
    }
    guard let placeholder = params.first, placeholder.name == "_" else { return expression }
    let rest = Array(params.dropFirst())
    let shifted = try shiftIndices(
      .compose(outer: substitution, inner: shift(rest.count)), body)
    return Expr(
      .apply(op, [Expr(.lambda(rest, shifted))]),
      location: expression.location, isAtomic: expression.isAtomic)
  }
  if case .ix = expression.kind {
    return try substituteExpr(substitution, expression)
  }
  if case .apply(let op, let args) = expression.kind {
    let mappedOp = try shiftIndices(substitution, op)
    let mappedArgs = try args.map { try shiftIndices(substitution, $0) }
    return placeAt(try normalizeApply(mappedOp, mappedArgs), from: expression)
  }
  return try mapScopedThrowing(
    substitution, expression,
    { current, child in try shiftIndices(current, child) },
    { state, _ in bumpBy(1, state) })
}

private func renameParams(_ isKeepingNames: Bool, _ expression: Expr) throws -> Expr {
  if case .apply(let op, let args) = expression.kind, actionBuiltin(op) != nil {
    guard args.count == 1, case .lambda(let params, let body) = args[0].kind,
      params.first?.name != "_"
    else { throw TlapmBugError() }
    let name: String
    if case .internal(let builtin) = op.kind, builtin == .cdot {
      name = CDOT_WRAPPER
    } else {
      name = ENABLED_WRAPPER
    }
    let renamed = params.enumerated().map { index, param in
      ObligationParam(name: isKeepingNames ? param.name : "r#\(index)", shape: 0, location: nil)
    }
    return Expr(
      .apply(
        placeAt(.opaque(name), from: op),
        [Expr(.lambda(renamed, try renameParams(isKeepingNames, body)))]),
      location: expression.location, isAtomic: expression.isAtomic)
  }
  return mapChildren(
    expression, { (try? renameParams(isKeepingNames, $0)) ?? $0 }, hyps: "visible")
}

private func checkArity(_ expression: Expr) throws -> Expr {
  if isBuiltinApply(expression, .cdot), case .apply(_, let args) = expression.kind,
    args.count == 1, case .lambda = args[0].kind
  {} else if isBuiltinApply(expression, .cdot) {
    throw TlapmBugError()
  }
  return mapChildren(expression, { (try? checkArity($0)) ?? $0 }, hyps: "visible")
}

private func lambdifyOperators(
  _ anonymize: ExprAnonymizer,
  _ onWarning: Warn,
  _ scope: ObligationScope?,
  _ expression: Expr,
  _ options: ActionOptions,
  _ isKeepingNames: Bool
) throws -> Expr {
  let bound = try bindVariables(options, onWarning, nil, nil, scope, expression)
  let shifted = try shiftIndices(shift(0), bound)
  let anonymized = try anonymize(scope, shifted)
  return try renameParams(isKeepingNames, anonymized)
}

func lambdify(
  _ anonymize: @escaping ExprAnonymizer,
  _ onWarning: @escaping Warn,
  _ scope: ObligationScope?,
  _ expression: Expr,
  _ options: ActionOptions = .lambdifyAll
) throws -> Expr {
  let expanded = try expandDefinitions(
    options, onWarning, scope, options.isEnabled ? expandFairness(expression) : expression, nil)
  return try checkArity(
    try lambdifyOperators(anonymize, onWarning, scope, expanded, options, false))
}

private func replaceWithQuantifiers(
  _ options: ActionOptions,
  _ onWarning: Warn,
  _ scope: ObligationScope?,
  _ expression: Expr,
  _ isInScope: Bool
) throws -> Expr {
  func quantify(_ params: [ObligationParam], _ body: Expr) throws -> Expr {
    let innerScope = adjoinAll(scope, params.map(getParamFresh))
    return Expr(
      .quant(
        .exists,
        params.map {
          ObligationBound(name: $0.name, level: .constant, domain: .noDomain, location: nil)
        },
        try replaceWithQuantifiers(options, onWarning, innerScope, body, true)))
  }
  func isExpanded(_ builtin: ObligationBuiltin) -> Bool {
    builtin == .enabled ? options.isEnabled : options.isCdot
  }
  if case .apply(let op, let args) = expression.kind, args.count == 1 {
    let lambda = args[0]
    if case .lambda(let params, let body) = lambda.kind {
      if case .opaque(let name) = op.kind,
        (options.isEnabled && name == ENABLED_WRAPPER)
          || (options.isCdot && name == CDOT_WRAPPER)
      {
        return try quantify(params, body)
      }
      if case .ix(let index) = op.kind, options.isEnabled || options.isCdot {
        let hyp = getHyp(scope, index)
        if case .defn(let definition, _, _, _, _) = hyp.kind,
          case .operator(let name, _, _) = definition.kind,
          name == ENABLED_WRAPPER || name == CDOT_WRAPPER
        {
          return try quantify(params, body)
        }
      }
      if let builtin = actionBuiltin(op), isExpanded(builtin) {
        return try quantify(params, body)
      }
    }
    if let builtin = actionBuiltin(op), isExpanded(builtin) {
      return try replaceWithQuantifiers(options, onWarning, scope, lambda, true)
    }
  }
  if isBuiltinApply(expression, .enabled) && isInScope {
    onWarning(getErrorNote(expression.location, NESTED_ENABLED))
    throw TlaProverError("Expr.Action")
  }
  if isBuiltinApply(expression, .cdot) && isInScope {
    onWarning(getErrorNote(expression.location, NESTED_CDOT_SPACED))
    throw TlaProverError("Expr.Action")
  }
  return try mapScopedThrowing(
    scope, expression,
    { inner, child in
      try replaceWithQuantifiers(options, onWarning, inner, child, isInScope)
    }, adjoin)
}

private func commuteExistsDisjunction(_ expression: Expr) -> Expr {
  if case .quant(.exists, let bounds, let body) = expression.kind {
    if case .list(.or, let items) = body.kind {
      return commuteExistsDisjunction(
        Expr(
          .list(
            .or,
            items.map {
              Expr(.quant(.exists, bounds, $0), location: expression.location, isAtomic: expression.isAtomic)
            }),
          location: body.location, isAtomic: body.isAtomic))
    }
    if isBuiltinApply(body, .disj), case .apply(let op, let args) = body.kind, args.count == 2 {
      return commuteExistsDisjunction(
        Expr(
          .apply(
            op,
            args.map {
              Expr(.quant(.exists, bounds, $0), location: expression.location, isAtomic: expression.isAtomic)
            }),
          location: body.location, isAtomic: body.isAtomic))
    }
  }
  return mapChildren(expression, commuteExistsDisjunction, hyps: "visible")
}

func expandActionOperators(
  _ anonymize: @escaping ExprAnonymizer,
  _ onWarning: @escaping Warn,
  _ scope: ObligationScope?,
  _ expression: Expr,
  _ options: ActionOptions
) throws -> Expr {
  let expanded = try expandDefinitions(options, onWarning, scope, expression, nil)
  let lambdified = try lambdifyOperators(
    anonymize, onWarning, scope, expanded, options, true)
  return commuteExistsDisjunction(
    try replaceWithQuantifiers(options, onWarning, scope, lambdified, false))
}
