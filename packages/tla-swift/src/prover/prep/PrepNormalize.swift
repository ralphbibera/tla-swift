/// tla-ts src/prover/prep/normalize.ts
import Foundation

private final class DefinitionExpander {
  let isPragmaExpanded: Bool

  init(_ isPragmaExpanded: Bool) { self.isPragmaExpanded = isPragmaExpanded }

  func expand(_ sequent: Sequent) throws -> Sequent {
    let keys = sequent.context
    let count = keys.count
    var context: [Hyp] = []
    let sub = TableSubstitution(
      inLen: 0, outLen: 0, outPos: Array(repeating: 0, count: count),
      exprs: Array(repeating: nil, count: count), rawExprs: Array(repeating: nil, count: count),
      tailDelta: 0, isIdentity: true)
    var outLen = 0
    var isIdentity = true
    for (index, hyp) in keys.enumerated() {
      sub.inLen = index
      sub.outLen = outLen
      sub.tailDelta = outLen - index
      sub.isIdentity = isIdentity
      if let body = getExpandedDefinitionBody(hyp, isPragmaExpanded) {
        sub.outPos[index] = ~outLen
        sub.rawExprs?[index] = body
        sub.exprs[index] = nil
        isIdentity = false
      } else {
        let mapped = isIdentity ? hyp : try substituteHyp(.table(sub), hyp)
        sub.outPos[index] = outLen
        sub.rawExprs?[index] = nil
        sub.exprs[index] = nil
        outLen += 1
        context.append(mapped)
      }
    }
    sub.inLen = count
    sub.outLen = outLen
    sub.tailDelta = outLen - count
    sub.isIdentity = isIdentity
    return Sequent(
      context: context,
      active: isIdentity ? sequent.active : try substituteExpr(.table(sub), sequent.active))
  }
}

private func createDefinitionExpander(_ isPragmaExpanded: Bool) -> DefinitionExpander {
  DefinitionExpander(isPragmaExpanded)
}

func getExpandedDefinitionBody(_ hyp: Hyp, _ isPragmaExpanded: Bool) -> Expr? {
  guard case .defn(let hypothesis) = hyp.core else { return nil }
  switch hypothesis.definition.core {
  case .bpragma(_, let body, _) where isPragmaExpanded: return body
  case .operator(_, let body, _) where hypothesis.visibility == .visible: return body
  default: return nil
  }
}

func expandDefs(_ sequent: Sequent, _ isPragmaExpanded: Bool = true) throws -> Sequent {
  try createDefinitionExpander(isPragmaExpanded).expand(sequent)
}

private func isTemporalBuiltin(_ builtin: ProofBuiltin) -> Bool {
  builtin == .boxTrue || builtin == .boxFalse || builtin == .diamond
    || builtin == .actplus || builtin == .leadsto || builtin == .cdot
}

final class PrepNormalizeScanner {
  var scanHasTemporal = false
  var scanHasExcept = false

  func scanExprList(_ items: [Expr]) throws -> [Expr]? {
    var out: [Expr]?
    for (index, item) in items.enumerated() {
      let mapped = try scanAndNormalizeLet(item)
      if mapped !== item {
        if out == nil { out = items }
        out?[index] = mapped
      }
    }
    return out
  }

  func scanBounds(_ bounds: [ProofBound]) throws -> [ProofBound]? {
    var out: [ProofBound]?
    for (index, bound) in bounds.enumerated() {
      guard case .domain(let expression) = bound.domain else { continue }
      let mapped = try scanAndNormalizeLet(expression)
      if mapped !== expression {
        if out == nil { out = bounds }
        out?[index].domain = .domain(mapped)
      }
    }
    return out
  }

  func scanAndNormalizeLet(_ expression: Expr) throws -> Expr {
    switch expression.core {
    case .ix, .internal, .opaque, .string, .num, .at:
      return expression
    case .apply(let op, let oldArgs):
      if case .internal(let builtin) = op.core {
        if isTemporalBuiltin(builtin) { scanHasTemporal = true }
        guard let args = try scanExprList(oldArgs) else { return expression }
        return expression.with(.apply(operator: op, args: args))
      }
      let mappedOp = try scanAndNormalizeLet(op)
      let args = try scanExprList(oldArgs)
      return mappedOp === op && args == nil
        ? expression : expression.with(.apply(operator: mappedOp, args: args ?? oldArgs))
    case .fcnApp(let fn, let oldArgs):
      let mapped = try scanAndNormalizeLet(fn)
      let args = try scanExprList(oldArgs)
      return mapped === fn && args == nil
        ? expression : expression.with(.fcnApp(function: mapped, args: args ?? oldArgs))
    case .list(let bullet, let items):
      guard let mapped = try scanExprList(items) else { return expression }
      return expression.with(.list(bullet, items: mapped))
    case .setEnum(let elements):
      guard let mapped = try scanExprList(elements) else { return expression }
      return expression.with(.setEnum(mapped))
    case .tuple(let elements):
      guard let mapped = try scanExprList(elements) else { return expression }
      return expression.with(.tuple(mapped))
    case .dot(let inner, let field):
      let mapped = try scanAndNormalizeLet(inner)
      return mapped === inner ? expression : expression.with(.dot(mapped, field: field))
    case .parens(let inner, let form):
      let mapped = try scanAndNormalizeLet(inner)
      return mapped === inner ? expression : expression.with(.parens(mapped, form: form))
    case .with(let inner, let method):
      let mapped = try scanAndNormalizeLet(inner)
      return mapped === inner ? expression : expression.with(.with(mapped, method: method))
    case .arrow(let oldDomain, let oldRange):
      let domain = try scanAndNormalizeLet(oldDomain)
      let range = try scanAndNormalizeLet(oldRange)
      return domain === oldDomain && range === oldRange
        ? expression : expression.with(.arrow(domain: domain, range: range))
    case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
      let condition = try scanAndNormalizeLet(oldCondition)
      let consequent = try scanAndNormalizeLet(oldConsequent)
      let alternative = try scanAndNormalizeLet(oldAlternative)
      if condition === oldCondition && consequent === oldConsequent
        && alternative === oldAlternative
      {
        return expression
      }
      return expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
    case .quant(let quantifier, let oldBounds, let oldBody):
      let bounds = try scanBounds(oldBounds)
      let body = try scanAndNormalizeLet(oldBody)
      return bounds == nil && body === oldBody
        ? expression : expression.with(.quant(quantifier, bounds: bounds ?? oldBounds, body: body))
    case .fcn(let oldBounds, let oldBody):
      let bounds = try scanBounds(oldBounds)
      let body = try scanAndNormalizeLet(oldBody)
      return bounds == nil && body === oldBody
        ? expression : expression.with(.fcn(bounds: bounds ?? oldBounds, body: body))
    case .setSt(let name, let oldDomain, let oldBody):
      let domain = try scanAndNormalizeLet(oldDomain)
      let body = try scanAndNormalizeLet(oldBody)
      if domain === oldDomain && body === oldBody { return expression }
      return expression.with(.setSt(name: name, domain: domain, body: body))
    case .setOf(let oldElement, let oldBounds):
      let bounds = try scanBounds(oldBounds)
      let element = try scanAndNormalizeLet(oldElement)
      return bounds == nil && element === oldElement
        ? expression : expression.with(.setOf(element: element, bounds: bounds ?? oldBounds))
    case .lambda(let params, let oldBody):
      let body = try scanAndNormalizeLet(oldBody)
      return body === oldBody ? expression : expression.with(.lambda(params: params, body: body))
    case .tquant(let quantifier, let names, let oldBody):
      let body = try scanAndNormalizeLet(oldBody)
      return body === oldBody
        ? expression : expression.with(.tquant(quantifier, names: names, body: body))
    case .tsub, .fair:
      scanHasTemporal = true
      return try mapChildren(expression, scanAndNormalizeLet)
    case .except:
      scanHasExcept = true
      return try mapChildren(expression, scanAndNormalizeLet)
    case .letIn(let definitions, let body):
      return try scanLet(expression, definitions, body)
    case .sequent(let sequent):
      return try scanSequent(expression, sequent)
    default:
      return try mapChildren(expression, scanAndNormalizeLet)
    }
  }

  private func scanLet(_ expression: Expr, _ definitions: [Defn], _ body: Expr) throws -> Expr {
    var current = expression
    var currentDefinitions = definitions
    var currentBody = body
    while let definition = currentDefinitions.first {
      let definitionBody: Expr
      switch definition.core {
      case .operator(_, let inner, _), .bpragma(_, let inner, _): definitionBody = inner
      case .instance:
        throw TlaProofError(
          "Found INSTANCE in Expr.Elab.let_normalize, all INSTANCE statements have been replaced with definitions in Module.Elab "
        )
      default: throw TlaProofError("Expr.Elab.let_normalize")
      }
      let op = try scanAndNormalizeLet(definitionBody)
      let rest = current.with(
        .letIn(definitions: Array(currentDefinitions.dropFirst()), body: currentBody))
      let substituted = try substituteExpr(consSubstitution(op, shift(0)), rest)
      guard case .letIn(let nextDefinitions, let nextBody) = substituted.core else {
        return try scanAndNormalizeLet(substituted)
      }
      current = substituted
      currentDefinitions = nextDefinitions
      currentBody = nextBody
    }
    return try scanAndNormalizeLet(currentBody)
  }

  private func scanSequent(_ expression: Expr, _ sequent: Sequent) throws -> Expr {
    let oldContext = sequent.context
    var context: [Hyp]?
    for (index, hyp) in oldContext.enumerated() {
      let savedTemporal = scanHasTemporal
      let isHidden = prepNormalizeIsHidden(hyp)
      let mapped = try mapHyp(hyp, scanAndNormalizeLet, "all")
      if isHidden { scanHasTemporal = savedTemporal }
      if mapped !== hyp {
        if context == nil { context = oldContext }
        context?[index] = mapped
      }
    }
    let active = try scanAndNormalizeLet(sequent.active)
    return context == nil && active === sequent.active
      ? expression
      : expression.with(.sequent(Sequent(context: context ?? oldContext, active: active)))
  }
}

func prepNormalizeIsHidden(_ hyp: Hyp) -> Bool {
  switch hyp.core {
  case .fact(let fact): return fact.visibility == .hidden
  case .defn(let definition): return definition.visibility == .hidden
  default: return false
  }
}

private func getAccess(_ base: Expr, _ point: ExceptPoint) -> Expr {
  switch point {
  case .dot(let field): return placeAt(.dot(base, field: field), base.props)
  case .apply(let expression):
    return placeAt(.fcnApp(function: base, args: [expression]), base.props)
  }
}

private func isSameHead(_ left: ExceptPoint, _ right: ExceptPoint) throws -> Bool {
  switch (left, right) {
  case (.dot(let left), .dot(let right)): return left.utf16.elementsEqual(right.utf16)
  case (.apply(let left), .apply(let right)): return try isEqualExpr(left, right)
  default: return false
  }
}

private func getRecordField(_ record: Expr, _ point: ExceptPoint) -> ProofField? {
  let name: String?
  switch point {
  case .dot(let field): name = field
  case .apply(let expression):
    if case .string(let value) = expression.core { name = value } else { name = nil }
  }
  guard case .record(let fields) = record.core, let name else { return nil }
  return fields.first { $0.name.utf16.elementsEqual(name.utf16) }
}

private final class PrepNormalizeExcept {
  let except: Expr
  init(_ except: Expr) { self.except = except }

  func select(_ base: Expr, _ point: ExceptPoint) -> Expr {
    getRecordField(base, point)?.value ?? getAccess(base, point)
  }

  func update(_ base: Expr, _ point: ExceptPoint, _ value: Expr) -> Expr {
    let field = getRecordField(base, point)
    guard case .record(let entries) = base.core, let field else {
      return placeAt(
        .except(function: base, specs: [ExceptSpec(trail: [point], value: value)]), except.props)
    }
    let fields = entries.map {
      $0.name.utf16.elementsEqual(field.name.utf16) ? ProofField(name: $0.name, value: value) : $0
    }
    return placeAt(.record(fields), base.props)
  }

  func apply(_ base: Expr, _ specs: ArraySlice<ExceptSpec>) throws -> Expr {
    guard let first = specs.first else { return base }
    guard let head = first.trail.first else { return try apply(first.value, specs.dropFirst()) }
    let end =
      try specs.firstIndex { spec in
        guard let point = spec.trail.first else { return true }
        return !(try isSameHead(point, head))
      } ?? specs.endIndex
    let tails = specs[..<end].map {
      ExceptSpec(trail: Array($0.trail.dropFirst()), value: $0.value)
    }
    return try apply(update(base, head, apply(select(base, head), tails[...])), specs[end...])
  }
}

func normalizeExcept(_ expression: Expr) throws -> Expr {
  guard case .except(let function, let specs) = expression.core else {
    return try mapChildren(expression, normalizeExcept)
  }
  return try PrepNormalizeExcept(expression).apply(
    normalizeExcept(function), mapExceptSpecs(specs, normalizeExcept)[...])
}

func normalizeSequent(_ sequent: Sequent) throws -> Sequent {
  let scanner = PrepNormalizeScanner()
  var letHyps: [Hyp] = []
  var hasExcepts: [Bool] = []
  var isContextNonTemporal = true
  for hyp in sequent.context {
    let isHidden = prepNormalizeIsHidden(hyp)
    scanner.scanHasTemporal = false
    scanner.scanHasExcept = false
    let mapped = try mapHyp(hyp, scanner.scanAndNormalizeLet, "all")
    if !isHidden && scanner.scanHasTemporal { isContextNonTemporal = false }
    letHyps.append(mapped)
    hasExcepts.append(scanner.scanHasExcept)
  }
  scanner.scanHasTemporal = false
  scanner.scanHasExcept = false
  let active = try scanner.scanAndNormalizeLet(sequent.active)
  let activeHasExcept = scanner.scanHasExcept
  let isAllNonTemporal = isContextNonTemporal && !scanner.scanHasTemporal
  var finalContext = letHyps
  if isAllNonTemporal {
    for index in letHyps.indices where hasExcepts[index] {
      let normalized = try mapHyp(letHyps[index], normalizeExcept, "all")
      if normalized !== letHyps[index] { finalContext[index] = normalized }
    }
  }
  return isAllNonTemporal
    ? Sequent(context: finalContext, active: activeHasExcept ? try normalizeExcept(active) : active)
    : Sequent(context: letHyps, active: active)
}

// Only the first frontend the methods cite, in tlapm's order, transforms the obligation.
func expandEnabledCdot(
  _ sequent: Sequent, _ locus: Locus?, _ isEnabledAxiomsSound: Bool?,
  _ frontends: OrderedSet<Prover>, _ onWarning: @escaping Warn
) throws -> Sequent {
  let isEnabled = frontends.has("expandenabled")
  let isCdot = frontends.has("expandcdot")
  let isAutoUse = frontends.has("autouse")
  let isLambdify = frontends.has("lambdify")
  if !isEnabled && !isCdot && !isLambdify {
    if frontends.has("levelcomparison") { return try checkLevelChange(sequent) }
    if !frontends.has("enabledaxioms") { return sequent }
    if isEnabledAxiomsSound != nil {
      onWarning(ObligationWarning(text: "expr has ENABLEDaxioms property ===", channel: .stdout))
    }
    if isEnabledAxiomsSound == false {
      throw TlaProverError("ENABLEDaxioms depends on assumptions of level > 1 \n\n")
    }
    return try implicationToEnabled(sequent, locus, onWarning)
  }
  let anonymizer = createAnonymizer(
    { throw TlapmBugError() }, { _, _ in throw TlapmBugError() }, { _ in })
  let expression = Expr(.sequent(sequent))
  let result =
    isEnabled || isCdot
    ? try expandActionOperators(
      anonymizer, onWarning, nil, expression,
      ActionOptions(isEnabled: isEnabled, isCdot: isCdot, isAutoUse: isAutoUse))
    : try lambdify(
      anonymizer, onWarning, nil, expression,
      ActionOptions(isEnabled: true, isCdot: true, isAutoUse: isAutoUse))
  guard case .sequent(let item) = result.core else { throw TlapmBugError() }
  return item
}

struct DeferredHiddenTable {
  var origContext: [Hyp]
  var outPos: [Int]
  var rawExprs: [Expr?]
  var exprs: [ExprCore?]
  var outToOrig: [Int32]
  var factTags: [UInt8]
  var isAllNonTemporal: Bool
}

// WeakMap keyed by Sequent object identity; guarded by lock for concurrent prover tasks.
final class DeferredHiddenMap: @unchecked Sendable {
  private let lock = NSLock()
  private let map = WeakMap<Sequent, DeferredHiddenTable>()

  func get(_ key: Sequent) -> DeferredHiddenTable? {
    lock.lock()
    defer { lock.unlock() }
    return map.get(key)
  }

  func set(_ key: Sequent, _ value: DeferredHiddenTable) {
    lock.lock()
    defer { lock.unlock() }
    map.set(key, value)
  }
}

let deferredHiddenMap = DeferredHiddenMap()

func getOrigLevelInfos(_ origContext: [Hyp]) throws -> (infos: [LevelInfo], hasExcept: [UInt8]) {
  var infos: [LevelInfo] = []
  var hasExcept: [UInt8] = []
  let scanner = PrepNormalizeScanner()
  for (index, hyp) in origContext.enumerated() {
    resetLevelScanFlags()
    var info = try getHypLevelInfoFlat(origContext, infos, index, hyp)
    if levelScanFlags & levelFlagLet != 0, case .defn = hyp.core {
      let letNormalized = try mapHyp(hyp, scanner.scanAndNormalizeLet, "all")
      resetLevelScanFlags()
      info = try getHypLevelInfoFlat(origContext, infos, index, letNormalized)
    }
    infos.append(info)
    hasExcept.append(levelScanFlags & levelFlagExcept != 0 ? 1 : 0)
  }
  return (infos, hasExcept)
}

func materializeDeferredHyp(_ table: DeferredHiddenTable, _ outIndex: Int, _ hyp: Hyp) throws
  -> Hyp
{
  let origIndex = table.outToOrig.indices.contains(outIndex) ? Int(table.outToOrig[outIndex]) : -1
  if origIndex < 0 { return hyp }
  var mapped = hyp
  if outIndex != origIndex {
    let sub = TableSubstitution(
      inLen: origIndex, outLen: outIndex, outPos: table.outPos, exprs: table.exprs,
      rawExprs: table.rawExprs, tailDelta: outIndex - origIndex, isIdentity: false)
    mapped = try substituteHyp(.table(sub), hyp)
  }
  let scanner = PrepNormalizeScanner()
  scanner.scanHasExcept = false
  mapped = try mapHyp(mapped, scanner.scanAndNormalizeLet, "all")
  if table.isAllNonTemporal && scanner.scanHasExcept {
    mapped = try mapHyp(mapped, normalizeExcept, "all")
  }
  return mapped
}
