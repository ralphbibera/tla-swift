/// tla-ts src/coverage.ts, lines 97-1285, 2154-2414
import Foundation

enum CoverageKind: String {
  case `init`, next, invariant, constraint, implied
}

struct CoverageRelation {
  let kind: CoverageKind
  let label: String
  let expression: Expression
  let scope: Scope?
  let node: Int
}

final class Coverage: ChargeTable {
  var current = -1
  var expressions: [Expression?] = []
  var ranges: [SourceRange?] = []
  var firstChild: [Int] = []
  var lastChild: [Int] = []
  var nextSibling: [Int] = []
  var prefixes: [Int] = []
  var isPart: [Bool] = []
  var isPrimed: [Bool] = []
  var isUnchanged: [Bool] = []
  var twins: [Int] = []
  var appliedBodies: [[AppliedBody]?] = []
  let children = ChildTable()
  var roots: [Int] = []
  var primary: [Int] = []
  let sites = WeakMap<Expression, CoverageSite>()
  var siteCount = 0
  var registers: [UInt8] = []
  var relations: [CoverageRelation] = []
  let substitutionNodes = OrderedMap<Int, OrderedMap<ObjectIdentifier, Int>>()
  var frames: [CoverageFrame] = []
  var hiddenFrames: [CoverageFrame] = []
  var nextState: NextStateMode = .given
}

final class CoverageSite {
  let id: Int
  var isCovered = false
  var outer = -1
  var node = -1

  init(id: Int) {
    self.id = id
  }
}

final class ChildTable {
  var count = 0
  var slots = [Int32](repeating: 0, count: initialChildSlots)
}

final class AppliedBody {
  let after: Int
  var node: Int

  init(after: Int, node: Int) {
    self.after = after
    self.node = node
  }
}

final class CoverageFrame {
  let frame: Expression
  let root: Int
  let isCached: Bool
  var counted: [Substitution] = []
  var countedWithoutNext: [Substitution] = []

  init(frame: Expression, root: Int, isCached: Bool) {
    self.frame = frame
    self.root = root
    self.isCached = isCached
  }
}

enum NextStateMode: String {
  case given, empty
}

struct CoverageReport {
  let variables: [CoverageVariable]
  let relations: [CoverageRelationReport]
}

struct CoverageOutput {
  enum Kind: String {
    case coverage
  }

  let kind: Kind
  let coverage: CoverageReport
}

struct CoverageVariable {
  let label: String
  let distinct: Double
}

struct CoverageRelationReport {
  let kind: CoverageKind
  let label: String
  let distinct: Int
  let generated: Int
  let expressions: [CoverageExpression]
}

struct CoverageExpression {
  let location: String
  let depth: Int
  let count: Int
  let cost: Int
}

private final class Local {
  let name: String
  let definition: Definition?
  weak var scope: Local?
  let operatorBody: Expression?
  let parent: Local?

  init(
    name: String, definition: Definition?, scope: Local?, operatorBody: Expression?, parent: Local?
  ) {
    self.name = name
    self.definition = definition
    self.scope = scope
    self.operatorBody = operatorBody
    self.parent = parent
  }
}

private struct CoverageResolved {
  let definition: Definition
  let scope: Local?
}

nonisolated(unsafe) let letDefinitions = WeakMap<Scope, Definition>()

func getLetDefinition(_ name: String?, _ scope: Scope?) -> Definition? {
  var node = scope
  while let current = node {
    if current.name == name { return letDefinitions.get(current) }
    node = current.parent
  }
  return nil
}

nonisolated(unsafe) private let standardModules = OrderedSet([
  "FiniteSets",
  "Sequences",
  "Bags",
  "Naturals",
  "Integers",
  "Reals",
  "RealTime",
  "Randomization",
  "TLC",
])

private let registerBits = 10
private let registers = 1 << registerBits

func getCoverageEnvironment(_ environment: Environment, _ interval: Int?) -> Environment {
  if interval == nil { return environment }
  weak var reference: Coverage!
  // TLC enumerates until it decides membership, then once more to find the end.
  let isMember: MemberTest = { element, set in try isCoverageMember(reference, element, set) }
  let coverage = Coverage(
    isMember: isMember,
    convertCharged: { set, convert, isSortedRead, isCached in
      try convertCharged(reference, set, convert, isSortedRead, isCached)
    },
    chargeIsEmpty: { set in try chargeIsEmpty(reference, set) },
    isFinite: { set in try chargeIsFinite(reference, set) }
  )
  reference = coverage
  coverage.registers = [UInt8](repeating: 0, count: environment.variables.count * registers)
  let copy = environment.copy()
  copy.evaluators = WeakMap()
  copy.entryEvaluators = WeakMap()
  copy.definitionEvaluators = WeakMap()
  copy.coverage = coverage
  return copy
}

struct CoverageCounts {
  let primary: [Int]
  let secondary: [Int]
}

func getCounts(_ coverage: Coverage) -> CoverageCounts {
  CoverageCounts(primary: coverage.primary, secondary: coverage.secondary)
}

func setCounts(_ coverage: Coverage, _ counts: CoverageCounts) {
  coverage.primary.replaceSubrange(
    0..<min(coverage.primary.count, counts.primary.count), with: counts.primary)
  coverage.secondary.replaceSubrange(
    0..<min(coverage.secondary.count, counts.secondary.count), with: counts.secondary)
}

func runUncounted<Result>(_ coverage: Coverage?, _ run: () throws -> Result) rethrows -> Result {
  guard let coverage else { return try run() }
  let counts = getCounts(coverage)
  defer { setCounts(coverage, counts) }
  return try run()
}

private let childSlotShift = 2
private let childSlotWidth = 1 << childSlotShift
private let initialChildSlots = 256 * childSlotWidth

func getCoverageSite(_ coverage: Coverage, _ expression: Expression) -> CoverageSite {
  if let known = coverage.sites.get(expression) { return known }
  let site = CoverageSite(id: coverage.siteCount)
  coverage.siteCount += 1
  coverage.sites.set(expression, site)
  return site
}

private func findChildSlot(_ slots: [Int32], _ node: Int, _ siteId: Int) -> Int {
  let mask = Int32(truncatingIfNeeded: slots.count - 1)
  let mixed =
    (Int32(truncatingIfNeeded: node) &* Int32(bitPattern: 0x9e37_79b1))
    ^ (Int32(truncatingIfNeeded: siteId) &* Int32(bitPattern: 0x85eb_ca6b))
  var slot = Int(
    ((mixed ^ Int32(bitPattern: UInt32(bitPattern: mixed) >> 15)) << childSlotShift) & mask)
  while slots[slot] != 0 && (Int(slots[slot + 1]) != node || Int(slots[slot + 2]) != siteId) {
    slot = Int(Int32(truncatingIfNeeded: slot + childSlotWidth) & mask)
  }
  return slot
}

private func addChild(_ coverage: Coverage, _ node: Int, _ expression: Expression, _ child: Int) {
  let children = coverage.children
  let site = getCoverageSite(coverage, expression)
  let slot = findChildSlot(children.slots, node, site.id)
  if children.slots[slot] != 0 { return }
  if site.outer == -1 && (getItem(coverage.expressions, node) ?? nil) !== expression {
    site.outer = node
    site.node = child
  }
  children.slots[slot] = Int32(truncatingIfNeeded: child + 1)
  children.slots[slot + 1] = Int32(truncatingIfNeeded: node)
  children.slots[slot + 2] = Int32(truncatingIfNeeded: site.id)
  children.count += 1
  if children.count * 2 * childSlotWidth <= children.slots.count { return }
  var grown = [Int32](repeating: 0, count: children.slots.count * 2)
  for slotStart in stride(from: 0, to: children.slots.count, by: childSlotWidth) {
    if children.slots[slotStart] == 0 { continue }
    let entry = children.slots[slotStart..<(slotStart + childSlotWidth)]
    let target = findChildSlot(grown, Int(entry[slotStart + 1]), Int(entry[slotStart + 2]))
    grown.replaceSubrange(target..<(target + childSlotWidth), with: entry)
  }
  children.slots = grown
}

private func addNode(
  _ coverage: Coverage, _ expression: Expression?, _ range: SourceRange?, _ parent: Int,
  _ isPart: Bool
) -> Int {
  let node = coverage.expressions.count
  coverage.expressions.append(expression)
  coverage.ranges.append(range)
  coverage.firstChild.append(-1)
  coverage.lastChild.append(-1)
  coverage.nextSibling.append(-1)
  coverage.prefixes.append(-1)
  coverage.isPart.append(isPart)
  coverage.isPrimed.append(false)
  coverage.isUnchanged.append(expression?.kind == .unchanged)
  coverage.twins.append(-1)
  coverage.appliedBodies.append(nil)
  coverage.roots.append(parent == -1 ? node : coverage.roots[parent])
  coverage.primary.append(0)
  coverage.secondary.append(0)
  coverage.costModels.append(ValueCostModel(charges: coverage, node: node))
  if let expression { getCoverageSite(coverage, expression).isCovered = true }
  if parent == -1 { return node }
  let last = coverage.lastChild[parent]
  if last == -1 { coverage.firstChild[parent] = node }
  if last != -1 { coverage.nextSibling[last] = node }
  coverage.lastChild[parent] = node
  return node
}

private func findCoverageRelation(
  _ coverage: Coverage, _ kind: CoverageKind, _ expression: Expression
) -> Int? {
  coverage.relations.first { relation in
    relation.kind == kind && relation.expression === expression
  }?.node
}

private func getRelationRange(_ expression: Expression) -> SourceRange? {
  expression.location.range ?? (expression.kind == .letIn ? expression.body!.location.range : nil)
}

func addCoverageRelation(
  _ coverage: Coverage, _ kind: CoverageKind, _ label: String, _ expression: Expression,
  _ scope: Scope? = nil
) -> Int {
  let shared = kind == .next ? findCoverageRelation(coverage, kind, expression) : nil
  if let shared { return shared }
  let node = addNode(coverage, nil, getRelationRange(expression), -1, false)
  coverage.relations.append(
    CoverageRelation(kind: kind, label: label, expression: expression, scope: scope, node: node))
  return node
}

private func getPredicateRange(_ expression: Expression) -> SourceRange? {
  getActionPredicate(expression).location.range ?? expression.location.range
}

func getCoverageLabel(
  _ name: String?, _ expression: Expression, _ environment: Environment,
  _ actionHead: SourceRange? = nil, _ actionBody: SourceRange? = nil
) -> String {
  let rootKey = name == nil || actionHead != nil ? nil : getRootKey(name!, environment)
  let key = rootKey.map { environment.substitutions.get($0) ?? $0 }
  let definition = key.flatMap { environment.definitions.get($0) }
  let head = actionHead ?? (definition?.kind == .operatorDef ? definition!.head : nil)
  let range = getRelationRange(expression)
  let actual = getPredicateRange(expression) ?? range
  let label =
    actionHead != nil ? name : key.flatMap { environment.instanceNames.get($0) ?? definition?.name }
  guard let label, let head else {
    let predicate = getActionPredicate(expression)
    if predicate.kind == .number { return "Action \(describeNode(predicate))" }
    return "Action \(actual.map(formatRange) ?? "Unknown location")"
  }
  let isBody =
    actionHead != nil
    ? isSameRange(actionBody, getPredicateRange(expression))
    : definition != nil && isSameRange(getRelationRange(definition!.body), range)
  if isBody || actual == nil { return "\(label) \(formatRange(head))" }
  return
    "\(label) \(formatRange(head)) (\(actual!.start.line) \(actual!.start.column) \(actual!.end.line) \(actual!.end.column))"
}

private func getRangeKey(_ range: SourceRange) -> String {
  "\(range.module):\(range.start.line):\(range.start.column):\(range.end.line):\(range.end.column)"
}

private func bindNames(_ names: [String], _ locals: Local?, _ operatorBodies: [Expression?]? = nil)
  -> Local?
{
  var parent = locals
  for (index, name) in names.enumerated() {
    parent = Local(
      name: name, definition: nil, scope: nil, operatorBody: getItem(operatorBodies, index) ?? nil,
      parent: parent
    )
  }
  return parent
}

private func findLocal(_ locals: Local?, _ name: String) -> Local? {
  var local = locals
  while let current = local {
    if current.name == name { return current }
    local = current.parent
  }
  return nil
}

private func bindLocalDefinitions(_ definitions: [Definition], _ locals: Local?) -> Local? {
  var inner = locals
  for definition in definitions {
    inner = Local(
      name: definition.name, definition: definition, scope: nil, operatorBody: nil, parent: inner)
  }
  var local = inner
  while local !== locals, let current = local {
    current.scope = inner
    local = current.parent
  }
  return inner
}

private func getSubstitutedRange(_ expression: Expression) -> SourceRange? {
  substitutionFrames.get(expression)?.first { !frameSubstitutions.has($0) }?.location.range
}

private func getChildNodes(_ coverage: Coverage, _ node: Int) -> [Int] {
  var children: [Int] = []
  var child = coverage.firstChild[node]
  while child != -1 {
    children.append(child)
    child = coverage.nextSibling[child]
  }
  return children
}

// CostModelNode#children is keyed by SemanticNode, and the instances of one module share SANY's instanced body, so TLC keeps one node for the copies of each expression in it.
private func pairTwins(_ coverage: Coverage, _ sources: [Int], _ copies: [Int]) {
  let paired = OrderedSet<Int>()
  for copy in copies {
    let range = coverage.ranges[copy]
    let source = sources.first { candidate in
      !paired.has(candidate)
        && ((coverage.ranges[candidate] == nil && range == nil)
          || isSameRange(coverage.ranges[candidate], range))
    }
    guard let source else { continue }
    paired.add(source)
    coverage.twins[copy] = source
    pairTwins(coverage, getChildNodes(coverage, source), getChildNodes(coverage, copy))
  }
}

func getEnteredFrames(_ expression: Expression, _ frames: [Expression]) -> [Expression] {
  (substitutionFrames.get(expression) ?? []).filter { frame in
    frameSubstitutions.has(frame) && !frames.contains { $0 === frame }
  }
}

func buildCoverage(_ coverage: Coverage, _ environment: Environment, _ primedRanges: [SourceRange])
  throws
{
  let primed = OrderedSet(primedRanges.map(getRangeKey))
  var stack: [Int] = []
  var frames: [Expression] = []
  var definitions: [Definition?] = []
  var walking: [Definition] = []
  let letBodies = OrderedMap<ObjectIdentifier, Expression>()
  var lets: [(outer: Int, node: Int)] = []
  let recursions = OrderedMap<Int, SharedList<Int>>()
  var applications = OrderedMap<ObjectIdentifier, [Int]>()
  let instancedTops = OrderedMap<Int, SharedList<Int>>()
  var unadopted: Expression?
  var isInSubstitute = false

  func getWalkedDefinition(_ name: String) -> CoverageResolved? {
    let definition =
      environment.definitions.get(name)
      ?? environment.configuredDefinitions.get(name)
      ?? environment.replacedDefinitions.get(name)
    let module = definition?.location.range?.module ?? definition?.body.location.range?.module
    // Deviation from TLC: CostModelCreator expands every non-recursive operator per call path, which runs out of memory on JS.tla, so its operators stay unexpanded like a standard module's.
    guard let definition, !standardModules.has(module ?? ""),
      !environment.runtimeModules.has(module ?? "")
    else { return nil }
    return CoverageResolved(definition: definition, scope: nil)
  }

  func resolve(_ expression: Expression, _ name: String, _ locals: Local?) -> CoverageResolved? {
    if isLocallyResolved(expression) {
      let local = findLocal(locals, name)
      return local?.definition.map { CoverageResolved(definition: $0, scope: local?.scope) }
    }
    let target = environment.substitutions.get(name) ?? name
    return environment.variableIndex.has(target) ? nil : getWalkedDefinition(target)
  }

  func enter(
    _ expression: Expression?, _ range: SourceRange?, _ walkChildren: (Int) throws -> Void,
    _ isPart: Bool = false, _ definition: Definition? = nil
  ) rethrows -> Int {
    let node = addNode(coverage, expression, range, stack.last ?? -1, isPart)
    if let expression {
      for index in stack.indices.reversed() {
        addChild(coverage, stack[index], expression, node)
        if !coverage.isPart[stack[index]] { break }
      }
    }
    coverage.isPrimed[node] = !isInSubstitute && range != nil && primed.has(getRangeKey(range!))
    let applied =
      expression === unadopted ? nil : expression.flatMap { applications.get(ObjectIdentifier($0)) }
    for application in applied ?? [] {
      if coverage.appliedBodies[application] == nil { coverage.appliedBodies[application] = [] }
      let bodies = coverage.appliedBodies[application]!
      let adopted = bodies.first { coverage.expressions[$0.node] === expression }
      if let adopted {
        adopted.node = node
      } else {
        coverage.appliedBodies[application]!.append(
          AppliedBody(after: coverage.lastChild[application], node: node))
      }
    }
    let body = expression.flatMap { letBodies.get(ObjectIdentifier($0)) }
    if let body {
      for index in stack.indices {
        let outer = stack[index]
        if coverage.expressions[outer] === body { lets.append((outer, node)) }
      }
    }
    if definition?.kind == .operatorDef && definition!.isRecursive {
      let outer = stack.last { (getItem(definitions, $0) ?? nil) === definition }
      if let outer {
        let inner = recursions.get(outer)
        if let inner { inner.items.append(node) } else { recursions.set(outer, SharedList([node])) }
      }
    }
    definitions.append(contentsOf: repeatElement(nil, count: node - definitions.count))
    definitions.append(definition)
    stack.append(node)
    try walkChildren(node)
    _ = stack.popLast()
    return node
  }

  // TLC's CoverageHashTable stops only at a RECURSIVE operator on the walk, and SANY points a function's self-reference at its bound identifier.
  func shouldStopAt(_ definition: Definition) -> Bool {
    if definition.kind == .operatorDef {
      return definition.isRecursive && walking.contains { $0 === definition }
    }
    for index in walking.indices.reversed() {
      let walked = walking[index]
      if walked === definition { return true }
      if walked.kind == .operatorDef && walked.isRecursive { return false }
    }
    return false
  }

  func walkDefinition(_ resolved: CoverageResolved, _ operatorBodies: [Expression?]? = nil) throws {
    let definition = resolved.definition
    if shouldStopAt(definition) { return }
    walking.append(definition)
    let names =
      definition.kind == .function
      ? getBoundNames(definition.bounds) : definition.params.map { $0.name }
    if definition.kind == .function {
      _ = try enter(
        getFunctionConstruction(definition), definition.location.range,
        { _ in
          try walk(definition.body, bindNames(names, resolved.scope))
          for set in getBoundSets(definition.bounds) { try walk(set, resolved.scope) }
        })
    } else {
      try walk(definition.body, bindNames(names, resolved.scope, operatorBodies))
    }
    _ = walking.popLast()
  }

  func walkConfigSubstitute(
    _ name: String, _ substitute: CoverageResolved, _ operatorBodies: [Expression?]? = nil
  ) throws {
    let isNested = isInSubstitute
    isInSubstitute = true
    // CostModelCreator adds a substitute's body only where SANY makes it an OpApplNode, so TLC's lookups in a LET or label body fall back to the application.
    let body = substitute.definition.body
    let outer = body.kind == .letIn || body.kind == .label ? stack : []
    stack.removeFirst(outer.count)
    try walkDefinition(substitute)
    stack.append(contentsOf: outer)
    isInSubstitute = isNested
    let replaced = getWalkedDefinition(name)
    if let replaced { try walkDefinition(replaced, operatorBodies) }
  }

  func hasParams(_ resolved: CoverageResolved?) -> Bool {
    resolved?.definition.kind == .operatorDef && !resolved!.definition.params.isEmpty
  }

  func getOperatorBody(_ argument: Expression, _ locals: Local?) -> Expression? {
    // SANY's OpArgNode names the operator constant an instance substitutes, so CostModelCreator connects no body to it.
    if substitutedExpressions.has(argument) { return nil }
    if argument.kind == .lambda { return argument.body }
    if argument.kind != .identifier { return nil }
    let definition = resolve(argument, argument.name!, locals)?.definition
    if definition?.isLetSubstitute != nil { return nil }
    if definition?.kind != .operatorDef || definition!.params.isEmpty {
      return isLocallyResolved(argument) ? findLocal(locals, argument.name!)?.operatorBody : nil
    }
    // SANY gives an instance's operator a SubstInNode body, which CostModelCreator connects to no application.
    return getActionPredicate(definition!.body) === definition!.body ? definition!.body : nil
  }

  func walkArgument(_ argument: Expression, _ index: Int, _ callee: Definition?, _ locals: Local?)
    throws
  {
    if argument.kind == .lambda {
      try walk(argument.body!, bindNames(argument.params, locals))
      return
    }
    if argument.kind == .identifier {
      let resolved = resolve(argument, argument.name!, locals)
      let isOperator =
        (callee?.kind == .operatorDef && (getItem(callee!.params, index)?.arity ?? 0) > 0)
        || hasParams(resolved)
      if isOperator {
        guard let resolved else { return }
        let outer = unadopted
        // SANY's OpArgNode holds the operator as declared, so CostModelCreator doesn't visit the definition the config substitutes for it.
        if !isLocallyResolved(argument) && environment.substitutions.has(argument.name!) {
          unadopted = resolved.definition.body
        }
        try walkDefinition(resolved)
        unadopted = outer
        return
      }
    }
    try walk(argument, locals)
  }

  func walkJunction(_ expression: Expression, _ count: Int, _ range: SourceRange?, _ locals: Local?)
    throws -> Int
  {
    try enter(
      count == expression.operands.count ? expression : nil,
      range,
      { _ in
        let operands = expression.operands
        if count > 2 && expression.isBulleted != true {
          let end = getItem(expression.prefixEnds, count - 3)
          let prefix = try walkJunction(
            expression, count - 1, range != nil && end != nil ? withRangeEnd(range!, end!) : range,
            locals
          )
          coverage.prefixes[stack.last ?? -1] = prefix
          try walk(operands[count - 1], locals)
          return
        }
        for operand in Array(operands.prefix(count)) { try walk(operand, locals) }
      },
      count < expression.operands.count
    )
  }

  func walkSubstitutions(_ expression: Expression, _ locals: Local?) throws -> Int {
    let entered = getEnteredFrames(expression, frames)
    let parent = stack.last ?? -1
    for frame in entered {
      for substitution in frameSubstitutions.get(frame)?() ?? [] {
        try walk(substitution.replacement, locals)
        let node = parent == -1 ? -1 : coverage.lastChild[parent]
        if node == -1 || coverage.expressions[node] !== substitution.replacement { continue }
        let root = coverage.roots[node]
        let nodes = coverage.substitutionNodes.get(root) ?? OrderedMap<ObjectIdentifier, Int>()
        nodes.set(ObjectIdentifier(substitution), node)
        coverage.substitutionNodes.set(root, nodes)
      }
      frames.append(frame)
    }
    return entered.count
  }

  func walk(_ expression: Expression, _ locals: Local?) throws {
    let entered = try walkSubstitutions(expression, locals)
    try walkExpression(expression, locals)
    frames.removeLast(entered)
  }

  func walkExpression(_ expression: Expression, _ locals: Local?) throws {
    let range = expression.location.range
    func walkAll(_ expressions: [Expression]) throws {
      for item in expressions { try walk(item, locals) }
    }
    let substitution = substitutedExpressions.get(expression)
    if let substitution, substitution.replacement !== expression {
      _ = enter(expression, getSubstitutedRange(expression), { _ in })
      return
    }
    switch expression.kind {
    case .number, .decimal, .string, .exceptAt, .bracket, .subexpression, .operatorReference:
      return
    case .label, .lambda:
      try walk(expression.body!, bindNames(expression.params, locals))
      return
    case .enabledVariable:
      let entered = try walkSubstitutions(expression.substitution!, locals)
      _ = enter(expression, getSubstitutedRange(expression.substitution!), { _ in })
      frames.removeLast(entered)
      return
    case .selection:
      if range == nil {
        try walk(expression.expression!, locals)
      } else {
        _ = try enter(expression, range, { _ in try walk(expression.expression!, locals) })
      }
      return
    case .letIn:
      let inner = bindLocalDefinitions(expression.definitions, locals)
      for definition in expression.definitions {
        if definition.kind == .operatorDef || definition.kind == .function {
          letBodies.set(ObjectIdentifier(getOpDefBody(definition)), expression.body!)
        }
      }
      if !environment.boundSubstitutions.lets.has(expression) {
        let parent = stack.last ?? -1
        let instanced = instancedTops.get(parent) ?? SharedList<Int>()
        instancedTops.set(parent, instanced)
        // SANY's LetInNode holds the definitions a LET instance exports, not the copies they call or its substitutions.
        let held = OrderedMap(
          expression.definitions.filter {
            $0.name != selectionName && !isCalledCopy($0) && $0.isLetSubstitute == nil
          }.map { (key: resolveSynonym($0.name), value: $0) }
        )
        let own = held.entries.map(\.value).filter { !isInstantiated($0) }
        for name in try environment.getLetOrder(own, expression.instances ?? []) {
          guard let definition = held.get(name) else { continue }
          let start = coverage.expressions.count
          try walkDefinition(CoverageResolved(definition: definition, scope: inner))
          if !isInstantiated(definition) { continue }
          var tops: [Int] = []
          var node = start
          while node != -1 && node < coverage.expressions.count {
            tops.append(node)
            node = coverage.nextSibling[node]
          }
          pairTwins(coverage, instanced.items, tops)
          instanced.items.append(contentsOf: tops.filter { coverage.twins[$0] == -1 })
        }
      }
      try walk(expression.body!, inner)
      return
    case .identifier:
      if syntheticIdentifiers.has(expression) { return }
      let resolved = resolve(expression, expression.name!, locals)
      let isSubstituted =
        environment.boundSubstitutions.references.has(expression)
        || (resolved != nil && isSubstitutionDefinition(resolved!.definition))
      _ = try enter(
        expression,
        (isSubstituted ? getSubstitutedRange(expression) : nil) ?? range,
        { _ in
          guard let resolved, !isSubstituted else { return }
          // SANY's OpArgNode names the constant a configuration substitutes, so CostModelCreator connects no body to it and TLC's lookups in that body fall back.
          let isConfigSubstitute =
            !isLocallyResolved(expression) && environment.substitutions.has(expression.name!)
          if isConfigSubstitute && !hasParams(resolved) {
            try walkConfigSubstitute(expression.name!, resolved)
            return
          }
          let outer = isConfigSubstitute ? stack : []
          stack.removeFirst(outer.count)
          try walkDefinition(resolved)
          stack.append(contentsOf: outer)
        },
        false,
        resolved?.definition
      )
      return
    case .apply:
      let resolved = resolve(expression, expression.operatorName!, locals)
      let isGenerated =
        untracedExpressions.has(expression) && expression.resolution?.isSubstitute != true
      let operatorBody =
        isLocallyResolved(expression)
        ? findLocal(locals, expression.operatorName!)?.operatorBody : nil
      func walkApplication() throws {
        if let resolved, expression.hasSubstitutedOperator != true {
          let isConfigSubstitute =
            !isLocallyResolved(expression)
            && environment.substitutions.has(expression.operatorName!)
          let operatorBodies = expression.args.map { getOperatorBody($0, locals) }
          if isConfigSubstitute {
            try walkConfigSubstitute(expression.operatorName!, resolved, operatorBodies)
          } else {
            try walkDefinition(resolved, operatorBodies)
          }
        }
        for (index, argument) in expression.args.enumerated() {
          if !syntheticIdentifiers.has(argument) {
            try walkArgument(argument, index, resolved?.definition, locals)
          }
        }
      }
      if isGenerated {
        try walkApplication()
        return
      }
      _ = try enter(
        expression,
        range,
        { node in
          if let operatorBody {
            let applied = applications.get(ObjectIdentifier(operatorBody)) ?? []
            if !applied.contains(where: { isSameRange(coverage.ranges[$0], range) }) {
              applications.set(ObjectIdentifier(operatorBody), applied + [node])
            }
          }
          try walkApplication()
        },
        false,
        resolved?.definition
      )
      return
    case .and, .or:
      _ = try walkJunction(expression, expression.operands.count, range, locals)
      return
    case .caseOf:
      _ = try enter(
        expression, range,
        { _ in
          for arm in expression.arms {
            _ = try enter(nil, arm.range, { _ in try walkAll([arm.condition, arm.body]) }, true)
          }
          let other = expression.other
          if let other {
            _ = try enter(nil, expression.otherRange, { _ in try walk(other, locals) }, true)
          }
        })
      return
    case .record, .recordSet:
      _ = try enter(
        expression, range,
        { _ in
          for field in expression.fields {
            _ = try enter(nil, field.location.range, { _ in try walk(field.value, locals) }, true)
          }
        })
      return
    case .functionApplication:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.function!, locals)
          let args = expression.args
          if args.count == 1 {
            try walk(args[0], locals)
          } else {
            _ = try enter(nil, range, { _ in try walkAll(args) }, true)
          }
        })
      return
    case .forall, .exists, .functionConstruction:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.body!, bindNames(getBoundNames(expression.bounds), locals))
          try walkAll(getBoundSets(expression.bounds))
        })
      return
    case .setMap:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.expression!, bindNames(getBoundNames(expression.bounds), locals))
          try walkAll(getBoundSets(expression.bounds))
        })
      return
    case .setFilter:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.predicate!, bindNames(getBoundNames([expression.bound!]), locals))
          try walk(expression.bound!.set, locals)
        })
      return
    case .choose:
      _ = try enter(
        expression, range,
        { _ in
          let pattern = expression.pattern!
          try walk(expression.body!, bindNames(getPatternNames(pattern), locals))
          if let set = expression.set { try walk(set, locals) }
        })
      return
    case .unboundedQuantifier:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.body!, bindNames(expression.names!, locals))
        })
      return
    case .except:
      _ = try enter(
        expression, range,
        { _ in
          try walk(expression.function!, locals)
          // SANY locates an update's $Pair and the $Seq of its selectors both at its ExceptSpec.
          for update in expression.updates {
            _ = try enter(
              nil,
              update.range,
              { _ in
                _ = try enter(
                  nil,
                  update.range,
                  { _ in
                    for step in update.path {
                      if step.kind != .index { continue }
                      if step.args.count == 1 {
                        try walkAll(step.args)
                      } else {
                        _ = try enter(nil, step.tupleRange, { _ in try walkAll(step.args) }, true)
                      }
                    }
                  },
                  true
                )
                try walk(update.value, locals)
              },
              true
            )
          }
        })
      return
    case .prime, .unchanged, .enabled, .always, .eventually:
      _ = try enter(expression, range, { _ in try walk(expression.expression!, locals) })
      return
    case .ifThenElse:
      _ = try enter(
        expression, range,
        { _ in
          try walkAll([expression.condition!, expression.consequent!, expression.alternative!])
        })
      return
    case .setEnumeration, .tuple:
      _ = try enter(expression, range, { _ in try walkAll(expression.elements) })
      return
    case .product:
      _ = try enter(expression, range, { _ in try walkAll(expression.factors) })
      return
    case .functionSet:
      _ = try enter(
        expression, range, { _ in try walkAll([expression.domain!, expression.range!]) })
      return
    case .fieldAccess:
      _ = try enter(expression, range, { _ in try walk(expression.record!, locals) })
      return
    case .boxAction, .angleAction:
      _ = try enter(
        expression, range, { _ in try walkAll([expression.action!, expression.subscript!]) })
      return
    case .weakFairness, .strongFairness:
      _ = try enter(
        expression, range, { _ in try walkAll([expression.subscript!, expression.action!]) })
    }
  }

  func getScopeLocals(_ scope: Scope?) -> Local? {
    var scoped: [Definition] = []
    var node = scope
    while let current = node {
      let definition = letDefinitions.get(current)
      if let definition { scoped.insert(definition, at: 0) }
      node = current.parent
    }
    return bindLocalDefinitions(scoped, nil)
  }

  var index = 0
  while index < coverage.relations.count {
    let relation = coverage.relations[index]
    applications = OrderedMap()
    stack.append(relation.node)
    try walk(relation.expression, getScopeLocals(relation.scope))
    _ = stack.popLast()
    index += 1
  }
  for node in coverage.appliedBodies.indices {
    for body in coverage.appliedBodies[node] ?? [] {
      let expression = coverage.expressions[body.node]
      if let expression { addChild(coverage, node, expression, body.node) }
    }
  }
  let slots = coverage.children.slots
  for slot in stride(from: 0, to: slots.count, by: childSlotWidth) {
    if slots[slot] == 0 { continue }
    let child = Int(slots[slot]) - 1
    let expression = coverage.expressions[child]
    let inner = recursions.get(Int(slots[slot + 1]))
    guard let expression, let inner else { continue }
    for node in inner.items { addChild(coverage, node, expression, child) }
  }
  // Deviation from TLC: OpApplNodeWrapper#get also warns (2776) where it finds a LET this way, a lookup bug it asks users to report.
  for index in lets.indices.reversed() {
    let expression = coverage.expressions[lets[index].node]
    if let expression { addChild(coverage, lets[index].outer, expression, lets[index].node) }
  }
}

func getCoverageNode(
  _ coverage: Coverage, _ node: Int, _ expression: Expression, _ site: CoverageSite? = nil
) -> Int {
  let site = site ?? getCoverageSite(coverage, expression)
  if node == site.outer { return site.node }
  if (getItem(coverage.expressions, node) ?? nil) === expression { return node }
  let slots = coverage.children.slots
  let child = Int(slots[findChildSlot(slots, node, site.id)])
  return child == 0 ? node : child - 1
}

// TLC's ActionWrapper#get unwraps one SubstInNode or LetInNode, so the LetInNode an instance's SubstInNode holds is no child.
func getLazyValueNode(_ coverage: Coverage, _ node: Int, _ expression: Expression) -> Int {
  getCoverageNode(
    coverage,
    node,
    expression.kind == .letIn && getItem(coverage.roots, node) == node
      && getInstanceFrame(expression) == nil ? expression.body! : expression
  )
}

func countCoverage(_ coverage: Coverage, _ node: Int) {
  var item = node
  while item != -1 {
    coverage.primary[item] += 1
    item = coverage.prefixes[item]
  }
}

func countArgumentTuple(_ coverage: Coverage, _ node: Int, _ expression: Expression) {
  if node >= 0 && (getItem(coverage.expressions, node) ?? nil) === expression {
    countCoverage(coverage, coverage.lastChild[node])
  }
}

func countSelectorTuple(
  _ coverage: Coverage, _ node: Int, _ expression: Expression, _ range: SourceRange
) {
  if node < 0 || (getItem(coverage.expressions, node) ?? nil) !== expression { return }
  var pair = coverage.firstChild[node]
  while pair != -1 {
    let selectors = coverage.firstChild[pair]
    if selectors == -1 {
      pair = coverage.nextSibling[pair]
      continue
    }
    var tuple = coverage.firstChild[selectors]
    while tuple != -1 {
      if isSameRange(coverage.ranges[tuple], range) {
        countCoverage(coverage, tuple)
        return
      }
      tuple = coverage.nextSibling[tuple]
    }
    pair = coverage.nextSibling[pair]
  }
}

func runAtCoverageNode<Result>(_ coverage: Coverage, _ node: Int, _ run: () throws -> Result)
  rethrows -> Result
{
  let outer = coverage.current
  coverage.current = node
  defer { coverage.current = outer }
  return try run()
}

// Deviation from TLC: OpApplNodeWrapper#get also warns (2776) on each lookup these counts stand for, a lookup bug it asks users to report.
func runReportedInto<Result>(_ coverage: Coverage, _ node: Int, _ run: () throws -> Result) rethrows
  -> Result
{
  let substitutions = OrderedSet(
    getItem(coverage.roots, node).flatMap { coverage.substitutionNodes.get($0) }?.entries.map(
      \.value) ?? []
  )
  var snapshot: [Int] = []
  func addDescendant(_ descendant: Int) {
    if !substitutions.has(descendant) {
      snapshot.append(contentsOf: [
        descendant, coverage.primary[descendant], coverage.secondary[descendant],
      ])
    }
  }
  var index = -3
  while index < snapshot.count {
    let parent = index == -3 ? node : snapshot[index]
    var child = coverage.firstChild[parent]
    while child != -1 {
      addDescendant(child)
      child = coverage.nextSibling[child]
    }
    for body in coverage.appliedBodies[parent] ?? [] { addDescendant(body.node) }
    index += 3
  }
  defer {
    for index in stride(from: 0, to: snapshot.count, by: 3) {
      let descendant = snapshot[index]
      coverage.primary[node] += coverage.primary[descendant] - snapshot[index + 1]
      coverage.secondary[node] += coverage.secondary[descendant] - snapshot[index + 2]
      coverage.primary[descendant] = snapshot[index + 1]
      coverage.secondary[descendant] = snapshot[index + 2]
    }
  }
  return try run()
}

func enterFrames(_ coverage: Coverage, _ frames: [Expression], _ node: Int, _ isCached: Bool) -> Int
{
  let root = node < 0 ? -1 : coverage.roots[node]
  var entered = 0
  for index in frames.indices {
    let frame = frames[index]
    if !frameSubstitutions.has(frame) || findFrame(coverage, frame, root) != nil { continue }
    coverage.frames.append(CoverageFrame(frame: frame, root: root, isCached: isCached))
    entered += 1
  }
  return entered
}

private func findFrame(_ coverage: Coverage, _ frame: Expression, _ root: Int?) -> CoverageFrame? {
  for index in coverage.frames.indices.reversed() {
    let entry = coverage.frames[index]
    if entry.frame === frame && (root == nil || entry.root == root) { return entry }
  }
  return nil
}

func exitFrames(_ coverage: Coverage, _ entered: Int) {
  coverage.frames.removeLast(entered)
}

func getCoverageFrames(_ coverage: Coverage) -> [CoverageFrame]? {
  coverage.frames.isEmpty ? nil : coverage.frames
}

func runInCoverageFrames<Result>(
  _ coverage: Coverage, _ node: Int, _ frames: [CoverageFrame]?, _ run: () throws -> Result
) rethrows -> Result {
  guard let frames else { return try runAtCoverageNode(coverage, node, run) }
  let length = coverage.frames.count
  coverage.frames.append(contentsOf: frames)
  defer { coverage.frames.removeLast(coverage.frames.count - length) }
  return try runAtCoverageNode(coverage, node, run)
}

func hideFrames(_ coverage: Coverage, _ depth: Int) -> Int {
  let frames = coverage.frames
  let hidden = frames.count - depth
  var index = depth
  while index < frames.count {
    coverage.hiddenFrames.append(frames[index])
    index += 1
  }
  coverage.frames.removeLast(hidden)
  return hidden
}

func restoreFrames(_ coverage: Coverage, _ hidden: Int) {
  let hiddenFrames = coverage.hiddenFrames
  let start = hiddenFrames.count - hidden
  var index = start
  while index < hiddenFrames.count {
    coverage.frames.append(hiddenFrames[index])
    index += 1
  }
  coverage.hiddenFrames.removeLast(hidden)
}

func getSubstitutionNode(_ coverage: Coverage, _ substitution: Substitution, _ isPrimed: Bool)
  -> Int
{
  guard let entry = findFrame(coverage, substitution.frame, nil) else { return -1 }
  let substitutionNode =
    coverage.substitutionNodes.get(entry.root)?.get(ObjectIdentifier(substitution)) ?? -1
  if !entry.isCached || isPrimed { return substitutionNode }
  if entry.countedWithoutNext.contains(where: { $0 === substitution }) { return -1 }
  if coverage.nextState == .empty {
    entry.countedWithoutNext.append(substitution)
    return substitutionNode
  }
  if entry.counted.contains(where: { $0 === substitution }) { return -1 }
  entry.counted.append(substitution)
  return substitutionNode
}

private func getLeadingZeros(_ value: UInt64) -> Int {
  let high = UInt32(truncatingIfNeeded: value >> 32)
  return high == 0
    ? 32 + UInt32(truncatingIfNeeded: value & 0xffff_ffff).leadingZeroBitCount
    : high.leadingZeroBitCount
}

func countCoverageVariables(_ coverage: Coverage, _ state: ValueArray, _ countedState: ValueArray?)
  throws
{
  for variable in 0..<state.length {
    let value = state[variable]

    if let countedState, variable < countedState.length, value === countedState[variable] {
      continue
    }
    let fingerprint = try getTlcFingerprint([value])
    let register = Int(fingerprint >> (64 - registerBits))
    let rest = (fingerprint << registerBits) | (1 << 9)
    let index = variable * registers + register
    let previous = getItem(coverage.registers, index)
    let next = UInt8(getLeadingZeros(rest) + 1)
    if let previous { coverage.registers[index] = max(previous, next) }
  }
}

func getDistinctCount(_ coverage: Coverage, _ variable: Int) -> Double {
  let start = variable * registers
  let end = (variable + 1) * registers
  let length = coverage.registers.count
  let first = start < 0 ? max(length + start, 0) : min(start, length)
  let last = end < 0 ? max(length + end, 0) : min(end, length)
  let selected = coverage.registers[first..<max(first, last)]
  let alpha = 0.7213 / (1 + 1.079 / Double(registers))
  let sum = selected.reduce(0.0) { total, register in total + pow(2, -Double(register)) }
  let estimate = (alpha * Double(registers) * Double(registers)) / sum
  let zeros = selected.filter { $0 == 0 }.count
  if estimate <= 2.5 * Double(registers) {
    return (zeros == 0 ? estimate : Double(registers) * log(Double(registers) / Double(zeros)))
      .rounded(.towardZero)
  }
  return
    (estimate > pow(2, 64) / 30
    ? -pow(2, 64) * log(1 - estimate / pow(2, 64)) : estimate).rounded(.towardZero)
}

private struct Pair {
  let primary: Int
  let secondary: Int
}

private func getFirstPair(_ pairs: [Pair], _ version: TlcVersion) -> Pair {
  let capacity = getHashMapCapacity(pairs.count)
  func getBucket(_ pair: Pair) -> Int {
    getHashMapBucket(
      version == .v174
        ? getLongHash(Int64(pair.primary))
        : (31 &* (31 &+ Int32(truncatingIfNeeded: pair.primary)))
          &+ Int32(truncatingIfNeeded: pair.secondary),
      capacity
    )
  }
  return pairs.dropFirst().reduce(pairs[0]) { first, pair in
    getBucket(pair) < getBucket(first) ? pair : first
  }
}

private func addPair(_ pairs: inout [Pair], _ pair: Pair) {
  if !pairs.contains(where: { $0.primary == pair.primary && $0.secondary == pair.secondary }) {
    pairs.append(pair)
  }
}

private func isNodePrimed(_ coverage: Coverage, _ node: Int) -> Bool {
  coverage.isPrimed[node] || coverage.isUnchanged[node]
}

private func getChildGroups(_ coverage: Coverage, _ group: [Int]) -> [[Int]] {
  var groups: [[Int]] = []
  func addChild(_ child: Int) {
    let twin = coverage.twins[child]
    let twins = twin == -1 ? nil : groups.firstIndex { $0.contains(twin) }
    if let twins {
      groups[twins].append(child)
      return
    }
    groups.append([child])
  }
  for node in group {
    let bodies = coverage.appliedBodies[node]
    func addBodiesAfter(_ sibling: Int) {
      for body in bodies ?? [] {
        if body.after == sibling { addChild(body.node) }
      }
    }
    addBodiesAfter(-1)
    var child = coverage.firstChild[node]
    while child != -1 {
      addChild(child)
      addBodiesAfter(child)
      child = coverage.nextSibling[child]
    }
  }
  return groups
}

private func getRelationCounts(_ coverage: Coverage, _ relation: CoverageRelation) -> (
  distinct: Int, generated: Int
) {
  let primary = coverage.primary[relation.node]
  let secondary = coverage.secondary[relation.node]
  if relation.kind == .`init` { return (distinct: primary, generated: primary + secondary) }
  if relation.kind == .next { return (distinct: secondary, generated: primary) }
  if relation.kind == .constraint {
    return (distinct: secondary, generated: primary + secondary)
  }
  return (distinct: 0, generated: 0)
}

private func getExpressions(_ coverage: Coverage, _ root: Int, _ version: TlcVersion)
  -> [CoverageExpression]
{
  var expressions: [CoverageExpression] = []
  let subtrees = OrderedMap<Int, [Pair]>()
  func getCost(_ group: [Int]) -> Int {
    group.reduce(0) { total, node in total + coverage.secondary[node] }
  }
  func getOwn(_ group: [Int]) -> Pair {
    Pair(
      primary: group.reduce(0) { total, node in total + coverage.primary[node] },
      secondary: version == .v174 ? 0 : getCost(group)
    )
  }
  func collect(_ group: [Int]) -> [Pair] {
    var pairs: [Pair] = []
    let own = getOwn(group)
    if own.primary > 0 || own.secondary > 0 || isNodePrimed(coverage, group[0]) {
      addPair(&pairs, own)
    }
    for child in getChildGroups(coverage, group) {
      for pair in collect(child) { addPair(&pairs, pair) }
    }
    subtrees.set(group[0], pairs)
    return pairs
  }
  func add(_ group: [Int], _ depth: Int, _ count: Int, _ cost: Int) {
    let range = coverage.ranges[group[0]]
    expressions.append(
      CoverageExpression(
        location: range.map(formatRange) ?? "Unknown location",
        depth: depth,
        count: count,
        cost: cost
      ))
  }
  func addSelf(_ group: [Int], _ depth: Int, _ own: Pair) {
    add(group, depth, own.primary, version == .v174 ? getCost(group) : own.secondary)
  }
  func print(_ group: [Int], _ depth: Int) {
    let children = getChildGroups(coverage, group)
    var collected: [Pair] = []
    for child in children {
      for pair in subtrees.get(child[0]) ?? collect(child) { addPair(&collected, pair) }
    }
    let own = getOwn(group)
    let isPrimed = isNodePrimed(coverage, group[0])
    func printChildren(_ level: Int) {
      for child in children { print(child, level) }
    }
    if coverage.isUnchanged[group[0]] {
      let changed = collected.filter { $0.primary != 0 || $0.secondary != 0 }
      if changed.isEmpty {
        addSelf(group, depth, own)
      } else {
        add(group, depth, max(own.primary, getFirstPair(changed, version).primary), 0)
      }
      return
    }
    if collected.isEmpty {
      if own.primary != 0 || isPrimed { addSelf(group, depth, own) }
      return
    }
    let isZero = own.primary == 0 && own.secondary == 0
    if collected.count == 1 {
      let consistent = collected[0]
      let isConsistentZero = consistent.primary == 0 && consistent.secondary == 0
      if consistent.primary < own.primary {
        addSelf(group, depth, own)
        printChildren(depth + 1)
        return
      }
      if !isPrimed && isZero && !isConsistentZero {
        add(group, depth, consistent.primary, consistent.secondary)
        return
      }
      if isZero && isConsistentZero {
        if isPrimed { addSelf(group, depth, own) }
        printChildren(isPrimed ? depth + 1 : depth)
        return
      }
      if own.primary == consistent.primary && own.secondary == consistent.secondary {
        addSelf(group, depth, own)
        return
      }
    }
    let isPrinted = !isZero || isPrimed
    if isPrinted { addSelf(group, depth, own) }
    printChildren(isPrinted ? depth + 1 : depth)
  }
  for child in getChildGroups(coverage, [root]) {
    _ = collect(child)
    print(child, 0)
  }
  return expressions
}

private let kindOrder: [CoverageKind] = [.`init`, .next, .invariant, .constraint, .implied]

private func compareRanges(_ left: SourceRange?, _ right: SourceRange?) throws -> Int {
  guard let left, let right else { return left != nil ? 1 : right != nil ? -1 : 0 }
  if left.module != right.module {
    return try compareValues(
      .string(TlaString.get(left.module)), .string(TlaString.get(right.module)))
  }
  let startLine = left.start.line - right.start.line
  if startLine != 0 { return startLine }
  let startColumn = left.start.column - right.start.column
  if startColumn != 0 { return startColumn }
  let endLine = left.end.line - right.end.line
  if endLine != 0 { return endLine }
  return left.end.column - right.end.column
}

// Deviation from TLC: CostModelCreator#report keeps one action per location, so it drops all but one action of an instance.
private func compareActions(_ left: CoverageRelation, _ right: CoverageRelation) throws -> Int {
  let predicate = try compareRanges(
    getPredicateRange(left.expression), getPredicateRange(right.expression))
  return predicate != 0
    ? predicate : try compareRanges(left.expression.location.range, right.expression.location.range)
}

private func getReportedRelations(_ coverage: Coverage) throws -> [CoverageRelation] {
  try kindOrder.flatMap { kind in
    let relations = coverage.relations.filter { $0.kind == kind }
    if kind != .next { return relations }
    let sorted = try ArraySort.sort(relations, compareActions)
    return try sorted.enumerated().filter { index, relation in
      try index == 0 || compareActions(sorted[index - 1], relation) != 0
    }.map(\.element)
  }
}

func getCoverageReport(_ coverage: Coverage, _ environment: Environment, _ variableOrder: [Int])
  throws -> CoverageReport
{
  CoverageReport(
    variables: variableOrder.map { index in
      let range = getItem(environment.variableLocations, index)?.range
      return CoverageVariable(
        label:
          "\(getItem(environment.variables, index) ?? "undefined") \(range.map(formatRange) ?? "Unknown location")",
        distinct: getDistinctCount(coverage, index)
      )
    },
    relations: try getReportedRelations(coverage).map { relation in
      let kind = relation.kind
      let label = relation.label
      let counts = getRelationCounts(coverage, relation)
      return CoverageRelationReport(
        kind: kind,
        label: label,
        distinct: counts.distinct,
        generated: counts.generated,
        expressions: getExpressions(coverage, relation.node, environment.runtime.version)
      )
    }
  )
}

func getCoverageCounts(_ coverage: Coverage, _ kind: CoverageKind, _ expression: Expression) -> [(
  String, Int
)]? {
  guard let node = findCoverageRelation(coverage, kind, expression) else { return nil }
  let primary = coverage.primary[node]
  let secondary = coverage.secondary[node]
  if kind == .`init` {
    return [
      ("generated", primary + secondary),
      ("distinct", primary),
    ]
  }
  if kind == .next {
    return [
      ("generated", primary),
      ("distinct", secondary),
    ]
  }
  let child = coverage.firstChild[node]
  return [("count", child == -1 ? primary : coverage.primary[child])]
}
