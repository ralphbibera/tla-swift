/// tla-ts src/levels.ts, lines 2829-3107

extension LevelAnalyzer {
  func analyzeStatement(_ statement: TheoremStatement) throws -> LevelData {
    let cached = statementLevels.get(statement.object)
    if let cached { return cached }
    let data: LevelData
    switch statement {
    case .assumeProve(let assumeProve):
      data = try analyzeAssumeProve(assumeProve, LevelScope(), self)
    case .expression(let expression):
      data = try analyze(expression, LevelScope())
    }
    statementLevels.set(statement.object, data)
    return data
  }

  func getDefinitionLevels(_ name: String, _ definition: Definition) throws -> OperatorLevels {
    if !context.recursiveSections.has(definition),
      let prepared = try context.getPreparedLevels?(name)
    {
      return prepared
    }
    return try analyzeDefinition(definition, LevelScope())
  }

  func analyzeDefinition(_ definition: Definition, _ scope: LevelScope) throws -> OperatorLevels {
    let members = context.recursiveSections.get(definition)
    if let members { try checkRecursiveSection(members) }
    let cached = definitionLevels.get(definition)
    if let cached, staleDefinitions.remove(ObjectIdentifier(definition)) == nil { return cached }
    let prior = cached ?? createPlaceholder(definition, temporalLevel, 0)
    definitionLevels.set(definition, prior)
    let copy = letCopies.get(definition) ?? context.instances.getCopy(definition)
    // Deviation from SANY: ThmOrAssumpDefNode#levelCheck assigns each weight to itself, so SANY levels I(x)!T without x, where tla-swift weighs x as for I(x)!D.
    let levels: OperatorLevels
    if let copy {
      levels = try analyzeInstanced(definition, copy, scope)
    } else if let statement = definition.statement {
      levels = toOperatorLevels(
        definition.name, [], try analyzeStatement(.assumeProve(statement)))
    } else if definition.kind == .operatorDef && scope.size == 0 && members == nil
      && foreignParams.size == 0, let constant = try analyzeConstantOperator(definition)
    {
      levels = constant
    } else {
      levels = try analyzeOperator(
        definition.name, getFormals(definition), getDefinitionBody(definition), scope, definition)
    }
    let isInSection = sectionBodies.has(definition)
    if isInSection { sectionBodies.set(definition, levels) }
    if cached == nil && !isInSection {
      definitionLevels.set(definition, levels)
      return levels
    }
    let merged = levels.copy()
    merged.level = max(prior.level, levels.level)
    merged.params = OrderedSet(prior.params.items + levels.params.items)
    merged.argParams = prior.argParams.copy()
    for entry in levels.argParams.entries { merged.argParams.set(entry.key, entry.value) }
    merged.maxLevels = levels.maxLevels.enumerated().map {
      min($0.element, prior.maxLevels[$0.offset])
    }
    merged.weights = levels.weights.enumerated().map {
      max($0.element, prior.weights[$0.offset])
    }
    merged.nonLeibniz = OrderedSet(prior.nonLeibniz.items + levels.nonLeibniz.items)
    merged.allParams = OrderedSet(prior.allParams.items + levels.allParams.items)
    merged.nonLeibnizParams = OrderedSet(
      prior.nonLeibnizParams.items + levels.nonLeibnizParams.items)
    merged.appliedParams = isInSection ? nil : levels.appliedParams
    definitionLevels.set(definition, merged)
    return merged
  }

  func isClosedName(_ name: String, _ bound: [String], _ scope: LevelScope) -> Bool {
    if bound.contains(name) { return true }
    let entry = scope.get(name)
    if let entry { return entry.kind == .formal }
    return context.constants.has(name) || context.variables.has(name)
      || (context.getDefinition(name) == nil && coreSignatures.has(name))
  }

  func isClosed(_ expression: Expression, _ bound: [String], _ scope: LevelScope) -> Bool {
    switch expression.kind {
    case .identifier:
      return isClosedName(expression.name!, bound, scope)
    case .operatorReference:
      return isClosedName(expression.operatorName!, bound, scope)
    case .apply:
      if !isClosedName(expression.operatorName!, bound, scope) { return false }
    case .lambda, .letIn, .selection, .subexpression, .enabledVariable:
      return false
    default:
      break
    }
    var isEveryChildClosed = true
    forEachChild(expression) { child, names in
      if isEveryChildClosed { isEveryChildClosed = isClosed(child, bound + names, scope) }
    }
    return isEveryChildClosed
  }

  func isClosedDefinition(_ member: SectionMember) -> Bool {
    let definition = member.definition
    return definition.statement == nil
      && !letCopies.has(definition)
      && context.instances.getCopy(definition) == nil
      && isClosed(
        getDefinitionBody(definition),
        getFormals(definition).map { formal in formal.name },
        member.scope)
  }

  func setSectionAppliedParams(_ members: SectionMembers) throws {
    let bindings = OrderedMap<String, [ScopeEntry?]>()
    for member in members.items {
      for name in try analyzeDefinition(member.definition, member.scope).allParams {
        let entry = member.scope.get(name)
        let isBound: Bool
        if let entry {
          isBound = entry.kind == .formal
        } else {
          isBound = context.constants.has(name) || context.variables.has(name)
        }
        let entries = bindings.get(name)
        if !isBound || (entries?.contains { $0 === entry } == true) { continue }
        if entries != nil {
          var updated = entries!
          updated.append(entry)
          bindings.set(name, updated)
        } else {
          bindings.set(name, [entry])
        }
      }
    }
    for member in members.items {
      let body = sectionBodies.get(member.definition) ?? nil
      if body == nil { continue }
      let stored = try analyzeDefinition(member.definition, member.scope)
      if isClosedDefinition(member) {
        let changed = stored.copy()
        changed.appliedParams = OrderedSet(
          body!.appliedParams?.items
            ?? (body!.params.items
              + body!.formals.enumerated()
              .filter { body!.weights[$0.offset] == 1 }
              .map { $0.element.name }))
        definitionLevels.set(member.definition, changed)
        continue
      }
      let appliedParams = OrderedSet(stored.formals.map { formal in formal.name })
      for entry in bindings.entries {
        let name = entry.key
        if entry.value.contains(where: { $0 === member.scope.get(name) }) {
          appliedParams.add(name)
        }
      }
      let changed = stored.copy()
      changed.appliedParams = appliedParams
      definitionLevels.set(member.definition, changed)
    }
  }

  func checkPrimedArguments(_ members: [SectionMember]) throws {
    for member in members {
      guard member.definition.isRecursive, let range = member.definition.location.range else {
        continue
      }
      for (index, level) in try analyzeDefinition(member.definition, member.scope).maxLevels
        .enumerated()
      {
        if level >= actionLevel { continue }
        errors.append(
          SanyError(
            location: formatRange(range),
            message:
              "Argument \(index + 1) of recursive operator \(resolveSynonym(member.definition.name)) is primed"
          ))
      }
    }
  }

  func checkRecursiveSection(_ members: SectionMembers) throws {
    if members.items.contains(where: { sectionBodies.has($0.definition) }) { return }
    for member in members.items { sectionBodies.set(member.definition, nil) }
    let recursive = members.items.filter { member in member.definition.isRecursive }
    for member in recursive {
      definitionLevels.set(
        member.definition, createPlaceholder(member.definition, actionLevel, 1))
    }
    func recheck(_ member: SectionMember) throws -> OperatorLevels {
      if member.definition.isRecursive {
        staleDefinitions.insert(ObjectIdentifier(member.definition))
      }
      return try analyzeDefinition(member.definition, member.scope)
    }
    for member in members.items {
      _ = try recheck(member)
      try checkPrimedArguments([member])
    }
    var firstPass: [OperatorLevels] = []
    for member in recursive {
      firstPass.append(try analyzeDefinition(member.definition, member.scope))
    }
    var level = constantLevel
    for levels in firstPass { level = max(level, levels.level) }
    func getBound(
      _ names: (OperatorLevels) -> OrderedSet<String>
    ) -> (items: [(name: String, entry: ScopeEntry?)], hasFormal: Bool) {
      var seen: [String: [ScopeEntry?]] = [:]
      var result: [(name: String, entry: ScopeEntry?)] = []
      var hasFormal = false
      for index in 0..<recursive.count {
        let member = recursive[index]
        let scope = member.scope
        for name in names(firstPass[index]) {
          let entry = scope.get(name)
          var entries = seen[name]
          if entries == nil {
            entries = [entry]
            seen[name] = entries
            result.append((name: name, entry: entry))
            if entry?.kind == .formal { hasFormal = true }
          } else if !(entries!.contains { $0 === entry }) {
            entries!.append(entry)
            seen[name] = entries
            result.append((name: name, entry: entry))
            if entry?.kind == .formal { hasFormal = true }
          }
        }
      }
      return (items: result, hasFormal: hasFormal)
    }
    let params = getBound { levels in levels.params }
    let allParams = getBound { levels in levels.allParams }
    let sharedPlainParams: OrderedSet<String>? =
      !params.hasFormal
      ? OrderedSet(params.items.map { item in item.name })
      : nil
    let sharedPlainAllParams: OrderedSet<String>? =
      !allParams.hasFormal
      ? OrderedSet(allParams.items.map { item in item.name })
      : nil
    func getMemberParams(
      _ member: SectionMember, _ own: OrderedSet<String>,
      _ bound: (items: [(name: String, entry: ScopeEntry?)], hasFormal: Bool),
      _ sharedPlain: OrderedSet<String>?
    ) -> OrderedSet<String> {
      if let sharedPlain {
        var isSubset = true
        for name in own {
          if !sharedPlain.has(name) {
            isSubset = false
            break
          }
        }
        if isSubset { return sharedPlain }
        let memberParams = OrderedSet(sharedPlain)
        for name in own { memberParams.add(name) }
        return memberParams
      }
      let memberParams = OrderedSet(own)
      let items = bound.items
      for index in 0..<items.count {
        let param = items[index]
        let local = member.scope.get(param.name)
        memberParams.add(
          param.entry?.kind != .formal
            || local === param.entry
            || (local?.kind == .formal && local!.binder != nil
              && local!.binder === param.entry!.binder)
            ? param.name
            : getForeignName(param.name, param.entry!))
      }
      return memberParams
    }
    for member in members.items {
      let levels = try analyzeDefinition(member.definition, member.scope)
      let changed = levels.copy()
      changed.level = max(levels.level, level)
      changed.params = getMemberParams(member, levels.params, params, sharedPlainParams)
      changed.allParams = getMemberParams(
        member, levels.allParams, allParams, sharedPlainAllParams)
      definitionLevels.set(member.definition, changed)
      if member.isRechecked && !member.definition.isRecursive {
        staleDefinitions.insert(ObjectIdentifier(member.definition))
      }
    }
    for member in members.items { _ = try recheck(member) }
    try setSectionAppliedParams(members)
  }

  func getOperatorLevels(_ name: String) throws -> OperatorLevels? {
    if case .defined(let levels) = try resolve(name, LevelScope()) { return levels }
    return nil
  }
}
