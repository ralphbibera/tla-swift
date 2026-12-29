/// tla-ts src/environment.ts, lines 2959-4144: linkModule. Its constants are the fields of ModuleLinker, its inner functions are the methods.
/// Left out because they only save time: layered symbols, plain modules, prepared modules and the shortcuts for them.

extension EnvironmentBuilder {
  func linkModule(_ parsed: Module, _ scope: ModuleScope) throws -> LinkedModule {
    try ModuleLinker(self, parsed, scope).link()
  }
}

final class ModuleLinker {
  let builder: EnvironmentBuilder
  let parsed: Module
  let scope: ModuleScope
  let firstCheck: Int
  let visible: any Symbols
  let exported: any Symbols = OrderedMap<String, ModuleSymbol>()
  let extendsReport = ModuleReport(location: moduleStart)
  let reports: SharedList<ModuleReport>
  let modules = OrderedMap<String, LinkedModule>()
  var extended: [LinkedModule] = []
  var constants: [KeyedDeclaration] = []
  var variables: [String] = []
  var variableLocations: [SourceLocation] = []
  var bound: any Symbols = OrderedMap<String, ModuleSymbol>()
  let declarations: [(kind: SymbolKind, declaration: Declaration)]
  let recursiveDeclarations: [Declaration]
  let outerRecursive: [Declaration]
  let firstRecursive = OrderedMap<String, Declaration>()
  let recursiveDefinitions: OrderedMap<String, [Definition]>
  let instanced = WeakMap<Instance, any Symbols>()
  let nestedRecursion = OrderedMap<ObjectIdentifier, NestedRecursion>()
  var symbolsBefore = OrderedMap<String, ModuleSymbol>()
  let boundLocations = OrderedMap<String, SourceLocation>()
  let pendingRecursive = OrderedSet<String>()
  private var cachedSubexpressions:
    (
      getAssumeProve: (String) -> Expression?,
      getDefinitionsBefore: (SourceLocation) throws -> Lookup,
      resolve: (OrderedSet<ObjectIdentifier>) throws -> Module
    )?

  init(_ builder: EnvironmentBuilder, _ parsed: Module, _ scope: ModuleScope) {
    self.builder = builder
    self.parsed = parsed
    self.scope = scope
    firstCheck = builder.instanceChecks.count
    let visible = OrderedMap<String, ModuleSymbol>()
    for builtin in coreOperators {
      visible.set(
        builtin.name, ModuleSymbol(kind: .builtin, arity: builtin.arity, key: builtin.name))
    }
    for entry in scope.symbols.entries { visible.set(entry.key, entry.value) }
    self.visible = visible
    reports = SharedList([extendsReport])
    declarations =
      parsed.constants.map { (kind: .constant, declaration: $0) }
      + parsed.variables.map { (kind: .variable, declaration: $0) }
    recursiveDeclarations = getRecursiveDeclarations(parsed)
    outerRecursive = scope.recursiveCount.declarations.filter { !$0.isTaken }.map(\.declaration)
    let definedRecursive = outerRecursive + recursiveDeclarations
    for declaration in definedRecursive.reversed() {
      firstRecursive.set(declaration.name, declaration)
    }
    recursiveDefinitions = getRecursiveDefinitions(parsed, definedRecursive, parsed.definitions)
  }

  func mergeExtended(_ symbols: any Symbols) {
    for (name, symbol) in symbols.entries {
      guard let current = exported.get(name) else {
        visible.set(name, symbol)
        exported.set(name, symbol)
        continue
      }
      guard current !== symbol, let currentRange = current.range, let symbolRange = symbol.range,
        formatRange(current.sourceRange ?? currentRange)
          != formatRange(symbol.sourceRange ?? symbolRange)
      else { continue }
      let location = formatRange(symbolRange)
      let existing = formatRange(currentRange)
      if getNodeClass(current.kind) == getNodeClass(symbol.kind) {
        extendsReport.warnings.push(
          SanyError(
            location: location,
            message:
              "Warning: the \(getNodeWord(current.kind)) of '\(name)' conflicts with \nits \(getNodeWord(current.kind)) at \(existing)."
          ))
        continue
      }
      extendsReport.errors.push(
        SanyError(
          location: location,
          message:
            "The \(getNodeWord(symbol.kind)) of '\(name)' conflicts with \nits \(getNodeWord(current.kind)) at \(existing)."
        ))
    }
  }

  func getKey(_ name: String) -> String { "\(name)\(keySeparator)\(scope.id)" }

  func linkExtended() throws {
    var extendedConstants: [KeyedDeclaration] = []
    // SANY's nested module doesn't declare a name its enclosing module already binds.
    var names: Set<String> = []
    let declaredVariables = parsed.variables.filter {
      names.insert($0.name).inserted && !scope.symbols.has($0.name)
    }
    variables = declaredVariables.map(\.name)
    variableLocations = declaredVariables.map(\.location)
    for name in parsed.extends {
      let nested = scope.modules.get(name)
      if nested == nil, let standardSymbols = try builder.getStandardSymbols(name) {
        mergeExtended(standardSymbols)
        continue
      }
      let linked = try nested ?? builder.getLinkedModule(name, parsed.name)
      let known = extendedConstants
      extendedConstants += linked.constants.filter { constant in
        !known.contains { $0.name == constant.name } && !variables.contains(constant.name)
      }
      for (index, variable) in linked.variables.enumerated() {
        let position = variables.firstIndex(of: variable)
        let isDeclared =
          position != nil || parsed.constants.contains { $0.name == variable }
          || extendedConstants.contains { $0.name == variable }
        if let position, position < declaredVariables.count,
          variableLocations[position] === declaredVariables[position].location
        {
          variableLocations[position] = linked.variableLocations[index]
        }
        if isDeclared { continue }
        variables.append(variable)
        variableLocations.append(linked.variableLocations[index])
      }
      mergeExtended(linked.exported)
      for entry in linked.modules.entries { modules.set(entry.key, entry.value) }
      extended.append(linked)
    }
    constants =
      parsed.constants.filter { constant in
        !extendedConstants.contains { $0.name == constant.name }
          && !scope.symbols.has(constant.name)
      }.map {
        KeyedDeclaration(
          name: $0.name, arity: $0.arity, location: $0.location, key: getKey($0.name))
      } + extendedConstants
  }

  func getDeclarationKey(_ kind: SymbolKind, _ declaration: Declaration) -> String {
    kind == .constant ? getKey(declaration.name) : declaration.name
  }

  func getDeclarationSymbol(_ kind: SymbolKind, _ declaration: Declaration) -> ModuleSymbol {
    ModuleSymbol(
      kind: kind, arity: declaration.arity, range: declaration.location.range,
      key: getDeclarationKey(kind, declaration))
  }

  func exportDeclarations() {
    let firstDeclarations = OrderedMap<String, (index: Int, location: SourceLocation)>()
    for (index, item) in declarations.enumerated() {
      let first = firstDeclarations.get(item.declaration.name)
      if first == nil || isBefore(item.declaration.location, first!.location) {
        firstDeclarations.set(
          item.declaration.name, (index: index, location: item.declaration.location))
      }
    }
    for (index, item) in declarations.enumerated()
    where !bound.has(item.declaration.name)
      && firstDeclarations.get(item.declaration.name)?.index == index
    {
      exported.set(item.declaration.name, getDeclarationSymbol(item.kind, item.declaration))
    }
  }

  // SANY's OpDefNode for a RECURSIVE operator keeps the declared arity.
  func getDefinitionSymbol(_ definition: Definition) -> ModuleSymbol {
    let declared = firstRecursive.get(definition.name)
    return ModuleSymbol(
      kind: isTheoremDefinition(parsed, definition) ? .theorem : .definition,
      arity: declared != nil && isBefore(declared!.location, definition.location)
        ? declared!.arity : getArity(definition),
      params: getParamArities(definition), range: definition.location.range,
      functionArity: getFunctionArity(definition), key: getKey(definition.name))
  }

  func getRecursiveSymbol(_ declaration: Declaration) -> ModuleSymbol {
    ModuleSymbol(
      kind: .definition, arity: declaration.arity,
      params: [Int](repeating: 0, count: declaration.arity), range: declaration.location.range,
      key: getKey(declaration.name))
  }

  func getInstanceSymbol(_ instance: Instance, _ name: String) -> ModuleSymbol {
    let symbol = getInstanceBinding(instance)
    symbol.key = getKey(name)
    return symbol
  }

  var isParameterFree: Bool { constants.isEmpty && variables.isEmpty }

  func getVisibleModules() -> OrderedMap<String, LinkedModule> {
    let visibleModules = scope.modules.copy()
    for entry in modules.entries { visibleModules.set(entry.key, entry.value) }
    return visibleModules
  }

  func getLetModule(_ instance: Instance) -> LinkedModule? {
    guard let ownModule = parsed.modules.first(where: { $0.name == instance.module }) else {
      return getVisibleModules().get(instance.module)
    }
    return isBefore(ownModule.location, instance.location) ? modules.get(ownModule.name) : nil
  }

  /// The getInstance of getUnit.
  private func getInstancedModule(_ instance: Instance) throws -> InstancedModule {
    builder.locallyInstantiated.add(instance.module)
    let nested = getLetModule(instance)
    if nested == nil, let standardSymbols = try builder.getStandardSymbols(instance.module) {
      return InstancedModule(
        declarations: [],
        symbols: builder.getStandardInstanceSymbols(instance, standardSymbols) { symbol, _ in
          symbol.key!
        },
        instancer: parsed.name, getSubstitutionErrors: { _ in [] }, setSubstitutions: { _ in })
    }
    let linked = try nested ?? builder.getLinkedModule(instance.module, parsed.name)
    return InstancedModule(
      declarations: try builder.getSymbolTableOrdered(instance.module, linked.declarations),
      symbols: try builder.getSymbolTableSymbols(
        instance,
        builder.getInstanceSymbols(instance, linked.exported, linked.declarations) { symbol, _ in
          symbol.key!
        }),
      instancer: parsed.name,
      getSubstitutionErrors: { [builder] substitutionCount in
        builder.getSubstitutionErrors(instance, linked, substitutionCount)
      },
      setSubstitutions: { [builder] substitutions in
        builder.resolvedSubstitutions.set(builder.getInstanceKey(instance), substitutions)
      })
  }

  func getUnit(_ module: Module) -> ModuleResolution {
    // SANY keeps the first of two definitions of a name.
    let definitions = OrderedMap<String, Definition>()
    for definition in module.definitions.reversed() where isDefining(definition) {
      definitions.set(definition.name, definition)
    }
    return ModuleResolution(
      imported: visible, linkSymbol: { [builder] in _ = builder.getLinkedDefinition($0) },
      getInstance: { [self] in try getInstancedModule($0) }, bound: bound,
      definitions: definitions, getKey: { [self] in getKey($0) },
      isModuleKnown: { [self] name, location in
        name == parsed.name || builder.usedModules.has(name) || scope.modules.has(name)
          || parsed.modules.contains { $0.name == name && isBefore($0.location, location) }
      },
      instanced: instanced, reports: reports, warnings: scope.warnings,
      goalOperands: builder.goalOperands, goalSelections: builder.goalSelections,
      recursiveCount: scope.recursiveCount,
      nestedRecursion: nestedRecursion.entries.map(\.value))
  }

  func bindBefore(_ name: String, _ symbol: ModuleSymbol, _ location: SourceLocation) {
    if symbolsBefore.has(name) { return }
    symbolsBefore.set(name, symbol)
    boundLocations.set(name, location)
  }

  func bindDefinitionBefore(_ definition: Definition, _ location: SourceLocation) {
    if !pendingRecursive.has(definition.name) {
      bindBefore(definition.name, getDefinitionSymbol(definition), location)
      return
    }
    pendingRecursive.delete(definition.name)
    symbolsBefore.set(definition.name, getDefinitionSymbol(definition))
  }

  func isBoundBefore(_ name: String, _ location: SourceLocation) -> Bool {
    bound.has(name) || (boundLocations.get(name).map { isBefore($0, location) } ?? false)
  }

  /// The getAvailable that linkModule gives createModuleSubexpressions.
  private func getAvailable(_ name: String) -> Definition? {
    let key = visible.get(name)?.key
    guard let key, !builder.builtinAliases.has(key),
      let definition = builder.getLinkedDefinition(key)
    else { return scope.getDefinition(name) ?? builder.getLinkedDefinition(name) }
    let named = definition.copy()
    named.name = name
    if let copy = builder.instanceCopies.get(definition) { builder.instanceCopies.set(named, copy) }
    return named
  }

  /// The getStandardDefinition that linkModule gives createModuleSubexpressions.
  private func getNamedStandardDefinition(_ name: String) throws -> Definition? {
    guard let symbol = visible.get(name), symbol.kind == .definition else { return nil }
    let builtin = builder.builtinAliases.get(symbol.key!) ?? symbol.key!
    guard builder.builtins.has(builtin),
      let definition = try builder.getStandardDefinition(builtin)
    else { return nil }
    let named = definition.copy()
    named.name = name
    if definition.kind == .operatorDef {
      named.params =
        builder.createArgumentParams(symbol.arity - definition.params.count, symbol.params)
        + definition.params
    }
    return named
  }

  func getSubexpressions() throws -> (
    getAssumeProve: (String) -> Expression?,
    getDefinitionsBefore: (SourceLocation) throws -> Lookup,
    resolve: (OrderedSet<ObjectIdentifier>) throws -> Module
  ) {
    if let cachedSubexpressions { return cachedSubexpressions }
    let created = try createModuleSubexpressions(
      parsed,
      getLetInstanceExpansion(parsed) { [self] instance, lets, lookup in
        try builder.instantiateLocally(
          instance, lets, lookup, parsed.name, getLetModule(instance),
          { [self] name in
            isBoundBefore(name, instance.location) ? symbolsBefore.get(name)?.key : nil
          })
      },
      { [self] in getAvailable($0) },
      { [self] name in
        do { return try getNamedStandardDefinition(name) } catch {
          if builder.lookupError == nil { builder.lookupError = error }
          return nil
        }
      },
      builder.subexpressionRecords,
      { [self] name, location in
        bound.has(name)
          || parsed.instances.contains { instance in
            isBefore(instance.location, location)
              && (instance.name == name || instanced.get(instance)?.has(name) == true)
          }
          || declarations.contains {
            $0.declaration.name == name && isBefore($0.declaration.location, location)
          }
      })
    cachedSubexpressions = created
    return created
  }

  /// Runs what may use a lookup that cannot throw, and throws what the lookup met.
  private func withLookups<Result>(_ run: () throws -> Result) throws -> Result {
    let outer = builder.lookupError
    builder.lookupError = nil
    defer { builder.lookupError = outer }
    do {
      let result = try run()
      if let error = builder.lookupError { throw error }
      return result
    } catch { throw builder.lookupError ?? error }
  }

  func linkNested(_ nested: Module) throws {
    let visibleModules = getVisibleModules()
    let existing = visibleModules.get(nested.name)
    let redefinition = existing.flatMap { getModuleRedefinition(nested, $0.module) }
    if existing != nil && redefinition == nil { throw createModuleRedefinedError(nested) }
    scope.nested.items.append(nested)
    let report = ModuleReport(location: nested.location)
    reports.items.append(report)
    let getDefinitionBefore = try withLookups {
      try getSubexpressions().getDefinitionsBefore(nested.location)
    }
    var countedNames = Set(outerRecursive.map(\.name))
    let counted = recursiveDeclarations.map { declaration in
      let isTaken =
        coreSymbols.has(declaration.name)
        || isBoundBefore(declaration.name, declaration.location)
        || countedNames.contains(declaration.name)
      countedNames.insert(declaration.name)
      return RecursiveDeclaration(declaration: declaration, isTaken: isTaken)
    }
    let linked = try withLookups {
      try builder.linkModule(
        nested,
        ModuleScope(
          id: "\(scope.id)/\(nested.name)", isHidden: scope.isHidden,
          symbols: OrderedMap<String, ModuleSymbol>(
            symbolsBefore.entries.filter { !pendingRecursive.has($0.key) }),
          recursiveCount: getRecursiveCount(
            scope.recursiveCount, counted, nestedRecursion.entries.map(\.value),
            recursiveDefinitions, nested.location),
          getDefinition: { [scope] in getDefinitionBefore($0) ?? scope.getDefinition($0) },
          modules: visibleModules, nested: scope.nested, errors: report.errors,
          warnings: report.warnings, levelChecks: scope.levelChecks))
    }
    if let redefinition { report.errors.push(redefinition) }
    if existing == nil { modules.set(nested.name, linked) }
    nestedRecursion.set(ObjectIdentifier(nested), linked.recursion)
    for definition in linked.recursion.definitions {
      recursiveDefinitions.set(
        definition.name, (recursiveDefinitions.get(definition.name) ?? []) + [definition])
      bindDefinitionBefore(definition, nested.location)
    }
  }

  private func linkInstance(_ instance: Instance, _ instancingUnit: ModuleResolution) throws {
    let symbols = try builder.instantiate(
      instance, parsed, instancingUnit, isParameterFree, getVisibleModules().get(instance.module),
      symbolsBefore.copy())
    instanced.set(instance, try builder.getSymbolTableSymbols(instance, symbols))
    for (name, symbol) in symbols.entries where !symbolsBefore.has(name) {
      visible.set(name, symbol)
      if !instance.isLocal { exported.set(name, symbol) }
    }
    if let name = instance.name {
      if !instance.isLocal && !symbolsBefore.has(name) {
        let symbol = getInstanceSymbol(instance, name)
        builder.setParameterized(symbol.key!, !isParameterFree)
        exported.set(name, symbol)
      }
      bindBefore(name, getInstanceSymbol(instance, name), instance.location)
    }
    for (name, symbol) in symbols.entries { bindBefore(name, symbol, instance.location) }
  }

  private func linkUnits() throws {
    typealias LinkedUnit = (location: SourceLocation, link: () throws -> Void)
    let instancingUnit = getUnit(parsed)
    var units: [LinkedUnit] = declarations.map { item in
      (
        location: item.declaration.location,
        link: { [self] in
          bindBefore(
            item.declaration.name, getDeclarationSymbol(item.kind, item.declaration),
            item.declaration.location)
        }
      )
    }
    units += recursiveDeclarations.map { declaration in
      (
        location: declaration.location,
        link: { [self] in
          if !symbolsBefore.has(declaration.name) { pendingRecursive.add(declaration.name) }
          bindBefore(declaration.name, getRecursiveSymbol(declaration), declaration.location)
        }
      )
    }
    units += parsed.definitions.filter(isDefining).map { definition in
      (
        location: definition.location,
        link: { [self] in bindDefinitionBefore(definition, definition.location) }
      )
    }
    units += parsed.theorems.map { theorem in
      (
        location: theorem.location,
        link: { [self] in
          guard let goal = getTheoremGoal(theorem), let name = theorem.name else { return }
          bindBefore(
            name,
            ModuleSymbol(
              kind: .theorem, arity: 0, range: theorem.location.range, goal: goal,
              key: getKey(name)),
            theorem.location)
        }
      )
    }
    units += parsed.instances.map { instance in
      (
        location: instance.location,
        link: { [self] in try linkInstance(instance, instancingUnit) }
      )
    }
    units += parsed.modules.map { nested in
      (location: nested.location, link: { [self] in try linkNested(nested) })
    }
    for unit in try ArraySort.sort(units, { compareLocations($0.location, $1.location) }) {
      try unit.link()
    }
  }

  private func setDefinitions(_ unit: ModuleResolution, _ resolved: ResolvedModule) {
    for definition in unit.definitions.entries.map(\.value) {
      let key = getKey(definition.name)
      builder.definitions.set(key, definition)
      builder.setParameterized(key, !isParameterFree)
      if definition.kind == .operatorDef && isUnresolved(definition.body) {
        builder.unresolvedBodyKeys.add(key)
      }
    }
    for definition in resolved.boundDefinitions {
      let symbol = getDefinitionSymbol(definition)
      visible.set(definition.name, symbol)
      if !definition.isLocal { exported.set(definition.name, symbol) }
      if symbol.kind == .theorem, let range = symbol.range {
        builder.theorems.set(symbol.key!, range)
      }
    }
    for declaration in resolved.boundRecursive {
      let symbol = getRecursiveSymbol(declaration)
      builder.setParameterized(symbol.key!, !isParameterFree)
      builder.unresolvedBodyKeys.add(symbol.key!)
      visible.set(declaration.name, symbol)
      exported.set(declaration.name, symbol)
    }
  }

  private func setTheorems(_ resolved: ResolvedModule) throws {
    for theorem in resolved.boundTheorems {
      let key = getKey(theorem.name)
      builder.setParameterized(key, !isParameterFree)
      let body = try getSubexpressions().getAssumeProve(theorem.name)
      if let body, case .assumeProve(let statement) = theorem.goal.statement {
        let definition = Definition(
          kind: .operatorDef, name: theorem.name, body: body, isLocal: false, isRecursive: false,
          location: theorem.location)
        definition.statement = statement
        builder.definitions.set(key, definition)
      }
      let symbol = ModuleSymbol(
        kind: .theorem, arity: 0, params: [], range: theorem.location.range, goal: theorem.goal,
        key: key)
      if let range = symbol.range { builder.theorems.set(key, range) }
      visible.set(theorem.name, symbol)
      exported.set(theorem.name, symbol)
    }
  }

  private func createLinkedModule(_ module: Module, _ resolved: ResolvedModule) -> LinkedModule {
    let linked = LinkedModule(
      module: module, visible: visible, enclosing: scope.symbols, exported: exported,
      recursion: resolved.recursion)
    linked.constants = constants
    linked.variables = variables
    for symbol in scope.symbols.entries.map(\.value) {
      if symbol.kind == .constant { linked.levelConstants.set(symbol.key!, symbol.arity) }
      if symbol.kind == .variable { linked.levelVariables.add(symbol.key!) }
    }
    for constant in constants { linked.levelConstants.set(constant.key, constant.arity) }
    for variable in variables { linked.levelVariables.add(variable) }
    linked.variableLocations = variableLocations
    var extendedKeys: Set<String> = []
    linked.declarations =
      declarations.filter { !isBoundBefore($0.declaration.name, $0.declaration.location) }.map {
        KeyedDeclaration(
          name: $0.declaration.name, arity: $0.declaration.arity,
          location: $0.declaration.location, key: getDeclarationKey($0.kind, $0.declaration))
      }
      + extended.flatMap(\.declarations).filter {
        extendedKeys.insert($0.key).inserted && bound.get($0.name)?.key == $0.key
      }
    linked.modules = modules
    linked.extended = extended
    return linked
  }

  func link() throws -> LinkedModule {
    try linkExtended()
    bound = OrderedMap<String, ModuleSymbol>(visible.entries)
    exportDeclarations()
    symbolsBefore = OrderedMap(bound.entries)
    try linkUnits()
    let module = try withLookups { try getSubexpressions().resolve(OrderedSet()) }
    for instance in parsed.theorems.flatMap({ getProofInstances($0.proof) })
    where !getVisibleModules().has(instance.module) {
      if try builder.getStandardSymbols(instance.module) == nil {
        _ = try builder.getLinkedModule(instance.module, parsed.name)
      }
    }
    let unit = getUnit(module)
    let resolved = try withLookups { try resolveModule(module, unit, []) }
    scope.errors.push(contentsOf: resolved.errors)
    setDefinitions(unit, resolved)
    try setTheorems(resolved)
    let linked = createLinkedModule(module, resolved)
    if !builder.checkedModules.has(parsed.name) { builder.checkedModules.set(parsed.name, linked) }
    let sections = try addRecursiveSections(module, builder.recursiveSections) {
      [self] instance in
      let instancee = builder.checkedModules.get(instance.module)
      // Deviation from SANY: Generator#generateInstance shares a parameter-free module's OpDefNode (newOdn = odn), so an INSTANCE in a recursive section raises its level everywhere.
      return (instanced.get(instance)?.entries ?? []).compactMap { entry in
        entry.value.kind == .definition
          && (instance.isLocal || entry.value.key != instancee?.exported.get(entry.key)?.key)
          ? builder.getParsedDefinition(entry.value.key!, entry.key) : nil
      }
    }
    if builder.options.isSanyAccepted != true {
      let checks = splice(&builder.instanceChecks, firstCheck)
      scope.levelChecks.items.append(
        checkModuleLevels(
          module, sections, createLevelContext(module, linked), checks, builder.warnings, nil))
    }
    if !scope.isHidden { builder.linkOrder.append(linked) }
    return linked
  }

  private func createLevelContext(_ module: Module, _ linked: LinkedModule) -> LevelContext {
    LevelContext(
      module: module.name, constants: linked.levelConstants, variables: linked.levelVariables,
      getDefinition: { [builder, visible] symbol in
        builder.getParsedDefinition(visible.get(symbol)?.key ?? symbol, symbol)
      },
      getQualifiedName: { [builder, visible] symbol in
        builder.qualifiedNames.get(visible.get(symbol)?.key ?? symbol)
      },
      instances: builder.instanceLevels.instances, recursiveSections: builder.recursiveSections,
      checkedNodes: builder.checkedNodes, goalSelections: builder.goalSelections,
      statementLevels: builder.statementLevels)
  }
}
