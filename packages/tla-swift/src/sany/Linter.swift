/// tla-ts src/sany/linter.ts, lines 21-334

func getNodeChildren(_ node: SemanticNode) -> [SemanticNode?] {
  switch node {
  case .opAppl(let application):
    return application.ranges.map { Optional($0.asSemanticNode) }
      + application.operands.map { $0?.asSemanticNode }
  case .opDef(let definition):
    return [definition.body?.asSemanticNode]
  case .thmOrAssumpDef(let definition):
    return [definition.body.asSemanticNode]
  case .label(let label):
    return [label.body.asSemanticNode]
  case .letIn(let letIn):
    return letIn.opDefs.map { Optional($0.asSemanticNode) }
      + letIn.instances.map { Optional(SemanticNode.instance($0)) }
      + [Optional(letIn.body.asSemanticNode)]
  case .substIn(let substIn), .apSubstIn(let substIn):
    return [Optional(substIn.body.asSemanticNode)]
      + substIn.substs.map { Optional($0.expr.asSemanticNode) }
  case .instance(let instance):
    return instance.substs.map { Optional($0.expr.asSemanticNode) }
  case .assumeProve(let assumeProve):
    return assumeProve.assumptions.map { Optional($0.asSemanticNode) }
      + [Optional(assumeProve.goal.asSemanticNode)]
  case .newSymb(let newSymb):
    return [newSymb.set?.asSemanticNode]
  default:
    return []
  }
}

private let setOperators: OrderedMap<String, String> = {
  let operators = OrderedMap<String, String>()
  operators.set("Integers", "Int")
  operators.set("Naturals", "Nat")
  // SANY compares the name of the definition with the module's, so no definition of Reals counts.
  operators.set("Reals", "Reals")
  return operators
}()

func isBuiltFromDeclarations(_ node: SemanticNode?) -> Bool {
  let visited = OrderedSet<ObjectIdentifier>()
  func visit(_ current: SemanticNode?) -> Bool {
    guard let current else { return false }
    let key = ObjectIdentifier(current.object)
    if visited.has(key) { return false }
    visited.add(key)
    if case .opAppl(let application) = current {
      let operatorSymbol = application.operator
      switch operatorSymbol {
      case .opDecl(_), .formalParam(_):
        return true
      case .opDef(let definition):
        if definition.name == "BOOLEAN" { return true }
        if let moduleName = definition.module?.name,
          setOperators.get(moduleName) == definition.name
        {
          return true
        }
        if visit(.opDef(definition)) { return true }
      default:
        break
      }
    }
    return getNodeChildren(current).contains(where: visit)
  }
  return visit(node)
}

func getFieldPairs(_ record: OpApplNode) -> [OpApplNode] {
  record.operands.compactMap { operand in
    guard let operand else { return nil }
    if case .opAppl(let application) = operand { return application }
    return nil
  }
}

func getFieldName(_ pair: OpApplNode) -> StringNode? {
  let name = getItem(pair.operands, 0) ?? nil
  guard let name, case .string(let string) = name else { return nil }
  return string
}

func getDomain(_ record: OpApplNode) -> String {
  let names: [String?] = getFieldPairs(record).map { getFieldName($0)?.value }
  let sorted =
    (try? ArraySort.sort(names) { left, right in
      switch (left, right) {
      case (nil, nil): return 0
      case (nil, _): return 1
      case (_, nil): return -1
      case (let left?, let right?):
        let leftUnits = Array(left.utf16)
        let rightUnits = Array(right.utf16)
        if leftUnits == rightUnits { return 0 }
        return leftUnits.lexicographicallyPrecedes(rightUnits) ? -1 : 1
      }
    }) ?? names
  var parts: [String] = []
  let count = String(record.operands.count)
  parts.append("\(count.utf16.count):\(count)")
  for name in sorted {
    if let name {
      parts.append("\(name.utf16.count):\(name)")
    } else {
      parts.append("-")
    }
  }
  return parts.joined(separator: ",")
}

func getExtendedModules(
  _ module: ModuleNode,
  _ found: OrderedMap<ObjectIdentifier, ModuleNode> = OrderedMap()
) -> OrderedMap<ObjectIdentifier, ModuleNode> {
  for extendee in module.extendees {
    let key = ObjectIdentifier(extendee)
    if found.has(key) { continue }
    found.set(key, extendee)
    _ = getExtendedModules(extendee, found)
  }
  return found
}

func lintSanyModule(_ module: ModuleNode) -> [SanyMessage] {
  let linted: [(domain: String, warnings: [SanyMessage])] = module.records.map { record in
    let domain = getDomain(record)
    let warnings = getFieldPairs(record).flatMap { pair -> [SanyMessage] in
      let name = getFieldName(pair)
      let symbol = name.flatMap { getContextSymbol(module.context, $0.value) }
      guard let name, let symbol else { return [] }
      return [
        SanyMessage(
          location: .location(name.location),
          text:
            "The field name \"\(name.value)\" in the record constructor is identical to the existing definition or declaration\nnamed \(name.value), located at \(formatSanyLocation(symbol.location.map { .location($0) })).\nThe field in the record will not take the value of the \(name.value) definition or declaration.\nIn TLA+, field names in records are strings, regardless of any similarly named declarations or definitions.\nTherefore, DOMAIN [\(name.value) |-> ...] = {\"\(name.value)\"} holds true.",
          isWarning: true
        )
      ]
    }
    return (domain: domain, warnings: warnings)
  }
  let warnedDomains = OrderedSet<String>(
    linted.flatMap { item in item.warnings.count > 0 ? [item.domain] : [] }
  )
  let exemptDomains = OrderedSet<String>()
  let extendedRecords = getExtendedModules(module).entries.flatMap { $0.value.records }
  for record in extendedRecords + module.records {
    let domain = getDomain(record)
    if warnedDomains.has(domain) && !exemptDomains.has(domain)
      && getFieldPairs(record).contains(where: { isBuiltFromDeclarations(.opAppl($0)) })
    {
      exemptDomains.add(domain)
    }
  }
  return linted.flatMap { item in exemptDomains.has(item.domain) ? [] : item.warnings }
}

func getSymbolNames(_ module: Module) -> [String] {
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

func getRecordFields(_ module: Module) -> [String] {
  module.recordFields + module.modules.flatMap { getRecordFields($0) }
}

func getModuleSyntax(_ module: Module) -> (
  records: [Expression], definitions: [Definition], names: [String]
) {
  var records: [Expression] = []
  var definitions: [Definition] = []
  var names: [String] = []
  var pending: [Expression] = []
  func addInstances(_ instances: [Instance]) {
    for instance in instances {
      if let name = instance.name { names.append(name) }
      for substitution in instance.substitutions {
        pending.append(substitution.expression)
      }
    }
  }
  func addDefinitions(_ added: [Definition]) {
    for definition in added {
      definitions.append(definition)
      names.append(definition.name)
      pending.append(contentsOf: getDefinitionExpressions(definition))
    }
  }
  var proofObjects: [ModuleUnit] = []
  for unit in module.units {
    if unit.kind == .definition { addDefinitions([unit.definition!]) }
    if unit.kind == .instance { addInstances([unit.instance!]) }
    if unit.kind == .assumption { pending.append(unit.assumption!.expression) }
    if unit.kind == .theorem || unit.kind == .use { proofObjects.append(unit) }
  }
  let visited = OrderedSet<ObjectIdentifier>()
  func walkExpression(_ expression: Expression) {
    let key = ObjectIdentifier(expression)
    if visited.has(key) { return }
    visited.add(key)
    if expression.kind == .record || expression.kind == .recordSet {
      records.append(expression)
    }
    for child in getChildren(expression) { walkExpression(child) }
    if expression.kind == .letIn {
      for definition in expression.definitions { walkDefinition(definition) }
      for instance in expression.instances ?? [] { walkInstance(instance) }
    }
  }
  func walkDefinition(_ definition: Definition) {
    let key = ObjectIdentifier(definition)
    if visited.has(key) { return }
    visited.add(key)
    definitions.append(definition)
    names.append(definition.name)
    walkExpression(definition.body)
    for bound in definition.bounds { walkExpression(bound.set) }
    if let statement = definition.statement { walkAssumeProve(statement) }
    if let standard = definition.standardDefinition { walkDefinition(standard) }
  }
  func walkInstance(_ instance: Instance) {
    let key = ObjectIdentifier(instance)
    if visited.has(key) { return }
    visited.add(key)
    if let name = instance.name { names.append(name) }
    for substitution in instance.substitutions {
      walkExpression(substitution.expression)
    }
  }
  func walkAssumeProve(_ assumeProve: AssumeProve) {
    let key = ObjectIdentifier(assumeProve)
    if visited.has(key) { return }
    visited.add(key)
    for item in assumeProve.assumptions {
      switch item {
      case .expression(let expression): walkExpression(expression)
      case .newSymbol(let newSymbol): walkNewSymbol(newSymbol)
      case .assumeProve(let nested): walkAssumeProve(nested)
      }
    }
    walkExpression(assumeProve.conclusion)
  }
  func walkNewSymbol(_ newSymbol: NewSymbol) {
    let key = ObjectIdentifier(newSymbol)
    if visited.has(key) { return }
    visited.add(key)
    if let set = newSymbol.set { walkExpression(set) }
  }
  func walkFact(_ fact: Fact) {
    switch fact {
    case .expression(let expression): walkExpression(expression)
    case .moduleFact: break
    }
  }
  func walkUseOrHide(_ use: UseOrHide) {
    let key = ObjectIdentifier(use)
    if visited.has(key) { return }
    visited.add(key)
    for fact in use.facts { walkFact(fact) }
    for fact in use.defs { walkFact(fact) }
  }
  func walkTheorem(_ theorem: Theorem) {
    let key = ObjectIdentifier(theorem)
    if visited.has(key) { return }
    visited.add(key)
    switch theorem.statement {
    case .expression(let expression): walkExpression(expression)
    case .assumeProve(let assumeProve): walkAssumeProve(assumeProve)
    }
    if let proof = theorem.proof { walkProof(proof) }
  }
  func walkProof(_ proof: Proof) {
    let key = ObjectIdentifier(proof)
    if visited.has(key) { return }
    visited.add(key)
    for fact in proof.facts { walkFact(fact) }
    for fact in proof.defs { walkFact(fact) }
    for step in proof.steps { walkProofStep(step) }
  }
  func walkProofStep(_ step: ProofStep) {
    let key = ObjectIdentifier(step)
    if visited.has(key) { return }
    visited.add(key)
    walkStepBody(step.body)
    if let proof = step.proof { walkProof(proof) }
  }
  func walkStepBody(_ body: StepBody) {
    let key = ObjectIdentifier(body)
    if visited.has(key) { return }
    visited.add(key)
    if let useOrHide = body.useOrHide { walkUseOrHide(useOrHide) }
    if let instance = body.instance { walkInstance(instance) }
    for item in body.definitions {
      switch item {
      case .definition(let definition): walkDefinition(definition)
      case .instance(let instance): walkInstance(instance)
      }
    }
    if let expression = body.expression { walkExpression(expression) }
    for bound in body.bounds { walkExpression(bound.set) }
    for expression in body.expressions { walkExpression(expression) }
    if let inner = body.body { walkExpression(inner) }
    if let statement = body.statement {
      switch statement {
      case .expression(let expression): walkExpression(expression)
      case .assumeProve(let assumeProve): walkAssumeProve(assumeProve)
      }
    }
  }
  func walkModule(_ module: Module) {
    let key = ObjectIdentifier(module)
    if visited.has(key) { return }
    visited.add(key)
    for inner in module.modules { walkModule(inner) }
    for definition in module.definitions { walkDefinition(definition) }
    for instance in module.instances { walkInstance(instance) }
    for assumption in module.assumptions { walkExpression(assumption.expression) }
    for theorem in module.theorems { walkTheorem(theorem) }
    for use in module.uses { walkUseOrHide(use) }
    for unit in module.units { walkModuleUnit(unit) }
  }
  func walkModuleUnit(_ unit: ModuleUnit) {
    let key = ObjectIdentifier(unit)
    if visited.has(key) { return }
    visited.add(key)
    if let definition = unit.definition { walkDefinition(definition) }
    if let instance = unit.instance { walkInstance(instance) }
    if let assumption = unit.assumption { walkExpression(assumption.expression) }
    if let theorem = unit.theorem { walkTheorem(theorem) }
    if let use = unit.use { walkUseOrHide(use) }
    if let inner = unit.module { walkModule(inner) }
  }
  while proofObjects.count > 0 {
    guard let current = proofObjects.popLast() else { continue }
    walkModuleUnit(current)
  }
  while pending.count > 0 {
    guard let current = pending.popLast() else { continue }
    if current.kind == .record || current.kind == .recordSet { records.append(current) }
    if current.kind == .letIn {
      addDefinitions(current.definitions)
      addInstances(current.instances ?? [])
      pending.append(current.body!)
      continue
    }
    pending.append(contentsOf: getChildren(current))
  }
  return (records: records, definitions: definitions, names: names)
}

func getRecordDomain(_ record: Expression) -> String {
  let names: [String?] = record.fields.map { Optional($0.name) }
  let sorted =
    (try? ArraySort.sort(names) { left, right in
      switch (left, right) {
      case (nil, nil): return 0
      case (nil, _): return 1
      case (_, nil): return -1
      case (let left?, let right?):
        let leftUnits = Array(left.utf16)
        let rightUnits = Array(right.utf16)
        if leftUnits == rightUnits { return 0 }
        return leftUnits.lexicographicallyPrecedes(rightUnits) ? -1 : 1
      }
    }) ?? names
  var parts: [String] = []
  let count = String(record.fields.count)
  parts.append("\(count.utf16.count):\(count)")
  for name in sorted {
    if let name {
      parts.append("\(name.utf16.count):\(name)")
    } else {
      parts.append("-")
    }
  }
  return parts.joined(separator: ",")
}

private final class LintEntry: Hashable {
  var module: Module
  var dependencies: [String]
  var imports: [String]
  var names: [String]

  init(module: Module, dependencies: [String], imports: [String], names: [String]) {
    self.module = module
    self.dependencies = dependencies
    self.imports = imports
    self.names = names
  }

  static func == (left: LintEntry, right: LintEntry) -> Bool { left === right }

  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

func isLintClean(_ sources: [ParsedSanySource], _ lintedNames: Set<String>) -> Bool {
  let entries: [LintEntry] = sources.map { parsedSource in
    LintEntry(
      module: parsedSource.module,
      dependencies: parsedSource.dependencies.extendees + parsedSource.dependencies.instancees,
      imports: parsedSource.module.extends
        + parsedSource.module.instances.flatMap { instance in
          instance.name == nil ? [instance.module] : []
        },
      names: getSymbolNames(parsedSource.module)
    )
  }
  let entriesByName: OrderedMap<String, LintEntry> = OrderedMap(
    entries.map { entry in (key: entry.module.name, value: entry) })
  func getClosure(_ entry: LintEntry, _ getNames: (LintEntry) -> [String]) -> [LintEntry] {
    let closure = OrderedSet<LintEntry>([entry])
    var index = 0
    while index < closure.items.count {
      let current = closure.items[index]
      index += 1
      for name in getNames(current) {
        let dependency = entriesByName.get(name)
        if dependency != nil { closure.add(dependency!) }
      }
    }
    return closure.items
  }
  let builtinNames = builtinOperators.map { $0.0 }
  return entries.allSatisfy { entry in
    if !lintedNames.contains(entry.module.name) { return true }
    let fields = getRecordFields(entry.module)
    if fields.count == 0 { return true }
    let closure = getClosure(entry, { current in current.dependencies })
    let known = OrderedSet<String>(builtinNames + closure.flatMap { $0.names })
    if !fields.contains(where: { known.has($0) }) { return true }
    let syntax = getModuleSyntax(entry.module)
    let warnedDomains = OrderedSet<String>(
      syntax.records.flatMap { record in
        record.fields.contains(where: { known.has($0.name) })
          ? [getRecordDomain(record)] : []
      }
    )
    if warnedDomains.size == 0 { return true }
    for name in syntax.names { known.add(name) }
    let declared = OrderedSet<String>(
      getClosure(entry, { current in current.module.extends }).flatMap { current in
        (current.module.constants + current.module.variables).map(\.name)
      }
    )
    let imported = getClosure(entry, { current in current.imports })
    var definitions = OrderedMap<String, Definition?>()
    for definition in imported.flatMap({ $0.module.definitions }) + syntax.definitions {
      let other = definitions.get(definition.name) ?? nil
      definitions.set(
        definition.name,
        definitions.has(definition.name) && other !== definition ? nil : definition
      )
    }
    let setOperatorDefinitions = OrderedSet<ObjectIdentifier>(
      imported.flatMap { current in
        current.module.definitions
          .filter { definition in
            setOperators.get(current.module.name) == definition.name
          }
          .map { ObjectIdentifier($0) }
      }
    )
    func isInnerBuiltFromDeclarations(_ expression: Expression) -> Bool {
      let visited = OrderedSet<ObjectIdentifier>()
      var pending: [Expression] = [expression]
      while pending.count > 0 {
        guard let current = pending.popLast() else { continue }
        if current.kind == .lambda || current.kind == .operatorReference
          || current.kind == .subexpression || current.kind == .selection
        {
          continue
        }
        if current.kind == .letIn {
          for definition in current.definitions { known.add(definition.name) }
          for instance in current.instances ?? [] {
            if let name = instance.name { known.add(name) }
          }
        }
        if current.kind == .identifier || current.kind == .apply {
          let name = current.kind == .identifier ? current.name! : current.operatorName!
          if name == "BOOLEAN" || declared.has(name) { return true }
          if !known.has(name) && !name.isEmpty
            && name.utf8.allSatisfy({ byte in
              (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90)
                || (byte >= 97 && byte <= 122) || byte == 95
            })
          {
            return true
          }
          let definition = definitions.get(name) ?? nil
          if let definition, setOperatorDefinitions.has(ObjectIdentifier(definition)) {
            return true
          }
          if let definition, !visited.has(ObjectIdentifier(definition)) {
            visited.add(ObjectIdentifier(definition))
            pending.append(contentsOf: getDefinitionExpressions(definition))
          }
        }
        pending.append(contentsOf: getChildren(current))
      }
      return false
    }
    return warnedDomains.items.allSatisfy { domain in
      syntax.records.contains { record in
        getRecordDomain(record) == domain
          && record.fields.contains { field in isInnerBuiltFromDeclarations(field.value) }
      }
    }
  }
}
