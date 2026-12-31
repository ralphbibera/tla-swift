/// tla-ts src/environment.ts, lines 4146-5119: createEnvironment after the modules are linked

func createEnvironment(_ config: ModelConfig, _ options: EnvironmentOptions) throws
  -> Specification
{
  let builder = try EnvironmentBuilder(config, options)
  return try builder.createSpecification(try builder.linkTopLevel(builder.root).linked)
}

func getSanyName(_ name: String) -> String {
  // SANY names an operator by the first of its synonyms, so TLC's defns holds \leq where tla-ts's lexer writes <=.
  name == "<=" ? "\\leq" : name == ">=" ? "\\geq" : name
}

extension EnvironmentBuilder {
  func isLateLinkable(_ name: String, _ visited: OrderedSet<String>) throws -> Bool {
    if visited.has(name) || linkedModules.has(name) { return true }
    visited.add(name)
    let standardText = getSanyStandardModuleText(name, runtime.version)
    guard let text = try order.getLoadedSource(name) ?? standardText,
      try options.loadClass?(name) == nil
    else { return false }
    let module = try order.parseFile(text, name)
    let isInert =
      text == standardText
      || (module.modules.isEmpty
        && module.definitions.allSatisfy { $0.kind == .operatorDef && !$0.params.isEmpty })
    guard isInert else { return false }
    return try (module.extends + module.instances.map(\.module)).allSatisfy {
      try isLateLinkable($0, visited)
    }
  }

  func resolveModuleOperator(_ moduleOperator: ModuleOperator) throws -> ResolvedModuleOperator {
    let symbol = try getLinkedModule(moduleOperator.module, root.name).visible.get(
      moduleOperator.operator)
    return ResolvedModuleOperator(
      kind: moduleOperator.kind, module: moduleOperator.module,
      operator: moduleOperator.operator, constants: moduleOperator.constants,
      key: symbol?.kind == .definition ? symbol?.key : nil)
  }

  /// `linkOrder.splice(linkOrder.indexOf(linked), 1)`, which takes the last module when linked is not there.
  private func takeFromLinkOrder(_ linked: LinkedModule) -> LinkedModule {
    linkOrder.remove(at: linkOrder.firstIndex { $0 === linked } ?? linkOrder.count - 1)
  }

  private func createRootKeys(
    _ linkedRoot: LinkedModule, _ moduleOperators: [ResolvedModuleOperator]
  ) throws -> OrderedMap<String, String> {
    let rootKeys = OrderedMap<String, String>()
    for invariant in options.runtimeInvariants ?? [] {
      guard let module = invariant.module else { continue }
      linkedModules.set(root.name, linkedRoot)
      let linked = try getLinkedModule(module, root.name)
      _ = takeFromLinkOrder(linked)
      if let key = linked.visible.get(invariant.name)?.key, getLinkedDefinition(key) != nil {
        rootKeys.set(invariant.name, key)
      }
    }
    // TLC's defns holds no theorem, so a name a root theorem shares with a Java override reaches the override.
    for (name, symbol) in linkedRoot.visible.entries
    where symbol.kind != .theorem && !(symbol.kind == .builtin && symbol.arity > 0) {
      rootKeys.set(getSanyName(name), symbol.key!)
    }
    for constant in linkedRoot.constants { rootKeys.set(constant.name, constant.key) }
    // TLC's defns holds only the root's names and the Java overrides of every loaded module.
    for entry in builtins.entries {
      let name = getKeyName(entry.key)
      if linkedRoot.visible.get(name)?.kind != .builtin && !rootKeys.has(getSanyName(name)) {
        rootKeys.set(getSanyName(name), name)
      }
    }
    for item in moduleOperators where item.kind != .postcondition {
      if let key = item.key, definitions.has(key) { rootKeys.set(item.operator, key) }
    }
    return rootKeys
  }

  func addAssumptions(
    _ linked: LinkedModule, _ assumptions: inout [Assumption],
    _ visited: inout Set<ObjectIdentifier>
  ) {
    if !visited.insert(ObjectIdentifier(linked)).inserted { return }
    for extended in linked.extended { addAssumptions(extended, &assumptions, &visited) }
    assumptions += linked.module.assumptions
  }

  func getSourceKey(_ key: String) -> String {
    var source = key
    while let copy = copySources.get(source) { source = copy.source }
    return source
  }

  private func getClassOverrides(
    _ linkedRoot: LinkedModule, _ javaValues: inout [(body: Expression, value: Value)]
  ) throws -> [JavaOverride] {
    var overrides: [JavaOverride] = []
    for linked in linkOrder {
      guard let bytes = try options.loadClass?(linked.module.name) else { continue }
      // TLC matches a method only to a definition the root module sees as originally defined in the class's module.
      let overridden = try getModuleOverrides(linked.module, bytes) { name in
        guard let rootSymbol = linkedRoot.visible.get(name), rootSymbol.kind == .definition else {
          return false
        }
        let symbol = linked.visible.get(name)
        return isSameRange(
          rootSymbol.sourceRange ?? rootSymbol.range, symbol?.sourceRange ?? symbol?.range)
      }
      for (name, value) in overridden.values.entries {
        let key = linked.visible.get(name)?.key
        for (definitionKey, definition) in definitions.entries
        where definition.kind == .operatorDef && getSourceKey(definitionKey) == key {
          var body = definition.body
          javaValues.append((body: body, value: value))
          while body.kind == .letIn && boundSubstitutions.lets.has(body) {
            body = body.body!
            javaValues.append((body: body, value: value))
          }
        }
      }
      overrides += overridden.overrides
    }
    return overrides
  }

  func replaceIntegersArithmetic() {
    for (name, builtin) in builtins.entries {
      if let replacement = getIntegersArithmetic(builtin) { builtins.set(name, replacement) }
    }
  }

  private func createLinkedEnvironment(
    _ linkedRoot: LinkedModule, _ rootKeys: OrderedMap<String, String>,
    _ applied: AppliedConfig, _ assumptions: [Assumption]
  ) -> Environment {
    let constants = applied.constants
    let substitutions = applied.substitutions
    let variables = linkedRoot.variables
    let environment = Environment(
      runtime: runtime, getLetOrder: { [order] in try order.getLetOrder($0, $1) })
    environment.compiler = ExpressionCompiler(
      compileEnabled: compileEnabled, holdsComposition: holdsComposition)
    environment.definitions = definitions
    environment.theorems = theorems
    environment.rootKeys = rootKeys
    environment.builtins = builtins
    environment.replacedDefinitions = replacedDefinitions
    environment.constants = constants
    environment.bodyValues = applied.bodyValues
    environment.substitutions = substitutions
    environment.overriddenOperatorConstants = applied.overriddenOperatorConstants
    environment.configuredDefinitions = applied.configuredDefinitions
    environment.instanceNames = instanceNames
    for body in standardAliasBodies.items { environment.standardAliasBodies.add(body) }
    environment.variables = variables
    environment.variableIndex = getVariableIndex(
      variables, linkOrder.flatMap { $0.module.variables.map(\.name) })
    environment.originalNames = originalNames
    environment.variableLocations = linkedRoot.variableLocations
    environment.substitutedDefinitions = substitutedDefinitions
    environment.enabledSubstitutions = enabledSubstitutions
    environment.boundSubstitutions = boundSubstitutions
    environment.instanceParams = instanceParams
    environment.recursiveSections = recursiveSections
    environment.instances = instanceLevels.instances
    let facts = createDefinitionFacts(environment, assumptions.map(\.expression))
    environment.facts = facts
    environment.startupValues = SharedList([Value?](repeating: nil, count: facts.ids.size))
    let runtimeVariables = runtimeVariableNames.filter { builtins.has($0) }
    // TLC's getLevelBound counts a theorem's arguments but not its body.
    let levelConstants = OrderedMap<String, Int>()
    for entry in constants.entries { levelConstants.set(entry.key, 0) }
    for entry in theorems.entries { levelConstants.set(entry.key, 0) }
    let analyzer = LevelAnalyzer(
      LevelContext(
        constants: levelConstants, variables: OrderedSet(variables + runtimeVariables),
        getDefinition: { [self] name in
          let key = substitutions.get(name) ?? name
          return definitions.get(key) ?? getReplacedLevelDefinition(key, name)
        },
        instances: instanceLevels.instances, recursiveSections: recursiveSections))
    environment.getOperatorLevels = { try analyzer.getOperatorLevels($0) }
    let sanyConstants = OrderedMap<String, Int>()
    for entry in constants.entries where !definitions.has(entry.key) {
      sanyConstants.set(entry.key, 0)
    }
    environment.sanyLevels = LevelAnalyzer(
      LevelContext(
        constants: sanyConstants, variables: OrderedSet(variables),
        getDefinition: { [self] name in
          definitions.get(name) ?? applied.configuredDefinitions.get(name)
            ?? getReplacedLevelDefinition(name, name)
        },
        instances: instanceLevels.instances, recursiveSections: recursiveSections))
    return environment
  }

  func createSpecification(_ linkedRoot: LinkedModule) throws -> Specification {
    let traceOperator = options.traceFile.map {
      ModuleOperator(
        kind: .postcondition, module: "_TLCTrace", operator: "_TLCTraceSilent",
        constants: OrderedMap([(key: "_TLCTraceFile", value: $0)]))
    }
    var isTraceLinkedLate = false
    if let traceOperator, options.isSanyReported == true,
      (options.moduleOperators ?? []).isEmpty, (options.runtimeInvariants ?? []).isEmpty,
      config.constants.allSatisfy({ $0.module == nil }),
      config.substitutions.allSatisfy({ $0.module == nil })
    {
      isTraceLinkedLate = try isLateLinkable(traceOperator.module, OrderedSet())
    }
    var requested = options.moduleOperators ?? []
    if let traceOperator, !isTraceLinkedLate { requested.append(traceOperator) }
    let moduleOperators = try requested.map { try resolveModuleOperator($0) }
    linkOrder.append(takeFromLinkOrder(linkedRoot))
    if !warnings.items.isEmpty && options.isSanyReported != true {
      options.print(formatSanyWarnings(warnings.items))
    }
    try options.onFrontEnd?(!warnings.items.isEmpty)
    let rootKeys = try createRootKeys(linkedRoot, moduleOperators)
    var assumptions: [Assumption] = []
    var visited: Set<ObjectIdentifier> = []
    addAssumptions(linkedRoot, &assumptions, &visited)
    var javaValues: [(body: Expression, value: Value)] = []
    let javaOverrides = try getClassOverrides(linkedRoot, &javaValues)
    let moduleSymbols = OrderedMap<String, any Symbols>()
    for entry in standardExports.entries { moduleSymbols.set(entry.key, entry.value) }
    for entry in linkedModules.entries { moduleSymbols.set(entry.key, entry.value.visible) }
    moduleSymbols.set(root.name, linkedRoot.visible)
    let operatorConstants = OrderedMap<String, Value>()
    for item in moduleOperators {
      for constant in try getLinkedModule(item.module, root.name).constants {
        if let value = item.constants?.get(constant.name) {
          operatorConstants.set(constant.key, .string(TlaString.get(value)))
        }
      }
    }
    let applied = try applyConfig(
      config,
      LinkedSpecification(
        root: linkedRoot, rootKeys: rootKeys, moduleSymbols: moduleSymbols,
        definitions: definitions, assumptions: assumptions, builtins: builtins,
        copySources: copySources, exportedCopies: exportedCopies,
        standardAliasBodies: standardAliasBodies.items, operatorConstants: operatorConstants,
        javaValues: javaValues, order: order))
    // TLC's _TLCTrace and _Possible modules instance TLCExt, so Integers' Java methods override Naturals' arithmetic.
    if options.traceFile != nil || !config.possible.isEmpty { replaceIntegersArithmetic() }
    let environment = createLinkedEnvironment(linkedRoot, rootKeys, applied, assumptions)
    let startup = try StartupBuilder(self, linkedRoot, environment)
    var linkTraceOperator: (() throws -> ResolvedModuleOperator)?
    if let traceOperator, isTraceLinkedLate {
      linkTraceOperator = { [self] in
        let resolved = try resolveModuleOperator(traceOperator)
        for constant in try getLinkedModule(resolved.module, root.name).constants {
          if let value = resolved.constants?.get(constant.name) {
            applied.constants.set(constant.key, .string(TlaString.get(value)))
          }
        }
        replaceIntegersArithmetic()
        return resolved
      }
    }
    var linkPossibleTracker: (() throws -> String)?
    if !config.possible.isEmpty {
      linkPossibleTracker = { [self] in
        let linked = try linkTopLevel(loadModule("_Possible", root.name), true).linked
        guard let key = linked.visible.get("_Track")?.key
        else { throw TlaError("The module _Possible defines no _Track") }
        return key
      }
    }
    return Specification(
      environment: environment, assumptions: assumptions, instanceActions: instanceActions,
      startupModules: try startup.getStartupModuleList(linkOrder), javaOverrides: javaOverrides,
      moduleOperators: moduleOperators, runtimeInvariants: options.runtimeInvariants ?? [],
      rootName: root.name, linkTraceOperator: linkTraceOperator,
      linkPossibleTracker: linkPossibleTracker)
  }
}

/// The part of createEnvironment that orders what TLC evaluates at startup, lines 4592-4672 and 5062-5092.
/// getFastStartupDefinitions is left out: it only serves prepared modules.
private final class StartupBuilder {
  let builder: EnvironmentBuilder
  let linkedRoot: LinkedModule
  let environment: Environment
  let substitutes = OrderedMap<String, StartupSubstitute>()
  let instantiated: OrderedSet<String>
  let nestedModules: Set<ObjectIdentifier>
  var skippedOriginKeys: OrderedSet<String>?

  init(_ builder: EnvironmentBuilder, _ linkedRoot: LinkedModule, _ environment: Environment)
    throws
  {
    self.builder = builder
    self.linkedRoot = linkedRoot
    self.environment = environment
    let linkOrder = builder.linkOrder
    instantiated = OrderedSet(
      linkOrder.flatMap { $0.module.instances.map(\.module) } + builder.locallyInstantiated.items)
    nestedModules = Set(
      linkOrder.flatMap { $0.modules.entries.map { ObjectIdentifier($0.value) } })
    for constant in linkedRoot.constants {
      if let target = environment.substitutions.get(constant.key),
        let definition = getSubstitute(constant.key)
      {
        substitutes.set(
          constant.key,
          StartupSubstitute(key: constant.key, target: target, definition: definition))
      }
    }
    // TLC's Tool#lookup evaluates the body of a substituted name's OpDefNode on each reference, so each substitute here is a copy without a startup value.
    for (key, target) in environment.substitutions.entries {
      if let definition = getSubstitute(key), !environment.constants.has(target) {
        environment.reevaluatedSubstitutes.set(key, definition.copy())
      }
    }
    if builder.runtime.version != .v174 { builder.runtime.isStarted = true }
    if linkOrder.contains(where: { !isProcessedAtStartup($0) }) {
      let getOwnDefinitionOrder = try builder.order.createDefinitionOrder()
      let skipped = OrderedSet<String>()
      for linked in linkOrder {
        let isProcessed = isProcessedAtStartup(linked)
        for name in try getOwnDefinitionOrder(getModuleName(linked)) {
          let key = getDefinitionKey(linked, name)
          if isProcessed { skipped.delete(key) } else { skipped.add(key) }
        }
      }
      skippedOriginKeys = skipped
    }
  }

  func getSubstitute(_ key: String) -> Definition? {
    guard let target = environment.substitutions.get(key),
      let definition = builder.definitions.get(target)
    else { return nil }
    return definition.kind == .function || definition.params.isEmpty ? definition : nil
  }

  func isProcessedAtStartup(_ linked: LinkedModule) -> Bool {
    !instantiated.has(linked.module.name) || linked.declarations.isEmpty
  }

  func getModuleName(_ linked: LinkedModule) -> String? {
    linked === linkedRoot ? nil : linked.module.name
  }

  func getStartupModules(_ linked: LinkedModule) throws -> [LinkedModule] {
    if linked.modules.size == 0 { return [linked] }
    return try [linked]
      + builder.order.getInnerModuleOrder(getModuleName(linked)).flatMap { name in
        try linked.modules.get(name).map { try getStartupModules($0) } ?? []
      }
  }

  func getDefinitionKey(_ linked: LinkedModule, _ name: String) -> String {
    linked.visible.get(name)?.key ?? name
  }

  func getStartupDefinitions(_ linked: LinkedModule, _ names: [String]) -> [StartupDefinition] {
    names.compactMap { name in
      let key = getDefinitionKey(linked, name)
      if environment.constants.has(key) { return nil }
      let isOverride = environment.substitutions.has(key)
      guard let definition = isOverride ? getSubstitute(key) : builder.definitions.get(key) else {
        return nil
      }
      if definition.kind == .operatorDef && !definition.params.isEmpty { return nil }
      if skippedOriginKeys.map({ $0.has(key) }) ?? !isProcessedAtStartup(linked) { return nil }
      return StartupDefinition(definition: definition, isOverride: isOverride)
    }
  }

  // TLC's SpecProcessor#processConstantDefns walks a module's whole context, inherited constants and definitions too, and skips each definition by the module it comes from.
  func getStartupModuleList(_ modules: [LinkedModule]) throws -> [StartupModule] {
    try modules.filter {
      !nestedModules.contains(ObjectIdentifier($0)) && isProcessedAtStartup($0)
    }.flatMap { try getStartupModules($0) }.map { linked in
      let moduleSubstitutes = OrderedMap<String, StartupSubstitute>()
      for constant in linked.constants {
        if let substitute = substitutes.get(constant.key) {
          moduleSubstitutes.set(constant.name, substitute)
        }
      }
      return StartupModule(
        substitutes: moduleSubstitutes.size == 0
          ? []
          : try builder.order.getDeclarationOrder(.constant, getModuleName(linked)).compactMap {
            moduleSubstitutes.get($0)
          },
        definitions: getStartupDefinitions(
          linked, try builder.order.getDefinitionOrder(getModuleName(linked))))
    }
  }
}
