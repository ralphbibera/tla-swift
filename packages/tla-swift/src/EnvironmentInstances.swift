/// tla-ts src/environment.ts, lines 2263-2682: instances of a module

extension EnvironmentBuilder {
  // SANY infers a substitution for each declaration the instancing module resolves, in the order of the instanced module's symbol table, and appends the others.
  func setFrameSubstitutions(
    _ frame: Expression, _ module: String, _ replacements: OrderedMap<String, Expression>,
    _ isInferred: @escaping (_ name: String) -> Bool
  ) {
    let byName = OrderedMap<String, Substitution>()
    for entry in replacements.entries {
      byName.set(entry.key, Substitution(frame: frame, replacement: entry.value))
    }
    for entry in byName.entries {
      substitutedExpressions.set(entry.value.replacement, entry.value)
    }
    frameSubstitutions.set(frame) { [order] in
      // Linking the module already read these declarations, so this read cannot fail.
      let names = (try? order.getInstanceDeclarations(module)) ?? []
      let inferred = names.filter { byName.has($0) && isInferred($0) }
      return inferred.compactMap { byName.get($0) }
        + byName.entries.compactMap { inferred.contains($0.key) ? nil : $0.value }
    }
  }

  // SANY substitutes into the bodies of a module with parameters, or of any module a named instance substitutes for.
  func isSubstituted(
    _ instance: Instance, _ linked: LinkedModule, _ substitutionCount: Int, _ key: String
  ) -> Bool {
    instance.name == nil
      ? !linked.declarations.isEmpty && isKeyParameterized(key) : substitutionCount > 0
  }

  func getSubstitutionErrors(
    _ instance: Instance, _ linked: LinkedModule, _ substitutionCount: Int
  ) -> [SanyError] {
    guard let range = instance.location.range else { return [] }
    let failed = linked.exported.entries.map(\.value).filter {
      unresolvedBodyKeys.has($0.key!)
        && isSubstituted(instance, linked, substitutionCount, $0.key!)
    }
    return substitutionErrors.filter { error in failed.contains { $0.kind == error.kind } }
      .map { SanyError(location: formatRange(range), message: $0.message) }
  }

  func instantiate(
    _ instance: Instance, _ module: Module, _ unit: ModuleResolution, _ isParameterFree: Bool,
    _ nested: LinkedModule?, _ resolved: any Symbols
  ) throws -> any Symbols {
    if nested == nil, let standardSymbols = try getStandardSymbols(instance.module) {
      _ = try resolveSubstitutions(instance, [], resolved, module.name, unit)
      return getStandardInstanceSymbols(instance, standardSymbols) { [self] symbol, name in
        addOwnArgumentsAlias(symbol, name, instance.params, module.name, instance)
      }
    }
    let linked = try nested ?? getLinkedModule(instance.module, module.name)
    let declarations = linked.declarations
    let suffix = "#\(takeCopyNumber())"
    var renamed: [String: String] = [:]
    for param in instance.params { renamed[param.name] = "\(param.name)\(suffix)" }
    let substitutions = try resolveSubstitutions(
      resolveInstanceSubexpressions(
        instance,
        { [self] name in
          module.definitions.first { $0.name == name }
            ?? getLinkedDefinition(resolved.get(name)?.key ?? name)
        }, subexpressionRecords),
      getSymbolTableOrdered(instance.module, declarations), resolved, module.name, unit)
    resolvedSubstitutions.set(getInstanceKey(instance), substitutions)
    let report = ModuleReport(location: instance.location)
    report.errors.push(contentsOf: getSubstitutionErrors(instance, linked, substitutions.size))
    unit.reports.items.append(report)
    let params = instance.params.map { param in
      var copy = param
      copy.name = "\(param.name)\(suffix)"
      return copy
    }
    for param in params { instanceParams.add(param.name) }
    let replacements = OrderedMap<String, Expression>()
    for entry in substitutions.entries {
      replacements.set(entry.key, renameLocals(entry.value, renamed))
    }
    let keyed = OrderedMap<String, Expression>()
    for declaration in getSubstitutedDeclarations(instance, declarations) {
      if let replacement = replacements.get(declaration.name) {
        keyed.set(declaration.key, replacement)
      }
    }
    let substitutes = InstanceSubstitutes(params: params, substitutions: keyed)
    instanceChecks.append(
      InstanceLevelCheck(
        location: instance.location,
        check: { [self] in
          try instanceLevels.checkInstance(
            InstanceCheck(
              module: instance.module, instancer: module.name, scope: LevelScope(),
              substitutions: substitutions, location: instance.location))
        },
        substitutes: substitutes, substitutesCheck: getSubstitutesCheck(linked.exported)))
    let frame = declarations.isEmpty ? nil : getSubstitutionFrame(instance)
    if let frame {
      setFrameSubstitutions(frame, instance.module, replacements) { name in
        substitutions.get(name)?.location === instance.location
          || instance.params.contains { $0.name == name } || resolved.has(name)
      }
    }
    let instantiation = createInstantiation(
      Instantiation(
        params: params, substitutions: keyed,
        identitySubstitutions: Set(
          linked.constants.compactMap { constant in
            let replacement = keyed.get(constant.key)
            return replacement?.kind == .identifier && replacement?.name == constant.key
              ? constant.key : nil
          }),
        substitutedVariables: Set(
          linked.variables.filter { name in
            let replacement = substitutions.get(name)
            return
              !(replacement?.kind == .identifier && replacement?.name == name
              && resolved.get(name)?.kind == .variable)
          }),
        variableRanges: getVariableRanges(linked), enabledSubstitutions: enabledSubstitutions,
        boundSubstitutions: boundSubstitutions,
        instanceArguments: subexpressionRecords.instanceArguments,
        instanceOperators: subexpressionRecords.instanceOperators,
        getDefinition: { [self] in getInstanceDefinition($0) },
        getOuterDefinition: { key in module.definitions.first { unit.getKey($0.name) == key } },
        isSubstitutedConstant: { [self] key in
          let name = getKeyName(key)
          guard let symbol = resolved.get(name) else { return false }
          return symbol.kind == .constant && symbol.arity == 0 && symbol.key == key
            && substitutedNames.contains(name)
        },
        isParameterized: { [self] in isKeyParameterized($0) },
        addDefinition: { [self] source, name, isExported, getCopy, create, reservedKey in
          let key = reservedKey ?? createName("\(name)@\(module.name)")
          var definition = create(key)
          if instance.name != nil && declarations.isEmpty && definition.kind == .operatorDef {
            definition = definition.copy()
            definition.head = instance.head
          }
          definitions.set(key, definition)
          if theorems.has(source) { theorems.set(key, getInstanceRange(instance)) }
          if let copy = createInstanceCopy(source, instance.module, substitutes) {
            instanceCopies.set(definition, copy)
          }
          if !declarations.isEmpty { substitutedDefinitions.add(definition) }
          if let instanceName = instance.name {
            instanceNames.set(key, "\(instanceName)!\(instanceNames.get(source) ?? name)")
          }
          setParameterized(key, !isParameterFree)
          copySources.set(
            key,
            CopySource(
              source: source, prefix: instance.params.count, getCopy: getCopy, letCopies: nil))
          if isExported { exportedCopies.add(key) }
          return key
        },
        createName: { [self] in createName($0) }, originalNames: originalNames, frame: frame))
    func setInstanceNames(_ copy: String, _ name: String) {
      if !declarations.isEmpty {
        instanceActions.set(
          copy,
          InstanceAction(
            name: name, location: instance.location,
            head: instance.head ?? instance.instanceRange, body: frame?.location.range))
      }
      if instance.name != nil { qualifiedNames.set(copy, name) }
    }
    func addAliasCopy(_ key: String) -> String {
      let copy = createName("\(key)@\(module.name)")
      setParameterized(copy, !isParameterFree)
      unlinkedDefinitions.set(copy) { [self] in
        unlinkedDefinitions.delete(copy)
        _ = instantiation.getQualifiedKey(key, copy)
      }
      return copy
    }
    return getInstanceSymbols(instance, linked.exported, declarations) { [self] symbol, name in
      let key = symbol.key!
      if case .assumeProve? = symbol.goal?.statement,
        instance.name != nil || isKeyParameterized(key)
      {
        let theoremKey = createName(key)
        setParameterized(theoremKey, !isParameterFree)
        unlinkedDefinitions.set(theoremKey) { [self] in
          unlinkedDefinitions.delete(theoremKey)
          if instance.name == nil {
            _ = instantiation.getKey(key, theoremKey)
          } else {
            _ = instantiation.getQualifiedKey(key, theoremKey)
          }
          setInstanceNames(theoremKey, name)
        }
        return theoremKey
      }
      let copy: String
      if instance.name == nil {
        copy =
          instance.isLocal && symbol.arity == 0 && definitions.has(key)
          ? instantiation.getLocalKey(key) : instantiation.getKey(key, nil)
      } else if builtins.has(key) && !definitions.has(key) {
        copy = addOwnArgumentsAlias(symbol, name, params, module.name, instance, substitutes)
      } else if builtinAliases.has(key) {
        copy = addAliasCopy(key)
      } else {
        copy = instantiation.getQualifiedKey(key, nil)
      }
      if copy != key { setInstanceNames(copy, name) }
      if unresolvedBodyKeys.has(key) && !isSubstituted(instance, linked, substitutions.size, key) {
        unresolvedBodyKeys.add(copy)
      }
      return copy
    }
  }

  func getStandardInstanceSymbols(
    _ instance: Instance, _ standardSymbols: any Symbols,
    _ getKey: (_ symbol: ModuleSymbol, _ name: String) -> String
  ) -> any Symbols {
    instance.name == nil
      ? standardSymbols : getInstanceSymbols(instance, standardSymbols, [], getKey)
  }

  func getInstanceSymbols(
    _ instance: Instance, _ exported: any Symbols, _ declarations: [KeyedDeclaration],
    _ getKey: (_ symbol: ModuleSymbol, _ name: String) -> String
  ) -> any Symbols {
    let declared = Set(declarations.map(\.name))
    let symbols = OrderedMap<String, ModuleSymbol>()
    for (name, symbol) in exported.entries {
      let isParameterized = isKeyParameterized(symbol.key!)
      let isTheorem = symbol.kind == .theorem
      if declared.contains(name) { continue }
      // SANY reuses a theorem that a module with parameters got from one without, but never adds its name.
      if instance.name == nil
        && (symbol.kind == .instance
          || !(instance.isLocal || declarations.isEmpty || !isTheorem || isParameterized))
      {
        continue
      }
      let isInnerSubstituted =
        symbol.isSubstituted
        || (isTheorem && !declarations.isEmpty && (instance.name != nil || isParameterized))
      let copiedArity = symbol.params?.count ?? symbol.arity
      if let instanceName = instance.name {
        let qualified = "\(instanceName)!\(name)"
        let copy = ModuleSymbol(
          kind: symbol.kind, arity: copiedArity + instance.params.count,
          params: symbol.params.map { instance.params.map(\.arity) + $0 },
          range: instance.location.range,
          functionArity: declarations.isEmpty ? symbol.functionArity : nil, goal: symbol.goal,
          key: symbol.kind == .instance ? qualified : getKey(symbol, qualified))
        copy.sourceRange = symbol.sourceRange ?? (isParameterized ? nil : symbol.range)
        copy.isSubstituted = isInnerSubstituted
        copy.isCopiedTheorem = isTheorem
        symbols.set(qualified, copy)
        continue
      }
      let copy = ModuleSymbol(
        kind: symbol.kind,
        arity: instance.isLocal || isParameterized ? copiedArity : symbol.arity,
        params: symbol.params,
        range: instance.isLocal || isParameterized ? instance.location.range : symbol.range,
        functionArity: isParameterized ? nil : symbol.functionArity, goal: symbol.goal,
        key: getKey(symbol, name))
      // SANY copies what a LOCAL INSTANCE imports to the instance, but a copy from a module without parameters keeps the original's location.
      copy.sourceRange =
        symbol.sourceRange ?? (instance.isLocal && !isParameterized ? symbol.range : nil)
      copy.isSubstituted = isInnerSubstituted
      copy.isCopiedTheorem = isTheorem && (instance.isLocal || isParameterized)
      symbols.set(name, copy)
    }
    return symbols
  }

  func createArgumentParams(_ arity: Int, _ params: [Int]?) -> [OperatorParam] {
    (0..<max(arity, 0)).map { index in
      OperatorParam(
        name: getArgumentName(index),
        arity: params.flatMap { index < $0.count ? $0[index] : nil } ?? 0)
    }
  }

  // Deviation from TLC: TLC applies a Java override to the arguments of an instance with parameters too, which fails.
  func addOwnArgumentsAlias(
    _ symbol: ModuleSymbol, _ name: String, _ params: [OperatorParam], _ instancer: String,
    _ instance: Instance, _ copy: InstanceSubstitutes? = nil
  ) -> String {
    let location = instance.location
    let symbolKey = symbol.key!
    let key = createName("\(symbolKey)\(keySeparator)\(instancer)")
    builtinAliases.set(key, symbolKey)
    instanceNames.set(key, name)
    unlinkedDefinitions.set(key) { [self] in
      unlinkedDefinitions.delete(key)
      let ownParams = createArgumentParams(symbol.arity, symbol.params)
      let alias = createLocalAlias(key, symbolKey, params + ownParams, ownParams, location)
      alias.head = instance.head
      standardAliasBodies.items.append(alias.body)
      definitions.set(key, alias)
      if let copy {
        instanceCopies.set(
          alias,
          InstanceCopy(
            params: copy.params, substitutions: copy.substitutions,
            source: createLocalAlias(key, symbolKey, ownParams, ownParams, location),
            module: instance.module))
      }
    }
    return key
  }

  func getSubstitutionBody(
    _ replacement: Expression, _ declaration: KeyedDeclaration, _ location: SourceLocation
  ) -> (params: [OperatorParam], body: Expression) {
    if declaration.arity == 0 { return (params: [], body: replacement) }
    if replacement.kind == .lambda {
      return (
        params: replacement.params.map { OperatorParam(name: $0, arity: 0) },
        body: replacement.body!
      )
    }
    let params = createArgumentParams(declaration.arity, nil)
    let body = Expression(kind: .apply, location: location)
    body.operatorName =
      replacement.kind == .identifier
      ? replacement.name!
      : replacement.kind == .operatorReference ? replacement.operatorName! : declaration.name
    body.args = createLocalArguments(params, location)
    untracedExpressions.add(body)
    return (params: params, body: body)
  }
}
