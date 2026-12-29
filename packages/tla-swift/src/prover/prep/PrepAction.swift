/// tla-ts src/prover/prep/action.ts

private typealias SmtActionRewrite = (ProofScope?, Expr) throws -> Expr

private func isBuiltin(_ expression: Expr, _ builtins: [ProofBuiltin]) -> Bool {
  guard case .apply(let op, _) = expression.core, case .internal(let builtin) = op.core else {
    return false
  }
  return builtins.contains(builtin)
}

private func expandActionOnly(_ expression: Expr) throws -> Expr {
  switch expression.core {
  case .sub(let modal, let action, let subscriptExpr),
    .tsub(let modal, let action, let subscriptExpr):
    let action = try expandActionOnly(action)
    let subscriptExpr = try expandActionOnly(subscriptExpr)
    let unchanged = applyBuiltin(.unchanged, [subscriptExpr], expression.props)
    let step =
      modal == .box
      ? applyBuiltin(.disj, [action, unchanged], expression.props)
      : applyBuiltin(
        .conj, [action, applyBuiltin(.neg, [unchanged], expression.props)], expression.props)
    if case .sub = expression.core { return step }
    return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], expression.props)
  default:
    return try mapChildren(expression, expandActionOnly, "all")
  }
}

private func expandActionAndUnchanged(_ expression: Expr) throws -> Expr {
  switch expression.core {
  case .sub(let modal, let action, let subscriptExpr),
    .tsub(let modal, let action, let subscriptExpr):
    let action = try expandActionAndUnchanged(action)
    let subscriptExpr = try expandActionOnly(subscriptExpr)
    let unchanged = rewriteUnchanged(subscriptExpr)
    let step =
      modal == .box
      ? applyBuiltin(.disj, [action, unchanged], expression.props)
      : applyBuiltin(
        .conj, [action, applyBuiltin(.neg, [unchanged], expression.props)], expression.props)
    if case .sub = expression.core { return step }
    return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], expression.props)
  case .apply(let op, let args):
    if case .internal(.unchanged) = op.core, args.count == 1 {
      return try rewriteUnchanged(expandActionOnly(args[0]))
    }
  default: break
  }
  return try mapChildren(expression, expandActionAndUnchanged, "all")
}

private func applyModal(_ builtin: ProofBuiltin, _ expression: Expr) -> Expr {
  applyBuiltin(builtin, [expression], expression.props)
}

private func commutePrime(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
  if case .ix(let index) = expression.core {
    guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
    let hyp = hypScope.hyp
    if case .fresh(let fresh) = hyp.core, fresh.level == .constant { return expression }
    if case .defn(let defn) = hyp.core, case .operator = defn.definition.core,
      try checkHypLevel(hypScope) == 0
    {
      return expression
    }
    return applyModal(.prime, expression)
  }
  if isBuiltin(expression, [.enabled]) { return applyModal(.prime, expression) }
  switch expression.core {
  case .opaque, .sequent, .letIn: return applyModal(.prime, expression)
  default: break
  }
  if isBuiltin(expression, [.unchanged, .cdot, .leadsto, .actplus, .boxTrue, .boxFalse, .diamond]) {
    throw TlapmBugError()
  }
  switch expression.core {
  case .tquant, .sub, .tsub, .fair: throw TlapmBugError()
  default: return try mapScoped(scope, expression, commutePrime, { adjoin($0, $1) })
  }
}

private final class ModalCommuter {
  let builtin: ProofBuiltin
  let connective: ProofBuiltin
  let quantifier: ProofQuantifier

  init(_ builtin: ProofBuiltin) {
    self.builtin = builtin
    connective = builtin == .boxTrue ? .conj : .disj
    quantifier = builtin == .boxTrue ? .forall : .exists
  }

  func commute(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
    if try getExprLevel(scope, expression) == 0 { return expression }
    var isDistributed = isBuiltin(expression, [connective])
    if !isDistributed {
      switch expression.core {
      case .quant(let value, _, _), .tquant(let value, _, _): isDistributed = value == quantifier
      default: break
      }
    }
    return isDistributed
      ? try mapScoped(scope, expression, commute, { adjoin($0, $1) })
      : applyModal(builtin, expression)
  }
}

private func getModalCommuter(_ builtin: ProofBuiltin) -> SmtActionRewrite {
  ModalCommuter(builtin).commute
}

private func commuteSymbols(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at: return expression
  case .apply(let op, let args):
    if case .internal(let builtin) = op.core {
      let commuter: SmtActionRewrite?
      switch builtin {
      case .prime: commuter = commutePrime
      case .boxTrue, .diamond: commuter = getModalCommuter(builtin)
      default: commuter = nil
      }
      if let commuter {
        guard args.count == 1 else { throw TlapmBugError() }
        return try commuter(scope, args[0])
      }
    }
    return try mapScoped(scope, expression, commuteSymbols, { adjoin($0, $1) }, "all")
  default:
    return try mapScoped(scope, expression, commuteSymbols, { adjoin($0, $1) }, "all")
  }
}

let prepLevelPrefixes: [ProofLevel: String] = [
  .constant: "CONSTANT", .state: "STATE", .action: "ACTION", .temporal: "TEMPORAL",
  .unknown: "Unknown",
]

let levelNumberPrefixes = ["CONSTANT", "STATE", "ACTION", "TEMPORAL"]

private func getRenamed(_ kind: String, _ name: String) -> String { "\(kind)_\(name)_" }

private func getOriginalLevelFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ hyp: Hyp, _ computedLevel: Int
) throws -> Int? {
  guard case .defn(let defn) = hyp.core, case .operator(_, let body, _) = defn.definition.core
  else { return nil }
  func flattenTuple(_ value: Expr) -> [Expr] {
    if case .tuple(let elements) = value.core { return elements.flatMap(flattenTuple) }
    return [value]
  }
  if case .apply(let op, let args) = body.core, case .internal(let builtin) = op.core,
    args.count == 1
  {
    if builtin == .prime || builtin == .boxTrue || builtin == .diamond {
      let inner = args[0]
      if case .apply(let innerOp, let innerArgs) = inner.core,
        case .internal(.unchanged) = innerOp.core
      {
        guard let first = innerArgs.first else { throw TlapmBugError() }
        let items = flattenTuple(first)
        return try getExprLevelFlat(hyps, infos, hypCount, items.count == 1 ? items[0] : first)
      }
      return try getExprLevelFlat(hyps, infos, hypCount, inner)
    }
    if builtin == .unchanged {
      let items = flattenTuple(args[0])
      return try getExprLevelFlat(hyps, infos, hypCount, items.count == 1 ? items[0] : args[0])
    }
  }
  return computedLevel
}

private func renameDefn(_ scope: ProofScope?, _ definition: Defn, _ level: Int? = nil) throws
  -> Defn
{
  guard case .operator(let name, let oldBody, let bindSelf) = definition.core else {
    if case .bpragma(let name, let body, let methods) = definition.core {
      return try definition.with(.bpragma(name: name, body: rename(scope, body), methods: methods))
    }
    return definition
  }
  let body = try rename(scope, oldBody)
  let level = try level ?? getExprLevel(scope, body)
  guard levelNumberPrefixes.indices.contains(level) else { throw TlapmBugError() }
  return definition.with(
    .operator(
      name: getRenamed(levelNumberPrefixes[level], name), body: body, shouldBindSelf: bindSelf))
}

private func renameSimple(_ expression: Expr) throws -> Expr {
  func renameBounds(_ bounds: [ProofBound]) throws -> [ProofBound] {
    try bounds.map { bound in
      var bound = bound
      bound.name = getRenamed(prepLevelPrefixes[bound.level] ?? "Unknown", bound.name)
      if case .domain(let domain) = bound.domain {
        bound.domain = .domain(try renameSimple(domain))
      }
      return bound
    }
  }
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at: return expression
  case .lambda(let params, let body):
    let params = params.map { param in
      var param = param
      param.name = getRenamed("Unknown", param.name)
      return param
    }
    return try expression.with(.lambda(params: params, body: renameSimple(body)))
  case .tquant(let quantifier, let names, let body):
    return try expression.with(.tquant(quantifier, names: names, body: renameSimple(body)))
  case .choose(let name, let domain, let body):
    let domain = try domain.map(renameSimple)
    let name = getRenamed("CONSTANT", name)
    return try expression.with(.choose(name: name, domain: domain, body: renameSimple(body)))
  case .setSt(let name, let domain, let body):
    let domain = try renameSimple(domain)
    let name = getRenamed("CONSTANT", name)
    return try expression.with(.setSt(name: name, domain: domain, body: renameSimple(body)))
  case .quant(let quantifier, let bounds, let body):
    return try expression.with(
      .quant(quantifier, bounds: renameBounds(bounds), body: renameSimple(body)))
  case .fcn(let bounds, let body):
    return try expression.with(.fcn(bounds: renameBounds(bounds), body: renameSimple(body)))
  case .setOf(let element, let bounds):
    let bounds = try renameBounds(bounds)
    return try expression.with(.setOf(element: renameSimple(element), bounds: bounds))
  default:
    return try mapChildren(expression, renameSimple, "all")
  }
}

private func renameHypFast(
  _ getScope: () -> ProofScope?, _ hyp: Hyp, _ level: Int?, _ hasBinder: Bool, _ hasLetOrSeq: Bool
) throws -> Hyp {
  switch hyp.core {
  case .fresh(var fresh):
    fresh.name = getRenamed(prepLevelPrefixes[fresh.level] ?? "Unknown", fresh.name)
    if let domain = fresh.domain, hasBinder {
      fresh.domain = hasLetOrSeq ? try rename(getScope(), domain) : try renameSimple(domain)
    }
    return hyp.with(.fresh(fresh))
  case .flex(let name):
    return hyp.with(.flex(name: getRenamed("VARIABLE", name)))
  case .defn(var defn):
    let def = defn.definition
    guard case .operator(let name, let oldBody, let bindSelf) = def.core else {
      if case .bpragma(let name, let body, let methods) = def.core, defn.visibility != .hidden,
        hasBinder
      {
        let body = hasLetOrSeq ? try rename(getScope(), body) : try renameSimple(body)
        defn.definition = def.with(.bpragma(name: name, body: body, methods: methods))
        return hyp.with(.defn(defn))
      }
      return hyp
    }
    let level = try level ?? getExprLevel(getScope(), oldBody)
    guard levelNumberPrefixes.indices.contains(level) else { throw TlapmBugError() }
    let body =
      defn.visibility == .hidden || !hasBinder
      ? oldBody
      : hasLetOrSeq ? try rename(getScope(), oldBody) : try renameSimple(oldBody)
    defn.definition = def.with(
      .operator(
        name: getRenamed(levelNumberPrefixes[level], name), body: body, shouldBindSelf: bindSelf))
    return hyp.with(.defn(defn))
  case .fact(var fact):
    if fact.visibility == .hidden || !hasBinder { return hyp }
    fact.expression =
      hasLetOrSeq ? try rename(getScope(), fact.expression) : try renameSimple(fact.expression)
    return hyp.with(.fact(fact))
  }
}

private func renameSequent(_ scope: ProofScope?, _ sequent: Sequent) throws -> Sequent {
  var inner = scope
  var context: [Hyp] = []
  for hyp in sequent.context {
    let renamed = try renameHyp(inner, hyp)
    inner = adjoin(inner, renamed)
    context.append(renamed)
  }
  return try Sequent(context: context, active: rename(inner, sequent.active))
}

private func renameHyp(_ scope: ProofScope?, _ hyp: Hyp, _ level: Int? = nil) throws -> Hyp {
  switch hyp.core {
  case .fresh(var fresh):
    fresh.name = getRenamed(prepLevelPrefixes[fresh.level] ?? "Unknown", fresh.name)
    fresh.domain = try fresh.domain.map { try rename(scope, $0) }
    return hyp.with(.fresh(fresh))
  case .flex(let name): return hyp.with(.flex(name: getRenamed("VARIABLE", name)))
  case .defn(var defn):
    defn.definition = try renameDefn(scope, defn.definition, level)
    return hyp.with(.defn(defn))
  case .fact(var fact):
    fact.expression = try rename(scope, fact.expression)
    return hyp.with(.fact(fact))
  }
}

private func rename(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
  func renameBounds(_ bounds: [ProofBound]) throws -> [ProofBound] {
    try bounds.map { bound in
      var bound = bound
      bound.name = getRenamed(prepLevelPrefixes[bound.level] ?? "Unknown", bound.name)
      if case .domain(let domain) = bound.domain {
        bound.domain = .domain(try rename(scope, domain))
      }
      return bound
    }
  }
  switch expression.core {
  case .lambda(let parameters, let body):
    let params = parameters.map { parameter in
      var param = parameter
      param.name = getRenamed("Unknown", param.name)
      return param
    }
    let inner = adjoinAll(scope, params.map(getParamFresh))
    return try expression.with(.lambda(params: params, body: rename(inner, body)))
  case .tquant(let quantifier, let names, let body):
    let inner = adjoinAll(scope, names.map { Hyp(.flex(name: getRenamed("VARIABLE", $0))) })
    return try expression.with(.tquant(quantifier, names: names, body: rename(inner, body)))
  case .choose(let name, let oldDomain, let body):
    let domain = try oldDomain.map { try rename(scope, $0) }
    let name = getRenamed("CONSTANT", name)
    let hyp = domain.map { getBoundedFresh(name, $0) } ?? getFresh(name, .constant)
    return try expression.with(
      .choose(name: name, domain: domain, body: rename(adjoin(scope, hyp), body)))
  case .setSt(let name, let oldDomain, let body):
    let domain = try rename(scope, oldDomain)
    let name = getRenamed("CONSTANT", name)
    return try expression.with(
      .setSt(
        name: name, domain: domain, body: rename(adjoin(scope, getBoundedFresh(name, domain)), body)
      ))
  case .quant(let quantifier, let oldBounds, let body):
    let bounds = try renameBounds(oldBounds)
    let inner = adjoinAll(scope, bounds.map(getBoundFresh))
    return try expression.with(.quant(quantifier, bounds: bounds, body: rename(inner, body)))
  case .fcn(let oldBounds, let body):
    let bounds = try renameBounds(oldBounds)
    let inner = adjoinAll(scope, bounds.map(getBoundFresh))
    return try expression.with(.fcn(bounds: bounds, body: rename(inner, body)))
  case .setOf(let element, let oldBounds):
    let bounds = try renameBounds(oldBounds)
    let inner = adjoinAll(scope, bounds.map(getBoundFresh))
    return try expression.with(.setOf(element: rename(inner, element), bounds: bounds))
  case .letIn(let oldDefinitions, let body):
    var inner = scope
    var definitions: [Defn] = []
    for definition in oldDefinitions {
      let renamed = try renameDefn(inner, definition)
      inner = adjoin(inner, getLocalDefn(renamed))
      definitions.append(renamed)
    }
    return try expression.with(.letIn(definitions: definitions, body: rename(inner, body)))
  case .sequent(let sequent):
    return try expression.with(.sequent(renameSequent(scope, sequent)))
  default: return try mapScoped(scope, expression, rename, { adjoin($0, $1) }, "all")
  }
}

private struct DeferredDefnMeta {
  var table: DeferredHiddenTable
  var outIndex: Int
  var origHyp: Hyp
}

private final class PrepActionProcessor {
  let sequent: Sequent
  let deferredDefnMeta = WeakMap<Defn, DeferredDefnMeta>()
  var origInfos: [LevelInfo] = []
  var commutedHyps: [Hyp] = []
  var renamedHyps: [Hyp] = []
  var finalHyps: [Hyp] = []

  init(_ sequent: Sequent) { self.sequent = sequent }

  func materializeDefnForSubstitutive(_ meta: DeferredDefnMeta) throws -> Defn {
    let mat = try materializeDeferredHyp(meta.table, meta.outIndex, meta.origHyp)
    guard case .defn = mat.core else { throw TlapmBugError() }
    let expanded = try mapHyp(mat, expandActionAndUnchanged, "all")
    let commuted = try mapHyp(
      expanded,
      { inner in
        try commuteSymbols(
          self.buildLazyScope(self.commutedHyps, self.origInfos, meta.outIndex), inner)
      }, "all")
    guard case .defn(let defn) = commuted.core else { throw TlapmBugError() }
    return defn.definition
  }

  func getSubstitutiveArgs(_ scope: ProofScope?, _ definition: Defn) throws -> [Bool] {
    let meta = deferredDefnMeta.get(definition)
    let actualDef =
      meta == nil ? definition : try meta.map(materializeDefnForSubstitutive) ?? definition
    guard case .operator(_, let body, _) = actualDef.core,
      case .lambda(let params, let innerBody) = body.core
    else { return [] }
    let inner = adjoinAll(scope, params.map(getParamFresh))
    return try params.indices.map { try isSubstitutive(inner, innerBody, $0 + 1, true) }
  }

  let unaryModals: [ProofBuiltin] = [
    .prime, .strongPrime, .boxTrue, .boxFalse, .diamond, .enabled, .unchanged,
  ]
  let binaryModals: [ProofBuiltin] = [.leadsto, .actplus, .cdot]

  func isSubstitutive(_ scope: ProofScope?, _ expression: Expr, _ index: Int, _ isInScope: Bool)
    throws -> Bool
  {
    if case .ix(let ref) = expression.core { return isInScope || ref != index }
    if case .apply(let op, let args) = expression.core, case .internal(let builtin) = op.core,
      (unaryModals.contains(builtin) && args.count == 1)
        || (binaryModals.contains(builtin) && args.count == 2)
    {
      return try args.allSatisfy { try isSubstitutive(scope, $0, index, false) }
    }
    if case .sub(_, let action, let subscriptExpr) = expression.core {
      return try [action, subscriptExpr].allSatisfy { try isSubstitutive(scope, $0, index, false) }
    }
    if case .apply(let op, let args) = expression.core, case .ix(let ref) = op.core,
      let hypScope = getScopeAt(scope, ref - 1), case .defn(let defn) = hypScope.hyp.core,
      case .operator = defn.definition.core
    {
      let substitutive = try getSubstitutiveArgs(hypScope.rest, defn.definition)
      return try args.enumerated().allSatisfy { position, arg in
        guard substitutive.indices.contains(position) else { throw TlapmBugError() }
        return try isSubstitutive(scope, arg, index, substitutive[position])
      }
    }
    var isEverySubstitutive = true
    let state = (scope: scope, index: index)
    _ = try mapScoped(
      state, expression,
      { state, inner in
        if isEverySubstitutive {
          isEverySubstitutive = try self.isSubstitutive(state.scope, inner, state.index, isInScope)
        }
        return inner
      }, { state, hyp in (scope: adjoin(state.scope, hyp), index: state.index + 1) }, "all")
    return isEverySubstitutive
  }

  func coalesce(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
    try placeAt(.opaque(getHashName(getScopeHyps(scope), expression)), expression.props)
  }

  func coalesceOperator(
    _ scope: ProofScope?, _ name: String, _ substitutive: [Bool], _ from: Expr, _ args: [Expr]
  ) throws -> Expr {
    let starred = try args.enumerated().map { position, arg in
      let index = args.count - position - 1
      let isHidden =
        try getExprLevel(scope, arg) == 0
        || (substitutive.indices.contains(index) && substitutive[index])
      return isHidden ? placeAt(.opaque("*"), arg.props) : arg
    }
    return try coalesce(
      scope, placeAt(.apply(operator: Expr(.opaque(name)), args: starred), from.props))
  }

  let modalBuiltins: Set<ProofBuiltin> = [
    .prime, .strongPrime, .boxTrue, .boxFalse, .diamond, .leadsto, .enabled, .cdot, .unchanged,
  ]

  func coalesceExprList(_ scope: ProofScope?, _ items: [Expr]) throws -> [Expr]? {
    var out: [Expr]?
    for (index, item) in items.enumerated() {
      let mapped = try coalesceModal(scope, item)
      if mapped !== item {
        if out == nil { out = items }
        out?[index] = mapped
      }
    }
    return out
  }

  func coalesceModal(_ scope: ProofScope?, _ expression: Expr) throws -> Expr {
    switch expression.core {
    case .ix, .internal, .opaque, .string, .num, .at: return expression
    case .apply(let op, let args): return try coalesceApply(scope, expression, op, args)
    case .list(let bullet, let items):
      guard let items = try coalesceExprList(scope, items) else { return expression }
      return expression.with(.list(bullet, items: items))
    case .fcnApp(let function, let oldArgs):
      let fn = try coalesceModal(scope, function)
      let args = try coalesceExprList(scope, oldArgs)
      return fn === function && args == nil
        ? expression : expression.with(.fcnApp(function: fn, args: args ?? oldArgs))
    case .dot(let oldInner, let field):
      let inner = try coalesceModal(scope, oldInner)
      return inner === oldInner ? expression : expression.with(.dot(inner, field: field))
    case .parens(let oldInner, let form):
      let inner = try coalesceModal(scope, oldInner)
      return inner === oldInner ? expression : expression.with(.parens(inner, form: form))
    case .with(let oldInner, let method):
      let inner = try coalesceModal(scope, oldInner)
      return inner === oldInner ? expression : expression.with(.with(inner, method: method))
    case .setEnum(let elements):
      guard let elements = try coalesceExprList(scope, elements) else { return expression }
      return expression.with(.setEnum(elements))
    case .tuple(let elements):
      guard let elements = try coalesceExprList(scope, elements) else { return expression }
      return expression.with(.tuple(elements))
    case .arrow(let oldDomain, let oldRange):
      let domain = try coalesceModal(scope, oldDomain)
      let range = try coalesceModal(scope, oldRange)
      return domain === oldDomain && range === oldRange
        ? expression : expression.with(.arrow(domain: domain, range: range))
    case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
      let condition = try coalesceModal(scope, oldCondition)
      let consequent = try coalesceModal(scope, oldConsequent)
      let alternative = try coalesceModal(scope, oldAlternative)
      if condition === oldCondition && consequent === oldConsequent
        && alternative === oldAlternative
      {
        return expression
      }
      return expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
    default: return try mapScoped(scope, expression, coalesceModal, { adjoin($0, $1) })
    }
  }

  func coalesceApply(_ scope: ProofScope?, _ expression: Expr, _ op: Expr, _ args: [Expr]) throws
    -> Expr
  {
    if case .internal(let builtin) = op.core {
      if builtin == .prime || builtin == .strongPrime, args.count == 1,
        case .ix(let index) = args[0].core
      {
        let hyp = try getHyp(scope, index)
        switch hyp.core {
        case .fresh(let fresh): return placeAt(.opaque("\(fresh.name)#prime"), expression.props)
        case .flex(let name): return placeAt(.opaque("\(name)#prime"), expression.props)
        default: break
        }
      }
      if modalBuiltins.contains(builtin) { return try coalesce(scope, expression) }
      guard let mappedArgs = try coalesceExprList(scope, args) else { return expression }
      return expression.with(.apply(operator: op, args: mappedArgs))
    }
    guard case .ix(let index) = op.core else {
      return try mapScoped(scope, expression, coalesceModal, { adjoin($0, $1) })
    }
    guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
    func applyCoalesced(_ applied: Expr) throws -> Expr {
      let mappedArgs = try args.map { try coalesceModal(scope, $0) }
      return placeAt(.apply(operator: applied, args: mappedArgs), expression.props)
    }
    switch hypScope.hyp.core {
    case .defn(let defn):
      switch defn.definition.core {
      case .operator(let name, _, _):
        let substitutive = try getSubstitutiveArgs(hypScope.rest, defn.definition)
        var isKept = true
        for position in args.indices {
          let index = args.count - position - 1
          let value = substitutive.indices.contains(index) && substitutive[index]
          if !value, try getExprLevel(scope, args[position]) != 0 {
            isKept = false
            break
          }
        }
        if isKept {
          guard let mappedArgs = try coalesceExprList(scope, args) else { return expression }
          return expression.with(.apply(operator: op, args: mappedArgs))
        }
        return try applyCoalesced(coalesceOperator(scope, name, substitutive, op, args))
      case .recursive: return try applyCoalesced(op)
      default: break
      }
    case .flex:
      guard let mappedArgs = try coalesceExprList(scope, args) else { return expression }
      return expression.with(.apply(operator: op, args: mappedArgs))
    case .fresh(let fresh):
      if fresh.level == .constant { return try applyCoalesced(op) }
      return try applyCoalesced(
        coalesceOperator(scope, fresh.name, args.map { _ in false }, op, args))
    default: break
    }
    throw TlapmBugError()
  }

  func buildLazyScope(_ hyps: [Hyp], _ infos: [LevelInfo]?, _ upto: Int) -> ProofScope? {
    var scope: ProofScope?
    for index in 0..<upto {
      scope = adjoin(scope, hyps[index])
      if let infos { scope?.hypLevel = infos[index] }
    }
    return scope
  }

  func processObligation() throws -> Sequent {
    let deferred = deferredHiddenMap.get(sequent)
    let origLvl = try deferred.map { try getOrigLevelInfos($0.origContext) }
    let keys = sequent.context
    let count = keys.count
    for (index, hyp) in keys.enumerated() {
      let encodedOrig = deferred.map { Int($0.outToOrig[index]) } ?? -1
      if encodedOrig != -1, let origLvl, let deferred {
        if encodedOrig <= -2 {
          origInfos.append(origLvl.infos[-encodedOrig - 2])
          appendUnchanged(hyp)
          continue
        }
        let origIdx = encodedOrig
        if case .fact = hyp.core {
          origInfos.append(origLvl.infos[origIdx])
          appendUnchanged(hyp)
          continue
        }
        if case .defn(var defn) = hyp.core,
          case .operator(let name, let body, let bindSelf) = defn.definition.core,
          !(deferred.isAllNonTemporal && origLvl.hasExcept[origIdx] == 1)
        {
          let origInfo = origLvl.infos[origIdx]
          origInfos.append(origInfo)
          commutedHyps.append(hyp)
          let origLevel = try getOriginalLevelFlat(
            deferred.origContext, origLvl.infos, origIdx, hyp, origInfo.level)
          let level = origLevel ?? origInfo.level
          guard levelNumberPrefixes.indices.contains(level) else { throw TlapmBugError() }
          let renamedDef = defn.definition.with(
            .operator(
              name: getRenamed(levelNumberPrefixes[level], name), body: body,
              shouldBindSelf: bindSelf))
          deferredDefnMeta.set(
            renamedDef, DeferredDefnMeta(table: deferred, outIndex: index, origHyp: hyp))
          defn.definition = renamedDef
          let renamed = hyp.with(.defn(defn))
          renamedHyps.append(renamed)
          finalHyps.append(renamed)
          continue
        }
        // Rare Hidden Defn with Except under non-temporal context: materialize eagerly.
        let materialized = try materializeDeferredHyp(deferred, index, hyp)
        resetLevelScanFlags()
        let origInfo = try getHypLevelInfoFlat(keys, origInfos, index, materialized)
        origInfos.append(origInfo)
        commutedHyps.append(materialized)
        let origLevel = try getOriginalLevelFlat(
          keys, origInfos, index, materialized, origInfo.level)
        let level = origLevel ?? origInfo.level
        guard levelNumberPrefixes.indices.contains(level) else { throw TlapmBugError() }
        let renamed: Hyp
        if case .defn(var defn) = materialized.core,
          case .operator(let name, let body, let bindSelf) = defn.definition.core
        {
          defn.definition = defn.definition.with(
            .operator(
              name: getRenamed(levelNumberPrefixes[level], name), body: body,
              shouldBindSelf: bindSelf))
          renamed = materialized.with(.defn(defn))
        } else {
          renamed = materialized
        }
        renamedHyps.append(renamed)
        finalHyps.append(renamed)
        continue
      }
      try processHyp(keys, index, hyp)
    }
    resetLevelScanFlags()
    _ = try getExprLevelFlat(keys, origInfos, count, sequent.active)
    let activeFlags = levelScanFlags
    let activeNeedsAction = activeFlags & (levelFlagSub | levelFlagUnchanged) != 0
    let activeExpanded =
      activeNeedsAction ? try expandActionAndUnchanged(sequent.active) : sequent.active
    let activeNeedsCommute = activeNeedsAction || activeFlags & levelFlagCommute != 0
    let activeCommuted =
      activeNeedsCommute
      ? try commuteSymbols(buildLazyScope(commutedHyps, origInfos, count), activeExpanded)
      : activeExpanded
    let activeHasBinder = activeNeedsCommute || activeFlags & levelFlagBinder != 0
    let activeHasLetOrSeq = activeFlags & levelFlagLetOrSeq != 0
    let activeRenamed =
      activeHasBinder
      ? activeHasLetOrSeq
        ? try rename(buildLazyScope(renamedHyps, origInfos, count), activeCommuted)
        : try renameSimple(activeCommuted)
      : activeCommuted
    let activeNeedsCoalesce = activeNeedsCommute || activeFlags & levelFlagCoalesce != 0
    let activeFinal =
      activeNeedsCoalesce
      ? try coalesceModal(buildLazyScope(finalHyps, origInfos, count), activeRenamed)
      : activeRenamed
    return Sequent(context: finalHyps, active: activeFinal)
  }

  private func appendUnchanged(_ hyp: Hyp) {
    commutedHyps.append(hyp)
    renamedHyps.append(hyp)
    finalHyps.append(hyp)
  }

  private func processHyp(_ keys: [Hyp], _ index: Int, _ hyp: Hyp) throws {
    resetLevelScanFlags()
    let origInfo = try getHypLevelInfoFlat(keys, origInfos, index, hyp)
    origInfos.append(origInfo)
    if case .fact(let fact) = hyp.core, fact.visibility == .hidden {
      appendUnchanged(hyp)
      return
    }
    if case .fresh(let fresh) = hyp.core, let domain = fresh.domain {
      _ = try getExprLevelFlat(keys, origInfos, index, domain)
    }
    let flags = levelScanFlags
    let needsAction = flags & (levelFlagSub | levelFlagUnchanged) != 0
    let expanded = needsAction ? try mapHyp(hyp, expandActionAndUnchanged, "all") : hyp
    let needsCommute = needsAction || flags & levelFlagCommute != 0
    let commuted =
      needsCommute
      ? try mapHyp(
        expanded,
        { inner in
          try commuteSymbols(self.buildLazyScope(self.commutedHyps, self.origInfos, index), inner)
        }, "all") : expanded
    commutedHyps.append(commuted)
    let hasBinder = needsCommute || flags & levelFlagBinder != 0
    let hasLetOrSeq = flags & levelFlagLetOrSeq != 0
    let renamed = try renameHypFast(
      { self.buildLazyScope(self.renamedHyps, self.origInfos, index) }, commuted,
      getOriginalLevelFlat(keys, origInfos, index, hyp, origInfo.level), hasBinder, hasLetOrSeq)
    renamedHyps.append(renamed)
    let needsCoalesce = needsCommute || flags & levelFlagCoalesce != 0
    let coalesced =
      needsCoalesce
      ? try mapHyp(
        renamed,
        { inner in
          try self.coalesceModal(self.buildLazyScope(self.finalHyps, self.origInfos, index), inner)
        }, "visible") : renamed
    finalHyps.append(coalesced)
  }
}

func getHashName(_ hyps: [Hyp], _ expression: Expr) throws -> String {
  try "h\(getMd5(renderDoc(printExpression(hyps, expression))).prefix(5))"
}

func processObligation(_ sequent: Sequent) throws -> Sequent {
  try PrepActionProcessor(sequent).processObligation()
}
