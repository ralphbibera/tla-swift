import Foundation

struct TemporalWitness {
  let names: [String]
  let path: [LiveStep]
  let loop: Int
}

struct LiveTemporalProperty {
  let name: String
  let expression: Expression
  let context: Context?
}

private func liveConstantBool(
  _ expression: Expression, _ context: Context?, _ spec: Specification
) throws -> Bool {
  try spec.evaluator.evaluateBoolean(expression, context, nil, nil) { _ in
    EvaluationError(Code.liveStatePredicateNonBool, [])
  }
}

func callsPickSuccessor(_ expression: Expression) -> Bool {
  var visited = Set<Symbol>()
  func visit(_ expression: Expression) -> Bool {
    if expression.operation == .apply, expression.symbol?.name == "PickSuccessor" {
      return true
    }
    if let symbol = expression.symbol, let definition = symbol.definition,
      visited.insert(symbol).inserted
    {
      if visit(definition.body) { return true }
    }
    if expression.arguments.contains(where: visit) { return true }
    if expression.bounds.contains(where: { $0.domain.map(visit) ?? false }) { return true }
    return expression.other.map(visit) ?? false
  }
  return visit(expression)
}

func toLiveExpression(
  _ expression: Expression, _ context: Context?, _ spec: Specification
) throws -> LiveExpr {
  try convertLive(expression, context, spec, 0)
}

private func liveAtom(
  _ expression: Expression, _ context: Context?, _ spec: Specification, _ level: Level
) throws -> LiveExpr {
  if level == .constant {
    let value = try spec.evaluator.evaluateBoolean(expression, context, nil, nil) { _ in
      EvaluationError(Code.expectedValue, ["boolean", expression.location.description])
    }
    return createLiveBoolean(value)
  }
  if level <= .state {
    return LiveExpr(.state(expression, context))
  }
  if case .angleAction = expression.operation {
    let body = expression.arguments.count > 0 ? expression.arguments[0] : expression
    let subExpr = expression.arguments.count > 1 ? expression.arguments[1] : nil
    return LiveExpr(.action(body, subExpr, nil, context, nil))
  }
  return LiveExpr(.action(expression, nil, nil, context, nil))
}

private func convertLive(
  _ expression: Expression, _ context: Context?, _ spec: Specification, _ depth: Int
) throws -> LiveExpr {
  guard depth < 100 else { throw EvaluationError("Maximum liveness expansion depth exceeded") }
  if callsPickSuccessor(expression) {
    throw ConfigError(Code.liveWrongFormulaFormat)
  }
  let level = spec.getLevel(expression, context)
  let args = expression.arguments

  if expression.operation == .apply, let symbol = expression.symbol, symbol.kind == .definition,
    case .lazy(let lazy) = spec.evaluator.lookup(symbol, context)
  {
    return try convertLive(lazy.expression, lazy.context, spec, depth + 1)
  }

  if level == .temporal {
    switch expression.operation {
    case .apply:
      guard let symbol = expression.symbol else {
        return try liveAtom(expression, context, spec, level)
      }
      switch spec.evaluator.lookup(symbol, context) {
      case .lazy(let lazy) where symbol.kind == .definition:
        return try convertLive(lazy.expression, lazy.context, spec, depth + 1)
      case .symbol(let found):
        guard let def = found.definition, def.builtin == nil else {
          return try liveAtom(expression, context, spec, level)
        }
        if def.isRecursive && def.body.operation != .ifThenElse {
          return try liveAtom(expression, context, spec, level)
        }
        return try convertLive(
          def.body, spec.evaluator.bindParameters(def, args, context), spec, depth + 1)
      default:
        return try liveAtom(expression, context, spec, level)
      }
    case .label:
      return try convertLive(args[0], context, spec, depth + 1)
    case .letIn:
      return try convertLive(
        args[0], spec.evaluator.bindDefinitions(expression, context), spec, depth + 1)
    case .substitution:
      return try convertLive(
        args[0], spec.evaluator.bindSubstitutions(expression, context), spec, depth + 1)
    case .not:
      return createLiveNot(try convertLive(args[0], context, spec, depth + 1))
    case .always:
      return createLiveAlways(try convertLive(args[0], context, spec, depth + 1))
    case .eventually:
      return createLiveEventually(try convertLive(args[0], context, spec, depth + 1))
    case .leadsTo:
      let left = try convertLive(args[0], context, spec, depth + 1)
      let right = try convertLive(args[1], context, spec, depth + 1)
      return createLiveAlways(
        createLivePair(1, createLiveNot(left), createLiveEventually(right)))
    case .and, .conjunctionList:
      let children = try args.map { try convertLive($0, context, spec, depth + 1) }
      return createLiveJunction(0, children)
    case .or, .disjunctionList:
      let children = try args.map { try convertLive($0, context, spec, depth + 1) }
      return createLiveJunction(1, children)
    case .implies:
      let left = try convertLive(args[0], context, spec, depth + 1)
      let right = try convertLive(args[1], context, spec, depth + 1)
      return createLivePair(1, createLiveNot(left), right)
    case .ifThenElse:
      if spec.getLevel(args[0], context) == .constant {
        if try liveConstantBool(args[0], context, spec) {
          return try convertLive(args[1], context, spec, depth + 1)
        }
        return try convertLive(args[2], context, spec, depth + 1)
      }
      let guardExpr = try convertLive(args[0], context, spec, depth + 1)
      let yes = try convertLive(args[1], context, spec, depth + 1)
      let no = try convertLive(args[2], context, spec, depth + 1)
      return createLivePair(1,
        createLivePair(0, guardExpr, yes),
        createLivePair(0, createLiveNot(guardExpr), no))
    case .boundedForall, .boundedExists:
      guard args.count == 1,
        expression.bounds.allSatisfy({
          $0.domain.map { spec.getLevel($0, context) == .constant } == true
        })
      else {
        throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
      }
      var operands: [LiveExpr] = []
      do {
        _ = try spec.evaluator.forEachContext(expression, context, nil, nil, []) { inner in
          operands.append(try convertLive(args[0], inner, spec, depth + 1))
          return true
        }
      } catch let error as EvaluationError {
        throw ConfigError(
          Code.liveCannotHandleFormula, expression.location.description, error.message)
      }
      let isForall = expression.operation == .boundedForall
      if operands.isEmpty { return createLiveBoolean(isForall) }
      return createLiveJunction(isForall ? 0 : 1, operands)
    case .weakFairness, .strongFairness:
      let subscriptExpr = args[0]
      let actionBody = args[1]
      let taken = Expression(.angleAction, [actionBody, subscriptExpr], at: expression.location)
      let enabled = LiveExpr(.enabled(taken, context))
      let disabled = createLiveNot(enabled)
      let takenAtom = LiveExpr(.action(taken, nil, nil, context, enabled))
      if expression.operation == .weakFairness {
        return createLiveAlways(createLiveEventually(createLivePair(1, disabled, takenAtom)))
      }
      return createLivePair(1,
        createLiveEventually(createLiveAlways(disabled)),
        createLiveAlways(createLiveEventually(takenAtom)))
    default:
      throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
    }
  }

  if expression.operation == .apply, let symbol = expression.symbol {
    if case .symbol(let found) = spec.evaluator.lookup(symbol, context),
      let def = found.definition, def.builtin == nil, !def.isRecursive
    {
      let bound = spec.evaluator.bindParameters(def, args, context)
      if def.body.operation == .always || def.body.operation == .eventually
        || def.body.operation == .leadsTo || def.body.operation == .weakFairness
        || def.body.operation == .strongFairness || def.body.operation == .or
        || def.body.operation == .and || def.body.operation == .conjunctionList
        || def.body.operation == .disjunctionList
      {
        return try convertLive(def.body, bound, spec, depth + 1)
      }
      if level == .action && spec.getLevel(def.body, bound) != .action {
        return try convertLive(def.body, bound, spec, depth + 1)
      }
    }
  }
  return try liveAtom(expression, context, spec, level)
}

func liveFormula(
  properties: [LiveTemporalProperty], temporals: [LiveTemporalProperty], spec: Specification
) throws -> LiveExpr {
  let fairness = try temporals.map { try toLiveExpression($0.expression, $0.context, spec) }
  let negations = try properties.map {
    createLiveNot(try toLiveExpression($0.expression, $0.context, spec))
  }
  let violation = negations.count == 1 ? negations[0] : createLiveJunction(1, negations)
  return fairness.isEmpty ? violation : createLiveJunction(0, fairness + [violation])
}

func liveHoldsState(_ atom: LiveExpr, state: State, spec: Specification) throws -> Bool {
  switch atom.kind {
  case .state(let expression, let context):
    return try spec.evaluator.evaluateBoolean(
      expression, context, state, State(count: state.values.count)) { _ in
        EvaluationError(Code.liveStatePredicateNonBool, [])
      }
  case .enabled(let step, let context):
    return try spec.evaluator.isEnabled(step, context, state)
  default:
    return try liveHoldsAction(atom, state, state, spec)
  }
}

func liveHoldsAction(
  _ atom: LiveExpr, _ state: State, _ next: State, _ spec: Specification
) throws -> Bool {
  switch atom.kind {
  case .action(let expression, let subscriptExpr, _, let context, _):
    if let subscriptExpr {
      let before = try spec.evaluator.evaluate(subscriptExpr, context, state, nil, [])
      let after = try spec.evaluator.evaluate(subscriptExpr, context, next, nil, [])
      if before.description == after.description { return false }
    }
    return try spec.evaluator.evaluateBoolean(expression, context, state, next) { _ in
      EvaluationError(Code.liveEncounteredNonboolPredicate, [])
    }
  case .state, .enabled:
    return try liveHoldsState(atom, state: state, spec: spec)
  case .not(let body):
    return try !liveHoldsAction(body, state, next, spec)
  case .and(let operands):
    for operand in operands {
      if try !liveHoldsAction(operand, state, next, spec) { return false }
    }
    return true
  case .or(let operands):
    for operand in operands {
      if try liveHoldsAction(operand, state, next, spec) { return true }
    }
    return false
  case .next(let body):
    return try liveHoldsAction(body, next, next, spec)
  case .boolean(let value):
    return value
  default:
    throw EvaluationError(Code.liveCannotEvalFormula, [])
  }
}

func evaluateLiveOnLasso(
  _ expression: LiveExpr, _ states: [State], _ cycleStart: Int, _ position: Int,
  _ spec: Specification
) throws -> Bool {
  switch expression.kind {
  case .boolean(let value): return value
  case .state, .enabled:
    return try liveHoldsState(expression, state: states[position], spec: spec)
  case .action:
    let next = position + 1 < states.count ? states[position + 1] : states[cycleStart]
    return try liveHoldsAction(expression, states[position], next, spec)
  case .not(let body):
    return try !evaluateLiveOnLasso(body, states, cycleStart, position, spec)
  case .and(let operands):
    for operand in operands {
      if try !evaluateLiveOnLasso(operand, states, cycleStart, position, spec) { return false }
    }
    return true
  case .or(let operands):
    for operand in operands {
      if try evaluateLiveOnLasso(operand, states, cycleStart, position, spec) { return true }
    }
    return false
  case .always(let body):
    for index in min(position, cycleStart)..<states.count {
      if try !evaluateLiveOnLasso(body, states, cycleStart, index, spec) { return false }
    }
    return true
  case .eventually(let body):
    for index in min(position, cycleStart)..<states.count {
      if try evaluateLiveOnLasso(body, states, cycleStart, index, spec) { return true }
    }
    return false
  case .next(let body):
    let nextPosition = position + 1 < states.count ? position + 1 : cycleStart
    return try evaluateLiveOnLasso(body, states, cycleStart, nextPosition, spec)
  }
}
