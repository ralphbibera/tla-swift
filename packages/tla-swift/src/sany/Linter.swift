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
