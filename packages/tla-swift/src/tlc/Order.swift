/// tla-ts src/tlc/order.ts, lines 146-146, 958-977, 1238-1439, 1473-1481, 1778-1830

private let semanticPrelude = ["LAMBDA", "$$InAssume", "nullODN", "nullOpArg", "nullLabelNode"]

private func internExpressionStrings(
  _ expression: Expression, _ intern: @escaping (String) -> Void
) {
  func visit(_ node: Expression) {
    if node.kind == .string { intern(node.stringValue!) }
    forEachChild(node, visit)
  }
  visit(expression)
}

private func internStrings(_ module: Module, _ intern: @escaping (String) -> Void) {
  for unit in module.units {
    if unit.kind == .definition {
      let definition = unit.definition!
      if definition.kind == .function {
        for bound in definition.bounds { internExpressionStrings(bound.set, intern) }
      }
      internExpressionStrings(definition.body, intern)
    }
    if unit.kind == .assumption { internExpressionStrings(unit.assumption!.expression, intern) }
  }
}

private func collectOrder(
  _ modules: ModuleSet,
  _ source: ModuleSource,
  _ config: ModelConfig,
  _ runtimeModules: [String],
  _ rootExtendees: [String],
  _ intern: @escaping (String) -> Void
) throws {
  func internConfigValue(_ value: ConfigValue) {
    if case .modelValue(let name) = value { intern(name) }
    if case .string(let value) = value { intern(value) }
    if case .set(let elements) = value {
      for element in elements { internConfigValue(element) }
    }
  }
  for constant in config.constants {
    for argument in constant.args ?? [] { internConfigValue(argument) }
    internConfigValue(constant.value)
  }
  for text in tlcStartupStrings { intern(text) }
  func getUnitTokens(_ name: String?) throws -> TokenList {
    let unit = try modules.getParsed(name)
    return unit.tokens.slice(unit.start, unit.end)
  }
  let innerModules = OrderedMap<String, ModuleReferences>()
  let unitReferences = OrderedMap<String?, ModuleReferences>()
  func getUnitReferences(_ name: String?) throws -> ModuleReferences {
    if let cached = unitReferences.get(name) { return cached }
    let unit = try modules.getParsed(name)
    let module = unit.isTreeOnly ? try unit.getModule() : nil
    let references: ModuleReferences
    if let module = module {
      references = ModuleReferences(
        key: name ?? "",
        unit: name,
        extends: module.extends,
        instances: module.instances.map(\.module),
        allExtends: OrderedSet(module.extends)
      )
    } else {
      references = getModuleReferences(
        unit.tokens.slice(unit.start, unit.end), name, innerModules)
    }
    unitReferences.set(name, references)
    return references
  }
  func getReferenced(_ name: String) throws -> ModuleReferences {
    if let referenced = innerModules.get(name) { return referenced }
    return try getUnitReferences(name)
  }
  let relations = OrderedSet<String>()
  func isResolved(_ module: ModuleReferences, _ name: String) -> Bool {
    innerModules.has(name) || relations.has("\(module.key)>\(name)")
  }
  func search(
    _ module: ModuleReferences,
    _ visited: OrderedSet<String>,
    _ getNames: (ModuleReferences) -> [String]
  ) throws -> (ModuleReferences, String)? {
    if visited.has(module.key) { return nil }
    visited.add(module.key)
    if let name = getNames(module).first(where: { !isResolved(module, $0) }) {
      return (module, name)
    }
    let nested =
      (try module.extends.map { try getReferenced($0) })
      + (try module.instances.filter { isResolved(module, $0) }.map { try getReferenced($0) })
      + module.inner
    for item in nested {
      if let found = try search(item, visited, getNames) { return found }
    }
    return nil
  }
  let parsedUnits = OrderedSet<String?>()
  parsedUnits.add(nil)
  let dependencies = OrderedMap<String?, [String]>()
  // Without source text, only string literals are interned, unlike TLC reading the text.
  if case .module = source {
    for index in 0..<sanyNodeNames.count { intern(sanyNodeNames[index]) }
  }
  _ = try modules.getParsed(nil).getModule()
  let rootTokenTexts = getTokenTexts(try getUnitTokens(nil))
  for index in 0..<rootTokenTexts.count {
    if index == 3 {
      for nameIndex in 0..<sanyNodeNames.count { intern(sanyNodeNames[nameIndex]) }
    }
    intern(rootTokenTexts[index])
  }
  let rootReferences = try getUnitReferences(nil)
  rootReferences.extends.append(contentsOf: rootExtendees)
  if case .module(let module) = source, !rootExtendees.isEmpty {
    let shadowed = Module(name: module.name, location: module.location)
    shadowed.modules = module.modules
    shadowed.extends = module.extends + rootExtendees
    shadowed.extendsRanges = module.extendsRanges
    shadowed.constants = module.constants
    shadowed.variables = module.variables
    shadowed.definitions = module.definitions
    shadowed.instances = module.instances
    shadowed.assumptions = module.assumptions
    shadowed.theorems = module.theorems
    shadowed.uses = module.uses
    shadowed.units = module.units
    shadowed.hasRecursiveLet = module.hasRecursiveLet
    shadowed.recordFields = module.recordFields
    modules.files.set(
      "",
      ParsedModule(
        tokens: TokenList([]),
        start: 0,
        end: 0,
        isNested: false,
        isTreeOnly: true,
        isStandard: false,
        getModule: { shadowed },
        text: nil,
        loaded: nil
      ))
  }
  for name in rootExtendees { rootReferences.allExtends.add(name) }
  while true {
    let found =
      try search(rootReferences, OrderedSet(), { $0.extends })
      ?? search(rootReferences, OrderedSet(), { $0.instances })
    guard let found = found else { break }
    let module = found.0
    let name = found.1
    relations.add("\(module.key)>\(name)")
    dependencies.set(module.unit, (dependencies.get(module.unit) ?? []) + [name])
    if parsedUnits.has(name) { continue }
    parsedUnits.add(name)
    let unit = try modules.getParsed(name)
    if !unit.isStandard && unit.tokens.length == 0 && !unit.isTreeOnly {
      let suffix =
        module.key.lastIndex(of: "/").map {
          String(module.key[module.key.index(after: $0)...])
        } ?? module.key
      let importer: String?
      if suffix.isEmpty {
        importer = getModuleName(try modules.getParsed(nil).tokens)
      } else {
        importer = suffix
      }
      throw createMissingModuleError(name, importer)
    }
    _ = try unit.getModule()
    let parsedTexts = getTokenTexts(try getUnitTokens(name))
    for index in 0..<parsedTexts.count { intern(parsedTexts[index]) }
  }
  for index in 0..<semanticPrelude.count { intern(semanticPrelude[index]) }
  let analyzed = OrderedSet<String?>()
  func analyze(_ name: String?) throws {
    if analyzed.has(name) { return }
    analyzed.add(name)
    let unitDependencies = dependencies.get(name) ?? []
    let extendees = try getUnitReferences(name).allExtends
    let ordering =
      unitDependencies.filter { extendees.has($0) }
      + unitDependencies.filter { !extendees.has($0) }
    for dependency in ordering {
      try analyze(dependency)
    }
    if name == nil {
      if case .module(let module) = source {
        internStrings(module, intern)
        return
      }
    }
    let unitStrings = getStrings(try getUnitTokens(name))
    for index in 0..<unitStrings.count { intern(unitStrings[index]) }
  }
  try analyze(nil)
  for name in runtimeModules {
    let tokens = try getUnitTokens(name)
    let tokenTexts = getTokenTexts(tokens)
    for index in 0..<tokenTexts.count { intern(tokenTexts[index]) }
    let tokenStrings = getStrings(tokens)
    for index in 0..<tokenStrings.count { intern(tokenStrings[index]) }
  }
}

func createTlcOrder(
  _ source: ModuleSource,
  _ loadModule: ModuleLoader?,
  _ parsedSources: OrderedMap<String, ParsedSource> = OrderedMap()
) throws -> TlcOrder {
  TlcOrder(source, try createModuleSet(source, loadModule, parsedSources))
}

extension TlcOrder {
  func getStringOrder(
    _ config: ModelConfig,
    _ runtimeModules: [String],
    _ rootExtendees: [String]
  ) throws -> [String] {
    let order = OrderedSet<String>()
    try collectOrder(modules, source, config, runtimeModules, rootExtendees) { text in
      order.add(text)
    }
    return order.items
  }
}

extension TlcOrder {
  func collectStringOrder(
    _ config: ModelConfig,
    _ runtimeModules: [String],
    _ rootExtendees: [String],
    _ intern: @escaping StringInterner
  ) throws {
    try collectOrder(modules, source, config, runtimeModules, rootExtendees) { text in
      intern(TlaString.get(text))
    }
  }
}

extension TlcOrder {
  func getDeclarationOrder(_ kind: OrderSymbolKind, _ module: String? = nil) throws -> [String] {
    Array(
      try contexts.getContext(module)
        .enumerate()
        .filter { $0.kind == kind }
        .map(\.name)
        .reversed()
    )
  }
}

extension TlcOrder {
  func getDefinitionOrder(_ module: String?) throws -> [String] {
    try contexts.getContext(module)
      .inserted
      .filter { $0.kind == .definition }
      .map(\.name)
  }
}

extension TlcOrder {
  func getInstanceDeclarations(_ module: String) throws -> [String] {
    try contexts.getContext(module)
      .enumerate()
      .filter { $0.kind == .constant || $0.kind == .variable }
      .map(\.name)
  }
}

extension TlcOrder {
  func getInstanceDefinitions(_ module: String) throws -> [String] {
    getInstancedEntries(try contexts.getContext(module)).map(\.name)
  }
}

extension TlcOrder {
  func getLetOrder(_ definitions: [Definition], _ instances: [Instance]) throws -> [String] {
    try contexts.getLetOrder(definitions, instances)
  }
}

extension TlcOrder {
  func hasInstancedDefinition(_ module: String) throws -> Bool {
    getInstancedEntries(try contexts.getContext(module)).contains {
      $0.kind == .definition && !$0.isLocal
    }
  }
}

extension TlcOrder {
  func getInnerModuleOrder(_ module: String?) throws -> [String] {
    try contexts.getContext(module)
      .enumerate()
      .filter { $0.kind == .module }
      .map(\.name)
  }
}

extension TlcOrder {
  func createDefinitionOrder() throws -> (_ name: String?) throws -> [String] {
    let moduleContexts = contexts
    _ = try moduleContexts.getContext(nil)
    return { name in
      try moduleContexts.getOwnEntries(name)
        .filter { $0.kind == .definition }
        .map(\.name)
    }
  }
}

extension TlcOrder {
  func getModule(_ name: String?, _ source: String) throws -> Module {
    try modules.getModule(name, source)
  }
}

extension TlcOrder {
  func parseFile(_ source: String, _ name: String) throws -> Module {
    try modules.parseFile(source, name)
  }
}

extension TlcOrder {
  func getLoadedSource(_ name: String) throws -> String? {
    try modules.getLoadedSource(name)
  }
}
