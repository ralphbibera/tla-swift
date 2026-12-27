import Foundation

private let factTagUnknown: UInt8 = 0
private let factTagSequent: UInt8 = 1
private let factTagList: UInt8 = 2
private let factTagQuant: UInt8 = 3
private let factTagApplyEq: UInt8 = 4
private let factTagApplyMem: UInt8 = 5
private let factTagApplyNeg: UInt8 = 6
private let factTagApplyConj: UInt8 = 7
private let factTagApplyDisj: UInt8 = 8
private let factTagApplyImplies: UInt8 = 9
private let factTagApplyEquiv: UInt8 = 10
private let factTagApplyInternalOther: UInt8 = 11
private let factTagApplyNonInternal: UInt8 = 12
private let factTagIx: UInt8 = 13
private let factTagInternal: UInt8 = 14
private let factTagOther: UInt8 = 15

func isTemporalBuiltin(_ builtin: ObligationBuiltin) -> Bool {
  switch builtin {
  case .boxTrue, .boxFalse, .diamond, .actplus, .leadsto, .cdot: return true
  default: return false
  }
}

func getAccess(_ base: Expr, _ point: ExceptPoint) -> Expr {
  switch point {
  case .dot(let field):
    return placeAt(.dot(base, field), from: base)
  case .apply(let expression):
    return placeAt(.fcnApp(base, [expression]), from: base)
  }
}

func getRecordField(_ record: Expr, _ point: ExceptPoint) -> ObligationField? {
  let name: String?
  switch point {
  case .dot(let field):
    name = field
  case .apply(let expression):
    if case .string(let value) = expression.kind {
      name = value
    } else {
      name = nil
    }
  }
  guard case .record(let fields) = record.kind, let name else { return nil }
  return fields.first { $0.name == name }
}

func getExpandedExprTag(_ expression: Expr) -> UInt8 {
  var expr = expression
  while case .parens(let inner, _) = expr.kind { expr = inner }
  switch expr.kind {
  case .sequent: return factTagSequent
  case .list: return factTagList
  case .quant: return factTagQuant
  case .ix: return factTagIx
  case .internal: return factTagInternal
  case .apply(let op, _):
    if case .internal(let builtin) = op.kind {
      switch builtin {
      case .eq: return factTagApplyEq
      case .mem: return factTagApplyMem
      case .neg: return factTagApplyNeg
      case .conj: return factTagApplyConj
      case .disj: return factTagApplyDisj
      case .implies: return factTagApplyImplies
      case .equiv: return factTagApplyEquiv
      default: return factTagApplyInternalOther
      }
    }
    return factTagApplyNonInternal
  default: return factTagOther
  }
}

func getRawFactTag(_ rawExpr: Expr, _ origIdx: Int, _ rawExprs: [Expr?]) -> UInt8 {
  var current = rawExpr
  var curIndex = origIdx
  while true {
    while case .parens(let inner, _) = current.kind { current = inner }
    if case .letExpr = current.kind { return factTagUnknown }
    if case .except = current.kind { return factTagUnknown }
    if case .ix(let index) = current.kind {
      let slot = curIndex - index
      if slot < 0 { return factTagIx }
      guard let next = rawExprs[slot] else { return factTagIx }
      current = next
      curIndex = slot
      continue
    }
    if case .apply(let op, let args) = current.kind {
      if args.isEmpty { return factTagUnknown }
      if case .internal = op.kind { return getExpandedExprTag(current) }
      if case .ix = op.kind {
        var cur: Expr? = op
        var opIdx = curIndex
        while let candidate = cur, case .ix(let index) = candidate.kind {
          let slot = opIdx - index
          if slot < 0 { return factTagApplyNonInternal }
          cur = rawExprs[slot]
          opIdx = slot
        }
        guard let candidate = cur else { return factTagApplyNonInternal }
        if case .lambda(let params, let body0) = candidate.kind, params.count == args.count {
          var body = body0
          while case .parens(let inner, _) = body.kind { body = inner }
          if case .sequent = body.kind { return factTagSequent }
        }
        return factTagUnknown
      }
      return factTagUnknown
    }
    return getExpandedExprTag(current)
  }
}

func isUnbounded(_ bound: ObligationBound) -> Bool {
  if case .noDomain = bound.domain { return true }
  return false
}

func extractEqualities(_ expression: Expr) -> ([Expr], Expr?) {
  if case .list(let bullet, let items) = expression.kind,
    bullet == .and || bullet == .refs
  {
    var equalities: [Expr] = []
    var rest: [Expr] = []
    for item in items {
      let part = extractEqualities(item)
      equalities.append(contentsOf: part.0)
      if let remainder = part.1 { rest.append(remainder) }
    }
    if rest.count <= 1 { return (equalities, rest.first) }
    return (equalities, placeAt(.list(.and, rest), from: expression))
  }
  if case .apply(let op, let args) = expression.kind, case .internal(let builtin) = op.kind {
    if builtin == .conj && args.count == 2 {
      let left = extractEqualities(args[0])
      let right = extractEqualities(args[1])
      let equalities = left.0 + right.0
      if let leftRest = left.1, let rightRest = right.1 {
        return (equalities, placeAt(.apply(op, [leftRest, rightRest]), from: expression))
      }
      return (equalities, left.1 ?? right.1)
    }
    if builtin == .eq { return ([expression], nil) }
  }
  if case .internal(let builtin) = expression.kind, builtin == .true { return ([], nil) }
  if case .quant(let quantifier, let bounds, let body) = expression.kind,
    quantifier == .forall, bounds.allSatisfy(isUnbounded)
  {
    let extracted = extractEqualities(body)
    func quantify(_ inner: Expr, _ from: Expr) -> Expr {
      placeAt(.quant(.forall, bounds, inner), from: from)
    }
    return (
      extracted.0.map { quantify($0, $0) },
      extracted.1.map { quantify($0, expression) }
    )
  }
  return ([], expression)
}

private var scanHasTemporal = false
private var scanHasExcept = false
private var scanError: Error?

private func recordScanError(_ error: Error) {
  if scanError == nil { scanError = error }
}

private func takeScanError() throws {
  if let error = scanError {
    scanError = nil
    throw error
  }
}

func isPragmaDefinition(_ definition: Defn) -> Bool {
  if case .bpragma = definition.kind { return true }
  return false
}

func isOperatorDefinition(_ definition: Defn) -> Bool {
  if case .operator = definition.kind { return true }
  return false
}

func expandDefs(_ sequent: Sequent, _ isPragmaExpanded: Bool = true) throws -> Sequent {
  let keys = sequent.context
  let count = keys.count
  var outPos = [Int](repeating: 0, count: count)
  var exprs = [ExprKind?](repeating: nil, count: count)
  var rawExprs = [Expr?](repeating: nil, count: count)
  var context: [Hyp] = []
  var outLen = 0
  var isIdentity = true

  for index in 0..<count {
    let hyp = keys[index]
    let sub = Substitution.table(
      TableSubstitution(
        inLen: index, outLen: outLen, outPos: outPos, exprs: exprs, rawExprs: rawExprs,
        tailDelta: outLen - index, isIdentity: isIdentity))
    var expands = false
    if case .defn(let definition, _, let visibility, _, _) = hyp.kind {
      expands =
        (isPragmaExpanded && isPragmaDefinition(definition))
        || (isOperatorDefinition(definition) && visibility == .visible)
      if expands {
        outPos[index] = ~outLen
        rawExprs[index] = definition.body
        exprs[index] = nil
        isIdentity = false
        continue
      }
    }
    let mapped = isIdentity ? hyp : try substituteHyp(sub, hyp)
    outPos[index] = outLen
    rawExprs[index] = nil
    exprs[index] = nil
    outLen += 1
    context.append(mapped)
  }

  let finalSub = Substitution.table(
    TableSubstitution(
      inLen: count, outLen: outLen, outPos: outPos, exprs: exprs, rawExprs: rawExprs,
      tailDelta: outLen - count, isIdentity: isIdentity))
  let active = isIdentity ? sequent.active : try substituteExpr(finalSub, sequent.active)
  return Sequent(context: context, active: active)
}

private func scanExprList(_ items: [Expr]) -> [Expr] {
  var out: [Expr]? = nil
  for index in items.indices {
    let item = items[index]
    let mapped = scanAndNormalizeLet(item)
    if mapped !== item {
      if out == nil { out = items }
      out![index] = mapped
    }
  }
  return out ?? items
}

private func scanBounds(_ bounds: [ObligationBound]) -> [ObligationBound] {
  var out: [ObligationBound]? = nil
  for index in bounds.indices {
    let bound = bounds[index]
    guard case .domain(let expression) = bound.domain else { continue }
    let mapped = scanAndNormalizeLet(expression)
    if mapped !== expression {
      if out == nil { out = bounds }
      var copy = bound
      copy.domain = .domain(mapped)
      out![index] = copy
    }
  }
  return out ?? bounds
}

private func isHiddenHyp(_ hyp: Hyp) -> Bool {
  switch hyp.kind {
  case .fact(_, let visibility, _, _), .defn(_, _, let visibility, _, _):
    return visibility == .hidden
  default:
    return false
  }
}

func exprListIdentical(_ left: [Expr], _ right: [Expr]) -> Bool {
  left.count == right.count && left.elementsEqual(right) { $0 === $1 }
}

private func boundsDomainsIdentical(_ left: [ObligationBound], _ right: [ObligationBound]) -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    switch (left[index].domain, right[index].domain) {
    case (.noDomain, .noDomain), (.ditto, .ditto):
      continue
    case (.domain(let l), .domain(let r)):
      if l !== r { return false }
    default:
      return false
    }
  }
  return true
}

func scanAndNormalizeLet(_ expression: Expr) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let op, let args):
    if case .internal(let builtin) = op.kind {
      if isTemporalBuiltin(builtin) { scanHasTemporal = true }
      let mappedArgs = scanExprList(args)
      if exprListIdentical(mappedArgs, args) { return expression }
      return placeAt(.apply(op, mappedArgs), from: expression)
    }
    let mappedOp = scanAndNormalizeLet(op)
    let mappedArgs = scanExprList(args)
    if mappedOp === op && exprListIdentical(mappedArgs, args) { return expression }
    return placeAt(.apply(mappedOp, mappedArgs), from: expression)
  case .fcnApp(let function, let args):
    let mappedFunction = scanAndNormalizeLet(function)
    let mappedArgs = scanExprList(args)
    if mappedFunction === function && exprListIdentical(mappedArgs, args) { return expression }
    return placeAt(.fcnApp(mappedFunction, mappedArgs), from: expression)
  case .list(let bullet, let items):
    let mappedItems = scanExprList(items)
    if exprListIdentical(mappedItems, items) { return expression }
    return placeAt(.list(bullet, mappedItems), from: expression)
  case .setEnum(let elements):
    let mapped = scanExprList(elements)
    if exprListIdentical(mapped, elements) { return expression }
    return placeAt(.setEnum(mapped), from: expression)
  case .tuple(let elements):
    let mapped = scanExprList(elements)
    if exprListIdentical(mapped, elements) { return expression }
    return placeAt(.tuple(mapped), from: expression)
  case .dot(let inner, let field):
    let mapped = scanAndNormalizeLet(inner)
    if mapped === inner { return expression }
    return placeAt(.dot(mapped, field), from: expression)
  case .parens(let inner, let form):
    let mapped = scanAndNormalizeLet(inner)
    if mapped === inner { return expression }
    return placeAt(.parens(mapped, form), from: expression)
  case .with(let inner, let method):
    let mapped = scanAndNormalizeLet(inner)
    if mapped === inner { return expression }
    return placeAt(.with(mapped, method), from: expression)
  case .arrow(let domain, let range):
    let mappedDomain = scanAndNormalizeLet(domain)
    let mappedRange = scanAndNormalizeLet(range)
    if mappedDomain === domain && mappedRange === range { return expression }
    return placeAt(.arrow(mappedDomain, mappedRange), from: expression)
  case .ifExpr(let condition, let consequent, let alternative):
    let mappedCondition = scanAndNormalizeLet(condition)
    let mappedConsequent = scanAndNormalizeLet(consequent)
    let mappedAlternative = scanAndNormalizeLet(alternative)
    if mappedCondition === condition && mappedConsequent === consequent
      && mappedAlternative === alternative
    {
      return expression
    }
    return placeAt(
      .ifExpr(mappedCondition, mappedConsequent, mappedAlternative), from: expression)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = scanBounds(bounds)
    let mappedBody = scanAndNormalizeLet(body)
    if boundsDomainsIdentical(mappedBounds, bounds) && mappedBody === body { return expression }
    return placeAt(.quant(quantifier, mappedBounds, mappedBody), from: expression)
  case .fcn(let bounds, let body):
    let mappedBounds = scanBounds(bounds)
    let mappedBody = scanAndNormalizeLet(body)
    if boundsDomainsIdentical(mappedBounds, bounds) && mappedBody === body { return expression }
    return placeAt(.fcn(mappedBounds, mappedBody), from: expression)
  case .setSt(let name, let domain, let body):
    let mappedDomain = scanAndNormalizeLet(domain)
    let mappedBody = scanAndNormalizeLet(body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return placeAt(.setSt(name, mappedDomain, mappedBody), from: expression)
  case .setOf(let element, let bounds):
    let mappedBounds = scanBounds(bounds)
    let mappedElement = scanAndNormalizeLet(element)
    if boundsDomainsIdentical(mappedBounds, bounds) && mappedElement === element { return expression }
    return placeAt(.setOf(mappedElement, mappedBounds), from: expression)
  case .lambda(let params, let body):
    let mapped = scanAndNormalizeLet(body)
    if mapped === body { return expression }
    return placeAt(.lambda(params, mapped), from: expression)
  case .tquant(let quantifier, let names, let body):
    let mapped = scanAndNormalizeLet(body)
    if mapped === body { return expression }
    return placeAt(.tquant(quantifier, names, mapped), from: expression)
  case .tsub:
    scanHasTemporal = true
    return mapChildren(expression, scanAndNormalizeLet)
  case .fair:
    scanHasTemporal = true
    return mapChildren(expression, scanAndNormalizeLet)
  case .except:
    scanHasExcept = true
    return mapChildren(expression, scanAndNormalizeLet)
  case .letExpr(let definitions, let body):
    guard let definition = definitions.first else { return scanAndNormalizeLet(body) }
    switch definition.kind {
    case .operator, .bpragma:
      break
    case .instance:
      recordScanError(
        TlaProofError(
          "Found INSTANCE in Expr.Elab.let_normalize, all INSTANCE statements have been replaced with definitions in Module.Elab "
        ))
      return expression
    default:
      recordScanError(TlaProofError("Expr.Elab.let_normalize"))
      return expression
    }
    guard let definitionBody = definition.body else {
      recordScanError(TlapmBugError())
      return expression
    }
    let operatorExpr = scanAndNormalizeLet(definitionBody)
    let rest = placeAt(.letExpr(Array(definitions.dropFirst()), body), from: expression)
    do {
      let substituted = try substituteExpr(consSubstitution(operatorExpr, shift(0)), rest)
      return scanAndNormalizeLet(substituted)
    } catch {
      recordScanError(error)
      return expression
    }
  case .sequent(let sequentExpr):
    let oldContext = sequentExpr.context
    var context = oldContext
    for index in oldContext.indices {
      let hyp = oldContext[index]
      let savedTemporal = scanHasTemporal
      let isHidden = isHiddenHyp(hyp)
      let mapped = mapHyp(hyp, scanAndNormalizeLet, "all")
      if isHidden { scanHasTemporal = savedTemporal }
      context[index] = mapped
    }
    let active = scanAndNormalizeLet(sequentExpr.active)
    return placeAt(.sequent(Sequent(context: context, active: active)), from: expression)
  default:
    return mapChildren(expression, scanAndNormalizeLet)
  }
}

private func isSameHeadRecorded(_ left: ExceptPoint, _ right: ExceptPoint) -> Bool {
  switch left {
  case .dot(let field):
    if case .dot(let rightField) = right { return field == rightField }
    return false
  case .apply(let leftExpression):
    guard case .apply(let rightExpression) = right else { return false }
    do {
      return try isEqualExpr(leftExpression, rightExpression)
    } catch {
      recordScanError(error)
      return false
    }
  }
}

private func normalizeExcept(_ expression: Expr) -> Expr {
  guard case .except(let function, let specs) = expression.kind else {
    return mapChildren(expression, normalizeExcept)
  }

  func select(_ base: Expr, _ point: ExceptPoint) -> Expr {
    if let field = getRecordField(base, point) { return field.value }
    return getAccess(base, point)
  }

  func update(_ base: Expr, _ point: ExceptPoint, _ value: Expr) -> Expr {
    if case .record(let fields) = base.kind, let field = getRecordField(base, point) {
      let mapped = fields.map { entry in
        entry.name == field.name ? ObligationField(name: entry.name, value: value) : entry
      }
      return placeAt(.record(mapped), from: base)
    }
    return placeAt(.except(base, [ExceptSpec(trail: [point], value: value)]), from: expression)
  }

  func apply(_ base: Expr, _ currentSpecs: [ExceptSpec]) -> Expr {
    guard let first = currentSpecs.first else { return base }
    if first.trail.isEmpty { return apply(first.value, Array(currentSpecs.dropFirst())) }
    let head = first.trail[0]
    let end = currentSpecs.firstIndex { spec in
      spec.trail.isEmpty || !isSameHeadRecorded(spec.trail[0], head)
    }
    let count = end ?? currentSpecs.count
    let tails = currentSpecs[0..<count].map {
      ExceptSpec(trail: Array($0.trail.dropFirst()), value: $0.value)
    }
    let updated = update(base, head, apply(select(base, head), tails))
    return apply(updated, Array(currentSpecs[count...]))
  }

  let mappedFunction = normalizeExcept(function)
  let mappedSpecs = mapExceptSpecs(specs, normalizeExcept)
  return apply(mappedFunction, mappedSpecs)
}

func normalizeSequent(_ sequent: Sequent) throws -> Sequent {
  let keys = sequent.context
  let count = keys.count

  var letHyps: [Hyp] = []
  var hasExcepts: [Bool] = []
  letHyps.reserveCapacity(count)
  hasExcepts.reserveCapacity(count)

  var isContextNonTemporal = true
  for hyp in keys {
    let isHidden = isHiddenHyp(hyp)
    scanHasTemporal = false
    scanHasExcept = false
    let mapped = mapHyp(hyp, scanAndNormalizeLet, "all")
    if !isHidden && scanHasTemporal { isContextNonTemporal = false }
    letHyps.append(mapped)
    hasExcepts.append(scanHasExcept)
  }

  scanHasTemporal = false
  scanHasExcept = false
  let active = scanAndNormalizeLet(sequent.active)
  let activeHasExcept = scanHasExcept
  let isAllNonTemporal = isContextNonTemporal && !scanHasTemporal

  var finalContext = letHyps
  if isAllNonTemporal {
    var copied: [Hyp]? = nil
    for index in 0..<count {
      if !hasExcepts[index] { continue }
      let normalized = mapHyp(letHyps[index], normalizeExcept, "all")
      if copied == nil { copied = letHyps }
      copied![index] = normalized
    }
    if let copied { finalContext = copied }
  }

  try takeScanError()
  if isAllNonTemporal {
    return Sequent(
      context: finalContext,
      active: activeHasExcept ? normalizeExcept(active) : active)
  }
  return Sequent(context: letHyps, active: active)
}

final class DeferredHiddenTable {
  let origContext: [Hyp]
  let outPos: [Int]
  let rawExprs: [Expr?]
  let exprs: [ExprKind?]
  let outToOrig: [Int]
  let factTags: [UInt8]
  let isAllNonTemporal: Bool

  init(
    origContext: [Hyp], outPos: [Int], rawExprs: [Expr?], exprs: [ExprKind?],
    outToOrig: [Int], factTags: [UInt8], isAllNonTemporal: Bool
  ) {
    self.origContext = origContext
    self.outPos = outPos
    self.rawExprs = rawExprs
    self.exprs = exprs
    self.outToOrig = outToOrig
    self.factTags = factTags
    self.isAllNonTemporal = isAllNonTemporal
  }
}

private var deferredHiddenTables: [ObjectIdentifier: DeferredHiddenTable] = [:]

func getDeferredHiddenTable(_ sequent: Sequent) -> DeferredHiddenTable? {
  guard let identity = sequent.identity else { return nil }
  return deferredHiddenTables[ObjectIdentifier(identity)]
}

func getOrigLevelInfos(_ origContext: [Hyp]) throws -> (infos: [LevelInfo], hasExcept: [UInt8]) {
  let count = origContext.count
  var infos = [LevelInfo]()
  infos.reserveCapacity(count)
  var hasExcept = [UInt8](repeating: 0, count: count)
  for index in 0..<count {
    resetLevelScanFlags()
    let hyp = origContext[index]
    var info = try getHypLevelInfoFlat(origContext, infos, index, hyp)
    if (levelScanFlags & LEVEL_FLAG_LET) != 0, case .defn = hyp.kind {
      let letNormalized = mapHyp(hyp, scanAndNormalizeLet, "all")
      resetLevelScanFlags()
      info = try getHypLevelInfoFlat(origContext, infos, index, letNormalized)
    }
    infos.append(info)
    hasExcept[index] = (levelScanFlags & LEVEL_FLAG_EXCEPT) != 0 ? 1 : 0
  }
  try takeScanError()
  return (infos, hasExcept)
}

func materializeDeferredHyp(_ table: DeferredHiddenTable, _ outIndex: Int, _ hyp: Hyp) throws
  -> Hyp
{
  let origIndex = table.outToOrig[outIndex]
  if origIndex < 0 { return hyp }
  var mapped = hyp
  if outIndex != origIndex {
    let sub = Substitution.table(
      TableSubstitution(
        inLen: origIndex, outLen: outIndex, outPos: table.outPos, exprs: table.exprs,
        rawExprs: table.rawExprs, tailDelta: outIndex - origIndex, isIdentity: false))
    mapped = try substituteHyp(sub, hyp)
  }
  scanHasExcept = false
  mapped = mapHyp(mapped, scanAndNormalizeLet, "all")
  if table.isAllNonTemporal && scanHasExcept {
    mapped = mapHyp(mapped, normalizeExcept, "all")
  }
  try takeScanError()
  return mapped
}

private func exprKindTag(_ kind: ExprKind) -> Int {
  switch kind {
  case .ix: return 0
  case .opaque: return 1
  case .internal: return 2
  case .lambda: return 3
  case .sequent: return 4
  case .bang: return 5
  case .apply: return 6
  case .with: return 7
  case .ifExpr: return 8
  case .list: return 9
  case .letExpr: return 10
  case .quant: return 11
  case .tquant: return 12
  case .choose: return 13
  case .setSt: return 14
  case .setOf: return 15
  case .setEnum: return 16
  case .product: return 17
  case .tuple: return 18
  case .fcn: return 19
  case .fcnApp: return 20
  case .arrow: return 21
  case .rect: return 22
  case .record: return 23
  case .except: return 24
  case .dot: return 25
  case .sub: return 26
  case .tsub: return 27
  case .fair: return 28
  case .caseExpr: return 29
  case .string: return 30
  case .num: return 31
  case .at: return 32
  case .parens: return 33
  }
}

private func hypKindTag(_ kind: HypKind) -> Int {
  switch kind {
  case .fresh: return 0
  case .flex: return 1
  case .defn: return 2
  case .fact: return 3
  }
}

private func defnKindTag(_ kind: DefnKind) -> Int {
  switch kind {
  case .recursive: return 0
  case .operator: return 1
  case .instance: return 2
  case .bpragma: return 3
  }
}

private func boundDomainTag(_ domain: ObligationBoundDomain) -> Int {
  switch domain {
  case .noDomain: return 0
  case .domain: return 1
  case .ditto: return 2
  }
}

func normalizeExpandFast(_ sequent: Sequent) throws -> Sequent {
  let keys = sequent.context
  let count = keys.count
  var outPos = [Int](repeating: 0, count: count)
  var exprs = [ExprKind?](repeating: nil, count: count)
  var rawExprs = [Expr?](repeating: nil, count: count)
  var context: [Hyp] = []
  context.reserveCapacity(count)
  var outToOrigBuf = [Int](repeating: 0, count: count)
  var factTagsBuf = [UInt8](repeating: 0, count: count)
  var hypsByIndex = [Hyp?](repeating: nil, count: count)
  var hasExceptByIndex = [Bool](repeating: false, count: count)
  var outLen = 0
  var isIdentity = true
  var isContextNonTemporal = true
  var hasAnyDeferred = false

  for index in 0..<count {
    let hyp = keys[index]
    let sub = Substitution.table(
      TableSubstitution(
        inLen: index, outLen: outLen, outPos: outPos, exprs: exprs, rawExprs: rawExprs,
        tailDelta: outLen - index, isIdentity: isIdentity))
    if case .defn(let definition, _, let visibility, _, _) = hyp.kind,
      isPragmaDefinition(definition)
        || (isOperatorDefinition(definition) && visibility == .visible)
    {
      outPos[index] = ~outLen
      rawExprs[index] = definition.body
      exprs[index] = nil
      isIdentity = false
      continue
    }
    var isDeferred = false
    if case .fact(_, let visibility, _, _) = hyp.kind, visibility == .hidden {
      isDeferred = true
    } else if case .defn(let definition, _, let visibility, _, _) = hyp.kind,
      visibility == .hidden, isOperatorDefinition(definition)
    {
      isDeferred = true
    }
    if isDeferred {
      var fTag: UInt8 = 0
      if case .fact(let expression, _, _, _) = hyp.kind {
        fTag = getRawFactTag(expression, index, rawExprs)
      }
      outPos[index] = outLen
      rawExprs[index] = nil
      exprs[index] = nil
      outToOrigBuf[outLen] = index
      factTagsBuf[outLen] = fTag
      context.append(hyp)
      outLen += 1
      hypsByIndex[index] = hyp
      hasAnyDeferred = true
      continue
    }
    let expanded = isIdentity ? hyp : try substituteHyp(sub, hyp)
    let isHidden = isHiddenHyp(expanded)
    scanHasTemporal = false
    scanHasExcept = false
    let mapped = mapHyp(expanded, scanAndNormalizeLet, "all")
    if !isHidden && scanHasTemporal { isContextNonTemporal = false }
    outPos[index] = outLen
    rawExprs[index] = nil
    exprs[index] = nil
    if case .fact(_, let visibility, _, _) = expanded.kind, visibility == .hidden {
      outToOrigBuf[outLen] = -index - 2
      hasAnyDeferred = true
    } else {
      outToOrigBuf[outLen] = -1
    }
    context.append(mapped)
    outLen += 1
    hypsByIndex[index] = mapped
    hasExceptByIndex[index] = scanHasExcept
  }

  let finalSub = Substitution.table(
    TableSubstitution(
      inLen: count, outLen: outLen, outPos: outPos, exprs: exprs, rawExprs: rawExprs,
      tailDelta: outLen - count, isIdentity: isIdentity))
  let expandedActive = isIdentity ? sequent.active : try substituteExpr(finalSub, sequent.active)
  scanHasTemporal = false
  scanHasExcept = false
  let letActive = scanAndNormalizeLet(expandedActive)
  let activeHasExcept = scanHasExcept
  let isAllNonTemporal = isContextNonTemporal && !scanHasTemporal

  var finalContext = context
  if isAllNonTemporal {
    var copied: [Hyp]? = nil
    var outIdx = 0
    for index in 0..<count {
      guard let h = hypsByIndex[index] else { continue }
      if hasExceptByIndex[index] {
        let normalized = mapHyp(h, normalizeExcept, "all")
        if copied == nil { copied = context }
        copied![outIdx] = normalized
      }
      outIdx += 1
    }
    if let copied { finalContext = copied }
  }

  var result = Sequent(
    context: finalContext,
    active: isAllNonTemporal && activeHasExcept ? normalizeExcept(letActive) : letActive)
  if hasAnyDeferred {
    let identity = SequentIdentity()
    result.identity = identity
    deferredHiddenTables[ObjectIdentifier(identity)] = DeferredHiddenTable(
      origContext: keys, outPos: outPos, rawExprs: rawExprs, exprs: exprs,
      outToOrig: Array(outToOrigBuf[0..<outLen]), factTags: Array(factTagsBuf[0..<outLen]),
      isAllNonTemporal: isAllNonTemporal)
  }
  try takeScanError()
  return result
}

private func isEqualDeferredList(
  _ left: [Expr], _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ right: [Expr], _ activeDelta: Int, _ depth: Int
) -> Int {
  let len = left.count
  if len != right.count { return 0 }
  var result = 1
  for index in 0..<len {
    let r = isEqualDeferred(
      left[index], rawInLen, deferred, outIndex, right[index], activeDelta, depth)
    if r == 0 { return 0 }
    if r == -1 { result = -1 }
  }
  return result
}

private func isEqualDeferredBounds(
  _ left: [ObligationBound], _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ right: [ObligationBound], _ activeDelta: Int, _ depth: Int
) -> Int {
  let len = left.count
  if len != right.count { return 0 }
  var result = 1
  for index in 0..<len {
    let leftBound = left[index]
    let rightBound = right[index]
    if leftBound.level != rightBound.level
      || boundDomainTag(leftBound.domain) != boundDomainTag(rightBound.domain)
    {
      return 0
    }
    if case .domain(let leftDomain) = leftBound.domain,
      case .domain(let rightDomain) = rightBound.domain
    {
      let r = isEqualDeferred(
        leftDomain, rawInLen, deferred, outIndex, rightDomain, activeDelta, depth)
      if r == 0 { return 0 }
      if r == -1 { result = -1 }
    }
  }
  return result
}

private func isEqualDeferred(
  _ rawExpr: Expr, _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ active: Expr, _ activeDelta: Int, _ depth: Int
) -> Int {
  var left = rawExpr
  while case .parens(let inner, _) = left.kind { left = inner }
  var right = active
  while case .parens(let inner, _) = right.kind { right = inner }

  func compare(_ l: Expr, _ r: Expr, _ d: Int) -> Int {
    isEqualDeferred(l, rawInLen, deferred, outIndex, r, activeDelta, d)
  }

  func comparePair(_ l0: Expr, _ l1: Expr, _ r0: Expr, _ r1: Expr) -> Int {
    let first = compare(l0, r0, depth)
    if first == 0 { return 0 }
    let second = compare(l1, r1, depth)
    if second == 0 { return 0 }
    return first == -1 || second == -1 ? -1 : 1
  }

  switch left.kind {
  case .letExpr:
    return -1
  case .except:
    switch right.kind {
    case .except, .record, .dot, .fcnApp: return -1
    default: return 0
    }
  case .ix(let index):
    if index <= depth {
      if case .ix(let rightIndex) = right.kind, rightIndex == index { return 1 }
      return 0
    }
    let idx = index - depth
    let slot = rawInLen - idx
    if slot < 0 {
      guard case .ix(let rightIndex) = right.kind else { return 0 }
      let rIdx = rightIndex > depth ? rightIndex + activeDelta : rightIndex
      return rIdx == idx + (outIndex - rawInLen) + depth ? 1 : 0
    }
    let pos = deferred.outPos[slot]
    if pos >= 0 {
      guard case .ix(let rightIndex) = right.kind else { return 0 }
      let rIdx = rightIndex > depth ? rightIndex + activeDelta : rightIndex
      return rIdx == outIndex - pos + depth ? 1 : 0
    }
    if depth != 0 { return -1 }
    guard let rawDef = deferred.rawExprs[slot] else { return -1 }
    return isEqualDeferred(rawDef, slot, deferred, outIndex, right, activeDelta, 0)
  case .internal(let builtin):
    if case .internal(let rightBuiltin) = right.kind, rightBuiltin == builtin { return 1 }
    return 0
  case .opaque(let name):
    if case .opaque(let rightName) = right.kind, rightName == name { return 1 }
    return 0
  case .string(let value):
    if case .string(let rightValue) = right.kind, rightValue == value { return 1 }
    return 0
  case .num(let integer, let fraction):
    if case .num(let rightInteger, let rightFraction) = right.kind,
      integer == rightInteger, fraction == rightFraction
    {
      return 1
    }
    return 0
  case .at(let isExcept):
    if case .at(let rightIsExcept) = right.kind, isExcept == rightIsExcept { return 1 }
    return 0
  case .apply(let op, let args):
    if args.isEmpty { return -1 }
    if case .internal(let builtin) = op.kind {
      guard case .apply(let rightOp, let rightArgs) = right.kind,
        case .internal(let rightBuiltin) = rightOp.kind,
        rightBuiltin == builtin, rightArgs.count == args.count
      else { return 0 }
      return isEqualDeferredList(
        args, rawInLen, deferred, outIndex, rightArgs, activeDelta, depth)
    }
    if case .ix(let opIndex) = op.kind {
      if opIndex > depth {
        let slot = rawInLen - (opIndex - depth)
        if slot >= 0 && deferred.outPos[slot] < 0 {
          if let rawDef = deferred.rawExprs[slot],
            case .lambda(let params, let rawBody) = rawDef.kind,
            params.count == args.count
          {
            var body = rawBody
            while case .parens(let inner, _) = body.kind { body = inner }
            if case .sequent = body.kind {
              if case .sequent = right.kind {} else { return 0 }
            }
          }
          return -1
        }
      }
      guard case .apply(let rightOp, let rightArgs) = right.kind,
        rightArgs.count == args.count
      else { return 0 }
      let rOp = compare(op, rightOp, depth)
      if rOp == 0 { return 0 }
      let rArgs = isEqualDeferredList(
        args, rawInLen, deferred, outIndex, rightArgs, activeDelta, depth)
      if rArgs == 0 { return 0 }
      return rOp == -1 || rArgs == -1 ? -1 : 1
    }
    return -1
  case .list(let bullet, let items):
    guard case .list(let rightBullet, let rightItems) = right.kind else { return 0 }
    if rightBullet != bullet { return 0 }
    return isEqualDeferredList(
      items, rawInLen, deferred, outIndex, rightItems, activeDelta, depth)
  case .setEnum(let elements):
    guard case .setEnum(let rightElements) = right.kind else { return 0 }
    return isEqualDeferredList(
      elements, rawInLen, deferred, outIndex, rightElements, activeDelta, depth)
  case .tuple(let elements):
    guard case .tuple(let rightElements) = right.kind else { return 0 }
    return isEqualDeferredList(
      elements, rawInLen, deferred, outIndex, rightElements, activeDelta, depth)
  case .product(let factors):
    guard case .product(let rightFactors) = right.kind else { return 0 }
    return isEqualDeferredList(
      factors, rawInLen, deferred, outIndex, rightFactors, activeDelta, depth)
  case .dot(let expression, let field):
    guard case .dot(let rightExpression, let rightField) = right.kind, field == rightField
    else { return 0 }
    return compare(expression, rightExpression, depth)
  case .with(let expression, _):
    guard case .with(let rightExpression, _) = right.kind else { return 0 }
    return compare(expression, rightExpression, depth)
  case .fcnApp(let function, let args):
    guard case .fcnApp(let rightFunction, let rightArgs) = right.kind,
      args.count == rightArgs.count
    else { return 0 }
    let rFn = compare(function, rightFunction, depth)
    if rFn == 0 { return 0 }
    let rArgs = isEqualDeferredList(
      args, rawInLen, deferred, outIndex, rightArgs, activeDelta, depth)
    if rArgs == 0 { return 0 }
    return rFn == -1 || rArgs == -1 ? -1 : 1
  case .arrow(let domain, let range):
    guard case .arrow(let rightDomain, let rightRange) = right.kind else { return 0 }
    let rD = compare(domain, rightDomain, depth)
    if rD == 0 { return 0 }
    let rR = compare(range, rightRange, depth)
    if rR == 0 { return 0 }
    return rD == -1 || rR == -1 ? -1 : 1
  case .ifExpr(let condition, let consequent, let alternative):
    guard case .ifExpr(let rightCondition, let rightConsequent, let rightAlternative) =
      right.kind else { return 0 }
    let r0 = compare(condition, rightCondition, depth)
    if r0 == 0 { return 0 }
    let r1 = compare(consequent, rightConsequent, depth)
    if r1 == 0 { return 0 }
    let r2 = compare(alternative, rightAlternative, depth)
    if r2 == 0 { return 0 }
    return r0 == -1 || r1 == -1 || r2 == -1 ? -1 : 1
  case .quant(let quantifier, let bounds, let body):
    guard case .quant(let rightQuantifier, let rightBounds, let rightBody) = right.kind,
      rightQuantifier == quantifier
    else { return 0 }
    let rB = isEqualDeferredBounds(
      bounds, rawInLen, deferred, outIndex, rightBounds, activeDelta, depth)
    if rB == 0 { return 0 }
    let rBody = compare(body, rightBody, depth + bounds.count)
    if rBody == 0 { return 0 }
    return rB == -1 || rBody == -1 ? -1 : 1
  case .fcn(let bounds, let body):
    guard case .fcn(let rightBounds, let rightBody) = right.kind else { return 0 }
    let rB = isEqualDeferredBounds(
      bounds, rawInLen, deferred, outIndex, rightBounds, activeDelta, depth)
    if rB == 0 { return 0 }
    let rBody = compare(body, rightBody, depth + bounds.count)
    if rBody == 0 { return 0 }
    return rB == -1 || rBody == -1 ? -1 : 1
  case .setOf(let element, let bounds):
    guard case .setOf(let rightElement, let rightBounds) = right.kind else { return 0 }
    let rB = isEqualDeferredBounds(
      bounds, rawInLen, deferred, outIndex, rightBounds, activeDelta, depth)
    if rB == 0 { return 0 }
    let rEl = compare(element, rightElement, depth + bounds.count)
    if rEl == 0 { return 0 }
    return rB == -1 || rEl == -1 ? -1 : 1
  case .setSt(_, let domain, let body):
    guard case .setSt(_, let rightDomain, let rightBody) = right.kind else { return 0 }
    let rD = compare(domain, rightDomain, depth)
    if rD == 0 { return 0 }
    let rB = compare(body, rightBody, depth + 1)
    if rB == 0 { return 0 }
    return rD == -1 || rB == -1 ? -1 : 1
  case .choose(_, let domain, let body):
    guard case .choose(_, let rightDomain, let rightBody) = right.kind else { return 0 }
    if (domain == nil) != (rightDomain == nil) { return 0 }
    var rD = 1
    if let domain, let rightDomain {
      rD = compare(domain, rightDomain, depth)
      if rD == 0 { return 0 }
    }
    let rB = compare(body, rightBody, depth + 1)
    if rB == 0 { return 0 }
    return rD == -1 || rB == -1 ? -1 : 1
  case .lambda(let params, let body):
    guard case .lambda(let rightParams, let rightBody) = right.kind,
      params.count == rightParams.count
    else { return 0 }
    return compare(body, rightBody, depth + params.count)
  case .tquant(let quantifier, let names, let body):
    guard case .tquant(let rightQuantifier, let rightNames, let rightBody) = right.kind,
      rightQuantifier == quantifier, names.count == rightNames.count
    else { return 0 }
    for index in names.indices where names[index] != rightNames[index] { return 0 }
    return compare(body, rightBody, depth + names.count)
  case .sub(let modal, let action, let subscriptExpr):
    guard case .sub(let rightModal, let rightAction, let rightSubscript) = right.kind,
      rightModal == modal
    else { return 0 }
    return comparePair(action, subscriptExpr, rightAction, rightSubscript)
  case .tsub(let modal, let action, let subscriptExpr):
    guard case .tsub(let rightModal, let rightAction, let rightSubscript) = right.kind,
      rightModal == modal
    else { return 0 }
    return comparePair(action, subscriptExpr, rightAction, rightSubscript)
  case .fair(let fairness, let subscriptExpr, let action):
    guard case .fair(let rightFairness, let rightSubscript, let rightAction) = right.kind,
      fairness == rightFairness
    else { return 0 }
    let rS = compare(subscriptExpr, rightSubscript, depth)
    if rS == 0 { return 0 }
    let rA = compare(action, rightAction, depth)
    if rA == 0 { return 0 }
    return rS == -1 || rA == -1 ? -1 : 1
  case .sequent(let sequent):
    guard case .sequent(let rightSequent) = right.kind else { return 0 }
    let leftContext = sequent.context
    let rightContext = rightSequent.context
    let len = leftContext.count
    if len != rightContext.count { return 0 }
    for index in 0..<len {
      let leftKind = leftContext[index].kind
      let rightKind = rightContext[index].kind
      if hypKindTag(leftKind) != hypKindTag(rightKind) { return 0 }
      switch (leftKind, rightKind) {
      case (.fresh(_, let leftShape, let leftLevel, let leftDomain, _),
        .fresh(_, let rightShape, let rightLevel, let rightDomain, _)):
        if leftLevel != rightLevel || leftShape != rightShape
          || (leftDomain == nil) != (rightDomain == nil)
        {
          return 0
        }
      case (.defn(let leftDefn, _, _, let leftLocal, _),
        .defn(let rightDefn, _, _, let rightLocal, _)):
        if leftLocal != rightLocal || defnKindTag(leftDefn.kind) != defnKindTag(rightDefn.kind) {
          return 0
        }
      default:
        break
      }
    }
    var res = compare(sequent.active, rightSequent.active, depth + len)
    if res == 0 { return 0 }
    for index in 0..<len {
      let leftKind = leftContext[index].kind
      let rightKind = rightContext[index].kind
      switch (leftKind, rightKind) {
      case (.fact(let leftExpression, _, _, _), .fact(let rightExpression, _, _, _)):
        let r = compare(leftExpression, rightExpression, depth + index)
        if r == 0 { return 0 }
        if r == -1 { res = -1 }
      case (.fresh(_, _, _, let leftDomain, _), .fresh(_, _, _, let rightDomain, _)):
        if let leftDomain, let rightDomain {
          let r = compare(leftDomain, rightDomain, depth + index)
          if r == 0 { return 0 }
          if r == -1 { res = -1 }
        }
      case (.defn(let leftDefn, _, _, _, _), .defn(let rightDefn, _, _, _, _)):
        if (isOperatorDefinition(leftDefn) || isPragmaDefinition(leftDefn)),
          defnKindTag(leftDefn.kind) == defnKindTag(rightDefn.kind),
          let leftBody = leftDefn.body, let rightBody = rightDefn.body
        {
          let r = compare(leftBody, rightBody, depth + index)
          if r == 0 { return 0 }
          if r == -1 { res = -1 }
        } else {
          res = -1
        }
      default:
        break
      }
    }
    return res
  default:
    return exprKindTag(left.kind) == exprKindTag(right.kind) ? -1 : 0
  }
}

func isTrivial(_ sequent: Sequent) throws -> Bool {
  var active = sequent.active
  while case .parens(let inner, _) = active.kind { active = inner }
  if case .internal(let builtin) = active.kind, builtin == .true { return true }
  let deferred = getDeferredHiddenTable(sequent)
  let context = sequent.context
  let count = context.count
  let activeTag = getExpandedExprTag(active)
  let activeKindTag = exprKindTag(active.kind)
  var activeArgsLen = -1
  var activeOpKindTag: Int? = nil
  var activeOpBuiltin: ObligationBuiltin? = nil
  var activeApplyArgs: [Expr]? = nil
  if case .apply(let op, let args) = active.kind {
    activeArgsLen = args.count
    activeApplyArgs = args
    activeOpKindTag = exprKindTag(op.kind)
    if case .internal(let builtin) = op.kind { activeOpBuiltin = builtin }
  }
  var isMemActive = false
  var memIx = -1
  if activeOpBuiltin == .mem, activeArgsLen == 2, let args = activeApplyArgs,
    case .ix(let index) = args[0].kind
  {
    isMemActive = true
    memIx = index
  }

  for index in 0..<count {
    let hyp = context[index]
    if case .fact(let hypExpression, let visibility, _, _) = hyp.kind {
      if let deferred, visibility == .hidden, deferred.outToOrig[index] >= 0 {
        let tag = deferred.factTags[index]
        if tag != 0 && tag != activeTag { continue }
        let cmp = isEqualDeferred(
          hypExpression, deferred.outToOrig[index], deferred, index, active, index - count, 0)
        if cmp == 0 { continue }
        if cmp == 1 {
          try takeScanError()
          return true
        }
        let materialized = try materializeDeferredHyp(deferred, index, hyp)
        if case .fact(let materializedExpression, _, _, _) = materialized.kind {
          var mExpr = materializedExpression
          while case .parens(let inner, _) = mExpr.kind { mExpr = inner }
          if exprKindTag(mExpr.kind) == activeKindTag,
            try isEqualExprShifted(mExpr, active, index - count, 0)
          {
            return true
          }
        }
        continue
      }
      var hExpr = hypExpression
      while case .parens(let inner, _) = hExpr.kind { hExpr = inner }
      if exprKindTag(hExpr.kind) == activeKindTag {
        if case .apply(let hop, let hargs) = hExpr.kind,
          case .apply = active.kind
        {
          var mismatched = hargs.count != activeArgsLen
            || exprKindTag(hop.kind) != activeOpKindTag
          if !mismatched, let activeOpBuiltin, case .internal(let hopBuiltin) = hop.kind {
            mismatched = hopBuiltin != activeOpBuiltin
          }
          if mismatched { continue }
        }
        if try isEqualExprShifted(hExpr, active, index - count, 0) { return true }
      }
      continue
    }
    if isMemActive, case .fresh(_, _, _, let domain?, _) = hyp.kind,
      memIx == count - index, let args = activeApplyArgs, args.count > 1,
      try isEqualExprShifted(domain, args[1], index - count, 0)
    {
      return true
    }
  }
  try takeScanError()
  return false
}

func flatten(_ sequent: Sequent) throws -> Sequent {
  let hyps = sequent.context
  let count = hyps.count
  var context: [Hyp] = []
  context.reserveCapacity(count)
  var outPos = [Int](repeating: 0, count: count)
  let emptyExprs: [ExprKind?] = []
  var outLen = 0
  var isIdentity = true

  for hypIndex in 0..<count {
    let hyp = hyps[hypIndex]
    let sub = Substitution.table(
      TableSubstitution(
        inLen: hypIndex, outLen: outLen, outPos: outPos, exprs: emptyExprs, rawExprs: nil,
        tailDelta: outLen - hypIndex, isIdentity: isIdentity))
    var isVisibleFact = false
    if case .fact(_, let visibility, _, _) = hyp.kind, visibility == .visible {
      isVisibleFact = true
    }
    if !isVisibleFact {
      let skipSub = isIdentity || isHiddenHyp(hyp)
      context.append(skipSub ? hyp : try substituteHyp(sub, hyp))
      outPos[hypIndex] = outLen
      outLen += 1
      continue
    }
    guard case .fact(let hypExpression, let visibility, let time, let useLocation) = hyp.kind
    else { continue }
    let extracted = extractEqualities(hypExpression)
    let eqs = extracted.0
    let rest = extracted.1
    let factCount = (rest != nil ? 1 : 0) + eqs.count
    outPos[hypIndex] = outLen
    if factCount == 1 {
      let fact = rest ?? eqs[0]
      let mapped = isIdentity ? fact : try substituteExpr(sub, fact)
      if mapped === hypExpression {
        context.append(hyp)
      } else {
        context.append(
          Hyp(
            kind: .fact(
              expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
            location: hyp.location))
      }
      outLen += 1
      continue
    }
    var idx = 0
    if let rest {
      let mapped = isIdentity ? rest : try substituteExpr(sub, rest)
      context.append(
        Hyp(
          kind: .fact(
            expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
          location: hyp.location))
      idx = 1
    }
    for equality in eqs {
      let mapped = isIdentity ? equality : try substituteExpr(sub, equality)
      let expression = idx == 0 ? mapped : try shiftExpr(idx, mapped)
      context.append(
        Hyp(
          kind: .fact(
            expression: expression, visibility: visibility, time: time, useLocation: useLocation),
          location: hyp.location))
      idx += 1
    }
    outLen += factCount
    isIdentity = false
  }

  let finalSub = Substitution.table(
    TableSubstitution(
      inLen: count, outLen: outLen, outPos: outPos, exprs: emptyExprs, rawExprs: nil,
      tailDelta: outLen - count, isIdentity: isIdentity))
  let active = isIdentity ? sequent.active : try substituteExpr(finalSub, sequent.active)
  return Sequent(context: context, active: active)
}

func expandEnabledCdot(
  _ sequent: Sequent, _ locus: Locus?, _ isEnabledAxiomsSound: Bool?, _ frontends: Set<String>,
  _ onWarning: @escaping Warn
) throws -> Sequent {
  let isEnabled = frontends.contains("expandenabled")
  let isCdot = frontends.contains("expandcdot")
  let isAutoUse = frontends.contains("autouse")
  let isLambdify = frontends.contains("lambdify")
  if !isEnabled && !isCdot && !isLambdify {
    if frontends.contains("levelcomparison") { return try checkLevelChange(sequent) }
    if !frontends.contains("enabledaxioms") { return sequent }
    if let isEnabledAxiomsSound {
      onWarning(
        ObligationWarning(
          text: "expr has ENABLEDaxioms property ===", channel: .stdout, locus: nil))
    }
    if isEnabledAxiomsSound == false {
      throw TlaProverError("ENABLEDaxioms depends on assumptions of level > 1 \n\n")
    }
    return try implicationToEnabled(sequent, locus, onWarning)
  }
  let anonymizer = createAnonymizer(
    {
      recordScanError(TlapmBugError())
      return ""
    },
    { _, _ in throw TlapmBugError() },
    { _ in })
  let expression = Expr(.sequent(sequent))
  let result: Expr
  if isEnabled || isCdot {
    result = try expandActionOperators(
      anonymizer.expr, onWarning, nil, expression,
      ActionOptions(isEnabled: isEnabled, isCdot: isCdot, isAutoUse: isAutoUse))
  } else {
    result = try lambdify(
      anonymizer.expr, onWarning, nil, expression,
      ActionOptions(isEnabled: true, isCdot: true, isAutoUse: isAutoUse))
  }
  guard case .sequent(let inner) = result.kind else { throw TlapmBugError() }
  try takeScanError()
  return inner
}

func normalizeExpand(
  _ obligation: MethodObligation, _ locus: Locus? = nil, _ methods: FoundMethods? = nil,
  _ onWarning: @escaping Warn = { _ in }, _ isMaterializingHidden: Bool = false
) throws -> Sequent {
  let resolved = try methods ?? findMethods(obligation)
  if resolved.frontends.isEmpty && !isMaterializingHidden {
    return try normalizeExpandFast(obligation.sequent)
  }
  return try expandEnabledCdot(
    try normalizeSequent(try expandDefs(obligation.sequent)), locus,
    resolved.isEnabledAxiomsSound, resolved.frontends, onWarning)
}
