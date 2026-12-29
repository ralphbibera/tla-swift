/// tla-ts src/sany/parse.ts, lines 47-345

private struct ModuleImporters {
  var extendees: OrderedMap<String, String>
  var instancees: OrderedMap<String, String>
}

private final class ModuleDependencies {
  var extendees: [String]
  var instancees: [String]
  var importers: ModuleImporters

  init(_ extendees: [String], _ instancees: [String], _ importers: ModuleImporters) {
    self.extendees = extendees
    self.instancees = instancees
    self.importers = importers
  }
}

private struct UnresolvedName {
  var name: String
  var importer: String
  var namingModule: String
}

private enum DependencyKind {
  case extendees
  case instancees
}

private final class ParsedSanyEntry {
  let text: String
  let module: Module
  let tokens: [Token]
  let dependencies: ModuleDependencies

  init(_ text: String, _ module: Module, _ tokens: [Token], _ dependencies: ModuleDependencies) {
    self.text = text
    self.module = module
    self.tokens = tokens
    self.dependencies = dependencies
  }
}

func addInstances(_ instances: inout [Instance], _ instance: Instance) throws {
  instances.append(instance)
  for substitution in instance.substitutions {
    try addLetInstances(&instances, substitution.expression)
  }
}

func addLetInstances(_ instances: inout [Instance], _ expression: Expression) throws {
  if expression.kind == .letIn {
    let definitions = try ArraySort.sort(
      expression.definitions.map(DefineItem.definition)
        + (expression.instances ?? []).map(DefineItem.instance),
      { left, right in
        let leftLocation: SourceLocation
        switch left {
        case .definition(let definition): leftLocation = definition.location
        case .instance(let instance): leftLocation = instance.location
        }
        let rightLocation: SourceLocation
        switch right {
        case .definition(let definition): rightLocation = definition.location
        case .instance(let instance): rightLocation = instance.location
        }
        return compareLocations(leftLocation, rightLocation)
      })
    for definition in definitions {
      try addDefinitionInstances(&instances, definition)
    }
    return try addLetInstances(&instances, expression.body!)
  }
  let children = getChildren(expression)
  for index in 0..<children.count {
    try addLetInstances(&instances, children[index])
  }
}

func addDefinitionInstances(_ instances: inout [Instance], _ definition: DefineItem) throws {
  switch definition {
  case .instance(let instance):
    return try addInstances(&instances, instance)
  case .definition(let definition):
    for expression in getDefinitionExpressions(definition) {
      try addLetInstances(&instances, expression)
    }
  }
}

func addFactInstances(_ instances: inout [Instance], _ facts: [Fact], _ defs: [Fact]) throws {
  func addFact(_ fact: Fact) throws {
    if case .expression(let expression) = fact {
      try addLetInstances(&instances, expression)
    }
  }
  for item in facts { try addFact(item) }
  for item in defs { try addFact(item) }
}

func addStatementInstances(_ instances: inout [Instance], _ statement: AssumeProveItem) throws {
  if case .newSymbol(let symbol) = statement {
    if let set = symbol.set { try addLetInstances(&instances, set) }
    return
  }
  if case .expression(let expression) = statement {
    return try addLetInstances(&instances, expression)
  }
  if case .assumeProve(let assumeProve) = statement {
    for assumption in assumeProve.assumptions {
      try addStatementInstances(&instances, assumption)
    }
    try addStatementInstances(&instances, .expression(assumeProve.conclusion))
  }
}

func addStepInstances(_ instances: inout [Instance], _ body: StepBody) throws {
  switch body.kind {
  case .useOrHide:
    try addFactInstances(&instances, body.useOrHide!.facts, body.useOrHide!.defs)
  case .instance:
    try addInstances(&instances, body.instance!)
  case .define:
    for definition in body.definitions {
      try addDefinitionInstances(&instances, definition)
    }
  case .have, .caseOf:
    try addLetInstances(&instances, body.expression!)
  case .witness:
    for expression in body.expressions {
      try addLetInstances(&instances, expression)
    }
  case .take:
    for bound in body.bounds {
      try addLetInstances(&instances, bound.set)
    }
  case .pick:
    for bound in body.bounds {
      try addLetInstances(&instances, bound.set)
    }
    try addLetInstances(&instances, body.body!)
  case .assertion:
    switch body.statement! {
    case .expression(let expression):
      try addStatementInstances(&instances, .expression(expression))
    case .assumeProve(let assumeProve):
      try addStatementInstances(&instances, .assumeProve(assumeProve))
    }
  case .qed:
    return
  }
}

func addProofInstances(_ instances: inout [Instance], _ proof: Proof?) throws {
  if let proof = proof, proof.kind == .by {
    return try addFactInstances(&instances, proof.facts, proof.defs)
  }
  guard let proof = proof, proof.kind == .steps else { return }
  for step in proof.steps {
    try addStepInstances(&instances, step.body)
    try addProofInstances(&instances, step.proof)
  }
}

func isInternalInstance(_ module: Module, _ instance: Instance) -> Bool {
  let seen = OrderedSet<String>()
  for unit in module.units {
    if unit.kind == .module { seen.add(unit.module!.name) }
    if unit.kind == .instance && unit.instance!.module == instance.module {
      return seen.has(instance.module)
    }
  }
  // Deviation from SANY: SpecObj#instanceResolvesToInternalModule reads only top-level INSTANCEs, so SANY loads an inner module that only a LET instantiates a second time. MonolithSpecExtractor#module copies it from the root file up to the first ==== line, so SANY rejects it as multiply defined, or fails to parse it when it has an inner module of its own.
  return module.modules.contains { inner in
    inner.name == instance.module && isBefore(inner.location, instance.location)
  }
}

private func getDependencies(_ module: Module) throws -> ModuleDependencies {
  var extendees: [String] = []
  var instancees: [String] = []
  let importers = ModuleImporters(
    extendees: OrderedMap<String, String>(), instancees: OrderedMap<String, String>())
  func visit(_ current: Module, _ context: OrderedMap<String, Module>) throws {
    func addImports(
      _ names: [String], _ imports: inout [String], _ namers: OrderedMap<String, String>
    ) {
      for name in names {
        imports.append(name)
        if !namers.has(name) { namers.set(name, current.name) }
      }
    }
    let isExternal = { (name: String) in !context.has(name) }
    addImports(current.extends.filter(isExternal), &extendees, importers.extendees)
    var instances: [Instance] = []
    for unit in current.units {
      if unit.kind == .instance {
        try addInstances(&instances, unit.instance!)
        continue
      }
      if unit.kind == .definition {
        try addDefinitionInstances(&instances, .definition(unit.definition!))
        continue
      }
      if unit.kind == .theorem {
        switch unit.theorem!.statement {
        case .expression(let expression):
          try addStatementInstances(&instances, .expression(expression))
        case .assumeProve(let assumeProve):
          try addStatementInstances(&instances, .assumeProve(assumeProve))
        }
        try addProofInstances(&instances, unit.theorem!.proof)
        continue
      }
      if unit.kind == .assumption {
        try addLetInstances(&instances, unit.assumption!.expression)
        continue
      }
      if unit.kind == .use {
        try addFactInstances(&instances, unit.use!.facts, unit.use!.defs)
      }
    }
    addImports(
      instances
        .filter { instance in isExternal(instance.module) && !isInternalInstance(current, instance)
        }
        .map { instance in instance.module },
      &instancees,
      importers.instancees
    )
    let peers = context.copy()
    for inner in current.modules {
      let innerContext = peers.copy()
      let extenders = OrderedSet<ObjectIdentifier>()
      func addExtendedInnerModules(_ extender: Module) {
        let key = ObjectIdentifier(extender)
        if extenders.has(key) { return }
        extenders.add(key)
        for name in extender.extends {
          let extendee = innerContext.get(name)
          if extendee == nil { continue }
          for extendeeInner in extendee!.modules {
            if !innerContext.has(extendeeInner.name) {
              innerContext.set(extendeeInner.name, extendeeInner)
            }
          }
          addExtendedInnerModules(extendee!)
        }
      }
      addExtendedInnerModules(inner)
      try visit(inner, innerContext)
      peers.set(inner.name, inner)
    }
  }
  try visit(module, OrderedMap<String, Module>())
  return ModuleDependencies(extendees, instancees, importers)
}

func parseSanySpecification(
  _ rootSource: String, _ loadModule: (String) throws -> String?,
  _ options: SanyParseOptions = SanyParseOptions()
) throws -> [ParsedSanySource] {
  let sources = OrderedMap<String, ParsedSanyEntry>()

  func parseSource(_ name: String, _ text: String) throws -> ParsedSource {
    let file =
      name == options.rootFileName && !(options.rootFilePath ?? "").isEmpty
      ? options.rootFilePath! : name + ".tla"
    func getParseFailure(_ parseError: String) -> TlaSanyFatalError {
      TlaSanyFatalError("Could not parse module \(name) from file \(file)", name, parseError)
    }
    let lexicalError = options.version == .v174 ? getSany174LexicalError(text) : nil
    if lexicalError != nil { throw getParseFailure(lexicalError!) }
    let parsed = options.parsedSources?.get(name)
    if let parsed = parsed, parsed.text == text { return parsed }
    // HACK: the parser's errors are not SANY's, so a failing module gets SANY's parser's report.
    do {
      let tokens = try tokenize(text)
      return ParsedSource(
        text: text, module: try parse(text, .sany, sourceTokens: tokens), tokens: tokens)
    } catch let error as TlaSyntaxError {
      if let sanyParseError = getSanyParseError(text) {
        throw getParseFailure(sanyParseError)
      }
      throw getParseFailure("***Parse Error***\n\(try error.message)")
    }
  }

  func getSource(_ name: String, _ text: String?, _ importer: String? = nil) throws
    -> ParsedSanyEntry
  {
    if let cached = sources.get(name) { return cached }
    if text == nil {
      throw TlaMissingModuleError(
        name, importer, options.version == .v174 ? nil : importer)
    }
    try options.onParse?(name)
    let parsed = try parseSource(name, text!)
    let module = parsed.module
    if module.name != name {
      throw TlaSanyFatalError(
        "File name '\(name)' does not match the name '\(module.name)' of the top level module it contains.",
        nil)
    }
    let entry = ParsedSanyEntry(
      text!,
      module,
      parsed.tokens,
      try getModuleDependencies(name, module)
    )
    sources.set(name, entry)
    return entry
  }

  var order: [String] = []
  let visiting = OrderedSet<String>()
  var path: [String] = []
  func calculateDependencies(_ name: String, _ text: String?, _ importer: String? = nil) throws {
    let cycleStart = path.firstIndex(of: name) ?? -1
    if cycleStart != -1 {
      let cycle = (Array(path.dropFirst(cycleStart)) + [name])
        .map { file in "\(file).tla" }.joined(separator: " --> ")
      throw TlaSanyFatalError(
        "Circular dependency among .tla files; dependency cycle is:\n\n  \(cycle)",
        nil)
    }
    if visiting.has(name) { return }
    visiting.add(name)
    path.append(name)
    let dependencies = try getSource(name, text, importer).dependencies
    for dependency in dependencies.extendees + dependencies.instancees {
      try calculateDependencies(dependency, try loadModule(dependency), name)
    }
    path.removeLast()
    order.append(name)
  }
  let resolutions = OrderedMap<String, OrderedSet<String>>()
  func isResolved(_ importer: String, _ name: String) -> Bool {
    resolutions.get(importer)?.has(name) == true
  }
  func findUnresolved(
    _ name: String, _ kind: DependencyKind, _ visited: OrderedSet<String>
  ) -> UnresolvedName? {
    guard let entry = sources.get(name), !visited.has(name) else { return nil }
    visited.add(name)
    let dependencies = entry.dependencies
    let unresolved: String?
    let namers: OrderedMap<String, String>
    switch kind {
    case .extendees:
      unresolved = dependencies.extendees.first { dependency in !isResolved(name, dependency) }
      namers = dependencies.importers.extendees
    case .instancees:
      unresolved = dependencies.instancees.first { dependency in !isResolved(name, dependency) }
      namers = dependencies.importers.instancees
    }
    if let unresolved = unresolved {
      let namingModule = namers.get(unresolved) ?? name
      return UnresolvedName(name: unresolved, importer: name, namingModule: namingModule)
    }
    for dependency in dependencies.extendees + dependencies.instancees {
      let found =
        isResolved(name, dependency)
        ? findUnresolved(dependency, kind, visited)
        : nil
      if let found = found { return found }
    }
    return nil
  }
  func loadSpecification(_ rootName: String) throws {
    _ = try getSource(rootName, rootSource)
    func findNext() -> UnresolvedName? {
      findUnresolved(rootName, .extendees, OrderedSet<String>())
        ?? findUnresolved(rootName, .instancees, OrderedSet<String>())
    }
    while let next = findNext() {
      if !sources.has(next.name) {
        _ = try getSource(next.name, try loadModule(next.name), next.namingModule)
      }
      let resolved = resolutions.get(next.importer) ?? OrderedSet<String>()
      resolved.add(next.name)
      resolutions.set(next.importer, resolved)
    }
  }
  let rootName: String
  if let rootFileName = options.rootFileName {
    rootName = rootFileName
  } else {
    rootName = try parseSource("", rootSource).module.name
  }
  func getModuleDependencies(_ name: String, _ module: Module) throws -> ModuleDependencies {
    let dependencies = try getDependencies(module)
    if name != rootName || options.rootExtendees == nil { return dependencies }
    dependencies.extendees.insert(
      contentsOf: options.rootExtendees!,
      at: min(module.extends.count, dependencies.extendees.count))
    for extendee in options.rootExtendees! {
      if !dependencies.importers.extendees.has(extendee) {
        dependencies.importers.extendees.set(extendee, name)
      }
    }
    return dependencies
  }
  try loadSpecification(rootName)
  try calculateDependencies(rootName, rootSource)
  return try order.map { name in
    let entry = try getSource(name, nil)
    return ParsedSanySource(
      text: entry.text,
      module: entry.module,
      tokens: entry.tokens,
      dependencies: SanyDependencies(
        extendees: entry.dependencies.extendees,
        instancees: entry.dependencies.instancees)
    )
  }
}
