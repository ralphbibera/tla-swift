/// tla-ts src/environment.ts, lines 1823-2261: the standard modules, the literals and the loading of modules

extension EnvironmentBuilder {
  @discardableResult
  func addStandardModule(_ name: String) throws -> (any Symbols)? {
    if let cached = standardExports.get(name) { return cached }
    guard
      let operators = try getStandardOperators(
        name, { [self] in print($0) }, runtime, options.files, options.overriddenModules)
    else { return nil }
    for dependency in standardDependencies.get(name) ?? [] { try addStandardModule(dependency) }
    let exported = OrderedMap<String, ModuleSymbol>()
    for extended in standardExtends.get(name) ?? [] {
      for entry in try addStandardModule(extended)?.entries ?? [] {
        exported.set(entry.key, entry.value)
      }
    }
    for builtin in operators {
      builtins.set(builtin.name, builtin)
      exported.set(
        builtin.name,
        ModuleSymbol(
          kind: .definition, arity: builtin.arity,
          params: standardLevels.get(builtin.name)?.formals.map(\.arity),
          range: getStandardRange(name, builtin.name, runtime.version)
            ?? exported.get(builtin.name)?.range,
          key: builtin.name))
    }
    standardExports.set(name, exported)
    return exported
  }

  func getStandardSymbols(_ name: String) throws -> (any Symbols)? {
    let innerDependencies = standardDependencies.get(name) ?? []
    if sourceStandardModules.contains(name) { return nil }
    for module in [name] + innerDependencies where try order.getLoadedSource(module) != nil {
      return nil
    }
    let symbols = try addStandardModule(name)
    if symbols != nil { useModule(name, innerDependencies) }
    if symbols != nil && innerDependencies.contains("Integers") {
      try addStandardModule("Integers")
    }
    return symbols
  }

  func rejectLiterals(_ expressions: [Expression], _ scope: OrderedMap<String, Module>) throws {
    for expression in expressions {
      if expression.kind == .decimal { throw createRealNumberError(expression) }
      if expression.kind == .number && !allowsWideIntegers
        && !(expression.value <= Double(maximumInteger)
          && expression.value >= Double(minimumInteger))
      {
        throw createBigNumberError(expression)
      }
      if expression.kind != .letIn {
        try rejectLiterals(getConstantChildren(expression), scope)
        continue
      }
      try rejectDefinitionLiterals(
        getConstantOrder(
          expression.definitions, expression.instances ?? [], expression.recursive ?? []),
        scope, false)
      try rejectLiterals([expression.body!], scope)
    }
  }

  func rejectDefinitionLiterals(
    _ units: [ConstantUnit], _ scope: OrderedMap<String, Module>, _ isInstanced: Bool
  ) throws {
    for unit in units {
      switch unit {
      case .definition(let definition):
        if isInstanced && definition.isLocal { continue }
        try rejectLiterals([getOpDefBody(definition)], scope)
      case .instance(let instance):
        if isInstanced && instance.isLocal { continue }
        if try !order.hasInstancedDefinition(instance.module) { continue }
        try rejectLiterals(instance.substitutions.map(\.expression), scope)
        if let instanced = scope.get(instance.module) {
          try rejectInstancedLiterals(instanced, scope)
        }
      }
    }
  }

  func rejectInstancedLiterals(_ module: Module, _ enclosing: OrderedMap<String, Module>) throws {
    let scope = getModuleScope(module, enclosing)
    for name in module.extends {
      if let extended = enclosing.get(name) { try rejectInstancedLiterals(extended, enclosing) }
    }
    try rejectDefinitionLiterals(getModuleConstantOrder(module), scope, true)
  }

  func rejectModuleLiterals(_ module: Module, _ enclosing: OrderedMap<String, Module>) throws {
    let scope = getModuleScope(module, enclosing)
    try rejectDefinitionLiterals(getModuleConstantOrder(module), scope, false)
    for inner in module.modules { try rejectModuleLiterals(inner, scope) }
    try rejectLiterals(
      module.assumptions.map(\.expression)
        + module.theorems.compactMap { theorem in
          if case .expression(let statement) = theorem.statement { return statement }
          return nil
        },
      scope)
  }

  func loadModule(_ name: String, _ importer: String) throws -> Module {
    var source =
      try order.getLoadedSource(name) ?? getSanyStandardModuleText(name, runtime.version)
    if source == nil, case .text(let text) = options.source { source = extractModule(text, name) }
    guard let source else { throw createMissingModuleError(name, importer) }
    let module = try order.parseFile(source, name)
    if module.name != name {
      throw createSanyError(
        [
          SanyError(
            location: "Unknown location",
            message:
              "File name '\(name)' does not match the name '\(module.name)' of the top level module it contains."
          )
        ],
        isFatal: true)
    }
    return module
  }

  func linkTopLevel(_ parsed: Module, _ isHidden: Bool = false) throws -> (
    linked: LinkedModule, closure: OrderedSet<String>
  ) {
    if let cycleStart = linking.firstIndex(of: parsed.name) {
      let cycle = (linking[cycleStart...] + [parsed.name]).map { "\($0).tla" }
      throw TlaSyntaxError(
        "Circular dependency among .tla files; dependency cycle is: \(cycle.joined(separator: " --> "))"
      )
    }
    let closure = OrderedSet<String>()
    let nested = SharedList<Module>()
    let errors = ErrorList()
    let levelChecks = SharedList<ModuleLevelCheck>()
    linking.append(parsed.name)
    loading.append(closure)
    let linked = try linkModule(
      parsed,
      ModuleScope(
        id: parsed.name, isHidden: isHidden, symbols: OrderedMap<String, ModuleSymbol>(),
        recursiveCount: RecursiveCount(declarations: [], closed: 0), getDefinition: { _ in nil },
        modules: OrderedMap(), nested: nested, errors: errors, warnings: warnings,
        levelChecks: levelChecks))
    loading.removeLast()
    linking.removeLast()
    uncheckedModules.append(parsed)
    let duplicate = nested.items.first { closure.has($0.name) }
    var redefinition: SanyError?
    if let duplicate {
      let loaded =
        try linkedModules.get(duplicate.name)?.module ?? loadModule(duplicate.name, parsed.name)
      redefinition = getModuleRedefinition(duplicate, loaded)
      if redefinition == nil { throw createModuleRedefinedError(duplicate) }
    }
    for error in errors.items + (redefinition.map { [$0] } ?? []) {
      if !semanticErrors.contains(where: { isSameSanyError($0, error) }) {
        semanticErrors.append(error)
      }
    }
    // SANY's Errors#addMessage drops a message it already has, such as an instantiated body's.
    if !isHidden && semanticErrors.isEmpty {
      var all = try collectSemanticErrors(levelChecks.items.flatMap(\.sections), warnings)
      for (index, check) in levelChecks.items.enumerated() {
        all += try check.check(index != levelChecks.items.count - 1)
      }
      var unique: [SanyError] = []
      for error in all where !unique.contains(where: { isSameSanyError($0, error) }) {
        unique.append(error)
      }
      for error in unique {
        semanticErrors.append(SanyError(location: error.location, message: error.message))
      }
    }
    if linking.isEmpty && !semanticErrors.isEmpty {
      throw createSanyError(semanticErrors, warnings: warnings.items)
    }
    if linking.isEmpty {
      for module in splice(&uncheckedModules, 0) { try rejectModuleLiterals(module, OrderedMap()) }
    }
    return (linked: linked, closure: closure)
  }

  func getLinkedModule(_ name: String, _ importer: String) throws -> LinkedModule {
    if let cached = linkedModules.get(name) {
      useModule(name, dependencies.get(name)?.items ?? [])
      return cached
    }
    let top = try linkSource(name, importer, false)
    linkedModules.set(name, top.linked)
    dependencies.set(name, top.closure)
    useModule(name, top.closure.items)
    return top.linked
  }

  func overrideWithJava(_ name: String, _ linked: LinkedModule) throws {
    let evaluateReplaced: EvaluateReplaced = { [replacedDefinitions] operatorName, args, context in
      let definition = replacedDefinitions.get(
        linked.visible.get(operatorName)?.key ?? operatorName)
      var operators: [OperatorValue?] = []
      for index in 0..<args.length {
        if case .object(let object) = args[index], let value = object as? OperatorValue {
          operators.append(value)
        } else {
          operators.append(nil)
        }
      }
      let expressions = operators.compactMap { $0?.expression as? Expression }
      guard let definition, definition.kind == .operatorDef, let context,
        args.length == definition.params.count
      else {
        throw TlaEvaluationError("No definition of \(operatorName) to fall back to")
      }
      var scope: Scope?
      if expressions.count == args.length {
        scope = try bindOperatorArguments(getDefinitionClosure(definition), expressions, context)
      } else {
        for (index, param) in definition.params.enumerated() {
          if let value = operators[index] {
            scope = Scope(name: param.name, binding: .operator(.value(value)), parent: scope)
          } else {
            scope = bindValue(scope, param.name, args[index])
          }
        }
      }
      return try evaluate(
        definition.body,
        Context(
          environment: context.environment, scope: scope, state: context.state,
          next: context.next, isKeepLazy: context.isKeepLazy, isPrimed: context.isPrimed))
    }
    let isAnnotated =
      annotatedOverrideModules.contains(name) || options.overriddenModules?.has(name) == true
    for builtin in try getJavaOverrides(
      name, { [self] in print($0) }, runtime, options.files, evaluateReplaced,
      { [order] in try order.getDeclarationOrder(.variable) }, options.overriddenModules,
      options.environmentVariables ?? OrderedMap()) ?? []
    {
      guard let symbol = linked.visible.get(builtin.name), symbol.kind == .definition else {
        continue
      }
      if symbol.arity != builtin.arity && isAnnotated { continue }
      let key = symbol.key!
      if let definition = definitions.get(key) { replacedDefinitions.set(key, definition) }
      builtins.set(key, builtin)
      definitions.delete(key)
    }
  }

  func linkSource(_ name: String, _ importer: String, _ isHidden: Bool) throws -> (
    linked: LinkedModule, closure: OrderedSet<String>
  ) {
    let top = try linkTopLevel(loadModule(name, importer), isHidden)
    try overrideWithJava(name, top.linked)
    return top
  }

  func getStandardSource(_ name: String) throws -> LinkedModule {
    if let cached = standardSources.get(name) { return cached }
    let linked = try linkSource(name, name, true).linked
    standardSources.set(name, linked)
    return linked
  }

  func getStandardDefinition(_ builtin: String) throws -> Definition? {
    let source = getStandardModule(builtin)
    let key: String?
    if let source, hasSanyStandardModule(source, runtime.version) {
      key = try getStandardSource(source).visible.get(builtin)?.key
    } else {
      key = builtin
    }
    return key.flatMap { replacedDefinitions.get($0) }
  }

  func createStandardAlias(
    _ name: String, _ key: String, _ params: [OperatorParam], _ forwarded: [OperatorParam],
    _ instance: Instance
  ) throws -> Definition {
    // Deviation from TLC: Tool#evalImplLetInKind binds a 0-arity LET definition to a LazyValue of its body, so a LET instance's copy of a 0-arity override runs SANY's placeholder body, such as Nat == {}, where the alias forwards to the Java override.
    let alias = createLocalAlias(name, key, params, forwarded, instance.location)
    alias.head = instance.head
    standardAliasBodies.items.append(alias.body)
    alias.standardDefinition = builtins.has(key) ? try getStandardDefinition(key) : nil
    return alias
  }

  // SANY substitutes for, arity-checks and reports missing an instanced module's declarations in its symbol table's hash order.
  func getSymbolTableOrdered(_ module: String, _ declarations: [KeyedDeclaration]) throws
    -> [Declaration]
  {
    let names = try order.getInstanceDeclarations(module)
    return sortByOrder(declarations) { names.firstIndex(of: $0.name) ?? -1 }.map {
      Declaration(name: $0.name, arity: $0.arity, location: $0.location)
    }
  }

  // SANY adds an instanced module's definitions, then its theorems, in its symbol table's hash order.
  func getSymbolTableSymbols(_ instance: Instance, _ symbols: any Symbols) throws -> any Symbols {
    var indexes: [String: Int] = [:]
    for (index, name) in try order.getInstanceDefinitions(instance.module).enumerated()
    where indexes[name] == nil {
      indexes[name] = index
    }
    let prefixLength = instance.name.map { $0.utf16.count + 1 } ?? 0
    return OrderedMap<String, ModuleSymbol>(
      sortByOrder(symbols.entries) {
        indexes[
          resolveSynonym(String(decoding: $0.key.utf16.dropFirst(prefixLength), as: UTF16.self))]
          ?? -1
      })
  }
}
