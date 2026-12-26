import Foundation

/// Compiles a `.swift` source file into a finite-state TLA+ contract and TLC configuration.
///
/// The compiler reads top-level `let`/`var` state variables with constant initial values,
/// zero-argument functions and `///` doc tags. Functions returning `Void` (or with no return
/// type) are actions; functions returning `Bool` are invariants.
///
/// Doc tags follow the reference tla-ts vocabulary:
/// - `@always` marks a Boolean predicate as an invariant (a Boolean predicate function is
///   also treated as an invariant without the tag).
/// - `@eventually`, `@alwaysEventually` and `@eventuallyAlways` make a Boolean predicate a
///   temporal property.
/// - `@fair` and `@strongFair` add weak or strong fairness for an action to the generated
///   `Spec`.
///
/// Function bodies support assignments (`=`, `+=`, `-=`, `*=`), local `let` bindings,
/// `if`/`else` branches, leading `guard ... else { return }` preconditions and leading
/// `if condition { return }` early-return preconditions. Expressions support integer,
/// boolean and string literals, state/local identifiers, arithmetic `+`, `-`, `*`,
/// comparisons, `&&`, `||`, `!`, parentheses and the ternary operator. Division and
/// remainder are rejected because Swift's integer division differs from TLA+.
///
/// Generated contracts always set `CHECK_DEADLOCK FALSE`, matching tla-ts models where a
/// normal final state is not a deadlock, and add a type-domain invariant for state variables.
public enum SwiftSourceCompiler {
  /// Compiles a `.swift` file into a `Contract`. The module name comes from the file name.
  public static func compile(file: URL) throws -> Contract {
    let source: String
    do {
      source = try String(contentsOf: file, encoding: .utf8)
    } catch {
      throw SwiftSourceError(
        "cannot read \(file.path): \(error.localizedDescription)", line: 1, column: 1)
    }
    let fallback = file.deletingPathExtension().lastPathComponent
    return try compile(source: source, moduleName: fallback)
  }

  /// Compiles Swift source text into a `Contract`.
  public static func compile(source: String, moduleName: String? = nil) throws -> Contract {
    let program = try SwiftSourceParser.parse(source)
    guard let name = moduleName, !name.isEmpty else {
      throw SwiftSourceError("missing module name", line: 1, column: 1)
    }
    let contract = try build(program: program, moduleName: name)
    _ = try contract.translate()
    return contract
  }

  /// Compiles Swift source text directly into a TLA+ module and TLC configuration.
  public static func translate(
    source: String, moduleName: String? = nil
  ) throws -> (module: String, config: String) {
    try compile(source: source, moduleName: moduleName).translate()
  }

  /// Compiles a `.swift` file directly into a TLA+ module and TLC configuration.
  public static func translate(file: URL) throws -> (module: String, config: String) {
    try compile(file: file).translate()
  }

  private struct Environment {
    var state: [String: SwiftSourceExpr]
    var locals: [String: SwiftSourceExpr]
    var localTypes: [String: SwiftSourceType]
    let stateTypes: [String: SwiftSourceType]
    let mutableVariables: Set<String>
  }

  private static func build(
    program: SwiftSourceProgram, moduleName: String
  ) throws -> Contract {
    var stateTypes: [String: SwiftSourceType] = [:]
    var initial: [String: ContractExpression] = [:]
    var initialState: [String: SwiftSourceExpr] = [:]
    var variableNames = Set<String>()
    for variable in program.variables {
      guard variableNames.insert(variable.name).inserted else {
        throw SwiftSourceError(
          "duplicate state variable '\(variable.name)'", line: variable.line,
          column: variable.column)
      }
      let inferred = try expressionType(
        variable.initial, stateTypes: [:], localTypes: [:], line: variable.line,
        column: variable.column)
      if let declared = variable.declaredType, declared != inferred {
        throw SwiftSourceError(
          "initial value of type \(inferred.name) does not match declared type \(declared.name)",
          line: variable.line, column: variable.column)
      }
      stateTypes[variable.name] = variable.declaredType ?? inferred
      initial[variable.name] = variable.initial.contract()
      initialState[variable.name] = .variable(variable.name)
    }
    let mutableVariables = Set(program.variables.filter(\.isMutable).map(\.name))
    let initialEnvironment = Environment(
      state: initialState, locals: [:], localTypes: [:], stateTypes: stateTypes,
      mutableVariables: mutableVariables)

    var actions: [ContractAction] = []
    var invariants: [String: ContractExpression] = [:]
    var properties: [ContractProperty] = []
    var fairness: [ContractFairness] = []
    var usedNames = variableNames
    for function in program.functions {
      usedNames.insert(function.name)
      switch function.body {
      case .action(let statements):
        let action = try compileAction(
          function, statements: statements, initialEnvironment: initialEnvironment)
        actions.append(action)
        switch function.tag {
        case .weakFair:
          fairness.append(ContractFairness(function.name, kind: .weak))
        case .strongFair:
          fairness.append(ContractFairness(function.name, kind: .strong))
        default:
          break
        }
      case .predicate(let expression):
        let type = try expressionType(
          expression, stateTypes: stateTypes, localTypes: [:], line: function.line,
          column: function.column)
        guard type == .bool else {
          let role: String
          switch function.tag {
          case .eventually, .alwaysEventually, .eventuallyAlways:
            role = "property"
          default:
            role = "invariant"
          }
          throw SwiftSourceError(
            "\(role) '\(function.name)' must return Bool, found \(type.name)",
            line: function.line, column: function.column)
        }
        let resolved = try resolve(
          expression, in: initialEnvironment, line: function.line, column: function.column)
        switch function.tag {
        case .eventually:
          properties.append(
            ContractProperty(
              function.name, temporal: .eventually, condition: resolved.contract()))
        case .alwaysEventually:
          properties.append(
            ContractProperty(
              function.name, temporal: .alwaysEventually, condition: resolved.contract()))
        case .eventuallyAlways:
          properties.append(
            ContractProperty(
              function.name, temporal: .eventuallyAlways, condition: resolved.contract()))
        default:
          invariants[function.name] = resolved.contract()
        }
      }
    }

    let domainName = freshName(
      "ModuleTypes", avoiding: usedNames.union(invariants.keys).union(properties.map(\.name)))
    invariants[domainName] = domainInvariant(stateTypes)

    return Contract(
      name: moduleName, initial: initial, actions: actions, invariants: invariants,
      properties: properties, fairness: fairness, checksDeadlock: false)
  }

  private static func compileAction(
    _ function: SwiftSourceFunction, statements: [SwiftSourceStatement],
    initialEnvironment: Environment
  ) throws -> ContractAction {
    var environment = initialEnvironment
    var guards: [SwiftSourceExpr] = []
    try compileStatements(
      statements, environment: &environment, allowGuards: true, guards: &guards)

    let conditionExpression: SwiftSourceExpr?
    if guards.isEmpty {
      conditionExpression = nil
    } else {
      conditionExpression = guards.dropFirst().reduce(guards[0]) { accumulated, next in
        .binary("&&", accumulated, next)
      }
    }
    let condition =
      conditionExpression?.contract() ?? ContractExpression(booleanLiteral: true)

    var updates: [String: ContractExpression] = [:]
    for name in environment.stateTypes.keys.sorted() {
      let finalValue = environment.state[name]!
      if finalValue != initialEnvironment.state[name] {
        updates[name] = finalValue.contract()
      }
    }

    return ContractAction(function.name, when: condition, updates: updates)
  }

  private static func compileStatements(
    _ statements: [SwiftSourceStatement], environment: inout Environment, allowGuards: Bool,
    guards: inout [SwiftSourceExpr]
  ) throws {
    var sawStatement = false
    for statement in statements {
      switch statement {
      case .guardCondition(let condition, let line, let column):
        guard allowGuards, !sawStatement else {
          throw SwiftSourceError(
            "guard must appear before any other statement at the start of a function",
            line: line, column: column)
        }
        try requireBool(
          condition, role: "guard condition", environment: environment, line: line,
          column: column)
        guards.append(try resolve(condition, in: environment, line: line, column: column))
      case .bind(let name, let declaredType, let value, let line, let column):
        sawStatement = true
        guard environment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          line: line, column: column)
        if let declaredType, declaredType != valueType {
          throw SwiftSourceError(
            "local '\(name)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        environment.localTypes[name] = declaredType ?? valueType
        environment.locals[name] = try resolve(
          value, in: environment, line: line, column: column)
      case .assign(let name, let operation, let value, let line, let column):
        sawStatement = true
        guard let variableType = environment.stateTypes[name] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(name)'", line: line, column: column)
        }
        guard environment.mutableVariables.contains(name) else {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          line: line, column: column)
        if operation == "=" {
          guard valueType == variableType else {
            throw SwiftSourceError(
              "cannot assign \(valueType.name) to state variable '\(name)' of type \(variableType.name)",
              line: line, column: column)
          }
        } else {
          guard variableType == .int, valueType == .int else {
            throw SwiftSourceError(
              "operator '\(operation)' requires Int operands, found \(variableType.name) and \(valueType.name)",
              line: line, column: column)
          }
        }
        let rhs = try resolve(value, in: environment, line: line, column: column)
        if operation == "=" {
          environment.state[name] = rhs
        } else {
          environment.state[name] = .binary(
            String(operation.dropLast()), environment.state[name]!, rhs)
        }
      case .branch(
        let condition, let thenStatements, let otherwiseStatements, let line, let column):
        sawStatement = true
        try requireBool(
          condition, role: "condition", environment: environment, line: line, column: column)
        let resolvedCondition = try resolve(
          condition, in: environment, line: line, column: column)
        var thenEnvironment = environment
        try compileStatements(
          thenStatements, environment: &thenEnvironment, allowGuards: false, guards: &guards)
        var elseEnvironment = environment
        if !otherwiseStatements.isEmpty {
          try compileStatements(
            otherwiseStatements, environment: &elseEnvironment, allowGuards: false,
            guards: &guards)
        }
        var merged = environment
        for name in environment.stateTypes.keys {
          let before = environment.state[name]!
          let thenValue = thenEnvironment.state[name]!
          let elseValue = elseEnvironment.state[name]!
          if thenValue == elseValue {
            merged.state[name] = thenValue
          } else if elseValue == before {
            merged.state[name] = .choose(resolvedCondition, thenValue, before)
          } else if thenValue == before {
            merged.state[name] = .choose(resolvedCondition, before, elseValue)
          } else {
            merged.state[name] = .choose(resolvedCondition, thenValue, elseValue)
          }
        }
        environment = merged
      case .returnVoid(let line, let column):
        throw SwiftSourceError(
          "return is only supported as a guard at the start of a function", line: line,
          column: column)
      }
    }
  }

  private static func requireBool(
    _ expression: SwiftSourceExpr, role: String, environment: Environment, line: Int,
    column: Int
  ) throws {
    let type = try expressionType(
      expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
      line: line, column: column)
    guard type == .bool else {
      throw SwiftSourceError(
        "\(role) must be Bool, found \(type.name)", line: line, column: column)
    }
  }

  private static func expressionType(
    _ expression: SwiftSourceExpr, stateTypes: [String: SwiftSourceType],
    localTypes: [String: SwiftSourceType], line: Int, column: Int
  ) throws -> SwiftSourceType {
    switch expression {
    case .integer:
      return .int
    case .boolean:
      return .bool
    case .string:
      return .string
    case .variable(let name):
      if let type = localTypes[name] { return type }
      if let type = stateTypes[name] { return type }
      throw SwiftSourceError("unknown variable '\(name)'", line: line, column: column)
    case .not(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      guard type == .bool else {
        throw SwiftSourceError(
          "operator '!' requires Bool, found \(type.name)", line: line, column: column)
      }
      return .bool
    case .negate(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      guard type == .int else {
        throw SwiftSourceError(
          "unary '-' requires Int, found \(type.name)", line: line, column: column)
      }
      return .int
    case .binary(let operation, let lhs, let rhs):
      let left = try expressionType(
        lhs, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      let right = try expressionType(
        rhs, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      switch operation {
      case "+", "-", "*":
        guard left == .int, right == .int else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Int operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .int
      case "==", "!=":
        guard left == right else {
          throw SwiftSourceError(
            "operator '\(operation)' requires matching types, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "<", "<=", ">", ">=":
        guard left == .int, right == .int else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Int operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "&&", "||":
        guard left == .bool, right == .bool else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Bool operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      default:
        throw SwiftSourceError(
          "unsupported operator '\(operation)'", line: line, column: column)
      }
    case .choose(let condition, let then, let otherwise):
      let conditionType = try expressionType(
        condition, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      guard conditionType == .bool else {
        throw SwiftSourceError(
          "ternary condition must be Bool, found \(conditionType.name)", line: line,
          column: column)
      }
      let thenType = try expressionType(
        then, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      let elseType = try expressionType(
        otherwise, stateTypes: stateTypes, localTypes: localTypes, line: line, column: column)
      guard thenType == elseType else {
        throw SwiftSourceError(
          "ternary branches must have matching types, found \(thenType.name) and \(elseType.name)",
          line: line, column: column)
      }
      return thenType
    }
  }

  private static func resolve(
    _ expression: SwiftSourceExpr, in environment: Environment, line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    switch expression {
    case .integer, .boolean, .string:
      return expression
    case .variable(let name):
      if let value = environment.locals[name] { return value }
      if let value = environment.state[name] { return value }
      throw SwiftSourceError("unknown variable '\(name)'", line: line, column: column)
    case .not(let value):
      return .not(try resolve(value, in: environment, line: line, column: column))
    case .negate(let value):
      return .negate(try resolve(value, in: environment, line: line, column: column))
    case .binary(let operation, let lhs, let rhs):
      return .binary(
        operation, try resolve(lhs, in: environment, line: line, column: column),
        try resolve(rhs, in: environment, line: line, column: column))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        try resolve(condition, in: environment, line: line, column: column),
        try resolve(then, in: environment, line: line, column: column),
        try resolve(otherwise, in: environment, line: line, column: column))
    }
  }

  private static func domainInvariant(_ stateTypes: [String: SwiftSourceType])
    -> ContractExpression
  {
    let terms = stateTypes.keys.sorted().map { name in
      ContractExpression.variable(name).isIn(stateTypes[name]!.domain)
    }
    guard let first = terms.first else { return ContractExpression(booleanLiteral: true) }
    return terms.dropFirst().reduce(first) { $0 && $1 }
  }

  private static func freshName(_ base: String, avoiding used: Set<String>) -> String {
    if !used.contains(base) { return base }
    var suffix = 2
    while used.contains("\(base)\(suffix)") { suffix += 1 }
    return "\(base)\(suffix)"
  }
}
