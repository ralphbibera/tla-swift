/// tla-ts src/prover/prep/normalize.ts

// 1-byte structural tag for fast O(1) rejection of deferred Hidden Facts in isTrivial.
// 0 = unknown/fallback (must run isEqualDeferred).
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

private func prepNormalizeUnparen(_ expression: Expr) -> Expr {
  var expression = expression
  while case .parens(let inner, _) = expression.core { expression = inner }
  return expression
}

private func getExpandedExprTag(_ expr: Expr) -> UInt8 {
  let expr = prepNormalizeUnparen(expr)
  switch expr.core {
  case .sequent: return factTagSequent
  case .list: return factTagList
  case .quant: return factTagQuant
  case .ix: return factTagIx
  case .internal: return factTagInternal
  case .apply(let op, _):
    guard case .internal(let builtin) = op.core else { return factTagApplyNonInternal }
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
  default: return factTagOther
  }
}

private func getRawFactTag(_ rawExpr: Expr, _ origIdx: Int, _ rawExprs: [Expr?]) -> UInt8 {
  var expr = rawExpr
  var curIndex = origIdx
  while true {
    expr = prepNormalizeUnparen(expr)
    switch expr.core {
    case .letIn, .except:
      return factTagUnknown
    case .ix(let index):
      let slot = curIndex - index
      guard slot >= 0, slot < rawExprs.count, let next = rawExprs[slot] else { return factTagIx }
      expr = next
      curIndex = slot
    case .apply(let op, let args):
      if args.isEmpty { return factTagUnknown }
      if case .internal = op.core { return getExpandedExprTag(expr) }
      if case .ix = op.core {
        var cur: Expr? = op
        var opIdx = curIndex
        while let current = cur, case .ix(let index) = current.core {
          let slot = opIdx - index
          if slot < 0 || slot >= rawExprs.count { return factTagApplyNonInternal }
          cur = rawExprs[slot]
          opIdx = slot
        }
        guard let cur else { return factTagApplyNonInternal }
        if case .lambda(let params, let body) = cur.core, params.count == args.count {
          if case .sequent = prepNormalizeUnparen(body).core { return factTagSequent }
        }
        return factTagUnknown
      }
      return factTagUnknown
    default:
      return getExpandedExprTag(expr)
    }
  }
}

private func normalizeExpandFast(_ sequent: Sequent) throws -> Sequent {
  let keys = sequent.context
  let count = keys.count
  var context: [Hyp] = []
  var outToOrig: [Int32] = []
  var factTags: [UInt8] = []
  var hasExcept: [Bool] = []
  var outLen = 0
  var isIdentity = true
  var isContextNonTemporal = true
  var hasAnyDeferred = false
  let scanner = PrepNormalizeScanner()
  let sub = TableSubstitution(
    inLen: 0, outLen: 0, outPos: Array(repeating: 0, count: count),
    exprs: Array(repeating: nil, count: count), rawExprs: Array(repeating: nil, count: count),
    tailDelta: 0, isIdentity: true)
  for (index, hyp) in keys.enumerated() {
    sub.inLen = index
    sub.outLen = outLen
    sub.tailDelta = outLen - index
    sub.isIdentity = isIdentity
    if let body = getExpandedDefinitionBody(hyp, true) {
      sub.outPos[index] = ~outLen
      sub.rawExprs?[index] = body
      sub.exprs[index] = nil
      isIdentity = false
    } else if isDeferredHidden(hyp) {
      let fTag: UInt8
      if case .fact(let fact) = hyp.core {
        fTag = getRawFactTag(fact.expression, index, sub.rawExprs ?? [])
      } else {
        fTag = 0
      }
      sub.outPos[index] = outLen
      sub.rawExprs?[index] = nil
      sub.exprs[index] = nil
      outToOrig.append(Int32(truncatingIfNeeded: index))
      factTags.append(fTag)
      context.append(hyp)
      outLen += 1
      hasExcept.append(false)
      hasAnyDeferred = true
    } else {
      let expanded = isIdentity ? hyp : try substituteHyp(.table(sub), hyp)
      let isHidden = prepNormalizeIsHidden(expanded)
      scanner.scanHasTemporal = false
      scanner.scanHasExcept = false
      let mapped = try mapHyp(expanded, scanner.scanAndNormalizeLet, "all")
      if !isHidden && scanner.scanHasTemporal { isContextNonTemporal = false }
      sub.outPos[index] = outLen
      sub.rawExprs?[index] = nil
      sub.exprs[index] = nil
      if case .fact(let fact) = expanded.core, fact.visibility == .hidden {
        outToOrig.append(Int32(truncatingIfNeeded: -index - 2))
        hasAnyDeferred = true
      } else {
        outToOrig.append(-1)
      }
      factTags.append(0)
      context.append(mapped)
      outLen += 1
      hasExcept.append(scanner.scanHasExcept)
    }
  }
  sub.inLen = count
  sub.outLen = outLen
  sub.tailDelta = outLen - count
  sub.isIdentity = isIdentity
  let expandedActive = isIdentity ? sequent.active : try substituteExpr(.table(sub), sequent.active)
  scanner.scanHasTemporal = false
  scanner.scanHasExcept = false
  let letActive = try scanner.scanAndNormalizeLet(expandedActive)
  let activeHasExcept = scanner.scanHasExcept
  let isAllNonTemporal = isContextNonTemporal && !scanner.scanHasTemporal
  var finalContext = context
  if isAllNonTemporal {
    for index in context.indices where hasExcept[index] {
      let normalized = try mapHyp(context[index], normalizeExcept, "all")
      if normalized !== context[index] { finalContext[index] = normalized }
    }
  }
  let result = Sequent(
    context: finalContext,
    active: isAllNonTemporal && activeHasExcept ? try normalizeExcept(letActive) : letActive)
  if hasAnyDeferred {
    deferredHiddenMap.set(
      result,
      DeferredHiddenTable(
        origContext: keys, outPos: sub.outPos, rawExprs: sub.rawExprs ?? [], exprs: sub.exprs,
        outToOrig: outToOrig, factTags: factTags, isAllNonTemporal: isAllNonTemporal))
  }
  return result
}

private func isDeferredHidden(_ hyp: Hyp) -> Bool {
  switch hyp.core {
  case .fact(let fact): return fact.visibility == .hidden
  case .defn(let definition):
    if case .operator = definition.definition.core { return definition.visibility == .hidden }
    return false
  default: return false
  }
}

struct ExpandedObligation {
  var sequent: Sequent
  var isEnabledAxiomsSound: Bool?
  var method: OldMethod?
  var locus: Locus?
}

func normalizeExpand(
  _ obligation: ExpandedObligation, _ methods: FindMethods? = nil,
  _ onWarning: @escaping Warn = { _ in }, _ isMaterializingHidden: Bool = false
) throws -> Sequent {
  let methods =
    try methods
    ?? findMethods(
      MethodObligation(
        sequent: obligation.sequent, isEnabledAxiomsSound: obligation.isEnabledAxiomsSound,
        method: obligation.method))
  if methods.frontends.size == 0 && !isMaterializingHidden {
    return try normalizeExpandFast(obligation.sequent)
  }
  return try expandEnabledCdot(
    normalizeSequent(expandDefs(obligation.sequent)), obligation.locus,
    methods.isEnabledAxiomsSound, methods.frontends, onWarning)
}

private func isSameUtf16(_ left: String, _ right: String) -> Bool {
  left.utf16.elementsEqual(right.utf16)
}

// Tri-state zero-allocation structural comparison of an unexpanded deferred Hidden Fact
// against an already-expanded active goal: 0 = definitely not equal, 1 = equal, -1 = fallback.
private func isEqualDeferredList(
  _ left: [Expr], _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ right: [Expr], _ activeDelta: Int, _ depth: Int
) -> Int {
  guard left.count == right.count else { return 0 }
  var result = 1
  for index in left.indices {
    let cmp = isEqualDeferred(
      left[index], rawInLen, deferred, outIndex, right[index], activeDelta, depth)
    if cmp == 0 { return 0 }
    if cmp == -1 { result = -1 }
  }
  return result
}

private func isEqualDeferredBounds(
  _ left: [ProofBound], _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ right: [ProofBound], _ activeDelta: Int, _ depth: Int
) -> Int {
  guard left.count == right.count else { return 0 }
  var result = 1
  for index in left.indices {
    let lb = left[index]
    let rb = right[index]
    if lb.level != rb.level { return 0 }
    switch (lb.domain, rb.domain) {
    case (.noDomain, .noDomain), (.ditto, .ditto):
      continue
    case (.domain(let lExpr), .domain(let rExpr)):
      let cmp = isEqualDeferred(lExpr, rawInLen, deferred, outIndex, rExpr, activeDelta, depth)
      if cmp == 0 { return 0 }
      if cmp == -1 { result = -1 }
    default:
      return 0
    }
  }
  return result
}

private func combineDeferred(_ first: Int, _ second: Int) -> Int {
  first == -1 || second == -1 ? -1 : 1
}

private func isEqualDeferred(
  _ rawExpr: Expr, _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ active: Expr, _ activeDelta: Int, _ depth: Int
) -> Int {
  let left = prepNormalizeUnparen(rawExpr)
  let right = prepNormalizeUnparen(active)
  switch left.core {
  case .letIn:
    return -1
  case .except:
    switch right.core {
    case .except, .record, .dot, .fcnApp: return -1
    default: return 0
    }
  case .ix(let lIndex):
    if lIndex <= depth {
      if case .ix(let rIndex) = right.core, rIndex == lIndex { return 1 }
      return 0
    }
    let idx = lIndex - depth
    let slot = rawInLen - idx
    if slot < 0 {
      guard case .ix(let rIndex) = right.core else { return 0 }
      let adjusted = rIndex > depth ? rIndex + activeDelta : rIndex
      return adjusted == idx + (outIndex - rawInLen) + depth ? 1 : 0
    }
    guard slot < deferred.outPos.count else { return -1 }
    let pos = deferred.outPos[slot]
    if pos >= 0 {
      guard case .ix(let rIndex) = right.core else { return 0 }
      let adjusted = rIndex > depth ? rIndex + activeDelta : rIndex
      return adjusted == outIndex - pos + depth ? 1 : 0
    }
    if depth != 0 { return -1 }
    guard slot < deferred.rawExprs.count, let rawDef = deferred.rawExprs[slot] else { return -1 }
    return isEqualDeferred(rawDef, slot, deferred, outIndex, right, activeDelta, 0)
  case .internal(let lBuiltin):
    if case .internal(let rBuiltin) = right.core, lBuiltin == rBuiltin { return 1 }
    return 0
  case .opaque(let lName):
    if case .opaque(let rName) = right.core, isSameUtf16(lName, rName) { return 1 }
    return 0
  case .string(let lValue):
    if case .string(let rValue) = right.core, isSameUtf16(lValue, rValue) { return 1 }
    return 0
  case .num(let lInt, let lFrac):
    if case .num(let rInt, let rFrac) = right.core,
      isSameUtf16(lInt, rInt), isSameUtf16(lFrac, rFrac)
    {
      return 1
    }
    return 0
  case .at(let lExcept):
    if case .at(let rExcept) = right.core, lExcept == rExcept { return 1 }
    return 0
  case .apply(let op, let lArgs):
    if lArgs.isEmpty { return -1 }
    if case .internal(let lBuiltin) = op.core {
      guard case .apply(let rOp, let rArgs) = right.core,
        case .internal(let rBuiltin) = rOp.core, rBuiltin == lBuiltin, rArgs.count == lArgs.count
      else { return 0 }
      return isEqualDeferredList(lArgs, rawInLen, deferred, outIndex, rArgs, activeDelta, depth)
    }
    if case .ix(let opIndex) = op.core {
      if opIndex > depth {
        let slot = rawInLen - (opIndex - depth)
        if slot >= 0, slot < deferred.outPos.count, deferred.outPos[slot] < 0 {
          // Visible Defn application: check if it expands to a Sequent when active isn't Sequent.
          if slot < deferred.rawExprs.count, let rawDef = deferred.rawExprs[slot],
            case .lambda(let params, let body) = rawDef.core, params.count == lArgs.count
          {
            if case .sequent = prepNormalizeUnparen(body).core {
              if case .sequent = right.core {} else { return 0 }
            }
          }
          return -1
        }
      }
      guard case .apply(let rOp, let rArgs) = right.core, rArgs.count == lArgs.count else {
        return 0
      }
      let cmpOp = isEqualDeferred(op, rawInLen, deferred, outIndex, rOp, activeDelta, depth)
      if cmpOp == 0 { return 0 }
      let cmpArgs = isEqualDeferredList(
        lArgs, rawInLen, deferred, outIndex, rArgs, activeDelta, depth)
      if cmpArgs == 0 { return 0 }
      return combineDeferred(cmpOp, cmpArgs)
    }
    return -1
  case .list(let lBullet, let lItems):
    guard case .list(let rBullet, let rItems) = right.core, lBullet == rBullet else { return 0 }
    return isEqualDeferredList(lItems, rawInLen, deferred, outIndex, rItems, activeDelta, depth)
  case .setEnum(let lElements):
    guard case .setEnum(let rElements) = right.core else { return 0 }
    return isEqualDeferredList(
      lElements, rawInLen, deferred, outIndex, rElements, activeDelta, depth)
  case .tuple(let lElements):
    guard case .tuple(let rElements) = right.core else { return 0 }
    return isEqualDeferredList(
      lElements, rawInLen, deferred, outIndex, rElements, activeDelta, depth)
  case .product(let lFactors):
    guard case .product(let rFactors) = right.core else { return 0 }
    return isEqualDeferredList(lFactors, rawInLen, deferred, outIndex, rFactors, activeDelta, depth)
  case .dot(let lInner, let lField):
    guard case .dot(let rInner, let rField) = right.core, isSameUtf16(lField, rField) else {
      return 0
    }
    return isEqualDeferred(lInner, rawInLen, deferred, outIndex, rInner, activeDelta, depth)
  case .with(let lInner, _):
    guard case .with(let rInner, _) = right.core else { return 0 }
    return isEqualDeferred(lInner, rawInLen, deferred, outIndex, rInner, activeDelta, depth)
  case .fcnApp(let lFn, let lArgs):
    guard case .fcnApp(let rFn, let rArgs) = right.core, lArgs.count == rArgs.count else {
      return 0
    }
    let cmpFn = isEqualDeferred(lFn, rawInLen, deferred, outIndex, rFn, activeDelta, depth)
    if cmpFn == 0 { return 0 }
    let cmpArgs = isEqualDeferredList(
      lArgs, rawInLen, deferred, outIndex, rArgs, activeDelta, depth)
    if cmpArgs == 0 { return 0 }
    return combineDeferred(cmpFn, cmpArgs)
  case .arrow(let lDomain, let lRange):
    guard case .arrow(let rDomain, let rRange) = right.core else { return 0 }
    let cmpD = isEqualDeferred(lDomain, rawInLen, deferred, outIndex, rDomain, activeDelta, depth)
    if cmpD == 0 { return 0 }
    let cmpR = isEqualDeferred(lRange, rawInLen, deferred, outIndex, rRange, activeDelta, depth)
    if cmpR == 0 { return 0 }
    return combineDeferred(cmpD, cmpR)
  case .ifThenElse(let lCond, let lCons, let lAlt):
    guard case .ifThenElse(let rCond, let rCons, let rAlt) = right.core else { return 0 }
    let cmp0 = isEqualDeferred(lCond, rawInLen, deferred, outIndex, rCond, activeDelta, depth)
    if cmp0 == 0 { return 0 }
    let cmp1 = isEqualDeferred(lCons, rawInLen, deferred, outIndex, rCons, activeDelta, depth)
    if cmp1 == 0 { return 0 }
    let cmp2 = isEqualDeferred(lAlt, rawInLen, deferred, outIndex, rAlt, activeDelta, depth)
    if cmp2 == 0 { return 0 }
    return combineDeferred(combineDeferred(cmp0, cmp1), cmp2)
  case .quant(let lQuant, let lBounds, let lBody):
    guard case .quant(let rQuant, let rBounds, let rBody) = right.core, lQuant == rQuant else {
      return 0
    }
    let cmpB = isEqualDeferredBounds(
      lBounds, rawInLen, deferred, outIndex, rBounds, activeDelta, depth)
    if cmpB == 0 { return 0 }
    let cmpBody = isEqualDeferred(
      lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + lBounds.count)
    if cmpBody == 0 { return 0 }
    return combineDeferred(cmpB, cmpBody)
  case .fcn(let lBounds, let lBody):
    guard case .fcn(let rBounds, let rBody) = right.core else { return 0 }
    let cmpB = isEqualDeferredBounds(
      lBounds, rawInLen, deferred, outIndex, rBounds, activeDelta, depth)
    if cmpB == 0 { return 0 }
    let cmpBody = isEqualDeferred(
      lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + lBounds.count)
    if cmpBody == 0 { return 0 }
    return combineDeferred(cmpB, cmpBody)
  case .setOf(let lEl, let lBounds):
    guard case .setOf(let rEl, let rBounds) = right.core else { return 0 }
    let cmpB = isEqualDeferredBounds(
      lBounds, rawInLen, deferred, outIndex, rBounds, activeDelta, depth)
    if cmpB == 0 { return 0 }
    let cmpEl = isEqualDeferred(
      lEl, rawInLen, deferred, outIndex, rEl, activeDelta, depth + lBounds.count)
    if cmpEl == 0 { return 0 }
    return combineDeferred(cmpB, cmpEl)
  case .setSt(_, let lDomain, let lBody):
    guard case .setSt(_, let rDomain, let rBody) = right.core else { return 0 }
    let cmpD = isEqualDeferred(lDomain, rawInLen, deferred, outIndex, rDomain, activeDelta, depth)
    if cmpD == 0 { return 0 }
    let cmpB = isEqualDeferred(lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + 1)
    if cmpB == 0 { return 0 }
    return combineDeferred(cmpD, cmpB)
  case .choose(_, let lDomain, let lBody):
    guard case .choose(_, let rDomain, let rBody) = right.core else { return 0 }
    if (lDomain == nil) != (rDomain == nil) { return 0 }
    var cmpD = 1
    if let lDomain, let rDomain {
      cmpD = isEqualDeferred(lDomain, rawInLen, deferred, outIndex, rDomain, activeDelta, depth)
      if cmpD == 0 { return 0 }
    }
    let cmpB = isEqualDeferred(lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + 1)
    if cmpB == 0 { return 0 }
    return combineDeferred(cmpD, cmpB)
  case .lambda(let lParams, let lBody):
    guard case .lambda(let rParams, let rBody) = right.core, lParams.count == rParams.count else {
      return 0
    }
    return isEqualDeferred(
      lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + lParams.count)
  case .tquant(let lQuant, let lNames, let lBody):
    guard case .tquant(let rQuant, let rNames, let rBody) = right.core,
      lQuant == rQuant, lNames.count == rNames.count
    else { return 0 }
    for index in lNames.indices where !isSameUtf16(lNames[index], rNames[index]) { return 0 }
    return isEqualDeferred(
      lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + lNames.count)
  case .sub(let lModal, let lAction, let lSub):
    guard case .sub(let rModal, let rAction, let rSub) = right.core, lModal == rModal else {
      return 0
    }
    let cmpA = isEqualDeferred(lAction, rawInLen, deferred, outIndex, rAction, activeDelta, depth)
    if cmpA == 0 { return 0 }
    let cmpS = isEqualDeferred(lSub, rawInLen, deferred, outIndex, rSub, activeDelta, depth)
    if cmpS == 0 { return 0 }
    return combineDeferred(cmpA, cmpS)
  case .tsub(let lModal, let lAction, let lSub):
    guard case .tsub(let rModal, let rAction, let rSub) = right.core, lModal == rModal else {
      return 0
    }
    let cmpA = isEqualDeferred(lAction, rawInLen, deferred, outIndex, rAction, activeDelta, depth)
    if cmpA == 0 { return 0 }
    let cmpS = isEqualDeferred(lSub, rawInLen, deferred, outIndex, rSub, activeDelta, depth)
    if cmpS == 0 { return 0 }
    return combineDeferred(cmpA, cmpS)
  case .fair(let lFair, let lSub, let lAction):
    guard case .fair(let rFair, let rSub, let rAction) = right.core, lFair == rFair else {
      return 0
    }
    let cmpS = isEqualDeferred(lSub, rawInLen, deferred, outIndex, rSub, activeDelta, depth)
    if cmpS == 0 { return 0 }
    let cmpA = isEqualDeferred(lAction, rawInLen, deferred, outIndex, rAction, activeDelta, depth)
    if cmpA == 0 { return 0 }
    return combineDeferred(cmpS, cmpA)
  case .sequent(let lSeq):
    return isEqualDeferredSequent(lSeq, rawInLen, deferred, outIndex, right, activeDelta, depth)
  default:
    return prepNormalizeSameKind(left.core, right.core) ? -1 : 0
  }
}

private func isEqualDeferredSequent(
  _ lSeq: Sequent, _ rawInLen: Int, _ deferred: DeferredHiddenTable, _ outIndex: Int,
  _ right: Expr, _ activeDelta: Int, _ depth: Int
) -> Int {
  guard case .sequent(let rSeq) = right.core else { return 0 }
  let lc = lSeq.context
  let rc = rSeq.context
  guard lc.count == rc.count else { return 0 }
  // Fast header check before recursing into expressions
  for index in lc.indices {
    switch (lc[index].core, rc[index].core) {
    case (.fresh(let lf), .fresh(let rf)):
      if lf.level != rf.level || lf.shape != rf.shape || (lf.domain == nil) != (rf.domain == nil) {
        return 0
      }
    case (.flex, .flex), (.fact, .fact):
      continue
    case (.defn(let ld), .defn(let rd)):
      if ld.isLocal != rd.isLocal || !isSameDefnKind(ld.definition.core, rd.definition.core) {
        return 0
      }
    default:
      return 0
    }
  }
  // Check active first (most discriminating!)
  var result = isEqualDeferred(
    lSeq.active, rawInLen, deferred, outIndex, rSeq.active, activeDelta, depth + lc.count)
  if result == 0 { return 0 }
  for index in lc.indices {
    switch (lc[index].core, rc[index].core) {
    case (.fact(let lf), .fact(let rf)):
      let cmp = isEqualDeferred(
        lf.expression, rawInLen, deferred, outIndex, rf.expression, activeDelta, depth + index)
      if cmp == 0 { return 0 }
      if cmp == -1 { result = -1 }
    case (.fresh(let lf), .fresh(let rf)):
      if let lDom = lf.domain, let rDom = rf.domain {
        let cmp = isEqualDeferred(
          lDom, rawInLen, deferred, outIndex, rDom, activeDelta, depth + index)
        if cmp == 0 { return 0 }
        if cmp == -1 { result = -1 }
      }
    case (.defn(let ld), .defn(let rd)):
      switch (ld.definition.core, rd.definition.core) {
      case (.operator(_, let lBody, _), .operator(_, let rBody, _)),
        (.bpragma(_, let lBody, _), .bpragma(_, let rBody, _)):
        let cmp = isEqualDeferred(
          lBody, rawInLen, deferred, outIndex, rBody, activeDelta, depth + index)
        if cmp == 0 { return 0 }
        if cmp == -1 { result = -1 }
      default:
        result = -1
      }
    default:
      break
    }
  }
  return result
}

private func isSameDefnKind(_ left: DefnCore, _ right: DefnCore) -> Bool {
  switch (left, right) {
  case (.recursive, .recursive), (.operator, .operator),
    (.instance, .instance), (.bpragma, .bpragma):
    return true
  default:
    return false
  }
}

private func prepNormalizeSameKind(_ left: ExprCore, _ right: ExprCore) -> Bool {
  switch (left, right) {
  case (.ix, .ix), (.opaque, .opaque), (.internal, .internal), (.lambda, .lambda),
    (.sequent, .sequent), (.bang, .bang), (.apply, .apply), (.with, .with),
    (.ifThenElse, .ifThenElse), (.list, .list), (.letIn, .letIn), (.quant, .quant),
    (.tquant, .tquant), (.choose, .choose), (.setSt, .setSt), (.setOf, .setOf),
    (.setEnum, .setEnum), (.product, .product), (.tuple, .tuple), (.fcn, .fcn),
    (.fcnApp, .fcnApp), (.arrow, .arrow), (.rect, .rect), (.record, .record),
    (.except, .except), (.dot, .dot), (.sub, .sub), (.tsub, .tsub), (.fair, .fair),
    (.caseOf, .caseOf), (.string, .string), (.num, .num), (.at, .at), (.parens, .parens):
    return true
  default: return false
  }
}

func isTrivial(_ sequent: Sequent) throws -> Bool {
  let active = prepNormalizeUnparen(sequent.active)
  if case .internal(.true) = active.core { return true }
  let deferred = deferredHiddenMap.get(sequent)
  let context = sequent.context
  let count = context.count
  let activeTag = getExpandedExprTag(active)
  var memIx = -1
  var memDomain: Expr?
  if case .apply(let op, let args) = active.core, case .internal(.mem) = op.core,
    args.count == 2, case .ix(let index) = args[0].core
  {
    memIx = index
    memDomain = args[1]
  }
  for (index, hyp) in context.enumerated() {
    if case .fact(let fact) = hyp.core {
      if let deferred, fact.visibility == .hidden, deferred.outToOrig[index] >= 0 {
        let tag = deferred.factTags[index]
        if tag != 0 && tag != activeTag { continue }
        let cmp = isEqualDeferred(
          fact.expression, Int(deferred.outToOrig[index]), deferred, index, active, index - count, 0
        )
        if cmp == 0 { continue }
        if cmp == 1 { return true }
        let mat = try materializeDeferredHyp(deferred, index, hyp)
        if case .fact(let materialized) = mat.core {
          let mExpr = prepNormalizeUnparen(materialized.expression)
          if try prepNormalizeSameKind(mExpr.core, active.core)
            && isEqualExprShifted(mExpr, active, index - count, 0)
          {
            return true
          }
        }
        continue
      }
      let hExpr = prepNormalizeUnparen(fact.expression)
      if prepNormalizeSameKind(hExpr.core, active.core) {
        if case .apply(let activeOp, let activeArgs) = active.core,
          case .apply(let hypOp, let hypArgs) = hExpr.core
        {
          if hypArgs.count != activeArgs.count || !prepNormalizeSameKind(hypOp.core, activeOp.core)
          {
            continue
          }
          if case .internal(let activeBuiltin) = activeOp.core,
            case .internal(let hypBuiltin) = hypOp.core, activeBuiltin != hypBuiltin
          {
            continue
          }
        }
        if try isEqualExprShifted(hExpr, active, index - count, 0) { return true }
      }
      continue
    }
    if let memDomain, case .fresh(let fresh) = hyp.core, let domain = fresh.domain,
      try memIx == count - index && isEqualExprShifted(domain, memDomain, index - count, 0)
    {
      return true
    }
  }
  return false
}

private func isUnbounded(_ bound: ProofBound) -> Bool {
  if case .noDomain = bound.domain { return true }
  return false
}

private func extractEqualities(_ expression: Expr) -> ([Expr], Expr?) {
  if case .list(let bullet, let items) = expression.core, bullet == .and || bullet == .refs {
    let parts = items.map(extractEqualities)
    let equalities = parts.flatMap { $0.0 }
    let rest = parts.compactMap { $0.1 }
    if rest.count <= 1 { return (equalities, rest.first) }
    return (equalities, expression.with(.list(.and, items: rest)))
  }
  if case .apply(let op, let args) = expression.core, case .internal(let builtin) = op.core {
    if builtin == .conj && args.count == 2 {
      let left = extractEqualities(args[0])
      let right = extractEqualities(args[1])
      let equalities = left.0 + right.0
      if let lhs = left.1, let rhs = right.1 {
        return (equalities, expression.with(.apply(operator: op, args: [lhs, rhs])))
      }
      return (equalities, left.1 ?? right.1)
    }
    if builtin == .eq { return ([expression], nil) }
  }
  if case .internal(.true) = expression.core { return ([], nil) }
  if case .quant(.forall, let bounds, let body) = expression.core, bounds.allSatisfy(isUnbounded) {
    let extracted = extractEqualities(body)
    func quantify(_ inner: Expr, _ from: Expr) -> Expr {
      placeAt(.quant(.forall, bounds: bounds, body: inner), from.props)
    }
    return (extracted.0.map { quantify($0, $0) }, extracted.1.map { quantify($0, expression) })
  }
  return ([], expression)
}

func flatten(_ sequent: Sequent) throws -> Sequent {
  let hyps = sequent.context
  let count = hyps.count
  var context: [Hyp] = []
  var outLen = 0
  var isIdentity = true
  let sub = TableSubstitution(
    inLen: 0, outLen: 0, outPos: Array(repeating: 0, count: count), exprs: [],
    rawExprs: nil, tailDelta: 0, isIdentity: true)
  for (hypIndex, hyp) in hyps.enumerated() {
    sub.inLen = hypIndex
    sub.outLen = outLen
    sub.tailDelta = outLen - hypIndex
    sub.isIdentity = isIdentity
    guard case .fact(var fact) = hyp.core, fact.visibility == .visible else {
      let skipSub = isIdentity || prepNormalizeIsHidden(hyp)
      context.append(skipSub ? hyp : try substituteHyp(.table(sub), hyp))
      sub.outPos[hypIndex] = outLen
      outLen += 1
      continue
    }
    let (eqs, rest) = extractEqualities(fact.expression)
    let factCount = (rest == nil ? 0 : 1) + eqs.count
    sub.outPos[hypIndex] = outLen
    if factCount == 1, let expression = rest ?? eqs.first {
      let mapped = isIdentity ? expression : try substituteExpr(.table(sub), expression)
      let isUnchanged = mapped === fact.expression
      fact.expression = mapped
      context.append(isUnchanged ? hyp : hyp.with(.fact(fact)))
      outLen += 1
      continue
    }
    var idx = 0
    if let rest {
      fact.expression = isIdentity ? rest : try substituteExpr(.table(sub), rest)
      context.append(hyp.with(.fact(fact)))
      idx = 1
    }
    for equality in eqs {
      let mapped = isIdentity ? equality : try substituteExpr(.table(sub), equality)
      fact.expression = idx == 0 ? mapped : try shiftExpr(idx, mapped)
      context.append(hyp.with(.fact(fact)))
      idx += 1
    }
    outLen += factCount
    isIdentity = false
  }
  sub.inLen = count
  sub.outLen = outLen
  sub.tailDelta = outLen - count
  sub.isIdentity = isIdentity
  return Sequent(
    context: context,
    active: isIdentity ? sequent.active : try substituteExpr(.table(sub), sequent.active))
}
