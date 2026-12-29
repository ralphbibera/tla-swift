/// tla-ts src/levels.ts, lines 1540-1710

extension LevelAnalyzer {
  func getInstanceArgParams(
    _ instance: LetInstance, _ scope: LevelScope
  ) throws -> [(key: String, value: ArgumentParam)] {
    let operands = try getSubstitutes(instance, scope)
    func getParams(_ param: String) -> [String] {
      operands.get(param)?.data.params.items ?? [param]
    }
    var entries: [(key: String, value: ArgumentParam)] = []
    for entry in try instance.getArgParams().entries {
      let parameter = entry.value
      guard let operand = operands.get(parameter.`operator`) else {
        entries.append(entry)
        continue
      }
      if let declared = operand.asDeclared {
        for param in getParams(parameter.param) {
          entries.append(
            (
              key: getArgumentParamKey(declared.name, parameter.index, param),
              value: ArgumentParam(
                operator: declared.name, index: parameter.index, param: param)
            ))
        }
      }
    }
    for entry in operands.entries {
      entries.append(contentsOf: entry.value.data.argParams.entries)
    }
    return entries.filter { entry in
      instance.params.allSatisfy {
        $0.name != entry.value.`operator` && $0.name != entry.value.param
      }
    }
  }

  func enterLet(
    _ expression: Expression, _ scope: LevelScope
  ) throws -> (
    instances: [LetInstance], inner: LevelScope,
    instanceUnits: [(location: SourceLocation, definitions: [Definition])]
  ) {
    let instances = try (expression.instances ?? []).compactMap {
      try context.instances.getLetInstance($0)
    }
    for instance in instances {
      for definition in expression.definitions {
        if let copy = instance.copies.get(definition.name) {
          letCopies.set(definition, copy)
        }
      }
    }
    let inner = createLetScope(expression, scope)
    var instanceUnits: [(location: SourceLocation, definitions: [Definition])] = []
    for instance in expression.instances ?? [] {
      if try context.instances.getLetInstance(instance) != nil { continue }
      instanceUnits.append(
        (
          location: instance.location,
          definitions: try addInstanceDefinitions(context.instances, instance, inner)
        ))
    }
    return (instances: instances, inner: inner, instanceUnits: instanceUnits)
  }

  func analyzeLet(_ expression: Expression, _ scope: LevelScope) throws -> LevelData {
    let entered = try enterLet(expression, scope)
    if expression.recursive != nil {
      for section in try getRecursiveSections(scope, .letIn(expression)) {
        try checkRecursiveSection(section.members)
      }
    }
    var substituted: [String: LetInstance] = [:]
    for instance in entered.instances {
      for name in instance.getSubstitutionNames() { substituted[name] = instance }
    }
    func analyzeSubstitutes(_ instance: LetInstance) throws -> [OperatorLevels] {
      try instance.getSubstitutionNames().map { name in
        guard let definition = expression.definitions.first(where: { $0.name == name }) else {
          throw TlaSyntaxError("Cannot find the LET instance's substitute \(name)")
        }
        return try analyzeDefinition(definition, entered.inner)
      }
    }
    var checked: Set<ObjectIdentifier> = []
    let written: [Definition]
    if entered.instanceUnits.isEmpty {
      written = expression.definitions
    } else {
      written = try ArraySort.sort(
        expression.definitions.map { (location: $0.location, definitions: [$0]) }
          + entered.instanceUnits,
        { compareLocations($0.location, $1.location) }
      ).flatMap(\.definitions)
    }
    var definitions: [OperatorLevels] = []
    for definition in written {
      guard let instance = substituted[definition.name] else {
        definitions.append(try analyzeDefinition(definition, entered.inner))
        continue
      }
      if instance.substitutesCheck == .instance || checked.contains(ObjectIdentifier(instance)) {
        continue
      }
      checked.insert(ObjectIdentifier(instance))
      definitions.append(contentsOf: try analyzeSubstitutes(instance))
    }
    let body = try analyze(expression.body!, entered.inner)
    let instancer = context.module
    var checkedSubstitutes: [OperatorLevels] = []
    var hasInstanceErrors = false
    for instance in expression.instances ?? [] {
      let letInstance = try context.instances.getLetInstance(instance)
      let substitutes =
        letInstance?.substitutesCheck == .instance ? try analyzeSubstitutes(letInstance!) : []
      guard let instancer else {
        checkedSubstitutes.append(contentsOf: substitutes)
        continue
      }
      let instanceSubstitutes =
        letInstance != nil ? nil : try context.instances.getSubstitutes(instance)
      if let instanceSubstitutes {
        _ = try getSubstitutes(instanceSubstitutes, entered.inner)
      }
      let instantiation = try context.instances.checkInstantiation(
        instance, instancer, entered.inner)
      errors.append(contentsOf: instantiation)
      if !instantiation.isEmpty { hasInstanceErrors = true }
      checkedSubstitutes.append(contentsOf: substitutes)
    }
    definitions.append(contentsOf: checkedSubstitutes)
    var required = addRequiredLeibnizArgs(nil, body.requiredLeibnizArgs.entries.map(\.value))
    for levels in definitions {
      required = addRequiredLeibnizArgs(
        required,
        levels.requiredLeibnizArgs.entries.map(\.value).filter { argument in
          levels.formals.allSatisfy { $0.name != argument.param }
        }
      )
    }
    let data = LevelData(
      level: body.level,
      isCorrect: body.isCorrect
        // SANY applies a selection's LAMBDA, and an application's level-correctness leaves out its operator's.
        && definitions.allSatisfy { $0.isCorrect || $0.name == selectionName }
        && !hasInstanceErrors,
      params: OrderedSet(body.params),
      constraints: body.constraints.copy(),
      argConstraints: body.argConstraints.copy(),
      argParams: body.argParams.copy(),
      allParams: body.allParams,
      // Deviation from SANY: tla-swift keeps a LET body's nonLeibnizParams, which LetInNode#levelCheck drops, so SANY accepts F(a) == LET L == 1 IN ENABLED (x' = a) for an operator constant.
      nonLeibnizParams: body.nonLeibnizParams,
      appliedParams: body.appliedParams,
      requiredLeibnizArgs: required ?? noRequiredLeibnizArgs
    )
    for instance in entered.instances {
      for entry in try getInstanceArgParams(instance, entered.inner) {
        data.argParams.set(entry.key, entry.value)
      }
    }
    for levels in definitions { mergeConstraints(data, levels) }
    return data
  }

  func reportSince(_ start: Int, _ range: SourceRange?, _ data: LevelData) -> LevelData {
    if messages.count == start { return data }
    let isLevelCorrect = messages[start...].allSatisfy { $0.kind == .leibniz }
    if let range {
      for item in splice(&messages, start) {
        errors.append(
          SanyError(
            location: formatRange(range),
            message: "\(item.message).",
            code: item.kind == .level ? item.code : nil
          ))
      }
    }
    return isLevelCorrect ? data : data.with(isCorrect: false)
  }

  func reportAt(_ range: SourceRange?, _ getData: () throws -> LevelData) throws -> LevelData {
    let start = messages.count
    return reportSince(start, range, try getData())
  }

  func analyze(_ expression: Expression, _ scope: LevelScope) throws -> LevelData {
    let start = messages.count
    let labels = labelChecks
    let data = reportSince(
      start, expression.location.range, try analyzeNode(expression, scope))
    if labelChecks == labels || expression.kind == .label { return data }
    let isCorrect = checkedNodes.get(expression)
    if isCorrect == nil { checkedNodes.set(expression, data.isCorrect) }
    if let isCorrect, isCorrect != data.isCorrect { return data.with(isCorrect: isCorrect) }
    return data
  }
}
