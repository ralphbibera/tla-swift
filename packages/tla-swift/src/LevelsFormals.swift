/// tla-ts src/levels.ts, lines 519-662

func bindFormals(_ scope: LevelScope, _ formals: [OperatorParam], _ binder: AnyObject? = nil)
  -> LevelScope
{
  if formals.count == 0 { return scope }
  let inner = scope.copy()
  for formal in formals {
    inner.set(formal.name, ScopeEntry(arity: formal.arity, level: constantLevel, binder: binder))
  }
  return inner
}

func hasFormal(_ formals: [OperatorParam], _ name: String) -> Bool {
  for index in 0..<formals.count {
    if formals[index].name == name { return true }
  }
  return false
}

func toFormals(_ names: [String]) -> [OperatorParam] {
  names.map { OperatorParam(name: $0, arity: 0) }
}

func getFormals(_ definition: Definition) -> [OperatorParam] {
  definition.kind == .operatorDef ? definition.params : []
}

func getSubstituted(_ expression: Expression) -> Expression? {
  substitutionFrames.has(expression)
    ? expression
    : expression.kind == .letIn
      ? getSubstituted(expression.body!)
      : nil
}

func getMissingOriginalError(_ expression: Expression) -> TlaSyntaxError {
  TlaSyntaxError(
    "Cannot find the instanced original of a selection at line \(expression.location.line), column \(expression.location.column)"
  )
}

func getDefinitionBody(_ definition: Definition) -> Expression {
  if definition.kind == .function {
    let expression = Expression(kind: .functionConstruction, location: definition.location)
    expression.bounds = definition.bounds
    expression.body = definition.body
    return expression
  }
  return definition.body
}

func toOperatorLevels(_ name: String, _ formals: [OperatorParam], _ data: LevelData)
  -> OperatorLevels
{
  func removeFormals(_ params: OrderedSet<String>) -> OrderedSet<String> {
    if !formals.contains(where: { formal in params.has(formal.name) }) { return params }
    let kept = OrderedSet<String>()
    for param in params {
      if !hasFormal(formals, param) { kept.add(param) }
    }
    return kept
  }
  let nonLeibniz = OrderedSet<Int>()
  for index in 0..<formals.count {
    if data.nonLeibnizParams.has(formals[index].name) { nonLeibniz.add(index) }
  }
  let conditions = OrderedSet<String>()
  for operatorIndex in 0..<formals.count {
    let operatorParam = formals[operatorIndex]
    for paramIndex in 0..<formals.count {
      for argumentIndex in 0..<operatorParam.arity {
        let key = getArgumentParamKey(operatorParam.name, argumentIndex, formals[paramIndex].name)
        if data.argParams.has(key) {
          conditions.add(getConditionKey(operatorIndex, paramIndex, argumentIndex))
        }
      }
    }
  }
  let kept = LevelData(
    level: data.level, isCorrect: data.isCorrect, params: OrderedSet(),
    constraints: OrderedMap(), argConstraints: OrderedMap(), argParams: OrderedMap(),
    allParams: removeFormals(data.allParams),
    nonLeibnizParams: removeFormals(data.nonLeibnizParams), appliedParams: data.appliedParams,
    requiredLeibnizArgs: data.requiredLeibnizArgs)
  let levels = OperatorLevels(
    kept, name: name, formals: formals,
    maxLevels: formals.map { formal in
      min(temporalLevel, data.constraints.get(formal.name) ?? temporalLevel)
    },
    weights: formals.map { formal in data.params.has(formal.name) ? 1 : 0 },
    minMaxLevels: formals.map { formal in
      (0..<formal.arity).map { index in
        data.argConstraints.get(getArgumentKey(formal.name, index)) ?? 0
      }
    },
    conditions: conditions, nonLeibniz: nonLeibniz)
  for param in data.params {
    if !hasFormal(formals, param) { levels.params.add(param) }
  }
  for entry in data.constraints.entries {
    let key = entry.key
    if !hasFormal(formals, key) { levels.constraints.set(key, entry.value) }
  }
  for entry in data.argConstraints.entries {
    let key = entry.key
    if !hasFormal(formals, parseArgumentKey(key).operator) {
      levels.argConstraints.set(key, entry.value)
    }
  }
  for entry in data.argParams.entries {
    let parameter = entry.value
    if !hasFormal(formals, parameter.operator) || !hasFormal(formals, parameter.param) {
      levels.argParams.set(entry.key, parameter)
    }
  }
  return levels
}

@discardableResult
func addInstanceDefinitions(_ instances: InstanceLevels, _ instance: Instance, _ scope: LevelScope)
  throws
  -> [Definition]
{
  let definitions = try instances.getInstanceDefinitions(instance)
  for definition in definitions {
    scope.set(definition.name, ScopeEntry(definition: definition, scope: scope))
  }
  return definitions
}

func createLetScope(_ expression: Expression, _ scope: LevelScope) -> LevelScope {
  let inner = scope.copy()
  for definition in expression.definitions {
    inner.set(definition.name, ScopeEntry(definition: definition, scope: inner))
  }
  return inner
}

func createPlaceholder(_ definition: Definition, _ maxLevel: Int, _ weight: Int) -> OperatorLevels {
  let formals = getFormals(definition)
  return OperatorLevels(
    createData(), name: definition.name, formals: formals,
    maxLevels: formals.map { _ in maxLevel },
    weights: formals.map { _ in weight },
    minMaxLevels: formals.map { _ in [] },
    conditions: OrderedSet<String>(), nonLeibniz: OrderedSet<Int>())
}
