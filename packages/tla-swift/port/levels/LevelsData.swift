/// tla-ts src/levels.ts, lines 252-445

func createBoundScope(_ bindings: [(name: String, definition: Definition?)]) -> LevelScope {
  var scope = LevelScope()
  for binding in bindings {
    let outer = scope
    let inner = outer.copy()
    if let definition = binding.definition {
      inner.set(binding.name, ScopeEntry(definition: definition, scope: outer))
    } else {
      inner.set(binding.name, ScopeEntry(arity: 0, level: constantLevel))
    }
    scope = inner
  }
  return scope
}

func getArgumentKey(_ operatorName: String, _ index: Int) -> String {
  "\(operatorName)\(levelSeparator)\(index)"
}

func getArgumentParamKey(_ operatorName: String, _ index: Int, _ param: String) -> String {
  "\(operatorName)\(levelSeparator)\(index)\(levelSeparator)\(param)"
}

func parseArgumentKey(_ key: String) -> (operator: String, index: Int) {
  let parts = key.split(separator: levelSeparator, omittingEmptySubsequences: false)
  return (operator: String(parts[0]), index: Int(parts[1])!)
}

func addArgumentParam(
  _ params: ArgumentParams, _ operatorName: String, _ index: Int, _ param: String
) {
  let key = getArgumentParamKey(operatorName, index, param)
  if !params.has(key) {
    params.set(key, ArgumentParam(operator: operatorName, index: index, param: param))
  }
}

func renameArgumentParam(
  _ parameter: ArgumentParam, _ rename: (_ name: String) -> String
) -> ArgumentParam {
  ArgumentParam(
    operator: rename(parameter.operator), index: parameter.index, param: rename(parameter.param))
}

func getFormalRenamer(
  _ formals: [OperatorParam], _ sourceFormals: [OperatorParam]
) -> (_ name: String) -> String {
  let prefix = formals.count - sourceFormals.count
  var renamed: [String: String] = [:]
  for (index, formal) in sourceFormals.enumerated() {
    renamed[formal.name] = formals[prefix + index].name
  }
  let names = renamed
  return { name in names[name] ?? name }
}

func getConditionKey(_ operatorIndex: Int, _ operand: Int, _ argument: Int) -> String {
  "\(operatorIndex),\(operand),\(argument)"
}

func addParams(
  _ target: OrderedSet<String>?, _ params: OrderedSet<String>
) -> OrderedSet<String>? {
  if params.size == 0 { return target }
  let result = target ?? OrderedSet<String>()
  for param in params { result.add(param) }
  return result
}

// Deviation from SANY: tla-swift counts an operator argument's nonLeibnizParams where the receiving operator uses it, which OpArgNode#levelCheck leaves empty, so SANY accepts F(a) == H(LAMBDA b : a') for H(K(_)) == K(1).
func getNonLeibnizParams(_ operand: Operand, _ isUsed: Bool) -> OrderedSet<String> {
  if operand.asOperator != nil && !isUsed { return emptyParams }
  return operand.data.nonLeibnizParams
}

func hasAppliedParams(_ data: LevelData) -> Bool {
  data.appliedParams != nil
}

func getFormalOperand(
  _ operatorLevels: OperatorLevels, _ operands: [Operand], _ formal: String
) -> Operand? {
  for index in 0..<operatorLevels.formals.count {
    if operatorLevels.formals[index].name == formal { return getItem(operands, index) }
  }
  return nil
}

func hasCondition(
  _ operatorLevels: OperatorLevels, _ operandIndex: Int, _ otherIndex: Int, _ argumentIndex: Int
) -> Bool {
  operatorLevels.conditions.has(getConditionKey(operandIndex, otherIndex, argumentIndex))
}

func addAppliedParams(
  _ applied: OrderedSet<String>, _ data: LevelData, _ formals: [OperatorParam]
) {
  for param in data.appliedParams ?? data.params {
    if !formals.contains(where: { formal in formal.name == param }) { applied.add(param) }
  }
}

func addOperandAppliedParams(_ applied: OrderedSet<String>, _ operand: Operand) {
  addAppliedParams(applied, operand.data, operand.asOperator?.formals ?? [])
}

func addRequiredLeibnizArgs(
  _ target: OrderedMap<String, RequiredLeibnizArg>?, _ args: [RequiredLeibnizArg]
) -> OrderedMap<String, RequiredLeibnizArg>? {
  var result = target
  for argument in args {
    let key = getArgumentKey(argument.param, argument.position)
    if result?.has(key) == true { continue }
    if result == nil { result = OrderedMap<String, RequiredLeibnizArg>() }
    result!.set(key, argument)
  }
  return result
}

// Deviation from SANY: InstanceNode checks only a defined operator for Leibniz, so SANY accepts P(F)!Use for P(G(_)) == INSTANCE Pure WITH Op <- G.
func getSubstitutedLeibnizArgs(
  _ module: String, _ constant: String, _ operand: Operand
) -> [RequiredLeibnizArg] {
  if let declared = operand.asDeclared {
    return (0..<declared.arity).map { position in
      RequiredLeibnizArg(
        param: declared.name, position: position, module: module, constant: constant)
    }
  }
  guard let operatorLevels = operand.asOperator else { return [] }
  let formals = operatorLevels.formals
  return operatorLevels.argParams.entries.map(\.value).flatMap { parameter in
    formals.contains { formal in formal.name == parameter.param }
      ? [
        RequiredLeibnizArg(
          param: parameter.operator, position: parameter.index, module: module, constant: constant)
      ]
      : []
  }
}

func putConstraint(_ constraints: OrderedMap<String, Int>, _ name: String, _ level: Int) {
  constraints.set(name, min(level, constraints.get(name) ?? temporalLevel))
}

func putArgConstraint(_ constraints: OrderedMap<String, Int>, _ key: String, _ level: Int) {
  constraints.set(key, max(level, constraints.get(key) ?? 0))
}

func mergeConstraints(_ data: LevelData, _ part: LevelData) {
  for entry in part.constraints.entries {
    putConstraint(data.constraints, entry.key, entry.value)
  }
  for entry in part.argConstraints.entries {
    putArgConstraint(data.argConstraints, entry.key, entry.value)
  }
  for entry in part.argParams.entries {
    data.argParams.set(entry.key, entry.value)
  }
}

func getMaxLevel(_ operatorLevels: OperatorLevels, _ index: Int) -> Int {
  operatorLevels.formals.isEmpty && !operatorLevels.maxLevels.isEmpty
    ? operatorLevels.maxLevels[min(index, operatorLevels.maxLevels.count - 1)]
    : (getItem(operatorLevels.maxLevels, index) ?? temporalLevel)
}

func getWeight(_ operatorLevels: OperatorLevels, _ index: Int) -> Int {
  operatorLevels.formals.isEmpty && !operatorLevels.weights.isEmpty
    ? operatorLevels.weights[min(index, operatorLevels.weights.count - 1)]
    : (getItem(operatorLevels.weights, index) ?? 1)
}

func isApplied(_ operatorLevels: OperatorLevels, _ index: Int) -> Bool {
  let formal = getItem(operatorLevels.formals, index)
  guard let formal, let appliedParams = operatorLevels.appliedParams else {
    return getWeight(operatorLevels, index) == 1
  }
  return appliedParams.has(formal.name)
}
