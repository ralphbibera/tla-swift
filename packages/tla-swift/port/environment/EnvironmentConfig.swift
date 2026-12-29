/// tla-ts src/environment-config.ts, lines 498-727

private struct RootOverride {
  let source: String
  let prefix: Int
  let target: String?
}

extension ConfigApplication {
  private func setOperator(_ key: String, _ builtin: Builtin) {
    let definition = linked.definitions.get(key)
    if let definition = definition { configuredDefinitions.set(key, definition) }
    linked.builtins.set(key, builtin)
    linked.definitions.delete(key)
    constants.delete(key)
  }

  private func isConstant(_ item: ConfigName) -> Bool {
    item.module == nil && constantOrder.has(item.name)
  }

  private func setValue(_ item: ConfigName, _ configValue: ConfigValue, _ keys: [String]) throws {
    let isNormalized = isConstant(item)
    let value = try isNormalized ? toConstantValue(configValue) : toLiteralValue(configValue)
    if isNormalized { try markNormalized(value) }
    for key in keys {
      let arity = getKeyArity(key)
      if item.module == linked.root.module.name && arity == 0 {
        let definition = linked.definitions.get(key)
        // Deviation from TLC: TLC applies a [Mod] value to a <- or a config name only when the body is a literal.
        if let definition = definition, definition.kind == .operatorDef {
          bodyValues.set(definition.body, value)
          continue
        }
      }
      if arity == 0 {
        constants.set(key, value)
      } else {
        let builtin = Builtin(name: item.name, arity: arity, evaluate: { _, _ in value })
        builtin.isLazy = true
        setOperator(key, builtin)
      }
    }
  }

  private func setTable(_ table: ConfigTable) throws {
    let toRowValue: (ConfigValue) throws -> Value =
      isConstant(ConfigName(name: table.name, module: table.module))
      ? toConstantValue : toLiteralValue
    let rows: [(args: ValueArray, value: Value)] = try table.rows.map { row in
      (
        args: ValueArray(try row.args.map { try toRowValue($0) }),
        value: try toRowValue(row.value)
      )
    }
    for key in getScopedKeys(ConfigName(name: table.name, module: table.module)) {
      setOperator(key, createOperatorTable(table.name, getKeyArity(key), rows))
    }
  }

  fileprivate func setConstants() throws {
    let scopedKeys = getModuleEntryKeys(config, { self.linked.moduleSymbols.get($0) })
    for key in plainKeys.items + scopedKeys.items {
      let builtin = linked.builtins.get(key)
      if let builtin = builtin { linked.builtins.set(getCopyKey(key), builtin) }
      let definition = scopedKeys.has(key) ? linked.definitions.get(key) : nil
      if let definition = definition { linked.definitions.set(getCopyKey(key), definition) }
    }
    for entry in linked.javaValues {
      bodyValues.set(entry.body, entry.value)
    }
    constantOrder = OrderedSet()
    var visited: Set<ObjectIdentifier> = []
    for module in getModuleOrder(linked.root, &visited) {
      if module.constants.isEmpty { continue }
      for name in try linked.order.getDeclarationOrder(
        .constant, module === linked.root ? nil : module.module.name)
      {
        constantOrder.add(name)
      }
    }
    values = OrderedMap()
    for assignment in config.constants where assignment.args == nil {
      values.set("\(assignment.module ?? "")!\(assignment.name)", assignment)
    }
    for name in constantOrder {
      guard let target = overrides.get(name) else {
        let assignment = values.get("!\(name)")
        let table = tables.get("!\(name)")
        if let assignment = assignment {
          try setValue(
            ConfigName(name: assignment.name, module: assignment.module), assignment.value,
            getScopedKeys(ConfigName(name: assignment.name, module: assignment.module)))
        }
        if let table = table { try setTable(table) }
        continue
      }
      let forwarded = values.get("!\(target)")
      if let forwarded = forwarded {
        try setValue(ConfigName(name: name), forwarded.value, [getRootKey(name)])
      }
      for row in tables.get("!\(target)")?.rows ?? [] {
        for value in row.args + [row.value] {
          _ = try toConstantValue(value)
        }
      }
      let targetArity = getTargetArity(target)
      let arity = linked.root.constants.first { $0.name == name }?.arity
      if let targetArity = targetArity, targetArity != arity {
        throw createArityError(name, target)
      }
    }
    // Deviation from TLC: TLC's Java override of a builtin replaces a = [Mod] value or table on the same body.
    for assignment in values.entries.map(\.value) {
      if !isConstant(ConfigName(name: assignment.name, module: assignment.module)) {
        try setValue(
          ConfigName(name: assignment.name, module: assignment.module), assignment.value,
          getScopedKeys(ConfigName(name: assignment.name, module: assignment.module)))
      }
    }
    for table in tables.entries.map(\.value) {
      if !isConstant(ConfigName(name: table.name, module: table.module)) {
        try setTable(table)
      }
    }
    for substitution in lastSubstitutions {
      let assignment = values.get("!\(substitution.target)")
      if let assignment = assignment,
        !isConstant(ConfigName(name: substitution.name, module: substitution.module))
      {
        try setValue(
          ConfigName(name: substitution.name, module: substitution.module), assignment.value,
          getSubstitutedKeys(ConfigName(name: substitution.name, module: substitution.module)))
      }
    }
  }

  private func getUnsubstitutedKey(_ key: String) -> String {
    plainKeys.has(key) && linked.builtins.has(getCopyKey(key)) ? getCopyKey(key) : key
  }

  fileprivate func setSubstitutions() {
    for substitution in lastSubstitutions.filter({ !self.values.has("!\($0.target)") }) {
      let targetKey = getRootKey(substitution.target)
      let builtin = linked.builtins.get(targetKey)
      for key in getSubstitutedKeys(
        ConfigName(name: substitution.name, module: substitution.module))
      {
        if let builtin = builtin, builtin.arity > 0, getKeyArity(key) == 0 {
          let copy = Builtin(
            name: builtin.name, arity: 0, evaluate: builtin.evaluate,
            evaluateUnary: builtin.evaluateUnary, evaluateBinary: builtin.evaluateBinary)
          copy.isStateLevel = builtin.isStateLevel
          copy.isLevelConstant = builtin.isLevelConstant
          copy.isActionLevel = builtin.isActionLevel
          copy.isReplacedBodyAnalyzed = builtin.isReplacedBodyAnalyzed
          copy.isLazy = true
          copy.kept = builtin.kept
          copy.evaluateValues = builtin.evaluateValues
          copy.signature = builtin.signature
          setOperator(key, copy)
        } else {
          // Deviation from TLC: TLC applies a [Mod] <- only where an expression refers to the name, not to a definition the configuration names.
          substitutions.set(key, targetKey)
          if substitution.module == nil { rootSubstituted.add(key) }
        }
      }
    }
    for key in substitutions.entries.map(\.key) { constants.delete(key) }
    for body in linked.standardAliasBodies {
      if body.kind == .apply {
        body.operatorName = getUnsubstitutedKey(body.operatorName!)
      } else if body.kind == .identifier {
        body.name = getUnsubstitutedKey(body.name!)
      }
    }
  }

  private func getRootOverride(_ key: String, _ prefix: Int) -> RootOverride? {
    guard let copy = linked.copySources.get(key), !linked.exportedCopies.has(key) else {
      return nil
    }
    let copyPrefix = prefix + copy.prefix
    let override =
      rootOverridden.has(copy.source)
      ? RootOverride(
        source: copy.source,
        prefix: copyPrefix,
        target: rootSubstituted.has(copy.source) ? substitutions.get(copy.source) : nil)
      : getRootOverride(copy.source, copyPrefix)
    // Deviation from TLC: SpecProcessor#processConstantDefns caches a definition the target names in the empty context, so TLC reads it outside the instance if it cached it first.
    return override.map {
      RootOverride(
        source: $0.source, prefix: $0.prefix,
        target: $0.target.flatMap { copy.getCopy($0) })
    }
  }

  private func getRootAlias(
    _ definition: Definition, _ key: String, _ resolution: LocalResolution?
  ) -> Definition {
    guard let override = getRootOverride(key, 0) else { return definition }
    let params = definition.kind == .operatorDef ? definition.params : []
    if let target = override.target {
      return createLocalAlias(key, target, params, params, definition.location, resolution)
    }
    return createLocalAlias(
      key, override.source, params, Array(params.dropFirst(override.prefix)),
      definition.location)
  }

  private func applyLetOverrides() {
    let isLetOverridden = linked.copySources.entries.map(\.key).contains {
      !self.linked.definitions.has($0) && self.getRootOverride($0, 0) != nil
    }
    if isLetOverridden {
      func getLetAlias(_ definition: Definition) -> Definition {
        getRootAlias(definition, definition.name, localResolution)
      }
      func isEnclosing(_ definition: Definition, _ expression: Expression) -> Bool {
        var expressions = getDefinitionExpressions(definition)
        while let current = expressions.popLast() {
          if current === expression { return true }
          expressions.append(contentsOf: getChildren(current))
        }
        return false
      }
      func getAddedCopies(_ definitions: [Definition], _ expression: Expression) -> [Definition] {
        let names = Set(definitions.map { $0.name })
        var letCopies: [SharedList<Definition>] = []
        var seen = Set<ObjectIdentifier>()
        for definition in definitions {
          if let copies = linked.copySources.get(definition.name)?.letCopies {
            let id = ObjectIdentifier(copies)
            if seen.insert(id).inserted { letCopies.append(copies) }
          }
        }
        var result: [Definition] = []
        for copies in letCopies {
          result.append(
            contentsOf: copies.items.filter {
              !names.contains($0.name) && !isEnclosing($0, expression)
            })
        }
        return result
      }
      var visited = Set<ObjectIdentifier>()
      var pending: [Expression] = []
      for definition in linked.definitions.entries.map(\.value) {
        pending.append(contentsOf: getDefinitionExpressions(definition))
      }
      for assumption in linked.assumptions {
        pending.append(assumption.expression)
      }
      while let expression = pending.popLast() {
        if visited.contains(ObjectIdentifier(expression)) { continue }
        visited.insert(ObjectIdentifier(expression))
        if expression.kind == .letIn
          && expression.definitions.contains(where: { self.getRootOverride($0.name, 0) != nil })
        {
          var definitions = expression.definitions.map(getLetAlias)
          var added = getAddedCopies(definitions, expression)
          while !added.isEmpty {
            definitions.append(contentsOf: added.map(getLetAlias))
            added = getAddedCopies(definitions, expression)
          }
          expression.definitions = sortByDependencies(definitions)
        }
        for child in getChildren(expression) {
          pending.append(child)
        }
      }
    }
  }

  fileprivate func applyOverrides() {
    let getOverride = createScopedOverrides(
      config,
      { self.linked.moduleSymbols.get($0) },
      linked.copySources
    )
    rootOverridden = OrderedSet()
    for item in config.constants.map({ ConfigName(name: $0.name, module: $0.module) })
      + config.substitutions.map({ ConfigName(name: $0.name, module: $0.module) })
    {
      let symbol = item.module == nil ? linked.root.visible.get(item.name) : nil
      if let symbol = symbol, symbol.kind == .definition, let key = symbol.key {
        rootOverridden.add(key)
      }
    }
    for entry in linked.copySources.entries {
      let key = entry.key
      let copy = entry.value
      guard let definition = linked.definitions.get(key) else { continue }
      let override = getOverride(copy.source, copy.prefix)
      let params = definition.kind == .operatorDef ? definition.params : []
      let scoped: Definition
      if let override = override {
        scoped = createLocalAlias(
          key, override.source, params, Array(params.dropFirst(override.prefix)),
          definition.location)
      } else {
        scoped = definition
      }
      linked.definitions.set(key, getRootAlias(scoped, key, nil))
    }
    applyLetOverrides()
  }
}

func applyConfig(_ config: ModelConfig, _ linked: LinkedSpecification) throws -> AppliedConfig {
  let application = ConfigApplication(config, linked)
  try application.checkConfig()
  try application.setConstants()
  application.setSubstitutions()
  application.applyOverrides()
  for entry in linked.operatorConstants.entries {
    application.constants.set(entry.key, entry.value)
  }
  let overriddenOperatorConstants = OrderedMap<String, Declaration>()
  for constant in linked.root.constants {
    if constant.arity > 0 && application.substitutions.has(constant.key) {
      overriddenOperatorConstants.set(
        constant.key,
        Declaration(name: constant.name, arity: constant.arity, location: constant.location))
    }
  }
  return AppliedConfig(
    constants: application.constants,
    bodyValues: application.bodyValues,
    substitutions: application.substitutions,
    overriddenOperatorConstants: overriddenOperatorConstants,
    configuredDefinitions: application.configuredDefinitions
  )
}
