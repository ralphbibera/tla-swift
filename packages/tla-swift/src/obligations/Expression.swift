import Foundation

struct Locus: Hashable {
  var file: String
  var startLine: Int
  var startColumn: Int
  var endLine: Int
  var endColumn: Int
}

enum ObligationWarningChannel {
  case toolbox, toolboxOnly, stderr, stdout, error
}

struct ObligationWarning {
  var text: String
  var channel: ObligationWarningChannel
  var locus: Locus?
}

typealias Warn = (ObligationWarning) -> Void

func getLocusStart(_ locus: Locus) -> String {
  "line \(locus.startLine), character \(locus.startColumn)"
}

func getLocusPosition(_ locus: Locus) -> String {
  let end = locus.endColumn - 1
  if locus.startLine != locus.endLine {
    return "line \(locus.startLine), character \(locus.startColumn) to line \(locus.endLine), character \(end)"
  }
  return locus.startColumn >= end
    ? getLocusStart(locus)
    : "line \(locus.startLine), characters \(locus.startColumn)-\(end)"
}

func getLocusText(_ locus: Locus) -> String {
  "File \(jsonString(locus.file)), \(getLocusPosition(locus))"
}

func jsonString(_ text: String) -> String {
  let escaped = text
    .replacingOccurrences(of: "\\", with: "\\\\")
    .replacingOccurrences(of: "\"", with: "\\\"")
    .replacingOccurrences(of: "\n", with: "\\n")
    .replacingOccurrences(of: "\r", with: "\\r")
    .replacingOccurrences(of: "\t", with: "\\t")
  return "\"\(escaped)\""
}

func getLocationText(_ locus: Locus?) -> String {
  locus.map(getLocusText) ?? "<unknown location>"
}

func getAtPrefix(_ locus: Locus?) -> String {
  "\(getLocationText(locus)):\n"
}

func getErrorNote(_ locus: Locus?, _ message: String) -> ObligationWarning {
  ObligationWarning(text: "\(getAtPrefix(locus))Error: \(message)", channel: .stderr, locus: nil)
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

enum ObligationBuiltin: String, CaseIterable {
  case `true` = "TRUE"
  case `false` = "FALSE"
  case implies = "Implies"
  case equiv = "Equiv"
  case conj = "Conj"
  case disj = "Disj"
  case neg = "Neg"
  case eq = "Eq"
  case neq = "Neq"
  case string = "STRING"
  case boolean = "BOOLEAN"
  case subset = "SUBSET"
  case union = "UNION"
  case domain = "DOMAIN"
  case subseteq = "Subseteq"
  case mem = "Mem"
  case notmem = "Notmem"
  case setminus = "Setminus"
  case cap = "Cap"
  case cup = "Cup"
  case prime = "Prime"
  case strongPrime = "StrongPrime"
  case leadsto = "Leadsto"
  case enabled = "ENABLED"
  case unchanged = "UNCHANGED"
  case cdot = "Cdot"
  case actplus = "Actplus"
  case boxTrue = "BoxTrue"
  case boxFalse = "BoxFalse"
  case diamond = "Diamond"
  case nat = "Nat"
  case int = "Int"
  case real = "Real"
  case plus = "Plus"
  case minus = "Minus"
  case uminus = "Uminus"
  case times = "Times"
  case ratio = "Ratio"
  case quotient = "Quotient"
  case remainder = "Remainder"
  case exp = "Exp"
  case infinity = "Infinity"
  case lteq = "Lteq"
  case lt = "Lt"
  case gteq = "Gteq"
  case gt = "Gt"
  case divides = "Divides"
  case range = "Range"
  case seq = "Seq"
  case len = "Len"
  case bseq = "BSeq"
  case cat = "Cat"
  case append = "Append"
  case head = "Head"
  case tail = "Tail"
  case subseq = "SubSeq"
  case selectSeq = "SelectSeq"
  case oneArg = "OneArg"
  case extend = "Extend"
  case print = "Print"
  case printT = "PrintT"
  case assert = "Assert"
  case javaTime = "JavaTime"
  case tlcGet = "TLCGet"
  case tlcSet = "TLCSet"
  case permutations = "Permutations"
  case sortSeq = "SortSeq"
  case randomElement = "RandomElement"
  case any = "Any"
  case toString = "ToString"
  case unprimable = "Unprimable"
  case irregular = "Irregular"
}

typealias Shape = Int

enum ObligationLevel: String {
  case constant = "Constant"
  case state = "State"
  case action = "Action"
  case temporal = "Temporal"
  case unknown = "Unknown"
}

enum ObligationBoundDomain {
  case noDomain
  case domain(Expr)
  case ditto
}

enum ObligationListBullet { case and, or, refs }
enum ObligationQuantifier { case forall, exists }
enum ObligationModal { case box, dia }
enum ObligationFairness { case weak, strong }
enum ObligationParenForm {
  case syntax
  case nlabel(String, [String], Locus?)
  case xlabel(String, [(name: String, index: Int)])
}

enum ObligationSelector {
  case down
  case number(Int)
  case left
  case right
  case at
  case instance([Expr])
  case label(String, [Expr])
}

enum ExceptPoint {
  case dot(String)
  case apply(Expr)
}

struct ExceptSpec {
  var trail: [ExceptPoint]
  var value: Expr
}

struct ObligationBound {
  var name: String
  var level: ObligationLevel
  var domain: ObligationBoundDomain
  var location: Locus?
}

struct ObligationParam {
  var name: String
  var shape: Shape
  var location: Locus?
}

struct ObligationField {
  var name: String
  var value: Expr
}

struct InstanceSubstitution {
  var name: String
  var expression: Expr
  var location: Locus?
}

struct InstanceDefinition {
  var args: [String]
  var module: String
  var substitutions: [InstanceSubstitution]
  var location: Locus?
  var instanceLocation: Locus?
}

enum DefnKind {
  case recursive(String, Shape)
  case `operator`(String, Expr, Bool)
  case instance(String, InstanceDefinition)
  case bpragma(String, Expr, [[PragmaSetting]])
}

final class DefnIdentity: Hashable {
  static func == (left: DefnIdentity, right: DefnIdentity) -> Bool { left === right }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

struct Defn {
  var kind: DefnKind
  var location: Locus?
  var identity: DefnIdentity? = nil
  var name: String {
    switch kind {
    case .recursive(let name, _): return name
    case .operator(let name, _, _): return name
    case .instance(let name, _): return name
    case .bpragma(let name, _, _): return name
    }
  }
  var body: Expr? {
    switch kind {
    case .operator(_, let body, _), .bpragma(_, let body, _): return body
    default: return nil
    }
  }
  var isOperatorLike: Bool {
    switch kind {
    case .operator, .bpragma: return true
    default: return false
    }
  }
}

enum ObligationVisibility { case visible, hidden }
enum ObligationTime { case now, always }
enum ObligationWhereDefined {
  case builtin
  case user
  case proof(ObligationTime)
}

enum HypKind {
  case fresh(
    name: String, shape: Shape, level: ObligationLevel, domain: Expr?,
    domainVisibility: ObligationVisibility)
  case flex(String)
  case defn(
    definition: Defn, whereDefined: ObligationWhereDefined, visibility: ObligationVisibility,
    isLocal: Bool, isConstnessUnset: Bool?)
  case fact(
    expression: Expr, visibility: ObligationVisibility, time: ObligationTime,
    useLocation: Locus?)
}

struct Hyp {
  var kind: HypKind
  var location: Locus?
}

final class SequentIdentity: Hashable {
  static func == (left: SequentIdentity, right: SequentIdentity) -> Bool { left === right }

  func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

struct Sequent {
  var context: [Hyp]
  var active: Expr
  var identity: SequentIdentity? = nil
}

enum ExprKind {
  case ix(Int)
  case opaque(String)
  case `internal`(ObligationBuiltin)
  case lambda([ObligationParam], Expr)
  case sequent(Sequent)
  case bang(Expr, [ObligationSelector])
  case apply(Expr, [Expr])
  case with(Expr, OldMethod)
  case ifExpr(Expr, Expr, Expr)
  case list(ObligationListBullet, [Expr])
  case letExpr([Defn], Expr)
  case quant(ObligationQuantifier, [ObligationBound], Expr)
  case tquant(ObligationQuantifier, [String], Expr)
  case choose(String, Expr?, Expr)
  case setSt(String, Expr, Expr)
  case setOf(Expr, [ObligationBound])
  case setEnum([Expr])
  case product([Expr])
  case tuple([Expr])
  case fcn([ObligationBound], Expr)
  case fcnApp(Expr, [Expr])
  case arrow(Expr, Expr)
  case rect([ObligationField])
  case record([ObligationField])
  case except(Expr, [ExceptSpec])
  case dot(Expr, String)
  case sub(ObligationModal, Expr, Expr)
  case tsub(ObligationModal, Expr, Expr)
  case fair(ObligationFairness, Expr, Expr)
  case caseExpr([(condition: Expr, body: Expr)], Expr?)
  case string(String)
  case num(String, String)
  case at(Bool)
  case parens(Expr, ObligationParenForm)
}

final class Expr {
  var kind: ExprKind
  var location: Locus?
  var isAtomic: Bool

  init(_ kind: ExprKind, location: Locus? = nil, isAtomic: Bool = false) {
    self.kind = kind
    self.location = location
    self.isAtomic = isAtomic
  }

  func copy() -> Expr {
    Expr(kind, location: location, isAtomic: isAtomic)
  }
}

func placeAt(_ core: ExprKind, from: Expr) -> Expr {
  Expr(core, location: from.location, isAtomic: from.isAtomic)
}

func placeAt(_ core: ExprKind, location: Locus?, isAtomic: Bool = false) -> Expr {
  Expr(core, location: location, isAtomic: isAtomic)
}

let AT_NOWHERE = Expr(.at(false))

func getTrue(_ from: Expr) -> Expr {
  placeAt(.internal(.true), from: from)
}

func getCitedDefinition(_ context: [Hyp], _ index: Int, _ expression: Expr) -> Defn? {
  let operatorExpr: Expr
  if case .apply(let op, _) = expression.kind { operatorExpr = op } else { operatorExpr = expression }
  guard case .ix(let operatorIndex) = operatorExpr.kind, operatorIndex >= 1 else { return nil }
  let targetIndex = index - operatorIndex
  guard targetIndex >= 0, targetIndex < context.count else { return nil }
  if case .defn(let definition, _, _, _, _) = context[targetIndex].kind {
    return definition
  }
  return nil
}

func getHypName(_ hyp: Hyp) -> String? {
  switch hyp.kind {
  case .fresh(let name, _, _, _, _), .flex(let name): return name
  case .defn(let definition, _, _, _, _): return definition.name
  case .fact: return nil
  }
}

func isBuiltinApply(_ expression: Expr, _ builtin: ObligationBuiltin) -> Bool {
  if case .apply(let op, _) = expression.kind,
    case .internal(let b) = op.kind, b == builtin
  {
    return true
  }
  return false
}

func applyBuiltin(_ builtin: ObligationBuiltin, _ args: [Expr], from: Expr) -> Expr {
  placeAt(.apply(placeAt(.internal(builtin), from: from), args), from: from)
}

func exprifySequent(_ sequent: Sequent) -> ExprKind {
  sequent.context.isEmpty ? sequent.active.kind : .sequent(sequent)
}

struct LevelInfo {
  var level: Int
  var weights: [Bool]
  var params: Set<String>
}

final class ObligationScope {
  let hyp: Hyp
  let rest: ObligationScope?
  let skip: ObligationScope?
  let skipStep: Int
  let size: Int
  let name: String?
  let nextNamed: ObligationScope?
  let namedCount: Int
  var nameMap: [String: ObligationScope]?
  var hypLevel: LevelInfo?

  init(
    hyp: Hyp, rest: ObligationScope?, skip: ObligationScope?, skipStep: Int, size: Int,
    name: String?, nextNamed: ObligationScope?, namedCount: Int,
    nameMap: [String: ObligationScope]? = nil, hypLevel: LevelInfo? = nil
  ) {
    self.hyp = hyp
    self.rest = rest
    self.skip = skip
    self.skipStep = skipStep
    self.size = size
    self.name = name
    self.nextNamed = nextNamed
    self.namedCount = namedCount
    self.nameMap = nameMap
    self.hypLevel = hypLevel
  }
}

func adjoin(_ scope: ObligationScope?, _ hyp: Hyp) -> ObligationScope {
  let name = getHypName(hyp)
  guard let scope else {
    return ObligationScope(
      hyp: hyp, rest: nil, skip: nil, skipStep: 0, size: 1, name: name, nextNamed: nil,
      namedCount: name != nil ? 1 : 0)
  }
  let mid = scope.skip
  let isJumpable = mid != nil && mid?.skip != nil && scope.skipStep == mid?.skipStep
  return ObligationScope(
    hyp: hyp,
    rest: scope,
    skip: isJumpable ? mid?.skip : scope,
    skipStep: isJumpable ? 1 + 2 * scope.skipStep : 1,
    size: scope.size + 1,
    name: name,
    nextNamed: scope.name != nil ? scope : scope.nextNamed,
    namedCount: scope.namedCount + (name != nil ? 1 : 0),
    nameMap: nil,
    hypLevel: nil)
}

func adjoinAll(_ scope: ObligationScope?, _ hyps: [Hyp]) -> ObligationScope? {
  hyps.reduce(scope) { adjoin($0, $1) }
}

func getScopeHyps(_ scope: ObligationScope?) -> [Hyp] {
  guard let scope else { return [] }
  var hyps = Array(repeating: Hyp(kind: .flex(""), location: nil), count: scope.size)
  var current: ObligationScope? = scope
  while let node = current {
    hyps[node.size - 1] = node.hyp
    current = node.rest
  }
  return hyps
}

private func getNameMap(_ checkpoint: ObligationScope) -> [String: ObligationScope] {
  if let existing = checkpoint.nameMap { return existing }
  var chain: [ObligationScope] = []
  var cur: ObligationScope? = checkpoint
  while let node = cur, node === checkpoint || (node.namedCount & 31) != 0 {
    chain.append(node)
    cur = node.nextNamed
  }
  var map = cur.map(getNameMap) ?? [:]
  for node in chain.reversed() {
    if let name = node.name { map[name] = node }
  }
  checkpoint.nameMap = map
  return map
}

func findNamed(_ scope: ObligationScope?, _ name: String) -> (depth: Int, hyp: Hyp)? {
  guard let scope else { return nil }
  let size = scope.size
  var current = scope.name != nil ? scope : scope.nextNamed
  while let node = current {
    if node.name == name { return (size - node.size, node.hyp) }
    if (node.namedCount & 31) == 0 {
      let hit = getNameMap(node)[name]
      return hit.map { (size - $0.size, $0.hyp) }
    }
    current = node.nextNamed
  }
  return nil
}

func getScopeAt(_ scope: ObligationScope?, _ depth: Int) -> ObligationScope? {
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

func getHyp(_ scope: ObligationScope?, _ index: Int) -> Hyp {
  guard let hyp = getScopeAt(scope, index - 1)?.hyp else { obligationFail("Hyp not found") }
  return hyp
}

func mapAccumulate<State, Item, Result>(
  _ state: State, _ items: [Item], _ step: (State, Item) -> (State, Result)
) -> (State, [Result]) {
  var current = state
  var results: [Result] = []
  for item in items {
    let (next, result) = step(current, item)
    current = next
    results.append(result)
  }
  return (current, results)
}

func createContextMap<State>(
  initial: State, step: @escaping (State, Hyp, Hyp) -> (State, Hyp?)
) -> ([Hyp], [Hyp]?) -> (state: State, context: [Hyp]) {
  var lastKeys: [Hyp] = []
  var lastStates: [State] = []
  var lastHyps: [Hyp?] = []
  return { keys, _ in
    let count = keys.count
    let shared = min(count, lastKeys.count)
    var kept = 0
    while kept < shared && hypTag(keys[kept]) == hypTag(lastKeys[kept]) && keys[kept].location == lastKeys[kept].location {
      kept += 1
    }
    var states = Array<State>(repeating: initial, count: count)
    var hyps = Array<Hyp?>(repeating: nil, count: count)
    var context: [Hyp] = []
    var state = initial
    for index in 0..<count {
      let hyp: Hyp?
      if index < kept {
        state = lastStates[index]
        hyp = lastHyps[index]
      } else {
        let mapped = step(state, keys[index], keys[index])
        state = mapped.0
        hyp = mapped.1
      }
      states[index] = state
      hyps[index] = hyp
      if let hyp { context.append(hyp) }
    }
    lastKeys = keys
    lastStates = states
    lastHyps = hyps
    return (state, context)
  }
}

func getFresh(_ name: String, _ level: ObligationLevel, shape: Int = 0) -> Hyp {
  Hyp(kind: .fresh(name: name, shape: shape, level: level, domain: nil, domainVisibility: .visible))
}

func getBoundedFresh(_ name: String, _ domain: Expr) -> Hyp {
  Hyp(kind: .fresh(name: name, shape: 0, level: .constant, domain: domain, domainVisibility: .visible))
}

func getFact(
  _ expression: Expr, _ visibility: ObligationVisibility, _ time: ObligationTime, _ location: Locus?
) -> Hyp {
  Hyp(kind: .fact(expression: expression, visibility: visibility, time: time, useLocation: nil), location: location)
}

func getDefinitionHyp(
  _ definition: Defn, _ whereDefined: ObligationWhereDefined, _ visibility: ObligationVisibility,
  _ isLocal: Bool, _ location: Locus?
) -> Hyp {
  Hyp(
    kind: .defn(
      definition: definition, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal,
      isConstnessUnset: nil),
    location: location)
}

func getBoundFresh(_ bound: ObligationBound) -> Hyp {
  getFresh(bound.name, bound.level)
}

func getParamFresh(_ param: ObligationParam) -> Hyp {
  getFresh(param.name, .unknown, shape: param.shape)
}

func getLocalDefn(_ definition: Defn) -> Hyp {
  Hyp(
    kind: .defn(
      definition: definition, whereDefined: .user, visibility: .visible, isLocal: true,
      isConstnessUnset: nil))
}

func stripProps(_ expression: Expr) -> Expr {
  if expression.location == nil && !expression.isAtomic { return expression }
  return expression
}

func mapBoundDomains(_ bounds: [ObligationBound], _ map: (Expr) -> Expr) -> [ObligationBound] {
  var result: [ObligationBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    if case .domain(let domain) = bound.domain {
      let mapped = map(domain)
      if mapped !== domain {
        if result == nil { result = bounds }
        result?[index].domain = .domain(mapped)
      }
    }
  }
  return result ?? bounds
}

func mapSelectorArgs(_ selector: ObligationSelector, _ map: (Expr) -> Expr) -> ObligationSelector {
  switch selector {
  case .instance(let args):
    let mapped = args.map(map)
    return .instance(mapped)
  case .label(let label, let args):
    let mapped = args.map(map)
    return .label(label, mapped)
  default:
    return selector
  }
}

func mapExceptSpecs(_ specs: [ExceptSpec], _ map: (Expr) -> Expr) -> [ExceptSpec] {
  var result: [ExceptSpec]?
  for index in specs.indices {
    let spec = specs[index]
    let value = map(spec.value)
    var mappedTrail: [ExceptPoint]?
    for pointIndex in spec.trail.indices {
      switch spec.trail[pointIndex] {
      case .dot: break
      case .apply(let expression):
        let mapped = map(expression)
        if mapped !== expression {
          if mappedTrail == nil { mappedTrail = spec.trail }
          mappedTrail?[pointIndex] = .apply(mapped)
        }
      }
    }
    if value !== spec.value || mappedTrail != nil {
      if result == nil { result = specs }
      result?[index] = ExceptSpec(trail: mappedTrail ?? spec.trail, value: value)
    }
  }
  return result ?? specs
}

func mapDefnBody(_ definition: Defn, _ map: (Expr) -> Expr) -> Defn {
  switch definition.kind {
  case .operator(let name, let body, let bind):
    let mapped = map(body)
    return mapped === body ? definition : Defn(kind: .operator(name, mapped, bind), location: definition.location)
  case .bpragma(let name, let body, let methods):
    let mapped = map(body)
    return mapped === body ? definition : Defn(kind: .bpragma(name, mapped, methods), location: definition.location)
  default:
    return definition
  }
}

func mapHyp(_ hyp: Hyp, _ map: (Expr) -> Expr, _ hyps: String = "all") -> Hyp {
  switch hyp.kind {
  case .fresh(let name, let shape, let level, let domain, let domainVisibility):
    guard let domain else { return hyp }
    let mapped = map(domain)
    return mapped === domain ? hyp : Hyp(
      kind: .fresh(name: name, shape: shape, level: level, domain: mapped, domainVisibility: domainVisibility),
      location: hyp.location)
  case .flex:
    return hyp
  case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
    if hyps == "visible" && visibility == .hidden { return hyp }
    let mapped = mapDefnBody(definition, map)
    return defnTag(mapped) == defnTag(definition) && mapped.location == definition.location ? hyp : Hyp(
      kind: .defn(definition: mapped, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal, isConstnessUnset: isConstnessUnset),
      location: hyp.location)
  case .fact(let expression, let visibility, let time, let useLocation):
    if hyps == "visible" && visibility == .hidden { return hyp }
    let mapped = map(expression)
    return mapped === expression ? hyp : Hyp(
      kind: .fact(expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
      location: hyp.location)
  }
}

private func mapBoundDomainsScoped<State>(
  _ state: State, _ bounds: [ObligationBound], _ map: (State, Expr) -> Expr
) -> [ObligationBound] {
  var result: [ObligationBound]?
  for index in bounds.indices {
    let bound = bounds[index]
    if case .domain(let domain) = bound.domain {
      let mapped = map(state, domain)
      if mapped !== domain {
        if result == nil { result = bounds }
        result?[index].domain = .domain(mapped)
      }
    }
  }
  return result ?? bounds
}

private func mapSelectorArgsScoped<State>(
  _ state: State, _ selector: ObligationSelector, _ map: (State, Expr) -> Expr
) -> ObligationSelector {
  switch selector {
  case .instance(let args): return .instance(args.map { map(state, $0) })
  case .label(let label, let args): return .label(label, args.map { map(state, $0) })
  default: return selector
  }
}

private func mapExceptSpecsScoped<State>(
  _ state: State, _ specs: [ExceptSpec], _ map: (State, Expr) -> Expr
) -> [ExceptSpec] {
  var result: [ExceptSpec]?
  for index in specs.indices {
    let spec = specs[index]
    let value = map(state, spec.value)
    var mappedTrail: [ExceptPoint]?
    for pointIndex in spec.trail.indices {
      switch spec.trail[pointIndex] {
      case .dot: break
      case .apply(let expression):
        let mapped = map(state, expression)
        if mapped !== expression {
          if mappedTrail == nil { mappedTrail = spec.trail }
          mappedTrail?[pointIndex] = .apply(mapped)
        }
      }
    }
    if value !== spec.value || mappedTrail != nil {
      if result == nil { result = specs }
      result?[index] = ExceptSpec(trail: mappedTrail ?? spec.trail, value: value)
    }
  }
  return result ?? specs
}

private func mapDefnBodyScoped<State>(
  _ state: State, _ definition: Defn, _ map: (State, Expr) -> Expr
) -> Defn {
  switch definition.kind {
  case .operator(let name, let body, let bind):
    let mapped = map(state, body)
    return mapped === body ? definition : Defn(kind: .operator(name, mapped, bind), location: definition.location)
  case .bpragma(let name, let body, let methods):
    let mapped = map(state, body)
    return mapped === body ? definition : Defn(kind: .bpragma(name, mapped, methods), location: definition.location)
  default: return definition
  }
}

private func mapExprList<State>(
  _ state: State, _ items: [Expr], _ map: (State, Expr) -> Expr
) -> [Expr] {
  var result: [Expr]?
  for index in items.indices {
    let mapped = map(state, items[index])
    if mapped !== items[index] {
      if result == nil { result = items }
      result?[index] = mapped
    }
  }
  return result ?? items
}

private func hypTag(_ hyp: Hyp) -> Int {
  switch hyp.kind {
  case .fresh: return 0
  case .flex: return 1
  case .defn: return 2
  case .fact: return 3
  }
}

private func defnTag(_ definition: Defn) -> Int {
  switch definition.kind {
  case .recursive: return 0
  case .operator: return 1
  case .instance: return 2
  case .bpragma: return 3
  }
}

func mapScoped<State>(
  _ state: State, _ expression: Expr, _ map: (State, Expr) -> Expr,
  _ bind: (State, Hyp) -> State, hyps: String = "visible"
) -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .lambda(let params, let body):
    var inner = state
    for param in params {
      let fresh = getParamFresh(param)
      inner = bind(inner, param.location.map { withLocation(fresh, $0) } ?? fresh)
    }
    let mapped = map(inner, body)
    return mapped === body ? expression : Expr(.lambda(params, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .sequent(let sequent):
    var inner = state
    var context: [Hyp]?
    for index in sequent.context.indices {
      let hyp = sequent.context[index]
      let current = inner
      let mapped = mapHypScoped(current, hyp, map, hyps)
      inner = bind(current, mapped)
      if context == nil { context = sequent.context }
      context?[index] = mapped
    }
    let active = map(inner, sequent.active)
    if context == nil && active === sequent.active { return expression }
    return Expr(.sequent(Sequent(context: context ?? sequent.context, active: active)), location: expression.location, isAtomic: expression.isAtomic)
  case .letExpr(let definitions, let body):
    var inner = state
    var mappedDefinitions: [Defn]?
    for index in definitions.indices {
      let definition = definitions[index]
      let current = inner
      let mapped = mapDefnBodyScoped(current, definition, map)
      inner = bind(current, getLocalDefn(mapped))
      if mappedDefinitions == nil { mappedDefinitions = definitions }
      mappedDefinitions?[index] = mapped
    }
    let mappedBody = map(inner, body)
    if mappedDefinitions == nil && mappedBody === body { return expression }
    return Expr(.letExpr(mappedDefinitions ?? definitions, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = mapBoundDomainsScoped(state, bounds, map)
    var inner = state
    for bound in mappedBounds { inner = bind(inner, getBoundFresh(bound)) }
    let mappedBody = map(inner, body)
    if boundsEqual(mappedBounds, bounds) && mappedBody === body { return expression }
    return Expr(.quant(quantifier, mappedBounds, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .fcn(let bounds, let body):
    let mappedBounds = mapBoundDomainsScoped(state, bounds, map)
    var inner = state
    for bound in mappedBounds { inner = bind(inner, getBoundFresh(bound)) }
    let mappedBody = map(inner, body)
    if boundsEqual(mappedBounds, bounds) && mappedBody === body { return expression }
    return Expr(.fcn(mappedBounds, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .setOf(let element, let bounds):
    let mappedBounds = mapBoundDomainsScoped(state, bounds, map)
    var inner = state
    for bound in mappedBounds { inner = bind(inner, getBoundFresh(bound)) }
    let mappedElement = map(inner, element)
    if boundsEqual(mappedBounds, bounds) && mappedElement === element { return expression }
    return Expr(.setOf(mappedElement, mappedBounds), location: expression.location, isAtomic: expression.isAtomic)
  case .tquant(let quantifier, let names, let body):
    var inner = state
    for name in names { inner = bind(inner, Hyp(kind: .flex(name))) }
    let mappedBody = map(inner, body)
    return mappedBody === body ? expression : Expr(.tquant(quantifier, names, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .choose(let name, let domain, let body):
    let mappedDomain = domain.map { map(state, $0) }
    let hyp = mappedDomain.map { getBoundedFresh(name, $0) } ?? getFresh(name, .constant)
    let mappedBody = map(bind(state, hyp), body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return Expr(.choose(name, mappedDomain, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .setSt(let name, let domain, let body):
    let mappedDomain = map(state, domain)
    let mappedBody = map(bind(state, getBoundedFresh(name, mappedDomain)), body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return Expr(.setSt(name, mappedDomain, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .bang(let innerExpr, let selectors):
    let mappedSelectors = selectors.map { mapSelectorArgsScoped(state, $0, map) }
    let mappedInner = map(state, innerExpr)
    if mappedInner === innerExpr && selectorsEqual(mappedSelectors, selectors) { return expression }
    return Expr(.bang(mappedInner, mappedSelectors), location: expression.location, isAtomic: expression.isAtomic)
  case .apply(let op, let args):
    let mappedArgs = mapExprList(state, args, map)
    let mappedOp = map(state, op)
    if mappedArgs.elementsEqual(args, by: { $0 === $1 }) && mappedOp === op { return expression }
    return Expr(.apply(mappedOp, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
  case .with(let innerExpr, let method):
    let mapped = map(state, innerExpr)
    return mapped === innerExpr ? expression : Expr(.with(mapped, method), location: expression.location, isAtomic: expression.isAtomic)
  case .dot(let innerExpr, let field):
    let mapped = map(state, innerExpr)
    return mapped === innerExpr ? expression : Expr(.dot(mapped, field), location: expression.location, isAtomic: expression.isAtomic)
  case .parens(let innerExpr, let form):
    let mapped = map(state, innerExpr)
    return mapped === innerExpr ? expression : Expr(.parens(mapped, form), location: expression.location, isAtomic: expression.isAtomic)
  case .ifExpr(let condition, let consequent, let alternative):
    let mappedAlternative = map(state, alternative)
    let mappedConsequent = map(state, consequent)
    let mappedCondition = map(state, condition)
    if mappedCondition === condition && mappedConsequent === consequent && mappedAlternative === alternative { return expression }
    return Expr(.ifExpr(mappedCondition, mappedConsequent, mappedAlternative), location: expression.location, isAtomic: expression.isAtomic)
  case .list(let bullet, let items):
    let mapped = mapExprList(state, items, map)
    if mapped.elementsEqual(items, by: { $0 === $1 }) { return expression }
    return Expr(.list(bullet, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .setEnum(let elements):
    let mapped = mapExprList(state, elements, map)
    if mapped.elementsEqual(elements, by: { $0 === $1 }) { return expression }
    return Expr(.setEnum(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .tuple(let elements):
    let mapped = mapExprList(state, elements, map)
    if mapped.elementsEqual(elements, by: { $0 === $1 }) { return expression }
    return Expr(.tuple(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .product(let factors):
    let mapped = mapExprList(state, factors, map)
    if mapped.elementsEqual(factors, by: { $0 === $1 }) { return expression }
    return Expr(.product(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .fcnApp(let function, let args):
    let mappedArgs = mapExprList(state, args, map)
    let mappedFunction = map(state, function)
    if mappedArgs.elementsEqual(args, by: { $0 === $1 }) && mappedFunction === function { return expression }
    return Expr(.fcnApp(mappedFunction, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
  case .arrow(let domain, let range):
    let mappedRange = map(state, range)
    let mappedDomain = map(state, domain)
    if mappedDomain === domain && mappedRange === range { return expression }
    return Expr(.arrow(mappedDomain, mappedRange), location: expression.location, isAtomic: expression.isAtomic)
  case .rect(let fields):
    let mapped = mapFieldsScoped(state, fields, map)
    return mapped == nil ? expression : Expr(.rect(mapped!), location: expression.location, isAtomic: expression.isAtomic)
  case .record(let fields):
    let mapped = mapFieldsScoped(state, fields, map)
    return mapped == nil ? expression : Expr(.record(mapped!), location: expression.location, isAtomic: expression.isAtomic)
  case .except(let function, let specs):
    let mappedSpecs = mapExceptSpecsScoped(state, specs, map)
    let mappedFunction = map(state, function)
    if mappedFunction === function && mappedSpecsEqual(mappedSpecs, specs) { return expression }
    return Expr(.except(mappedFunction, mappedSpecs), location: expression.location, isAtomic: expression.isAtomic)
  case .sub(let modal, let action, let subscriptExpr):
    let mappedSubscript = map(state, subscriptExpr)
    let mappedAction = map(state, action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.sub(modal, mappedAction, mappedSubscript), location: expression.location, isAtomic: expression.isAtomic)
  case .tsub(let modal, let action, let subscriptExpr):
    let mappedSubscript = map(state, subscriptExpr)
    let mappedAction = map(state, action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.tsub(modal, mappedAction, mappedSubscript), location: expression.location, isAtomic: expression.isAtomic)
  case .fair(let fairness, let subscriptExpr, let action):
    let mappedSubscript = map(state, subscriptExpr)
    let mappedAction = map(state, action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.fair(fairness, mappedSubscript, mappedAction), location: expression.location, isAtomic: expression.isAtomic)
  case .caseExpr(let arms, let other):
    let mappedOther = other.map { map(state, $0) }
    var mappedArms: [(condition: Expr, body: Expr)]?
    for index in arms.indices {
      let arm = arms[index]
      let mappedBody = map(state, arm.body)
      let mappedCondition = map(state, arm.condition)
      if mappedBody !== arm.body || mappedCondition !== arm.condition {
        if mappedArms == nil { mappedArms = arms }
        mappedArms?[index] = (condition: mappedCondition, body: mappedBody)
      }
    }
    if mappedOther === other && mappedArms == nil { return expression }
    return Expr(.caseExpr(mappedArms ?? arms, mappedOther), location: expression.location, isAtomic: expression.isAtomic)
  }
}

private func withLocation(_ hyp: Hyp, _ location: Locus) -> Hyp {
  var copy = hyp
  copy.location = location
  return copy
}

private func boundsEqual(_ a: [ObligationBound], _ b: [ObligationBound]) -> Bool {
  a.count == b.count && zip(a, b).allSatisfy { left, right in
    if case .domain(let l) = left.domain, case .domain(let r) = right.domain { return l === r }
    return true
  }
}

private func selectorsEqual(_ a: [ObligationSelector], _ b: [ObligationSelector]) -> Bool {
  guard a.count == b.count else { return false }
  return zip(a, b).allSatisfy { left, right in
    switch (left, right) {
    case (.instance(let l), .instance(let r)), (.label(_, let l), .label(_, let r)):
      return l.count == r.count && zip(l, r).allSatisfy { $0 === $1 }
    case (.down, .down), (.left, .left), (.right, .right), (.at, .at): return true
    case (.number(let l), .number(let r)): return l == r
    default: return false
    }
  }
}

private func mappedSpecsEqual(_ a: [ExceptSpec], _ b: [ExceptSpec]) -> Bool {
  guard a.count == b.count else { return false }
  return zip(a, b).allSatisfy { left, right in
    guard left.value === right.value, left.trail.count == right.trail.count else { return false }
    return zip(left.trail, right.trail).allSatisfy { leftPoint, rightPoint in
      switch (leftPoint, rightPoint) {
      case (.dot(let l), .dot(let r)): return l == r
      case (.apply(let l), .apply(let r)): return l === r
      default: return false
      }
    }
  }
}

private func mapFieldsScoped<State>(
  _ state: State, _ fields: [ObligationField], _ map: (State, Expr) -> Expr
) -> [ObligationField]? {
  var result: [ObligationField]?
  for index in fields.indices {
    let field = fields[index]
    let mapped = map(state, field.value)
    if mapped !== field.value {
      if result == nil { result = fields }
      result?[index] = ObligationField(name: field.name, value: mapped)
    }
  }
  return result
}

private func mapHypScoped<State>(
  _ state: State, _ hyp: Hyp, _ map: (State, Expr) -> Expr, _ hyps: String
) -> Hyp {
  switch hyp.kind {
  case .fresh(let name, let shape, let level, let domain, let domainVisibility):
    guard let domain else { return hyp }
    let mapped = map(state, domain)
    return mapped === domain ? hyp : Hyp(
      kind: .fresh(name: name, shape: shape, level: level, domain: mapped, domainVisibility: domainVisibility),
      location: hyp.location)
  case .flex:
    return hyp
  case .defn(let definition, let whereDefined, let visibility, let isLocal, let isConstnessUnset):
    if hyps == "visible" && visibility == .hidden { return hyp }
    let mapped = mapDefnBodyScoped(state, definition, map)
    return defnTag(mapped) == defnTag(definition) && mapped.location == definition.location ? hyp : Hyp(
      kind: .defn(definition: mapped, whereDefined: whereDefined, visibility: visibility, isLocal: isLocal, isConstnessUnset: isConstnessUnset),
      location: hyp.location)
  case .fact(let expression, let visibility, let time, let useLocation):
    if hyps == "visible" && visibility == .hidden { return hyp }
    let mapped = map(state, expression)
    return mapped === expression ? hyp : Hyp(
      kind: .fact(expression: mapped, visibility: visibility, time: time, useLocation: useLocation),
      location: hyp.location)
  }
}

private func mapExprListDirect(_ items: [Expr], _ map: (Expr) -> Expr) -> [Expr] {
  items.map(map)
}

func mapChildren(_ expression: Expr, _ map: (Expr) -> Expr, hyps: String = "all") -> Expr {
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return expression
  case .apply(let op, let args):
    let mappedArgs = mapExprListDirect(args, map)
    let mappedOp = map(op)
    if mappedArgs.elementsEqual(args, by: { $0 === $1 }) && mappedOp === op { return expression }
    return Expr(.apply(mappedOp, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
  case .with(let innerExpr, let method):
    let mapped = map(innerExpr)
    return mapped === innerExpr ? expression : Expr(.with(mapped, method), location: expression.location, isAtomic: expression.isAtomic)
  case .dot(let innerExpr, let field):
    let mapped = map(innerExpr)
    return mapped === innerExpr ? expression : Expr(.dot(mapped, field), location: expression.location, isAtomic: expression.isAtomic)
  case .parens(let innerExpr, let form):
    let mapped = map(innerExpr)
    return mapped === innerExpr ? expression : Expr(.parens(mapped, form), location: expression.location, isAtomic: expression.isAtomic)
  case .list(let bullet, let items):
    let mapped = mapExprListDirect(items, map)
    return mapped.elementsEqual(items, by: { $0 === $1 }) ? expression : Expr(.list(bullet, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .quant(let quantifier, let bounds, let body):
    let mappedBounds = mapBoundDomains(bounds, map)
    let mappedBody = map(body)
    if boundsEqual(mappedBounds, bounds) && mappedBody === body { return expression }
    return Expr(.quant(quantifier, mappedBounds, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .fcn(let bounds, let body):
    let mappedBounds = mapBoundDomains(bounds, map)
    let mappedBody = map(body)
    if boundsEqual(mappedBounds, bounds) && mappedBody === body { return expression }
    return Expr(.fcn(mappedBounds, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .fcnApp(let function, let args):
    let mappedArgs = mapExprListDirect(args, map)
    let mappedFunction = map(function)
    if mappedArgs.elementsEqual(args, by: { $0 === $1 }) && mappedFunction === function { return expression }
    return Expr(.fcnApp(mappedFunction, mappedArgs), location: expression.location, isAtomic: expression.isAtomic)
  case .setEnum(let elements):
    let mapped = mapExprListDirect(elements, map)
    return mapped.elementsEqual(elements, by: { $0 === $1 }) ? expression : Expr(.setEnum(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .tuple(let elements):
    let mapped = mapExprListDirect(elements, map)
    return mapped.elementsEqual(elements, by: { $0 === $1 }) ? expression : Expr(.tuple(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .ifExpr(let condition, let consequent, let alternative):
    let mappedAlternative = map(alternative)
    let mappedConsequent = map(consequent)
    let mappedCondition = map(condition)
    if mappedCondition === condition && mappedConsequent === consequent && mappedAlternative === alternative { return expression }
    return Expr(.ifExpr(mappedCondition, mappedConsequent, mappedAlternative), location: expression.location, isAtomic: expression.isAtomic)
  case .lambda(let params, let body):
    let mapped = map(body)
    return mapped === body ? expression : Expr(.lambda(params, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .sequent(let sequent):
    let mappedContext = sequent.context.map { mapHyp($0, map, hyps) }
    let mappedActive = map(sequent.active)
    if mappedContext.elementsEqual(sequent.context, by: { hypEqual($0, $1) }) && mappedActive === sequent.active { return expression }
    return Expr(.sequent(Sequent(context: mappedContext, active: mappedActive)), location: expression.location, isAtomic: expression.isAtomic)
  case .letExpr(let definitions, let body):
    let mappedDefinitions = definitions.map { mapDefnBody($0, map) }
    let mappedBody = map(body)
    let unchanged = zip(mappedDefinitions, definitions).allSatisfy { mapped, original in
      if case .operator(_, let mappedBody, _) = mapped.kind,
        case .operator(_, let originalBody, _) = original.kind
      {
        return mappedBody === originalBody
      }
      return false
    } && mappedBody === body
    if unchanged { return expression }
    return Expr(.letExpr(mappedDefinitions, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .setOf(let element, let bounds):
    let mappedBounds = mapBoundDomains(bounds, map)
    let mappedElement = map(element)
    if boundsEqual(mappedBounds, bounds) && mappedElement === element { return expression }
    return Expr(.setOf(mappedElement, mappedBounds), location: expression.location, isAtomic: expression.isAtomic)
  case .tquant(let quantifier, let names, let body):
    let mapped = map(body)
    return mapped === body ? expression : Expr(.tquant(quantifier, names, mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .choose(let name, let domain, let body):
    let mappedDomain = domain.map(map)
    let mappedBody = map(body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return Expr(.choose(name, mappedDomain, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .setSt(let name, let domain, let body):
    let mappedDomain = map(domain)
    let mappedBody = map(body)
    if mappedDomain === domain && mappedBody === body { return expression }
    return Expr(.setSt(name, mappedDomain, mappedBody), location: expression.location, isAtomic: expression.isAtomic)
  case .bang(let innerExpr, let selectors):
    let mappedSelectors = selectors.map { mapSelectorArgs($0, map) }
    let mappedInner = map(innerExpr)
    if mappedInner === innerExpr && selectorsEqual(mappedSelectors, selectors) { return expression }
    return Expr(.bang(mappedInner, mappedSelectors), location: expression.location, isAtomic: expression.isAtomic)
  case .product(let factors):
    let mapped = mapExprListDirect(factors, map)
    return mapped.elementsEqual(factors, by: { $0 === $1 }) ? expression : Expr(.product(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .arrow(let domain, let range):
    let mappedRange = map(range)
    let mappedDomain = map(domain)
    if mappedDomain === domain && mappedRange === range { return expression }
    return Expr(.arrow(mappedDomain, mappedRange), location: expression.location, isAtomic: expression.isAtomic)
  case .rect(let fields):
    let mapped = fields.map { ObligationField(name: $0.name, value: map($0.value)) }
    if mapped.elementsEqual(fields, by: { $0.value === $1.value }) { return expression }
    return Expr(.rect(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .record(let fields):
    let mapped = fields.map { ObligationField(name: $0.name, value: map($0.value)) }
    if mapped.elementsEqual(fields, by: { $0.value === $1.value }) { return expression }
    return Expr(.record(mapped), location: expression.location, isAtomic: expression.isAtomic)
  case .except(let function, let specs):
    let mappedSpecs = mapExceptSpecs(specs, map)
    let mappedFunction = map(function)
    if mappedFunction === function && mappedSpecsEqual(mappedSpecs, specs) { return expression }
    return Expr(.except(mappedFunction, mappedSpecs), location: expression.location, isAtomic: expression.isAtomic)
  case .sub(let modal, let action, let subscriptExpr):
    let mappedSubscript = map(subscriptExpr)
    let mappedAction = map(action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.sub(modal, mappedAction, mappedSubscript), location: expression.location, isAtomic: expression.isAtomic)
  case .tsub(let modal, let action, let subscriptExpr):
    let mappedSubscript = map(subscriptExpr)
    let mappedAction = map(action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.tsub(modal, mappedAction, mappedSubscript), location: expression.location, isAtomic: expression.isAtomic)
  case .fair(let fairness, let subscriptExpr, let action):
    let mappedSubscript = map(subscriptExpr)
    let mappedAction = map(action)
    if mappedSubscript === subscriptExpr && mappedAction === action { return expression }
    return Expr(.fair(fairness, mappedSubscript, mappedAction), location: expression.location, isAtomic: expression.isAtomic)
  case .caseExpr(let arms, let other):
    let mappedOther = other.map(map)
    let mappedArms = arms.map { (condition: map($0.condition), body: map($0.body)) }
    if mappedOther === other && mappedArms.enumerated().allSatisfy({ arms[$0.offset].condition === $0.element.condition && arms[$0.offset].body === $0.element.body }) { return expression }
    return Expr(.caseExpr(mappedArms, mappedOther), location: expression.location, isAtomic: expression.isAtomic)
  }
}

private func hypEqual(_ a: Hyp, _ b: Hyp) -> Bool {
  guard hypTag(a) == hypTag(b), a.location == b.location else { return false }
  switch (a.kind, b.kind) {
  case (.fresh(_, _, _, let left, _), .fresh(_, _, _, let right, _)):
    return left === right
  case (.fact(let left, _, _, _), .fact(let right, _, _, _)):
    return left === right
  case (.defn(let left, _, _, _, _), .defn(let right, _, _, _, _)):
    if case .operator(_, let leftBody, _) = left.kind,
      case .operator(_, let rightBody, _) = right.kind
    {
      return leftBody === rightBody
    }
    return false
  case (.flex, .flex):
    return true
  default:
    return false
  }
}

func getHypExpression(_ hyp: Hyp) -> Expr? {
  switch hyp.kind {
  case .fresh(_, _, _, let domain, _): return domain
  case .fact(let expression, _, _, _): return expression
  case .defn(let definition, _, _, _, _):
    if case .operator(_, let body, _) = definition.kind { return body }
    if case .bpragma(_, let body, _) = definition.kind { return body }
    return nil
  case .flex: return nil
  }
}

func getChildren(_ expression: Expr) -> [Expr] {
  var children: [Expr] = []
  switch expression.kind {
  case .ix, .internal, .opaque, .string, .num, .at:
    return children
  case .lambda(_, let body), .tquant(_, _, let body):
    children.append(body); return children
  case .sequent(let sequent):
    for hyp in sequent.context { if let child = getHypExpression(hyp) { children.append(child) } }
    children.append(sequent.active); return children
  case .letExpr(let definitions, let body):
    for definition in definitions { if let body = definition.body { children.append(body) } }
    children.append(body); return children
  case .quant(_, let bounds, let body), .fcn(let bounds, let body):
    for bound in bounds { if case .domain(let domain) = bound.domain { children.append(domain) } }
    children.append(body); return children
  case .setOf(let element, let bounds):
    for bound in bounds { if case .domain(let domain) = bound.domain { children.append(domain) } }
    children.append(element); return children
  case .choose(_, let domain, let body):
    if let domain { children.append(domain) }
    children.append(body); return children
  case .setSt(_, let domain, let body):
    children.append(contentsOf: [domain, body]); return children
  case .bang(let innerExpr, let selectors):
    for selector in selectors {
      switch selector {
      case .instance(let args), .label(_, let args): children.append(contentsOf: args)
      default: break
      }
    }
    children.append(innerExpr); return children
  case .apply(let op, let args):
    children.append(contentsOf: args); children.append(op); return children
  case .with(let innerExpr, _), .dot(let innerExpr, _), .parens(let innerExpr, _):
    children.append(innerExpr); return children
  case .ifExpr(let condition, let consequent, let alternative):
    children.append(contentsOf: [alternative, consequent, condition]); return children
  case .list(_, let items), .setEnum(let items), .tuple(let items), .product(let items):
    children.append(contentsOf: items); return children
  case .fcnApp(let function, let args):
    children.append(contentsOf: args); children.append(function); return children
  case .arrow(let domain, let range):
    children.append(contentsOf: [range, domain]); return children
  case .rect(let fields), .record(let fields):
    children.append(contentsOf: fields.map(\.value)); return children
  case .except(let function, let specs):
    for spec in specs {
      children.append(spec.value)
      for point in spec.trail { if case .apply(let expression) = point { children.append(expression) } }
    }
    children.append(function); return children
  case .sub(_, let action, let subscriptExpr), .tsub(_, let action, let subscriptExpr), .fair(_, let subscriptExpr, let action):
    children.append(contentsOf: [subscriptExpr, action]); return children
  case .caseExpr(let arms, let other):
    if let other { children.append(other) }
    for arm in arms { children.append(contentsOf: [arm.body, arm.condition]) }
    return children
  }
}

func obligationFail(_ message: String = "Oops, this seems to be a bug in TLAPM.") -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(3)
}

func obligationBugFail(_ exception: String) -> Never {
  let failure = "Failure(\(jsonString(exception)))"
  toolboxMessage([
    "type:error", "url:http://tla.msr-inria.inria.fr/bugs",
    "msg:Oops, this seems to be a bug in TLAPM.\nPlease give feedback to developers.\n\n\n \(failure)\n",
  ])
  proofError(" tlapm ending abnormally with \(failure)")
  exit(3)
}
