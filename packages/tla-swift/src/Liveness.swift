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
  let value = try spec.evaluator.evaluate(expression, context, nil, nil)
  guard case .bool(let isTrue) = value else {
    throw EvaluationError(Code.expectedValue, ["boolean", value.description])
  }
  return isTrue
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

private final class LiveLevelCache {
  private struct Key: Hashable {
    let expression: Expression
    let context: Context?

    static func == (lhs: Key, rhs: Key) -> Bool {
      lhs.expression === rhs.expression && lhs.context === rhs.context
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(expression))
      hasher.combine(context.map { ObjectIdentifier($0) })
    }
  }
  private let spec: Specification
  private var values: [Key: Level] = [:]

  init(_ spec: Specification) { self.spec = spec }

  func getLevel(_ expression: Expression, _ context: Context?) -> Level {
    let key = Key(expression: expression, context: context)
    if let existing = values[key] { return existing }
    let value = spec.getLevel(expression, context)
    values[key] = value
    return value
  }
}

func toLiveExpression(
  _ expression: Expression, _ context: Context?, _ spec: Specification
) throws -> LiveExpr {
  try convertLive(expression, context, spec, 0, LiveLevelCache(spec))
}

private func liveAtom(
  _ expression: Expression, _ context: Context?, _ spec: Specification, _ level: Level
) throws -> LiveExpr {
  if level == .constant {
    let value = try spec.evaluator.evaluate(expression, context, nil, nil)
    guard case .bool(let isTrue) = value else {
      let detail = if case .string = value { expression.location.description } else { value.description }
      throw EvaluationError(Code.expectedValue, ["boolean", detail])
    }
    return createLiveBoolean(isTrue)
  }
  if level <= .state {
    return LiveExpr(.state(expression, context))
  }
  if case .angleAction = expression.operation {
    let body = expression.arguments.count > 0 ? expression.arguments[0] : expression
    let subExpr = expression.arguments.count > 1 ? expression.arguments[1] : nil
    let variables = subExpr.flatMap { liveSubscriptVariables($0, context, spec) }
    return LiveExpr(.action(body, subExpr, variables, context, nil))
  }
  return LiveExpr(.action(expression, nil, nil, context, nil))
}

func liveSubscriptVariables(
  _ expression: Expression, _ context: Context?, _ spec: Specification
) -> [Int]? {
  var visited = Set<ObjectIdentifier>()
  return liveUnchangedVariables(expression, spec, &visited)
}

func liveIsUnchangedStep(
  _ atom: LiveExpr, _ state: State, _ next: State, _ spec: Specification
) throws -> Bool {
  guard case .action(_, let subscriptExpr?, let variables, let context, _) = atom.kind else {
    return false
  }
  if let variables {
    var isKnown = true
    for index in variables {
      guard index < state.values.count, index < next.values.count,
        let value = state.values[index], let nextValue = next.values[index]
      else {
        isKnown = false
        break
      }
      if try !value.isEqual(to: nextValue) { return false }
    }
    if isKnown { return true }
  }
  let before = try spec.evaluator.evaluate(subscriptExpr, context, state, nil, [])
  let after = try spec.evaluator.evaluate(subscriptExpr, context, next, nil, [])
  return try before.isEqual(to: after)
}

private func containsParameterLocation(_ expression: Expression, _ location: String) -> Bool {
  if expression.symbol?.kind == .parameter, expression.location.description == location {
    return true
  }
  if expression.arguments.contains(where: { containsParameterLocation($0, location) }) {
    return true
  }
  for bound in expression.bounds {
    if let domain = bound.domain, containsParameterLocation(domain, location) { return true }
  }
  if let other = expression.other, containsParameterLocation(other, location) { return true }
  return false
}

private func convertLive(
  _ expression: Expression, _ context: Context?, _ spec: Specification, _ depth: Int,
  _ levels: LiveLevelCache
) throws -> LiveExpr {
  guard depth < 100 else { throw EvaluationError("Maximum liveness expansion depth exceeded") }
  if callsPickSuccessor(expression) {
    throw ConfigError(Code.liveWrongFormulaFormat)
  }
  let level = levels.getLevel(expression, context)
  let args = expression.arguments
  if level == .temporal, let symbol = expression.symbol, symbol.kind == .parameter {
    throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
  }

  if expression.operation == .apply, let symbol = expression.symbol,
    symbol.kind != .parameter, symbol.kind == .definition,
    case .lazy(let lazy) = spec.evaluator.lookup(symbol, context)
  {
    return try convertLive(lazy.expression, lazy.context, spec, depth + 1, levels)
  }

  if level == .temporal {
    switch expression.operation {
    case .apply:
      guard let symbol = expression.symbol else {
        return try liveAtom(expression, context, spec, level)
      }
      switch spec.evaluator.lookup(symbol, context) {
      case .lazy(let lazy) where symbol.kind == .definition:
        return try convertLive(lazy.expression, lazy.context, spec, depth + 1, levels)
      case .symbol(let found):
        if symbol.kind == .constant, symbol.replacement == nil,
          found.definition?.builtin == nil, found.definition != nil,
          !BUILTIN_OPERATORS.contains(where: { $0.name == found.name })
        {
          throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
        }
        guard let def = found.definition, def.builtin == nil else {
          return try liveAtom(expression, context, spec, level)
        }
        if def.isRecursive && def.body.operation != .ifThenElse {
          return try liveAtom(expression, context, spec, level)
        }
        do {
          return try convertLive(
            def.body, spec.evaluator.bindParameters(def, args, context), spec, depth + 1,
            levels)
        } catch let error as ConfigError where error.code == Code.liveCannotHandleFormula {
          if def.isRecursive {
            throw error
          }
          if let location = error.parameters.first, containsParameterLocation(def.body, location) {
            throw error
          }
          throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
        }
      default:
        return try liveAtom(expression, context, spec, level)
      }
    case .label:
      return try convertLive(args[0], context, spec, depth + 1, levels)
    case .letIn:
      return try convertLive(
        args[0], spec.evaluator.bindDefinitions(expression, context), spec, depth + 1, levels)
    case .substitution:
      return try convertLive(
        args[0], spec.evaluator.bindSubstitutions(expression, context), spec, depth + 1, levels)
    case .not:
      return createLiveNot(try convertLive(args[0], context, spec, depth + 1, levels))
    case .always:
      return createLiveAlways(try convertLive(args[0], context, spec, depth + 1, levels))
    case .eventually:
      return createLiveEventually(try convertLive(args[0], context, spec, depth + 1, levels))
    case .leadsTo:
      let left = try convertLive(args[0], context, spec, depth + 1, levels)
      let right = try convertLive(args[1], context, spec, depth + 1, levels)
      return createLiveAlways(
        createLivePair(1, createLiveNot(left), createLiveEventually(right)))
    case .and, .conjunctionList:
      let children = try args.map { try convertLive($0, context, spec, depth + 1, levels) }
      return createLiveJunction(0, children)
    case .or, .disjunctionList:
      let children = try args.map { try convertLive($0, context, spec, depth + 1, levels) }
      return createLiveJunction(1, children)
    case .implies:
      let left = try convertLive(args[0], context, spec, depth + 1, levels)
      let right = try convertLive(args[1], context, spec, depth + 1, levels)
      return createLivePair(1, createLiveNot(left), right)
    case .ifThenElse:
      if levels.getLevel(args[0], context) == .constant {
        if try liveConstantBool(args[0], context, spec) {
          return try convertLive(args[1], context, spec, depth + 1, levels)
        }
        return try convertLive(args[2], context, spec, depth + 1, levels)
      }
      let guardExpr = try convertLive(args[0], context, spec, depth + 1, levels)
      let yes = try convertLive(args[1], context, spec, depth + 1, levels)
      let no = try convertLive(args[2], context, spec, depth + 1, levels)
      return createLivePair(1,
        createLivePair(0, guardExpr, yes),
        createLivePair(0, createLiveNot(guardExpr), no))
    case .boundedForall, .boundedExists:
      let isForall = expression.operation == .boundedForall
      var operands: [LiveExpr] = []
      do {
        _ = try spec.evaluator.forEachContext(expression, context, nil, nil, []) { inner in
          operands.append(try convertLive(args[0], inner, spec, depth + 1, levels))
          return true
        }
      } catch let error as EvaluationError {
        if isForall {
          throw ConfigError(
            Code.liveCannotHandleFormula, expression.location.description, error.message)
        }
        throw ConfigError(Code.liveCannotHandleFormula, expression.location.description)
      }
      if operands.isEmpty { return createLiveBoolean(isForall) }
      return createLiveJunction(isForall ? 0 : 1, operands)
    case .weakFairness, .strongFairness:
      let subscriptExpr = args[0]
      let actionBody = args[1]
      let taken = Expression(.angleAction, [actionBody, subscriptExpr], at: actionBody.location)
      let enabled = LiveExpr(.enabled(taken, context))
      let disabled = createLiveNot(enabled)
      let variables = liveSubscriptVariables(subscriptExpr, context, spec)
      let takenAtom = LiveExpr(.action(actionBody, subscriptExpr, variables, context, enabled))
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

  if expression.operation == .apply, let symbol = expression.symbol,
    symbol.kind != .parameter
  {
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
        return try convertLive(def.body, bound, spec, depth + 1, levels)
      }
      if level == .action && levels.getLevel(def.body, bound) != .action {
        return try convertLive(def.body, bound, spec, depth + 1, levels)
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
    return try spec.evaluator.isEnabled(step, Context.branch(context), state)
  default:
    return try liveHoldsAction(atom, state, state, spec)
  }
}

func liveHoldsAction(
  _ atom: LiveExpr, _ state: State, _ next: State, _ spec: Specification
) throws -> Bool {
  switch atom.kind {
  case .action(let expression, _, _, let context, _):
    if try liveIsUnchangedStep(atom, state, next, spec) { return false }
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

final class LiveLassoCache {
  private struct Key: Hashable {
    let expression: LiveExpr
    let position: Int

    static func == (lhs: Key, rhs: Key) -> Bool {
      lhs.expression === rhs.expression && lhs.position == rhs.position
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(expression))
      hasher.combine(position)
    }
  }
  private var values: [Key: Bool] = [:]

  func value(_ expression: LiveExpr, _ position: Int) -> Bool? {
    values[Key(expression: expression, position: position)]
  }

  func store(_ expression: LiveExpr, _ position: Int, _ value: Bool) {
    values[Key(expression: expression, position: position)] = value
  }
}

func evaluateLiveOnLasso(
  _ expression: LiveExpr, _ states: [State], _ cycleStart: Int, _ position: Int,
  _ spec: Specification, _ cache: LiveLassoCache? = nil
) throws -> Bool {
  if let cache, let value = cache.value(expression, position) { return value }
  let result: Bool
  switch expression.kind {
  case .boolean(let value): return value
  case .state, .enabled:
    result = try liveHoldsState(expression, state: states[position], spec: spec)
  case .action:
    let next = position + 1 < states.count ? states[position + 1] : states[cycleStart]
    result = try liveHoldsAction(expression, states[position], next, spec)
  case .not(let body):
    result = try !evaluateLiveOnLasso(body, states, cycleStart, position, spec, cache)
  case .and(let operands):
    var value = true
    for operand in operands {
      if try !evaluateLiveOnLasso(operand, states, cycleStart, position, spec, cache) {
        value = false
        break
      }
    }
    result = value
  case .or(let operands):
    var value = false
    for operand in operands {
      if try evaluateLiveOnLasso(operand, states, cycleStart, position, spec, cache) {
        value = true
        break
      }
    }
    result = value
  case .always(let body):
    var value = true
    for index in min(position, cycleStart)..<states.count {
      if try !evaluateLiveOnLasso(body, states, cycleStart, index, spec, cache) {
        value = false
        break
      }
    }
    result = value
  case .eventually(let body):
    var value = false
    for index in min(position, cycleStart)..<states.count {
      if try evaluateLiveOnLasso(body, states, cycleStart, index, spec, cache) {
        value = true
        break
      }
    }
    result = value
  case .next(let body):
    let nextPosition = position + 1 < states.count ? position + 1 : cycleStart
    result = try evaluateLiveOnLasso(body, states, cycleStart, nextPosition, spec, cache)
  }
  cache?.store(expression, position, result)
  return result
}
