/// tla-ts src/obligations/expression.ts

func getLocusStart(_ locus: Locus) -> String {
  "line \(locus.startLine), character \(locus.startColumn)"
}

func getLocusPosition(_ locus: Locus) -> String {
  let end = locus.endColumn &- 1
  if locus.startLine != locus.endLine {
    return
      "line \(locus.startLine), character \(locus.startColumn) to line \(locus.endLine), character \(end)"
  }
  return locus.startColumn >= end
    ? getLocusStart(locus)
    : "line \(locus.startLine), characters \(locus.startColumn)-\(end)"
}

func getLocusText(_ locus: Locus) -> String {
  "File \(toJsonText(locus.file)), \(getLocusPosition(locus))"
}

func getLocationText(_ locus: Locus?) -> String {
  locus.map(getLocusText) ?? "<unknown location>"
}

func getAtPrefix(_ locus: Locus?) -> String {
  "\(getLocationText(locus)):\n"
}

func getErrorNote(_ locus: Locus?, _ message: String) -> ObligationWarning {
  ObligationWarning(text: "\(getAtPrefix(locus))Error: \(message)", channel: .stderr)
}

func getErrorSetting(_ locus: Locus?, _ message: String) -> ObligationWarning {
  ObligationWarning(text: message, channel: .error, locus: locus)
}

func warnError(_ onWarning: Warn, _ locus: Locus?, _ message: String) {
  onWarning(getErrorNote(locus, message))
  onWarning(getErrorSetting(locus, message))
}

func getLocusPrefix(_ locus: Locus?) -> String {
  locus.map { "\(getLocusText($0)) :\n" } ?? ""
}

func placeAt(_ core: ExprCore, _ from: ExprProps) -> Expr {
  Expr(core, from)
}

let atNowhere = Expr(.at(isExcept: false))

func getTrue(_ from: ExprProps) -> Expr {
  placeAt(.internal(.true), from)
}

func getCitedDefinition(_ context: [Hyp], _ index: Int, _ expression: Expr) -> Hyp? {
  let op: Expr
  if case .apply(let target, _) = expression.core { op = target } else { op = expression }
  guard case .ix(let offset) = op.core, offset >= 1 else { return nil }
  let (position, overflow) = index.subtractingReportingOverflow(offset)
  guard !overflow, context.indices.contains(position) else { return nil }
  let target = context[position]
  if case .defn = target.core { return target }
  return nil
}

func getHypName(_ hyp: Hyp) -> String? {
  switch hyp.core {
  case .fresh(let fresh): return fresh.name
  case .flex(let name): return name
  case .defn(let defn): return defn.definition.name
  case .fact: return nil
  }
}

func isBuiltinApply(_ expression: Expr, _ builtin: ProofBuiltin) -> Bool {
  guard case .apply(let op, _) = expression.core, case .internal(let actual) = op.core else {
    return false
  }
  return actual == builtin
}

func applyBuiltin(_ builtin: ProofBuiltin, _ args: [Expr], _ from: ExprProps) -> Expr {
  placeAt(.apply(operator: placeAt(.internal(builtin), from), args: args), from)
}

func exprifySequent(_ sequent: Sequent) -> ExprCore {
  sequent.context.isEmpty ? sequent.active.core : .sequent(sequent)
}

func adjoin(_ scope: ProofScope?, _ hyp: Hyp) -> ProofScope {
  let name = getHypName(hyp)
  guard let scope else {
    return ProofScope(
      hyp: hyp, rest: nil, skip: nil, skipStep: 0, size: 1, name: name,
      nextNamed: nil, namedCount: name == nil ? 0 : 1)
  }
  let mid = scope.skip
  let isJumpable = mid?.skip != nil && scope.skipStep == mid?.skipStep
  return ProofScope(
    hyp: hyp, rest: scope, skip: isJumpable ? mid?.skip : scope,
    skipStep: isJumpable ? 1 + 2 * scope.skipStep : 1, size: scope.size + 1, name: name,
    nextNamed: scope.name != nil ? scope : scope.nextNamed,
    namedCount: scope.namedCount + (name == nil ? 0 : 1))
}

func adjoinAll(_ scope: ProofScope?, _ hyps: [Hyp]) -> ProofScope? {
  hyps.reduce(scope) { adjoin($0, $1) }
}

func getScopeHyps(_ scope: ProofScope?) -> [Hyp] {
  var hyps: [Hyp] = []
  hyps.reserveCapacity(scope?.size ?? 0)
  var current = scope
  while let node = current {
    hyps.append(node.hyp)
    current = node.rest
  }
  return Array(hyps.reversed())
}

private func getNameMap(_ checkpoint: ProofScope) -> [String: ProofScope] {
  if let nameMap = checkpoint.nameMap { return nameMap }
  var chain: [ProofScope] = []
  var cur: ProofScope? = checkpoint
  while let node = cur, node === checkpoint || (node.namedCount & 31) != 0 {
    chain.append(node)
    cur = node.nextNamed
  }
  var map = cur.map(getNameMap) ?? [:]
  for index in chain.indices.reversed() {
    let node = chain[index]
    if let name = node.name { map[name] = node }
  }
  checkpoint.nameMap = map
  return map
}

func findNamed(_ scope: ProofScope?, _ name: String) -> (depth: Int, hyp: Hyp)? {
  guard let scope else { return nil }
  let size = scope.size
  var current = scope.name != nil ? scope : scope.nextNamed
  while let node = current {
    if let nodeName = node.name, nodeName.utf16.elementsEqual(name.utf16) {
      return (depth: size - node.size, hyp: node.hyp)
    }
    if (node.namedCount & 31) == 0 {
      guard let hit = getNameMap(node)[name] else { return nil }
      return (depth: size - hit.size, hyp: hit.hyp)
    }
    current = node.nextNamed
  }
  return nil
}

func getScopeAt(_ scope: ProofScope?, _ depth: Int) -> ProofScope? {
  var current = scope
  var remaining = depth
  while remaining > 0, let node = current {
    if let skip = node.skip, remaining >= node.skipStep {
      remaining -= node.skipStep
      current = skip
    } else {
      remaining -= 1
      current = node.rest
    }
  }
  return current
}

func getHyp(_ scope: ProofScope?, _ index: Int) throws -> Hyp {
  let depth = index == Int.min ? index : index - 1
  guard let hyp = getScopeAt(scope, depth)?.hyp else { throw TlapmBugError() }
  return hyp
}

func mapAccumulate<State, Item, Result>(
  _ state: State, _ items: [Item], _ step: (State, Item) throws -> (State, Result)
) rethrows -> (State, [Result]) {
  var results: [Result] = []
  let final = try items.reduce(state) { current, item in
    let (next, result) = try step(current, item)
    results.append(result)
    return next
  }
  return (final, results)
}

func createContextMap<State>(
  _ initial: State, _ step: @escaping (State, Hyp, Hyp) throws -> (State, Hyp?)
) -> ContextMap<State> {
  ContextMap(initial, step)
}

final class ContextMap<State> {
  private let initial: State
  private let step: (State, Hyp, Hyp) throws -> (State, Hyp?)

  init(_ initial: State, _ step: @escaping (State, Hyp, Hyp) throws -> (State, Hyp?)) {
    self.initial = initial
    self.step = step
  }

  func callAsFunction(_ keys: [Hyp], _ inputs: [Hyp]? = nil) throws -> (
    state: State, context: [Hyp]
  ) {
    let inputs = inputs ?? keys
    var context: [Hyp] = []
    var state = initial
    for index in keys.indices {
      guard inputs.indices.contains(index) else { throw TlapmBugError() }
      let (next, hyp) = try step(state, inputs[index], keys[index])
      state = next
      if let hyp { context.append(hyp) }
    }
    return (state: state, context: context)
  }
}

func getFresh(_ name: String, _ level: ProofLevel, _ shape: Shape = 0) -> Hyp {
  Hyp(.fresh(FreshHyp(name: name, shape: shape, level: level, domainVisibility: .visible)))
}

func getBoundedFresh(_ name: String, _ domain: Expr) -> Hyp {
  Hyp(
    .fresh(
      FreshHyp(
        name: name, shape: 0, level: .constant, domain: domain, domainVisibility: .visible)))
}

func getFact(_ expression: Expr, _ visibility: Visibility, _ time: Time, _ location: Locus?) -> Hyp
{
  Hyp(.fact(FactHyp(expression: expression, visibility: visibility, time: time)), location)
}

func getDefinitionHyp(
  _ definition: Defn, _ whereDefined: WhereDefined, _ visibility: Visibility, _ isLocal: Bool,
  _ location: Locus?
) -> Hyp {
  Hyp(
    .defn(
      DefnHyp(
        definition: definition, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal
      )),
    location)
}

func getBoundFresh(_ bound: ProofBound) -> Hyp {
  getFresh(bound.name, bound.level)
}

func getParamFresh(_ param: ProofParam) -> Hyp {
  getFresh(param.name, .unknown, param.shape)
}

func getLocalDefn(_ definition: Defn) -> Hyp {
  Hyp(
    .defn(
      DefnHyp(
        definition: definition, whereDefined: .user, visibility: .visible, isLocal: true)))
}

func stripProps(_ expression: Expr) -> ExprCore {
  expression.core
}

func mapBoundDomains(_ bounds: [ProofBound], _ map: (Expr) throws -> Expr) rethrows -> [ProofBound]
{
  try mapBoundDomainsScoped((), bounds) { _, domain in try map(domain) } ?? bounds
}

func mapSelectorArgs(
  _ selector: ProofSelector, _ map: (Expr) throws -> Expr
) rethrows -> ProofSelector {
  try mapSelectorArgsScoped((), selector) { _, arg in try map(arg) } ?? selector
}

func mapExceptSpecs(_ specs: [ExceptSpec], _ map: (Expr) throws -> Expr) rethrows -> [ExceptSpec] {
  try mapExceptSpecsScoped((), specs) { _, inner in try map(inner) } ?? specs
}

func mapDefnBody(_ definition: Defn, _ map: (Expr) throws -> Expr) rethrows -> Defn {
  switch definition.core {
  case .operator(let name, let body, let shouldBindSelf):
    let mapped = try map(body)
    return mapped === body
      ? definition
      : definition.with(.operator(name: name, body: mapped, shouldBindSelf: shouldBindSelf))
  case .bpragma(let name, let body, let methods):
    let mapped = try map(body)
    return mapped === body
      ? definition
      : definition.with(.bpragma(name: name, body: mapped, methods: methods))
  case .recursive, .instance:
    return definition
  }
}

func mapHyp(_ hyp: Hyp, _ map: (Expr) throws -> Expr, _ hyps: String) rethrows -> Hyp {
  switch hyp.core {
  case .fresh(var fresh):
    guard let domain = fresh.domain else { return hyp }
    let mapped = try map(domain)
    if mapped === domain { return hyp }
    fresh.domain = mapped
    return hyp.with(.fresh(fresh))
  case .flex:
    return hyp
  case .defn(var defn):
    if hyps == "visible" && defn.visibility == .hidden { return hyp }
    let definition = try mapDefnBody(defn.definition, map)
    if definition === defn.definition { return hyp }
    defn.definition = definition
    return hyp.with(.defn(defn))
  case .fact(var fact):
    if hyps == "visible" && fact.visibility == .hidden { return hyp }
    let expression = try map(fact.expression)
    if expression === fact.expression { return hyp }
    fact.expression = expression
    return hyp.with(.fact(fact))
  }
}

private func mapBoundDomainsScoped<State>(
  _ state: State, _ bounds: [ProofBound], _ map: (State, Expr) throws -> Expr
) rethrows -> [ProofBound]? {
  var result: [ProofBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    if case .domain(let domain) = bound.domain {
      let mapped = try map(state, domain)
      if mapped !== domain {
        if result == nil { result = bounds }
        result?[index].domain = .domain(mapped)
      }
    }
  }
  return result
}

func mapSelectorArgsScoped<State>(
  _ state: State, _ selector: ProofSelector, _ map: (State, Expr) throws -> Expr
) rethrows -> ProofSelector? {
  let args: [Expr]
  switch selector {
  case .instance(let items), .label(_, let items): args = items
  default: return nil
  }
  var result: [Expr]?
  for index in args.indices {
    let mapped = try map(state, args[index])
    if mapped !== args[index] {
      if result == nil { result = args }
      result?[index] = mapped
    }
  }
  guard let result else { return nil }
  if case .label(let label, _) = selector { return .label(label, args: result) }
  return .instance(args: result)
}

func mapExceptSpecsScoped<State>(
  _ state: State, _ specs: [ExceptSpec], _ map: (State, Expr) throws -> Expr
) rethrows -> [ExceptSpec]? {
  var result: [ExceptSpec]?
  for index in specs.indices {
    let spec = specs[index]
    let value = try map(state, spec.value)
    let trail = spec.trail
    var mappedTrail: [ExceptPoint]?
    for pointIndex in trail.indices {
      if case .apply(let point) = trail[pointIndex] {
        let mapped = try map(state, point)
        if mapped !== point {
          if mappedTrail == nil { mappedTrail = trail }
          mappedTrail?[pointIndex] = .apply(mapped)
        }
      }
    }
    if value !== spec.value || mappedTrail != nil {
      if result == nil { result = specs }
      result?[index] = ExceptSpec(trail: mappedTrail ?? trail, value: value)
    }
  }
  return result
}

private func mapDefnBodyScoped<State>(
  _ state: State, _ definition: Defn, _ map: (State, Expr) throws -> Expr
) rethrows -> Defn {
  try mapDefnBody(definition) { try map(state, $0) }
}

private func mapHypScoped<State>(
  _ state: State, _ hyp: Hyp, _ map: (State, Expr) throws -> Expr, _ hyps: String
) rethrows -> Hyp {
  try mapHyp(hyp, { try map(state, $0) }, hyps)
}

private func mapExprList<State>(
  _ state: State, _ items: [Expr], _ map: (State, Expr) throws -> Expr
) rethrows -> [Expr]? {
  var result: [Expr]?
  for index in items.indices {
    let item = items[index]
    let mapped = try map(state, item)
    if mapped !== item {
      if result == nil { result = items }
      result?[index] = mapped
    }
  }
  return result
}

// Children map in OCaml's order, last argument first, which decides the error tlapm reports.
func mapScoped<State>(
  _ state: State, _ expression: Expr, _ map: (State, Expr) throws -> Expr,
  _ bind: (State, Hyp) throws -> State, _ hyps: String = "visible"
) rethrows -> Expr {
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .lambda(let params, let body):
    var inner = state
    for param in params {
      let fresh = getParamFresh(param)
      inner = try bind(inner, param.location.map { Hyp(fresh.core, $0) } ?? fresh)
    }
    let mapped = try map(inner, body)
    return mapped === body ? expression : expression.with(.lambda(params: params, body: mapped))
  case .sequent(let sequent):
    var inner = state
    var context: [Hyp]?
    for index in sequent.context.indices {
      let hyp = sequent.context[index]
      let current = inner
      let mapped = try mapHypScoped(current, hyp, map, hyps)
      inner = try bind(current, mapped)
      if mapped !== hyp {
        if context == nil { context = sequent.context }
        context?[index] = mapped
      }
    }
    let active = try map(inner, sequent.active)
    return context == nil && active === sequent.active
      ? expression
      : expression.with(.sequent(Sequent(context: context ?? sequent.context, active: active)))
  case .letIn(let oldDefinitions, let body):
    var inner = state
    var definitions: [Defn]?
    for index in oldDefinitions.indices {
      let definition = oldDefinitions[index]
      let current = inner
      let mapped = try mapDefnBodyScoped(current, definition, map)
      inner = try bind(current, getLocalDefn(mapped))
      if mapped !== definition {
        if definitions == nil { definitions = oldDefinitions }
        definitions?[index] = mapped
      }
    }
    let mapped = try map(inner, body)
    return definitions == nil && mapped === body
      ? expression
      : expression.with(.letIn(definitions: definitions ?? oldDefinitions, body: mapped))
  case .quant(_, let oldBounds, let body), .fcn(let oldBounds, let body):
    let bounds = try mapBoundDomainsScoped(state, oldBounds, map)
    var inner = state
    for bound in bounds ?? oldBounds { inner = try bind(inner, getBoundFresh(bound)) }
    let mapped = try map(inner, body)
    if bounds == nil && mapped === body { return expression }
    if case .quant(let quantifier, _, _) = expression.core {
      return expression.with(.quant(quantifier, bounds: bounds ?? oldBounds, body: mapped))
    }
    return expression.with(.fcn(bounds: bounds ?? oldBounds, body: mapped))
  case .setOf(let element, let oldBounds):
    let bounds = try mapBoundDomainsScoped(state, oldBounds, map)
    var inner = state
    for bound in bounds ?? oldBounds { inner = try bind(inner, getBoundFresh(bound)) }
    let mapped = try map(inner, element)
    return bounds == nil && mapped === element
      ? expression : expression.with(.setOf(element: mapped, bounds: bounds ?? oldBounds))
  case .tquant(let quantifier, let names, let body):
    var inner = state
    for name in names { inner = try bind(inner, Hyp(.flex(name: name))) }
    let mapped = try map(inner, body)
    return mapped === body
      ? expression
      : expression.with(.tquant(quantifier, names: names, body: mapped))
  case .choose(let name, let oldDomain, let oldBody):
    let domain = try oldDomain.map { try map(state, $0) }
    let hyp = domain.map { getBoundedFresh(name, $0) } ?? getFresh(name, .constant)
    let body = try map(try bind(state, hyp), oldBody)
    return domain === oldDomain && body === oldBody
      ? expression : expression.with(.choose(name: name, domain: domain, body: body))
  case .setSt(let name, let oldDomain, let oldBody):
    let domain = try map(state, oldDomain)
    let hyp = getBoundedFresh(name, domain)
    let body = try map(try bind(state, hyp), oldBody)
    return domain === oldDomain && body === oldBody
      ? expression : expression.with(.setSt(name: name, domain: domain, body: body))
  case .bang(let child, let oldSelectors):
    var selectors: [ProofSelector]?
    for index in oldSelectors.indices {
      if let mapped = try mapSelectorArgsScoped(state, oldSelectors[index], map) {
        if selectors == nil { selectors = oldSelectors }
        selectors?[index] = mapped
      }
    }
    let innerExpr = try map(state, child)
    return selectors == nil && innerExpr === child
      ? expression : expression.with(.bang(innerExpr, selectors: selectors ?? oldSelectors))
  case .apply(let oldOperator, let oldArgs):
    let args = try mapExprList(state, oldArgs, map)
    let op = try map(state, oldOperator)
    return args == nil && op === oldOperator
      ? expression : expression.with(.apply(operator: op, args: args ?? oldArgs))
  case .with(let child, _), .dot(let child, _), .parens(let child, _):
    let innerExpr = try map(state, child)
    if innerExpr === child { return expression }
    switch expression.core {
    case .with(_, let method): return expression.with(.with(innerExpr, method: method))
    case .dot(_, let field): return expression.with(.dot(innerExpr, field: field))
    case .parens(_, let form): return expression.with(.parens(innerExpr, form: form))
    default: return expression
    }
  case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
    let alternative = try map(state, oldAlternative)
    let consequent = try map(state, oldConsequent)
    let condition = try map(state, oldCondition)
    return condition === oldCondition && consequent === oldConsequent
      && alternative === oldAlternative
      ? expression
      : expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
  case .list(let bullet, let oldItems):
    guard let items = try mapExprList(state, oldItems, map) else { return expression }
    return expression.with(.list(bullet, items: items))
  case .setEnum(let oldElements), .tuple(let oldElements):
    guard let elements = try mapExprList(state, oldElements, map) else { return expression }
    if case .setEnum = expression.core { return expression.with(.setEnum(elements)) }
    return expression.with(.tuple(elements))
  case .product(let oldFactors):
    guard let factors = try mapExprList(state, oldFactors, map) else { return expression }
    return expression.with(.product(factors))
  case .fcnApp(let oldFunction, let oldArgs):
    let args = try mapExprList(state, oldArgs, map)
    let target = try map(state, oldFunction)
    return args == nil && target === oldFunction
      ? expression : expression.with(.fcnApp(function: target, args: args ?? oldArgs))
  case .arrow(let oldDomain, let oldRange):
    let range = try map(state, oldRange)
    let domain = try map(state, oldDomain)
    return domain === oldDomain && range === oldRange
      ? expression : expression.with(.arrow(domain: domain, range: range))
  case .rect(let oldFields), .record(let oldFields):
    var fields: [ProofField]?
    for index in oldFields.indices {
      let field = oldFields[index]
      let value = try map(state, field.value)
      if value !== field.value {
        if fields == nil { fields = oldFields }
        fields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let fields else { return expression }
    if case .rect = expression.core { return expression.with(.rect(fields)) }
    return expression.with(.record(fields))
  case .except(let oldFunction, let oldSpecs):
    let specs = try mapExceptSpecsScoped(state, oldSpecs, map)
    let target = try map(state, oldFunction)
    return specs == nil && target === oldFunction
      ? expression : expression.with(.except(function: target, specs: specs ?? oldSpecs))
  case .sub(_, let oldAction, let oldSubscript), .tsub(_, let oldAction, let oldSubscript),
    .fair(_, let oldSubscript, let oldAction):
    let subscriptExpr = try map(state, oldSubscript)
    let action = try map(state, oldAction)
    if subscriptExpr === oldSubscript && action === oldAction { return expression }
    switch expression.core {
    case .sub(let modal, _, _):
      return expression.with(.sub(modal, action: action, subscript: subscriptExpr))
    case .tsub(let modal, _, _):
      return expression.with(.tsub(modal, action: action, subscript: subscriptExpr))
    case .fair(let fairness, _, _):
      return expression.with(.fair(fairness, subscript: subscriptExpr, action: action))
    default:
      return expression
    }
  case .caseOf(let oldArms, let oldOther):
    let other = try oldOther.map { try map(state, $0) }
    var arms: [ProofCaseArm]?
    for index in oldArms.indices {
      let arm = oldArms[index]
      let body = try map(state, arm.body)
      let condition = try map(state, arm.condition)
      if condition !== arm.condition || body !== arm.body {
        if arms == nil { arms = oldArms }
        arms?[index] = ProofCaseArm(condition: condition, body: body)
      }
    }
    return other === oldOther && arms == nil
      ? expression : expression.with(.caseOf(arms: arms ?? oldArms, other: other))
  }
}

private func mapExprListDirect(_ items: [Expr], _ map: (Expr) throws -> Expr) rethrows -> [Expr]? {
  var result: [Expr]?
  for index in items.indices {
    let item = items[index]
    let mapped = try map(item)
    if mapped !== item {
      if result == nil { result = items }
      result?[index] = mapped
    }
  }
  return result
}

func mapChildren(_ expression: Expr, _ map: (Expr) throws -> Expr, _ hyps: String = "all")
  rethrows -> Expr
{
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let oldOperator, let oldArgs):
    let args = try mapExprListDirect(oldArgs, map)
    let op = try map(oldOperator)
    return args == nil && op === oldOperator
      ? expression : expression.with(.apply(operator: op, args: args ?? oldArgs))
  case .with(let child, _), .dot(let child, _), .parens(let child, _):
    let innerExpr = try map(child)
    if innerExpr === child { return expression }
    switch expression.core {
    case .with(_, let method): return expression.with(.with(innerExpr, method: method))
    case .dot(_, let field): return expression.with(.dot(innerExpr, field: field))
    case .parens(_, let form): return expression.with(.parens(innerExpr, form: form))
    default: return expression
    }
  case .list(let bullet, let oldItems):
    guard let items = try mapExprListDirect(oldItems, map) else { return expression }
    return expression.with(.list(bullet, items: items))
  case .quant(_, let oldBounds, let body), .fcn(let oldBounds, let body):
    let bounds = try mapBoundDomainsScoped((), oldBounds) { _, domain in try map(domain) }
    let mapped = try map(body)
    if bounds == nil && mapped === body { return expression }
    if case .quant(let quantifier, _, _) = expression.core {
      return expression.with(.quant(quantifier, bounds: bounds ?? oldBounds, body: mapped))
    }
    return expression.with(.fcn(bounds: bounds ?? oldBounds, body: mapped))
  case .fcnApp(let oldFunction, let oldArgs):
    let args = try mapExprListDirect(oldArgs, map)
    let target = try map(oldFunction)
    return args == nil && target === oldFunction
      ? expression : expression.with(.fcnApp(function: target, args: args ?? oldArgs))
  case .setEnum(let oldElements), .tuple(let oldElements):
    guard let elements = try mapExprListDirect(oldElements, map) else { return expression }
    if case .setEnum = expression.core { return expression.with(.setEnum(elements)) }
    return expression.with(.tuple(elements))
  case .ifThenElse(let oldCondition, let oldConsequent, let oldAlternative):
    let alternative = try map(oldAlternative)
    let consequent = try map(oldConsequent)
    let condition = try map(oldCondition)
    return condition === oldCondition && consequent === oldConsequent
      && alternative === oldAlternative
      ? expression
      : expression.with(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative))
  case .lambda(let params, let body):
    let mapped = try map(body)
    return mapped === body ? expression : expression.with(.lambda(params: params, body: mapped))
  case .sequent(let sequent):
    var context: [Hyp]?
    for index in sequent.context.indices {
      let hyp = sequent.context[index]
      let mapped = try mapHyp(hyp, map, hyps)
      if mapped !== hyp {
        if context == nil { context = sequent.context }
        context?[index] = mapped
      }
    }
    let active = try map(sequent.active)
    return context == nil && active === sequent.active
      ? expression
      : expression.with(.sequent(Sequent(context: context ?? sequent.context, active: active)))
  case .letIn(let oldDefinitions, let body):
    var definitions: [Defn]?
    for index in oldDefinitions.indices {
      let definition = oldDefinitions[index]
      let mapped = try mapDefnBody(definition, map)
      if mapped !== definition {
        if definitions == nil { definitions = oldDefinitions }
        definitions?[index] = mapped
      }
    }
    let mapped = try map(body)
    return definitions == nil && mapped === body
      ? expression
      : expression.with(.letIn(definitions: definitions ?? oldDefinitions, body: mapped))
  case .setOf(let element, let oldBounds):
    let bounds = try mapBoundDomainsScoped((), oldBounds) { _, domain in try map(domain) }
    let mapped = try map(element)
    return bounds == nil && mapped === element
      ? expression : expression.with(.setOf(element: mapped, bounds: bounds ?? oldBounds))
  case .tquant(let quantifier, let names, let body):
    let mapped = try map(body)
    return mapped === body
      ? expression
      : expression.with(.tquant(quantifier, names: names, body: mapped))
  case .choose(let name, let oldDomain, let oldBody):
    let domain = try oldDomain.map(map)
    let body = try map(oldBody)
    return domain === oldDomain && body === oldBody
      ? expression : expression.with(.choose(name: name, domain: domain, body: body))
  case .setSt(let name, let oldDomain, let oldBody):
    let domain = try map(oldDomain)
    let body = try map(oldBody)
    return domain === oldDomain && body === oldBody
      ? expression : expression.with(.setSt(name: name, domain: domain, body: body))
  case .bang(let child, let oldSelectors):
    var selectors: [ProofSelector]?
    for index in oldSelectors.indices {
      if let mapped = try mapSelectorArgsScoped((), oldSelectors[index], { _, arg in try map(arg) })
      {
        if selectors == nil { selectors = oldSelectors }
        selectors?[index] = mapped
      }
    }
    let innerExpr = try map(child)
    return selectors == nil && innerExpr === child
      ? expression : expression.with(.bang(innerExpr, selectors: selectors ?? oldSelectors))
  case .product(let oldFactors):
    guard let factors = try mapExprListDirect(oldFactors, map) else { return expression }
    return expression.with(.product(factors))
  case .arrow(let oldDomain, let oldRange):
    let range = try map(oldRange)
    let domain = try map(oldDomain)
    return domain === oldDomain && range === oldRange
      ? expression : expression.with(.arrow(domain: domain, range: range))
  case .rect(let oldFields), .record(let oldFields):
    var fields: [ProofField]?
    for index in oldFields.indices {
      let field = oldFields[index]
      let value = try map(field.value)
      if value !== field.value {
        if fields == nil { fields = oldFields }
        fields?[index] = ProofField(name: field.name, value: value)
      }
    }
    guard let fields else { return expression }
    if case .rect = expression.core { return expression.with(.rect(fields)) }
    return expression.with(.record(fields))
  case .except(let oldFunction, let oldSpecs):
    let specs = try mapExceptSpecsScoped((), oldSpecs) { _, inner in try map(inner) }
    let target = try map(oldFunction)
    return specs == nil && target === oldFunction
      ? expression : expression.with(.except(function: target, specs: specs ?? oldSpecs))
  case .sub(_, let oldAction, let oldSubscript), .tsub(_, let oldAction, let oldSubscript),
    .fair(_, let oldSubscript, let oldAction):
    let subscriptExpr = try map(oldSubscript)
    let action = try map(oldAction)
    if subscriptExpr === oldSubscript && action === oldAction { return expression }
    switch expression.core {
    case .sub(let modal, _, _):
      return expression.with(.sub(modal, action: action, subscript: subscriptExpr))
    case .tsub(let modal, _, _):
      return expression.with(.tsub(modal, action: action, subscript: subscriptExpr))
    case .fair(let fairness, _, _):
      return expression.with(.fair(fairness, subscript: subscriptExpr, action: action))
    default:
      return expression
    }
  case .caseOf(let oldArms, let oldOther):
    let other = try oldOther.map(map)
    var arms: [ProofCaseArm]?
    for index in oldArms.indices {
      let arm = oldArms[index]
      let body = try map(arm.body)
      let condition = try map(arm.condition)
      if condition !== arm.condition || body !== arm.body {
        if arms == nil { arms = oldArms }
        arms?[index] = ProofCaseArm(condition: condition, body: body)
      }
    }
    return other === oldOther && arms == nil
      ? expression : expression.with(.caseOf(arms: arms ?? oldArms, other: other))
  }
}

func getHypExpression(_ hyp: Hyp) -> Expr? {
  switch hyp.core {
  case .fresh(let fresh): return fresh.domain
  case .fact(let fact): return fact.expression
  case .defn(let defn):
    switch defn.definition.core {
    case .operator(_, let body, _), .bpragma(_, let body, _): return body
    default: return nil
    }
  case .flex: return nil
  }
}

func getChildren(_ expression: Expr) -> [Expr] {
  var children: [Expr] = []
  switch expression.core {
  case .ix, .internal, .opaque, .string, .num, .at:
    return children
  case .lambda(_, let body), .tquant(_, _, let body):
    children.append(body)
  case .sequent(let sequent):
    for hyp in sequent.context {
      if let child = getHypExpression(hyp) { children.append(child) }
    }
    children.append(sequent.active)
  case .letIn(let definitions, let body):
    for definition in definitions {
      switch definition.core {
      case .operator(_, let body, _), .bpragma(_, let body, _): children.append(body)
      default: break
      }
    }
    children.append(body)
  case .quant(_, let bounds, let body), .fcn(let bounds, let body):
    for bound in bounds {
      if case .domain(let domain) = bound.domain { children.append(domain) }
    }
    children.append(body)
  case .setOf(let element, let bounds):
    for bound in bounds {
      if case .domain(let domain) = bound.domain { children.append(domain) }
    }
    children.append(element)
  case .choose(_, let domain, let body):
    if let domain { children.append(domain) }
    children.append(body)
  case .setSt(_, let domain, let body):
    children.append(contentsOf: [domain, body])
  case .bang(let child, let selectors):
    for selector in selectors {
      switch selector {
      case .instance(let args), .label(_, let args): children.append(contentsOf: args)
      default: break
      }
    }
    children.append(child)
  case .apply(let op, let args):
    children.append(contentsOf: args)
    children.append(op)
  case .with(let child, _), .dot(let child, _), .parens(let child, _):
    children.append(child)
  case .ifThenElse(let condition, let consequent, let alternative):
    children.append(contentsOf: [alternative, consequent, condition])
  case .list(_, let items):
    children.append(contentsOf: items)
  case .setEnum(let elements), .tuple(let elements):
    children.append(contentsOf: elements)
  case .product(let factors):
    children.append(contentsOf: factors)
  case .fcnApp(let target, let args):
    children.append(contentsOf: args)
    children.append(target)
  case .arrow(let domain, let range):
    children.append(contentsOf: [range, domain])
  case .rect(let fields), .record(let fields):
    for field in fields { children.append(field.value) }
  case .except(let target, let specs):
    for spec in specs {
      children.append(spec.value)
      for point in spec.trail {
        if case .apply(let child) = point { children.append(child) }
      }
    }
    children.append(target)
  case .sub(_, let action, let subscriptExpr), .tsub(_, let action, let subscriptExpr),
    .fair(_, let subscriptExpr, let action):
    children.append(contentsOf: [subscriptExpr, action])
  case .caseOf(let arms, let other):
    if let other { children.append(other) }
    for arm in arms { children.append(contentsOf: [arm.body, arm.condition]) }
  }
  return children
}
