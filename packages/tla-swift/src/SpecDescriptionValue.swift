/// tla-ts src/spec-description.ts, lines 1051-1325

func getSpecDescription(
  _ config: ModelConfig,
  _ environment: Environment,
  _ instanceActions: OrderedMap<String, InstanceAction>,
  _ configStrings: [String]
) throws -> SpecDescription {
  let description = SpecDescription()
  var next: [NextItem] = []
  let specification =
    config.specification == nil
    ? nil
    : try specGetOperatorDefinition(config.specification!, environment)
  if let specification {
    try describeSpecification(
      specification.body,
      nil,
      environment,
      instanceActions,
      description,
      &next,
      substitutionFrames.get(specification.body) ?? []
    )
    for item in next {
      if item.frames.count == 0 {
        description.nextRelations.append((expression: item.expression, scope: item.scope))
        try getActions(
          item.expression,
          item.scope,
          nil,
          environment,
          instanceActions,
          [],
          description
        )
        continue
      }
      let expression = withSubstitutionFrames(item.expression, item.frames)
      description.nextRelations.append((expression: expression, scope: item.scope))
      description.actions.append(
        SpecAction(
          name: unnamedAction,
          location: item.frames[0].location,
          head: nil,
          body: nil,
          parameters: [],
          context: [],
          expression: expression,
          scope: item.scope
        ))
    }
  }
  func getInstanceAction(_ key: String?) -> InstanceAction? {
    key == nil ? nil : instanceActions.get(environment.substitutions.get(key!) ?? key!)
  }
  let initKey = config.`init` == nil ? nil : getRootKey(config.`init`!, environment)
  let `init` = initKey == nil ? nil : resolveGlobalOperator(initKey!, environment)
  let initBody: Expression?
  if case .closure(let initClosure) = `init` {
    initBody = initClosure.body
  } else if initKey == nil {
    initBody = nil
  } else {
    initBody = try getEnteredFunctionBody(environment.definitions.get(initKey!), environment)
  }
  if let initBody {
    let initName: String
    if case .closure(let initClosure) = `init` {
      initName = getKeyName(initClosure.name)
    } else {
      initName = config.`init` ?? ""
    }
    let action = createAction(initName, initBody)
    if let instanceAction = getInstanceAction(initKey) {
      action.name = instanceAction.name
      action.location = instanceAction.location
      action.head = instanceAction.head
      action.body = instanceAction.body
    }
    description.inits.append(action)
  }
  let nextKey = config.next == nil ? nil : getRootKey(config.next!, environment)
  let nextOperator =
    nextKey == nil ? nil : resolveGlobalOperator(nextKey!, environment)
  let nextInstance = getInstanceAction(nextKey)
  if case .closure(let nextOperatorClosure) = nextOperator {
    description.nextRelations.append(
      (expression: nextOperatorClosure.body, scope: nextOperatorClosure.scope))
  }
  if case .closure(let nextOperatorClosure) = nextOperator {
    if let nextInstance {
      description.actions.append(
        SpecAction(
          name: nextInstance.name,
          location: nextInstance.location,
          head: nextInstance.head,
          body: nextInstance.body,
          parameters: [],
          context: [],
          expression: nextOperatorClosure.body,
          scope: nextOperatorClosure.scope
        ))
    } else {
      try getActions(
        nextOperatorClosure.body,
        nextOperatorClosure.scope,
        SplitClosure(closure: nextOperatorClosure, caller: nil),
        environment,
        instanceActions,
        [],
        description
      )
    }
  }
  let nextBody: Expression? =
    nextOperator == nil && nextKey != nil
    ? try getEnteredFunctionBody(environment.definitions.get(nextKey!), environment)
    : nil
  if let nextBody {
    description.nextRelations.append((expression: nextBody, scope: nil))
    description.actions.append(createAction(config.next ?? "", nextBody))
  }
  if let view = config.programView {
    for action in description.actions {
      action.programLabel = try view.label(action.name, action.parameters.map(\.1))
    }
  }
  // TLC creates the checker, which interns these, once Tool's constructor has split the next-state relation.
  for text in tlcRuntimeStrings { _ = rankString(TlaString.get(text)) }
  for text in configStrings { _ = rankString(TlaString.get(text)) }
  for text in tlcRecordStrings { _ = rankString(TlaString.get(text)) }
  return description
}

func getSubscriptVariables(
  _ `subscript`: Expression,
  _ scope: Scope?,
  _ environment: Environment
) throws -> [String]? {
  var variables: [String] = []
  func collect(_ expression: Expression, _ innerScope: Scope?) throws -> Bool {
    if expression.kind == .number || expression.kind == .decimal || expression.kind == .string {
      return false
    }
    if expression.kind == .tuple {
      return try expression.elements.allSatisfy { element in try collect(element, innerScope) }
    }
    if expression.kind == .label { return try collect(expression.body!, innerScope) }
    if expression.kind == .selection { return try collect(expression.expression!, innerScope) }
    let unwrapped = try unwrapBinding(expression, innerScope, environment)
    if let unwrapped {
      return try collect(unwrapped.expression, unwrapped.scope)
    }
    let argument: ScopeBinding? =
      expression.kind == .identifier && isLocallyResolved(expression)
      ? lookupScope(innerScope, expression.name!)
      : nil
    if case .value(let binding) = argument, let argument = binding.argument {
      return try collect(argument, innerScope)
    }
    if expression.kind == .identifier && !isLocallyResolved(expression)
      && environment.variableIndex.has(expression.name!)
    {
      variables.append(expression.name!)
      return true
    }
    let called = resolveClosure(expression, innerScope, environment)
    if called == nil || called!.params.count != getArguments(expression).count { return true }
    let definition = getCalledDefinition(expression, innerScope, environment)
    if let definition, definition.body === called!.body,
      try hasLookupValue(definition, environment)
    {
      return true
    }
    let callScope = try getCallScope(called!, expression, innerScope, environment)
    return try collect(called!.body, callScope)
  }
  let collected = try collect(`subscript`, scope)
  return collected ? variables : nil
}

private func formatParameters(_ action: SpecAction) throws -> String {
  if action.parameters.count == 0 { return "" }
  return
    "(\(try action.parameters.map { parameter in try formatValue(parameter.1) }.joined(separator: ",")))"
}

func getActionLabel(_ action: SpecAction, _ label: ActionLabel = ActionLabel()) throws -> String {
  if let label = action.programLabel { return label }
  let name =
    action.name == unnamedAction
    ? (label.isInitial == true ? "Initial predicate" : "Action")
    : action.name
  let parameters = label.version == .v174 ? "" : try formatParameters(action)
  return "\(name)\(parameters) \(formatRange(action.location.range ?? builtinRange))"
}

func isNamedAction(_ action: SpecAction) -> Bool {
  action.name != unnamedAction
}

func getActionSignature(_ action: SpecAction) throws -> String {
  if let label = action.programLabel { return label }
  return "\(action.name)\(try formatParameters(action))"
}

func getSpecificationValue(
  _ description: SpecDescription,
  _ config: ModelConfig,
  _ environment: Environment
) throws -> Value {
  let properties = PropertyDescription()
  for name in config.invariants {
    let definition = try specGetOperatorDefinition(name, environment)
    if let definition {
      let action = createAction(definition.name, definition.body)
      action.location = getActionPredicate(definition.body).location
      properties.invariants.append(action)
    }
  }
  for name in config.properties {
    let definition = try specGetOperatorDefinition(name, environment)
    if let definition {
      try describeProperty(
        name,
        definition.body,
        nil,
        environment,
        properties,
        getInstanceFrame(definition.body)
      )
    }
  }
  let coverage = environment.coverage
  func toSet(_ actions: [SpecAction], _ kind: CoverageKind? = nil) throws -> SetValue {
    try createSet(
      ValueArray(
        try actions.map { action -> Value in
          var coverageValue: Value? = nil
          if let coverage, let kind {
            if let counts = getCoverageCounts(coverage, kind, action.expression) {
              coverageValue = .object(
                try createRecord(
                  counts.map { pair -> (TlaString, Value) in
                    (TlaString.get(pair.0), .number(pair.1))
                  }))
            }
          }
          return .object(try toActionValue(action, coverageValue))
        }))
  }
  func toConstraintSet(_ names: [String]) throws -> SetValue {
    try createSet(
      ValueArray(
        try names.flatMap { name -> [Value] in
          let definition = try specGetOperatorDefinition(name, environment)
          guard let definition else { return [] }
          let location: SourceLocation
          if let frame = getInstanceFrame(definition.body) {
            location = frame.location
          } else if coverage != nil {
            location = definition.body.location
          } else {
            location = definition.location
          }
          return [
            .object(
              try createRecord([
                (TlaString.get("name"), .string(TlaString.get(definition.name))),
                // TLC's CostModelCreator replaces a constraint's OpDefNode with an Action, whose location is the body's.
                (TlaString.get("location"), .object(try toLocationValue(location))),
              ]))
          ]
        }))
  }
  // TLC's TLCGetSet builds this record unnormalized, with impliedactions last.
  let fields: [ValuePair] = [
    (.string(TlaString.get("inits")), .object(try toSet(description.inits, .`init`))),
    (.string(TlaString.get("actions")), .object(try toSet(description.actions, .next))),
    (.string(TlaString.get("temporals")), .object(try toSet(description.temporals))),
    (
      .string(TlaString.get("invariants")),
      .object(try toSet(properties.invariants, .invariant))
    ),
    (
      .string(TlaString.get("impliedinits")),
      .object(try toSet(properties.impliedInits, .implied))
    ),
    (
      .string(TlaString.get("impliedtemporals")),
      .object(try toSet(properties.impliedTemporals))
    ),
    (
      .string(TlaString.get("variables")),
      .object(
        try createSet(
          ValueArray(
            try environment.variables.enumerated().map { index, name -> Value in
              var fields: [(TlaString, Value)] = [
                (TlaString.get("name"), .string(TlaString.get(name))),
                (
                  TlaString.get("location"),
                  .object(try toLocationValue(environment.variableLocations[index]))
                ),
              ]
              if let coverage {
                fields.append(
                  (
                    TlaString.get("coverage"),
                    .object(
                      try createRecord([
                        (
                          TlaString.get("distinct"),
                          .number(Int(getDistinctCount(coverage, index)))
                        )
                      ]))
                  ))
              }
              return .object(try createTlcRecord(fields))
            })))
    ),
    (
      .string(TlaString.get("actionconstraints")),
      .object(try toConstraintSet(config.actionConstraints))
    ),
    (.string(TlaString.get("constraints")), .object(try toConstraintSet(config.constraints))),
    (
      .string(TlaString.get("impliedactions")),
      .object(try toSet(properties.impliedActions, .implied))
    ),
  ]
  return .object(setFunctionClass(try createWrittenFunction(fields), .record))
}
