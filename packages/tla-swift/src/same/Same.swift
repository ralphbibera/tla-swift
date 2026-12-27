import Foundation

public struct SameCommandOutput: Equatable {
  public let stdout: String
  public let stderr: String
  public let status: Int32
}

private struct SameReference {
  let input: String
  let path: String
  let name: String
}

private struct SameCommandError: Error {
  let kind: String
  let message: String
  let status: Int32
}

private struct CannotTell: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

private enum SameValue: Equatable {
  case int(Int32)
  case bool(Bool)
  case string(String)
  case void
}

private enum SameFunctionKind {
  case int
  case bool
  case string
}

private enum SameResult {
  case same
  case different(given: String, left: SameValue, right: SameValue)
  case cannotTell(String)
}

public enum SameCommand {
  public static func run(arguments: [String]) -> SameCommandOutput {
    do {
      guard arguments.count == 2, !arguments.contains(where: { $0.hasPrefix("-") }) else {
        throw SameCommandError(
          kind: "TlaTypeScriptError",
          message: "Usage: tla same <file>:<function> <file>:<function>",
          status: 255)
      }
      let left = try parseReference(arguments[0])
      let right = try parseReference(arguments[1])
      let hasOwnNames = left.name != right.name
      let leftLabel = hasOwnNames ? left.name : left.input
      let rightLabel = hasOwnNames ? right.name : right.input
      let result = try compare(left: left, right: right, leftLabel: leftLabel, rightLabel: rightLabel)
      switch result {
      case .same:
        return SameCommandOutput(
          stdout: "same: \(leftLabel) and \(rightLabel) do the same for every input\n",
          stderr: "", status: 0)
      case .different(let given, let leftValue, let rightValue):
        let stdout = [
          "different: \(leftLabel) and \(rightLabel) differ for (\(given))",
          "  \(leftLabel) returns \(format(leftValue))",
          "  \(rightLabel) returns \(format(rightValue))",
        ].joined(separator: "\n") + "\n"
        return SameCommandOutput(stdout: stdout, stderr: "", status: 12)
      case .cannotTell(let message):
        return SameCommandOutput(
          stdout: "", stderr: "TlaComparisonError: \(message)\n", status: 75)
      }
    } catch let error as SameCommandError {
      return SameCommandOutput(stdout: "", stderr: "\(error.kind): \(error.message)\n", status: error.status)
    } catch {
      return SameCommandOutput(
        stdout: "", stderr: "TlaTypeScriptError: \(error)\n", status: 255)
    }
  }

  private static func parseReference(_ text: String) throws -> SameReference {
    let split = text.lastIndex(of: ":")
    guard let split, split != text.startIndex, text.index(after: split) != text.endIndex else {
      throw SameCommandError(
        kind: "TlaTypeScriptError",
        message: "\(text) isn't a <file>:<function>",
        status: 255)
    }
    let pathText = String(text[..<split])
    let name = String(text[text.index(after: split)...])
    let path = URL(fileURLWithPath: pathText).standardizedFileURL.path
    return SameReference(input: text, path: path, name: name)
  }

  private static func readSource(_ path: String) throws -> String {
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
      throw SameCommandError(kind: "TlaTypeScriptError", message: "Can't read \(path)", status: 255)
    }
    return source
  }

  private static func findFunction(
    _ reference: SameReference, source: String
  ) throws -> (SwiftSourceProgram, SwiftSourceFunction) {
    let program: SwiftSourceProgram
    do {
      program = try SwiftSourceParser.parse(source)
    } catch let error as SwiftSourceError {
      throw CannotTell(
        "it doesn't model the Swift in \(reference.path): \(error.message) at \(error.line):\(error.column)")
    } catch {
      throw CannotTell("it doesn't model the Swift in \(reference.path): \(error)")
    }
    guard let function = program.functions.first(where: { $0.name == reference.name }) else {
      throw SameCommandError(
        kind: "TlaTypeScriptError",
        message: "\(reference.path) has no top-level function \(reference.name)",
        status: 255)
    }
    return (program, function)
  }

  private static func compare(
    left: SameReference, right: SameReference, leftLabel: String, rightLabel: String
  ) throws -> SameResult {
    let subject = "tla-swift can't compare \(leftLabel) and \(rightLabel)"
    do {
      let leftSource = try readSource(left.path)
      let rightSource = try readSource(right.path)
      let (leftProgram, leftFunction) = try findFunction(left, source: leftSource)
      let (rightProgram, rightFunction): (SwiftSourceProgram, SwiftSourceFunction) =
        left.path == right.path
        ? (leftProgram, try findFunctionIn(leftProgram, reference: right))
        : try findFunction(right, source: rightSource)

      if leftFunction.parameters.count != rightFunction.parameters.count {
        return .cannotTell(
          "\(subject): \(leftLabel) takes \(leftFunction.parameters.count) parameters and \(rightLabel) takes \(rightFunction.parameters.count)")
      }
      var domains: [[SameValue]] = []
      for (index, parameter) in leftFunction.parameters.enumerated() {
        let other = rightFunction.parameters[index]
        if parameter.type != other.type {
          return .cannotTell("\(subject): they take different types for \(parameter.name)")
        }
        let sameKind = try parameterKind(parameter.type, role: "an argument")
        domains.append(domainValues(for: sameKind))
      }
      let leftReturn = try returnKind(leftFunction)
      let rightReturn = try returnKind(rightFunction)
      if leftReturn != rightReturn {
        return .cannotTell("\(subject): they return different types")
      }
      var validator = SameValidator(
        leftProgram: leftProgram, rightProgram: rightProgram,
        leftFunction: leftFunction, rightFunction: rightFunction)
      try validator.validate()
      var inputs: [[SameValue]] = [[]]
      for domain in domains {
        inputs = inputs.flatMap { prefix in domain.map { prefix + [$0] } }
      }
      for input in inputs {
        let leftValue = try evaluateFunction(leftFunction, program: leftProgram, arguments: input)
        let rightValue = try evaluateFunction(
          rightFunction, program: rightProgram, arguments: input)
        if leftValue != rightValue {
          return .different(given: input.map(format).joined(separator: ", "), left: leftValue, right: rightValue)
        }
      }
      return .same
    } catch let error as CannotTell {
      return .cannotTell("\(subject): \(error.message)")
    }
  }

  private static func findFunctionIn(
    _ program: SwiftSourceProgram, reference: SameReference
  ) throws -> SwiftSourceFunction {
    guard let function = program.functions.first(where: { $0.name == reference.name }) else {
      throw SameCommandError(
        kind: "TlaTypeScriptError",
        message: "\(reference.path) has no top-level function \(reference.name)",
        status: 255)
    }
    return function
  }

  private static func parameterKind(
    _ type: SwiftSourceType, role: String
  ) throws -> SameFunctionKind {
    switch type {
    case .int: return .int
    case .bool: return .bool
    case .string: return .string
    default: throw CannotTell("it doesn't model \(role) of type \(type.name) yet")
    }
  }

  private static func returnKind(_ function: SwiftSourceFunction) throws -> SameFunctionKind {
    guard let type = function.returnType else {
      throw CannotTell("it doesn't model a function without a return type yet")
    }
    return try parameterKind(type, role: "a return value")
  }

  private static func domainValues(for kind: SameFunctionKind) -> [SameValue] {
    switch kind {
    case .int: return (-3...3).map { .int(Int32($0)) }
    case .bool: return [.bool(true), .bool(false)]
    case .string: return ["", "a", "b"].map { .string($0) }
    }
  }

  private static func evaluateFunction(
    _ function: SwiftSourceFunction, program: SwiftSourceProgram, arguments: [SameValue]
  ) throws -> SameValue {
    var environment: [String: SameValue] = [:]
    for (index, parameter) in function.parameters.enumerated() {
      environment[parameter.name] = arguments[index]
    }
    let evaluator = SameEvaluator(program: program)
    return try evaluator.execute(function.body, environment: environment, stack: [function.name])
  }

  private static func format(_ value: SameValue) -> String {
    switch value {
    case .int(let number): return String(number)
    case .bool(let flag): return flag ? "true" : "false"
    case .string(let text): return quote(text)
    case .void: return "undefined"
    }
  }

  private static func quote(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar.value {
      case 0x22: result += "\\\""
      case 0x5c: result += "\\\\"
      case 0x08: result += "\\b"
      case 0x0c: result += "\\f"
      case 0x0a: result += "\\n"
      case 0x0d: result += "\\r"
      case 0x09: result += "\\t"
      case 0x00...0x1f:
        result += String(format: "\\u%04x", scalar.value)
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }
}

private struct SameValidator {
  let leftProgram: SwiftSourceProgram
  let rightProgram: SwiftSourceProgram
  let leftFunction: SwiftSourceFunction
  let rightFunction: SwiftSourceFunction
  private var validated = Set<String>()

  init(
    leftProgram: SwiftSourceProgram, rightProgram: SwiftSourceProgram,
    leftFunction: SwiftSourceFunction, rightFunction: SwiftSourceFunction
  ) {
    self.leftProgram = leftProgram
    self.rightProgram = rightProgram
    self.leftFunction = leftFunction
    self.rightFunction = rightFunction
  }

  mutating func validate() throws {
    try validateFunction(leftFunction, program: leftProgram, expectedReturn: false, stack: [])
    try validateFunction(rightFunction, program: rightProgram, expectedReturn: false, stack: [])
  }

  private mutating func validateFunction(
    _ function: SwiftSourceFunction, program: SwiftSourceProgram, expectedReturn: Bool,
    stack: [String]
  ) throws {
    let key = "\(program.functions.count)-\(function.line)-\(function.name)"
    if validated.contains(key) { return }
    if stack.contains(function.name) {
      throw CannotTell("it doesn't model recursion")
    }
    var variables = Set(function.parameters.map(\.name))
    try validateStatements(
      function.body, variables: variables, program: program, stack: stack + [function.name])
    validated.insert(key)
  }

  private mutating func validateStatements(
    _ statements: [SwiftSourceStatement], variables: Set<String>, program: SwiftSourceProgram,
    stack: [String]
  ) throws {
    var variables = variables
    for statement in statements {
      switch statement {
      case .bind(let name, _, let value, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
        variables.insert(name)
      case .assign, .assignPath, .assignSubscript:
        throw CannotTell("it doesn't model mutation")
      case .methodStatement(_, let method, _, _, _):
        throw CannotTell("it doesn't model the method call \(method)")
      case .fieldMethodStatement:
        throw CannotTell("it doesn't model a method call on a field")
      case .throwStatement:
        throw CannotTell("it doesn't model a throw")
      case .tryCatch:
        throw CannotTell("it doesn't model try/catch")
      case .branch(let condition, let then, let otherwise, _, _):
        try validateExpression(condition, variables: variables, program: program, stack: stack)
        try validateStatements(then, variables: variables, program: program, stack: stack)
        try validateStatements(otherwise, variables: variables, program: program, stack: stack)
      case .optionalBranch:
        throw CannotTell("it doesn't model optional binding")
      case .guardCondition(let condition, _, _):
        try validateExpression(condition, variables: variables, program: program, stack: stack)
      case .guardOptionalBind:
        throw CannotTell("it doesn't model optional binding")
      case .switchStatement:
        throw CannotTell("it doesn't model switch statements")
      case .block(let inner):
        try validateStatements(inner, variables: variables, program: program, stack: stack)
      case .forLoop:
        throw CannotTell("it doesn't model for loops")
      case .returnVoid:
        break
      case .returnExpression(let value, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .call:
        throw CannotTell("it doesn't model function calls as statements")
      }
    }
  }

  private mutating func validateExpression(
    _ expression: SwiftSourceExpr, variables: Set<String>, program: SwiftSourceProgram,
    stack: [String]
  ) throws {
    switch expression {
    case .integer, .boolean, .string:
      return
    case .variable(let name):
      guard variables.contains(name) else {
        throw CannotTell("it doesn't model the variable \(name), which is not a parameter or local")
      }
    case .not(let value):
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .negate(let value):
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .binary(_, let lhs, let rhs):
      try validateExpression(lhs, variables: variables, program: program, stack: stack)
      try validateExpression(rhs, variables: variables, program: program, stack: stack)
    case .choose(let condition, let then, let otherwise):
      try validateExpression(condition, variables: variables, program: program, stack: stack)
      try validateExpression(then, variables: variables, program: program, stack: stack)
      try validateExpression(otherwise, variables: variables, program: program, stack: stack)
    case .call(let name, let arguments):
      guard let target = program.functions.first(where: { $0.name == name }) else {
        throw CannotTell("it doesn't model the call \(name)")
      }
      guard arguments.count == target.parameters.count else {
        throw CannotTell("it doesn't model the call \(name), which takes a different number of arguments")
      }
      for argument in arguments {
        try validateExpression(
          argument.value, variables: variables, program: program, stack: stack)
      }
      try validateFunction(target, program: program, expectedReturn: true, stack: stack)
    case .member(_, let name):
      throw CannotTell("it doesn't model the member access \(name)")
    case .enumCase:
      throw CannotTell("it doesn't model enum cases")
    case .tuple:
      throw CannotTell("it doesn't model tuples")
    case .record:
      throw CannotTell("it doesn't model record literals")
    case .nilLiteral:
      throw CannotTell("it doesn't model nil")
    case .modelValue:
      throw CannotTell("it doesn't model model values")
    case .update:
      throw CannotTell("it doesn't model updates")
    case .methodCall(_, let name, _):
      throw CannotTell("it doesn't model the method call \(name)")
    case .subscriptAccess:
      throw CannotTell("it doesn't model subscript access")
    case .collectionLiteral:
      throw CannotTell("it doesn't model collection literals")
    case .dictionaryLiteral:
      throw CannotTell("it doesn't model dictionary literals")
    case .arrayLiteral:
      throw CannotTell("it doesn't model array literals")
    case .setLiteral:
      throw CannotTell("it doesn't model set literals")
    case .dictionaryValueLiteral:
      throw CannotTell("it doesn't model dictionary literals")
    case .collectionCount, .collectionIsEmpty:
      throw CannotTell("it doesn't model collection properties")
    case .arrayAppend, .arrayHead, .arrayTail, .arrayLast, .arrayDropLast:
      throw CannotTell("it doesn't model array methods")
    case .arrayUpdate, .dictionaryUpdate, .setInsert, .setRemove:
      throw CannotTell("it doesn't model collection mutation")
    case .arrayContains, .setContains:
      throw CannotTell("it doesn't model collection membership")
    }
  }
}

private struct SameEvaluator {
  let program: SwiftSourceProgram

  func execute(
    _ statements: [SwiftSourceStatement], environment: [String: SameValue], stack: [String]
  ) throws -> SameValue {
    var environment = environment
    for statement in statements {
      switch statement {
      case .bind(let name, _, let value, _, _):
        environment[name] = try evaluate(value, environment: environment, stack: stack)
      case .branch(let condition, let then, let otherwise, _, _):
        let test = try evaluate(condition, environment: environment, stack: stack)
        guard case .bool(let branch) = test else {
          throw CannotTell("it doesn't model a condition that is not a Bool")
        }
        let result = try execute(branch ? then : otherwise, environment: environment, stack: stack)
        if case .void = result { continue }
        return result
      case .guardCondition(let condition, _, _):
        let test = try evaluate(condition, environment: environment, stack: stack)
        guard case .bool(let passed) = test else {
          throw CannotTell("it doesn't model a condition that is not a Bool")
        }
        if !passed { return .void }
      case .block(let inner):
        let result = try execute(inner, environment: environment, stack: stack)
        if case .void = result { continue }
        return result
      case .returnVoid:
        return .void
      case .returnExpression(let value, _, _):
        return try evaluate(value, environment: environment, stack: stack)
      case .assign, .assignPath, .assignSubscript, .methodStatement, .fieldMethodStatement,
        .optionalBranch, .guardOptionalBind, .switchStatement, .forLoop, .call,
        .throwStatement, .tryCatch:
        throw CannotTell("it doesn't model this statement")
      }
    }
    return .void
  }

  func evaluate(
    _ expression: SwiftSourceExpr, environment: [String: SameValue], stack: [String]
  ) throws -> SameValue {
    switch expression {
    case .integer(let value):
      return .int(value)
    case .boolean(let value):
      return .bool(value)
    case .string(let value):
      return .string(value)
    case .variable(let name):
      guard let value = environment[name] else {
        throw CannotTell("it doesn't model the variable \(name)")
      }
      return value
    case .not(let value):
      let evaluated = try evaluate(value, environment: environment, stack: stack)
      guard case .bool(let flag) = evaluated else {
        throw CannotTell("it doesn't model a negation that is not a Bool")
      }
      return .bool(!flag)
    case .negate(let value):
      let evaluated = try evaluate(value, environment: environment, stack: stack)
      guard case .int(let number) = evaluated else {
        throw CannotTell("it doesn't model a negation that is not an Int")
      }
      if number == Int32.min { throw CannotTell("it doesn't model an integer overflow") }
      return .int(-number)
    case .binary(let operation, let lhs, let rhs):
      return try evaluateBinary(operation, lhs, rhs, environment: environment, stack: stack)
    case .choose(let condition, let then, let otherwise):
      let evaluated = try evaluate(condition, environment: environment, stack: stack)
      guard case .bool(let flag) = evaluated else {
        throw CannotTell("it doesn't model a condition that is not a Bool")
      }
      return try evaluate(flag ? then : otherwise, environment: environment, stack: stack)
    case .call(let name, let arguments):
      guard let target = program.functions.first(where: { $0.name == name }) else {
        throw CannotTell("it doesn't model the call \(name)")
      }
      if stack.contains(name) { throw CannotTell("it doesn't model recursion") }
      var given: [String: SameValue] = [:]
      for (index, argument) in arguments.enumerated() {
        given[target.parameters[index].name] = try evaluate(
          argument.value, environment: environment, stack: stack)
      }
      return try execute(target.body, environment: given, stack: stack + [name])
    case .member(_, let name):
      throw CannotTell("it doesn't model the member access \(name)")
    case .enumCase:
      throw CannotTell("it doesn't model enum cases")
    case .tuple:
      throw CannotTell("it doesn't model tuples")
    case .record:
      throw CannotTell("it doesn't model record literals")
    case .nilLiteral:
      throw CannotTell("it doesn't model nil")
    case .modelValue:
      throw CannotTell("it doesn't model model values")
    case .update:
      throw CannotTell("it doesn't model updates")
    case .methodCall(_, let name, _):
      throw CannotTell("it doesn't model the method call \(name)")
    case .subscriptAccess:
      throw CannotTell("it doesn't model subscript access")
    case .collectionLiteral, .dictionaryLiteral, .arrayLiteral, .setLiteral,
      .dictionaryValueLiteral:
      throw CannotTell("it doesn't model collection literals")
    case .collectionCount, .collectionIsEmpty:
      throw CannotTell("it doesn't model collection properties")
    case .arrayAppend, .arrayHead, .arrayTail, .arrayLast, .arrayDropLast:
      throw CannotTell("it doesn't model array methods")
    case .arrayUpdate, .dictionaryUpdate, .setInsert, .setRemove:
      throw CannotTell("it doesn't model collection mutation")
    case .arrayContains, .setContains:
      throw CannotTell("it doesn't model collection membership")
    }
  }

  private func evaluateBinary(
    _ operation: String, _ lhs: SwiftSourceExpr, _ rhs: SwiftSourceExpr,
    environment: [String: SameValue], stack: [String]
  ) throws -> SameValue {
    if operation == "&&" || operation == "||" {
      let evaluated = try evaluate(lhs, environment: environment, stack: stack)
      guard case .bool(let left) = evaluated else {
        throw CannotTell("it doesn't model a logical operator that is not a Bool")
      }
      if operation == "&&" && !left { return .bool(false) }
      if operation == "||" && left { return .bool(true) }
      let right = try evaluate(rhs, environment: environment, stack: stack)
      guard case .bool(let rightFlag) = right else {
        throw CannotTell("it doesn't model a logical operator that is not a Bool")
      }
      return .bool(rightFlag)
    }
    let left = try evaluate(lhs, environment: environment, stack: stack)
    let right = try evaluate(rhs, environment: environment, stack: stack)
    if operation == "==" || operation == "!=" {
      guard sameComparableKind(left, right) else {
        throw CannotTell("it doesn't model comparing different types")
      }
      let isEqual = left == right
      return .bool(operation == "==" ? isEqual : !isEqual)
    }
    if let result = try arithmetic(operation, left, right) { return result }
    if let result = try comparison(operation, left, right) { return result }
    throw CannotTell("it doesn't model the operator \(operation) on these types")
  }

  private func arithmetic(
    _ operation: String, _ left: SameValue, _ right: SameValue
  ) throws -> SameValue? {
    guard case .int(let lhs) = left, case .int(let rhs) = right else { return nil }
    let result: (partialValue: Int32, overflow: Bool)
    switch operation {
    case "+": result = lhs.addingReportingOverflow(rhs)
    case "-": result = lhs.subtractingReportingOverflow(rhs)
    case "*": result = lhs.multipliedReportingOverflow(by: rhs)
    default: return nil
    }
    if result.overflow { throw CannotTell("it doesn't model an integer overflow") }
    return .int(result.partialValue)
  }

  private func comparison(
    _ operation: String, _ left: SameValue, _ right: SameValue
  ) throws -> SameValue? {
    let ordering: ComparisonResult
    switch (left, right) {
    case (.int(let lhs), .int(let rhs)):
      ordering = lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    case (.string(let lhs), .string(let rhs)):
      ordering = lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    default:
      return nil
    }
    switch operation {
    case "<": return .bool(ordering == .orderedAscending)
    case "<=": return .bool(ordering != .orderedDescending)
    case ">": return .bool(ordering == .orderedDescending)
    case ">=": return .bool(ordering != .orderedAscending)
    default: return nil
    }
  }

  private func sameComparableKind(_ left: SameValue, _ right: SameValue) -> Bool {
    switch (left, right) {
    case (.int, .int), (.bool, .bool), (.string, .string), (.void, .void): return true
    default: return false
    }
  }
}
