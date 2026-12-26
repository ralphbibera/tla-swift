import Foundation

/// Compiles a `.swift` source file into a finite-state TLA+ contract and TLC configuration.
///
/// The compiler reads top-level `let`/`var` state variables with constant initial values,
/// top-level functions and `///` doc tags. Exported functions returning `Void` (or with no
/// return type) are actions and may take typed parameters; exported functions returning `Bool`
/// are invariants. Functions
/// declared `private` or `fileprivate` are helpers whose calls are inlined into their
/// callers.
///
/// Doc tags follow the reference tla-ts vocabulary:
/// - `@always` marks a Boolean predicate as an invariant.
/// - `@eventually`, `@alwaysEventually` and `@eventuallyAlways` make a Boolean predicate a
///   temporal property.
/// - `@fair` and `@strongFair` add weak or strong fairness for an action to the generated
///   `Spec`.
///
/// Function bodies support assignments (`=`, `+=`, `-=`, `*=`), local `let` bindings,
/// `if`/`else` branches, leading `guard ... else { return }` preconditions and leading
/// `if condition { return }` early-return preconditions. Expressions support integer,
/// boolean and string literals, state/local identifiers, arithmetic `+`, `-`, `*`,
/// comparisons, `&&`, `||`, `!`, parentheses, the ternary operator and calls to helper
/// functions. Division and remainder are rejected because Swift's integer division differs
/// from TLA+.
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
    let helpers: [String: SwiftSourceFunction]
  }

  private static func build(
    program: SwiftSourceProgram, moduleName: String
  ) throws -> Contract {
    var stateTypes: [String: SwiftSourceType] = [:]
    var stateDomains: [String: String] = [:]
    var initial: [String: ContractExpression] = [:]
    var initialDomains: [String: String] = [:]
    var initialState: [String: SwiftSourceExpr] = [:]
    var variableNames = Set<String>()
    for variable in program.variables {
      guard variableNames.insert(variable.name).inserted else {
        throw SwiftSourceError(
          "duplicate state variable '\(variable.name)'", line: variable.line,
          column: variable.column)
      }
      if let sourceInitial = variable.initial {
        if sourceInitial.containsCall {
          throw SwiftSourceError(
            "initial value of state variable '\(variable.name)' must be a constant expression",
            line: variable.line, column: variable.column)
        }
        let inferred = try expressionType(
          sourceInitial, stateTypes: [:], localTypes: [:], helpers: [:], line: variable.line,
          column: variable.column)
        if let declared = variable.declaredType, declared != inferred {
          throw SwiftSourceError(
            "initial value of type \(inferred.name) does not match declared type \(declared.name)",
            line: variable.line, column: variable.column)
        }
        let stateType = variable.declaredType ?? inferred
        stateTypes[variable.name] = stateType
        stateDomains[variable.name] = try domain(
          of: stateType, in: program, line: variable.line, column: variable.column)
        initial[variable.name] = sourceInitial.contract()
      } else {
        guard let declared = variable.declaredType else {
          throw SwiftSourceError(
            "state variable '\(variable.name)' needs a type or an initial value",
            line: variable.line, column: variable.column)
        }
        stateTypes[variable.name] = declared
        let variableDomain = try domain(
          of: declared, in: program, line: variable.line, column: variable.column)
        stateDomains[variable.name] = variableDomain
        initialDomains[variable.name] = variableDomain
      }
      initialState[variable.name] = .variable(variable.name)
    }
    let mutableVariables = Set(program.variables.filter(\.isMutable).map(\.name))
    let helpers = Dictionary(
      uniqueKeysWithValues: program.functions.filter(\.isPrivate).map { ($0.name, $0) })
    let initialEnvironment = Environment(
      state: initialState, locals: [:], localTypes: [:], stateTypes: stateTypes,
      mutableVariables: mutableVariables, helpers: helpers)

    var actions: [ContractAction] = []
    var invariants: [String: ContractExpression] = [:]
    var properties: [ContractProperty] = []
    var fairness: [ContractFairness] = []
    let exportedFunctions = Dictionary(
      uniqueKeysWithValues: program.functions.filter { !$0.isPrivate }.map { ($0.name, $0) })
    var leadsToTargets = Set<String>()
    for function in program.functions where function.tag?.name == "leadsTo" {
      let target = function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
      guard let targetFunction = exportedFunctions[target], targetFunction.returnType == .bool else {
        throw SwiftSourceError(
          "@leadsTo names an unknown function: \(target)", line: function.line,
          column: function.column)
      }
      leadsToTargets.insert(target)
    }
    var usedNames = variableNames
    for function in program.functions where !function.isPrivate {
      usedNames.insert(function.name)
      let tagName = function.tag?.name
      let isPropertyTag =
        tagName == "eventually" || tagName == "alwaysEventually"
        || tagName == "eventuallyAlways"
      if function.returnType == .bool || isPropertyTag {
        if containsStateMutation(function.body) {
          throw SwiftSourceError(
            "function '\(function.name)' returns Bool and changes state; use a Void action or an invariant that changes no state",
            line: function.line, column: function.column)
        }
        let expression = try predicateExpression(function)
        let type = try expressionType(
          expression, stateTypes: stateTypes, localTypes: [:], helpers: helpers,
          line: function.line, column: function.column)
        guard type == .bool else {
          let role = isPropertyTag ? "property" : "invariant"
          throw SwiftSourceError(
            "\(role) '\(function.name)' must return Bool, found \(type.name)",
            line: function.line, column: function.column)
        }
        var environment = initialEnvironment
        let resolved = try resolve(
          expression, in: &environment, line: function.line, column: function.column)
        switch tagName {
        case "eventually":
          properties.append(
            .temporal(name: function.name, temporal: .eventually, condition: resolved.contract()))
        case "alwaysEventually":
          properties.append(
            .temporal(
              name: function.name, temporal: .alwaysEventually, condition: resolved.contract()))
        case "eventuallyAlways":
          properties.append(
            .temporal(
              name: function.name, temporal: .eventuallyAlways, condition: resolved.contract()))
        case "leadsTo":
          let target = function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
          let targetFunction = exportedFunctions[target]!
          let targetExpression = try predicateExpression(targetFunction)
          var targetEnvironment = initialEnvironment
          let targetResolved = try resolve(
            targetExpression, in: &targetEnvironment, line: targetFunction.line,
            column: targetFunction.column)
          properties.append(
            .leadsTo(
              name: function.name, cause: resolved.contract(),
              effect: targetResolved.contract()))
        default:
          if !leadsToTargets.contains(function.name) {
            invariants[function.name] = resolved.contract()
          }
        }
      } else if function.returnType == nil {
        let action = try compileAction(
          function, statements: function.body, initialEnvironment: initialEnvironment,
          program: program)
        actions.append(action)
        switch tagName {
        case "fair":
          fairness.append(ContractFairness(function.name, kind: .weak))
        case "strongFair":
          fairness.append(ContractFairness(function.name, kind: .strong))
        default:
          break
        }
      } else {
        throw SwiftSourceError(
          "exported function '\(function.name)' must return Void or Bool", line: function.line,
          column: function.column)
      }
    }

    let domainName = freshName(
      "ModuleTypes", avoiding: usedNames.union(invariants.keys).union(properties.map(\.name)))
    invariants[domainName] = domainInvariant(stateDomains)

    let usesNull =
      stateDomains.values.contains(where: { $0.contains("Null") })
      || actions.contains { action in action.parameters.contains { $0.domain.contains("Null") } }
    let modelValues = usesNull ? ["Null"] : []
    return Contract(
      name: moduleName, initial: initial, initialDomains: initialDomains, actions: actions,
      invariants: invariants, properties: properties, fairness: fairness,
      modelValues: modelValues, checksDeadlock: false)
  }

  private static func containsStateMutation(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .assign:
        return true
      case .branch(_, let thenStatements, let otherwiseStatements, _, _):
        if containsStateMutation(thenStatements) || containsStateMutation(otherwiseStatements) {
          return true
        }
      case .call:
        return true
      default:
        break
      }
    }
    return false
  }

  private static func predicateExpression(_ function: SwiftSourceFunction) throws -> SwiftSourceExpr {
    guard function.parameters.isEmpty else {
      throw SwiftSourceError(
        "function parameters are not supported for properties yet", line: function.line,
        column: function.column)
    }
    if function.body.count == 1,
      case .returnExpression(let expression, _, _) = function.body[0]
    {
      return expression
    }
    throw SwiftSourceError(
      "function '\(function.name)' must contain a single return expression",
      line: function.line, column: function.column)
  }

  private static func compileAction(
    _ function: SwiftSourceFunction, statements: [SwiftSourceStatement],
    initialEnvironment: Environment, program: SwiftSourceProgram
  ) throws -> ContractAction {
    var environment = initialEnvironment
    var actionParameters: [ContractActionParameter] = []
    var parameterNames = Set<String>()
    for parameter in function.parameters {
      guard environment.stateTypes[parameter.name] == nil else {
        throw SwiftSourceError(
          "parameter '\(parameter.name)' shadows a state variable", line: function.line,
          column: function.column)
      }
      guard parameterNames.insert(parameter.name).inserted else {
        throw SwiftSourceError(
          "duplicate parameter '\(parameter.name)'", line: function.line,
          column: function.column)
      }
      let parameterDomain = try domain(
        of: parameter.type, in: program, line: function.line, column: function.column)
      actionParameters.append(
        ContractActionParameter(parameter.name, domain: parameterDomain))
      environment.locals[parameter.name] = .variable(parameter.name)
      environment.localTypes[parameter.name] = parameter.type
    }
    var guards: [SwiftSourceExpr] = []
    try compileStatements(
      statements, environment: &environment, allowGuards: true, guards: &guards, depth: 0)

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

    return ContractAction(
      function.name, parameters: actionParameters, when: condition, updates: updates)
  }

  private static func compileStatements(
    _ statements: [SwiftSourceStatement], environment: inout Environment, allowGuards: Bool,
    guards: inout [SwiftSourceExpr], depth: Int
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
        guards.append(try resolve(condition, in: &environment, line: line, column: column))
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
          helpers: environment.helpers, line: line, column: column)
        if let declaredType, declaredType != valueType {
          throw SwiftSourceError(
            "local '\(name)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        environment.localTypes[name] = declaredType ?? valueType
        environment.locals[name] = try resolve(
          value, in: &environment, line: line, column: column)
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
          helpers: environment.helpers, line: line, column: column)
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
        let rhs = try resolve(value, in: &environment, line: line, column: column)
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
          condition, in: &environment, line: line, column: column)
        var thenEnvironment = environment
        try compileStatements(
          thenStatements, environment: &thenEnvironment, allowGuards: false, guards: &guards,
          depth: depth)
        var elseEnvironment = environment
        if !otherwiseStatements.isEmpty {
          try compileStatements(
            otherwiseStatements, environment: &elseEnvironment, allowGuards: false,
            guards: &guards, depth: depth)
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
      case .returnExpression(_, let line, let column):
        throw SwiftSourceError(
          "return values are only supported in helper functions", line: line, column: column)
      case .call(let name, let arguments, let line, let column):
        sawStatement = true
        try inlineHelperStatement(
          name, arguments: arguments, environment: &environment, line: line, column: column,
          depth: depth)
      }
    }
  }

  private static func requireBool(
    _ expression: SwiftSourceExpr, role: String, environment: Environment, line: Int,
    column: Int
  ) throws {
    let type = try expressionType(
      expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
      helpers: environment.helpers, line: line, column: column)
    guard type == .bool else {
      throw SwiftSourceError(
        "\(role) must be Bool, found \(type.name)", line: line, column: column)
    }
  }

  private static func expressionType(
    _ expression: SwiftSourceExpr, stateTypes: [String: SwiftSourceType],
    localTypes: [String: SwiftSourceType], helpers: [String: SwiftSourceFunction], line: Int,
    column: Int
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
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      guard type == .bool else {
        throw SwiftSourceError(
          "operator '!' requires Bool, found \(type.name)", line: line, column: column)
      }
      return .bool
    case .negate(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      guard type == .int else {
        throw SwiftSourceError(
          "unary '-' requires Int, found \(type.name)", line: line, column: column)
      }
      return .int
    case .binary(let operation, let lhs, let rhs):
      let left = try expressionType(
        lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      let right = try expressionType(
        rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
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
        condition, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      guard conditionType == .bool else {
        throw SwiftSourceError(
          "ternary condition must be Bool, found \(conditionType.name)", line: line,
          column: column)
      }
      let thenType = try expressionType(
        then, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      let elseType = try expressionType(
        otherwise, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column)
      guard thenType == elseType else {
        throw SwiftSourceError(
          "ternary branches must have matching types, found \(thenType.name) and \(elseType.name)",
          line: line, column: column)
      }
      return thenType
    case .call(let name, let arguments):
      guard let helper = helpers[name] else {
        throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
      }
      guard let returnType = helper.returnType else {
        throw SwiftSourceError(
          "function '\(name)' does not return a value", line: line, column: column)
      }
      let values = try mapArguments(
        helper, arguments: arguments, line: line, column: column)
      for (parameter, value) in zip(helper.parameters, values) {
        let argumentType = try expressionType(
          value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column)
        guard argumentType == parameter.type else {
          throw SwiftSourceError(
            "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
            line: line, column: column)
        }
      }
      return returnType
    }
  }

  private static func mapArguments(
    _ helper: SwiftSourceFunction, arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    guard arguments.count == helper.parameters.count else {
      throw SwiftSourceError(
        "function '\(helper.name)' takes \(helper.parameters.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    for (index, argument) in arguments.enumerated() {
      let parameter = helper.parameters[index]
      if let label = parameter.label {
        guard argument.label == label else {
          throw SwiftSourceError(
            "argument \(index + 1) of '\(helper.name)' must have label '\(label)'", line: line,
            column: column)
        }
      } else if argument.label != nil {
        throw SwiftSourceError(
          "argument \(index + 1) of '\(helper.name)' must not have a label", line: line,
          column: column)
      }
    }
    return arguments.map(\.value)
  }

  private static func inlineHelperValue(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard let helper = environment.helpers[name] else {
      throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
    }
    guard let returnType = helper.returnType else {
      throw SwiftSourceError(
        "function '\(name)' does not return a value", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    for (parameter, value) in zip(helper.parameters, values) {
      let argumentType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column)
      guard argumentType == parameter.type else {
        throw SwiftSourceError(
          "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(value, in: &environment, line: line, column: column, depth: depth + 1))
    }
    var helperEnvironment = Environment(
      state: environment.state, locals: [:], localTypes: [:], stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers)
    for (parameter, value) in zip(helper.parameters, resolvedValues) {
      helperEnvironment.locals[parameter.name] = value
      helperEnvironment.localTypes[parameter.name] = parameter.type
    }
    var returned: SwiftSourceExpr?
    for statement in helper.body {
      switch statement {
      case .bind(let name, let declaredType, let value, let line, let column):
        guard helperEnvironment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard helperEnvironment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: helperEnvironment.stateTypes,
          localTypes: helperEnvironment.localTypes, helpers: helperEnvironment.helpers,
          line: line, column: column)
        if let declaredType, declaredType != valueType {
          throw SwiftSourceError(
            "local '\(name)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        helperEnvironment.localTypes[name] = declaredType ?? valueType
        helperEnvironment.locals[name] = try resolve(
          value, in: &helperEnvironment, line: line, column: column, depth: depth + 1)
      case .returnExpression(let expression, let line, let column):
        guard returned == nil else {
          throw SwiftSourceError(
            "helper '\(name)' has more than one return", line: line, column: column)
        }
        let type = try expressionType(
          expression, stateTypes: helperEnvironment.stateTypes,
          localTypes: helperEnvironment.localTypes, helpers: helperEnvironment.helpers,
          line: line, column: column)
        guard type == returnType else {
          throw SwiftSourceError(
            "helper '\(name)' returns \(type.name), expected \(returnType.name)", line: line,
            column: column)
        }
        returned = try resolve(
          expression, in: &helperEnvironment, line: line, column: column, depth: depth + 1)
      default:
        throw SwiftSourceError(
          "helper '\(name)' must consist of local let bindings and a return expression",
          line: helper.line, column: helper.column)
      }
    }
    guard let result = returned else {
      throw SwiftSourceError(
        "helper '\(name)' does not return a value", line: helper.line, column: helper.column)
    }
    environment.state = helperEnvironment.state
    return result
  }

  private static func inlineHelperStatement(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard let helper = environment.helpers[name] else {
      throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    for (parameter, value) in zip(helper.parameters, values) {
      let argumentType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column)
      guard argumentType == parameter.type else {
        throw SwiftSourceError(
          "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(value, in: &environment, line: line, column: column, depth: depth + 1))
    }
    var helperEnvironment = Environment(
      state: environment.state, locals: [:], localTypes: [:], stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers)
    for (parameter, value) in zip(helper.parameters, resolvedValues) {
      helperEnvironment.locals[parameter.name] = value
      helperEnvironment.localTypes[parameter.name] = parameter.type
    }
    var helperGuards: [SwiftSourceExpr] = []
    try compileStatements(
      helper.body, environment: &helperEnvironment, allowGuards: false, guards: &helperGuards,
      depth: depth + 1)
    environment.state = helperEnvironment.state
  }

  private static func resolve(
    _ expression: SwiftSourceExpr, in environment: inout Environment, line: Int, column: Int,
    depth: Int = 0
  ) throws -> SwiftSourceExpr {
    switch expression {
    case .integer, .boolean, .string:
      return expression
    case .variable(let name):
      if let value = environment.locals[name] { return value }
      if let value = environment.state[name] { return value }
      throw SwiftSourceError("unknown variable '\(name)'", line: line, column: column)
    case .not(let value):
      return .not(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .negate(let value):
      return .negate(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .binary(let operation, let lhs, let rhs):
      return .binary(
        operation, try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        try resolve(condition, in: &environment, line: line, column: column, depth: depth),
        try resolve(then, in: &environment, line: line, column: column, depth: depth),
        try resolve(otherwise, in: &environment, line: line, column: column, depth: depth))
    case .call(let name, let arguments):
      return try inlineHelperValue(
        name, arguments: arguments, environment: &environment, line: line, column: column,
        depth: depth)
    }
  }

  private static func domainInvariant(_ stateDomains: [String: String]) -> ContractExpression {
    let terms = stateDomains.keys.sorted().map { name in
      ContractExpression.variable(name).isIn(stateDomains[name]!)
    }
    guard let first = terms.first else { return ContractExpression(booleanLiteral: true) }
    return terms.dropFirst().reduce(first) { $0 && $1 }
  }

  private static func domain(
    of type: SwiftSourceType, in program: SwiftSourceProgram, line: Int, column: Int
  ) throws -> String {
    switch type {
    case .bool:
      return "BOOLEAN"
    case .int:
      return "-3..3"
    case .string:
      return "{\"\", \"a\", \"b\"}"
    case .optional(let inner):
      let value = try domain(of: inner, in: program, line: line, column: column)
      return "((\(value)) \\cup {Null})"
    case .array(let element):
      let value = try domain(of: element, in: program, line: line, column: column)
      return "UNION {[1..n -> (\(value))] : n \\in 0..3}"
    case .set(let element):
      let value = try domain(of: element, in: program, line: line, column: column)
      return "SUBSET (\(value))"
    case .dictionary(let key, let value):
      let keyDomain = try domain(of: key, in: program, line: line, column: column)
      let valueDomain = try domain(of: value, in: program, line: line, column: column)
      return "UNION {[keys -> (\(valueDomain))] : keys \\in SUBSET (\(keyDomain))}"
    case .tuple(let elements):
      let domains = try elements.map {
        try domain(of: $0, in: program, line: line, column: column)
      }
      if domains.isEmpty { return "{<<>>}" }
      return "(" + domains.map { "(\($0))" }.joined(separator: " \\X ") + ")"
    case .named(let name):
      if let declaration = program.enums.first(where: { $0.name == name }) {
        let cases = declaration.cases.map { "\"\($0)\"" }
        return "{\(cases.joined(separator: ", "))}"
      }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        let fields = try declaration.fields.map { field -> String in
          let fieldDomain = try domain(
            of: field.type, in: program, line: field.line, column: field.column)
          return "\(field.name) : \(fieldDomain)"
        }
        return "[\(fields.joined(separator: ", "))]"
      }
      throw SwiftSourceError("unsupported type '\(name)'", line: line, column: column)
    }
  }

  private static func freshName(_ base: String, avoiding used: Set<String>) -> String {
    if !used.contains(base) { return base }
    var suffix = 2
    while used.contains("\(base)\(suffix)") { suffix += 1 }
    return "\(base)\(suffix)"
  }
}

extension SwiftSourceExpr {
  var containsCall: Bool {
    switch self {
    case .integer, .boolean, .string, .variable: return false
    case .not(let value), .negate(let value): return value.containsCall
    case .binary(_, let lhs, let rhs): return lhs.containsCall || rhs.containsCall
    case .choose(let condition, let then, let otherwise):
      return condition.containsCall || then.containsCall || otherwise.containsCall
    case .call: return true
    }
  }
}
