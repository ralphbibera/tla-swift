/// tla-ts src/levels.ts, lines 2176-2380

extension LevelAnalyzer {
  func analyzeInstanced(_ definition: Definition, _ copy: InstanceCopy, _ scope: LevelScope) throws
    -> OperatorLevels
  {
    let instanced = try context.instances.getInstanced(copy)
    let source = instanced.source
    let formals = getFormals(definition)
    let rename = getFormalRenamer(formals, source.formals)
    let names = source.formals.map { rename($0.name) }
    let nonLeibnizNames =
      names.enumerated().filter { source.nonLeibniz.has($0.offset) }.map(\.element)
    let params =
      source.params.items
      + names.enumerated().filter { source.weights[$0.offset] == 1 }.map(\.element)
    let allParams = OrderedSet(source.allParams.items + nonLeibnizNames)
    // Deviation from SANY: tla-swift substitutes an instanced theorem's nonLeibnizParams as SubstInNode does, which APSubstInNode omits, so SANY accepts F(a) == I(a)!T for THEOREM T == w' = 0 and w <- a.
    let nonLeibnizParams = OrderedSet(source.nonLeibnizParams.items + nonLeibnizNames)
    let appliedParams = source.appliedParams.map { OrderedSet($0.items.map(rename)) }
    let requiredLeibnizArgs = source.requiredLeibnizArgs.entries.map { entry in
      var required = entry.value
      required.param = rename(required.param)
      return required
    }
    var constraints = source.constraints.entries
    for index in 0..<names.count {
      constraints.append((key: names[index], value: source.maxLevels[index]))
    }
    var argConstraints = source.argConstraints.entries
    for index in 0..<names.count {
      for position in 0..<source.minMaxLevels[index].count {
        argConstraints.append(
          (key: getArgumentKey(names[index], position), value: source.minMaxLevels[index][position])
        )
      }
    }
    var argParams: [ArgumentParam] = []
    for entry in source.argParams.entries {
      argParams.append(renameArgumentParam(entry.value, rename))
    }
    for operatorIndex in 0..<names.count {
      for paramIndex in 0..<names.count {
        for index in 0..<source.formals[operatorIndex].arity {
          if source.conditions.has(getConditionKey(operatorIndex, paramIndex, index)) {
            argParams.append(
              ArgumentParam(
                operator: names[operatorIndex], index: index, param: names[paramIndex]))
          }
        }
      }
    }
    let data = applySubstitutes(
      SubstitutedBody(
        level: source.level,
        isCorrect: source.isCorrect,
        params: params,
        allParams: allParams,
        nonLeibnizParams: nonLeibnizParams,
        appliedParams: appliedParams,
        requiredLeibnizArgs: requiredLeibnizArgs,
        source: SubstitutedSource(
          constraints: constraints, argConstraints: argConstraints, argParams: argParams)),
      try getSubstitutes(copy, scope),
      instanced.levels,
      copy.module)
    return toOperatorLevels(definition.name, formals, data)
  }

  func getGoalInstanced(_ names: [String], _ scope: LevelScope) -> Instanced? {
    var definition: Definition? = nil
    for index in 0..<names.count {
      if definition != nil { break }
      let name = names.prefix(names.count - index).joined(separator: "!")
      let candidate: Definition?
      if let entry = scope.get(name) {
        candidate = entry.kind == .letIn ? entry.definition : nil
      } else {
        candidate = context.getDefinition(name)
      }
      definition = candidate
    }
    guard let definition,
      let copy = letCopies.get(definition) ?? context.instances.getCopy(definition)
    else { return nil }
    return Instanced(definition: definition, copy: copy, params: [])
  }

  func analyzeSelected(
    _ selection: Expression, _ names: [String], _ args: [Expression], _ scope: LevelScope
  ) throws -> LevelData {
    guard let instanced = getGoalInstanced(names, scope) else {
      return try analyzeGoalSelection(selection, toOperands(args, scope), scope)
    }
    if selection.kind != .lambda {
      return try analyzeSubstituted(selection, instanced, scope)
    }
    let formals = instanced.copy.params
    let levels = try analyzeSubstituted(
      selection.body!, instanced, bindFormals(scope, formals))
    return applyDefined(
      toOperatorLevels("LAMBDA", formals, levels),
      try toOperands(args, scope))
  }

  func getSelectedInstance(_ substituted: Expression) throws -> Instanced {
    let selected = context.instances.getSelectedDefinition(substituted)
    var copy: InstanceCopy? = nil
    if let selected {
      copy = letCopies.get(selected.definition) ?? context.instances.getCopy(selected.definition)
    }
    guard let selected, let copy else { throw getMissingOriginalError(substituted) }
    return Instanced(definition: selected.definition, copy: copy, params: selected.params)
  }

  func analyzeSubstituted(_ target: Expression, _ instanced: Instanced, _ scope: LevelScope) throws
    -> LevelData
  {
    let copy = instanced.copy
    // SANY level-checks the instanced module before the selection, so the original keeps that check.
    let instancedLevels = try context.instances.getModuleLevels(copy.module)
    let original = try context.instances.getOriginal(copy, target)
    var renamed: [String: String] = [:]
    for param in instanced.params {
      let name = context.instances.getOriginalName(param)
      if let name { renamed[name] = param }
    }
    let names = renamed
    let renameFormal = getFormalRenamer(
      getFormals(instanced.definition),
      getFormals(copy.source))
    func rename(_ name: String) -> String { names[name] ?? renameFormal(name) }
    let params = original.params.items.map(rename)
    let allParams = OrderedSet(original.allParams.items.map(rename))
    let nonLeibnizParams = OrderedSet(original.nonLeibnizParams.items.map(rename))
    let appliedParams = original.appliedParams.map { OrderedSet($0.items.map(rename)) }
    let requiredLeibnizArgs = original.requiredLeibnizArgs.entries.map { entry in
      var required = entry.value
      required.param = rename(required.param)
      return required
    }
    var constraints: [(key: String, value: Int)] = []
    for entry in original.constraints.entries {
      constraints.append((key: rename(entry.key), value: entry.value))
    }
    var argConstraints: [(key: String, value: Int)] = []
    for entry in original.argConstraints.entries {
      let parameter = parseArgumentKey(entry.key)
      argConstraints.append(
        (key: getArgumentKey(rename(parameter.operator), parameter.index), value: entry.value))
    }
    var argParams: [ArgumentParam] = []
    for entry in original.argParams.entries {
      argParams.append(renameArgumentParam(entry.value, rename))
    }
    return applySubstitutes(
      SubstitutedBody(
        level: original.level,
        isCorrect: original.isCorrect,
        params: params,
        allParams: allParams,
        nonLeibnizParams: nonLeibnizParams,
        appliedParams: appliedParams,
        requiredLeibnizArgs: requiredLeibnizArgs,
        source: SubstitutedSource(
          constraints: constraints, argConstraints: argConstraints, argParams: argParams)),
      try getSubstitutes(copy, scope),
      instancedLevels,
      copy.module)
  }

  func findOriginal(
    _ expression: Expression, _ target: Expression, _ scope: LevelScope, _ instanced: Instanced?
  ) throws -> FoundOriginal? {
    if expression.location === target.location
      && (expression.kind != .lambda || target.kind == .lambda)
    {
      return FoundOriginal(expression: expression, scope: scope, instanced: instanced)
    }
    if expression.kind == .letIn {
      let entered = try enterLet(expression, scope)
      for definition in expression.definitions + entered.instanceUnits.flatMap(\.definitions) {
        let found = try findInDefinition(definition, target, entered.inner, instanced)
        if found != nil { return found }
      }
      return try findOriginal(expression.body!, target, entered.inner, instanced)
    }
    var found: FoundOriginal? = nil
    try forEachChild(expression) { child, bound in
      if found == nil {
        found = try findOriginal(
          child, target, bindFormals(scope, toFormals(bound)), instanced)
      }
    }
    return found != nil && getSubstitutedOccurrence(expression) != nil
      ? FoundOriginal(expression: expression, scope: scope, instanced: instanced) : found
  }

  func findInDefinition(
    _ definition: Definition, _ target: Expression, _ scope: LevelScope, _ instanced: Instanced?
  ) throws -> FoundOriginal? {
    let copy = letCopies.get(definition) ?? context.instances.getCopy(definition)
    return try findOriginal(
      getDefinitionBody(definition),
      target,
      bindFormals(scope, getFormals(definition)),
      copy.map { Instanced(definition: definition, copy: $0, params: []) } ?? instanced)
  }

  func analyzeOriginal(_ definition: Definition, _ target: Expression) throws -> LevelData {
    let found = try findInDefinition(definition, target, LevelScope(), nil)
    guard let found else {
      let original: Expression? =
        target.kind == .letIn && target.location.range == nil
        ? target.body
        : substitutionFrames.get(target)?.last(where: { !frameSubstitutions.has($0) })
      guard let original else { throw getMissingOriginalError(target) }
      return try analyzeOriginal(definition, original)
    }
    if let instanced = found.instanced {
      return try analyzeSubstituted(found.expression, instanced, found.scope)
    }
    return try analyze(found.expression, found.scope)
  }
}
