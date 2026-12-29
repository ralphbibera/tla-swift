/// tla-ts src/environment.ts, lines 2684-2957: instances inside a LET

extension EnvironmentBuilder {
  func instantiateLocally(
    _ instance: Instance, _ lets: [Definition], _ lookup: Lookup, _ instancer: String,
    _ nested: LinkedModule?, _ getResolvedKey: @escaping (_ name: String) -> String?
  ) throws -> [Definition] {
    let location = instance.location
    if nested == nil, let standardSymbols = try getStandardSymbols(instance.module) {
      guard let instanceName = instance.name else { return [] }
      return try standardSymbols.entries.map { entry in
        let forwarded = createArgumentParams(entry.value.arity, entry.value.params)
        return try createStandardAlias(
          "\(instanceName)!\(entry.key)", entry.value.key!, instance.params + forwarded, forwarded,
          instance)
      }
    }
    let linked = try nested ?? getLinkedModule(instance.module, instancer)
    let getOverride = createScopedOverrides(
      config, { linkedModules.get($0)?.visible }, copySources)
    let suffix = "#\(takeCopyNumber())"
    let declarations = linked.declarations
    let written = Instance(
      name: instance.name, params: instance.params, module: instance.module,
      substitutions: instance.substitutions.filter { item in
        declarations.contains { $0.name == item.name && $0.arity > 0 }
      },
      isLocal: instance.isLocal, location: instance.location, instanceRange: instance.instanceRange)
    written.definitionRange = instance.definitionRange
    written.head = instance.head
    let operatorSubstitutions = try withoutActuallyEscaping(lookup) { lookup in
      try resolveInstanceSubexpressions(
        written, { name in lets.first { $0.name == name } ?? lookup(name) }, subexpressionRecords
      ).substitutions
    }
    let explicitSubstitutions = OrderedMap<String, Expression>()
    for item in instance.substitutions + operatorSubstitutions {
      explicitSubstitutions.set(item.name, item.expression)
    }
    func getReplacement(_ declaration: KeyedDeclaration) -> Expression {
      if let explicit = explicitSubstitutions.get(declaration.name) { return explicit }
      let identifier = Expression(kind: .identifier, location: location)
      identifier.name = declaration.name
      return identifier
    }
    let instanceParamNames = Set(instance.params.map(\.name))
    func isParameterDependent(_ declaration: KeyedDeclaration) -> Bool {
      mentionsName(getReplacement(declaration), instanceParamNames)
    }
    let frame = declarations.isEmpty ? nil : getSubstitutionFrame(instance)
    let replacements = explicitSubstitutions.copy()
    let substitutionDefinitions = declarations.map { declaration -> Definition in
      let replacement = getReplacement(declaration)
      let substitution = getSubstitutionBody(replacement, declaration, location)
      replacements.set(declaration.name, replacement)
      let definition = Definition(
        kind: .operatorDef, name: "\(declaration.name)\(suffix)", body: substitution.body,
        isLocal: true, isRecursive: false, location: location)
      definition.params =
        (isParameterDependent(declaration) ? instance.params : []) + substitution.params
      definition.isLetSubstitute = true
      return definition
    }
    let copies = SharedList<Definition>()
    let localCopies = OrderedMap<String, InstanceCopy>()
    func createLocalSubstitution(_ declaration: KeyedDeclaration) -> Expression {
      let replacement = getReplacement(declaration)
      let builtin =
        replacement.kind == .identifier && replacement.resolution == nil
        ? replacement.name
        : replacement.kind == .operatorReference ? replacement.operatorName : nil
      if declaration.arity > 0, let builtin, builtins.has(builtin), !definitions.has(builtin) {
        return replacement
      }
      let isDependent = isParameterDependent(declaration)
      let name = "\(declaration.name)\(suffix)"
      if isDependent && declaration.arity > 0 {
        return getInstanceOperator(
          name, instance.params, declaration.arity, location, localResolution,
          subexpressionRecords.instanceArguments, subexpressionRecords.instanceOperators)
      }
      let substitution: Expression
      if isDependent {
        substitution = Expression(kind: .apply, location: location)
        substitution.operatorName = name
        substitution.args = createInstanceArguments(
          instance.params, location, subexpressionRecords.instanceArguments)
        substitution.resolution = substituteResolution
      } else {
        substitution = createLocalIdentifier(name, location)
      }
      untracedExpressions.add(substitution)
      return substitution
    }
    let keyed = OrderedMap<String, Expression>()
    for declaration in declarations {
      keyed.set(
        declaration.key,
        declaration.arity > 0
          ? getReplacement(declaration) : createLocalSubstitution(declaration))
    }
    let substitutes = InstanceSubstitutes(params: instance.params, substitutions: keyed)
    let localSubstitutions = OrderedMap<String, Expression>()
    for declaration in declarations {
      localSubstitutions.set(declaration.key, createLocalSubstitution(declaration))
    }
    let instantiation = createInstantiation(
      Instantiation(
        params: instance.params, substitutions: localSubstitutions,
        identitySubstitutions: Set(
          linked.constants.compactMap { constant in
            let replacement = getReplacement(constant)
            return replacement.kind == .identifier
              && getResolvedKey(replacement.name!) == constant.key ? constant.key : nil
          }),
        substitutedVariables: Set(linked.variables), variableRanges: getVariableRanges(linked),
        enabledSubstitutions: enabledSubstitutions, boundSubstitutions: boundSubstitutions,
        instanceArguments: subexpressionRecords.instanceArguments,
        instanceOperators: subexpressionRecords.instanceOperators,
        getDefinition: { [self] in getInstanceDefinition($0) },
        getOuterDefinition: { key in substitutionDefinitions.first { $0.name == key } },
        isSubstitutedConstant: { _ in false },
        isParameterized: { [self] in isKeyParameterized($0) },
        addDefinition: { [self] source, name, isExported, getCopy, create, _ in
          let key = "\(name)\(keySeparator)\(instance.module)\(suffix).\(copies.items.count)"
          let definition = create(key)
          let params = definition.kind == .operatorDef ? definition.params : []
          let copy: Definition
          if let override = getOverride(source, instance.params.count) {
            copy = createLocalAlias(
              key, override.source, params, Array(params.dropFirst(override.prefix)),
              definition.location)
          } else if definition.kind == .operatorDef {
            copy = definition.copy()
            copy.name = key
          } else {
            copy = createLocalFunction(definition, key)
          }
          let isTheorem = theorems.has(source)
          if isTheorem { copy.theoremRange = getInstanceRange(instance) }
          copies.items.append(copy)
          copySources.set(
            key,
            CopySource(
              source: source, prefix: instance.params.count, getCopy: getCopy, letCopies: copies))
          if isExported { exportedCopies.add(key) }
          if isTheorem { theorems.set(key, getInstanceRange(instance)) }
          if let instanceCopy = createInstanceCopy(source, instance.module, substitutes) {
            localCopies.set(key, instanceCopy)
          }
          return key
        },
        createName: { [self] in createName($0) }, originalNames: originalNames, isLocal: true))
    if let frame {
      setFrameSubstitutions(frame, instance.module, replacements) { name in
        !explicitSubstitutions.has(name) || instanceParamNames.contains(name)
          || getResolvedKey(name) != nil || lets.contains { $0.name == name }
      }
    }
    let declared = Set(declarations.map(\.name))
    var exported: [Definition] = []
    for entry in linked.exported.entries
    where !declared.contains(entry.key) && entry.value.kind != .instance {
      let name = instance.name.map { "\($0)!\(entry.key)" } ?? entry.key
      let sourceKey = entry.value.key!
      let key = instantiation.getKey(sourceKey, nil)
      let copy = copies.items.first { $0.name == key }
      if let definition = copy
        ?? getLinkedDefinition(key).map({ withInstanceParams($0, instance.params) })
      {
        let result =
          definition.kind == .operatorDef
          ? definition.copy() : createLocalFunction(definition, name)
        let instanceCopy =
          copy != nil
          ? localCopies.get(key) : createInstanceCopy(key, instance.module, substitutes)
        if let instanceCopy { localCopies.set(name, instanceCopy) }
        result.name = name
        result.head = instance.head
        if let override = getOverride(sourceKey, instance.params.count) {
          result.body =
            createLocalAlias(
              name, override.source, result.params,
              Array(result.params.dropFirst(override.prefix)), location
            ).body
        } else {
          result.body = withBoundFrames(
            result.body, frame.map { [$0] } ?? [], boundSubstitutions)
        }
        result.theoremRange = theorems.has(key) ? getInstanceRange(instance) : nil
        exported.append(result)
        continue
      }
      let ownParams = createArgumentParams(entry.value.arity, entry.value.params)
      if builtins.has(key) {
        localCopies.set(
          name,
          InstanceCopy(
            params: substitutes.params, substitutions: substitutes.substitutions,
            source: createLocalAlias(name, key, ownParams, ownParams, location),
            module: instance.module))
      }
      exported.append(
        try createStandardAlias(name, key, instance.params + ownParams, ownParams, instance))
    }
    if let range = instance.location.range {
      let replaced = OrderedMap<String, Expression>()
      for declaration in declarations {
        replaced.set(declaration.key, getReplacement(declaration))
      }
      letInstances.set(
        formatRange(range),
        LetInstance(
          params: instance.params, substitutions: replaced, copies: localCopies,
          getArgParams: { [self] in try instanceLevels.getArgParams(instance.module) },
          getSubstitutionNames: { [self] in
            getSubstitutedDeclarations(instance, declarations).map { "\($0.name)\(suffix)" }
          },
          substitutesCheck: getSubstitutesCheck(linked.exported)))
    }
    return substitutionDefinitions + copies.items + exported
  }
}
