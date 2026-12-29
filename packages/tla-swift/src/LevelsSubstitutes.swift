/// tla-ts src/levels.ts, lines 1988-2174

extension LevelAnalyzer {
  func analyzeOperator(
    _ name: String, _ formals: [OperatorParam], _ body: Expression, _ scope: LevelScope,
    _ binder: AnyObject
  ) throws -> OperatorLevels {
    toOperatorLevels(name, formals, try analyze(body, bindFormals(scope, formals, binder)))
  }

  func getSubstitutes(
    _ instance: InstanceSubstitutes, _ scope: LevelScope
  ) throws -> OrderedMap<String, Operand> {
    if let cached = substitutes.get(instance.substitutions) { return cached }
    let inner = bindFormals(scope, instance.params)
    let operands = OrderedMap<String, Operand>()
    for entry in instance.substitutions.entries {
      operands.set(entry.key, try toOperand(entry.value, inner))
    }
    substitutes.set(instance.substitutions, operands)
    return operands
  }

  func addSubstitutedLevels(
    _ data: LevelData, _ source: SubstitutedSource, _ operands: OrderedMap<String, Operand>,
    _ instanced: ModuleLevels
  ) {
    func getParams(_ param: String) -> [String] {
      operands.get(param)?.data.params.items ?? [param]
    }
    for entry in source.constraints {
      let level =
        instanced.isConstant
        ? entry.value
        : instanced.constants.has(entry.key)
          ? constantLevel
          : instanced.variables.has(entry.key)
            ? variableLevel
            : entry.value
      for name in getParams(entry.key) { putConstraint(data.constraints, name, level) }
    }
    for entry in source.argConstraints {
      let parameter = parseArgumentKey(entry.key)
      let operatorLevels = operands.get(parameter.operator)
      if operatorLevels == nil {
        putArgConstraint(data.argConstraints, entry.key, entry.value)
      } else if let declared = operatorLevels!.asDeclared {
        putArgConstraint(
          data.argConstraints,
          getArgumentKey(declared.name, parameter.index),
          entry.value)
      }
    }
    for parameter in source.argParams {
      let operatorLevels = operands.get(parameter.operator)
      if let operand = operatorLevels, let operatorData = operand.asOperator {
        for name in getParams(parameter.param) {
          putConstraint(data.constraints, name, getMaxLevel(operatorData, parameter.index))
        }
      }
      let target: String?
      if operatorLevels == nil {
        target = parameter.operator
      } else if let declared = operatorLevels!.asDeclared {
        target = declared.name
      } else {
        target = nil
      }
      guard let target else { continue }
      let value = operands.get(parameter.param)
      if let value {
        putArgConstraint(
          data.argConstraints,
          getArgumentKey(target, parameter.index),
          value.data.level)
      }
      for name in operatorLevels == nil ? [parameter.param] : getParams(parameter.param) {
        addArgumentParam(data.argParams, target, parameter.index, name)
      }
    }
  }

  func applySubstitutes(
    _ body: SubstitutedBody, _ operands: OrderedMap<String, Operand>, _ instanced: ModuleLevels,
    _ module: String
  ) -> LevelData {
    var level = body.level
    for param in body.params {
      level = max(level, operands.get(param)?.data.level ?? 0)
    }
    let data = createData(level)
    data.isCorrect =
      body.isCorrect && operands.entries.map(\.value).allSatisfy { $0.data.isCorrect }
    for param in body.params {
      for name in operands.get(param)?.data.params.items ?? [param] { data.params.add(name) }
    }
    func isBodyApplied(_ param: String) -> Bool {
      body.appliedParams == nil ? body.params.contains(param) : body.appliedParams!.has(param)
    }
    if body.appliedParams != nil
      || operands.entries.map(\.value).contains(where: { hasAppliedParams($0.data) })
    {
      let applied = OrderedSet<String>()
      for param in body.appliedParams?.items ?? body.params {
        if !operands.has(param) { applied.add(param) }
      }
      for entry in operands.entries {
        if isBodyApplied(entry.key) { addOperandAppliedParams(applied, entry.value) }
      }
      data.appliedParams = applied
    }
    var allParams: OrderedSet<String>?
    var nonLeibnizParams: OrderedSet<String>?
    for param in body.allParams {
      let operand = operands.get(param)
      let isNonLeibniz = body.nonLeibnizParams.has(param)
      if operand == nil {
        if allParams == nil { allParams = OrderedSet() }
        allParams!.add(param)
        if isNonLeibniz {
          if nonLeibnizParams == nil { nonLeibnizParams = OrderedSet() }
          nonLeibnizParams!.add(param)
        }
        continue
      }
      allParams = addParams(allParams, operand!.data.allParams)
      nonLeibnizParams = addParams(
        nonLeibnizParams,
        getNonLeibnizParams(operand!, isBodyApplied(param)))
      if isNonLeibniz { nonLeibnizParams = addParams(nonLeibnizParams, operand!.data.allParams) }
    }
    data.allParams = allParams ?? emptyParams
    data.nonLeibnizParams = nonLeibnizParams ?? emptyParams
    var requiredLeibnizArgs = addRequiredLeibnizArgs(
      nil,
      body.requiredLeibnizArgs.filter { !operands.has($0.param) })
    for entry in operands.entries {
      let operand = entry.value
      requiredLeibnizArgs = addRequiredLeibnizArgs(
        requiredLeibnizArgs,
        operand.data.requiredLeibnizArgs.entries.map(\.value))
      requiredLeibnizArgs = addRequiredLeibnizArgs(
        requiredLeibnizArgs,
        getSubstitutedLeibnizArgs(module, getKeyName(entry.key), operand))
    }
    data.requiredLeibnizArgs = requiredLeibnizArgs ?? noRequiredLeibnizArgs
    addSubstitutedLevels(data, body.source, operands, instanced)
    return data
  }

  func analyzeInstance(
    _ innerSubstitutes: InstanceSubstitutes, _ instanced: ModuleLevels, _ scope: LevelScope
  ) throws -> LevelData {
    let operands = try getSubstitutes(innerSubstitutes, scope)
    let substituted = createData()
    addSubstitutedLevels(
      substituted,
      SubstitutedSource(
        constraints: instanced.constraints.entries,
        argConstraints: instanced.argConstraints.entries,
        argParams: instanced.argParams.entries.map(\.value)),
      operands,
      instanced)
    for operand in operands.entries.map(\.value) { mergeConstraints(substituted, operand.data) }
    func isParam(_ name: String) -> Bool {
      innerSubstitutes.params.contains(where: { $0.name == name })
    }
    let data = createData()
    for entry in substituted.constraints.entries {
      let name = entry.key
      if !isParam(name) { data.constraints.set(name, entry.value) }
    }
    for entry in substituted.argConstraints.entries {
      let key = entry.key
      if !isParam(parseArgumentKey(key).operator) { data.argConstraints.set(key, entry.value) }
    }
    for entry in substituted.argParams.entries {
      let parameter = entry.value
      if !isParam(parameter.operator) && !isParam(parameter.param) {
        data.argParams.set(entry.key, parameter)
      }
    }
    return data
  }
}
