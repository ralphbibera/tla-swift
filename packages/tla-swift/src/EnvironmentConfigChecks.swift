/// tla-ts src/environment-config.ts, lines 219-497

extension ConfigApplication {
  func createDeclaredValues() throws {
    for assignment in config.constants {
      for argument in assignment.args ?? [] {
        try createModelValues(argument)
      }
      try createModelValues(assignment.value)
    }
  }

  func getRootKey(_ name: String) -> String {
    linked.rootKeys.get(name) ?? name
  }

  private func getScopedSymbol(_ item: ConfigName) -> ModuleSymbol? {
    let symbol = linked.moduleSymbols.get(item.module ?? "")?.get(item.name)
    return symbol?.kind == .definition ? symbol : nil
  }

  private func isDefined(_ name: String) -> Bool {
    guard let key = linked.rootKeys.get(name) else { return false }
    return linked.definitions.has(key) || linked.builtins.has(key) || declaredConstants.has(name)
  }

  func getSubstitutedKeys(_ item: ConfigName) -> [String] {
    if item.module == nil { return [getRootKey(item.name)] }
    guard let symbol = getScopedSymbol(item), let key = symbol.key else { return [] }
    // TLC sets a [Mod] entry on the definition's body, which its lookup reads only when no plain entry set the OpDefNode.
    return plainKeys.has(key)
      ? [getCopyKey(key)]
      : [key, getCopyKey(key)]
  }

  private func isJavaOverridden(_ key: String) -> Bool {
    if linked.javaValues.count == 0 { return false }
    guard let definition = linked.definitions.get(key) else { return false }
    return definition.kind == .operatorDef
      && linked.javaValues.contains { $0.body === definition.body }
  }

  func getScopedKeys(_ item: ConfigName) -> [String] {
    if item.module == nil { return isDefined(item.name) ? [getRootKey(item.name)] : [] }
    // TLC sets a Java override on the body after a [Mod] value or table, which it replaces.
    return getSubstitutedKeys(item).filter { !isJavaOverridden($0) }
  }

  func getKeyArity(_ key: String) -> Int {
    if let definition = linked.definitions.get(key), definition.kind == .operatorDef {
      return definition.params.count
    }
    return linked.root.constants.first { $0.key == key }?.arity
      ?? linked.builtins.get(key)?.arity
      ?? 0
  }

  private func addRows(_ isRoot: Bool) throws {
    for assignment in config.constants {
      guard let args = assignment.args, (assignment.module == nil) == isRoot else { continue }
      let tableKey = "\(assignment.module ?? "")!\(assignment.name)"
      var table =
        tables.get(tableKey)
        ?? ConfigTable(name: assignment.name, module: assignment.module, rows: [])
      if table.rows.count > 0 && table.rows[0].args.count != args.count {
        throw TlaConfigError(
          "The arity of the operator \(assignment.name) is inconsistent in the configuration file."
        )
      }
      table.rows.append(ConfigRow(args: args, value: assignment.value))
      tables.set(tableKey, table)
    }
  }

  func getTargetArity(_ target: String) -> Int? {
    let isAssigned = config.constants.contains {
      $0.module == nil && $0.name == target
    }
    if isAssigned { return nil }
    let targetKey = getRootKey(target)
    guard let definition = linked.definitions.get(targetKey) else { return nil }
    return definition.kind == .operatorDef ? definition.params.count : 0
  }

  private func isRootTheorem(_ name: String) -> Bool {
    linked.root.visible.get(name)?.kind == .theorem
  }

  private func checkTarget(
    _ name: String,
    _ target: String,
    _ others: OrderedMap<String, String>,
    _ arity: Int?
  ) throws {
    if others.has(target) { throw createReusedTargetError(target) }
    // TLC looks the target up in defns, which holds no theorem or assumption.
    if !isDefined(target)
      || (linked.root.visible.get(target)?.kind == .theorem && !linked.builtins.has(target))
    {
      throw TlaConfigError(
        "The configuration file substitutes for \(name) with the undefined identifier \(target)."
      )
    }
    let targetArity = getTargetArity(target)
    if let arity = arity, let targetArity = targetArity, targetArity != arity {
      throw createArityError(name, target)
    }
  }

  private func getOverrides(_ module: String?) -> OrderedMap<String, String> {
    let result = OrderedMap<String, String>()
    for substitution in lastSubstitutions where substitution.module == module {
      result.set(substitution.name, substitution.target)
    }
    return result
  }

  private func checkConstants() throws {
    try addRows(true)
    let assignedNames = OrderedSet(
      configNames
        .filter { $0.module == nil }
        .map { $0.name }
    )
    let unassigned = linked.root.constants
      .filter {
        !linked.operatorConstants.has($0.key) && !assignedNames.has($0.name)
      }
      .map { $0.name }
    if unassigned.count > 0 {
      let name =
        (try linked.order.getDeclarationOrder(.constant).first {
          unassigned.contains($0)
        }) ?? unassigned[0]
      throw TlaConfigError(
        "The constant parameter \(name) is not assigned a value by the configuration file."
      )
    }
    try addRows(false)
    let substitutionMap = OrderedMap<String, ConfigSubstitution>()
    for substitution in config.substitutions {
      substitutionMap.set(
        "\(substitution.module ?? "")!\(substitution.name)",
        substitution
      )
    }
    lastSubstitutions = substitutionMap.entries.map(\.value)
  }

  private func checkRootOverrides() throws {
    overrides = getOverrides(nil)
    if overrides.size > 0 {
      var hasRootOverrideIssue = false
      for entry in overrides.entries {
        let name = entry.key
        let target = entry.value
        let isDeclaredConstant = declaredConstants.has(name)
        var visibleDefArity: Int? = nil
        var isVisibleDefinition = false
        if !isDeclaredConstant {
          let visibleSymbol = linked.root.visible.get(name)
          isVisibleDefinition = visibleSymbol?.kind == .definition
          visibleDefArity = visibleSymbol?.arity
        }
        if !isDeclaredConstant && !isVisibleDefinition {
          hasRootOverrideIssue = true
          break
        }
        if overrides.has(target)
          || !isDefined(target)
          || (isRootTheorem(target) && !linked.builtins.has(target))
        {
          hasRootOverrideIssue = true
          break
        }
        let targetArity = getTargetArity(target)
        let arity = isDeclaredConstant ? nil : visibleDefArity
        if let arity = arity, let targetArity = targetArity, targetArity != arity {
          hasRootOverrideIssue = true
          break
        }
      }
      if hasRootOverrideIssue {
        for name in try linked.order.getDeclarationOrder(.constant) {
          if let target = overrides.get(name) {
            try checkTarget(name, target, overrides, nil)
          }
        }
        let rootDefinitions = try linked.order.getDefinitionOrder(nil)
          .filter { linked.root.visible.get($0)?.kind == .definition }
        for name in rootDefinitions {
          if let target = overrides.get(name) {
            try checkTarget(name, target, overrides, linked.root.visible.get(name)?.arity)
          }
        }
        let missing = getHashtableOrder(overrides.entries.map(\.key)).first {
          !declaredConstants.has($0) && !rootDefinitions.contains($0)
        }
        if let missing = missing { throw createMissingError(missing) }
      }
    }
  }

  private func checkModuleOverrides() throws {
    for module in linked.moduleSymbols.entries.map(\.key) {
      let moduleOverrides = getOverrides(module)
      if moduleOverrides.size == 0 { continue }
      var hasModuleOverrideIssue = false
      for entry in moduleOverrides.entries {
        let name = entry.key
        let target = entry.value
        let scoped = getScopedSymbol(ConfigName(name: name, module: module))
        guard let scoped = scoped else {
          hasModuleOverrideIssue = true
          break
        }
        if moduleOverrides.has(target)
          || !isDefined(target)
          || (linked.root.visible.get(target)?.kind == .theorem && !linked.builtins.has(target))
        {
          hasModuleOverrideIssue = true
          break
        }
        let targetArity = getTargetArity(target)
        if let targetArity = targetArity, targetArity != scoped.arity {
          hasModuleOverrideIssue = true
          break
        }
      }
      if hasModuleOverrideIssue {
        let definitions = try linked.order
          .getDefinitionOrder(module == linked.root.module.name ? nil : module)
          .filter { getScopedSymbol(ConfigName(name: $0, module: module)) != nil }
        for name in definitions {
          if let target = moduleOverrides.get(name) {
            try checkTarget(
              name, target, moduleOverrides,
              getScopedSymbol(ConfigName(name: name, module: module))?.arity)
          }
        }
        let moduleMissing = getHashtableOrder(moduleOverrides.entries.map(\.key)).first {
          !definitions.contains($0)
        }
        if let moduleMissing = moduleMissing { throw createMissingError(moduleMissing) }
      }
    }
    let unknownModule = getHashtableOrder(config.substitutions.compactMap { $0.module }).first {
      !linked.moduleSymbols.has($0)
    }
    if let unknownModule = unknownModule {
      throw TlaConfigError(
        "In the configuration file, the module name \(unknownModule) is not a module in the specification."
      )
    }
  }

  func checkConfig() throws {
    try createDeclaredValues()
    declaredConstants = OrderedSet(linked.root.constants.map { $0.name })
    plainKeys = OrderedSet(
      configNames
        .filter { $0.module == nil && isDefined($0.name) }
        .map { getRootKey($0.name) }
    )
    try checkConstants()
    try checkRootOverrides()
    try checkModuleOverrides()
  }
}

extension ConfigApplication {
  fileprivate var configNames: [ConfigName] {
    config.constants.map { ConfigName(name: $0.name, module: $0.module) }
      + config.substitutions.map { ConfigName(name: $0.name, module: $0.module) }
  }
}
