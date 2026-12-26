import Foundation

private func semanticNode(for expr: ExprNode) -> SemanticNode {
  .levelNode(.expr(.expr(expr)))
}

private func semanticNode(for node: OpApplNode) -> SemanticNode {
  .levelNode(.expr(.expr(.opAppl(node))))
}

private func semanticNode(for operand: ExprOrOpArgNode) -> SemanticNode {
  .levelNode(.expr(operand))
}

private func identity(of node: ExprNode) -> ObjectIdentifier {
  switch node {
  case .opAppl(let node): return ObjectIdentifier(node)
  case .numeral(let node): return ObjectIdentifier(node)
  case .string(let node): return ObjectIdentifier(node)
  case .decimal(let node): return ObjectIdentifier(node)
  case .letIn(let node): return ObjectIdentifier(node)
  case .label(let node): return ObjectIdentifier(node)
  case .at(let node): return ObjectIdentifier(node)
  case .substIn(let node): return ObjectIdentifier(node)
  }
}

private func identity(of node: ExprOrOpArgNode) -> ObjectIdentifier {
  switch node {
  case .expr(let node): return identity(of: node)
  case .opArg(let node): return ObjectIdentifier(node)
  }
}

private func identity(of node: SemanticNode) -> ObjectIdentifier {
  switch node {
  case .symbol(let symbol): return symbol.objectIdentifier
  case .levelNode(let node):
    switch node {
    case .expr(let node): return identity(of: node)
    case .assumeProve(let node): return ObjectIdentifier(node)
    case .newSymb(let node): return ObjectIdentifier(node)
    }
  case .topLevel(let node):
    switch node {
    case .instance(let node): return ObjectIdentifier(node)
    case .assume(let node): return ObjectIdentifier(node)
    case .theorem(let node): return ObjectIdentifier(node)
    case .useOrHide(let node): return ObjectIdentifier(node)
    }
  case .proofPart(let node):
    switch node {
    case .proof(let proof):
      switch proof {
      case .leafProof(let node): return ObjectIdentifier(node)
      case .nonLeafProof(let node): return ObjectIdentifier(node)
      }
    case .defStep(let node): return ObjectIdentifier(node)
    }
  }
}

private func getNodeChildren(_ node: SemanticNode) -> [SemanticNode?] {
  switch node {
  case .levelNode(.expr(.expr(.opAppl(let node)))):
    return node.ranges.map { semanticNode(for: $0) }
      + node.operands.map { $0.map { semanticNode(for: $0) } }
  case .symbol(.opDef(let node)):
    return [node.body.map { semanticNode(for: $0) }]
  case .symbol(.thmOrAssumpDef(let node)):
    return [.levelNode(node.body)]
  case .levelNode(.expr(.expr(.label(let node)))):
    return [.levelNode(node.body)]
  case .levelNode(.expr(.expr(.letIn(let node)))):
    var children: [SemanticNode?] = []
    for definition in node.opDefs {
      switch definition {
      case .opDef(let opDef): children.append(.symbol(.opDef(opDef)))
      case .thmOrAssumpDef(let thm): children.append(.symbol(.thmOrAssumpDef(thm)))
      }
    }
    for instance in node.instances { children.append(.topLevel(.instance(instance))) }
    children.append(semanticNode(for: node.body))
    return children
  case .levelNode(.expr(.expr(.substIn(let node)))):
    return [.levelNode(node.body)] + node.substs.map { .levelNode(.expr($0.expr)) }
  case .topLevel(.instance(let node)):
    return node.substs.map { .levelNode(.expr($0.expr)) }
  case .levelNode(.assumeProve(let node)):
    return node.assumptions.map { .levelNode($0) } + [semanticNode(for: node.goal)]
  case .levelNode(.newSymb(let node)):
    return [node.set.map { semanticNode(for: $0) }]
  default:
    return []
  }
}

private let SET_OPERATORS: [String: String] = [
  "Integers": "Int",
  "Naturals": "Nat",
  "Reals": "Reals",
]

private func isBuiltFromDeclarations(_ node: SemanticNode?) -> Bool {
  var visited = Set<ObjectIdentifier>()
  func visit(_ current: SemanticNode?) -> Bool {
    guard let current = current else { return false }
    let id = identity(of: current)
    if visited.contains(id) { return false }
    visited.insert(id)
    if case .levelNode(.expr(.expr(.opAppl(let node)))) = current {
      let operatorSymbol = node.operator
      switch operatorSymbol {
      case .opDecl, .formalParam:
        return true
      case .opDef(let definition):
        if definition.name == "BOOLEAN" { return true }
        if let moduleName = definition.module?.name,
          SET_OPERATORS[moduleName] == definition.name
        {
          return true
        }
        if visit(.symbol(.opDef(definition))) { return true }
      default:
        break
      }
    }
    return getNodeChildren(current).contains(where: visit)
  }
  return visit(node)
}

private func getFieldPairs(_ record: OpApplNode) -> [OpApplNode] {
  record.operands.compactMap { operand in
    if case .expr(.opAppl(let pair)) = operand { return pair }
    return nil
  }
}

private func getFieldName(_ pair: OpApplNode) -> StringNode? {
  guard let name = pair.operands.first ?? nil else { return nil }
  if case .expr(.string(let string)) = name { return string }
  return nil
}

private func compareUTF16(_ left: String, _ right: String) -> Bool {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  for (a, b) in zip(leftUnits, rightUnits) where a != b { return a < b }
  return leftUnits.count < rightUnits.count
}

private func sanyJsonString(_ value: String) -> String {
  var result = "\""
  for scalar in value.unicodeScalars {
    switch scalar {
    case "\"": result += "\\\""
    case "\\": result += "\\\\"
    case "\u{08}": result += "\\b"
    case "\u{0C}": result += "\\f"
    case "\n": result += "\\n"
    case "\r": result += "\\r"
    case "\t": result += "\\t"
    default:
      if scalar.value < 0x20 {
        result += String(format: "\\u%04x", scalar.value)
      } else {
        result.unicodeScalars.append(scalar)
      }
    }
  }
  return result + "\""
}

private func getDomain(_ record: OpApplNode) -> String {
  let originalNames = getFieldPairs(record).map { getFieldName($0)?.value }
  let defined = originalNames.compactMap { $0 }.sorted(by: compareUTF16)
  let undefinedCount = originalNames.filter { $0 == nil }.count
  let names = defined.map { Optional($0) } + Array(repeating: nil, count: undefinedCount)
  var items = ["\(record.operands.count)"]
  for name in names {
    items.append(name.map(jsonString) ?? "null")
  }
  return "[" + items.joined(separator: ",") + "]"
}

private func getExtendedModules(_ module: ModuleNode) -> [ModuleNode] {
  var found = Set<ObjectIdentifier>()
  var result: [ModuleNode] = []
  func visit(_ module: ModuleNode) {
    for extendee in module.extendees {
      let id = ObjectIdentifier(extendee)
      if found.contains(id) { continue }
      found.insert(id)
      result.append(extendee)
      visit(extendee)
    }
  }
  visit(module)
  return result
}

private func symbolLocation(_ symbol: SymbolNode) -> SanyLocation? {
  switch symbol {
  case .formalParam(let node): return node.location
  case .opDecl(let node): return node.location
  case .opDef(let node): return node.location
  case .thmOrAssumpDef(let node): return node.location
  case .module(let node): return node.location
  }
}

func lintSanyModule(_ module: ModuleNode) -> [SanyMessage] {
  struct Linted {
    var domain: String
    var warnings: [SanyMessage]
  }
  let linted: [Linted] = module.records.map { record in
    var warnings: [SanyMessage] = []
    for pair in getFieldPairs(record) {
      guard let name = getFieldName(pair) else { continue }
      guard let symbol = getContextSymbol(module.context, name.value) else { continue }
      let symbolLocation = symbolLocation(symbol).map { SanyMessageLocation.location($0) } ?? .unknown
      warnings.append(
        SanyMessage(
          location: .location(name.location),
          text:
            "The field name \"\(name.value)\" in the record constructor is identical to the existing definition or declaration\nnamed \(name.value), located at \(formatSanyLocation(symbolLocation)).\nThe field in the record will not take the value of the \(name.value) definition or declaration.\nIn TLA+, field names in records are strings, regardless of any similarly named declarations or definitions.\nTherefore, DOMAIN [\(name.value) |-> ...] = {\"\(name.value)\"} holds true.",
          isWarning: true,
          code: nil))
    }
    return Linted(domain: getDomain(record), warnings: warnings)
  }
  var warnedDomains = Set<String>()
  for item in linted where !item.warnings.isEmpty { warnedDomains.insert(item.domain) }
  var exemptDomains = Set<String>()
  let records =
    getExtendedModules(module).flatMap { $0.records } + module.records
  for record in records {
    let domain = getDomain(record)
    if warnedDomains.contains(domain) && !exemptDomains.contains(domain)
      && getFieldPairs(record).contains(where: {
        isBuiltFromDeclarations(semanticNode(for: $0))
      })
    {
      exemptDomains.insert(domain)
    }
  }
  return linted.flatMap { item in exemptDomains.contains(item.domain) ? [] : item.warnings }
}

// MARK: - Whole-module lint check over the syntax tree

struct SanyLintSource {
  var module: SyntaxModule
  var extendees: [String]
  var instancees: [String]
}

private final class LintEntry {
  let module: SyntaxModule
  let dependencies: [String]
  let imports: [String]
  let names: [String]

  init(module: SyntaxModule, dependencies: [String], imports: [String], names: [String]) {
    self.module = module
    self.dependencies = dependencies
    self.imports = imports
    self.names = names
  }
}

private func getSymbolNames(_ module: SyntaxModule) -> [String] {
  var names: [String] = []
  names.append(contentsOf: module.constants.map(\.name))
  names.append(contentsOf: module.variables.map(\.name))
  names.append(contentsOf: module.definitions.map(\.name))
  names.append(contentsOf: module.instances.compactMap(\.name))
  names.append(contentsOf: module.assumptions.compactMap(\.name))
  names.append(contentsOf: module.theorems.compactMap(\.name))
  names.append(contentsOf: getRecursiveNames(module))
  for inner in module.modules {
    names.append(inner.name)
    names.append(contentsOf: getSymbolNames(inner))
  }
  return names
}

private func getRecordFields(_ module: SyntaxModule) -> [String] {
  module.recordFields + module.modules.flatMap(getRecordFields)
}

private struct LintModuleSyntax {
  var records: [SyntaxExpression]
  var definitions: [SyntaxDefinition]
  var names: [String]
}

private func getRecordDomain(_ record: SyntaxExpression) -> String {
  let names = record.fields.map(\.name).sorted(by: compareUTF16)
  var items = ["\(record.fields.count)"]
  for name in names { items.append(sanyJsonString(name)) }
  return "[" + items.joined(separator: ",") + "]"
}

private final class LintProofCollector {
  var records: [SyntaxExpression] = []
  var definitions: [SyntaxDefinition] = []
  var names: [String] = []
  private var visited = Set<ObjectIdentifier>()

  func add(unit: SyntaxModuleUnit) {
    if unit.kind == .theorem, let theorem = unit.theorem { visit(theorem) }
    if unit.kind == .use, let use = unit.use { visit(use) }
  }

  private func markVisited(_ object: AnyObject) -> Bool {
    visited.insert(ObjectIdentifier(object)).inserted
  }

  private func visit(_ theorem: SyntaxTheorem) {
    guard markVisited(theorem) else { return }
    switch theorem.statement {
    case .expression(let expression): visit(expression)
    case .assumeProve(let assumeProve): visit(assumeProve)
    }
    if let proof = theorem.proof { visit(proof) }
  }

  private func visit(_ use: SyntaxUseOrHide) {
    guard markVisited(use) else { return }
    for fact in use.facts { visit(fact) }
    for def in use.defs { visit(def) }
  }

  private func visit(_ fact: SyntaxFact) {
    if case .expression(let expression) = fact { visit(expression) }
  }

  private func visit(_ assumeProve: SyntaxAssumeProve) {
    guard markVisited(assumeProve) else { return }
    for item in assumeProve.assumptions {
      switch item {
      case .expression(let expression): visit(expression)
      case .newSymbol(let symbol): visit(symbol)
      case .assumeProve(let inner): visit(inner)
      }
    }
    visit(assumeProve.conclusion)
  }

  private func visit(_ symbol: SyntaxNewSymbol) {
    guard markVisited(symbol) else { return }
    if let set = symbol.set { visit(set) }
  }

  private func visit(_ proof: SyntaxProof) {
    guard markVisited(proof) else { return }
    for fact in proof.facts { visit(fact) }
    for def in proof.defs { visit(def) }
    for step in proof.steps { visit(step) }
  }

  private func visit(_ step: SyntaxProofStep) {
    guard markVisited(step) else { return }
    visit(step.body)
    if let proof = step.proof { visit(proof) }
  }

  private func visit(_ body: SyntaxStepBody) {
    guard markVisited(body) else { return }
    if let useOrHide = body.useOrHide { visit(useOrHide) }
    if let instance = body.instance { visit(instance) }
    for definition in body.definitions {
      switch definition {
      case .definition(let def): visit(def)
      case .instance(let instance): visit(instance)
      }
    }
    if let expression = body.expression { visit(expression) }
    for bound in body.bounds { visit(bound.set) }
    for expression in body.expressions { visit(expression) }
    if let body = body.body { visit(body) }
    if let statement = body.statement { visit(statement) }
  }

  private func visit(_ statement: SyntaxAssertStatement) {
    switch statement {
    case .expression(let expression): visit(expression)
    case .assumeProve(let assumeProve): visit(assumeProve)
    }
  }

  private func visit(_ instance: SyntaxInstance) {
    guard markVisited(instance) else { return }
    if let name = instance.name { names.append(name) }
    for substitution in instance.substitutions { visit(substitution.expression) }
  }

  private func visit(_ definition: SyntaxDefinition) {
    guard markVisited(definition) else { return }
    definitions.append(definition)
    names.append(definition.name)
    if let statement = definition.statement { visit(statement) }
    for expression in getDefinitionExpressions(definition) { visit(expression) }
  }

  private func visit(_ expression: SyntaxExpression) {
    guard markVisited(expression) else { return }
    if expression.kind == .record || expression.kind == .recordSet {
      records.append(expression)
    }
    if expression.kind == .letIn {
      for definition in expression.definitions { visit(definition) }
      for instance in expression.instances ?? [] { visit(instance) }
    }
    if let definition = expression.definition { visit(definition) }
    for child in getChildren(expression) { visit(child) }
  }
}

private func getModuleSyntax(_ module: SyntaxModule) -> LintModuleSyntax {
  var records: [SyntaxExpression] = []
  var definitions: [SyntaxDefinition] = []
  var names: [String] = []
  var pending: [SyntaxExpression] = []
  func addInstances(_ instances: [SyntaxInstance]) {
    for instance in instances {
      if let name = instance.name { names.append(name) }
      for substitution in instance.substitutions { pending.append(substitution.expression) }
    }
  }
  func addDefinitions(_ added: [SyntaxDefinition]) {
    for definition in added {
      definitions.append(definition)
      names.append(definition.name)
      pending.append(contentsOf: getDefinitionExpressions(definition))
    }
  }
  var proofObjects: [SyntaxModuleUnit] = []
  for unit in module.units {
    switch unit.kind {
    case .definition:
      if let definition = unit.definition { addDefinitions([definition]) }
    case .instance:
      if let instance = unit.instance { addInstances([instance]) }
    case .assumption:
      if let assumption = unit.assumption { pending.append(assumption.expression) }
    case .theorem, .use:
      proofObjects.append(unit)
    default:
      break
    }
  }
  let proofCollector = LintProofCollector()
  for unit in proofObjects { proofCollector.add(unit: unit) }
  records.append(contentsOf: proofCollector.records)
  definitions.append(contentsOf: proofCollector.definitions)
  names.append(contentsOf: proofCollector.names)
  while let current = pending.popLast() {
    if current.kind == .record || current.kind == .recordSet { records.append(current) }
    if current.kind == .letIn {
      addDefinitions(current.definitions)
      addInstances(current.instances ?? [])
      if let body = current.body { pending.append(body) }
      continue
    }
    pending.append(contentsOf: getChildren(current))
  }
  return LintModuleSyntax(records: records, definitions: definitions, names: names)
}

private func isWordName(_ name: String) -> Bool {
  !name.isEmpty
    && name.unicodeScalars.allSatisfy { scalar in
      (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 65 && scalar.value <= 90)
        || (scalar.value >= 97 && scalar.value <= 122) || scalar.value == 95
    }
}

func isLintClean(_ sources: [SanyLintSource], _ lintedNames: Set<String>) -> Bool {
  let entries: [LintEntry] = sources.map { source in
    let imports =
      source.module.extends
      + source.module.instances.compactMap { $0.name == nil ? $0.module : nil }
    return LintEntry(
      module: source.module,
      dependencies: source.extendees + source.instancees,
      imports: imports,
      names: getSymbolNames(source.module))
  }
  var entriesByName: [String: LintEntry] = [:]
  for entry in entries { entriesByName[entry.module.name] = entry }
  func getClosure(_ entry: LintEntry, _ getNames: (LintEntry) -> [String]) -> [LintEntry] {
    var closure = [entry]
    var seen = Set<ObjectIdentifier>([ObjectIdentifier(entry)])
    var index = 0
    while index < closure.count {
      let current = closure[index]
      for name in getNames(current) {
        if let dependency = entriesByName[name],
          !seen.contains(ObjectIdentifier(dependency))
        {
          seen.insert(ObjectIdentifier(dependency))
          closure.append(dependency)
        }
      }
      index += 1
    }
    return closure
  }
  let builtinNames = BUILTIN_OPERATORS.map(\.name)
  return entries.allSatisfy { entry in
    if !lintedNames.contains(entry.module.name) { return true }
    let fields = getRecordFields(entry.module)
    if fields.isEmpty { return true }
    let closure = getClosure(entry) { $0.dependencies }
    var known = Set(builtinNames)
    for current in closure {
      for name in current.names { known.insert(name) }
    }
    if !fields.contains(where: { known.contains($0) }) { return true }
    let syntax = getModuleSyntax(entry.module)
    var warnedDomains = Set<String>()
    for record in syntax.records {
      if record.fields.contains(where: { known.contains($0.name) }) {
        warnedDomains.insert(getRecordDomain(record))
      }
    }
    if warnedDomains.isEmpty { return true }
    for name in syntax.names { known.insert(name) }
    let declared = Set(
      getClosure(entry) { $0.module.extends }.flatMap { current in
        (current.module.constants + current.module.variables).map(\.name)
      })
    let imported = getClosure(entry) { $0.imports }
    var definitions: [String: SyntaxDefinition?] = [:]
    let allDefinitions = imported.flatMap { $0.module.definitions } + syntax.definitions
    for definition in allDefinitions {
      let other = definitions[definition.name] ?? nil
      let had = definitions.keys.contains(definition.name)
      definitions[definition.name] = had && other !== definition ? nil : definition
    }
    var setOperators = Set<ObjectIdentifier>()
    for current in imported {
      for definition in current.module.definitions
      where SET_OPERATORS[current.module.name] == definition.name {
        setOperators.insert(ObjectIdentifier(definition))
      }
    }
    func isInnerBuiltFromDeclarations(_ expression: SyntaxExpression) -> Bool {
      var visited = Set<ObjectIdentifier>()
      var pending = [expression]
      while let current = pending.popLast() {
        if current.kind == .lambda || current.kind == .operatorReference
          || current.kind == .subexpression || current.kind == .selection
        {
          continue
        }
        if current.kind == .letIn {
          for definition in current.definitions { known.insert(definition.name) }
          for instance in current.instances ?? [] {
            if let name = instance.name { known.insert(name) }
          }
        }
        if current.kind == .identifier || current.kind == .apply {
          let name = (current.kind == .identifier ? current.name : current.operatorName) ?? ""
          if name == "BOOLEAN" || declared.contains(name) { return true }
          if !known.contains(name) && isWordName(name) { return true }
          if let definition = definitions[name] ?? nil {
            if setOperators.contains(ObjectIdentifier(definition)) { return true }
            if !visited.contains(ObjectIdentifier(definition)) {
              visited.insert(ObjectIdentifier(definition))
              pending.append(contentsOf: getDefinitionExpressions(definition))
            }
          }
        }
        pending.append(contentsOf: getChildren(current))
      }
      return false
    }
    return warnedDomains.allSatisfy { domain in
      syntax.records.contains { record in
        getRecordDomain(record) == domain
          && record.fields.contains { isInnerBuiltFromDeclarations($0.value) }
      }
    }
  }
}

