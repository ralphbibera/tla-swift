/// tla-ts src/obligations/action.ts

struct ActionOptions {
  var isEnabled: Bool
  var isCdot: Bool
  var isAutoUse: Bool

}

private final class FreshNames {
  var names: [String] = []
  let depth: Int
  init(depth: Int) { self.depth = depth }
}

private let enabledWrapper = "EnabledWrapper"
private let cdotWrapper = "CdotWrapper"

private let nestedEnabled =
  "Nested occurrence of the operator `ENABLED` found in scope of `\\cdot` when expanding `\\cdot`. Using the proof directive `ExpandENABLED` from the module `TLAPS` is expected to avoid this error.For example, writing `BY ExpandENABLED`."

private let nestedCdot =
  "Nested occurrence of the operator `\\cdot` found in scope of `ENABLED` when expanding `ENABLED`. Using the proof directive `ExpandCdot` from the module `TLAPS` is expected to avoid this error."

private let nestedCdotSpaced = "\(nestedCdot) For example, writing `BY ExpandCdot`."

private func isActionOperator(_ expression: Expr) -> ProofBuiltin? {
  if case .internal(let builtin) = expression.core,
    builtin == .enabled || builtin == .cdot
  {
    return builtin
  }
  return nil
}

private func isWrapper(_ expression: Expr) -> Bool {
  if case .opaque(let name) = expression.core {
    return name == enabledWrapper || name == cdotWrapper
  }
  return false
}

private func isLambdified(_ expression: Expr) -> Bool {
  guard case .apply(let op, let args) = expression.core, args.count == 1,
    case .lambda = args[0].core
  else { return false }
  return isActionOperator(op) != nil || isWrapper(op)
}

private func getInitialLevel(_ level: Int?) -> Int {
  min(2, level ?? 2)
}

private func getDecrementedLevel(_ level: Int?) -> Int? {
  level.map { max(1, $0 - 1) }
}

private func expandDefinitions(
  _ options: ActionOptions,
  _ onWarning: Warn,
  _ scope: ProofScope?,
  _ expression: Expr,
  _ level: Int?
) throws -> Expr {
  func recurse(_ inner: Expr, _ innerLevel: Int? = nil) throws -> Expr {
    try expandDefinitions(
      options, onWarning, scope, inner, innerLevel ?? level)
  }
  if isLambdified(expression) { return expression }
  switch expression.core {
  case .sub(let modal, let action, let subscriptExpr):
    return expression.with(
      .sub(
        modal, action: try recurse(action),
        subscript: try recurse(subscriptExpr, getDecrementedLevel(level))))
  case .apply(let op, let args):
    if case .internal(let builtin) = op.core {
      if builtin == .cdot && args.count == 2 {
        if level != nil && !options.isCdot {
          onWarning(
            getErrorNote(expression.location, "\(nestedCdot)For example, writing `BY ExpandCdot`."))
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
        return expression.with(.apply(operator: op, args: mappedArgs))
      }
      if builtin == .enabled && args.count == 1 {
        if level != nil && !options.isEnabled {
          onWarning(getErrorNote(expression.location, nestedEnabled))
          throw TlaProverError("Expr.Action")
        }
        let mapped: Expr
        if options.isEnabled {
          mapped = try recurse(args[0], getInitialLevel(level))
        } else {
          mapped = try recurse(args[0])
        }
        return expression.with(.apply(operator: op, args: [mapped]))
      }
      if (builtin == .prime || builtin == .unchanged) && args.count == 1 {
        return expression.with(
          .apply(operator: op, args: [try recurse(args[0], getDecrementedLevel(level))]))
      }
    }
  default:
    break
  }
  let head: Expr
  if case .apply(let op, _) = expression.core, case .ix = op.core {
    head = op
  } else {
    head = expression
  }
  guard case .ix(let headIndex) = head.core else {
    return try mapScoped(
      scope, expression,
      { inner, child in try expandDefinitions(options, onWarning, inner, child, level) },
      adjoin)
  }
  guard let level else { return expression }
  let expressionLevel = try getLevelInfo(scope, expression).level
  let hyp = try getHyp(scope, headIndex)
  func getDeclaration(_ name: String) -> String {
    "The operator `\(name)` is declared at:\n\(getLocationText(hyp.location))"
  }
  if case .fresh(let fresh) = hyp.core, fresh.level == .unknown {
    onWarning(
      getErrorNote(
        expression.location,
        "Declared operator `\(fresh.name)` has unknown level and occurs within the scope of `ENABLED` or `\\cdot` where soundness requires expanding expressions of level >= \(level).\nIf a constant operator is substituted for this operator, then the expression that results from applying this declared operator has expression level \(expressionLevel).\n May need expansion. A declared operator cannot be expanded.\n\(getDeclaration(fresh.name))\n and has arity: \(fresh.shape)"
      ))
    throw TlapmBugError(
      "File \"src/expr/e_action.ml\", line 367, characters 20-26: Assertion failed")
  }
  if expressionLevel < level { return expression }
  if expressionLevel > 2 {
    throw TlapmBugError()
  }
  if case .fact = hyp.core { throw TlapmBugError() }
  if case .flex = hyp.core {
    guard case .ix = expression.core else { throw TlapmBugError() }
    return expression
  }
  if case .fresh(let fresh) = hyp.core {
    let message =
      "The expression that results from applying the declared operator `\(fresh.name)` has expression level \(expressionLevel) within the scope of `ENABLED` or `\\cdot` where soundness requires expanding expressions of level >= \(level). A declared operator cannot be expanded.\n\(getDeclaration(fresh.name))\n and has level: \(levelNumbers[fresh.level, default: 0])\n and arity: \(fresh.shape)"
    onWarning(getErrorNote(expression.location, message))
    throw TlaProverError(message)
  }
  guard case .defn(let hypDefn) = hyp.core else { throw TlapmBugError() }
  let definitionName = hypDefn.definition.name
  let definitionBody: Expr
  switch hypDefn.definition.core {
  case .operator(_, let body, _), .bpragma(_, let body, _): definitionBody = body
  default: throw TlapmBugError()
  }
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
    if case .lambda(_, let inner) = definitionBody.core {
      definitionBodyForLocation = inner
    } else {
      definitionBodyForLocation = definitionBody
    }
    let message =
      "Hidden definition of operator `\(definitionName)` needs expansion for soundly expanding \(names[0]) (using rigid quantification).\nThe expansion of \(names[0]) has been activated with the \(names[1]) from the module `TLAPS`.\nThe operator `\(definitionName)` is defined at: \n\t\(getLocationText(definitionBodyForLocation.location))\nand the operator `\(definitionName)` occurs at: \n\t\(getLocationText(expression.location))\nUsing the proof directive `AutoUSE` from the module `TLAPS`, or `BY DEF \(definitionName)` is expected to avoid this error.\n"
    onWarning(getErrorNote(expression.location, message))
    throw TlaProverError(message)
  }
  onWarning(
    ObligationWarning(
      text:
        "\(getAtPrefix(expression.location))[INFO]: Auto-expanding the definition of operator:  \(definitionName)\n",
      channel: .stdout, locus: nil))
  let body = try substituteExpr(shift(headIndex), definitionBody)
  let expanded: Expr
  if case .apply(_, let args) = expression.core {
    expanded = Expr(try normalizeApply(body, args))
  } else {
    expanded = body
  }
  return try recurse(Expr(stripProps(expanded)))
}

private func expandPropositional(_ expression: Expr) throws -> Expr {
  if case .apply(_, let args) = expression.core, args.count == 1 {
    return rewriteUnchanged(args[0])
  }
  guard case .sub(let modal, let action, let subscriptExpr) = expression.core else {
    throw TlapmBugError()
  }
  let unchanged = rewriteUnchanged(subscriptExpr)
  let second = modal == .box ? unchanged : applyBuiltin(.neg, [unchanged], expression.props)
  return applyBuiltin(
    modal == .box ? .disj : .conj, [action, second], expression.props)
}

private func getOcamlHash(_ text: String) -> Int {
  func rotate(_ value: UInt32, _ amount: UInt32) -> UInt32 {
    return (value << amount) | (value >> (32 - amount))
  }
  func mix(_ hash: UInt32, _ data: UInt32) -> UInt32 {
    let word = rotate(data &* 0xcc9e_2d51, 15) &* 0x1b87_3593
    return rotate(hash ^ word, 13) &* 5 &+ 0xe654_6b64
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
  hash ^= UInt32(truncatingIfNeeded: bytes.count)
  hash = (hash ^ (hash >> 16)) &* 0x85eb_ca6b
  hash = (hash ^ (hash >> 13)) &* 0xc2b2_ae35
  return Int((hash ^ (hash >> 16)) & 0x3fff_ffff)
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
  _ scope: ProofScope?,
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
    let second: Expr? =
      args.count > 1
      ? try bindVariables(options, onWarning, fresh, primed, scope, args[1]) : nil
    var bound = [first]
    if let second { bound.append(second) }
    let params = fresh.names.isEmpty ? ["r#0"] : getHashtblKeys(fresh.names)
    let lambda = Expr(
      .lambda(
        params: (["_"] + params).map { ProofParam(name: $0, shape: 0, location: nil) },
        body: bound.count == 1 ? bound[0] : Expr(.list(.and, items: bound))))
    return placeAt(.apply(operator: op, args: [lambda]), expression.props)
  }
  if isLambdified(expression) { return expression }
  if case .apply(let op, let args) = expression.core,
    case .internal(let builtin) = op.core
  {
    if (options.isEnabled && builtin == .enabled && args.count == 1)
      || (options.isCdot && builtin == .cdot && args.count == 2)
    {
      return try lambdifyOperator(op, args)
    }
    if builtin == .enabled && isInScope {
      onWarning(getErrorNote(expression.location, nestedEnabled))
      throw TlaProverError("Expr.Action")
    }
    if builtin == .cdot && isInScope {
      onWarning(getErrorNote(expression.location, nestedCdotSpaced))
      throw TlaProverError("Expr.Action")
    }
    if builtin == .prime && args.count == 1 {
      let argument = try bindVariables(
        options, onWarning, primed, nil, scope, args[0])
      if primed != nil { return argument }
      return expression.with(.apply(operator: op, args: [argument]))
    }
    if builtin == .unchanged && isInScope {
      return try recurse(try expandPropositional(expression))
    }
  }
  if case .sub = expression.core, isInScope {
    return try recurse(try expandPropositional(expression))
  }
  if case .ix(let index) = expression.core {
    guard let current else { return expression }
    let hyp = try getHyp(scope, index)
    if case .fact = hyp.core { throw TlapmBugError() }
    guard case .flex(let hypName) = hyp.core else { return expression }
    let name = "\(hypName)#enabled#prime\(current.depth)"
    if !current.names.contains(name) { current.names.append(name) }
    return placeAt(.opaque(name), expression.props)
  }
  if case .apply(let op, _) = expression.core, case .opaque(let name) = op.core {
    onWarning(
      getErrorNote(
        expression.location,
        "Named operator `\(name)` unexpected after anonymization."))
    throw TlapmBugError(
      "File \"src/expr/e_action.ml\", line 1048, characters 12-18: Assertion failed")
  }
  return try mapScoped(
    scope, expression,
    { inner, child in
      try bindVariables(options, onWarning, current, primed, inner, child)
    }, adjoin)
}

private func shiftIndices(
  _ substitution: ObligationSubstitution, _ expression: Expr
) throws -> Expr {
  if case .apply(let op, let args) = expression.core, isActionOperator(op) != nil {
    guard args.count == 1, case .lambda(let params, let body) = args[0].core else {
      throw TlapmBugError()
    }
    guard let placeholder = params.first else { throw TlapmBugError() }
    if placeholder.name != "_" { return expression }
    let rest = Array(params.dropFirst())
    let shifted = try shiftIndices(
      .compose(outer: substitution, inner: shift(rest.count)), body)
    return Expr(.apply(operator: op, args: [Expr(.lambda(params: rest, body: shifted))]))
  }
  if case .ix = expression.core {
    return try substituteExpr(substitution, expression)
  }
  if case .apply(let op, let args) = expression.core {
    let mappedOp = try shiftIndices(substitution, op)
    let mappedArgs = try args.map { try shiftIndices(substitution, $0) }
    return placeAt(try normalizeApply(mappedOp, mappedArgs), expression.props)
  }
  return try mapScoped(
    substitution, expression,
    { current, child in try shiftIndices(current, child) },
    { state, _ in bumpBy(1, state) })
}

private func renameParams(_ isKeepingNames: Bool, _ expression: Expr) throws -> Expr {
  if case .apply(let op, let args) = expression.core, isActionOperator(op) != nil {
    guard args.count == 1, case .lambda(let params, let body) = args[0].core,
      let first = params.first, first.name != "_"
    else { throw TlapmBugError() }
    let name: String
    if case .internal(let builtin) = op.core, builtin == .cdot {
      name = cdotWrapper
    } else {
      name = enabledWrapper
    }
    let renamed = params.enumerated().map { index, param in
      ProofParam(name: isKeepingNames ? param.name : "r#\(index)", shape: 0, location: nil)
    }
    return Expr(
      .apply(
        operator: placeAt(.opaque(name), op.props),
        args: [Expr(.lambda(params: renamed, body: try renameParams(isKeepingNames, body)))]))
  }
  return try mapChildren(expression, { try renameParams(isKeepingNames, $0) }, "visible")
}

private func checkArity(_ expression: Expr) throws -> Expr {
  if isBuiltinApply(expression, .cdot), case .apply(_, let args) = expression.core, args.count == 1
  {
    guard case .lambda = args[0].core else { throw TlapmBugError() }
  }
  return try mapChildren(expression, checkArity, "visible")
}

private func lambdifyOperators(
  _ anonymizer: Anonymizer,
  _ onWarning: Warn,
  _ scope: ProofScope?,
  _ expression: Expr,
  _ options: ActionOptions,
  _ isKeepingNames: Bool
) throws -> Expr {
  let bound = try bindVariables(options, onWarning, nil, nil, scope, expression)
  let shifted = try shiftIndices(shift(0), bound)
  let anonymized = try anonymizer.expr(scope, shifted)
  return try renameParams(isKeepingNames, anonymized)
}

private let lambdifyAll = ActionOptions(isEnabled: true, isCdot: true, isAutoUse: true)

func lambdify(
  _ anonymizer: Anonymizer,
  _ onWarning: Warn,
  _ scope: ProofScope?,
  _ expression: Expr,
  _ options: ActionOptions = lambdifyAll
) throws -> Expr {
  let expanded = try expandDefinitions(
    options, onWarning, scope, options.isEnabled ? expandFairness(expression) : expression, nil)
  return try checkArity(
    lambdifyOperators(anonymizer, onWarning, scope, expanded, options, false))
}

private func replaceWithQuantifiers(
  _ options: ActionOptions,
  _ onWarning: Warn,
  _ scope: ProofScope?,
  _ expression: Expr,
  _ isInScope: Bool
) throws -> Expr {
  func quantify(_ params: [ProofParam], _ body: Expr) throws -> Expr {
    let innerScope = adjoinAll(scope, params.map(getParamFresh))
    return Expr(
      .quant(
        .exists,
        bounds: params.map {
          ProofBound(name: $0.name, level: .constant, domain: .noDomain, location: nil)
        },
        body: try replaceWithQuantifiers(options, onWarning, innerScope, body, true)))
  }
  func isExpanded(_ builtin: ProofBuiltin) -> Bool {
    builtin == .enabled ? options.isEnabled : options.isCdot
  }
  if case .apply(let op, let args) = expression.core, args.count == 1 {
    let lambda = args[0]
    if case .lambda(let params, let body) = lambda.core {
      if case .opaque(let name) = op.core,
        (options.isEnabled && name == enabledWrapper)
          || (options.isCdot && name == cdotWrapper)
      {
        return try quantify(params, body)
      }
      if case .ix(let index) = op.core, options.isEnabled || options.isCdot {
        let hyp = try getHyp(scope, index)
        if case .defn(let definition) = hyp.core,
          case .operator(let name, _, _) = definition.definition.core,
          name == enabledWrapper || name == cdotWrapper
        {
          return try quantify(params, body)
        }
      }
      if let builtin = isActionOperator(op), isExpanded(builtin) {
        return try quantify(params, body)
      }
    }
    if let builtin = isActionOperator(op), isExpanded(builtin) {
      return try replaceWithQuantifiers(options, onWarning, scope, lambda, true)
    }
  }
  if isBuiltinApply(expression, .enabled) && isInScope {
    onWarning(getErrorNote(expression.location, nestedEnabled))
    throw TlaProverError("Expr.Action")
  }
  if isBuiltinApply(expression, .cdot) && isInScope {
    onWarning(getErrorNote(expression.location, nestedCdotSpaced))
    throw TlaProverError("Expr.Action")
  }
  return try mapScoped(
    scope, expression,
    { inner, child in
      try replaceWithQuantifiers(options, onWarning, inner, child, isInScope)
    }, adjoin)
}

private func commuteExistsDisjunction(_ expression: Expr) throws -> Expr {
  if case .quant(.exists, let bounds, let body) = expression.core {
    if case .list(.or, let items) = body.core {
      let mapped = items.map { expression.with(.quant(.exists, bounds: bounds, body: $0)) }
      return try commuteExistsDisjunction(body.with(.list(.or, items: mapped)))
    }
    if isBuiltinApply(body, .disj), case .apply(let op, let args) = body.core {
      guard args.count == 2 else { throw TlapmBugError() }
      let mapped = args.map { expression.with(.quant(.exists, bounds: bounds, body: $0)) }
      return try commuteExistsDisjunction(body.with(.apply(operator: op, args: mapped)))
    }
  }
  return try mapChildren(expression, commuteExistsDisjunction, "visible")
}

func expandActionOperators(
  _ anonymizer: Anonymizer,
  _ onWarning: Warn,
  _ scope: ProofScope?,
  _ expression: Expr,
  _ options: ActionOptions
) throws -> Expr {
  let expanded = try expandDefinitions(options, onWarning, scope, expression, nil)
  let lambdified = try lambdifyOperators(
    anonymizer, onWarning, scope, expanded, options, true)
  return try commuteExistsDisjunction(
    replaceWithQuantifiers(options, onWarning, scope, lambdified, false))
}
