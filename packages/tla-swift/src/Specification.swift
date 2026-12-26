/// A module with its config applied: what to start from, how to step and what to check.
final class Specification {
  typealias Check = (name: String, action: Action)

  let module: Module
  let evaluator = Evaluator()
  private let config: Config
  private(set) var initial: [Action] = []
  private(set) var next: Action?
  private(set) var actions: [Action] = []
  private(set) var invariants: [Check] = []
  private(set) var impliedInitials: [Check] = []
  private(set) var impliedActions: [Check] = []
  private(set) var temporals: [Check] = []
  private(set) var impliedTemporals: [Check] = []
  private(set) var constraints: [OperatorDefinition] = []
  private(set) var actionConstraints: [OperatorDefinition] = []
  private(set) var postconditions: [OperatorDefinition] = []
  private var specification: OperatorDefinition?
  private var symbols: [String: Symbol] = [:]

  init(module: Module, config: Config) throws {
    self.module = module
    self.config = config
    for symbol in module.symbols { symbols[symbol.name] = symbol }
    try applyConstants()
    evaluateConstants()
    try applyConfig()
  }

  private func applyConstants() throws {
    for constant in config.constants {
      guard let symbol = symbols[constant.name] else {
        throw ConfigError(Code.configIdDoesNotAppearInSpec, constant.name)
      }
      guard constant.arguments.isEmpty else {
        throw ConfigError(Code.configWrongSubstitutionNumberOfArgs, constant.name, constant.name)
      }
      symbol.replacement = .value(constant.value)
    }
    let overridden = Set(config.overrides.filter { $0.module == nil }.map(\.name))
    for constant in module.constants
    where constant.replacement == nil && !overridden.contains(constant.name) {
      throw ConfigError(Code.configValueNotAssignedToConstantParam, constant.name)
    }
    for override in config.overrides where override.module == nil {
      guard let symbol = symbols[override.name] else {
        throw ConfigError(Code.configIdDoesNotAppearInSpec, override.name)
      }
      guard !overridden.contains(override.target) else {
        throw ConfigError(Code.configRhsIdAppearedAfterLhsId, override.target)
      }
      guard let target = symbols[override.target] else {
        throw ConfigError(Code.configWrongSubstitution, override.name, override.target)
      }
      guard target.arity == symbol.arity else {
        throw ConfigError(
          Code.configWrongSubstitutionNumberOfArgs, override.name, override.target)
      }
      symbol.replacement = target.replacement ?? .symbol(target)
    }
  }

  /// Computes constant definitions once. One that fails is left to fail where it is used.
  private func evaluateConstants() {
    for symbol in module.definitions where symbol.arity == 0 && symbol.replacement == nil {
      guard let definition = symbol.definition, getLevel(definition.body, nil) == .constant else {
        continue
      }
      let value =
        definition.builtin != nil
        ? try? definition.builtin!([]) : try? evaluator.evaluate(definition.body)
      guard let value else { continue }
      try? value.normalizeDeeply()
      symbol.replacement = .value(value)
    }
  }

  /// The level once substitutions and overrides are followed.
  func getLevel(_ expression: Expression, _ context: Context?) -> Level {
    var visited: Set<Symbol> = []
    func visit(_ expression: Expression, _ context: Context?) -> Level {
      switch expression.operation {
      case .always, .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness,
        .temporalExists, .temporalForall:
        return .temporal
      case .prime, .unchanged, .squareAction, .angleAction, .compose: return .action
      case .enabled: return .state
      case .substitution:
        return visit(
          expression.arguments[0], evaluator.bindSubstitutions(expression, context))
      default: break
      }
      var level = Level.constant
      func include(_ part: Expression, _ context: Context?) {
        level = max(level, visit(part, context))
      }
      for argument in expression.arguments { include(argument, context) }
      for bound in expression.bounds { if let domain = bound.domain { include(domain, context) } }
      if let other = expression.other { include(other, context) }
      for update in expression.updates {
        for key in update.path { include(key, context) }
        include(update.value, context)
      }
      if let symbol = expression.symbol {
        switch evaluator.lookup(symbol, context) {
        case .lazy(let lazy): include(lazy.expression, lazy.context)
        case .symbol(let found):
          if let definition = found.definition, visited.insert(found).inserted {
            include(
              definition.body,
              evaluator.bindParameters(definition, expression.arguments, context))
            visited.remove(found)
          }
        case .value: break
        case nil: if symbol.kind == .variable { level = max(level, .state) }
        }
      }
      return level
    }
    return visit(expression, context)
  }

  private func find(_ kind: String, _ name: String) throws -> OperatorDefinition? {
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, kind, name)
    }
    if case .value(let value) = symbol.replacement {
      guard case .bool(true) = value else {
        throw ConfigError(Code.configIdHasValue, kind, name, value.description)
      }
      return nil
    }
    guard symbol.arity == 0 else { throw ConfigError(Code.configIdRequiresNoArg, kind, name) }
    if case .symbol(let target) = symbol.replacement { return target.definition }
    return symbol.definition
  }

  private func findFormula(_ kind: String, _ name: String) throws -> OperatorDefinition {
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, kind, name)
    }
    guard case .definition = symbol.kind, let definition = try? find(kind, name) else {
      if symbol.arity > 0 { throw ConfigError(Code.configIdRequiresNoArg, kind, name) }
      throw ConfigError(Code.configIdMustNotBeConstant, kind, name)
    }
    return definition
  }

  private func applyConfig() throws {
    for name in config.names["INVARIANT"] ?? [] {
      guard let definition = try find("invariant", name) else {
        EvaluationError.reporter.warn(Code.invariantConstantLevel, [name, "TRUE"])
        continue
      }
      guard getLevel(definition.body, nil) <= .state else {
        throw ConfigError(Code.invariantViolatedLevel, name)
      }
      invariants.append((name, Action(definition.body, nil, definition)))
    }
    if let name = config["SPECIFICATION"] {
      guard config["INIT"] == nil, config["NEXT"] == nil else {
        throw ConfigError(Code.configNotBothSpecAndInit)
      }
      guard let symbol = symbols[name] else {
        throw ConfigError(Code.configSpecifiedNotDefined, "name", name)
      }
      if case .value(let value) = symbol.replacement {
        throw ConfigError(Code.configIdHasValue, "value", name, value.description)
      }
      guard symbol.arity == 0, let definition = symbol.definition else {
        throw ConfigError(Code.configIdRequiresNoArg, name)
      }
      specification = definition
      try addSpecification(definition.body, nil, definition)
    } else {
      if let name = config["INIT"] {
        let definition = try findFormula("initial predicate", name)
        initial.append(Action(definition.body, nil, definition))
      }
      if let name = config["NEXT"] {
        let definition = try findFormula("next state action", name)
        next = Action(definition.body, nil, definition)
      }
    }
    for name in config.names["PROPERTY"] ?? [] {
      guard let definition = try find("property", name) else { continue }
      if getLevel(definition.body, nil) == .state {
        EvaluationError.reporter.warn(Code.liveFormulaStateLevel, [name])
      }
      try addProperty(name, definition.body, nil)
    }
    let hasChecks =
      !impliedActions.isEmpty || !invariants.isEmpty || !impliedTemporals.isEmpty
    if initial.isEmpty, hasChecks || !impliedInitials.isEmpty || !module.variables.isEmpty {
      throw ConfigError(Code.configMissingInit)
    }
    if next == nil, hasChecks { throw ConfigError(Code.configMissingNext) }
    constraints = try (config.names["CONSTRAINT"] ?? []).compactMap {
      try find("constraint", $0)
    }
    actionConstraints = try (config.names["ACTION_CONSTRAINT"] ?? []).compactMap {
      try find("action constraint", $0)
    }
    postconditions = try (config.names["POSTCONDITION"] ?? []).compactMap {
      try find("post condition", $0)
    }
    if let next { actions = evaluator.splitActions(next.expression, next.context, next.definition) }
  }

  private enum Unfolded {
    case formula(Expression, Context?, OperatorDefinition?)
    case constant(Bool)
  }

  /// Follows names and wrappers until a formula with structure of its own.
  private func unfold(
    _ expression: Expression, _ context: Context?, _ definition: OperatorDefinition?,
    stops: (OperatorDefinition) -> Bool = { _ in false }
  ) throws -> Unfolded {
    switch expression.operation {
    case .label: return try unfold(expression.arguments[0], context, definition, stops: stops)
    case .letIn:
      return try unfold(
        expression.arguments[0], evaluator.bindDefinitions(expression, context), definition,
        stops: stops)
    case .substitution:
      return try unfold(
        expression.arguments[0], evaluator.bindSubstitutions(expression, context), definition,
        stops: stops)
    case .apply:
      guard let symbol = expression.symbol else { break }
      switch evaluator.lookup(symbol, context) {
      case .value(let value):
        guard case .bool(let isTrue) = value else {
          throw ConfigError(Code.configOpIsEqual, symbol.name, value.description, "spec")
        }
        guard isTrue else { throw ConfigError(Code.configSpecIsTrivial, symbol.name) }
        return .constant(true)
      case .lazy(let lazy):
        return try unfold(lazy.expression, lazy.context, definition, stops: stops)
      case .symbol(let found):
        guard let called = found.definition, !called.isRecursive, called.builtin == nil else {
          break
        }
        let extended = evaluator.bindParameters(called, expression.arguments, context)
        if stops(called) { return .formula(called.body, extended, called) }
        return try unfold(called.body, extended, called, stops: stops)
      case nil: break
      }
    default: break
    }
    return .formula(expression, context, definition)
  }

  private func addSpecification(
    _ expression: Expression, _ context: Context?, _ definition: OperatorDefinition?
  ) throws {
    let unfolded = try unfold(expression, context, definition) {
      self.getLevel($0.body, context) == .state
    }
    guard case .formula(let formula, let inner, let owner) = unfolded else { return }
    let level = getLevel(formula, inner)
    if level == .state, expression.operation == .apply {
      initial.append(Action(formula, inner, owner))
      return
    }
    switch formula.operation {
    case .and, .conjunctionList:
      for argument in formula.arguments { try addSpecification(argument, inner, nil) }
      return
    case .temporalExists, .temporalForall:
      throw ConfigError(Code.specificationFeaturesTemporalQuantifier)
    case .always:
      let body = formula.arguments[0]
      if getLevel(body, inner) <= .state {
        throw ConfigError(Code.liveCannotHandleFormula, body.location.description)
      }
      guard case .formula(let action, let actionContext, _) = try unfold(body, inner, nil),
        action.operation == .squareAction
      else { break }
      warnAboutSubscript(action.arguments[1], actionContext)
      guard next == nil else { throw ConfigError(Code.cantHandleTooManyNextStateRels) }
      next = Action(action.arguments[0], actionContext, nil)
      return
    default: break
    }
    switch level {
    case .constant, .state: initial.append(Action(formula, inner, nil))
    case .temporal: temporals.append((formula.location.description, Action(formula, inner, nil)))
    case .action: throw ConfigError(Code.cantHandleConjunct, formula.location.description)
    }
  }

  private func warnAboutSubscript(_ expression: Expression, _ context: Context?) {
    var found: Set<Symbol> = []
    func collect(_ expression: Expression, _ context: Context?) {
      if let variable = evaluator.findVariable(expression, context) {
        found.insert(variable)
      } else if case .formula(let formula, let inner, _)? = try? unfold(expression, context, nil),
        formula.operation == .tuple
      {
        for argument in formula.arguments { collect(argument, inner) }
      }
    }
    collect(expression, context)
    for variable in module.variables where !found.contains(variable) {
      EvaluationError.reporter.warn(Code.subscriptContainNoStateVar, [variable.name])
    }
  }

  private func addProperty(
    _ name: String, _ expression: Expression, _ context: Context?
  ) throws {
    var name = name
    let unfolded = try unfold(expression, context, nil)
    if case .formula(_, _, let owner?) = unfolded { name = owner.name }
    guard case .formula(let formula, let inner, _) = unfolded else { return }
    switch formula.operation {
    case .and, .conjunctionList:
      for argument in formula.arguments {
        try addProperty(argument.location.description, argument, inner)
      }
      return
    case .implies:
      let left = formula.arguments[0]
      if let specification, left.symbol?.definition === specification {
        return try addProperty(name, formula.arguments[1], inner)
      }
    case .boundedForall:
      if getLevel(formula, inner) == .temporal {
        var contexts: [Context?] = []
        let isListed = try? evaluator.forEachContext(formula, inner, nil, nil, []) {
          contexts.append($0)
          return true
        }
        if isListed != nil {
          guard !contexts.isEmpty else { throw ConfigError(Code.liveFormulaTautology) }
          let body = formula.arguments[0]
          for extended in contexts {
            try addProperty(body.location.description, body, extended)
          }
          return
        }
      }
    case .always:
      let body = formula.arguments[0]
      if body.operation == .squareAction {
        impliedActions.append((name, Action(body, inner, nil)))
      } else if getLevel(body, inner) <= .state {
        if body.operation == .apply, body.arguments.isEmpty, let symbol = body.symbol {
          name = symbol.name
        }
        invariants.append((name, Action(body, inner, nil)))
      } else {
        impliedTemporals.append((name, Action(formula, inner, nil)))
      }
      return
    default: break
    }
    switch getLevel(formula, inner) {
    case .constant, .state: impliedInitials.append((name, Action(formula, inner, nil)))
    case .temporal: impliedTemporals.append((name, Action(formula, inner, nil)))
    case .action:
      let code: Int
      switch formula.operation {
      case .squareAction: code = Code.configPropertyActionLevelSquareASubV
      case .angleAction: code = Code.configPropertyActionLevelAngleASubV
      default: code = Code.configPropertyActionLevel
      }
      throw ConfigError(code, name, formula.location.description)
    }
  }
}
