/// tla-ts src/levels.ts, lines 980-1079

extension LevelAnalyzer {
  func getForeignName(_ name: String, _ entry: ScopeEntry) -> String {
    let binder: AnyObject = entry.binder ?? entry
    let number = binderNumbers.get(ObjectIdentifier(binder)) ?? binderNumbers.size
    binderNumbers.set(ObjectIdentifier(binder), number)
    let foreign = "\(name)#\(number)"
    foreignParams.set(foreign, (name: name, binder: binder))
    return foreign
  }

  func localizeParams(_ params: OrderedSet<String>, _ scope: LevelScope) -> OrderedSet<String> {
    var local: OrderedSet<String>?
    for param in params {
      guard let foreign = foreignParams.get(param) else { continue }
      guard let entry = scope.get(foreign.name), entry.kind == .formal,
        entry.binder === foreign.binder
      else { continue }
      if local == nil { local = OrderedSet(params) }
      local!.delete(param)
      local!.add(foreign.name)
    }
    return local ?? params
  }

  func localize(_ levels: OperatorLevels, _ scope: LevelScope) -> OperatorLevels {
    if foreignParams.size == 0 { return levels }
    let params = localizeParams(levels.params, scope)
    let allParams = localizeParams(levels.allParams, scope)
    let nonLeibnizParams = localizeParams(levels.nonLeibnizParams, scope)
    let appliedParams = levels.appliedParams.map { localizeParams($0, scope) }
    if params === levels.params && allParams === levels.allParams
      && nonLeibnizParams === levels.nonLeibnizParams
      && appliedParams === levels.appliedParams
    {
      return levels
    }
    let localized = levels.copy()
    localized.params = params
    localized.allParams = allParams
    localized.nonLeibnizParams = nonLeibnizParams
    localized.appliedParams = appliedParams
    return localized
  }

  func resolve(_ name: String, _ scope: LevelScope) throws -> Resolved {
    let entry = scope.get(name)
    if let entry, entry.kind == .formal {
      return .declared(name: name, level: entry.level, arity: entry.arity)
    }
    if let entry, entry.kind == .letIn {
      return .defined(localize(try analyzeDefinition(entry.definition!, entry.scope!), scope))
    }
    let arity = context.constants.get(name)
    if let arity { return .declared(name: name, level: 0, arity: arity) }
    if context.variables.has(name) { return .declared(name: name, level: 1, arity: 0) }
    let definition = context.getDefinition(name)
    if let definition {
      let levels = localize(try getDefinitionLevels(name, definition), scope)
      if let qualifiedName = context.getQualifiedName?(name), !qualifiedName.isEmpty {
        let named = levels.copy()
        named.name = qualifiedName
        return .defined(named)
      }
      return .defined(levels)
    }
    let signature = getSignatureLevels(name)
    if let signature { return .defined(signature) }
    return .unknown(name: name)
  }

  func applyDeclared(_ name: String, _ level: Int, _ operands: [Operand]) -> LevelData {
    var maximum = level
    for operand in operands { maximum = max(maximum, operand.data.level) }
    let data = createData(maximum)
    data.isCorrect = operands.allSatisfy { $0.data.isCorrect }
    data.params.add(name)
    let allParams = OrderedSet([name])
    var nonLeibnizParams: OrderedSet<String>?
    var requiredLeibnizArgs: OrderedMap<String, RequiredLeibnizArg>?
    for index in 0..<operands.count {
      let operand = operands[index]
      for param in operand.data.params {
        data.params.add(param)
        addArgumentParam(data.argParams, name, index, param)
      }
      putArgConstraint(data.argConstraints, getArgumentKey(name, index), operand.data.level)
      mergeConstraints(data, operand.data)
      for param in operand.data.allParams { allParams.add(param) }
      nonLeibnizParams = addParams(nonLeibnizParams, operand.data.nonLeibnizParams)
      requiredLeibnizArgs = addRequiredLeibnizArgs(
        requiredLeibnizArgs,
        operand.data.requiredLeibnizArgs.entries.map(\.value))
    }
    data.allParams = allParams
    data.nonLeibnizParams = nonLeibnizParams ?? emptyParams
    if operands.contains(where: { hasAppliedParams($0.data) }) {
      let applied = OrderedSet([name])
      for operand in operands { addOperandAppliedParams(applied, operand) }
      data.appliedParams = applied
    }
    data.requiredLeibnizArgs = requiredLeibnizArgs ?? noRequiredLeibnizArgs
    return data
  }
}
