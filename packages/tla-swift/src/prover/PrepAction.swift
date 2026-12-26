import Foundation

typealias ActionRewrite = (ObligationScope?, Expr) -> Expr

private var actionError: Error?

private func recordActionError(_ error: Error) {
  if actionError == nil { actionError = error }
}

private func takeActionError() throws {
  if let error = actionError {
    actionError = nil
    throw error
  }
}

func setDefnBody(_ definition: Defn, _ body: Expr) -> Defn {
  var copy = definition
  switch definition.kind {
  case .operator(let name, _, let flag):
    copy.kind = .operator(name, body, flag)
  case .bpragma(let name, _, let settings):
    copy.kind = .bpragma(name, body, settings)
  default:
    break
  }
  return copy
}

func setOperatorDefn(_ definition: Defn, name: String, body: Expr) -> Defn {
  var copy = definition
  if case .operator(_, _, let flag) = definition.kind {
    copy.kind = .operator(name, body, flag)
  }
  return copy
}

private func isBuiltinExpr(_ expression: Expr, _ builtins: [ObligationBuiltin]) -> Bool {
  if case .apply(let op, _) = expression.kind, case .internal(let builtin) = op.kind {
    return builtins.contains(builtin)
  }
  return false
}

private let modalBuiltins: Set<ObligationBuiltin> = [
  .prime, .strongPrime, .boxTrue, .boxFalse, .diamond, .leadsto, .enabled, .cdot, .unchanged,
]

private let unaryModals: [ObligationBuiltin] = [
  .prime, .strongPrime, .boxTrue, .boxFalse, .diamond, .enabled, .unchanged,
]

private let binaryModals: [ObligationBuiltin] = [.leadsto, .actplus, .cdot]

private func expandActionOnly(_ expression: Expr) -> Expr {
  if case .sub(let modal, let action0, let subscript0) = expression.kind {
    let action = expandActionOnly(action0)
    let subscriptExpr = expandActionOnly(subscript0)
    let unchanged = applyBuiltin(.unchanged, [subscriptExpr], from: expression)
    if modal == .box {
      return applyBuiltin(.disj, [action, unchanged], from: expression)
    }
    return applyBuiltin(
      .conj, [action, applyBuiltin(.neg, [unchanged], from: expression)], from: expression)
  }
  if case .tsub(let modal, let action0, let subscript0) = expression.kind {
    let action = expandActionOnly(action0)
    let subscriptExpr = expandActionOnly(subscript0)
    let unchanged = applyBuiltin(.unchanged, [subscriptExpr], from: expression)
    let step: Expr
    if modal == .box {
      step = applyBuiltin(.disj, [action, unchanged], from: expression)
    } else {
      step = applyBuiltin(
        .conj, [action, applyBuiltin(.neg, [unchanged], from: expression)], from: expression)
    }
    return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], from: expression)
  }
  return mapChildren(expression, expandActionOnly, hyps: "all")
}

private func expandActionAndUnchanged(_ expression: Expr) -> Expr {
  if case .sub(let modal, let action0, let subscript0) = expression.kind {
    let action = expandActionAndUnchanged(action0)
    let subscriptExpr = expandActionOnly(subscript0)
    let unchanged = rewriteUnchanged(subscriptExpr)
    if modal == .box {
      return applyBuiltin(.disj, [action, unchanged], from: expression)
    }
    return applyBuiltin(
      .conj, [action, applyBuiltin(.neg, [unchanged], from: expression)], from: expression)
  }
  if case .tsub(let modal, let action0, let subscript0) = expression.kind {
    let action = expandActionAndUnchanged(action0)
    let subscriptExpr = expandActionOnly(subscript0)
    let unchanged = rewriteUnchanged(subscriptExpr)
    let step: Expr
    if modal == .box {
      step = applyBuiltin(.disj, [action, unchanged], from: expression)
    } else {
      step = applyBuiltin(
        .conj, [action, applyBuiltin(.neg, [unchanged], from: expression)], from: expression)
    }
    return applyBuiltin(modal == .box ? .boxTrue : .diamond, [step], from: expression)
  }
  if case .apply(let op, let args) = expression.kind, case .internal(let builtin) = op.kind,
    builtin == .unchanged, args.count == 1
  {
    return rewriteUnchanged(expandActionOnly(args[0]))
  }
  return mapChildren(expression, expandActionAndUnchanged, hyps: "all")
}

private func applyModal(_ builtin: ObligationBuiltin, _ expression: Expr) -> Expr {
  applyBuiltin(builtin, [expression], from: expression)
}

private func commutePrime(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
  if case .ix(let index) = expression.kind {
    guard let hypScope = getScopeAt(scope, index - 1) else {
      recordActionError(TlapmBugError())
      return expression
    }
    let hyp = hypScope.hyp
    if case .fresh(_, _, let level, _, _) = hyp.kind, level == .constant { return expression }
    if case .defn(let definition, _, _, _, _) = hyp.kind, isOperatorDefinition(definition) {
      do {
        if try checkHypLevel(hypScope) == 0 { return expression }
      } catch {
        recordActionError(error)
      }
    }
    return applyModal(.prime, expression)
  }
  if isBuiltinExpr(expression, [.enabled]) { return applyModal(.prime, expression) }
  switch expression.kind {
  case .opaque, .sequent, .letExpr:
    return applyModal(.prime, expression)
  case .tquant, .sub, .tsub, .fair:
    recordActionError(TlapmBugError())
    return expression
  default:
    break
  }
  if isBuiltinExpr(
    expression, [.unchanged, .cdot, .leadsto, .actplus, .boxTrue, .boxFalse, .diamond])
  {
    recordActionError(TlapmBugError())
    return expression
  }
  return mapScoped(scope, expression, commutePrime, adjoin)
}

private func getModalCommuter(_ builtin: ObligationBuiltin) -> ActionRewrite {
  let connective: ObligationBuiltin = builtin == .boxTrue ? .conj : .disj
  let quantifier: ObligationQuantifier = builtin == .boxTrue ? .forall : .exists
  func commute(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
    let level: Int
    do {
      level = try getExprLevel(scope, expression)
    } catch {
      recordActionError(error)
      return expression
    }
    if level == 0 { return expression }
    var isDistributed = isBuiltinExpr(expression, [connective])
    if case .quant(let q, _, _) = expression.kind, q == quantifier { isDistributed = true }
    if case .tquant(let q, _, _) = expression.kind, q == quantifier { isDistributed = true }
    return isDistributed ? mapScoped(scope, expression, commute, adjoin) : applyModal(builtin, expression)
  }
  return commute
}

private let actionCommuters: [ObligationBuiltin: ActionRewrite] = [
  .prime: commutePrime,
  .boxTrue: getModalCommuter(.boxTrue),
  .diamond: getModalCommuter(.diamond),
]

private func commuteSymbols(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let op, let args):
    if case .internal(let builtin) = op.kind, let commuter = actionCommuters[builtin] {
      if args.count != 1 {
        recordActionError(TlapmBugError())
        return expression
      }
      return commuter(scope, args[0])
    }
    return mapScoped(scope, expression, commuteSymbols, adjoin, hyps: "all")
  default:
    return mapScoped(scope, expression, commuteSymbols, adjoin, hyps: "all")
  }
}

let LEVEL_PREFIXES: [ObligationLevel: String] = [
  .constant: "CONSTANT", .state: "STATE", .action: "ACTION", .temporal: "TEMPORAL",
  .unknown: "Unknown",
]

let LEVEL_NUMBER_PREFIXES = ["CONSTANT", "STATE", "ACTION", "TEMPORAL"]

private func getRenamed(_ kind: String, _ name: String) -> String {
  "\(kind)_\(name)_"
}

private func flattenTuple(_ expression: Expr) -> [Expr] {
  if case .tuple(let elements) = expression.kind {
    return elements.flatMap(flattenTuple)
  }
  return [expression]
}

private func getOriginalLevelFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ hyp: Hyp, _ computedLevel: Int
) -> Int? {
  guard case .defn(let definition, _, _, _, _) = hyp.kind, isOperatorDefinition(definition),
    let body = definition.body
  else { return nil }
  func exprLevelFlat(_ expression: Expr) -> Int {
    do {
      return try getExprLevelFlat(hyps, infos, hypCount, expression)
    } catch {
      recordActionError(error)
      return computedLevel
    }
  }
  if case .apply(let op, let args) = body.kind, case .internal(let builtin) = op.kind,
    args.count == 1
  {
    if builtin == .prime || builtin == .boxTrue || builtin == .diamond {
      let inner = args[0]
      if isBuiltinExpr(inner, [.unchanged]), case .apply(_, let innerArgs) = inner.kind,
        let first = innerArgs.first
      {
        let items = flattenTuple(first)
        return exprLevelFlat(items.count == 1 ? items[0] : first)
      }
      return exprLevelFlat(inner)
    }
    if builtin == .unchanged {
      let items = flattenTuple(args[0])
      return exprLevelFlat(items.count == 1 ? items[0] : args[0])
    }
  }
  return computedLevel
}

private func renamedBound(
  _ bound: ObligationBound, _ renameDomain: (Expr) -> Expr
) -> ObligationBound {
  var copy = bound
  copy.name = getRenamed(LEVEL_PREFIXES[bound.level] ?? "Unknown", bound.name)
  if case .domain(let expression) = bound.domain {
    copy.domain = .domain(renameDomain(expression))
  }
  return copy
}

private func renameDefn(
  _ scope: ObligationScope?, _ definition: Defn, _ level: Int? = nil
) -> Defn {
  if !isOperatorDefinition(definition) {
    if isPragmaDefinition(definition), let body = definition.body {
      return setDefnBody(definition, rename(scope, body))
    }
    return definition
  }
  guard let definitionBody = definition.body else {
    recordActionError(TlapmBugError())
    return definition
  }
  let body = rename(scope, definitionBody)
  var resolved = level
  if resolved == nil {
    do {
      resolved = try getExprLevel(scope, body)
    } catch {
      recordActionError(error)
      resolved = 0
    }
  }
  let levelNumber = resolved ?? 0
  guard levelNumber >= 0 && levelNumber < LEVEL_NUMBER_PREFIXES.count else {
    recordActionError(TlapmBugError())
    return definition
  }
  let kind = LEVEL_NUMBER_PREFIXES[levelNumber]
  return setOperatorDefn(
    definition, name: getRenamed(kind, definition.name), body: body)
}

private func renameSimple(_ expression: Expr) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .lambda(let params, let body):
    let renamedParams = params.map { param -> ObligationParam in
      var copy = param
      copy.name = getRenamed("Unknown", param.name)
      return copy
    }
    return placeAt(.lambda(renamedParams, renameSimple(body)), from: expression)
  case .tquant(let quantifier, let names, let body):
    return placeAt(.tquant(quantifier, names, renameSimple(body)), from: expression)
  case .choose(let name, let domain, let body):
    let mappedDomain = domain.map(renameSimple)
    return placeAt(
      .choose(
        getRenamed("CONSTANT", name), mappedDomain, renameSimple(body)), from: expression)
  case .setSt(let name, let domain, let body):
    return placeAt(
      .setSt(
        getRenamed("CONSTANT", name), renameSimple(domain), renameSimple(body)), from: expression)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = bounds.map { renamedBound($0, renameSimple) }
    return placeAt(.quant(quantifier, mappedBounds, renameSimple(body)), from: expression)
  case .fcn(let bounds, let body):
    let mappedBounds = bounds.map { renamedBound($0, renameSimple) }
    return placeAt(.fcn(mappedBounds, renameSimple(body)), from: expression)
  case .setOf(let element, let bounds):
    let mappedBounds = bounds.map { renamedBound($0, renameSimple) }
    return placeAt(.setOf(renameSimple(element), mappedBounds), from: expression)
  default:
    return mapChildren(expression, renameSimple, hyps: "all")
  }
}

private func renameHypFast(
  _ getScope: () -> ObligationScope?, _ hyp: Hyp, _ level: Int?, _ hasBinder: Bool,
  _ hasLetOrSeq: Bool
) -> Hyp {
  switch hyp.kind {
  case .fresh(let name, let shape, let levelValue, let domain, let domainVisibility):
    var mappedDomain: Expr? = domain
    if let domain, hasBinder {
      mappedDomain = hasLetOrSeq ? rename(getScope(), domain) : renameSimple(domain)
    }
    return Hyp(
      kind: .fresh(
        name: getRenamed(LEVEL_PREFIXES[levelValue] ?? "Unknown", name), shape: shape,
        level: levelValue, domain: mappedDomain, domainVisibility: domainVisibility),
      location: hyp.location)
  case .flex(let name):
    return Hyp(kind: .flex(getRenamed("VARIABLE", name)), location: hyp.location)
  case .defn(
    let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
    if !isOperatorDefinition(definition) {
      if isPragmaDefinition(definition), visibility != .hidden, hasBinder,
        let definitionBody = definition.body
      {
        let mappedBody = hasLetOrSeq ? rename(getScope(), definitionBody) : renameSimple(definitionBody)
        return Hyp(
          kind: .defn(
            definition: setDefnBody(definition, mappedBody), whereDefined: whereDefined,
            visibility: visibility, isLocal: isLocal, isConstnessUnset: isConstnessUnset),
          location: hyp.location)
      }
      return hyp
    }
    guard let definitionBody = definition.body else {
      recordActionError(TlapmBugError())
      return hyp
    }
    var resolved = level
    if resolved == nil {
      do {
        resolved = try getExprLevel(getScope(), definitionBody)
      } catch {
        recordActionError(error)
        resolved = 0
      }
    }
    let levelNumber = resolved ?? 0
    guard levelNumber >= 0 && levelNumber < LEVEL_NUMBER_PREFIXES.count else {
      recordActionError(TlapmBugError())
      return hyp
    }
    let kind = LEVEL_NUMBER_PREFIXES[levelNumber]
    let body: Expr
    if visibility == .hidden || !hasBinder {
      body = definitionBody
    } else {
      body = hasLetOrSeq ? rename(getScope(), definitionBody) : renameSimple(definitionBody)
    }
    return Hyp(
      kind: .defn(
        definition: setOperatorDefn(definition, name: getRenamed(kind, definition.name), body: body),
        whereDefined: whereDefined, visibility: visibility, isLocal: isLocal,
        isConstnessUnset: isConstnessUnset),
      location: hyp.location)
  case .fact(let expression, let visibility, let time, let useLocation):
    if visibility == .hidden || !hasBinder { return hyp }
    let mapped = hasLetOrSeq ? rename(getScope(), expression) : renameSimple(expression)
    return Hyp(
      kind: .fact(expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
      location: hyp.location)
  }
}

private func renameSequent(_ scope: ObligationScope?, _ sequent: Sequent) -> Sequent {
  let (inner, context) = mapAccumulate(scope, sequent.context) { current, hyp in
    let renamed = renameHyp(current, hyp)
    return (adjoin(current, renamed), renamed)
  }
  return Sequent(context: context, active: rename(inner, sequent.active))
}

private func renameHyp(_ scope: ObligationScope?, _ hyp: Hyp, _ level: Int? = nil) -> Hyp {
  switch hyp.kind {
  case .fresh(let name, let shape, let levelValue, let domain, let domainVisibility):
    return Hyp(
      kind: .fresh(
        name: getRenamed(LEVEL_PREFIXES[levelValue] ?? "Unknown", name), shape: shape,
        level: levelValue, domain: domain.map { rename(scope, $0) },
        domainVisibility: domainVisibility),
      location: hyp.location)
  case .flex(let name):
    return Hyp(kind: .flex(getRenamed("VARIABLE", name)), location: hyp.location)
  case .defn(
    let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
    return Hyp(
      kind: .defn(
        definition: renameDefn(scope, definition, level), whereDefined: whereDefined,
        visibility: visibility, isLocal: isLocal, isConstnessUnset: isConstnessUnset),
      location: hyp.location)
  case .fact(let expression, let visibility, let time, let useLocation):
    return Hyp(
      kind: .fact(
        expression: rename(scope, expression), visibility: visibility, time: time,
        useLocation: useLocation),
      location: hyp.location)
  }
}

private func rename(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
  switch expression.kind {
  case .lambda(let params, let body):
    let renamedParams = params.map { param -> ObligationParam in
      var copy = param
      copy.name = getRenamed("Unknown", param.name)
      return copy
    }
    let inner = adjoinAll(scope, params.map(getParamFresh))
    return placeAt(.lambda(renamedParams, rename(inner, body)), from: expression)
  case .tquant(let quantifier, let names, let body):
    let flexHyps = names.map { Hyp(kind: .flex(getRenamed("VARIABLE", $0))) }
    let inner = adjoinAll(scope, flexHyps)
    return placeAt(.tquant(quantifier, names, rename(inner, body)), from: expression)
  case .choose(let name, let domain, let body):
    let mappedDomain = domain.map { rename(scope, $0) }
    let newName = getRenamed("CONSTANT", name)
    let hyp = mappedDomain.map { getBoundedFresh(newName, $0) } ?? getFresh(newName, .constant)
    return placeAt(
      .choose(newName, mappedDomain, rename(adjoin(scope, hyp), body)), from: expression)
  case .setSt(let name, let domain, let body):
    let mappedDomain = rename(scope, domain)
    let newName = getRenamed("CONSTANT", name)
    let mappedBody = rename(adjoin(scope, getBoundedFresh(newName, mappedDomain)), body)
    return placeAt(.setSt(newName, mappedDomain, mappedBody), from: expression)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = bounds.map { renamedBound($0) { rename(scope, $0) } }
    let inner = adjoinAll(scope, mappedBounds.map(getBoundFresh))
    return placeAt(.quant(quantifier, mappedBounds, rename(inner, body)), from: expression)
  case .fcn(let bounds, let body):
    let mappedBounds = bounds.map { renamedBound($0) { rename(scope, $0) } }
    let inner = adjoinAll(scope, mappedBounds.map(getBoundFresh))
    return placeAt(.fcn(mappedBounds, rename(inner, body)), from: expression)
  case .setOf(let element, let bounds):
    let mappedBounds = bounds.map { renamedBound($0) { rename(scope, $0) } }
    let inner = adjoinAll(scope, mappedBounds.map(getBoundFresh))
    return placeAt(.setOf(rename(inner, element), mappedBounds), from: expression)
  case .letExpr(let definitions, let body):
    let (inner, renamedDefinitions) = mapAccumulate(scope, definitions) {
      current, definition in
      let renamed = renameDefn(current, definition)
      return (adjoin(current, getLocalDefn(renamed)), renamed)
    }
    return placeAt(.letExpr(renamedDefinitions, rename(inner, body)), from: expression)
  case .sequent(let innerSequent):
    return placeAt(.sequent(renameSequent(scope, innerSequent)), from: expression)
  default:
    return mapScoped(scope, expression, rename, adjoin, hyps: "all")
  }
}

private struct DeferredDefnMeta {
  let table: DeferredHiddenTable
  let outIndex: Int
  let origHyp: Hyp
  let commutedHyps: [Hyp]
  let commutedScopes: [ObligationScope?]
  let origInfos: [LevelInfo]
}

private var deferredDefnMeta: [ObjectIdentifier: DeferredDefnMeta] = [:]
private var substitutiveArgsCache: [ObjectIdentifier: [Bool]] = [:]

private func hypDefinition(_ hyp: Hyp) -> Defn? {
  if case .defn(let definition, _, _, _, _) = hyp.kind { return definition }
  return nil
}

private func materializeDefnForSubstitutive(_ meta: DeferredDefnMeta) -> Defn {
  let fallback = hypDefinition(meta.origHyp)
  let materialized: Hyp
  do {
    materialized = try materializeDeferredHyp(meta.table, meta.outIndex, meta.origHyp)
  } catch {
    recordActionError(error)
    return fallback ?? Defn(kind: .recursive("", 0), location: nil)
  }
  guard case .defn(let matDefn, _, _, _, _) = materialized.kind else {
    recordActionError(TlapmBugError())
    return fallback ?? Defn(kind: .recursive("", 0), location: nil)
  }
  let expanded = mapHyp(materialized, expandActionAndUnchanged, "all")
  var cachedScopes = meta.commutedScopes
  let commuted = mapHyp(
    expanded,
    { inner in
      commuteSymbols(
        buildLazyScope(meta.commutedHyps, &cachedScopes, meta.origInfos, meta.outIndex),
        inner)
    },
    "all")
  guard case .defn(let commutedDefn, _, _, _, _) = commuted.kind else {
    recordActionError(TlapmBugError())
    return matDefn
  }
  return commutedDefn
}

private func withFreshDefnIdentity(_ definition: Defn) -> Defn {
  var copy = definition
  copy.identity = DefnIdentity()
  return copy
}

private func getSubstitutiveArgs(_ scope: ObligationScope?, _ definition: Defn) -> [Bool] {
  if let identity = definition.identity,
    let cached = substitutiveArgsCache[ObjectIdentifier(identity)]
  {
    return cached
  }
  var actualDef = definition
  if let identity = definition.identity,
    let meta = deferredDefnMeta[ObjectIdentifier(identity)]
  {
    actualDef = materializeDefnForSubstitutive(meta)
  }
  var result: [Bool] = []
  if isOperatorDefinition(actualDef), let body = actualDef.body,
    case .lambda(let params, let bodyExpression) = body.kind
  {
    let inner = adjoinAll(scope, params.map(getParamFresh))
    result = params.enumerated().map { index, _ in
      isSubstitutive(inner, bodyExpression, index + 1, true)
    }
  }
  if let identity = definition.identity {
    substitutiveArgsCache[ObjectIdentifier(identity)] = result
  }
  return result
}

private struct SubstitutiveState {
  var scope: ObligationScope?
  var index: Int
}

private func isSubstitutive(
  _ scope: ObligationScope?, _ expression: Expr, _ index: Int, _ isInScope: Bool
) -> Bool {
  if case .ix(let ixIndex) = expression.kind { return isInScope || ixIndex != index }
  if case .apply(let op, let args) = expression.kind, case .internal(let builtin) = op.kind {
    if (unaryModals.contains(builtin) && args.count == 1)
      || (binaryModals.contains(builtin) && args.count == 2)
    {
      return args.allSatisfy { isSubstitutive(scope, $0, index, false) }
    }
  }
  if case .sub(_, let action, let subscriptExpr) = expression.kind {
    return isSubstitutive(scope, action, index, false)
      && isSubstitutive(scope, subscriptExpr, index, false)
  }
  if case .apply(let op, let args) = expression.kind, case .ix(let opIndex) = op.kind {
    if let hypScope = getScopeAt(scope, opIndex - 1),
      case .defn(let definition, _, _, _, _) = hypScope.hyp.kind,
      isOperatorDefinition(definition)
    {
      let subArgs = getSubstitutiveArgs(hypScope.rest, definition)
      return args.enumerated().allSatisfy { position, arg in
        guard position < subArgs.count else {
          recordActionError(TlapmBugError())
          return false
        }
        return isSubstitutive(scope, arg, index, subArgs[position])
      }
    }
  }
  var isEverySubstitutive = true
  _ = mapScoped(
    SubstitutiveState(scope: scope, index: index), expression,
    { state, inner in
      if isEverySubstitutive && !isSubstitutive(state.scope, inner, state.index, isInScope) {
        isEverySubstitutive = false
      }
      return inner
    },
    { state, hyp in
      SubstitutiveState(scope: adjoin(state.scope, hyp), index: state.index + 1)
    }, hyps: "all")
  return isEverySubstitutive
}

func getHashName(_ hyps: [Hyp], _ expression: Expr) -> String {
  let text = renderDoc(printExpression(hyps, expression))
  let hash = getMd5(text)
  return "h" + String(hash.prefix(5))
}

private func coalesce(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
  placeAt(.opaque(getHashName(getScopeHyps(scope), expression)), from: expression)
}

private func coalesceOperator(
  _ scope: ObligationScope?, _ name: String, _ substitutive: [Bool], _ from: Expr,
  _ args: [Expr]
) -> Expr {
  var starred: [Expr] = []
  for (position, arg) in args.enumerated() {
    let subIndex = args.count - position - 1
    let substitutiveArg = subIndex >= 0 && subIndex < substitutive.count ? substitutive[subIndex] : false
    var isHidden = substitutiveArg
    if !isHidden {
      do {
        isHidden = try getExprLevel(scope, arg) == 0
      } catch {
        recordActionError(error)
      }
    }
    starred.append(isHidden ? placeAt(.opaque("*"), from: arg) : arg)
  }
  let applied = placeAt(.apply(placeAt(.opaque(name), from: from), starred), from: from)
  return coalesce(scope, applied)
}

private func coalesceExprList(_ scope: ObligationScope?, _ items: [Expr]) -> [Expr] {
  var out: [Expr]? = nil
  for index in items.indices {
    let item = items[index]
    let mapped = coalesceModal(scope, item)
    if mapped !== item {
      if out == nil { out = items }
      out![index] = mapped
    }
  }
  return out ?? items
}

private func coalesceModal(_ scope: ObligationScope?, _ expression: Expr) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply:
    break
  case .list(let bullet, let items):
    let mapped = coalesceExprList(scope, items)
    if exprListIdentical(mapped, items) { return expression }
    return placeAt(.list(bullet, mapped), from: expression)
  case .fcnApp(let function, let args):
    let mappedFunction = coalesceModal(scope, function)
    let mappedArgs = coalesceExprList(scope, args)
    if mappedFunction === function && exprListIdentical(mappedArgs, args) { return expression }
    return placeAt(.fcnApp(mappedFunction, mappedArgs), from: expression)
  case .dot(let inner, let field):
    let mapped = coalesceModal(scope, inner)
    if mapped === inner { return expression }
    return placeAt(.dot(mapped, field), from: expression)
  case .parens(let inner, let form):
    let mapped = coalesceModal(scope, inner)
    if mapped === inner { return expression }
    return placeAt(.parens(mapped, form), from: expression)
  case .with(let inner, let method):
    let mapped = coalesceModal(scope, inner)
    if mapped === inner { return expression }
    return placeAt(.with(mapped, method), from: expression)
  case .setEnum(let elements):
    let mapped = coalesceExprList(scope, elements)
    if exprListIdentical(mapped, elements) { return expression }
    return placeAt(.setEnum(mapped), from: expression)
  case .tuple(let elements):
    let mapped = coalesceExprList(scope, elements)
    if exprListIdentical(mapped, elements) { return expression }
    return placeAt(.tuple(mapped), from: expression)
  case .arrow(let domain, let range):
    let mappedDomain = coalesceModal(scope, domain)
    let mappedRange = coalesceModal(scope, range)
    if mappedDomain === domain && mappedRange === range { return expression }
    return placeAt(.arrow(mappedDomain, mappedRange), from: expression)
  case .ifExpr(let condition, let consequent, let alternative):
    let mappedCondition = coalesceModal(scope, condition)
    let mappedConsequent = coalesceModal(scope, consequent)
    let mappedAlternative = coalesceModal(scope, alternative)
    if mappedCondition === condition && mappedConsequent === consequent
      && mappedAlternative === alternative
    {
      return expression
    }
    return placeAt(
      .ifExpr(mappedCondition, mappedConsequent, mappedAlternative), from: expression)
  default:
    return mapScoped(scope, expression, coalesceModal, adjoin)
  }

  guard case .apply(let op, let args) = expression.kind else { return expression }
  if case .internal(let builtin) = op.kind {
    if (builtin == .prime || builtin == .strongPrime), args.count == 1,
      case .ix(let index) = args[0].kind
    {
      let hyp = getHyp(scope, index)
      switch hyp.kind {
      case .fresh(let name, _, _, _, _), .flex(let name):
        return placeAt(.opaque("\(name)#prime"), from: expression)
      default:
        break
      }
    }
    if modalBuiltins.contains(builtin) { return coalesce(scope, expression) }
    let mappedArgs = coalesceExprList(scope, args)
    if exprListIdentical(mappedArgs, args) { return expression }
    return placeAt(.apply(op, mappedArgs), from: expression)
  }
  guard case .ix(let opIndex) = op.kind else {
    return mapScoped(scope, expression, coalesceModal, adjoin)
  }
  guard let hypScope = getScopeAt(scope, opIndex - 1) else {
    recordActionError(TlapmBugError())
    return expression
  }
  let hyp = hypScope.hyp
  func applyCoalesced(_ applied: Expr) -> Expr {
    var mappedArgs: [Expr] = []
    mappedArgs.reserveCapacity(args.count)
    for arg in args { mappedArgs.append(coalesceModal(scope, arg)) }
    return placeAt(.apply(applied, mappedArgs), from: expression)
  }
  if case .defn(let definition, _, _, _, _) = hyp.kind, isOperatorDefinition(definition) {
    let substitutive = getSubstitutiveArgs(hypScope.rest, definition)
    var isKept = true
    let len = args.count
    for position in 0..<len {
      let subIndex = len - position - 1
      let substitutiveArg =
        subIndex >= 0 && subIndex < substitutive.count ? substitutive[subIndex] : false
      if !substitutiveArg {
        var level = 1
        do {
          level = try getExprLevel(scope, args[position])
        } catch {
          recordActionError(error)
        }
        if level != 0 {
          isKept = false
          break
        }
      }
    }
    if isKept {
      let mappedArgs = coalesceExprList(scope, args)
      if exprListIdentical(mappedArgs, args) { return expression }
      return placeAt(.apply(op, mappedArgs), from: expression)
    }
    return applyCoalesced(coalesceOperator(scope, definition.name, substitutive, op, args))
  }
  if case .defn(let definition, _, _, _, _) = hyp.kind, case .recursive = definition.kind {
    return applyCoalesced(op)
  }
  if case .flex = hyp.kind {
    let mappedArgs = coalesceExprList(scope, args)
    if exprListIdentical(mappedArgs, args) { return expression }
    return placeAt(.apply(op, mappedArgs), from: expression)
  }
  if case .fresh(let name, _, let level, _, _) = hyp.kind {
    if level == .constant { return applyCoalesced(op) }
    return applyCoalesced(coalesceOperator(scope, name, args.map { _ in false }, op, args))
  }
  recordActionError(TlapmBugError())
  return expression
}

private func buildLazyScope(
  _ hyps: [Hyp], _ cached: inout [ObligationScope?], _ infos: [LevelInfo]?, _ upto: Int
) -> ObligationScope? {
  if upto == 0 { return nil }
  var known = upto - 1
  while known >= 0 && cached[known] == nil { known -= 1 }
  var scope: ObligationScope? = known >= 0 ? cached[known] : nil
  var index = known + 1
  while index < upto {
    scope = adjoin(scope, hyps[index])
    if let infos, index < infos.count { scope?.hypLevel = infos[index] }
    cached[index] = scope
    index += 1
  }
  return scope
}

func processObligation(_ sequent: Sequent) throws -> Sequent {
  let deferred = getDeferredHiddenTable(sequent)
  var origLvl: (infos: [LevelInfo], hasExcept: [UInt8])? = nil
  if let deferred { origLvl = try getOrigLevelInfos(deferred.origContext) }
  let keys = sequent.context
  let count = keys.count

  var origInfos: [LevelInfo] = []
  origInfos.reserveCapacity(count)
  var commutedHyps: [Hyp] = []
  var commutedScopes = [ObligationScope?](repeating: nil, count: count)
  var renamedHyps: [Hyp] = []
  var renamedScopes = [ObligationScope?](repeating: nil, count: count)
  var coalescedScopes = [ObligationScope?](repeating: nil, count: count)
  var finalHyps: [Hyp] = []
  commutedHyps.reserveCapacity(count)
  renamedHyps.reserveCapacity(count)
  finalHyps.reserveCapacity(count)

  for index in 0..<count {
    let hyp = keys[index]
    let encodedOrig = deferred?.outToOrig[index] ?? -1
    if encodedOrig != -1, let deferred, let origLvl {
      if encodedOrig <= -2 {
        let origIdx = -encodedOrig - 2
        origInfos.append(origLvl.infos[origIdx])
        commutedHyps.append(hyp)
        renamedHyps.append(hyp)
        finalHyps.append(hyp)
        continue
      }
      let origIdx = encodedOrig
      if case .fact = hyp.kind {
        origInfos.append(origLvl.infos[origIdx])
        commutedHyps.append(hyp)
        renamedHyps.append(hyp)
        finalHyps.append(hyp)
        continue
      }
      if case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset) =
        hyp.kind,
        isOperatorDefinition(definition),
        !(deferred.isAllNonTemporal && origLvl.hasExcept[origIdx] == 1),
        let definitionBody = definition.body
      {
        let origInfo = origLvl.infos[origIdx]
        origInfos.append(origInfo)
        commutedHyps.append(hyp)
        let origLevel = getOriginalLevelFlat(
          deferred.origContext, origLvl.infos, origIdx, hyp, origInfo.level)
        let levelNumber = origLevel ?? origInfo.level
        guard levelNumber >= 0 && levelNumber < LEVEL_NUMBER_PREFIXES.count else {
          recordActionError(TlapmBugError())
          return sequent
        }
        let kind = LEVEL_NUMBER_PREFIXES[levelNumber]
        let renamedDef = withFreshDefnIdentity(
          setOperatorDefn(definition, name: getRenamed(kind, definition.name), body: definitionBody))
        if let identity = renamedDef.identity {
          deferredDefnMeta[ObjectIdentifier(identity)] = DeferredDefnMeta(
            table: deferred, outIndex: index, origHyp: hyp, commutedHyps: commutedHyps,
            commutedScopes: commutedScopes, origInfos: origInfos)
        }
        let renamed = Hyp(
          kind: .defn(
            definition: renamedDef, whereDefined: whereDefined, visibility: visibility,
            isLocal: isLocal, isConstnessUnset: isConstnessUnset),
          location: hyp.location)
        renamedHyps.append(renamed)
        finalHyps.append(renamed)
        continue
      }
      let materialized = try materializeDeferredHyp(deferred, index, hyp)
      resetLevelScanFlags()
      let origInfo = try getHypLevelInfoFlat(keys, origInfos, index, materialized)
      origInfos.append(origInfo)
      commutedHyps.append(materialized)
      let origLevel = getOriginalLevelFlat(keys, origInfos, index, materialized, origInfo.level)
      let levelNumber = origLevel ?? origInfo.level
      guard levelNumber >= 0 && levelNumber < LEVEL_NUMBER_PREFIXES.count else {
        recordActionError(TlapmBugError())
        return sequent
      }
      let kind = LEVEL_NUMBER_PREFIXES[levelNumber]
      var renamed = materialized
      if case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset) =
        materialized.kind,
        isOperatorDefinition(definition), let definitionBody = definition.body
      {
        renamed = Hyp(
          kind: .defn(
            definition: setOperatorDefn(
              definition, name: getRenamed(kind, definition.name), body: definitionBody),
            whereDefined: whereDefined, visibility: visibility, isLocal: isLocal,
            isConstnessUnset: isConstnessUnset),
          location: materialized.location)
      }
      renamedHyps.append(renamed)
      finalHyps.append(renamed)
      continue
    }

    resetLevelScanFlags()
    let origInfo = try getHypLevelInfoFlat(keys, origInfos, index, hyp)
    origInfos.append(origInfo)

    if case .fact(_, let visibility, _, _) = hyp.kind, visibility == .hidden {
      commutedHyps.append(hyp)
      renamedHyps.append(hyp)
      finalHyps.append(hyp)
      continue
    }

    if case .fresh(_, _, _, let domain?, _) = hyp.kind {
      _ = try getExprLevelFlat(keys, origInfos, index, domain)
    }
    let flags = levelScanFlags

    let needsAction = (flags & (LEVEL_FLAG_SUB | LEVEL_FLAG_UNCHANGED)) != 0
    let expanded = needsAction ? mapHyp(hyp, expandActionAndUnchanged, "all") : hyp

    let needsCommute = needsAction || (flags & LEVEL_FLAG_COMMUTE) != 0
    let commuted: Hyp
    if needsCommute {
      let scope = buildLazyScope(commutedHyps, &commutedScopes, origInfos, index)
      commuted = mapHyp(expanded, { inner in commuteSymbols(scope, inner) }, "all")
    } else {
      commuted = expanded
    }
    commutedHyps.append(commuted)

    let hasBinder = needsCommute || (flags & LEVEL_FLAG_BINDER) != 0
    let hasLetOrSeq = (flags & LEVEL_FLAG_LET_OR_SEQ) != 0
    let renamed = renameHypFast(
      { buildLazyScope(renamedHyps, &renamedScopes, origInfos, index) },
      commuted,
      getOriginalLevelFlat(keys, origInfos, index, hyp, origInfo.level),
      hasBinder,
      hasLetOrSeq)
    renamedHyps.append(renamed)

    let needsCoalesce = needsCommute || (flags & LEVEL_FLAG_COALESCE) != 0
    let coalesced: Hyp
    if needsCoalesce {
      let scope = buildLazyScope(finalHyps, &coalescedScopes, origInfos, index)
      coalesced = mapHyp(renamed, { inner in coalesceModal(scope, inner) }, "visible")
    } else {
      coalesced = renamed
    }
    finalHyps.append(coalesced)
  }

  resetLevelScanFlags()
  _ = try getExprLevelFlat(keys, origInfos, count, sequent.active)
  let activeFlags = levelScanFlags

  let activeNeedsAction = (activeFlags & (LEVEL_FLAG_SUB | LEVEL_FLAG_UNCHANGED)) != 0
  let activeExpanded = activeNeedsAction ? expandActionAndUnchanged(sequent.active) : sequent.active
  let activeNeedsCommute = activeNeedsAction || (activeFlags & LEVEL_FLAG_COMMUTE) != 0
  let activeCommuted: Expr
  if activeNeedsCommute {
    activeCommuted = commuteSymbols(
      buildLazyScope(commutedHyps, &commutedScopes, origInfos, count), activeExpanded)
  } else {
    activeCommuted = activeExpanded
  }
  let activeHasBinder = activeNeedsCommute || (activeFlags & LEVEL_FLAG_BINDER) != 0
  let activeHasLetOrSeq = (activeFlags & LEVEL_FLAG_LET_OR_SEQ) != 0
  let activeRenamed: Expr
  if activeHasBinder {
    if activeHasLetOrSeq {
      activeRenamed = rename(
        buildLazyScope(renamedHyps, &renamedScopes, origInfos, count), activeCommuted)
    } else {
      activeRenamed = renameSimple(activeCommuted)
    }
  } else {
    activeRenamed = activeCommuted
  }
  let activeNeedsCoalesce = activeNeedsCommute || (activeFlags & LEVEL_FLAG_COALESCE) != 0
  let activeFinal: Expr
  if activeNeedsCoalesce {
    activeFinal = coalesceModal(
      buildLazyScope(finalHyps, &coalescedScopes, origInfos, count), activeRenamed)
  } else {
    activeFinal = activeRenamed
  }

  try takeActionError()
  return Sequent(context: finalHyps, active: activeFinal)
}
