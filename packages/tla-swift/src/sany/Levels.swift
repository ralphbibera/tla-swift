private extension Operation {
  static let levelNames = Dictionary(uniqueKeysWithValues: builtins.map { ($1, $0) })

  var levelName: String {
    switch self {
    case .tuple: return "$Tuple"
    case .setEnumeration: return "$SetEnumerate"
    case .setFilter: return "$SubsetOf"
    case .setMap: return "$SetOfAll"
    case .setOfFunctions: return "$SetOfFcns"
    case .setOfRecords: return "$SetOfRcds"
    case .function, .recursiveFunction: return "$FcnConstructor"
    case .functionApply: return "$FcnApply"
    case .recordSelect: return "$RcdSelect"
    case .except: return "$Except"
    case .product: return "$CartesianProd"
    case .boundedExists: return "$BoundedExists"
    case .boundedForall: return "$BoundedForall"
    case .boundedChoose: return "$BoundedChoose"
    case .unboundedChoose: return "$UnboundedChoose"
    case .squareAction: return "$SquareAct"
    case .angleAction: return "$AngleAct"
    case .weakFairness: return "$WF"
    case .strongFairness: return "$SF"
    case .conjunctionList: return "Conjunction list"
    case .disjunctionList: return "Disjunction list"
    default: return Self.levelNames[self] ?? "$Nop"
    }
  }

  var baseLevel: Level {
    switch self {
    case .enabled: return .state
    case .prime, .unchanged, .squareAction, .angleAction, .compose: return .action
    case .always, .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness,
      .temporalExists, .temporalForall:
      return .temporal
    default: return .constant
    }
  }

  func limit(_ index: Int) -> Level {
    switch self {
    case .prime, .unchanged: return .state
    case .squareAction, .angleAction: return index == 0 ? .action : .state
    case .strongFairness, .weakFairness: return index == 0 ? .state : .action
    case .recordSelect: return index == 0 ? .action : .constant
    case .enabled, .compose, .equal, .notEqual, .isIn, .isNotIn, .isSubset, .union,
      .intersection, .difference, .powerset, .bigUnion, .domain, .tuple, .setEnumeration,
      .setFilter, .setMap, .setOfFunctions, .setOfRecords, .functionApply, .except, .product,
      .boundedChoose, .unboundedChoose:
      return .action
    default: return .temporal
    }
  }
}

private struct Position: Hashable {
  let symbol: Symbol
  let index: Int
}

private struct Requirement {
  var minimum: Level = .constant
  var dependencies: Set<Symbol> = []

  mutating func include(_ level: Level, _ parameters: Set<Symbol>) {
    minimum = max(minimum, level)
    dependencies.formUnion(parameters)
  }
}

private struct Levels {
  var level: Level = .constant
  var dependencies: Set<Symbol> = []
  var limits: [Symbol: Level] = [:]
  var requirements: [Position: Requirement] = [:]
  var all: Set<Symbol> = []
  var nonLeibniz: Set<Symbol> = []

  mutating func include(_ part: Levels, weighted: Bool = true, limit: Level = .temporal) {
    if weighted {
      level = max(level, part.level)
      dependencies.formUnion(part.dependencies)
    }
    all.formUnion(part.all)
    nonLeibniz.formUnion(part.nonLeibniz)
    limits.merge(part.limits, uniquingKeysWith: min)
    if limit < .temporal {
      for param in part.dependencies { limits[param] = min(limits[param] ?? .temporal, limit) }
    }
    for (key, value) in part.requirements {
      requirements[key, default: Requirement()].include(value.minimum, value.dependencies)
    }
  }

  mutating func remove(_ parameters: [Symbol]) {
    for param in parameters {
      dependencies.remove(param)
      limits.removeValue(forKey: param)
      all.remove(param)
      nonLeibniz.remove(param)
    }
  }
}

final class LevelChecker {
  private var definitions: [Symbol: Levels] = [:]
  private var recursive: [Symbol: Levels] = [:]
  private var exceptBase = Levels()

  func check(_ symbols: [Symbol]) throws {
    for symbol in symbols { _ = try definition(symbol) }
    recursive = definitions.filter { $0.key.definition?.isRecursive == true }
    if !recursive.isEmpty {
      definitions.removeAll(keepingCapacity: true)
      for symbol in symbols { _ = try definition(symbol) }
    }
  }

  func check(_ expression: Expression, at location: Location, assumption: Bool) throws {
    let result = try analyze(expression)
    if assumption && result.level != .constant {
      throw SemanticError(
        message: "Level error: assumptions must be level 0 (Constant), \nbut this one has level \(result.level.rawValue).",
        location: location)
    }
  }

  func check(
    _ module: Module, substitutions: [(symbol: Symbol, expression: Expression)], at location: Location
  ) throws -> [Symbol: Level] {
    var source = Levels(limits: module.instanceLimits)
    for symbol in module.definitions { source.include(try definition(symbol)) }
    for assumption in module.assumptions { source.include(try analyze(assumption.expression)) }
    for theorem in module.theorems { source.include(try definition(theorem.symbol)) }
    let constant = module.variables.isEmpty && !module.hasNonconstantTheorem && source.level == .constant
    var result = Levels()
    for (symbol, expression) in substitutions {
      let argument = try analyze(expression)
      let declared: Level = symbol.kind == .variable ? .state : .constant
      let limit = min(constant ? .temporal : declared, source.limits[symbol] ?? .temporal)
      result.include(argument, limit: limit)
      if argument.level > limit {
        throw SemanticError(
          message: "Level error in instantiating module '\(module.name)':\nThe level of the expression or operator substituted for '\(symbol.name)' \nmust be at most \(limit.rawValue).",
          location: location)
      }
      guard expression.operation == .operatorArgument, let op = expression.symbol,
        let parameters = op.definition?.parameters else { continue }
      let info = try definition(op)
      if !info.nonLeibniz.isDisjoint(with: parameters) {
        throw SemanticError(
          message: "Error in instantiating module '\(module.name)':\n A non-Leibniz operator substituted for '\(symbol.name)'.",
          location: location)
      }
      for (index, param) in parameters.enumerated() {
        let position = Position(symbol: symbol, index: index)
        guard let requirement = source.requirements[position] else { continue }
        let maximum = info.limits[param] ?? .temporal
        if maximum < requirement.minimum {
          throw SemanticError(
            message: "Level error in instantiating module '\(module.name)':\nThe level of the argument \(index + 1) of the operator \(op.name) \nmust be at least \(requirement.minimum.rawValue).",
            location: location)
        }
        for (other, value) in substitutions where requirement.dependencies.contains(other) {
          let part = try analyze(value)
          if part.level > maximum {
            throw SemanticError(
              message: "Level error when instantiating module '\(module.name)':\nThe level of the argument \(index) of the operator \(symbol.name)' \nmust be at most \(maximum.rawValue).",
              location: location)
          }
          result.include(part, limit: maximum)
        }
      }
    }
    return result.limits
  }

  private func definition(_ symbol: Symbol) throws -> Levels {
    if let known = definitions[symbol] { return known }
    guard let op = symbol.definition else {
      return Levels(level: symbol.kind == .variable ? .state : .constant,
        dependencies: [symbol], all: [symbol])
    }
    var seed = Levels()
    for parameter in op.parameters {
      seed.dependencies.insert(parameter)
      seed.limits[parameter] = .action
    }
    definitions[symbol] = recursive[symbol] ?? seed
    var result = try analyze(op.body)
    if op.isRecursive {
      for (index, param) in op.parameters.enumerated() {
        if let limit = result.limits[param], limit < .action {
          throw SemanticError(
            message: "Argument \(index + 1) of recursive operator \(op.name) is primed",
            location: op.location)
        }
        result.limits[param] = .action
      }
    }
    definitions[symbol] = result
    return result
  }

  private func analyze(_ expression: Expression) throws -> Levels {
    let result = try compute(expression)
    expression.level = result.level
    return result
  }

  private func compute(_ expression: Expression) throws -> Levels {
    let op = expression.operation
    switch op {
    case .at: return exceptBase
    case .letIn:
      var result = Levels()
      for local in expression.definedSymbols {
        var body = try definition(local)
        body.remove(local.definition?.parameters ?? [])
        result.include(body, weighted: false)
      }
      result.include(try analyze(expression.arguments[0]))
      return result
    case .apply, .operatorArgument:
      guard let symbol = expression.symbol else { return Levels() }
      var body = try definition(symbol)
      if op == .operatorArgument {
        body.remove(symbol.definition?.parameters ?? [])
        return body
      }
      if let definition = symbol.definition {
        return try apply(body, definition.parameters, expression.arguments, symbol.name, expression.location)
      }
      for (index, argument) in expression.arguments.enumerated() {
        let part = try analyze(argument)
        body.include(part)
        let position = Position(symbol: symbol, index: index)
        body.requirements[position, default: Requirement()].include(part.level, part.dependencies)
      }
      return body
    case .substitution:
      return try apply(analyze(expression.arguments[0]), expression.substitutions.map(\.symbol),
        expression.substitutions.map(\.expression), nil, expression.location)
    case .except: return try except(expression)
    default: break
    }
    var result = Levels(level: op.baseLevel)
    let weighted = op.baseLevel == .constant
    for (index, argument) in expression.arguments.enumerated() {
      let part = try analyze(argument)
      let limit = op.limit(index)
      if part.level > limit { throw invalid(op.levelName, index, expression.location) }
      result.include(part, weighted: weighted, limit: limit)
      if !weighted { result.nonLeibniz.formUnion(part.all) }
    }
    if let other = expression.other { result.include(try analyze(other)) }
    for bound in expression.bounds {
      if let domain = bound.domain {
        let part = try analyze(domain)
        if part.level > .action {
          let location = bound.names.first?.location ?? domain.location
          throw SemanticError(
            message: "Level error in applying operator \(op.levelName):\nThe level of the range for the bounded variable \(location) \nexceeds the maximum level allowed by the operator.",
            location: expression.location)
        }
        result.include(part, limit: .action)
      }
      result.remove(bound.symbols)
    }
    try temporal(expression, result.level)
    return result
  }

  private func invalid(_ name: String, _ index: Int, _ location: Location) -> SemanticError {
    SemanticError(
      message: "Level error in applying operator \(name):\nThe level of argument \(index + 1) exceeds the maximum level allowed by the operator.",
      location: location)
  }

  private func apply(
    _ body: Levels, _ parameters: [Symbol], _ arguments: [Expression], _ name: String?,
    _ location: Location
  ) throws -> Levels {
    var result = body
    result.remove(parameters)
    result.requirements = [:]
    let parts = try arguments.map(analyze)
    for (index, param) in parameters.enumerated() where index < parts.count {
      let part = parts[index]
      let limit = body.limits[param] ?? .temporal
      if let name, part.level > limit { throw invalid(name, index, location) }
      let used = body.dependencies.contains(param)
      let prior = result.nonLeibniz
      result.include(part, weighted: used, limit: limit)
      if !used { result.nonLeibniz = prior }
      if body.nonLeibniz.contains(param) { result.nonLeibniz.formUnion(part.all) }
    }
    for (position, requirement) in body.requirements {
      var key = position
      var limit: Level?
      if let index = parameters.firstIndex(of: position.symbol), index < arguments.count,
        let actual = arguments[index].symbol
      {
        key = Position(symbol: actual, index: position.index)
        if let params = actual.definition?.parameters, position.index < params.count {
          let maximum = try definition(actual).limits[params[position.index]] ?? .temporal
          if let name, maximum < requirement.minimum {
            throw SemanticError(
              message: "Level error in applying operator \(name):\nThe permitted level of argument \(position.index + 1) of the operator argument \(index + 1) \nmust be at least \(requirement.minimum.rawValue).",
              location: location)
          }
          limit = maximum
        }
      }
      var mapped = Requirement(minimum: requirement.minimum)
      for dependency in requirement.dependencies {
        if let index = parameters.firstIndex(of: dependency), index < parts.count {
          if let name, let limit, parts[index].level > limit { throw invalid(name, index, location) }
          mapped.include(parts[index].level, parts[index].dependencies)
        } else {
          mapped.dependencies.insert(dependency)
        }
      }
      if let limit {
        for param in mapped.dependencies {
          result.limits[param] = min(result.limits[param] ?? .temporal, limit)
        }
      } else {
        result.requirements[key, default: Requirement()].include(mapped.minimum, mapped.dependencies)
      }
    }
    return result
  }

  private func except(_ expression: Expression) throws -> Levels {
    let outer = exceptBase
    defer { exceptBase = outer }
    var result = Levels()
    let base = try analyze(expression.arguments[0])
    result.include(base, limit: .action)
    var invalidIndex: Int? = base.level > .action ? 0 : nil
    for (index, update) in expression.updates.enumerated() {
      exceptBase = outer
      var pair = Levels()
      for key in update.path { pair.include(try analyze(key)) }
      exceptBase = result
      pair.include(try analyze(update.value))
      if invalidIndex == nil && pair.level > .action { invalidIndex = index + 1 }
      result.include(pair, limit: .action)
    }
    if let invalidIndex { throw invalid("$Except", invalidIndex, expression.location) }
    return result
  }

  private func temporal(_ expression: Expression, _ level: Level) throws {
    let op = expression.operation
    let arguments = expression.arguments
    func error(_ message: String) -> SemanticError {
      SemanticError(message: message, location: expression.location)
    }
    switch op {
    case .always, .eventually:
      if let first = arguments.first, first.level == .action, first.operation != .letIn,
        first.operation != (op == .always ? .squareAction : .angleAction)
      {
        throw error(op == .always ? "[] followed by action not of form [A]_v."
          : "<> followed by action not of form <<A>>_v.")
      }
    case .leadsTo, .guarantees:
      if arguments.contains(where: { $0.level == .action }) {
        throw error("Action used where only temporal formula or state predicate allowed.")
      }
    case .and, .or, .implies, .equivalent, .conjunctionList, .disjunctionList:
      if level == .temporal && arguments.contains(where: { $0.level == .action }) {
        throw error("\(op.levelName) has both temporal formula and action as arguments.")
      }
    case .boundedExists, .boundedForall:
      if level == .temporal {
        for bound in expression.bounds {
          if let range = bound.domain, range.level == .action {
            throw SemanticError(message: "Action-level bound of quantified temporal formula.",
              location: range.location)
          }
        }
      }
    default: break
    }
  }
}
