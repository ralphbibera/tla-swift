/// tla-ts src/evaluate.ts, lines 1660-1678, 1686-1822, 2057-2272

func compileDefinitionBody(
  _ definition: Definition, _ environment: Environment,
  _ getEntry: (Expression, Environment) throws -> Evaluator = getEntryEvaluator
) throws -> Evaluator {
  if definition.kind == .operatorDef && definition.params.count > 0 {
    return { _ in
      throw TlaEvaluationError(
        "Operator \(definition.name) requires \(definition.params.count) arguments")
    }
  }
  if definition.kind != .function { return try getEntry(definition.body, environment) }
  let construction = getFunctionConstruction(definition)
  if definition.isSelfReferential != true { return try getEntry(construction, environment) }
  let evaluator = getRecursiveEvaluator(definition, environment)
  guard let coverage = environment.coverage else { return evaluator }
  return countEvaluator(construction, evaluator, coverage)
}

func getDefinitionEvaluator(_ definition: Definition, _ environment: Environment) -> Evaluator {
  if let compiled = environment.definitionEvaluators.get(definition) { return compiled }
  var body: Evaluator?
  let definitionId = environment.facts.ids.get(ObjectIdentifier(definition))
  let startupValues = environment.startupValues
  let isInCallerContext =
    definition.kind == .operatorDef
    && definition.params.count == 0
    && isDefinitionTlcEval(definition, environment)
  let evaluator: Evaluator
  if isInCallerContext {
    evaluator = { context in
      if definitionId != nil, let startup = try getStartupValue(definition, environment) {
        return startup
      }
      if body == nil { body = try compileDefinitionBody(definition, environment) }
      try checkEngineStack()
      return try body!(
        withScope(context, isTlcContextEmpty(context.scope) ? nil : callerScope))
    }
  } else if definitionId == nil {
    evaluator = { context in
      if body == nil { body = try compileDefinitionBody(definition, environment) }
      try checkEngineStack()
      return try body!(withScope(context, nil))
    }
  } else {
    evaluator = { context in
      if let value = startupValues.items[definitionId!] { return value }
      try throwStartupError(definitionId!, environment)
      if body == nil { body = try compileDefinitionBody(definition, environment) }
      try checkEngineStack()
      return try body!(withScope(context, nil))
    }
  }
  environment.definitionEvaluators.set(definition, evaluator)
  return evaluator
}

func getStartupValue(_ definition: Definition, _ environment: Environment) throws -> Value? {
  guard let definitionId = environment.facts.ids.get(ObjectIdentifier(definition)) else {
    return nil
  }
  return environment.startupValues.items[definitionId]
}

func isStartupErrorRethrown(_ environment: Environment) -> Bool {
  environment.callStack == nil && environment.coverage == nil
}

func keepStartupError(
  _ definition: Definition, _ definitionId: Int, _ environment: Environment, _ error: any Error
) {
  // TLC evaluates a failed constant again at each reference, where printing a value such as a recursive function can change the message; an Assert of a string fails the same way.
  if let assertion = error as? TlaAssertionError, assertion.isStringMessage,
    isStartupErrorRethrown(environment),
    !isImpureDefinition(definition, environment, .rethrown)
  {
    let missing = definitionId + 1 - environment.startupErrors.items.count
    if missing > 0 {
      environment.startupErrors.items.append(contentsOf: repeatElement(nil, count: missing))
    }
    environment.startupErrors.items[definitionId] = assertion
  }
}

func throwStartupError(_ definitionId: Int, _ environment: Environment) throws {
  let errors = environment.startupErrors.items
  if definitionId < errors.count, let failure = errors[definitionId],
    isStartupErrorRethrown(environment)
  {
    throw failure
  }
}

func getBodyLiteral(_ body: Expression, _ environment: Environment) -> Value? {
  if body.kind == .letIn && environment.boundSubstitutions.lets.has(body) {
    return getBodyLiteral(body.body!, environment)
  }
  if (body.kind == .number || body.kind == .string) && !substitutedExpressions.has(body) {
    // A number that Int cannot hold gets its error from the body's evaluator.
    return body.kind == .number
      ? Int(exactly: body.value).map { .number($0) } : .string(TlaString.get(body.stringValue!))
  }
  return nil
}

func getLookupValue(_ definition: Definition, _ environment: Environment) throws -> Value? {
  if let value = try getStartupValue(definition, environment) { return value }
  return definition.kind == .operatorDef ? getBodyLiteral(definition.body, environment) : nil
}

func hasStartupValue(_ definition: Definition, _ environment: Environment) throws -> Bool {
  return try getStartupValue(definition, environment) != nil
}

func hasLookupValue(_ definition: Definition, _ environment: Environment) throws -> Bool {
  if try hasStartupValue(definition, environment) { return true }
  return definition.kind == .operatorDef && getBodyLiteral(definition.body, environment) != nil
}

func getEnteredFunctionBody(_ definition: Definition?, _ environment: Environment) throws
  -> Expression?
{
  guard let definition, definition.kind == .function else { return nil }
  return try hasLookupValue(definition, environment) ? nil : getFunctionConstruction(definition)
}

func evaluateAtStartup(
  _ definition: Definition, _ definitionId: Int, _ environment: Environment,
  _ isOverride: Bool = false
) throws {
  let context = Context(environment: environment, scope: nil, state: emptyState, next: nil)
  let value = try environment.runtime.evaluateAtStartup(
    {
      let startup = try toStartupValue(
        definition,
        try compileDefinitionBody(definition, environment, getInterpretedEntryEvaluator)(context))
      try normalizeDeeply(startup)
      return startup
    }, definition.name)
  try markNormalized(value)
  environment.startupValues.items[definitionId] = value
  if !isOverride { environment.recordedStartupIds?.items.append(definitionId) }
}

func getPendingSubstitute(_ substitute: StartupSubstitute, _ environment: Environment) -> Int? {
  guard let definitionId = environment.facts.ids.get(ObjectIdentifier(substitute.definition)),
    environment.startupValues.items[definitionId] == nil
      || isReevaluationShown(substitute.definition, environment)
  else { return nil }
  return definitionId
}

func getPendingDefinition(_ entry: StartupDefinition, _ environment: Environment) -> Int? {
  let definition = entry.definition
  if definition.kind == .operatorDef && definition.params.count > 0 { return nil }
  // TLC's lookup gives a definition the value set on its body, so processConstantDefns never normalizes it.
  if environment.bodyValues.has(definition.body) { return nil }
  if !isEvaluatedAtStartup(definition, environment) { return nil }
  guard let definitionId = environment.facts.ids.get(ObjectIdentifier(definition)),
    environment.startupValues.items[definitionId] == nil
      || (entry.isOverride && isReevaluationShown(definition, environment))
  else { return nil }
  return definitionId
}

func evaluateStartupDefinitions(
  _ modules: [StartupModule], _ environment: Environment
) throws {
  for module in modules {
    for substitute in module.substitutes {
      let definitionId = getPendingSubstitute(substitute, environment)
      if definitionId == nil { continue }
      let definition = substitute.definition
      do {
        try evaluateAtStartup(definition, definitionId!, environment)
        environment.evaluatedSubstitutes.add(definition)
      } catch {
        guard let evaluationError = error as? TlaEvaluationError else { throw error }
        if isEvaluatedAtStartup(definition, environment) { continue }
        let addendum =
          try isEvalException(evaluationError)
          ? "" : " - specifically: \(try evaluationError.message)"
        throw TlaConfigError(
          "The configuration file substitutes constant \(getKeyName(substitute.key)) with non-constant \(getKeyName(substitute.target))\(addendum)"
        )
      }
    }
    for entry in module.definitions {
      if entry.isOverride {
        environment.evaluatedSubstitutes.delete(entry.definition)
        environment.evaluatedOverrides.add(entry.definition)
      }
      let definitionId = getPendingDefinition(entry, environment)
      if definitionId == nil { continue }
      let definition = entry.definition
      do {
        try evaluateAtStartup(
          definition,
          definitionId!,
          environment,
          entry.isOverride
        )
      } catch {
        // TLC swallows whatever the definition throws, a stack overflow or an OutOfMemoryError included.
        if !(error is TlaEvaluationError) && !isVirtualMachineError(error) { throw error }
        keepStartupError(definition, definitionId!, environment, error)
      }
    }
  }
}
