import Foundation

/// TLC's module coverage counter tree and report formatting.
///
/// The tree mirrors `tlc2.tool.coverage.CostModel` and tla-ts's coverage model:
/// relation roots are created before evaluation, expression nodes are attached by
/// source location, and each node keeps TLC's two counters (primary and cost).
/// Reporting follows tla-ts `getCoverageReport`/`getExpressions`, including its
/// collapsing rules for zero-count nodes and unchanged expressions.

public enum CoverageKind: String, CaseIterable, Equatable, Sendable {
  case initial = "init"
  case next
  case invariant
  case constraint
  case implied

  static let reportOrder: [CoverageKind] = [
    .initial, .next, .invariant, .constraint, .implied,
  ]

  var messageCode: Int {
    switch self {
    case .initial: return Code.coverageInit
    case .next: return Code.coverageNext
    case .invariant, .implied: return Code.coverageProperty
    case .constraint: return Code.coverageConstraint
    }
  }

  var isProperty: Bool {
    self == .invariant || self == .implied
  }
}

public enum CoverageVersion: Equatable, Sendable {
  case current
  case v174
}

public struct CoverageExpression: Equatable, Sendable {
  public let location: String
  public let depth: Int
  public let count: Int
  public let cost: Int
}

public struct CoverageVariable: Equatable, Sendable {
  public let label: String
  public let distinct: Int
}

public struct CoverageRelationReport: Equatable, Sendable {
  public let kind: CoverageKind
  public let label: String
  public let distinct: Int
  public let generated: Int
  public let expressions: [CoverageExpression]
}

public struct CoverageReport: Equatable, Sendable {
  public let variables: [CoverageVariable]
  public let relations: [CoverageRelationReport]
}

struct CoverageMessage: Equatable, Sendable {
  let code: Int
  let text: String
}

/// Formats a `CoverageReport` using the same message codes and text as TLC.
///
/// `timestamp`, `version` and `elapsedMilliseconds` are inputs so report output
/// is deterministic in tests; production callers pass `Reporter.timestamp` and
/// the elapsed check time.
struct CoverageOutputFormatter: Sendable {
  var timestamp: String
  var version: CoverageVersion
  var elapsedMilliseconds: Int?

  static let overheadThresholdMilliseconds = 5 * 60_000

  init(
    timestamp: String,
    version: CoverageVersion = .current,
    elapsedMilliseconds: Int? = nil
  ) {
    self.timestamp = timestamp
    self.version = version
    self.elapsedMilliseconds = elapsedMilliseconds
  }

  func messages(for report: CoverageReport) -> [CoverageMessage] {
    var result: [CoverageMessage] = []
    let isLegacy = version == .v174
    let heading = "The coverage statistics at \(timestamp)"
    result.append(
      CoverageMessage(
        code: Code.coverageStart,
        text: isLegacy
          ? heading
          : "\(heading) (see https://explain.tlapl.us/module-coverage-statistics for how to interpret the following statistics)."
      ))
    if !isLegacy {
      for variable in report.variables {
        result.append(
          CoverageMessage(
            code: Code.coverageVar, text: "<\(variable.label)>: \(variable.distinct)"))
      }
    }
    for relation in report.relations {
      if isLegacy && (relation.kind == .constraint || relation.kind == .implied) { continue }
      let label =
        relation.kind.isProperty
        ? "<\(relation.label)>"
        : "<\(relation.label)>: \(relation.distinct):\(relation.generated)"
      result.append(CoverageMessage(code: relation.kind.messageCode, text: label))
      for expression in relation.expressions {
        let pipes = String(repeating: "|", count: expression.depth)
        let location = "\(pipes)\(expression.location)"
        if expression.cost > 0 {
          result.append(
            CoverageMessage(
              code: Code.coverageValueCost,
              text: "  \(location): \(expression.count):\(expression.cost)"))
        } else {
          result.append(
            CoverageMessage(
              code: Code.coverageValue, text: "  \(location): \(expression.count)"))
        }
      }
    }
    let elapsed = elapsedMilliseconds ?? 0
    if elapsed > Self.overheadThresholdMilliseconds {
      result.append(
        CoverageMessage(
          code: Code.coverageEndOverhead,
          text:
            "End of statistics (please note that for performance reasons large models\nare best checked with coverage and cost statistics disabled)."
        ))
    } else {
      result.append(CoverageMessage(code: Code.coverageEnd, text: "End of statistics."))
    }
    return result
  }

  func render(_ report: CoverageReport) -> String {
    messages(for: report).map(\.text).joined(separator: "\n") + "\n"
  }

  /// Sends each message through `Reporter`, preserving TLC message codes and
  /// tool-mode envelopes without changing the shared reporter.
  func write(_ report: CoverageReport, to reporter: Reporter) {
    for message in messages(for: report) {
      reporter.line(reporter.wrap(message.code, .none, message.text))
    }
  }
}

/// Counts the distinct values each variable takes in newly discovered states,
/// using the HyperLogLog registers TLC's coverage report reads.
final class CoverageVariables {
  private static let registerBits = 10
  private static let registerCount = 1 << registerBits
  let labels: [String]
  private var registers: [[UInt8]]

  init(labels: [String]) {
    self.labels = labels
    registers = Array(repeating: Array(repeating: 0, count: Self.registerCount), count: labels.count)
  }

  func record(_ state: State, parent: State?, variables: [Symbol]) {
    for (index, variable) in variables.enumerated() {
      guard let value = state[variable] else { continue }
      if let parent, let previous = parent[variable], (try? previous.isEqual(to: value)) == true { continue }
      guard index < registers.count else { continue }
      var fingerprint = Fingerprint()
      if (try? fingerprint.add(value)) == nil { continue }
      let hash = fingerprint.value
      let register = Int(hash >> UInt64(64 - Self.registerBits))
      let rest = (hash << UInt64(Self.registerBits)) | UInt64(1 << 9)
      let zeros = UInt8(rest.leadingZeroBitCount + 1)
      if zeros > registers[index][register] { registers[index][register] = zeros }
    }
  }

  func distinct(for index: Int) -> Int {
    guard index < registers.count else { return 0 }
    let registers = registers[index]
    let count = Double(Self.registerCount)
    let alpha = 0.7213 / (1 + 1.079 / count)
    var sum = 0.0
    var zeros = 0
    for register in registers {
      sum += pow(2.0, -Double(register))
      if register == 0 { zeros += 1 }
    }
    let estimate = alpha * count * count / sum
    if estimate <= 2.5 * count {
      if zeros == 0 { return Int(estimate) }
      return Int(count * log(count / Double(zeros)))
    }
    if estimate > Double(UInt64.max) / 30 { return Int(estimate) }
    return Int(estimate)
  }
}

/// The parse tree of a `CoverageCounterTree` node.
struct CoverageNode {
  var expression: Expression?
  var location: Location?
  var parent: Int?
  var children: [Int] = []
  var isUnchanged = false
  var isPrimed = false
  var primary = 0
  var secondary = 0
}

final class CoverageCounterTree {
  struct Relation {
    let kind: CoverageKind
    let label: String
    let expression: Expression
    let predicateLocation: Location?
    let node: Int
  }

  private struct Pair: Equatable {
    var primary: Int
    var secondary: Int
  }

  private(set) var nodes: [CoverageNode] = []
  private(set) var relations: [Relation] = []
  private var siteNodes: [ObjectIdentifier: Int] = [:]
  private var relationByExpression: [ObjectIdentifier: Int] = [:]

  var countsCost = true
  var nodeCount: Int { nodes.count }
  var relationCount: Int { relations.count }

  // MARK: - Tree construction

  @discardableResult
  func addRelation(
    kind: CoverageKind,
    label: String,
    expression: Expression,
    predicateLocation: Location? = nil
  ) -> Int {
    let identity = ObjectIdentifier(expression)
    if kind == .next, let existing = relationByExpression[identity] {
      let relation = relations.first { $0.node == existing && $0.kind == kind }
      if relation != nil { return existing }
    }
    let node = appendNode(expression: nil, location: expression.location, parent: nil)
    relations.append(
      Relation(
        kind: kind, label: label, expression: expression,
        predicateLocation: predicateLocation, node: node))
    relationByExpression[identity] = node
    return node
  }

  func relationNode(kind: CoverageKind, expression: Expression) -> Int? {
    relations.first { $0.kind == kind && $0.expression === expression }?.node
  }

  func relationNode(for definition: OperatorDefinition, kind: CoverageKind) -> Int? {
    relations.first { $0.kind == kind && $0.expression === definition.body }?.node
  }

  func relationNode(for action: Action, kind: CoverageKind) -> Int? {
    relations.first { $0.kind == kind && $0.expression === action.expression }?.node
  }

  @discardableResult
  private func appendNode(
    expression: Expression?, location: Location?, parent: Int?
  ) -> Int {
    let node = nodes.count
    nodes.append(CoverageNode(expression: expression, location: location, parent: parent))
    if let parent, nodes.indices.contains(parent) {
      nodes[parent].children.append(node)
    }
    if let expression {
      let identity = ObjectIdentifier(expression)
      if siteNodes[identity] == nil { siteNodes[identity] = node }
    }
    return node
  }

  /// Adds a node for `expression` under `parent`, or returns an existing child
  /// registered for the same expression.
  @discardableResult
  func addChild(_ expression: Expression, under parent: Int) -> Int {
    guard nodes.indices.contains(parent) else {
      return appendNode(expression: expression, location: expression.location, parent: nil)
    }
    if let existing = nodes[parent].children.first(where: { $0 >= 0 && nodes[$0].expression === expression }) {
      return existing
    }
    return appendNode(expression: expression, location: expression.location, parent: parent)
  }

  func node(for expression: Expression) -> Int? {
    siteNodes[ObjectIdentifier(expression)]
  }

  func add(primary: Int = 0, secondary: Int = 0, to node: Int) {
    guard nodes.indices.contains(node) else { return }
    nodes[node].primary += primary
    nodes[node].secondary += secondary
  }

  func count(_ expression: Expression, secondary: Int = 0) {
    guard let node = node(for: expression) else { return }
    nodes[node].primary += 1
    nodes[node].secondary += secondary
  }

  func charge(_ expression: Expression, secondary: Int) {
    guard countsCost else { return }
    guard let node = node(for: expression) else { return }
    nodes[node].secondary += secondary
  }

  func setUnchanged(_ node: Int, _ value: Bool = true) {
    guard nodes.indices.contains(node) else { return }
    nodes[node].isUnchanged = value
  }

  func setPrimed(_ node: Int, _ value: Bool = true) {
    guard nodes.indices.contains(node) else { return }
    nodes[node].isPrimed = value
  }

  // MARK: - Expression subtree walk

  func buildSubtree(for root: Expression, under parent: Int, expanding: Set<ObjectIdentifier> = []) {
    walk(root, under: parent, expanding: expanding)
  }

  private func isLiteral(_ expression: Expression) -> Bool {
    switch expression.operation {
    case .numeral, .decimal, .string, .operatorArgument, .at, .prime:
      return true
    default:
      return false
    }
  }

  private func containsPrime(_ expression: Expression) -> Bool {
    if expression.operation == .prime { return true }
    if expression.operation == .apply, let symbol = expression.symbol,
      let definition = symbol.definition, definition.builtin == nil
    {
      return false
    }
    return expression.arguments.contains(where: containsPrime)
      || expression.bounds.contains { $0.domain.map(containsPrime) ?? false }
  }

  private func walk(
    _ expression: Expression, under parent: Int, expanding: Set<ObjectIdentifier>
  ) {
    if isLiteral(expression) { return }
    switch expression.operation {
    case .label:
      walk(expression.arguments[0], under: parent, expanding: expanding)
      return
    case .boundedExists, .boundedForall, .boundedChoose:
      walk(expression.arguments[0], under: parent, expanding: expanding)
      for bound in expression.bounds {
        if let domain = bound.domain {
          walk(domain, under: parent, expanding: expanding)
        }
      }
      return
    default:
      break
    }
    let node = addChild(expression, under: parent)
    if expression.operation == .unchanged { nodes[node].isUnchanged = true }
    switch expression.operation {
    case .and, .or, .conjunctionList, .disjunctionList: break
    default:
      if containsPrime(expression) { nodes[node].isPrimed = true }
    }
    switch expression.operation {
    case .apply:
      let identity = expression.symbol.map { ObjectIdentifier($0) }
      if let symbol = expression.symbol, symbol.kind == .definition,
        let definition = symbol.definition, definition.builtin == nil,
        let identity, !expanding.contains(identity)
      {
        var next = expanding
        next.insert(identity)
        walk(definition.body, under: node, expanding: next)
      }
      for argument in expression.arguments {
        walk(argument, under: node, expanding: expanding)
      }
    case .boundedExists, .boundedForall, .boundedChoose:
      break
    case .setFilter, .setMap:
      walk(expression.arguments[0], under: node, expanding: expanding)
      for bound in expression.bounds {
        if let domain = bound.domain { walk(domain, under: node, expanding: expanding) }
      }
    case .ifThenElse:
      for argument in expression.arguments { walk(argument, under: node, expanding: expanding) }
    case .caseOf:
      for argument in expression.arguments { walk(argument, under: node, expanding: expanding) }
      if let other = expression.other { walk(other, under: node, expanding: expanding) }
    case .except:
      for argument in expression.arguments { walk(argument, under: node, expanding: expanding) }
      for update in expression.updates {
        for key in update.path { walk(key, under: node, expanding: expanding) }
        walk(update.value, under: node, expanding: expanding)
      }
    default:
      for argument in expression.arguments { walk(argument, under: node, expanding: expanding) }
      if let other = expression.other { walk(other, under: node, expanding: expanding) }
    }
  }

  // MARK: - Report

  func report(
    variables: [CoverageVariable] = [],
    version: CoverageVersion = .current
  ) -> CoverageReport {
    CoverageReport(
      variables: variables,
      relations: reportedRelations().map { relation in
        let counts = relationCounts(relation)
        return CoverageRelationReport(
          kind: relation.kind,
          label: relation.label,
          distinct: counts.distinct,
          generated: counts.generated,
          expressions: reportExpressions(for: relation.node, version: version))
      })
  }

  private func relationCounts(_ relation: Relation) -> (distinct: Int, generated: Int) {
    let primary = nodes[relation.node].primary
    let secondary = nodes[relation.node].secondary
    switch relation.kind {
    case .initial:
      return (primary, primary + secondary)
    case .next:
      return (secondary, primary)
    case .constraint:
      return (secondary, primary + secondary)
    case .invariant, .implied:
      return (0, 0)
    }
  }

  private func reportedRelations() -> [Relation] {
    var result: [Relation] = []
    for kind in CoverageKind.reportOrder {
      let matching = relations.filter { $0.kind == kind }
      if kind != .next {
        result.append(contentsOf: matching)
        continue
      }
      let sorted = matching.enumerated().sorted { left, right in
        let comparison = compareActions(left.element, right.element)
        if comparison != 0 { return comparison < 0 }
        return left.offset < right.offset
      }
      var duplicate = false
      for (index, item) in sorted.enumerated() {
        if index > 0 && compareActions(sorted[index - 1].element, item.element) == 0 {
          duplicate = true
        } else {
          duplicate = false
        }
        if !duplicate { result.append(item.element) }
      }
    }
    return result
  }

  private func compareActions(_ left: Relation, _ right: Relation) -> Int {
    let predicate = compareLocations(
      left.predicateLocation ?? left.expression.location,
      right.predicateLocation ?? right.expression.location)
    if predicate != 0 { return predicate }
    return compareLocations(left.expression.location, right.expression.location)
  }

  private func compareLocations(_ left: Location?, _ right: Location?) -> Int {
    switch (left, right) {
    case (nil, nil): return 0
    case (nil, _): return -1
    case (_, nil): return 1
    case let (left?, right?):
      if left.module != right.module { return left.module < right.module ? -1 : 1 }
      if left.beginLine != right.beginLine { return left.beginLine < right.beginLine ? -1 : 1 }
      if left.beginColumn != right.beginColumn {
        return left.beginColumn < right.beginColumn ? -1 : 1
      }
      if left.endLine != right.endLine { return left.endLine < right.endLine ? -1 : 1 }
      if left.endColumn != right.endColumn {
        return left.endColumn < right.endColumn ? -1 : 1
      }
      return 0
    }
  }

  // MARK: - Expression reporting (tla-ts getExpressions)

  private func isNodePrimed(_ node: Int) -> Bool {
    nodes[node].isPrimed || nodes[node].isUnchanged
  }

  private func getChildGroups(_ group: [Int]) -> [[Int]] {
    var groups: [[Int]] = []
    for node in group {
      for child in nodes[node].children { groups.append([child]) }
    }
    return groups
  }

  private func getOwn(_ group: [Int], version: CoverageVersion) -> Pair {
    var primary = 0
    var secondary = 0
    for node in group {
      primary += nodes[node].primary
      secondary += nodes[node].secondary
    }
    return Pair(primary: primary, secondary: version == .v174 ? 0 : secondary)
  }

  private func getCost(_ group: [Int]) -> Int {
    group.reduce(0) { $0 + nodes[$1].secondary }
  }

  private func addPair(_ pairs: inout [Pair], _ pair: Pair) {
    if !pairs.contains(pair) { pairs.append(pair) }
  }

  private func javaHashMapCapacity(_ size: Int) -> Int {
    var capacity = 16
    while size > capacity * 3 / 4 { capacity *= 2 }
    return capacity
  }

  private func javaHashMapBucket(_ hash: Int32, _ capacity: Int) -> Int {
    let unsigned = UInt32(bitPattern: hash)
    return Int((unsigned ^ (unsigned >> 16)) & UInt32(capacity - 1))
  }

  private func hashFor(_ pair: Pair, version: CoverageVersion) -> Int32 {
    if version == .v174 {
      let value = UInt64(bitPattern: Int64(pair.primary))
      let folded = value ^ (value >> 32)
      return Int32(truncatingIfNeeded: folded)
    }
    let left = Int32(truncatingIfNeeded: pair.primary)
    let right = Int32(truncatingIfNeeded: pair.secondary)
    return Int32(truncatingIfNeeded: 31 &* (31 &+ left)) &+ right
  }

  private func getFirstPair(_ pairs: [Pair], version: CoverageVersion) -> Pair {
    let capacity = javaHashMapCapacity(pairs.count)
    var first = pairs[0]
    var firstBucket = javaHashMapBucket(hashFor(first, version: version), capacity)
    for pair in pairs.dropFirst() {
      let bucket = javaHashMapBucket(hashFor(pair, version: version), capacity)
      if bucket < firstBucket {
        first = pair
        firstBucket = bucket
      }
    }
    return first
  }

  private func reportExpressions(
    for root: Int, version: CoverageVersion
  ) -> [CoverageExpression] {
    var expressions: [CoverageExpression] = []
    var subtrees: [Int: [Pair]] = [:]

    func add(_ group: [Int], _ depth: Int, _ count: Int, _ cost: Int) {
      let location = group.first.flatMap { nodes[$0].location }?.description ?? "Unknown location"
      expressions.append(
        CoverageExpression(location: location, depth: depth, count: count, cost: cost))
    }

    func addSelf(_ group: [Int], _ depth: Int, _ own: Pair) {
      add(
        group, depth, own.primary,
        version == .v174 ? getCost(group) : own.secondary)
    }

    func collect(_ group: [Int]) -> [Pair] {
      var pairs: [Pair] = []
      let own = getOwn(group, version: version)
      if own.primary > 0 || own.secondary > 0 || isNodePrimed(group[0]) {
        addPair(&pairs, own)
      }
      for child in getChildGroups(group) {
        for pair in collect(child) { addPair(&pairs, pair) }
      }
      subtrees[group[0]] = pairs
      return pairs
    }

    func printGroup(_ group: [Int], _ depth: Int) {
      let children = getChildGroups(group)
      var collected: [Pair] = []
      for child in children {
        let pairs: [Pair]
        if let known = subtrees[child[0]] {
          pairs = known
        } else {
          pairs = collect(child)
        }
        for pair in pairs { addPair(&collected, pair) }
      }
      let own = getOwn(group, version: version)
      let isPrimed = isNodePrimed(group[0])
      func printChildren(_ level: Int) {
        for child in children { printGroup(child, level) }
      }
      if nodes[group[0]].isUnchanged {
        let changed = collected.filter { $0.primary != 0 || $0.secondary != 0 }
        if changed.isEmpty {
          addSelf(group, depth, own)
        } else {
          add(
            group, depth, max(own.primary, getFirstPair(changed, version: version).primary), 0)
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

    for child in getChildGroups([root]) {
      _ = collect(child)
      printGroup(child, 0)
    }
    return expressions
  }
}

/// A live coverage run: the counter tree plus the variable registers.
final class Coverage {
  let tree = CoverageCounterTree()
  let variables: CoverageVariables
  let moduleVariables: [Symbol]

  init(module: Module) {
    moduleVariables = module.variables
    let labels = module.variables.map { variable in
      "\(variable.name) \(variable.location.description)"
    }
    variables = CoverageVariables(labels: labels)
  }

  func addRelation(
    kind: CoverageKind, label: String, expression: Expression,
    predicateLocation: Location? = nil
  ) -> Int {
    let node = tree.addRelation(
      kind: kind, label: label, expression: expression, predicateLocation: predicateLocation)
    tree.buildSubtree(for: expression, under: node)
    return node
  }

  func count(_ expression: Expression) {
    tree.count(expression)
  }

  func charge(_ expression: Expression, _ cost: Int) {
    tree.charge(expression, secondary: cost)
  }

  func actionCounts(kind: CoverageKind, expression: Expression) -> [(String, Int)]? {
    guard let node = tree.relationNode(kind: kind, expression: expression) else { return nil }
    let counts = tree.nodes[node]
    if kind == .initial {
      return [("generated", counts.primary + counts.secondary), ("distinct", counts.primary)]
    }
    if kind == .next {
      return [("generated", counts.primary), ("distinct", counts.secondary)]
    }
    let child = counts.children.first
    return [("count", child.map { tree.nodes[$0].primary } ?? counts.primary)]
  }

  func report(variableOrder: [Int]? = nil) -> CoverageReport {
    let order = variableOrder ?? Array(moduleVariables.indices)
    let variableReports = order.map { index in
      CoverageVariable(
        label: index < variables.labels.count ? variables.labels[index] : "Unknown location",
        distinct: variables.distinct(for: index))
    }
    return tree.report(variables: variableReports)
  }
}

private func coverageDefinitionHead(_ definition: OperatorDefinition) -> Location? {
  let location = definition.location
  guard location.beginLine > 0 else { return nil }
  return Location(
    module: location.module, beginLine: location.beginLine,
    beginColumn: location.beginColumn, endLine: location.beginLine,
    endColumn: location.beginColumn + max(definition.name.count, 1) - 1)
}

private func coverageRelationLabel(_ name: String, _ definition: OperatorDefinition?) -> String {
  if let definition {
    let head = coverageDefinitionHead(definition) ?? definition.location
    return "\(definition.name) \(head.description)"
  }
  return name
}

private func coverageActionLabel(
  _ name: String, _ definition: OperatorDefinition?, _ expression: Expression
) -> String {
  guard let definition else { return "Action \(expression.location.description)" }
  let head = coverageDefinitionHead(definition) ?? definition.location
  let body = definition.body.location
  if expression.location != body {
    let location = expression.location
    return "\(definition.name) \(head.description) (\(location.beginLine) \(location.beginColumn) \(location.endLine) \(location.endColumn))"
  }
  return "\(definition.name) \(head.description)"
}

func registerCoverageRelations(
  _ specification: Specification, _ coverage: Coverage
) -> [CoverageKind: [ObjectIdentifier: Int]] {
  var nodes: [CoverageKind: [ObjectIdentifier: Int]] = [:]
  func add(
    _ kind: CoverageKind, _ label: String, _ expression: Expression,
    definition: OperatorDefinition? = nil, predicate: Location? = nil
  ) {
    let node = coverage.addRelation(
      kind: kind, label: label, expression: expression, predicateLocation: predicate)
    nodes[kind, default: [:]][ObjectIdentifier(expression)] = node
  }
  for action in specification.initial {
    add(
      .initial,
      coverageActionLabel(
        action.definition?.name ?? "Init", action.definition, action.expression),
      action.expression, definition: action.definition)
  }
  for action in specification.actions {
    add(
      .next,
      coverageActionLabel(
        action.definition?.name ?? "Next", action.definition, action.expression),
      action.expression, definition: action.definition)
  }
  func propertyLabel(_ name: String, _ action: Action) -> String {
    if let definition = action.definition {
      return coverageRelationLabel(name, definition)
    }
    return "Action \(action.expression.location.description)"
  }
  for (name, action) in specification.invariants {
    add(.invariant, propertyLabel(name, action), action.expression)
  }
  for (name, action) in specification.impliedInitials {
    add(.implied, propertyLabel(name, action), action.expression)
  }
  for (name, action) in specification.impliedActions {
    add(.implied, propertyLabel(name, action), action.expression)
  }
  for definition in specification.actionConstraints {
    add(
      .constraint,
      coverageRelationLabel(definition.name, definition), definition.body,
      definition: definition)
  }
  for definition in specification.constraints {
    add(
      .constraint,
      coverageRelationLabel(definition.name, definition), definition.body,
      definition: definition)
  }
  return nodes
}
