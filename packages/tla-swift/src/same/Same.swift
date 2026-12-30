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

private indirect enum SameValue: Equatable {
  case int(SameIntegerValue)
  case bool(Bool)
  case string(String)
  case array([SameValue])
  case record([String: SameValue])
  case tuple([SameValue])
  case dictionary([String: SameValue])
  case none
  case void
}

private struct SameTrap: Error {}

private struct SameThrown: Error {
  let value: SameValue
}

private enum SameOutcome: Equatable {
  case value(SameValue)
  case throwValue(SameValue)
  case trap
}

private indirect enum SameFunctionKind: Equatable {
  case int(SameIntegerType)
  case bool
  case string
  case enumType(String, [String])
  case array(SameFunctionKind)
  case record([String: SameFunctionKind])
  case optional(SameFunctionKind)
  case tuple([SameFunctionKind])
  case dictionary(SameFunctionKind, SameFunctionKind)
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
        let stdout =
          [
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
      return SameCommandOutput(
        stdout: "", stderr: "\(error.kind): \(error.message)\n", status: error.status)
    } catch {
      return SameCommandOutput(
        stdout: "", stderr: "TlaSwiftError: \(error)\n", status: 255)
    }
  }

  private static func describe(_ outcome: SameOutcome) -> String {
    switch outcome {
    case .value(let value): return "returns \(format(value))"
    case .throwValue(let value): return "throws \(format(value))"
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
        "it doesn't model the Swift in \(reference.path): \(error.message) at \(error.line):\(error.column)"
      )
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
          "\(subject): \(leftLabel) takes \(leftFunction.parameters.count) parameters and \(rightLabel) takes \(rightFunction.parameters.count)"
        )
      }
      let literals = integerLiterals(in: leftFunction) + integerLiterals(in: rightFunction)
      var domains: [[SameValue]] = []
      var types: [SwiftSourceType] = []
      for (index, parameter) in leftFunction.parameters.enumerated() {
        let other = rightFunction.parameters[index]
        if parameter.isInout || other.isInout {
          return .cannotTell("\(subject): it doesn't model inout parameters")
        }
        if parameter.type != other.type {
          return .cannotTell("\(subject): they take different types for \(parameter.name)")
        }
        types.append(parameter.type)
        let sameKind = try parameterKind(
          parameter.type, program: leftProgram, role: "an argument")
        domains.append(domainValues(for: sameKind, integerLiterals: literals))
      }
      let leftReturn = try returnKind(leftFunction, program: leftProgram)
      let rightReturn = try returnKind(rightFunction, program: rightProgram)
      if leftReturn != rightReturn {
        return .cannotTell("\(subject): they return different types")
      }
      var validator = SameValidator(
        leftProgram: leftProgram, rightProgram: rightProgram,
        leftFunction: leftFunction, rightFunction: rightFunction)
      try validator.validate()
      var input = [SameValue](repeating: .none, count: domains.count)
      if domains.isEmpty {
        let leftOutcome = try evaluateFunction(
          leftFunction, program: leftProgram, arguments: [])
        let rightOutcome = try evaluateFunction(
          rightFunction, program: rightProgram, arguments: [])
        if leftOutcome != rightOutcome {
          return .different(given: "", left: leftOutcome, right: rightOutcome)
        }
      } else if !domains.contains(where: \.isEmpty) {
        var indices = [Int](repeating: 0, count: domains.count)
        for position in domains.indices {
          input[position] = domains[position][0]
        }
        while true {
          let leftOutcome = try evaluateFunction(
            leftFunction, program: leftProgram, arguments: input)
          let rightOutcome = try evaluateFunction(
            rightFunction, program: rightProgram, arguments: input)
          if leftOutcome != rightOutcome {
            return .different(
              given: input.map(format).joined(separator: ", "), left: leftOutcome,
              right: rightOutcome)
          }
          var position = domains.count - 1
          while position >= 0 {
            indices[position] += 1
            if indices[position] < domains[position].count {
              input[position] = domains[position][indices[position]]
              break
            }
            indices[position] = 0
            input[position] = domains[position][0]
            position -= 1
          }
          if position < 0 { break }
        }
      }

      let isComplete = types.allSatisfy { type in
        isCompleteType(type, program: leftProgram)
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
          case .string(let text): return .string(text)
          case .none: return .none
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
          "\(subject): the solver found \(input.map(format).joined(separator: ", ")) but both functions do the same there"
        )
      case .cannotTell(let reason):
        let noDifference = "no difference was found for \(testedDescription(types: types))"
        return .cannotTell(
          "tla-swift can't tell whether \(leftLabel) and \(rightLabel) are the same: \(noDifference), but that is not every input; \(reason)"
        )
      }
    } catch let error as CannotTell {
      return .cannotTell("\(subject): \(error.message)")
    }
  }

  private static func testedDescription(types: [SwiftSourceType]) -> String {
    var parts: [String] = []
    if types.contains(where: {
      if case .int = $0 { return true }
      return false
    }) {
      parts.append("Int from -3 to 3")
    }
    if types.contains(where: {
      if case .string = $0 { return true }
      return false
    }) {
      parts.append("String in \"\", \"a\", and \"b\"")
    }
    if types.contains(where: {
      if case .bool = $0 { return true }
      return false
    }) {
      parts.append("Bool")
    }
    return parts.isEmpty ? "the inputs" : parts.joined(separator: ", ")
  }

  private static func integerLiterals(in function: SwiftSourceFunction) -> [SwiftSourceInteger] {
    var found: [SwiftSourceInteger] = []
    func expression(_ value: SwiftSourceExpr) {
      switch value {
      case .integer(let number): found.append(number)
      case .not(let inner), .negate(let inner), .awaitExpression(let inner): expression(inner)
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
      case .enumCaseValue(_, _, let arguments):
        for argument in arguments { expression(argument.value) }
      case .enumTag(let base), .enumPayload(let base, _, _):
        expression(base)
      case .update(let base, _, let value):
        expression(base)
        expression(value)
      case .mapUpdate(let base, let key, _, let value):
        expression(base)
        expression(key)
        expression(value)
      case .mapAdd(let base, let key, let value):
        expression(base)
        expression(key)
        expression(value)
      case .methodCall(let base, _, let arguments):
        expression(base)
        for argument in arguments { expression(argument.value) }
      case .closure(_, let body):
        expression(body)
      case .collectionClosure(_, let base, let initial, _, _, let body):
        expression(base)
        if let initial { expression(initial) }
        expression(body)
      case .subscriptAccess(let base, let index):
        expression(base)
        expression(index)
      case .dictionaryRead(let base, let key):
        expression(base)
        expression(key)
      case .forceUnwrap(let inner):
        expression(inner)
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
      case .arrayInsertAt(let base, let index, let value):
        expression(base)
        expression(index)
        expression(value)
      case .arrayRemoveAt(let base, let index):
        expression(base)
        expression(index)
      case .arrayConcat(let base, let value), .stringHasPrefix(let base, let value),
        .stringHasSuffix(let base, let value), .stringConcat(let base, let value),
        .intRange(let base, let value, _, _):
        expression(base)
        expression(value)
      case .stringLength(let base):
        expression(base)
      case .dictionaryKeys(let base), .dictionaryValues(let base):
        expression(base)
      case .arrayUpdate(let base, let index, let value):
        expression(base)
        expression(index)
        expression(value)
      case .dictionaryUpdate(let base, let key, let value):
        expression(base)
        expression(key)
        expression(value)
      case .setConversion(let base, _):
        expression(base)
      case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
        .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
        expression(lhs)
        expression(rhs)
      case .arraySlice(let base, let lower, let upper, _):
        expression(base)
        expression(lower)
        expression(upper)
      case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
        .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length),
        .dictionaryRemove(let base, let length):
        expression(base)
        expression(length)
      case .stringValue(let value):
        expression(value)
      case .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
        break
      }
    }
    func statements(_ list: [SwiftSourceStatement]) {
      for statement in list {
        switch statement {
        case .bind(_, _, let value, _, _), .asyncLet(_, _, let value, _, _):
          expression(value)
        case .assign(_, _, let value, _, _),
          .assignPath(_, _, _, let value, _, _),
          .assignSubscript(_, _, _, let value, _, _):
          expression(value)
        case .fieldSubscriptStatement(_, _, let index, _, let value, _, _):
          expression(index)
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
        case .caseBranch(_, let value, let then, let otherwise, _, _):
          expression(value)
          statements(then)
          statements(otherwise)
        case .guardCase(_, let value, _, _):
          expression(value)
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
        case .forEachLoop(_, let collection, let body, _, _),
          .tupleForEachLoop(_, let collection, let body, _, _):
          expression(collection)
          statements(body)
        case .forEachCollection(_, _, let body, _, _):
          statements(body)
        case .whileLoop(let condition, let body, _, _),
          .repeatWhile(let condition, let body, _, _):
          expression(condition)
          statements(body)
        case .returnVoid, .breakStatement, .continueStatement:
          break
        case .labeledStatement(_, let statement, _, _):
          statements([statement])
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

  private static func isCompleteType(
    _ type: SwiftSourceType, program: SwiftSourceProgram
  ) -> Bool {
    switch type {
    case .bool: return true
    case .int, .string: return false
    case .optional(let inner):
      return isCompleteType(inner, program: program)
    case .tuple(let elements):
      return elements.allSatisfy { isCompleteType($0, program: program) }
    case .named(let name):
      if program.enums.contains(where: { $0.name == name }) { return true }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        return declaration.fields.allSatisfy { isCompleteType($0.type, program: program) }
      }
      return false
    default:
      return false
    }
  }

  private static func parameterKind(
    _ type: SwiftSourceType, program: SwiftSourceProgram, role: String
  ) throws -> SameFunctionKind {
    switch type {
    case .int: return .int(.signed64)
    case .bool: return .bool
    case .string: return .string
    case .array(let element):
      return .array(
        try parameterKind(element, program: program, role: "an array element"))
    case .optional(let inner):
      return .optional(
        try parameterKind(inner, program: program, role: "an optional value"))
    case .tuple(let elements):
      return .tuple(
        try elements.map { try parameterKind($0, program: program, role: "a tuple element") })
    case .dictionary(let key, let value):
      return .dictionary(
        try parameterKind(key, program: program, role: "a dictionary key"),
        try parameterKind(value, program: program, role: "a dictionary value"))
    case .named(let name):
      if let integerType = sameIntegerType(for: type) { return .int(integerType) }
      if let declaration = program.enums.first(where: { $0.name == name }) {
        return .enumType(name, declaration.cases)
      }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        var fields: [String: SameFunctionKind] = [:]
        for field in declaration.fields {
          fields[field.name] = try parameterKind(
            field.type, program: program, role: "a struct field")
        }
        return .record(fields)
      }
      throw CannotTell("it doesn't model \(role) of type \(type.name) yet")
    default:
      throw CannotTell("it doesn't model \(role) of type \(type.name) yet")
    }
  }

  private static func signatureIntegerType(
    _ function: SwiftSourceFunction
  ) throws -> SameIntegerType {
    var types = Set<SameIntegerType>()
    func collect(_ type: SwiftSourceType) {
      if let integerType = sameIntegerType(for: type) { types.insert(integerType) }
      switch type {
      case .array(let element), .optional(let element): collect(element)
      case .tuple(let elements): for element in elements { collect(element) }
      case .dictionary(let key, let value):
        collect(key)
        collect(value)
      default: break
      }
    }
    for parameter in function.parameters { collect(parameter.type) }
    if let returnType = function.returnType { collect(returnType) }
    guard types.count <= 1 else {
      throw CannotTell("it doesn't model mixed integer types in one function")
    }
    return types.first ?? .signed64
  }

  private static func returnKind(
    _ function: SwiftSourceFunction, program: SwiftSourceProgram
  ) throws -> SameFunctionKind {
    guard let type = function.returnType else {
      throw CannotTell("it doesn't model a function without a return type yet")
    }
    return try parameterKind(type, program: program, role: "a return value")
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
    case .enumType(_, let cases): return cases.map { .string($0) }
    case .array(let elementKind):
      let elements = domainValues(for: elementKind, integerLiterals: integerLiterals)
      var arrays: [[SameValue]] = [[]]
      for value in elements.prefix(4) {
        arrays.append([value])
        arrays.append([value, value])
      }
      if elements.count >= 2 {
        arrays.append([elements[0], elements[1]])
      }
      if elements.count >= 4 {
        arrays.append(Array(elements.prefix(4)))
      }
      let common = elements.first ?? .int(.signed(-3))
      arrays.append([common, common, common, common])
      arrays.append([common, common, common, common, common])
      var seen = Set<String>()
      return arrays.compactMap { array in
        let key = array.map(format).joined(separator: ",")
        guard seen.insert(key).inserted else { return nil }
        return .array(array)
      }
    case .record(let fields):
      var records: [[String: SameValue]] = [[:]]
      for name in fields.keys.sorted() {
        guard let kind = fields[name] else { continue }
        let values = domainValues(for: kind, integerLiterals: integerLiterals)
        records = records.flatMap { prefix in
          values.map { value in
            var record = prefix
            record[name] = value
            return record
          }
        }
      }
      return records.map { .record($0) }
    case .optional(let inner):
      var values: [SameValue] = [.none]
      values.append(contentsOf: domainValues(for: inner, integerLiterals: integerLiterals))
      return values
    case .tuple(let elements):
      var tuples: [[SameValue]] = [[]]
      for element in elements {
        let values = domainValues(for: element, integerLiterals: integerLiterals)
        tuples = tuples.flatMap { prefix in values.map { prefix + [$0] } }
      }
      return tuples.map { .tuple($0) }
    case .dictionary(let keyKind, let valueKind):
      let keys = domainValues(for: keyKind, integerLiterals: integerLiterals)
      let values = domainValues(for: valueKind, integerLiterals: integerLiterals)
      var samples: [[String: SameValue]] = [[:]]
      if let firstKey = keys.first, let firstValue = values.first {
        samples.append([format(firstKey): firstValue])
      }
      if keys.count >= 2, values.count >= 2 {
        samples.append([format(keys[0]): values[0], format(keys[1]): values[1]])
      }
      return samples.map { .dictionary($0) }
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
      var mutableEnvironment = environment
      return .value(
        try evaluator.execute(
          function.body, environment: &mutableEnvironment, stack: [function.name]))
    } catch let thrown as SameThrown {
      return .throwValue(thrown.value)
    } catch is SameTrap {
      return .trap
    }
  }

  private static func format(_ value: SameValue) -> String {
    switch value {
    case .int(let number): return number.description
    case .bool(let flag): return flag ? "true" : "false"
    case .string(let text): return quote(text)
    case .array(let elements): return "[" + elements.map(format).joined(separator: ", ") + "]"
    case .record(let fields):
      return "("
        + fields.keys.sorted().map { "\($0): \(format(fields[$0]!))" }.joined(
          separator: ", ") + ")"
    case .tuple(let elements):
      return "(" + elements.map(format).joined(separator: ", ") + ")"
    case .dictionary(let entries):
      return "["
        + entries.keys.sorted().map { "\($0): \(format(entries[$0]!))" }.joined(
          separator: ", ") + "]"
    case .none: return "nil"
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
    if function.parameters.contains(where: \.isInout) {
      throw CannotTell("it doesn't model inout parameters")
    }
    let variables = Set(function.parameters.map(\.name))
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
      case .asyncLet:
        throw CannotTell("it doesn't model async let")
      case .assign(let name, _, let value, _, _):
        guard variables.contains(name) else {
          throw CannotTell("it doesn't model assigning to the variable \(name)")
        }
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .assignPath(let base, _, _, let value, _, _):
        guard variables.contains(base) else {
          throw CannotTell("it doesn't model assigning to the variable \(base)")
        }
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .assignSubscript(let base, let index, _, let value, _, _):
        guard variables.contains(base) else {
          throw CannotTell("it doesn't model assigning to the variable \(base)")
        }
        try validateExpression(index, variables: variables, program: program, stack: stack)
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .fieldSubscriptStatement:
        throw CannotTell("it doesn't model a subscript assignment on a field")
      case .methodStatement(_, let method, _, _, _):
        throw CannotTell("it doesn't model the method call \(method)")
      case .fieldMethodStatement:
        throw CannotTell("it doesn't model a method call on a field")
      case .throwStatement(let value, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .tryCatch(let tryBody, let catchBody, _, _):
        try validateStatements(tryBody, variables: variables, program: program, stack: stack)
        try validateStatements(catchBody, variables: variables, program: program, stack: stack)
      case .branch(let condition, let then, let otherwise, _, _):
        try validateExpression(condition, variables: variables, program: program, stack: stack)
        try validateStatements(then, variables: variables, program: program, stack: stack)
        try validateStatements(otherwise, variables: variables, program: program, stack: stack)
      case .optionalBranch(let name, let value, let then, let otherwise, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
        var inner = variables
        inner.insert(name)
        try validateStatements(then, variables: inner, program: program, stack: stack)
        try validateStatements(otherwise, variables: variables, program: program, stack: stack)
      case .caseBranch, .guardCase:
        throw CannotTell("it doesn't model enum patterns")
      case .guardCondition(let condition, _, _):
        try validateExpression(condition, variables: variables, program: program, stack: stack)
      case .guardOptionalBind(let name, let value, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
        variables.insert(name)
      case .switchStatement(let value, let cases, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
        for entry in cases {
          try validateStatements(entry.body, variables: variables, program: program, stack: stack)
        }
      case .block(let inner):
        try validateStatements(inner, variables: variables, program: program, stack: stack)
      case .forLoop(let variable, let lower, let upper, _, let body, _, _):
        try validateExpression(lower, variables: variables, program: program, stack: stack)
        try validateExpression(upper, variables: variables, program: program, stack: stack)
        var inner = variables
        inner.insert(variable)
        try validateStatements(body, variables: inner, program: program, stack: stack)
      case .forEachLoop(let variable, let collection, let body, _, _):
        try validateExpression(collection, variables: variables, program: program, stack: stack)
        var inner = variables
        inner.insert(variable)
        try validateStatements(body, variables: inner, program: program, stack: stack)
      case .forEachCollection:
        throw CannotTell("it doesn't model forEach")
      case .tupleForEachLoop:
        throw CannotTell("it doesn't model tuple forEach")
      case .whileLoop(let condition, let body, _, _),
        .repeatWhile(let condition, let body, _, _):
        try validateExpression(condition, variables: variables, program: program, stack: stack)
        try validateStatements(body, variables: variables, program: program, stack: stack)
      case .returnVoid, .breakStatement, .continueStatement:
        break
      case .labeledStatement(_, let statement, _, _):
        try validateStatements(
          [statement], variables: variables, program: program, stack: stack)
      case .returnExpression(let value, _, _):
        try validateExpression(value, variables: variables, program: program, stack: stack)
      case .call(_, let arguments, _, _):
        for argument in arguments {
          try validateExpression(
            argument.value, variables: variables, program: program, stack: stack)
        }
      }
    }
  }

  private mutating func validateExpression(
    _ expression: SwiftSourceExpr, variables: Set<String>, program: SwiftSourceProgram,
    stack: [String]
  ) throws {
    switch expression {
    case .integer, .boolean, .string, .nilLiteral:
      return
    case .closure(let parameters, let body):
      var inner = variables
      inner.formUnion(parameters)
      try validateExpression(body, variables: inner, program: program, stack: stack)
    case .collectionClosure(_, let base, let initial, _, let parameters, let body):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      if let initial {
        try validateExpression(initial, variables: variables, program: program, stack: stack)
      }
      var inner = variables
      inner.formUnion(parameters)
      try validateExpression(body, variables: inner, program: program, stack: stack)
    case .variable(let name):
      guard variables.contains(name) else {
        throw CannotTell("it doesn't model the variable \(name), which is not a parameter or local")
      }
    case .not(let value), .awaitExpression(let value):
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .negate(let value):
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .binary(let operation, let lhs, let rhs):
      if ["&+", "&-", "&*"].contains(operation) {
        throw CannotTell("it doesn't model wrapping arithmetic")
      }
      try validateExpression(lhs, variables: variables, program: program, stack: stack)
      try validateExpression(rhs, variables: variables, program: program, stack: stack)
    case .choose(let condition, let then, let otherwise):
      try validateExpression(condition, variables: variables, program: program, stack: stack)
      try validateExpression(then, variables: variables, program: program, stack: stack)
      try validateExpression(otherwise, variables: variables, program: program, stack: stack)
    case .call(let name, let arguments):
      if program.structs.contains(where: { $0.name == name }) {
        for argument in arguments {
          try validateExpression(
            argument.value, variables: variables, program: program, stack: stack)
        }
        return
      }
      guard let target = program.functions.first(where: { $0.name == name }) else {
        throw CannotTell("it doesn't model the call \(name)")
      }
      guard arguments.count == target.parameters.count else {
        throw CannotTell(
          "it doesn't model the call \(name), which takes a different number of arguments")
      }
      for argument in arguments {
        try validateExpression(
          argument.value, variables: variables, program: program, stack: stack)
      }
      try validateFunction(target, program: program, expectedReturn: true, stack: stack)
    case .member(let base, _):
      if case .variable(let typeName) = base, program.enums.contains(where: { $0.name == typeName })
      {
        return
      }
      try validateExpression(base, variables: variables, program: program, stack: stack)
    case .enumCase:
      return
    case .tuple(let elements):
      for element in elements {
        try validateExpression(element, variables: variables, program: program, stack: stack)
      }
    case .enumCaseValue:
      throw CannotTell("it doesn't model enum cases with associated values")
    case .enumTag, .enumPayload:
      throw CannotTell("it doesn't model enum payload access")
    case .record(let fields):
      for field in fields {
        try validateExpression(field.value, variables: variables, program: program, stack: stack)
      }
    case .modelValue:
      throw CannotTell("it doesn't model model values")
    case .update(let base, _, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .mapUpdate(let base, let key, _, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(key, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .mapAdd(let base, let key, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(key, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .methodCall(let base, let name, let arguments):
      let supported: Set<String> = [
        "contains", "dropFirst", "dropLast", "map", "filter", "reduce", "allSatisfy",
        "updateValue", "keys", "values",
      ]
      if supported.contains(name) {
        try validateExpression(base, variables: variables, program: program, stack: stack)
        for argument in arguments {
          try validateExpression(
            argument.value, variables: variables, program: program, stack: stack)
        }
        return
      }
      throw CannotTell("it doesn't model the method call \(name)")
    case .subscriptAccess(let base, let index):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(index, variables: variables, program: program, stack: stack)
    case .dictionaryRead(let base, let key):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(key, variables: variables, program: program, stack: stack)
    case .forceUnwrap(let inner):
      try validateExpression(inner, variables: variables, program: program, stack: stack)
    case .collectionLiteral(let elements), .arrayLiteral(let elements):
      for element in elements {
        try validateExpression(element, variables: variables, program: program, stack: stack)
      }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      for entry in entries {
        try validateExpression(entry.key, variables: variables, program: program, stack: stack)
        try validateExpression(entry.value, variables: variables, program: program, stack: stack)
      }
    case .setLiteral:
      throw CannotTell("it doesn't model set literals")
    case .collectionCount(let base, _), .collectionIsEmpty(let base, _),
      .arrayHead(let base), .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base):
      try validateExpression(base, variables: variables, program: program, stack: stack)
    case .arrayAppend(let base, let value), .arrayContains(let base, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .arrayInsertAt(let base, let index, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(index, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .arrayRemoveAt(let base, let index):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(index, variables: variables, program: program, stack: stack)
    case .arrayConcat(let base, let value), .stringHasPrefix(let base, let value),
      .stringHasSuffix(let base, let value), .stringConcat(let base, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .stringLength(let base):
      try validateExpression(base, variables: variables, program: program, stack: stack)
    case .dictionaryKeys(let base), .dictionaryValues(let base):
      try validateExpression(base, variables: variables, program: program, stack: stack)
    case .arrayUpdate(let base, let index, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(index, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .dictionaryUpdate(let base, let key, let value):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(key, variables: variables, program: program, stack: stack)
      try validateExpression(value, variables: variables, program: program, stack: stack)
    case .setInsert, .setRemove, .setContains:
      throw CannotTell("it doesn't model collection mutation")
    case .setConversion(let base, _):
      try validateExpression(base, variables: variables, program: program, stack: stack)
    case .setUnion, .setIntersection, .setSubtracting, .setSubset:
      throw CannotTell("it doesn't model set algebra")
    case .arraySlice(let base, let lower, let upper, _):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(lower, variables: variables, program: program, stack: stack)
      try validateExpression(upper, variables: variables, program: program, stack: stack)
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length),
      .dictionaryRemove(let base, let length):
      try validateExpression(base, variables: variables, program: program, stack: stack)
      try validateExpression(length, variables: variables, program: program, stack: stack)
    case .intRange:
      throw CannotTell("it doesn't model range expressions")
    case .stringValue(let value):
      try validateExpression(value, variables: variables, program: program, stack: stack)
    }
  }
}

private struct SameEvaluator {
  let program: SwiftSourceProgram
  let integerType: SameIntegerType

  func execute(
    _ statements: [SwiftSourceStatement], environment: inout [String: SameValue], stack: [String]
  ) throws -> SameValue {
    for statement in statements {
      switch statement {
      case .bind(let name, _, let value, _, _):
        environment[name] = try evaluate(value, environment: environment, stack: stack)
      case .asyncLet:
        throw CannotTell("it doesn't model async let")
      case .assign(let name, let operation, let value, _, _):
        guard let old = environment[name] else {
          throw CannotTell("it doesn't model assigning to the variable \(name)")
        }
        let new = try evaluate(value, environment: environment, stack: stack)
        environment[name] = try assign(operation, old: old, new: new)
      case .assignPath(let base, let path, let operation, let value, _, _):
        guard let oldBase = environment[base] else {
          throw CannotTell("it doesn't model assigning to the variable \(base)")
        }
        let new = try evaluate(value, environment: environment, stack: stack)
        let old = try pathValue(oldBase, path: path)
        let updated = try assign(operation, old: old, new: new)
        environment[base] = try replacingPath(oldBase, path: path, with: updated)
      case .fieldSubscriptStatement:
        throw CannotTell("it doesn't model a subscript assignment on a field")
      case .assignSubscript(let base, let index, let operation, let value, _, _):
        guard let oldBase = environment[base] else {
          throw CannotTell("it doesn't model assigning to the variable \(base)")
        }
        let new = try evaluate(value, environment: environment, stack: stack)
        switch oldBase {
        case .array(var elements):
          let position = try arrayIndex(
            try evaluate(index, environment: environment, stack: stack))
          guard elements.indices.contains(position) else { throw SameTrap() }
          elements[position] = try assign(operation, old: elements[position], new: new)
          environment[base] = .array(elements)
        case .dictionary(var entries):
          let key = try dictionaryKey(
            try evaluate(index, environment: environment, stack: stack))
          let old = entries[key] ?? .none
          entries[key] = try assign(operation, old: old, new: new)
          environment[base] = .dictionary(entries)
        default:
          throw CannotTell("it doesn't model subscript assignment on this value")
        }
      case .branch(let condition, let then, let otherwise, _, _):
        let test = try evaluate(condition, environment: environment, stack: stack)
        guard case .bool(let branch) = test else {
          throw CannotTell("it doesn't model a condition that is not a Bool")
        }
        let result = try execute(
          branch ? then : otherwise, environment: &environment, stack: stack)
        if case .void = result { continue }
        return result
      case .guardCondition(let condition, _, _):
        let test = try evaluate(condition, environment: environment, stack: stack)
        guard case .bool(let passed) = test else {
          throw CannotTell("it doesn't model a condition that is not a Bool")
        }
        if !passed { return .void }
      case .guardOptionalBind(let name, let value, _, _):
        let bound = try evaluate(value, environment: environment, stack: stack)
        guard case .none = bound else {
          environment[name] = bound
          continue
        }
        return .void
      case .optionalBranch(let name, let value, let then, let otherwise, _, _):
        let bound = try evaluate(value, environment: environment, stack: stack)
        if case .none = bound {
          let result = try execute(otherwise, environment: &environment, stack: stack)
          if case .void = result { continue }
          return result
        }
        environment[name] = bound
        let result = try execute(then, environment: &environment, stack: stack)
        if case .void = result { continue }
        return result
      case .throwStatement(let value, _, _):
        throw SameThrown(value: try evaluate(value, environment: environment, stack: stack))
      case .tryCatch(let tryBody, let catchBody, _, _):
        do {
          let result = try execute(tryBody, environment: &environment, stack: stack)
          if case .void = result { continue }
          return result
        } catch is SameThrown {
          let result = try execute(catchBody, environment: &environment, stack: stack)
          if case .void = result { continue }
          return result
        }
      case .caseBranch, .guardCase:
        throw CannotTell("it doesn't model enum patterns")
      case .switchStatement(let value, let cases, _, _):
        let subject = try evaluate(value, environment: environment, stack: stack)
        var matched = false
        for entry in cases {
          if entry.patterns.isEmpty {
            matched = true
          } else if case .string(let name) = subject,
            entry.patterns.contains(where: { $0.caseName == name && $0.bindings.isEmpty })
          {
            matched = true
          }
          if matched {
            let result = try execute(entry.body, environment: &environment, stack: stack)
            if case .void = result { break }
            return result
          }
        }
      case .block(let inner):
        let result = try execute(inner, environment: &environment, stack: stack)
        if case .void = result { continue }
        return result
      case .forEachCollection:
        throw CannotTell("it doesn't model forEach")
      case .returnVoid:
        return .void
      case .breakStatement, .continueStatement:
        throw CannotTell("it doesn't model break or continue statements")
      case .labeledStatement(_, let statement, _, _):
        return try execute([statement], environment: &environment, stack: stack)
      case .returnExpression(let value, _, _):
        return try evaluate(value, environment: environment, stack: stack)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, _, _):
        let lowerValue = try integerValue(
          try evaluate(lower, environment: environment, stack: stack))
        let upperValue = try integerValue(
          try evaluate(upper, environment: environment, stack: stack))
        let end: Int
        if inclusive {
          end = upperValue
        } else {
          if upperValue == Int.min {
            environment.removeValue(forKey: variable)
            continue
          }
          end = upperValue - 1
        }
        if lowerValue <= end {
          let (difference, overflow) = end.subtractingReportingOverflow(lowerValue)
          if overflow || difference >= 64 {
            throw CannotTell(
              "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound"
            )
          }
        }
        var value = lowerValue
        while value <= end {
          environment[variable] = .int(.signed(Int64(value)))
          let result = try execute(body, environment: &environment, stack: stack)
          if case .void = result {
            if value == end { break }
            value += 1
            continue
          }
          return result
        }
        environment.removeValue(forKey: variable)
      case .forEachLoop(let variable, let collection, let body, _, _):
        let iterable = try evaluate(collection, environment: environment, stack: stack)
        guard case .array(let elements) = iterable else {
          throw CannotTell("it doesn't model a loop over this value")
        }
        if elements.count > 64 {
          throw CannotTell(
            "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound"
          )
        }
        for element in elements {
          environment[variable] = element
          let result = try execute(body, environment: &environment, stack: stack)
          if case .void = result { continue }
          return result
        }
        environment.removeValue(forKey: variable)
      case .whileLoop(let condition, let body, _, _):
        var iterations = 0
        while true {
          let test = try evaluate(condition, environment: environment, stack: stack)
          guard case .bool(let passed) = test else {
            throw CannotTell("it doesn't model a condition that is not a Bool")
          }
          if !passed { break }
          if iterations == 64 {
            throw CannotTell(
              "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound"
            )
          }
          iterations += 1
          let result = try execute(body, environment: &environment, stack: stack)
          if case .void = result { continue }
          return result
        }
      case .repeatWhile(let condition, let body, _, _):
        var iterations = 0
        while true {
          if iterations == 64 {
            throw CannotTell(
              "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound"
            )
          }
          iterations += 1
          let result = try execute(body, environment: &environment, stack: stack)
          if case .void = result {
            let test = try evaluate(condition, environment: environment, stack: stack)
            guard case .bool(let passed) = test else {
              throw CannotTell("it doesn't model a condition that is not a Bool")
            }
            if passed { continue }
            return result
          }
          return result
        }
      case .tupleForEachLoop:
        throw CannotTell("it doesn't model tuple forEach")
      case .call(let name, let arguments, _, _):
        guard let target = program.functions.first(where: { $0.name == name }) else {
          throw CannotTell("it doesn't model the call \(name)")
        }
        var given: [String: SameValue] = [:]
        for (index, argument) in arguments.enumerated() {
          given[target.parameters[index].name] = try evaluate(
            argument.value, environment: environment, stack: stack)
        }
        var callEnvironment = given
        _ = try execute(target.body, environment: &callEnvironment, stack: stack + [name])
      case .methodStatement, .fieldMethodStatement:
        throw CannotTell("it doesn't model this statement")
      }
    }
    return .void
  }

  private func assign(_ operation: String, old: SameValue, new: SameValue) throws -> SameValue {
    if operation == "=" { return new }
    let symbol = String(operation.dropLast())
    if symbol == "+" {
      if case .string(let left) = old, case .string(let right) = new {
        return .string(left + right)
      }
    }
    if let result = try arithmetic(symbol, old, new) { return result }
    throw CannotTell("it doesn't model the assignment \(operation) on these types")
  }

  private func pathValue(_ value: SameValue, path: [String]) throws -> SameValue {
    var current = value
    for name in path {
      guard case .record(let fields) = current, let next = fields[name] else {
        throw CannotTell("it doesn't model the member access \(name)")
      }
      current = next
    }
    return current
  }

  private func replacingPath(
    _ value: SameValue, path: [String], with replacement: SameValue
  ) throws -> SameValue {
    guard let first = path.first else { return replacement }
    guard case .record(var fields) = value, let old = fields[first] else {
      throw CannotTell("it doesn't model the member access \(first)")
    }
    fields[first] = try replacingPath(old, path: Array(path.dropFirst()), with: replacement)
    return .record(fields)
  }

  private func integerValue(_ value: SameValue) throws -> Int {
    guard case .int(let number) = value else {
      throw CannotTell("it doesn't model a loop bound that is not an Int")
    }
    switch number {
    case .signed(let signed):
      guard let integer = Int(exactly: signed) else {
        throw CannotTell("it doesn't model a loop bound outside the Int range")
      }
      return integer
    case .unsigned(let unsigned):
      guard let integer = Int(exactly: unsigned) else {
        throw CannotTell("it doesn't model a loop bound outside the Int range")
      }
      return integer
    }
  }

  private func arrayIndex(_ value: SameValue) throws -> Int {
    guard case .int(let number) = value else {
      throw CannotTell("it doesn't model an array index that is not an Int")
    }
    switch number {
    case .signed(let signed):
      guard let index = Int(exactly: signed) else { throw SameTrap() }
      return index
    case .unsigned(let unsigned):
      guard let index = Int(exactly: unsigned) else { throw SameTrap() }
      return index
    }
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
    case .awaitExpression(let value):
      return try evaluate(value, environment: environment, stack: stack)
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
      if let declaration = program.structs.first(where: { $0.name == name }) {
        var fields: [String: SameValue] = [:]
        for (index, argument) in arguments.enumerated() {
          guard index < declaration.fields.count else {
            throw CannotTell("it doesn't model the call \(name) with too many arguments")
          }
          let fieldName = argument.label ?? declaration.fields[index].name
          fields[fieldName] = try evaluate(
            argument.value, environment: environment, stack: stack)
        }
        return .record(fields)
      }
      guard let target = program.functions.first(where: { $0.name == name }) else {
        throw CannotTell("it doesn't model the call \(name)")
      }
      if stack.contains(name) { throw CannotTell("it doesn't model recursion") }
      var given: [String: SameValue] = [:]
      for (index, argument) in arguments.enumerated() {
        given[target.parameters[index].name] = try evaluate(
          argument.value, environment: environment, stack: stack)
      }
      var callEnvironment = given
      return try execute(target.body, environment: &callEnvironment, stack: stack + [name])
    case .member(let base, let name):
      if case .variable(let typeName) = base,
        let declaration = program.enums.first(where: { $0.name == typeName }),
        declaration.cases.contains(name)
      {
        return .string(name)
      }
      let value = try evaluate(base, environment: environment, stack: stack)
      switch value {
      case .record(let fields):
        guard let field = fields[name] else {
          throw CannotTell("it doesn't model the member access \(name)")
        }
        return field
      case .array(let elements):
        if name == "count" { return .int(.signed(Int64(elements.count))) }
        if name == "isEmpty" { return .bool(elements.isEmpty) }
        throw CannotTell("it doesn't model the member access \(name)")
      case .dictionary(let entries):
        if name == "count" { return .int(.signed(Int64(entries.count))) }
        if name == "isEmpty" { return .bool(entries.isEmpty) }
        if name == "keys" {
          return .array(entries.keys.sorted().map { decodeDictionaryKey($0) })
        }
        if name == "values" {
          return .array(entries.keys.sorted().compactMap { entries[$0] })
        }
        throw CannotTell("it doesn't model the member access \(name)")
      case .tuple(let elements):
        if let index = Int(name), elements.indices.contains(index) { return elements[index] }
        throw CannotTell("it doesn't model the member access \(name)")
      default:
        throw CannotTell("it doesn't model the member access \(name)")
      }
    case .enumCase(_, let name):
      return .string(name)
    case .tuple(let elements):
      return .tuple(try elements.map { try evaluate($0, environment: environment, stack: stack) })
    case .enumCaseValue:
      throw CannotTell("it doesn't model enum cases with associated values")
    case .enumTag, .enumPayload:
      throw CannotTell("it doesn't model enum payload access")
    case .record(let fields):
      var values: [String: SameValue] = [:]
      for field in fields {
        values[field.name] = try evaluate(field.value, environment: environment, stack: stack)
      }
      return .record(values)
    case .nilLiteral:
      return .none
    case .modelValue:
      throw CannotTell("it doesn't model model values")
    case .update(let base, let path, let value):
      let old = try evaluate(base, environment: environment, stack: stack)
      let updated = try evaluate(value, environment: environment, stack: stack)
      if case .tuple(let elements) = old, path.count == 1, let index = Int(path[0]),
        elements.indices.contains(index)
      {
        var changed = elements
        changed[index] = updated
        return .tuple(changed)
      }
      return try replacingPath(old, path: path, with: updated)
    case .closure:
      throw CannotTell("it doesn't model using a closure as a value")
    case .collectionClosure(let operation, let base, let initial, _, let parameters, let body):
      return try evaluateCollectionClosure(
        operation, base: base, initial: initial, parameters: parameters, body: body,
        environment: environment, stack: stack)
    case .mapUpdate, .mapAdd:
      throw CannotTell("it doesn't model indexed updates")
    case .methodCall(let base, let name, let arguments):
      let receiver = try evaluate(base, environment: environment, stack: stack)
      if case .array(let elements) = receiver {
        if name == "contains" {
          guard arguments.count == 1 else {
            throw CannotTell("it doesn't model the method call contains")
          }
          if case .closure = arguments[0].value {
            var found = false
            for element in elements {
              guard
                case .bool(let result) = try evaluateClosure(
                  arguments[0].value, arguments: [element], environment: environment,
                  stack: stack)
              else { throw CannotTell("it doesn't model a closure that is not a predicate") }
              if result {
                found = true
                break
              }
            }
            return .bool(found)
          }
          let needle = try evaluate(
            arguments[0].value, environment: environment, stack: stack)
          return .bool(elements.contains(needle))
        }
        if name == "allSatisfy" {
          guard arguments.count == 1 else {
            throw CannotTell("it doesn't model the method call allSatisfy")
          }
          for element in elements {
            guard
              case .bool(let passed) = try evaluateClosure(
                arguments[0].value, arguments: [element], environment: environment,
                stack: stack)
            else { throw CannotTell("it doesn't model a closure that is not a predicate") }
            if !passed { return .bool(false) }
          }
          return .bool(true)
        }
        if name == "map" {
          guard arguments.count == 1 else {
            throw CannotTell("it doesn't model the method call map")
          }
          var mapped: [SameValue] = []
          for element in elements {
            mapped.append(
              try evaluateClosure(
                arguments[0].value, arguments: [element], environment: environment,
                stack: stack))
          }
          return .array(mapped)
        }
        if name == "filter" {
          guard arguments.count == 1 else {
            throw CannotTell("it doesn't model the method call filter")
          }
          var kept: [SameValue] = []
          for element in elements {
            guard
              case .bool(let keep) = try evaluateClosure(
                arguments[0].value, arguments: [element], environment: environment,
                stack: stack)
            else { throw CannotTell("it doesn't model a closure that is not a predicate") }
            if keep { kept.append(element) }
          }
          return .array(kept)
        }
        if name == "reduce" {
          guard arguments.count == 2 else {
            throw CannotTell("it doesn't model the method call reduce")
          }
          var total = try evaluate(arguments[0].value, environment: environment, stack: stack)
          for element in elements {
            total = try evaluateClosure(
              arguments[1].value, arguments: [total, element], environment: environment,
              stack: stack)
          }
          return total
        }
        if name == "dropFirst" {
          return .array(Array(elements.dropFirst()))
        }
        if name == "dropLast" {
          return .array(Array(elements.dropLast()))
        }
      }
      if case .string(let text) = receiver {
        if name == "hasPrefix", arguments.count == 1,
          case .string(let prefix) = try evaluate(
            arguments[0].value, environment: environment, stack: stack)
        {
          return .bool(text.hasPrefix(prefix))
        }
        if name == "hasSuffix", arguments.count == 1,
          case .string(let suffix) = try evaluate(
            arguments[0].value, environment: environment, stack: stack)
        {
          return .bool(text.hasSuffix(suffix))
        }
      }
      if case .dictionary(var entries) = receiver {
        if name == "updateValue", arguments.count == 2 {
          let newValue = try evaluate(
            arguments[0].value, environment: environment, stack: stack)
          let key = try dictionaryKey(
            try evaluate(arguments[1].value, environment: environment, stack: stack))
          let old = entries[key] ?? .none
          entries[key] = newValue
          return old
        }
        if name == "keys" {
          return .array(entries.keys.sorted().map { decodeDictionaryKey($0) })
        }
        if name == "values" {
          return .array(entries.keys.sorted().compactMap { entries[$0] })
        }
      }
      throw CannotTell("it doesn't model the method call \(name)")
    case .subscriptAccess(let base, let index):
      let receiver = try evaluate(base, environment: environment, stack: stack)
      let evaluatedIndex = try evaluate(index, environment: environment, stack: stack)
      if case .dictionary(let entries) = receiver {
        return entries[try dictionaryKey(evaluatedIndex)] ?? .none
      }
      let position = try arrayIndex(evaluatedIndex)
      guard case .array(let elements) = receiver, elements.indices.contains(position) else {
        throw SameTrap()
      }
      return elements[position]
    case .dictionaryRead(let base, let key):
      let receiver = try evaluate(base, environment: environment, stack: stack)
      let evaluatedKey = try evaluate(key, environment: environment, stack: stack)
      guard case .dictionary(let entries) = receiver else {
        throw CannotTell("it doesn't model a dictionary read on this value")
      }
      return entries[try dictionaryKey(evaluatedKey)] ?? .none
    case .forceUnwrap(let inner):
      let evaluated = try evaluate(inner, environment: environment, stack: stack)
      if case .none = evaluated { throw SameTrap() }
      return evaluated
    case .collectionLiteral(let elements), .arrayLiteral(let elements):
      return .array(try elements.map { try evaluate($0, environment: environment, stack: stack) })
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      var values: [String: SameValue] = [:]
      for entry in entries {
        let key = try dictionaryKey(
          try evaluate(entry.key, environment: environment, stack: stack))
        values[key] = try evaluate(entry.value, environment: environment, stack: stack)
      }
      return .dictionary(values)
    case .setLiteral:
      throw CannotTell("it doesn't model set literals")
    case .collectionCount(let base, _):
      let value = try evaluate(base, environment: environment, stack: stack)
      switch value {
      case .array(let elements): return .int(.signed(Int64(elements.count)))
      case .dictionary(let entries): return .int(.signed(Int64(entries.count)))
      default: throw CannotTell("it doesn't model this collection property")
      }
    case .collectionIsEmpty(let base, _):
      let value = try evaluate(base, environment: environment, stack: stack)
      switch value {
      case .array(let elements): return .bool(elements.isEmpty)
      case .dictionary(let entries): return .bool(entries.isEmpty)
      default: throw CannotTell("it doesn't model this collection property")
      }
    case .arrayAppend(let base, let value):
      guard
        case .array(let elements) = try evaluate(
          base, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model appending to this value") }
      return .array(elements + [try evaluate(value, environment: environment, stack: stack)])
    case .arrayInsertAt:
      throw CannotTell("it doesn't model array insertion")
    case .arrayRemoveAt:
      throw CannotTell("it doesn't model array removal")
    case .arrayConcat:
      throw CannotTell("it doesn't model array concatenation")
    case .intRange:
      throw CannotTell("it doesn't model range expressions")
    case .stringLength(let base):
      guard case .string(let text) = try evaluate(base, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model the length of this value") }
      return .int(.signed(Int64(text.count)))
    case .stringHasPrefix(let base, let prefix):
      guard case .string(let text) = try evaluate(base, environment: environment, stack: stack),
        case .string(let prefixText) = try evaluate(
          prefix, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model a prefix of this value") }
      return .bool(text.hasPrefix(prefixText))
    case .stringHasSuffix(let base, let suffix):
      guard case .string(let text) = try evaluate(base, environment: environment, stack: stack),
        case .string(let suffixText) = try evaluate(
          suffix, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model a suffix of this value") }
      return .bool(text.hasSuffix(suffixText))
    case .stringConcat(let lhs, let rhs):
      guard case .string(let left) = try evaluate(lhs, environment: environment, stack: stack),
        case .string(let right) = try evaluate(rhs, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model concatenating these values") }
      return .string(left + right)
    case .dictionaryKeys, .dictionaryValues:
      throw CannotTell("it doesn't model dictionary key or value views")
    case .arrayHead(let base):
      guard let first = try evaluate(base, environment: environment, stack: stack).arrayFirst
      else { throw SameTrap() }
      return first
    case .arrayLast(let base):
      guard let last = try evaluate(base, environment: environment, stack: stack).arrayLast
      else { throw SameTrap() }
      return last
    case .arrayTail(let base):
      guard
        case .array(let elements) = try evaluate(
          base, environment: environment, stack: stack), !elements.isEmpty
      else { throw SameTrap() }
      return .array(Array(elements.dropFirst()))
    case .arrayDropLast(let base):
      guard
        case .array(let elements) = try evaluate(
          base, environment: environment, stack: stack), !elements.isEmpty
      else { throw SameTrap() }
      return .array(Array(elements.dropLast()))
    case .arrayUpdate(let base, let index, let value):
      guard
        case .array(var elements) = try evaluate(
          base, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model updating this value") }
      let position = try arrayIndex(try evaluate(index, environment: environment, stack: stack))
      guard elements.indices.contains(position) else { throw SameTrap() }
      elements[position] = try evaluate(value, environment: environment, stack: stack)
      return .array(elements)
    case .arrayContains(let base, let value):
      guard
        case .array(let elements) = try evaluate(
          base, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model membership on this value") }
      return .bool(elements.contains(try evaluate(value, environment: environment, stack: stack)))
    case .dictionaryUpdate(let base, let key, let value):
      guard
        case .dictionary(var entries) = try evaluate(
          base, environment: environment, stack: stack)
      else { throw CannotTell("it doesn't model updating this value") }
      entries[try dictionaryKey(try evaluate(key, environment: environment, stack: stack))] =
        try evaluate(value, environment: environment, stack: stack)
      return .dictionary(entries)
    case .setInsert, .setRemove, .setContains:
      throw CannotTell("it doesn't model collection mutation")
    case .setConversion, .setUnion, .setIntersection,
      .setSubtracting, .setSubset, .arraySlice, .arrayPrefix, .arraySuffix,
      .arrayDropFirst, .arrayDropLastCount, .dictionaryRemove, .stringValue:
      throw CannotTell("it doesn't model Set conversion yet")
    }
  }

  private func evaluateClosure(
    _ expression: SwiftSourceExpr, arguments: [SameValue], environment: [String: SameValue],
    stack: [String]
  ) throws -> SameValue {
    guard case .closure(let parameters, let body) = expression else {
      throw CannotTell("it doesn't model this closure form")
    }
    guard parameters.count == arguments.count else {
      throw CannotTell("it doesn't model a closure with this number of parameters")
    }
    var inner = environment
    for (index, parameter) in parameters.enumerated() { inner[parameter] = arguments[index] }
    return try evaluate(body, environment: inner, stack: stack)
  }

  private func evaluateCollectionClosure(
    _ operation: SwiftSourceClosureOperation, base: SwiftSourceExpr,
    initial: SwiftSourceExpr?, parameters: [String], body: SwiftSourceExpr,
    environment: [String: SameValue], stack: [String]
  ) throws -> SameValue {
    let receiver = try evaluate(base, environment: environment, stack: stack)
    guard case .array(let elements) = receiver else {
      throw CannotTell("it doesn't model this closure operation on this value")
    }
    switch operation {
    case .map:
      var mapped: [SameValue] = []
      for element in elements {
        mapped.append(
          try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack))
      }
      return .array(mapped)
    case .filter:
      var kept: [SameValue] = []
      for element in elements {
        guard
          case .bool(let keep) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if keep { kept.append(element) }
      }
      return .array(kept)
    case .contains:
      for element in elements {
        guard
          case .bool(let found) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if found { return .bool(true) }
      }
      return .bool(false)
    case .allSatisfy:
      for element in elements {
        guard
          case .bool(let passed) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if !passed { return .bool(false) }
      }
      return .bool(true)
    case .reduce:
      var total =
        try initial.map { try evaluate($0, environment: environment, stack: stack) }
        ?? .int(.signed(0))
      for element in elements {
        total = try evaluateClosure(
          .closure(parameters: parameters, body: body), arguments: [total, element],
          environment: environment, stack: stack)
      }
      return total
    case .first:
      for element in elements {
        guard
          case .bool(let found) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if found { return element }
      }
      return .none
    case .sorted:
      throw CannotTell("it doesn't model sorted closures")
    case .count:
      var matched = 0
      for element in elements {
        guard
          case .bool(let pass) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if pass { matched += 1 }
      }
      return .int(.signed(Int64(matched)))
    case .firstIndex:
      for (index, element) in elements.enumerated() {
        guard
          case .bool(let found) = try evaluateClosure(
            .closure(parameters: parameters, body: body), arguments: [element],
            environment: environment, stack: stack)
        else { throw CannotTell("it doesn't model a closure that is not a predicate") }
        if found { return .int(.signed(Int64(index))) }
      }
      return .none
    case .min, .max:
      throw CannotTell("it doesn't model \(operation) closures")
    }
  }

  private func decodeDictionaryKey(_ text: String) -> SameValue {
    if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count >= 2 {
      return .string(String(text.dropFirst().dropLast()))
    }
    if text == "true" { return .bool(true) }
    if text == "false" { return .bool(false) }
    if text == "nil" { return .none }
    if let number = Int64(text) { return .int(.signed(number)) }
    if let number = UInt64(text) { return .int(.unsigned(number)) }
    return .string(text)
  }

  private func dictionaryKey(_ value: SameValue) throws -> String {
    switch value {
    case .int(let number): return number.description
    case .bool(let flag): return flag ? "true" : "false"
    case .string(let text): return "\"\(text)\""
    case .none: return "nil"
    default: throw CannotTell("it doesn't model this dictionary key")
    }
  }

  private func evaluateBinary(
    _ operation: String, _ lhs: SwiftSourceExpr, _ rhs: SwiftSourceExpr,
    environment: [String: SameValue], stack: [String]
  ) throws -> SameValue {
    if operation == "??" {
      let left = try evaluate(lhs, environment: environment, stack: stack)
      if case .none = left {
        return try evaluate(rhs, environment: environment, stack: stack)
      }
      return left
    }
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
      if case .none = left {
        let isEqual: Bool
        if case .none = right { isEqual = true } else { isEqual = false }
        return .bool(operation == "==" ? isEqual : !isEqual)
      }
      if case .none = right {
        return .bool(operation == "==" ? false : true)
      }
      guard sameComparableKind(left, right) else {
        throw CannotTell("it doesn't model comparing different types")
      }
      let isEqual = left == right
      return .bool(operation == "==" ? isEqual : !isEqual)
    }
    if operation == "+" {
      if case .string(let leftText) = left, case .string(let rightText) = right {
        return .string(leftText + rightText)
      }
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
    case (.int, .int), (.bool, .bool), (.string, .string), (.void, .void),
      (.array, .array), (.record, .record), (.tuple, .tuple), (.dictionary, .dictionary),
      (.none, .none):
      return true
    default: return false
    }
  }
}

extension SameValue {
  fileprivate var arrayFirst: SameValue? {
    guard case .array(let elements) = self else { return nil }
    return elements.first
  }

  fileprivate var arrayLast: SameValue? {
    guard case .array(let elements) = self else { return nil }
    return elements.last
  }
}
