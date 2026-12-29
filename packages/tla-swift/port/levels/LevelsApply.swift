/// tla-ts src/levels.ts, lines 1081-1402

extension LevelAnalyzer {
  func applyDefined(
    _ operatorLevels: OperatorLevels, _ operands: [Operand], _ ranges: [LevelData] = [],
    _ bound: [String] = []
  ) -> LevelData {
    var isLevelCorrect = true
    for index in 0..<operands.count {
      let operand = operands[index]
      if operand.data.level > getMaxLevel(operatorLevels, index) {
        if operatorLevels.isCorrect && operand.data.isCorrect {
          messages.append(
            LevelMessage(kind: .level, message: getExceedingError(operatorLevels, index)))
        }
        isLevelCorrect = false
      }
      guard let argument = operand.asOperator else { continue }
      let arity = getItem(operatorLevels.formals, index)?.arity ?? 0
      for position in 0..<arity {
        let minimum = getItem(getItem(operatorLevels.minMaxLevels, index), position) ?? 0
        if getMaxLevel(argument, position) >= minimum { continue }
        if operatorLevels.isCorrect && argument.isCorrect {
          messages.append(
            LevelMessage(
              kind: .level,
              message: getApplicationError(
                operatorLevels,
                "The permitted level of argument \(position + 1) of the operator argument \(index + 1) \nmust be at least \(minimum)"
              )))
        }
        isLevelCorrect = false
      }
      for otherIndex in 0..<operands.count {
        let other = operands[otherIndex]
        for position in 0..<arity {
          if !hasCondition(operatorLevels, index, otherIndex, position)
            || other.data.level <= getMaxLevel(argument, position)
          {
            continue
          }
          if argument.isCorrect && other.data.isCorrect {
            messages.append(
              LevelMessage(
                kind: .level,
                message: getExceedingError(operatorLevels, otherIndex),
                code: "HIGHER_ORDER_OPERATOR_COPARAMETER_LEVEL_CONSTRAINTS_EXCEEDED"))
          }
          isLevelCorrect = false
        }
      }
    }
    var level = operatorLevels.level
    for index in 0..<ranges.count {
      level = max(level, ranges[index].level)
    }
    for index in 0..<operands.count {
      if getWeight(operatorLevels, index) == 1 { level = max(level, operands[index].data.level) }
    }
    let data = createData(level)
    for index in 0..<operands.count {
      if !operands[index].data.isCorrect { isLevelCorrect = false }
    }
    for index in 0..<ranges.count {
      if !ranges[index].isCorrect { isLevelCorrect = false }
    }
    data.isCorrect = isLevelCorrect
    for param in operatorLevels.params { data.params.add(param) }
    for index in 0..<operands.count {
      let operand = operands[index]
      if getWeight(operatorLevels, index) == 1 {
        for param in operand.data.params { data.params.add(param) }
      }
    }
    for range in ranges {
      for param in range.params { data.params.add(param) }
    }
    for name in bound { data.params.delete(name) }
    var hasApplied = hasAppliedParams(operatorLevels)
    for index in 0..<ranges.count where !hasApplied {
      hasApplied = hasAppliedParams(ranges[index])
    }
    for index in 0..<operands.count where !hasApplied {
      hasApplied = isApplied(operatorLevels, index) && hasAppliedParams(operands[index].data)
    }
    if hasApplied {
      let applied = OrderedSet<String>()
      addAppliedParams(applied, operatorLevels, operatorLevels.formals)
      for range in ranges { addAppliedParams(applied, range, []) }
      for index in 0..<operands.count {
        if isApplied(operatorLevels, index) {
          addOperandAppliedParams(applied, operands[index])
        }
      }
      for name in bound { applied.delete(name) }
      data.appliedParams = applied
    }

    var allParams = addParams(nil, operatorLevels.allParams)
    var nonLeibnizParams = addParams(nil, operatorLevels.nonLeibnizParams)
    for index in 0..<operands.count {
      let operand = operands[index]
      allParams = addParams(allParams, operand.data.allParams)
      nonLeibnizParams = addParams(
        nonLeibnizParams,
        getNonLeibnizParams(operand, isApplied(operatorLevels, index)))
      if operatorLevels.nonLeibniz.has(index) {
        nonLeibnizParams = addParams(nonLeibnizParams, operand.data.allParams)
      }
    }
    for range in ranges {
      allParams = addParams(allParams, range.allParams)
      nonLeibnizParams = addParams(nonLeibnizParams, range.nonLeibnizParams)
    }
    for name in bound {
      allParams?.delete(name)
      nonLeibnizParams?.delete(name)
    }
    for operandIndex in 0..<operands.count {
      let operand = operands[operandIndex]
      guard let argument = operand.asOperator else { continue }
      for argumentIndex in argument.nonLeibniz {
        for otherIndex in 0..<operands.count {
          let other = operands[otherIndex]
          if hasCondition(operatorLevels, operandIndex, otherIndex, argumentIndex) {
            nonLeibnizParams = addParams(nonLeibnizParams, other.data.allParams)
          }
        }
      }
    }
    data.allParams = allParams ?? emptyParams
    data.nonLeibnizParams = nonLeibnizParams ?? emptyParams

    var requiredLeibnizArgs: OrderedMap<String, RequiredLeibnizArg>?
    for required in operatorLevels.requiredLeibnizArgs.entries.map(\.value) {
      let operand = getFormalOperand(operatorLevels, operands, required.param)
      if !operatorLevels.formals.contains(where: { $0.name == required.param }) {
        requiredLeibnizArgs = addRequiredLeibnizArgs(requiredLeibnizArgs, [required])
      } else if let declared = operand?.asDeclared {
        var changed = required
        changed.param = declared.name
        requiredLeibnizArgs = addRequiredLeibnizArgs(requiredLeibnizArgs, [changed])
      } else if let argument = operand?.asOperator {
        // Deviation from SANY: OpApplNode never checks an operator argument that an INSTANCE substitutes for a constant, so SANY accepts P(F)!Use for F(a) == a'.
        if argument.nonLeibniz.has(required.position) {
          messages.append(
            LevelMessage(
              kind: .leibniz,
              message:
                "Error in instantiating module '\(required.module)':\n A non-Leibniz operator substituted for '\(required.constant)'"
            ))
          continue
        }
        let param = getItem(argument.formals, required.position)?.name
        for parameter in argument.argParams.entries.map(\.value) {
          if parameter.param != param { continue }
          var changed = required
          changed.param = parameter.operator
          changed.position = parameter.index
          requiredLeibnizArgs = addRequiredLeibnizArgs(requiredLeibnizArgs, [changed])
        }
      }
    }
    for index in 0..<operands.count {
      requiredLeibnizArgs = addRequiredLeibnizArgs(
        requiredLeibnizArgs,
        operands[index].data.requiredLeibnizArgs.entries.map(\.value))
    }
    for index in 0..<ranges.count {
      requiredLeibnizArgs = addRequiredLeibnizArgs(
        requiredLeibnizArgs,
        ranges[index].requiredLeibnizArgs.entries.map(\.value))
    }
    data.requiredLeibnizArgs = requiredLeibnizArgs ?? noRequiredLeibnizArgs

    for entry in operatorLevels.constraints.entries {
      putConstraint(data.constraints, entry.key, entry.value)
    }
    for operand in operands {
      for entry in operand.data.constraints.entries {
        let key = entry.key
        if !bound.contains(key) { putConstraint(data.constraints, key, entry.value) }
      }
    }
    for range in ranges {
      for entry in range.constraints.entries {
        putConstraint(data.constraints, entry.key, entry.value)
      }
    }
    for index in 0..<operands.count {
      let operand = operands[index]
      for param in operand.data.params {
        if !bound.contains(param) {
          putConstraint(data.constraints, param, getMaxLevel(operatorLevels, index))
        }
      }
    }
    for operandIndex in 0..<operands.count {
      let operand = operands[operandIndex]
      guard let argument = operand.asOperator else { continue }
      for otherIndex in 0..<operands.count {
        let other = operands[otherIndex]
        for argumentIndex in 0..<argument.formals.count {
          if !hasCondition(operatorLevels, operandIndex, otherIndex, argumentIndex) { continue }
          for param in other.data.params {
            putConstraint(data.constraints, param, getMaxLevel(argument, argumentIndex))
          }
        }
      }
    }
    for parameter in operatorLevels.argParams.entries.map(\.value) {
      let argument = getFormalOperand(operatorLevels, operands, parameter.operator)
      if let argument = argument?.asOperator {
        putConstraint(
          data.constraints,
          parameter.param,
          getMaxLevel(argument, parameter.index))
      }
    }

    for entry in operatorLevels.argConstraints.entries {
      putArgConstraint(data.argConstraints, entry.key, entry.value)
    }
    for index in 0..<operands.count {
      for entry in operands[index].data.argConstraints.entries {
        putArgConstraint(data.argConstraints, entry.key, entry.value)
      }
    }
    for index in 0..<ranges.count {
      for entry in ranges[index].argConstraints.entries {
        putArgConstraint(data.argConstraints, entry.key, entry.value)
      }
    }
    for operandIndex in 0..<operands.count {
      let operand = operands[operandIndex]
      guard let declared = operand.asDeclared else { continue }
      for argumentIndex in 0..<declared.arity {
        putArgConstraint(
          data.argConstraints,
          getArgumentKey(declared.name, argumentIndex),
          getItem(getItem(operatorLevels.minMaxLevels, operandIndex), argumentIndex) ?? 0)
      }
      for otherIndex in 0..<operands.count {
        let other = operands[otherIndex]
        for argumentIndex in 0..<declared.arity {
          if hasCondition(operatorLevels, operandIndex, otherIndex, argumentIndex) {
            putArgConstraint(
              data.argConstraints,
              getArgumentKey(declared.name, argumentIndex),
              other.data.level)
          }
        }
      }
    }
    for parameter in operatorLevels.argParams.entries.map(\.value) {
      // Deviation from SANY: OpApplNode#levelCheck looks up alp.op here, which drops the level an argument puts on the operator parameter it is passed to, so x'' passes and TLC crashes.
      let argument = getFormalOperand(operatorLevels, operands, parameter.param)
      if let argument {
        putArgConstraint(
          data.argConstraints,
          getArgumentKey(parameter.operator, parameter.index),
          argument.data.level)
      }
    }

    for operand in operands {
      for entry in operand.data.argParams.entries {
        let parameter = entry.value
        if !bound.contains(parameter.param) { data.argParams.set(entry.key, parameter) }
      }
    }
    for range in ranges {
      for entry in range.argParams.entries {
        data.argParams.set(entry.key, entry.value)
      }
    }
    for entry in operatorLevels.argParams.entries {
      let parameter = entry.value
      let argument = getFormalOperand(operatorLevels, operands, parameter.operator)
      guard let argument else {
        guard let value = getFormalOperand(operatorLevels, operands, parameter.param) else {
          data.argParams.set(entry.key, parameter)
          continue
        }
        for param in value.data.params {
          addArgumentParam(data.argParams, parameter.operator, parameter.index, param)
        }
        continue
      }
      if let declared = argument.asDeclared {
        addArgumentParam(data.argParams, declared.name, parameter.index, parameter.param)
      }
    }
    for operandIndex in 0..<operands.count {
      let operand = operands[operandIndex]
      guard let declared = operand.asDeclared else { continue }
      for otherIndex in 0..<operands.count {
        let other = operands[otherIndex]
        for argumentIndex in 0..<declared.arity {
          if !hasCondition(operatorLevels, operandIndex, otherIndex, argumentIndex) { continue }
          for param in other.data.params {
            addArgumentParam(data.argParams, declared.name, argumentIndex, param)
          }
        }
      }
    }
    return data
  }
}
