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
  case int(SameIntegerValue)
  case bool(Bool)
  case string(String)
  case void
}

private struct SameTrap: Error {}

private enum SameOutcome: Equatable {
  case value(SameValue)
  case trap
}

private enum SameFunctionKind: Equatable {
  case int(SameIntegerType)
  case bool
  case string
}

private enum SameResult {
  case same
  case different(given: String, left: SameOutcome, right: SameOutcome)
  case cannotTell(String)
}

private final class SameOutputBox: @unchecked Sendable {
  var output: SameCommandOutput?
}

public enum SameCommand {
  public static func run(arguments: [String]) -> SameCommandOutput {
    let semaphore = DispatchSemaphore(value: 0)
    let box = SameOutputBox()
    Task.detached {
      box.output = await runAsync(arguments: arguments)
      semaphore.signal()
    }
    semaphore.wait()
    return box.output!
  }

  private static func runAsync(arguments: [String]) async -> SameCommandOutput {
    do {
      guard arguments.count == 2, !arguments.contains(where: { $0.hasPrefix("-") }) else {
        throw SameCommandError(
          kind: "TlaSwiftError",
          message: "Usage: tla same <file>:<function> <file>:<function>",
          status: 255)
      }
      let left = try parseReference(arguments[0])
      let right = try parseReference(arguments[1])
      let hasOwnNames = left.name != right.name
      let leftLabel = hasOwnNames ? left.name : left.input
      let rightLabel = hasOwnNames ? right.name : right.input
      let result = try await compare(
        left: left, right: right, leftLabel: leftLabel, rightLabel: rightLabel)
      switch result {
      case .same:
        return SameCommandOutput(
          stdout: "same: \(leftLabel) and \(rightLabel) do the same for every input\n",
          stderr: "", status: 0)
      case .different(let given, let leftOutcome, let rightOutcome):
        let stdout = [
          "different: \(leftLabel) and \(rightLabel) differ for (\(given))",
          "  \(leftLabel) \(describe(leftOutcome))",
          "  \(rightLabel) \(describe(rightOutcome))",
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
        stdout: "", stderr: "TlaSwiftError: \(error)\n", status: 255)
    }
  }

  private static func describe(_ outcome: SameOutcome) -> String {
    switch outcome {
    case .value(let value): return "returns \(format(value))"
    case .trap: return "traps"
    }
  }

  private static func parseReference(_ text: String) throws -> SameReference {
    let split = text.lastIndex(of: ":")
    guard let split, split != text.startIndex, text.index(after: split) != text.endIndex else {
      throw SameCommandError(
        kind: "TlaSwiftError",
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
      throw SameCommandError(kind: "TlaSwiftError", message: "Can't read \(path)", status: 255)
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
        kind: "TlaSwiftError",
        message: "\(reference.path) has no top-level function \(reference.name)",
        status: 255)
    }
    return (program, function)
  }

  private static func compare(
    left: SameReference, right: SameReference, leftLabel: String, rightLabel: String
  ) async throws -> SameResult {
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
      let literals = integerLiterals(in: leftFunction) + integerLiterals(in: rightFunction)
      var domains: [[SameValue]] = []
      var types: [SwiftSourceType] = []
      for (index, parameter) in leftFunction.parameters.enumerated() {
        let other = rightFunction.parameters[index]
        if parameter.type != other.type {
          return .cannotTell("\(subject): they take different types for \(parameter.name)")
        }
        types.append(parameter.type)
        let sameKind = try parameterKind(parameter.type, role: "an argument")
        domains.append(domainValues(for: sameKind, integerLiterals: literals))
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
        let leftOutcome = try evaluateFunction(
          leftFunction, program: leftProgram, arguments: input)
        let rightOutcome = try evaluateFunction(
          rightFunction, program: rightProgram, arguments: input)
        if leftOutcome != rightOutcome {
          return .different(
            given: input.map(format).joined(separator: ", "), left: leftOutcome,
            right: rightOutcome)
        }
      }

      let isComplete = types.allSatisfy { type in
        if case .bool = type { return true }
        return false
      }
      if isComplete { return .same }

      let proof = await SameProof.compare(
        leftProgram: leftProgram, rightProgram: rightProgram,
        leftFunction: leftFunction, rightFunction: rightFunction)
      switch proof {
      case .same:
        return .same
      case .different(let values):
        let input = values.map { value -> SameValue in
          switch value {
          case .int(let number): return .int(number)
          case .bool(let flag): return .bool(flag)
          }
        }
        let leftOutcome = try evaluateFunction(
          leftFunction, program: leftProgram, arguments: input)
        let rightOutcome = try evaluateFunction(
          rightFunction, program: rightProgram, arguments: input)
        if leftOutcome != rightOutcome {
          return .different(
            given: input.map(format).joined(separator: ", "), left: leftOutcome,
            right: rightOutcome)
        }
        return .cannotTell(
          "\(subject): the solver found \(input.map(format).joined(separator: ", ")) but both functions do the same there")
      case .cannotTell(let reason):
        let noDifference = "no difference was found for \(testedDescription(types: types))"
        return .cannotTell(
          "tla-swift can't tell whether \(leftLabel) and \(rightLabel) are the same: \(noDifference), but that is not every input; \(reason)")
      }
    } catch let error as CannotTell {
      return .cannotTell("\(subject): \(error.message)")
    }
  }

  private static func testedDescription(types: [SwiftSourceType]) -> String {
    var parts: [String] = []
    if types.contains(where: { if case .int = $0 { return true }; return false }) {
      parts.append("Int from -3 to 3")
    }
    if types.contains(where: { if case .string = $0 { return true }; return false }) {
      parts.append("String in \"\", \"a\", and \"b\"")
    }
    if types.contains(where: { if case .bool = $0 { return true }; return false }) {
      parts.append("Bool")
    }
    return parts.isEmpty ? "the inputs" : parts.joined(separator: ", ")
  }

  private static func integerLiterals(in function: SwiftSourceFunction) -> [SwiftSourceInteger] {
    var found: [SwiftSourceInteger] = []
    func expression(_ value: SwiftSourceExpr) {
      switch value {
      case .integer(let number): found.append(number)
      case .not(let inner), .negate(let inner): expression(inner)
      case .binary(_, let lhs, let rhs):
        expression(lhs)
        expression(rhs)
      case .choose(let condition, let then, let otherwise):
        expression(condition)
        expression(then)
        expression(otherwise)
      case .call(_, let arguments):
        for argument in arguments { expression(argument.value) }
      case .member(let base, _): expression(base)
      case .update(let base, _, let value):
        expression(base)
        expression(value)
      case .methodCall(let base, _, let arguments):
        expression(base)
        for argument in arguments { expression(argument.value) }
      case .subscriptAccess(let base, let index):
        expression(base)
        expression(index)
      case .collectionLiteral(let elements), .arrayLiteral(let elements), .setLiteral(let elements):
        for element in elements { expression(element) }
      case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
        for entry in entries {
          expression(entry.key)
          expression(entry.value)
        }
      case .tuple(let elements):
        for element in elements { expression(element) }
      case .record(let fields):
        for field in fields { expression(field.value) }
      case .collectionCount(let base, _), .collectionIsEmpty(let base, _), .arrayHead(let base),
        .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base):
        expression(base)
      case .arrayAppend(let base, let value), .setInsert(let base, let value),
        .setRemove(let base, let value), .arrayContains(let base, let value),
        .setContains(let base, let value):
        expression(base)
        expression(value)
      case .arrayUpdate(let base, let index, let value):
        expression(base)
        expression(index)
        expression(value)
      case .dictionaryUpdate(let base, let key, let value):
        expression(base)
        expression(key)
        expression(value)
      case .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
        break
      }
    }
    func statements(_ list: [SwiftSourceStatement]) {
      for statement in list {
        switch statement {
        case .bind(_, _, let value, _, _):
          expression(value)
        case .assign(_, _, let value, _, _),
          .assignPath(_, _, _, let value, _, _),
          .assignSubscript(_, _, _, let value, _, _):
          expression(value)
        case .methodStatement(_, _, let arguments, _, _):
          for argument in arguments { expression(argument.value) }
        case .fieldMethodStatement(_, _, _, let arguments, _, _):
          for argument in arguments { expression(argument.value) }
        case .throwStatement(let value, _, _):
          expression(value)
        case .tryCatch(let tryBody, let catchBody, _, _):
          statements(tryBody)
          statements(catchBody)
        case .branch(let condition, let then, let otherwise, _, _):
          expression(condition)
          statements(then)
          statements(otherwise)
        case .optionalBranch(_, let value, let then, let otherwise, _, _):
          expression(value)
          statements(then)
          statements(otherwise)
        case .guardCondition(let condition, _, _):
          expression(condition)
        case .guardOptionalBind(_, let value, _, _):
          expression(value)
        case .switchStatement(let value, let cases, _, _):
          expression(value)
          for branch in cases { statements(branch.body) }
        case .block(let inner):
          statements(inner)
        case .forLoop(_, let lower, let upper, _, let body, _, _):
          expression(lower)
          expression(upper)
          statements(body)
        case .returnVoid:
          break
        case .returnExpression(let value, _, _):
          expression(value)
        case .call(_, let arguments, _, _):
          for argument in arguments { expression(argument.value) }
        }
      }
    }
    statements(function.body)
    return found
  }

  private static func findFunctionIn(
    _ program: SwiftSourceProgram, reference: SameReference
  ) throws -> SwiftSourceFunction {
    guard let function = program.functions.first(where: { $0.name == reference.name }) else {
      throw SameCommandError(
        kind: "TlaSwiftError",
        message: "\(reference.path) has no top-level function \(reference.name)",
        status: 255)
    }
    return function
  }

  private static func parameterKind(
    _ type: SwiftSourceType, role: String
  ) throws -> SameFunctionKind {
    switch type {
    case .int: return .int(.signed64)
    case .bool: return .bool
    case .string: return .string
    default:
      if let integerType = sameIntegerType(for: type) { return .int(integerType) }
      throw CannotTell("it doesn't model \(role) of type \(type.name) yet")
    }
  }

  private static func signatureIntegerType(
    _ function: SwiftSourceFunction
  ) throws -> SameIntegerType {
    var types = Set<SameIntegerType>()
    for parameter in function.parameters {
      if let integerType = sameIntegerType(for: parameter.type) { types.insert(integerType) }
    }
    if let returnType = function.returnType, let integerType = sameIntegerType(for: returnType) {
      types.insert(integerType)
    }
    guard types.count <= 1 else {
      throw CannotTell("it doesn't model mixed integer types in one function")
    }
    return types.first ?? .signed64
  }

  private static func returnKind(_ function: SwiftSourceFunction) throws -> SameFunctionKind {
    guard let type = function.returnType else {
      throw CannotTell("it doesn't model a function without a return type yet")
    }
    return try parameterKind(type, role: "a return value")
  }

  private static func domainValues(
    for kind: SameFunctionKind, integerLiterals: [SwiftSourceInteger]
  ) -> [SameValue] {
    switch kind {
    case .int(let integerType):
      var values = integerType.baseSample
      var seen = Set(values)
      var extras = Set(integerType.endpoints)
      for literal in integerLiterals {
        guard let parsed = integerType.parseLiteral(literal) else { continue }
        extras.insert(parsed)
        switch parsed {
        case .signed(let number):
          if let lower = integerType.parseLiteral(
            SwiftSourceInteger(String(number == Int64.min ? Int64.min : number - 1)))
          {
            extras.insert(lower)
          }
          if number != Int64.max,
            let upper = integerType.parseLiteral(SwiftSourceInteger(String(number + 1)))
          {
            extras.insert(upper)
          }
        case .unsigned(let number):
          if number > 0,
            let lower = integerType.parseLiteral(SwiftSourceInteger(String(number - 1)))
          {
            extras.insert(lower)
          }
          if let maximum = integerType.unsignedMaximum, number < maximum,
            let upper = integerType.parseLiteral(SwiftSourceInteger(String(number + 1)))
          {
            extras.insert(upper)
          }
        }
      }
      let sortedExtras = extras.sorted {
        switch ($0, $1) {
        case (.signed(let a), .signed(let b)): return a < b
        case (.unsigned(let a), .unsigned(let b)): return a < b
        default: return false
        }
      }
      for value in sortedExtras where seen.insert(value).inserted {
        values.append(value)
      }
      return values.map { .int($0) }
    case .bool: return [.bool(true), .bool(false)]
    case .string: return ["", "a", "b"].map { .string($0) }
    }
  }

  private static func evaluateFunction(
    _ function: SwiftSourceFunction, program: SwiftSourceProgram, arguments: [SameValue]
  ) throws -> SameOutcome {
    var environment: [String: SameValue] = [:]
    for (index, parameter) in function.parameters.enumerated() {
      environment[parameter.name] = arguments[index]
    }
    let evaluator = SameEvaluator(
      program: program, integerType: try signatureIntegerType(function))
    do {
      return .value(
        try evaluator.execute(function.body, environment: environment, stack: [function.name]))
    } catch is SameTrap {
      return .trap
    }
  }

  private static func format(_ value: SameValue) -> String {
    switch value {
    case .int(let number): return number.description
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
  let integerType: SameIntegerType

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
      guard let parsed = integerType.parseLiteral(value) else {
        throw CannotTell(
          "it doesn't model the integer literal \(value.text) as \(integerType.displayName)")
      }
      return .int(parsed)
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
      guard let negated = integerType.negated(number) else {
        if integerType.isSigned { throw SameTrap() }
        throw CannotTell("it doesn't model negating an unsigned integer")
      }
      return .int(negated)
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

  private func checked(_ value: SameIntegerValue) throws -> SameIntegerValue {
    guard integerType.contains(value) else { throw SameTrap() }
    return value
  }

  private func arithmetic(
    _ operation: String, _ left: SameValue, _ right: SameValue
  ) throws -> SameValue? {
    guard case .int(let lhs) = left, case .int(let rhs) = right else { return nil }
    if integerType.isSigned {
      guard case .signed(let a) = lhs, case .signed(let b) = rhs else { return nil }
      let signedBounds = integerType.signedBounds
      switch operation {
      case "+":
        let result = a.addingReportingOverflow(b)
        if result.overflow { throw SameTrap() }
        return .int(try checked(.signed(result.partialValue)))
      case "-":
        let result = a.subtractingReportingOverflow(b)
        if result.overflow { throw SameTrap() }
        return .int(try checked(.signed(result.partialValue)))
      case "*":
        let result = a.multipliedReportingOverflow(by: b)
        if result.overflow { throw SameTrap() }
        return .int(try checked(.signed(result.partialValue)))
      case "/", "%":
        guard b != 0 else { throw SameTrap() }
        if let signedBounds, a == signedBounds.min && b == -1 { throw SameTrap() }
        let value = operation == "/" ? a / b : a % b
        return .int(try checked(.signed(value)))
      default:
        return nil
      }
    }
    guard case .unsigned(let a) = lhs, case .unsigned(let b) = rhs else { return nil }
    switch operation {
    case "+":
      let result = a.addingReportingOverflow(b)
      if result.overflow { throw SameTrap() }
      return .int(try checked(.unsigned(result.partialValue)))
    case "-":
      let result = a.subtractingReportingOverflow(b)
      if result.overflow { throw SameTrap() }
      return .int(try checked(.unsigned(result.partialValue)))
    case "*":
      let result = a.multipliedReportingOverflow(by: b)
      if result.overflow { throw SameTrap() }
      return .int(try checked(.unsigned(result.partialValue)))
    case "/", "%":
      guard b != 0 else { throw SameTrap() }
      return .int(try checked(.unsigned(operation == "/" ? a / b : a % b)))
    default:
      return nil
    }
  }

  private func comparison(
    _ operation: String, _ left: SameValue, _ right: SameValue
  ) throws -> SameValue? {
    let ordering: ComparisonResult
    switch (left, right) {
    case (.int(.signed(let lhs)), .int(.signed(let rhs))):
      ordering = lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    case (.int(.unsigned(let lhs)), .int(.unsigned(let rhs))):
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
