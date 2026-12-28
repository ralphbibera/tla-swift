/// A module with its config applied: what to start from, how to step and what to check.
final class Specification {
  typealias Check = (name: String, action: Action)

  let module: Module
  let evaluator = Evaluator()
  private let config: Config
  private let runtimeInvariants: [(name: String, definition: OperatorDefinition)]
  private let postconditionOperators: [(module: String, operator: String)]
  private(set) var missingPostconditions: [(module: String, operator: String)] = []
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
  private(set) var periodic: OperatorDefinition?
  private(set) var rlReward: OperatorDefinition?
  private(set) var symmetry: SymmetryGroup?
  private(set) var view: OperatorDefinition?
  var loadedTrace: TraceReplay?
  private(set) var alias: OperatorDefinition?
  private(set) var possibleChecks: [Check] = []
  private var specification: OperatorDefinition?
  private var symbols: [String: Symbol] = [:]
  private var definitionLevels: [Symbol: Level] = [:]
  private var activeLevels: Set<Symbol> = []
  private var expressionLevels: [ObjectIdentifier: Level] = [:]
  var tlcOrder: TlcOrder?

  func impliedTemporalFairnessTautologies() -> [
    (name: String, location: Location, specName: String, specLocation: Location)
  ] {
    guard let specification, !temporals.isEmpty, !impliedTemporals.isEmpty,
      Set(impliedTemporals.map(\.name)).count == 1
    else { return [] }
    func signatures(_ expression: Expression, _ context: Context?) -> [String] {
      guard let live = try? toLiveExpression(expression, context, self) else { return [] }
      return liveConjunctSignatures(live).sorted()
    }
    let fairness = temporals.flatMap { signatures($0.action.expression, $0.action.context) }.sorted()
    guard !fairness.isEmpty else { return [] }
    var grouped: [String: (location: Location, signatures: [String])] = [:]
    for item in impliedTemporals {
      let found = signatures(item.action.expression, item.action.context)
      if var existing = grouped[item.name] {
        existing.signatures.append(contentsOf: found)
        grouped[item.name] = existing
      } else {
        let location = symbols[item.name]?.location ?? item.action.expression.location
        grouped[item.name] = (location, found)
      }
    }
    func references(_ expression: Expression, _ name: String, _ depth: Int = 0) -> Bool {
      if expression.symbol?.name == name || expression.parts.first?.name == name { return true }
      if depth < 4, let definition = expression.symbol?.definition,
        references(definition.body, name, depth + 1)
      {
        return true
      }
      return expression.arguments.contains { references($0, name, depth) }
    }
    return grouped.compactMap { name, entry in
      guard entry.signatures.sorted() == fairness, name != specification.name,
        references(specification.body, name)
      else { return nil }
      return (name, entry.location, specification.name, specification.location)
    }.sorted { $0.name < $1.name }
  }

  var orderedVariables: [Symbol] {
    let variables = module.variables
    guard variables.count > 1, let tlcOrder else { return variables }
    var byName: [String: Symbol] = [:]
    for variable in variables { byName[variable.name] = variable }
    var ordered: [Symbol] = []
    for name in tlcOrder.getDeclarationOrder("variable") {
      if let variable = byName.removeValue(forKey: name) { ordered.append(variable) }
    }
    ordered.append(contentsOf: variables.filter { byName[$0.name] != nil })
    return ordered
  }
  var aliasName: String? { config["ALIAS"] }
  var hasPostconditions: Bool { !postconditionOperators.isEmpty }
  var supportsTypedSearch: Bool {
    let allowed: Set<String> = ["INIT", "NEXT", "INVARIANT", "SPECIFICATION"]
    return Set(config.names.keys).isSubset(of: allowed)
  }

  init(
    module: Module, config: Config,
    runtimeInvariants: [(name: String, definition: OperatorDefinition)] = [],
    postconditionOperators: [(module: String, operator: String)] = []
  ) throws {
    self.module = module
    self.config = config
    self.runtimeInvariants = runtimeInvariants
    self.postconditionOperators = postconditionOperators
    evaluator.module = module
    for symbol in module.symbols where symbol.definition?.isTheorem != true {
      symbols[symbol.name] = symbol
    }
    try applyConstants()
    markMemoizableConstants()
    try applyConfig()
  }

  private func applyConstants() throws {
    let root = try config.assignments(in: nil)
    let unassigned = module.constants.filter {
      $0.replacement == nil && !root.contains($0.name)
    }
    if let first = unassigned.first {
      let name =
        getConstantDeclarationOrder(module).first { candidate in
          unassigned.contains { $0.name == candidate }
        } ?? first.name
      throw ConfigError(Code.configValueNotAssignedToConstantParam, name)
    }
    var modules: [String: Module] = [:]
    func collect(_ current: Module) {
      guard modules[current.name] == nil else { return }
      modules[current.name] = current
      for dependency in current.dependencies.values { collect(dependency) }
    }
    collect(module)
    var scoped: [Symbol: Config.Assignments] = [:]
    func validate(_ entries: Config.Assignments, _ candidates: [Symbol]) throws {
      for symbol in candidates {
        guard let name = entries.targets[symbol.name] else { continue }
        guard entries.targets[name] == nil else {
          throw ConfigError(Code.configRhsIdAppearedAfterLhsId, name)
        }
        let target = symbols[name]
        guard let target else {
          guard Resolver.constants[name] != nil else {
            throw ConfigError(Code.configWrongSubstitution, symbol.name, name)
          }
          continue
        }
        guard target.kind != .variable else {
          throw ConfigError(Code.configWrongSubstitution, symbol.name, name)
        }
        if root.values[name] == nil, root.tables[name] == nil, target.arity != symbol.arity {
          throw ConfigError(Code.configWrongSubstitutionNumberOfArgs, symbol.name, name)
        }
      }
      for name in getHashtableOrder(Array(entries.targets.keys))
      where !candidates.contains(where: { $0.name == name }) {
        throw ConfigError(Code.configIdDoesNotAppearInSpec, name)
      }
    }
    let candidates =
      module.constants + module.definitions.filter { $0.definition?.isTheorem != true }
    try validate(root, candidates)
    let scopes = Set(config.constants.compactMap(\.module) + config.overrides.compactMap(\.module))
    for name in scopes.sorted() {
      let entries = try config.assignments(in: name)
      guard let owner = modules[name] else {
        if !entries.targets.isEmpty { throw ConfigError(Code.noModules, name) }
        continue
      }
      try validate(entries, owner.definitions)
      for symbol in owner.definitions where entries.contains(symbol.name) {
        if entries.targets[symbol.name] != nil || symbol.definition?.builtin == nil
          || entries.tables[symbol.name] != nil
        {
          scoped[symbol] = entries
        }
      }
    }
    func origin(_ symbol: Symbol) -> Symbol {
      var current = symbol
      while let source = current.instanceSource, source !== current { current = source }
      return current
    }
    let plainOrigins = Set(
      candidates.filter { root.contains($0.name) }.map(origin))
    let all = Set(modules.values.flatMap(\.definitions) + module.constants)
    for symbol in all {
      var source = symbol
      while scoped[source] == nil, let original = source.instanceSource, original !== source {
        source = original
      }
      let plain = plainOrigins.contains(origin(symbol))
      guard let entries = plain ? root : scoped[source] else { continue }
      let name = plain ? symbol.name : source.name
      let target = entries.targets[name]
      let assignments = target == nil ? entries : root
      let key = target ?? name
      let prefix = symbol.arity - source.arity
      if let rows = assignments.tables[key] {
        let table = Symbol(symbol.name, .definition, arity: symbol.arity, at: symbol.location)
        let parameters = symbol.definition?.parameters ?? (0..<symbol.arity).map {
          Symbol("arg\($0)", .parameter, at: symbol.location)
        }
        table.definition = OperatorDefinition(
          name: symbol.name, parameters: parameters, body: Expression(.name, at: symbol.location),
          location: symbol.location, module: module.name, isLocal: true)
        table.definition?.builtin = Config.table(rows, dropping: prefix)
        symbol.replacement = .symbol(table)
      } else if let value = assignments.values[key] {
        symbol.replacement = .value(value)
      } else if let target, let value = Resolver.constants[target] {
        symbol.replacement = .value(value)
      } else if let target, let replacement = symbols[target] {
        if prefix > 0, let definition = replacement.definition, let copy = symbol.definition {
          let wrapper = Symbol(symbol.name, .definition, arity: symbol.arity, at: symbol.location)
          let forwarded = OperatorDefinition(
            name: symbol.name, parameters: copy.parameters.prefix(prefix) + definition.parameters,
            body: definition.body, location: definition.location, module: definition.module,
            isLocal: true)
          forwarded.isRecursive = definition.isRecursive
          if let builtin = definition.builtin {
            forwarded.builtin = { try builtin(BuiltinArguments(Array($0.dropFirst(prefix)))) }
          }
          wrapper.definition = forwarded
          symbol.replacement = .symbol(wrapper)
        } else {
          symbol.replacement = .symbol(replacement)
        }
      }
    }
    for constant in module.constants where constant.arity == 0 {
      guard case .symbol(let target) = constant.replacement, let definition = target.definition,
        definition.builtin == nil, definition.parameters.isEmpty,
        getLevel(definition.body, nil) > .constant
      else { continue }
      do {
        CheckSession.current.isEvaluatingConfig = true
        defer { CheckSession.current.isEvaluatingConfig = false }
        constant.replacement = .value(try evaluator.evaluate(definition.body))
      } catch {
        let detail = (error as? EvaluationError).map { " - specifically: " + $0.message } ?? ""
        throw ConfigError(Code.configSubstitutionNonConstant, constant.name, target.name, detail)
      }
    }
  }

  private func callsDynamicBuiltin(_ expression: Expression) -> Bool {
    var visited = Set<Symbol>()
    return callsDynamicBuiltin(expression, &visited)
  }

  private func callsDynamicBuiltin(
    _ expression: Expression, _ visited: inout Set<Symbol>
  ) -> Bool {
    if let symbol = expression.symbol, let definition = symbol.definition {
      if definition.module == "TLC" || definition.module == "TLCExt",
        definition.name != "Print", definition.name != "PrintT"
      {
        return true
      }
      if !visited.contains(symbol) {
        visited.insert(symbol)
        if callsDynamicBuiltin(definition.body, &visited) { return true }
      }
    }
    for argument in expression.arguments
    where callsDynamicBuiltin(argument, &visited) { return true }
    if let other = expression.other, callsDynamicBuiltin(other, &visited) { return true }
    return false
  }

  /// Computes constant definitions once. One that fails is left to fail where it is used.
  private func usesCheckerRuntime(_ expression: Expression) -> Bool {
    if expression.symbol?.name == "TLCGet" { return true }
    if expression.arguments.contains(where: usesCheckerRuntime) { return true }
    if expression.bounds.contains(where: { $0.domain.map(usesCheckerRuntime) ?? false }) {
      return true
    }
    if let other = expression.other, usesCheckerRuntime(other) { return true }
    return false
  }

  private func callsPrint(_ expression: Expression) -> Bool {
    var visited = Set<Symbol>()
    func visit(_ expression: Expression) -> Bool {
      if let symbol = expression.symbol, let definition = symbol.definition {
        if definition.module == "TLC" && (definition.name == "Print" || definition.name == "PrintT") {
          return true
        }
        if !visited.contains(symbol) {
          visited.insert(symbol)
          if visit(definition.body) { return true }
        }
      }
      if expression.arguments.contains(where: visit) { return true }
      if expression.bounds.contains(where: { $0.domain.map(visit) ?? false }) { return true }
      if let other = expression.other, visit(other) { return true }
      return expression.updates.contains {
        $0.path.contains(where: visit) || visit($0.value)
      } || expression.substitutions.contains { visit($0.expression) }
    }
    return visit(expression)
  }

  private func markMemoizableConstants() {
    for symbol in module.definitions where symbol.arity == 0 && symbol.replacement == nil {
      guard let definition = symbol.definition, getLevel(definition.body, nil) == .constant,
        !usesCheckerRuntime(definition.body), !callsDynamicBuiltin(definition.body),
        !callsPickSuccessor(definition.body)
      else { continue }
      if definition.builtin != nil, definition.module == "TLC" || definition.module == "TLCExt" {
        continue
      }
      symbol.isMemoizableConstant = true
    }
    for symbol in module.definitions
    where symbol.isMemoizableConstant && symbol.replacement == nil
      && !callsPickSuccessor(symbol.definition?.body ?? Expression(.name, at: .unknown))
    {
      guard let definition = symbol.definition, !callsPrint(definition.body) else { continue }
      let value =
        definition.builtin != nil
        ? try? definition.builtin!(BuiltinArguments()) : try? evaluator.evaluate(definition.body)
      guard let value, case .bool = value else { continue }
      do {
        try value.normalizeDeeply()
      } catch {
        continue
      }
      symbol.replacement = .value(value)
    }
  }

  /// The level once substitutions and overrides are followed.
  func getLevel(
    _ expression: Expression, _ context: Context?,
    treatingConstantOperatorsAsConstant: Bool = false
  ) -> Level {
    var visited: Set<Symbol> = []
    var usedRecursive = false
    var contextualLevels: [ObjectIdentifier: [ObjectIdentifier: Level]] = [:]
    func visit(
      _ expression: Expression, _ context: Context?, overrides: [Symbol: Level]
    ) -> Level {
      let expressionId = ObjectIdentifier(expression)
      if !treatingConstantOperatorsAsConstant, overrides.isEmpty, let context {
        if let cached = contextualLevels[expressionId]?[ObjectIdentifier(context)] {
          return cached
        }
      }
      if !treatingConstantOperatorsAsConstant, context == nil, overrides.isEmpty,
        let cached = expressionLevels[expressionId]
      {
        return cached
      }
      if let symbol = expression.symbol, let override = overrides[symbol] {
        return override
      }
      if let name = expression.symbol?.name,
        name == "TLCGet" || name == "TLCSet" || name == "Trace"
      {
        return .state
      }
      switch expression.operation {
      case .always, .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness,
        .temporalExists, .temporalForall:
        if context == nil && overrides.isEmpty {
          expressionLevels[ObjectIdentifier(expression)] = .temporal
        }
        return .temporal
      case .prime, .unchanged, .squareAction, .angleAction, .compose:
        if context == nil && overrides.isEmpty {
          expressionLevels[ObjectIdentifier(expression)] = .action
        }
        return .action
      case .enabled:
        if context == nil && overrides.isEmpty {
          expressionLevels[ObjectIdentifier(expression)] = .state
        }
        return .state
      case .substitution:
        return visit(
          expression.arguments[0], evaluator.bindSubstitutions(expression, context),
          overrides: overrides)
      default: break
      }
      var level = Level.constant
      func include(_ part: Expression, _ context: Context?) {
        level = max(level, visit(part, context, overrides: overrides))
      }
      for argument in expression.arguments { include(argument, context) }
      if expression.operation == .letIn {
        for symbol in expression.definedSymbols {
          if let body = symbol.definition?.body { include(body, context) }
        }
      }
      for bound in expression.bounds { if let domain = bound.domain { include(domain, context) } }
      if let other = expression.other { include(other, context) }
      for update in expression.updates {
        for key in update.path { include(key, context) }
        include(update.value, context)
      }
      if let symbol = expression.symbol,
        !(treatingConstantOperatorsAsConstant && symbol.kind == .constant)
      {
        switch evaluator.lookup(symbol, context) {
        case .lazy(let lazy): include(lazy.expression, lazy.context)
        case .symbol(let found):
          if let definition = found.definition {
            if definition.isRecursive { usedRecursive = true }
            if context == nil, let cached = definitionLevels[found] {
              level = max(level, cached)
            } else if context == nil {
              level = max(level, definitionLevel(found, definition, visit: visit))
            } else if visited.insert(found).inserted {
              include(
                definition.body,
                evaluator.bindParameters(definition, expression.arguments, context))
              visited.remove(found)
            }
          }
        case .value: break
        case nil: if symbol.kind == .variable { level = max(level, .state) }
        }
      }
      if !treatingConstantOperatorsAsConstant {
        if overrides.isEmpty, let context {
          contextualLevels[expressionId, default: [:]][ObjectIdentifier(context)] = level
        } else if context == nil && overrides.isEmpty {
          expressionLevels[expressionId] = level
        }
      }
      return level
    }
    func definitionLevel(
      _ symbol: Symbol, _ definition: OperatorDefinition,
      visit: (Expression, Context?, [Symbol: Level]) -> Level
    ) -> Level {
      if !treatingConstantOperatorsAsConstant, let cached = definitionLevels[symbol] {
        return cached
      }
      var overrides: [Symbol: Level] = [:]
      for parameter in definition.parameters { overrides[parameter] = .constant }
      func compute() -> Level {
        visit(definition.body, nil, overrides)
      }
      if activeLevels.contains(symbol) { return .constant }
      activeLevels.insert(symbol)
      definitionLevels[symbol] = .constant
      var level = compute()
      definitionLevels[symbol] = level
      if definition.isRecursive {
        for _ in 0..<4 {
          let next = compute()
          if next <= level { break }
          level = next
          definitionLevels[symbol] = next
        }
      }
      activeLevels.remove(symbol)
      return level
    }
    var result = visit(expression, context, overrides: [:])
    if usedRecursive {
      for symbol in symbols.values
      where symbol.definition?.module == module.name && symbol.definition?.isRecursive == true {
        if let definition = symbol.definition {
          result = max(result, definitionLevel(symbol, definition, visit: visit))
        }
      }
    }
    if let context {
      contextualLevels[ObjectIdentifier(expression), default: [:]][ObjectIdentifier(context)] =
        result
    } else {
      expressionLevels[ObjectIdentifier(expression)] = result
    }
    return result
  }

  private func getSanyLevel(_ expression: Expression, _ context: Context?) -> Level {
    var active: Set<Symbol> = []
    func visit(_ expression: Expression, _ context: Context?, formals: Set<Symbol>) -> Level {
      if let symbol = expression.symbol, formals.contains(symbol) { return .constant }
      switch expression.operation {
      case .always, .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness,
        .temporalExists, .temporalForall:
        return .temporal
      case .prime, .unchanged, .squareAction, .angleAction, .compose:
        return .action
      case .enabled:
        return .state
      case .substitution:
        return visit(
          expression.arguments[0], evaluator.bindSubstitutions(expression, context),
          formals: formals)
      default:
        break
      }
      var level = Level.constant
      if let symbol = expression.symbol {
        if symbol.kind == .parameter { return .constant }
        switch evaluator.lookup(symbol, context) {
        case .lazy(let lazy):
          level = max(level, visit(lazy.expression, lazy.context, formals: formals))
        case .symbol(let found):
          if let definition = found.definition {
            if active.insert(found).inserted {
              level = max(
                level,
                visit(definition.body, nil, formals: Set(definition.parameters)))
              active.remove(found)
            }
          } else if found.kind == .variable {
            level = .state
          }
        case .value:
          break
        case nil:
          if symbol.kind == .variable { level = .state }
        }
        return level
      }
      for argument in expression.arguments {
        level = max(level, visit(argument, context, formals: formals))
      }
      if expression.operation == .letIn {
        for symbol in expression.definedSymbols {
          if let body = symbol.definition?.body {
            level = max(level, visit(body, context, formals: formals))
          }
        }
      }
      for bound in expression.bounds {
        if let domain = bound.domain {
          level = max(level, visit(domain, context, formals: formals))
        }
      }
      if let other = expression.other {
        level = max(level, visit(other, context, formals: formals))
      }
      for update in expression.updates {
        for key in update.path {
          level = max(level, visit(key, context, formals: formals))
        }
        level = max(level, visit(update.value, context, formals: formals))
      }
      return level
    }
    return visit(expression, context, formals: [])
  }

  private func hasLevelParameters(_ expression: Expression, _ context: Context?) -> Bool {
    var visited: Set<Symbol> = []
    func visit(_ expression: Expression, _ context: Context?) -> Bool {
      switch expression.operation {
      case .always, .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness,
        .temporalExists, .temporalForall, .prime, .unchanged, .enabled, .squareAction,
        .angleAction, .compose:
        return false
      case .substitution:
        if expression.substitutions.contains(where: { $0.symbol.kind == .constant }) {
          return true
        }
        return visit(
          expression.arguments[0], evaluator.bindSubstitutions(expression, context))
      default: break
      }
      if let symbol = expression.symbol {
        if symbol.kind == .variable || symbol.kind == .constant { return true }
        switch evaluator.lookup(symbol, context) {
        case .lazy(let lazy):
          if visit(lazy.expression, lazy.context) { return true }
        case .symbol(let found):
          if found.kind == .variable || found.kind == .constant { return true }
          if let definition = found.definition, visited.insert(found).inserted {
            let nested = visit(
              definition.body,
              evaluator.bindParameters(definition, expression.arguments, context))
            visited.remove(found)
            if nested { return true }
          }
        case .value:
          break
        case nil:
          if symbol.kind == .variable || symbol.kind == .constant { return true }
        }
      }
      for argument in expression.arguments {
        if visit(argument, context) { return true }
      }
      for bound in expression.bounds {
        if let domain = bound.domain, visit(domain, context) { return true }
      }
      if let other = expression.other, visit(other, context) { return true }
      for update in expression.updates {
        for key in update.path {
          if visit(key, context) { return true }
        }
        if visit(update.value, context) { return true }
      }
      return false
    }
    return visit(expression, context)
  }

  private func requireNamed(_ name: String, _ kind: String) throws -> Symbol {
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, kind, name)
    }
    return symbol
  }

  /// Resolves the trace alias when TLC prints a state, not while reading the config.
  func traceAliasDefinition() throws -> OperatorDefinition? {
    guard let name = aliasName else { return nil }
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, "alias", name)
    }
    guard symbol.arity == 0 else {
      throw ConfigError(Code.configIdRequiresNoArg, "alias", name)
    }
    guard symbol.kind != .constant else {
      throw ConfigError(Code.configIdMustNotBeConstant, "alias", name)
    }
    let definition: OperatorDefinition?
    if case .symbol(let target) = symbol.replacement {
      definition = target.definition
    } else {
      definition = symbol.definition
    }
    guard let definition, getLevel(definition.body, nil) != .constant else {
      throw ConfigError(Code.configIdMustNotBeConstant, "alias", name)
    }
    return definition
  }

  private func find(_ kind: String, _ name: String) throws -> OperatorDefinition? {
    if name == "TRUE" { return nil }
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, kind, name)
    }
    if case .value(let value) = symbol.replacement {
      if case .bool(let isTrue) = value {
        if isTrue { return nil }
        throw ConfigError(Code.configIdHasValue, kind, name, value.description)
      }
      if symbol.isMemoizableConstant, let definition = symbol.definition {
        return definition
      }
      throw ConfigError(Code.configIdHasValue, kind, name, value.description)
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
      if let symbol = symbols[name], case .value(let value) = symbol.replacement {
        if symbol.isMemoizableConstant, let definition = symbol.definition {
          if case .bool(let isTrue) = value {
            guard isTrue else {
              throw ConfigError(Code.configIdHasValue, "invariant", name, value.description)
            }
            EvaluationError.reporter.warn(Code.invariantConstantLevel, [name, value.printed])
          } else {
            invariants.append((name, Action(definition.body, nil, definition)))
          }
          continue
        }
        if case .bool(let isTrue) = value {
          guard isTrue else {
            throw ConfigError(Code.configIdHasValue, "invariant", name, value.description)
          }
          EvaluationError.reporter.warn(Code.invariantConstantLevel, [name, value.printed])
          continue
        }
      }
      let found: OperatorDefinition?
      do {
        found = try find("invariant", name)
      } catch let error as ConfigError where error.code == Code.configIdHasValue {
        guard let symbol = symbols[name] else { throw error }
        if case .symbol(let target) = symbol.replacement {
          found = target.definition
        } else {
          found = symbol.definition
        }
        guard found != nil else { throw error }
      }
      guard let definition = found else {
        EvaluationError.reporter.warn(Code.invariantConstantLevel, [name, "TRUE"])
        continue
      }
      if getLevel(definition.body, nil) == .constant,
        let evaluated = try? evaluator.evaluate(definition.body, nil, nil, nil, []),
        case .bool(let isTrue) = evaluated
      {
        if isTrue {
          EvaluationError.reporter.warn(Code.invariantConstantLevel, [name, "TRUE"])
          continue
        }
        throw ConfigError(Code.configIdHasValue, "invariant", name, "FALSE")
      }
      guard
        getLevel(definition.body, nil, treatingConstantOperatorsAsConstant: true) <= .state
      else {
        let note = hasLevelParameters(definition.body, nil)
          ? "\nNote that a bug can cause TLC to incorrectly report this error.\nIf you believe your TLA+ or PlusCal specification to be correct,\nplease check if this bug described in LevelNode.java starting at line 590ff affects you."
          : ""
        throw ConfigError(Code.invariantViolatedLevel, name, note)
      }
      invariants.append((name, Action(definition.body, nil, definition)))
    }
    for (name, definition) in runtimeInvariants {
      invariants.append((name, Action(definition.body, nil, definition)))
    }
    if let name = config["SPECIFICATION"] {
      guard config["INIT"] == nil, config["NEXT"] == nil else {
        throw ConfigError(Code.configNotBothSpecAndInit)
      }
      guard let symbol = symbols[name] else {
        throw ConfigError(Code.configSpecifiedNotDefined, "name", name)
      }
      if symbol.kind == .variable {
        throw ConfigError(Code.configSpecifiedNotDefined, "name", name)
      }
      if case .value(let value) = symbol.replacement {
        var memoizedNonBoolean = false
        if symbol.isMemoizableConstant, symbol.definition != nil, case .bool = value {} else {
          memoizedNonBoolean = symbol.isMemoizableConstant && symbol.definition != nil
        }
        if !memoizedNonBoolean {
          throw ConfigError(Code.configIdHasValue, "value", name, value.description)
        }
      }
      guard symbol.arity == 0, let definition = try find("name", name) else {
        throw ConfigError(Code.configIdRequiresNoArg, name)
      }
      specification = definition
      try addSpecification(definition.body, nil, definition, topLevel: true)
    } else {
      if let name = config["INIT"] {
        let definition = try findFormula("initial predicate", name)
        if definition.body.operation == .apply, definition.body.symbol?.kind == .definition,
          getLevel(definition.body, nil) == .constant
        {
          throw ConfigError(Code.configIdMustNotBeConstant, "initial predicate", name)
        }
        initial.append(Action(definition.body, nil, definition))
      }
      if let name = config["NEXT"] {
        let definition = try findFormula("next state action", name)
        next = Action(definition.body, nil, definition)
      }
    }
    for name in config.names["PROPERTY"] ?? [] {
      if let symbol = symbols[name], symbol.arity > 0 {
        throw ConfigError(Code.configIdRequiresNoArg, name)
      }
      guard let definition = try find("property", name) else { continue }
      let level = getLevel(definition.body, nil)
      if level == .state {
        EvaluationError.reporter.warn(Code.liveFormulaStateLevel, [name])
      }
      if level == .constant,
        let value = try? evaluator.evaluate(definition.body, nil, nil, nil, [])
      {
        if case .bool(let isTrue) = value {
          if isTrue { continue }
          throw ConfigError(Code.configIdHasValue, "property", name, value.description)
        }
      }
      try addProperty(name, definition.body, nil)
    }
    if let name = config["VIEW"] {
      let symbol = try requireNamed(name, "view function")
      if symbol.arity > 0 { throw ConfigError(Code.configIdRequiresNoArg, "view function", name) }
      if case .value = symbol.replacement {
        if let definition = symbol.definition,
          [.numeral, .decimal, .string].contains(definition.body.operation)
        {
          view = definition
        } else {
          throw ConfigError(Code.configIdMustNotBeConstant, "view function", name)
        }
      } else if let definition = symbol.definition,
        getLevel(definition.body, nil) == .constant,
        ![.numeral, .decimal, .string].contains(definition.body.operation)
      {
        throw ConfigError(Code.configIdMustNotBeConstant, "view function", name)
      } else if case .symbol(let target) = symbol.replacement {
        view = target.definition
      } else {
        view = symbol.definition
      }
    }
    if let name = config["ALIAS"] {
      if let symbol = symbols[name], symbol.arity == 0 {
        if case .value = symbol.replacement {
          // TLC reports this only if it has to print a trace.
        } else {
          alias = symbol.definition
        }
      }
    }
    if let name = config["_PERIODIC"] {
      let symbol = try requireNamed(name, "periodic")
      if symbol.arity > 0 { throw ConfigError(Code.configIdRequiresNoArg, "periodic", name) }
      periodic = symbol.definition
    }
    if let name = config["_RL_REWARD"] {
      let symbol = try requireNamed(name, "rlreward")
      if symbol.arity > 0 { throw ConfigError(Code.configIdRequiresNoArg, "rlreward", name) }
      rlReward = symbol.definition
    }
    for name in config.names["POSSIBLE"] ?? [] {
      let symbol = try requireNamed(name, "possible")
      if symbol.arity > 0 { throw ConfigError(Code.configIdRequiresNoArg, "possible", name) }
      if case .value = symbol.replacement {
        throw ConfigError(Code.configIdMustNotBeConstant, "possible", name)
      }
      let definition =
        if case .symbol(let target) = symbol.replacement { target.definition } else { symbol.definition }
      guard let definition else {
        throw ConfigError(Code.configSpecifiedNotDefined, "possible", name)
      }
      let level = getLevel(definition.body, nil)
      if level == .temporal {
        throw ConfigError(
          Code.configIdHasValue, "possible", name,
          "a temporal formula; only state- and action-level predicates are supported")
      }
      possibleChecks.append((name, Action(definition.body, nil, definition)))
    }
    if Set(config.names["POSSIBLE"] ?? []).count != (config.names["POSSIBLE"] ?? []).count {
      throw ConfigError(
        Code.parsingFailed2, "_POSSIBLE: semantic analysis of generated module failed")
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
    postconditions = []
    for reference in postconditionOperators {
      guard let symbol = symbols[reference.operator],
        let definition = try? find("post condition", reference.operator), symbol.arity == 0
      else {
        missingPostconditions.append(reference)
        continue
      }
      postconditions.append(definition)
    }
    if let next {
      let relationFailure = next.expression.operation == .numeral
        || next.expression.operation == .string
        || (next.expression.operation == .apply && next.expression.symbol?.kind == .variable
          && next.expression.arguments.isEmpty)
      if relationFailure {
        let found =
          next.expression.operation == .apply
          ? next.expression.location.description : next.expression.text
        let message = """
          TLC threw an unexpected exception.
          This was probably caused by an error in the spec or model.
          See the User Output or TLC Console for clues to what happened.
          The exception was a java.lang.RuntimeException
          : The next state relation is not a boolean expression.
          \(found)
          """
        throw ConfigError(Code.general, message)
      }
      actions = evaluator.splitActions(
        next.expression, next.context, next.definition, next.parameters, next.name,
        next.labelLocation)
    }
    if let name = config["SYMMETRY"] { try applySymmetry(name) }
  }

  private func applySymmetry(_ name: String) throws {
    guard let symbol = symbols[name] else {
      throw ConfigError(Code.configSpecifiedNotDefined, "symmetry function", name)
    }
    guard symbol.kind == .definition, let definition = symbol.definition else {
      throw symmetryFailure("The symmetry function \(name) must specify a set of permutations.")
    }
    let value: Value
    do {
      CheckSession.current.isEvaluatingConfig = true
      defer { CheckSession.current.isEvaluatingConfig = false }
      value = try evaluator.evaluate(definition.body)
    } catch let error as EvaluationError {
      if error.code == Code.configUndefinedOrNoOperator { throw error }
      throw symmetryFailure(error.message)
    }
    guard case .set(let set) = value else {
      throw symmetryFailure("The symmetry operator must specify a set of functions.")
    }
    try set.normalize()
    for element in set.elements {
      switch element {
      case .function, .record, .tuple: break
      default: throw symmetryFailure("The symmetry values must be function records.")
      }
    }
    let permutedSets: [Expression]
    if definition.body.operation == .apply {
      permutedSets = definition.body.arguments
    } else if definition.body.operation == .setEnumeration {
      permutedSets = definition.body.arguments
    } else {
      permutedSets = []
    }
    if permutedSets.count >= set.elements.count {
      warnSmallSymmetrySets(permutedSets)
      if !impliedTemporals.isEmpty {
        EvaluationError.reporter.warn(Code.featureUnsupportedLivenessSymmetry, [])
      }
      return
    }
    do {
      symmetry = try SymmetryGroup(symmetrySet: value)
    } catch let error as EvaluationError {
      throw symmetryFailure(error.message)
    }
    if !impliedTemporals.isEmpty {
      EvaluationError.reporter.warn(Code.featureUnsupportedLivenessSymmetry, [])
    }
  }

  private func symmetryFailure(_ message: String) -> ConfigError {
    ConfigError(
      Code.general,
      "TLC threw an unexpected exception.\nThis was probably caused by an error in the spec or model.\nSee the User Output or TLC Console for clues to what happened.\nThe exception was a java.lang.RuntimeException\n: \(message)")
  }

  private func warnSmallSymmetrySets(_ expressions: [Expression]) {
    guard !expressions.isEmpty else { return }
    let names = expressions.map(symmetrySetName)
    let plural = names.count > 1
    let parameters = [
      plural ? "s" : "", names.joined(separator: ", and "), plural ? "have" : "has",
      plural ? "" : "s",
    ]
    EvaluationError.reporter.warn(Code.symmetrySetTooSmall, parameters)
  }

  private func symmetrySetName(_ expression: Expression) -> String {
    switch expression.operation {
    case .apply:
      let name = expression.symbol?.name ?? expression.parts.first?.name ?? expression.text
      guard !expression.arguments.isEmpty else { return name }
      let arguments = expression.arguments.map { symmetryExpressionImage($0) }
      if name.first?.isLetter == true { return "\(name)(\(arguments.joined(separator: ",")))" }
      return arguments.joined(separator: name)
    case .name:
      if let part = expression.parts.first, !part.arguments.isEmpty {
        let arguments = part.arguments.map { symmetryExpressionImage($0) }
        if part.name.first?.isLetter == true {
          return "\(part.name)(\(arguments.joined(separator: ",")))"
        }
        return arguments.joined(separator: part.name)
      }
      return expression.symbol?.name ?? expression.parts.first?.name ?? expression.text
    default:
      return symmetryExpressionImage(expression)
    }
  }

  private func symmetryExpressionImage(_ expression: Expression) -> String {
    switch expression.operation {
    case .apply, .name:
      return symmetrySetName(expression)
    case .numeral, .decimal, .string, .operatorArgument:
      return expression.text
    case .setEnumeration:
      return "{" + expression.arguments.map { symmetryExpressionImage($0) }.joined(separator: ",")
        + "}"
    case .boundedChoose:
      guard let bound = expression.bounds.first, let domain = bound.domain else {
        return "CHOOSE:" + (expression.arguments.first.map { symmetryExpressionImage($0) } ?? "")
      }
      let names = bound.isTuple
        ? "<<" + bound.names.map(\.name).joined(separator: ",") + ">>"
        : bound.names.first?.name ?? ""
      return "CHOOSE" + names + "\\in" + symmetryExpressionImage(domain) + ":"
        + (expression.arguments.first.map { symmetryExpressionImage($0) } ?? "")
    case .tuple:
      return "<<" + expression.arguments.map { symmetryExpressionImage($0) }.joined(separator: ",")
        + ">>"
    case .record:
      let fields = zip(expression.fields, expression.arguments).map {
        "\($0)|->\(symmetryExpressionImage($1))"
      }
      return "[" + fields.joined(separator: ",") + "]"
    case .function:
      let bounds = expression.bounds.map { bound -> String in
        let names = bound.isTuple
          ? "<<" + bound.names.map(\.name).joined(separator: ",") + ">>"
          : bound.names.first?.name ?? ""
        guard let domain = bound.domain else { return names }
        return names + "\\in" + symmetryExpressionImage(domain)
      }
      let body = expression.arguments.first.map { symmetryExpressionImage($0) } ?? ""
      return "[" + bounds.joined(separator: ",") + "|->" + body + "]"
    default:
      return ""
    }
  }

  private var configPostconditionsResolved = false

  func resolvePostconditions() throws {
    guard !configPostconditionsResolved else { return }
    configPostconditionsResolved = true
    for name in config.names["POSTCONDITION"] ?? [] {
      do {
        if let definition = try find("post condition", name) {
          postconditions.append(definition)
        } else {
          throw ConfigError(Code.configIdMustNotBeConstant, "post condition", name)
        }
      } catch let error as ConfigError where error.code == Code.configIdHasValue {
        guard let symbol = symbols[name] else { throw error }
        let definition: OperatorDefinition?
        if case .symbol(let target) = symbol.replacement {
          definition = target.definition
        } else {
          definition = symbol.definition
        }
        guard let definition else { throw error }
        postconditions.append(definition)
      }
    }
  }

  func isStateLevel(_ action: Action) -> Bool {
    getLevel(action.expression, action.context) <= .state
  }

  func fingerprint(of state: State, polynomialIndex: Int = 0, stateLevel: Int = 1) throws -> UInt64 {
    if let trace = loadedTrace {
      let level = trace.viewLevel(for: stateLevel)
      var names: [InternedString] = []
      var values: [Value] = []
      for variable in module.variables {
        names.append(InternedString.get(variable.name))
        values.append(state[variable] ?? .emptySet)
      }
      let record = RecordValue(names: names, values: values, isNormalized: false)
      record.normalize()
      let viewValue = Value.tuple(
        TupleValue([.integer(Int32(level)), .record(record)]))
      try viewValue.normalizeDeeply()
      var fingerprint = Fingerprint()
      try fingerprint.add(viewValue)
      return fingerprint.value
    }
    if let view {
      var target = state
      if let symmetry {
        let values = try symmetry.canonicalValues(state.values)
        target = State(count: state.values.count)
        for (index, variable) in module.variables.enumerated() {
          target.assign(index < values.count ? values[index] : nil, to: variable)
        }
      }
      for variable in module.variables {
        do {
          try target[variable]?.normalizeDeeply()
        } catch let error as EvaluationError {
          var marked = error
          marked.isStateNormalization = true
          throw marked
        }
      }
      let value = try evaluator.evaluate(view.body, nil, target, nil, [])
      try value.normalizeDeeply()
      return try FP64.valueFingerprint(value, polynomialIndex: polynomialIndex)
    }
    if let symmetry { return try symmetry.canonicalFingerprint(state) }
    return try state.getFingerprint(polynomialIndex: polynomialIndex)
  }

  private enum Unfolded {
    case formula(Expression, Context?, OperatorDefinition?)
    case constant(Bool)
  }

  /// Follows names and wrappers until a formula with structure of its own.
  private func unfold(
    _ expression: Expression, _ context: Context?, _ definition: OperatorDefinition?,
    usage: String = "spec", stops: (OperatorDefinition) -> Bool = { _ in false }
  ) throws -> Unfolded {
    switch expression.operation {
    case .label:
      return try unfold(
        expression.arguments[0], context, definition, usage: usage, stops: stops)
    case .letIn:
      return try unfold(
        expression.arguments[0], evaluator.bindDefinitions(expression, context), definition,
        usage: usage, stops: stops)
    case .substitution:
      return try unfold(
        expression.arguments[0], evaluator.bindSubstitutions(expression, context), definition,
        usage: usage, stops: stops)
    case .apply:
      guard let symbol = expression.symbol else { break }
      if let called = symbol.definition, called.isTheorem {
        throw ConfigError(
          Code.configOpIsEqual, symbol.name, called.location.description, usage)
      }
      switch evaluator.lookup(symbol, context) {
      case .value(let value):
        guard case .bool(let isTrue) = value else {
          throw ConfigError(Code.configOpIsEqual, symbol.name, value.description, usage)
        }
        guard isTrue else { throw ConfigError(Code.configSpecIsTrivial, symbol.name) }
        return .constant(true)
      case .lazy(let lazy):
        return try unfold(
          lazy.expression, lazy.context, definition, usage: usage, stops: stops)
      case .symbol(let found):
        if usage == "property", symbol.kind == .constant, symbol.replacement == nil,
          found.definition?.builtin == nil, found.definition != nil,
          !BUILTIN_OPERATORS.contains(where: { $0.name == found.name }),
          getLevel(expression, context) == .temporal
        {
          break
        }
        guard let called = found.definition, !called.isRecursive, called.builtin == nil else {
          break
        }
        if found.isMemoizableConstant, expression.arguments.isEmpty,
          let value = try? evaluator.evaluate(called.body), case .bool(let isTrue) = value
        {
          var isCached = true
          do {
            try value.normalizeDeeply()
          } catch {
            isCached = false
          }
          if isCached {
            found.replacement = .value(value)
            guard isTrue else {
              throw ConfigError(Code.configSpecIsTrivial, found.name)
            }
            return .constant(true)
          }
        }
        let extended = evaluator.bindParameters(called, expression.arguments, context)
        if stops(called) { return .formula(called.body, extended, called) }
        return try unfold(called.body, extended, called, usage: usage, stops: stops)
      case nil: break
      }
    default: break
    }
    return .formula(expression, context, definition)
  }

  private func rejectTheorems(
    _ expression: Expression, _ context: Context?, usage: String
  ) throws {
    var current = expression
    var inner = context
    while true {
      switch current.operation {
      case .label:
        current = current.arguments[0]
      case .letIn:
        inner = evaluator.bindDefinitions(current, inner)
        current = current.arguments[0]
      case .substitution:
        inner = evaluator.bindSubstitutions(current, inner)
        current = current.arguments[0]
      case .and, .conjunctionList:
        for argument in current.arguments {
          try rejectTheorems(argument, context, usage: usage)
        }
        return
      case .apply:
        guard let symbol = current.symbol else { return }
        if let called = symbol.definition, called.isTheorem {
          throw ConfigError(Code.configOpIsEqual, symbol.name, called.location.description, usage)
        }
        switch evaluator.lookup(symbol, inner) {
        case .lazy(let lazy):
          current = lazy.expression
          inner = lazy.context
        case .symbol(let found):
          guard let called = found.definition else { return }
          if called.isTheorem {
            throw ConfigError(
              Code.configOpIsEqual, symbol.name, called.location.description, usage)
          }
          guard !called.isRecursive, !called.isInstance, called.builtin == nil,
            current.arguments.isEmpty
          else { return }
          current = called.body
        default:
          return
        }
      default:
        return
      }
    }
  }

  private func addSpecification(
    _ expression: Expression, _ context: Context?, _ definition: OperatorDefinition?,
    topLevel: Bool = false
  ) throws {
    try rejectTheorems(expression, context, usage: "spec")
    let isReference =
      expression.arguments.isEmpty && (expression.operation == .apply || expression.operation == .name)
    if isReference, getLevel(expression, context) == .constant,
      let value = try? evaluator.evaluate(expression, context, nil, nil, [])
    {
      let name = expression.symbol?.name ?? expression.parts.last?.name ?? expression.text
      if case .bool(let isTrue) = value {
        if !isTrue { throw ConfigError(Code.configSpecIsTrivial, name) }
        return
      }
      if topLevel {
        let target = expression.symbol?.definition ?? definition
        initial.append(Action(target?.body ?? expression, context, target))
        return
      }
      throw ConfigError(Code.configOpIsEqual, name, value.description, "spec")
    }
    let unfolded = try unfold(expression, context, definition) {
      self.getLevel($0.body, context) == .state
    }
    guard case .formula(let formula, let inner, let owner) = unfolded else { return }
    let level = getLevel(formula, inner)
    if formula.arguments.isEmpty, formula.operation == .apply || formula.operation == .name,
      level == .constant, let value = try? evaluator.evaluate(formula, inner, nil, nil, [])
    {
      let name =
        formula.symbol?.name ?? formula.parts.last?.name ?? expression.symbol?.name
        ?? expression.parts.last?.name ?? formula.text
      if case .bool(let isTrue) = value {
        if !isTrue { throw ConfigError(Code.configSpecIsTrivial, name) }
        return
      }
      throw ConfigError(Code.configOpIsEqual, name, value.description, "spec")
    }
    if formula.operation == .substitution {
      try addSpecification(
        formula.arguments[0], evaluator.bindSubstitutions(formula, inner), owner)
      return
    }
    if formula.operation == .letIn {
      try addSpecification(
        formula.arguments[0], evaluator.bindDefinitions(formula, inner), owner)
      return
    }
    if formula.operation == .and || formula.operation == .conjunctionList {
      for argument in formula.arguments { try addSpecification(argument, inner, owner) }
      return
    }
    if formula !== expression, expression.operation == .apply, formula.operation == .apply {
      try addSpecification(formula, inner, owner)
      return
    }
    if level == .state, formula.operation == .apply, let symbol = formula.symbol,
      symbol.kind == .variable
    {
      throw ConfigError(Code.configOpIsEqual, symbol.name, symbol.location.description, "spec")
    }
    if level == .state, expression.operation == .apply {
      initial.append(Action(formula, inner, owner))
      return
    }
    switch formula.operation {
    case .temporalExists, .temporalForall:
      throw ConfigError(Code.specificationFeaturesTemporalQuantifier)
    case .always:
      let body = formula.arguments[0]
      if body.operation != .letIn, body.operation != .label,
        getSanyLevel(body, inner) < .action
      {
        throw ConfigError(Code.liveCannotHandleFormula, body.location.description)
      }
      guard case .formula(let action, let actionContext, _) = try unfold(body, inner, nil),
        action.operation == .squareAction
      else { break }
      warnAboutSubscript(action.arguments[1], actionContext)
      guard next == nil else { throw ConfigError(Code.cantHandleTooManyNextStateRels) }
      let labelLocation =
        definition?.module != module.name ? definition?.location : nil
      next = Action(
        action.arguments[0], actionContext, nil, labelLocation: labelLocation)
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
    func collect(_ expression: Expression, _ context: Context?) -> Bool {
      switch expression.operation {
      case .numeral, .decimal, .string:
        return false
      case .tuple:
        return expression.arguments.allSatisfy { collect($0, context) }
      case .label:
        return collect(expression.arguments[0], context)
      default:
        break
      }
      if let variable = evaluator.findVariable(expression, context) {
        found.insert(variable)
        return true
      }
      if case .formula(let formula, let inner, _)? = try? unfold(expression, context, nil),
        formula !== expression
      {
        return collect(formula, inner)
      }
      return true
    }
    guard collect(expression, context) else {
      EvaluationError.reporter.warn(Code.couldNotDetermineSubscript)
      return
    }
    for variable in module.variables.sorted(by: { $0.name < $1.name })
    where !found.contains(variable) {
      EvaluationError.reporter.warn(Code.subscriptContainNoStateVar, [variable.name])
    }
  }

  private func containsPrime(_ expression: Expression) -> Bool {
    if expression.operation == .prime { return true }
    return expression.arguments.contains(where: containsPrime)
  }

  private func containsUnprimedVariable(_ expression: Expression) -> Bool {
    if expression.operation == .prime || expression.operation == .squareAction
      || expression.operation == .angleAction
    {
      return false
    }
    if expression.symbol?.kind == .variable { return true }
    return expression.arguments.contains(where: containsUnprimedVariable)
  }

  private func callsParameterizedOperator(_ expression: Expression) -> Bool {
    if expression.operation == .apply, let symbol = expression.symbol, symbol.arity > 0,
      symbol.kind == .parameter || symbol.definition != nil
    {
      return true
    }
    if expression.arguments.contains(where: callsParameterizedOperator) { return true }
    if expression.bounds.contains(where: {
      $0.domain.map(callsParameterizedOperator) ?? false
    }) { return true }
    if let other = expression.other, callsParameterizedOperator(other) { return true }
    for update in expression.updates {
      if update.path.contains(where: callsParameterizedOperator)
        || callsParameterizedOperator(update.value)
      {
        return true
      }
    }
    return false
  }

  private func usesParameterApplication(_ expression: Expression, _ context: Context?) -> Bool {
    if expression.operation == .apply, let symbol = expression.symbol, symbol.arity > 0 {
      if symbol.kind == .parameter { return true }
      if case .symbol(let found) = evaluator.lookup(symbol, context),
        found !== symbol, found.definition != nil
      {
        return true
      }
    }
    if expression.arguments.contains(where: { usesParameterApplication($0, context) }) { return true }
    if expression.bounds.contains(where: {
      $0.domain.map { usesParameterApplication($0, context) } ?? false
    }) { return true }
    if let other = expression.other, usesParameterApplication(other, context) { return true }
    return false
  }

  private func addProperty(
    _ name: String, _ expression: Expression, _ context: Context?,
    propertyName: String? = nil
  ) throws {
    try rejectTheorems(expression, context, usage: "property")
    let propertyName = propertyName ?? name
    var name = name
    let fromInstance: Bool
    if let symbol = expression.symbol, symbol.instanceSource != nil,
      let body = symbol.definition?.body
    {
      fromInstance = callsParameterizedOperator(body)
    } else {
      fromInstance = false
    }
    let isSubstitutedConstant =
      expression.operation == .apply && expression.symbol?.kind == .constant
      && expression.symbol?.replacement == nil
    let isReplacedConstant =
      expression.operation == .apply && expression.symbol?.kind == .constant
      && expression.symbol?.replacement != nil
    if isSubstitutedConstant, let symbol = expression.symbol { name = symbol.name }
    if isReplacedConstant, let symbol = expression.symbol { name = symbol.name }
    let unfolded = try unfold(expression, context, nil, usage: "property")
    if !isSubstitutedConstant, !isReplacedConstant,
      case .formula(_, _, let owner?) = unfolded
    {
      name = owner.name
    }
    guard case .formula(let formula, let inner, _) = unfolded else { return }
    if expression.operation == .letIn, getLevel(formula, inner) == .action,
      let body = expression.arguments.first
    {
      name = body.symbol?.name ?? body.parts.first?.name ?? body.location.description
    }
    switch formula.operation {
    case .and, .conjunctionList:
      for argument in formula.arguments {
        try addProperty(
          argument.location.description, argument, inner, propertyName: propertyName)
      }
      return
    case .implies:
      let left = formula.arguments[0]
      if let specification, left.symbol?.definition === specification {
        return try addProperty(name, formula.arguments[1], inner, propertyName: propertyName)
      }
    case .boundedForall:
      var contexts: [Context?] = []
      let isListed = try? evaluator.forEachContext(formula, inner, nil, nil, []) {
        contexts.append($0)
        return true
      }
      if isListed != nil {
        guard !contexts.isEmpty else { throw ConfigError(Code.liveFormulaTautology) }
        let body = formula.arguments[0]
        for extended in contexts {
          try addProperty(
            body.location.description, body, extended, propertyName: propertyName)
        }
        return
      }
    case .always:
      let body = formula.arguments[0]
      if body.operation == .squareAction, !fromInstance {
        impliedActions.append((name, Action(body, inner, nil, propertyName: propertyName)))
      } else if getLevel(body, inner) <= .state, !callsPickSuccessor(body),
        !usesParameterApplication(body, inner)
      {
        if body.arguments.isEmpty, body.operation == .apply || body.operation == .name {
          name = body.symbol?.name ?? body.parts.first?.name ?? body.text
        }
        invariants.append((name, Action(body, inner, nil, propertyName: propertyName)))
      } else {
        impliedTemporals.append((propertyName, Action(formula, inner, nil, propertyName: propertyName)))
      }
      return
    default: break
    }
    switch getLevel(formula, inner) {
    case .constant, .state:
      impliedInitials.append((name, Action(formula, inner, nil, propertyName: propertyName)))
    case .temporal: impliedTemporals.append((propertyName, Action(formula, inner, nil)))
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

private struct ConstantContextEntry {
  var name: String
  var kind: Symbol.Kind
}

private func getConstantDeclarationOrder(_ module: Module) -> [String] {
  let table = JavaHashtable<ConstantContextEntry>()
  for builtin in BUILTIN_OPERATORS.reversed() {
    table.put(builtin.name, ConstantContextEntry(name: builtin.name, kind: .definition))
  }
  var entries:
    [(isInherited: Bool, location: Location, index: Int, entry: ConstantContextEntry)] = []
  func add(_ symbol: Symbol, _ kind: Symbol.Kind) {
    entries.append(
      (
        symbol.location.module != module.name, symbol.location, entries.count,
        ConstantContextEntry(name: symbol.name, kind: kind)
      ))
  }
  for symbol in module.constants { add(symbol, .constant) }
  for symbol in module.variables { add(symbol, .variable) }
  for symbol in module.definitions { add(symbol, .definition) }
  for (name, symbol) in module.theorems {
    add(Symbol(name, .definition, at: symbol.location), .definition)
  }
  entries.sort { left, right in
    if left.isInherited != right.isInherited { return left.isInherited }
    if left.location.beginLine != right.location.beginLine {
      return left.location.beginLine < right.location.beginLine
    }
    if left.location.beginColumn != right.location.beginColumn {
      return left.location.beginColumn < right.location.beginColumn
    }
    return left.index < right.index
  }
  for entry in entries { table.put(entry.entry.name, entry.entry) }
  return table.values.reversed().compactMap { entry in
    entry.kind == .constant ? entry.name : nil
  }
}


private func liveConjunctSignatures(_ expression: LiveExpr) -> [String] {
  if case .and(let operands) = expression.kind {
    return operands.flatMap(liveConjunctSignatures)
  }
  return [liveSignature(expression)]
}

private func liveSignature(_ expression: LiveExpr) -> String {
  switch expression.kind {
  case .boolean(let value): return "bool:\(value)"
  case .state(let expr, _): return "state:\(expressionSignature(expr))"
  case .enabled(let expr, _): return "enabled:\(expressionSignature(expr))"
  case .action(let expr, let subscriptExpr, let argumentIds, _, let enabled):
    return "action:\(expressionSignature(expr))|\(subscriptExpr.map(expressionSignature) ?? "")|\(argumentIds ?? [])|\(enabled.map(liveSignature) ?? "")"
  case .not(let body): return "not(\(liveSignature(body)))"
  case .always(let body): return "always(\(liveSignature(body)))"
  case .eventually(let body): return "eventually(\(liveSignature(body)))"
  case .next(let body): return "next(\(liveSignature(body)))"
  case .and(let operands): return "and(" + operands.map(liveSignature).sorted().joined(separator: ",") + ")"
  case .or(let operands): return "or(" + operands.map(liveSignature).sorted().joined(separator: ",") + ")"
  }
}

private func expressionSignature(_ expression: Expression) -> String {
  var pieces: [String] = [String(describing: expression.operation), expression.text]
  if !expression.parts.isEmpty {
    pieces.append("parts:" + expression.parts.map(\.name).joined(separator: ","))
  }
  if let symbol = expression.symbol {
    pieces.append("symbol:\(symbol.location.module).\(symbol.name):\(symbol.location.beginLine)")
  }
  if !expression.fields.isEmpty { pieces.append("fields:" + expression.fields.joined(separator: ",")) }
  for argument in expression.arguments {
    pieces.append(expressionSignature(argument))
  }
  if let other = expression.other { pieces.append(expressionSignature(other)) }
  for bound in expression.bounds {
    pieces.append("bound:" + bound.names.map(\.name).joined(separator: ","))
    if let domain = bound.domain { pieces.append(expressionSignature(domain)) }
  }
  return "(" + pieces.joined(separator: "|") + ")"
}
