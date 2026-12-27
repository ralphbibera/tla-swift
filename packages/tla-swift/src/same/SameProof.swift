import Foundation

enum SameProofValue: Equatable {
  case int(SameIntegerValue)
  case bool(Bool)
}

enum SameProofResult {
  case same
  case different([SameProofValue])
  case cannotTell(String)
}

private struct SameProofRefusal: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

private struct SameSymbolicValue {
  let sort: SameSort
  let value: SameTerm
  let trap: SameTerm
  let recordType: String?

  init(sort: SameSort, value: SameTerm, trap: SameTerm, recordType: String? = nil) {
    self.sort = sort
    self.value = value
    self.trap = trap
    self.recordType = recordType
  }
}

private struct SameProofEngine {
  let leftProgram: SwiftSourceProgram
  let rightProgram: SwiftSourceProgram
  let leftFunction: SwiftSourceFunction
  let rightFunction: SwiftSourceFunction
  let symbols: [SameSymbol]
  let sorts: [SameSort]
  let integerType: SameIntegerType
  let inputAssumptions: SameTerm
  let hasBoundedArrayLoop: Bool

  init(
    leftProgram: SwiftSourceProgram, rightProgram: SwiftSourceProgram,
    leftFunction: SwiftSourceFunction, rightFunction: SwiftSourceFunction
  ) throws {
    self.leftProgram = leftProgram
    self.rightProgram = rightProgram
    self.leftFunction = leftFunction
    self.rightFunction = rightFunction
    var integerKinds = Set<SameIntegerType>()
    for parameter in leftFunction.parameters {
      if let kind = sameIntegerType(for: parameter.type) { integerKinds.insert(kind) }
    }
    if let returnType = leftFunction.returnType, let kind = sameIntegerType(for: returnType) {
      integerKinds.insert(kind)
    }
    guard integerKinds.count <= 1 else {
      throw SameProofRefusal("it doesn't model mixed integer types in one function")
    }
    let integerType = integerKinds.first ?? .signed64
    self.integerType = integerType
    var symbols: [SameSymbol] = []
    var sorts: [SameSort] = []
    for (index, parameter) in leftFunction.parameters.enumerated() {
      let sort: SameSort
      var symbolIntegerType: SameIntegerType?
      switch parameter.type {
      case .int:
        sort = .int
        symbolIntegerType = integerType
      case .bool:
        sort = .bool
      case .array(let element):
        if let kind = sameIntegerType(for: element) {
          sort = .array(.int)
          symbolIntegerType = kind
        } else if case .bool = element {
          sort = .array(.bool)
        } else {
          throw SameProofRefusal(
            "it doesn't model arrays of \(element.name) inputs in a proof yet")
        }
      case .named(let name) where leftProgram.structs.contains(where: { $0.name == name }):
        sort = .record
      default:
        if let kind = sameIntegerType(for: parameter.type) {
          sort = .int
          symbolIntegerType = kind
        } else {
          throw SameProofRefusal(
            "it doesn't model \(parameter.type.name) inputs in a proof yet")
        }
      }
      symbols.append(SameSymbol(name: "v\(index)", sort: sort, integerType: symbolIntegerType))
      sorts.append(sort)
    }
    self.symbols = symbols
    self.sorts = sorts
    func hasForEach(_ statements: [SwiftSourceStatement]) -> Bool {
      for statement in statements {
        switch statement {
        case .forEachLoop:
          return true
        case .branch(_, let then, let otherwise, _, _):
          if hasForEach(then) || hasForEach(otherwise) { return true }
        case .switchStatement(_, let cases, _, _):
          if cases.contains(where: { hasForEach($0.body) }) { return true }
        case .block(let inner):
          if hasForEach(inner) { return true }
        case .forLoop(_, _, _, _, let body, _, _):
          if hasForEach(body) { return true }
        case .whileLoop(_, let body, _, _):
          if hasForEach(body) { return true }
        default:
          break
        }
      }
      return false
    }
    self.hasBoundedArrayLoop = hasForEach(leftFunction.body) || hasForEach(rightFunction.body)
    var assumptions: [SameTerm] = []
    for (index, parameter) in leftFunction.parameters.enumerated() {
      let name = symbols[index].name
      switch parameter.type {
      case .array(let element):
        let length = SameTerm.raw("(select \(name) (- 1))")
        let item = SameTerm.raw("(select \(name) i)")
        let bounds: SameTerm
        if case .bool = element {
          bounds = SameTerm.disjunction([
            SameTerm.equality(item, .integer("0")),
            SameTerm.equality(item, .integer("1")),
          ])
        } else if let kind = sameIntegerType(for: element) {
          bounds = SameTerm.conjunction([
            SameTerm.atMost(.integer(kind.minimumText), item),
            SameTerm.atMost(item, .integer(kind.maximumText)),
          ])
        } else {
          bounds = .trueTerm
        }
        let valid = SameTerm.conjunction([
          SameTerm.atMost(.integer("0"), .raw("i")),
          SameTerm.less(.raw("i"), length),
        ])
        assumptions.append(
          .raw("(forall ((i Int)) (=> \(valid.smt()) \(bounds.smt())))"))
        if hasForEach(leftFunction.body) || hasForEach(rightFunction.body) {
          assumptions.append(SameTerm.atMost(length, .integer("3")))
        }
      case .named(let typeName):
        guard let declaration = leftProgram.structs.first(where: { $0.name == typeName }) else {
          continue
        }
        for (fieldIndex, field) in declaration.fields.enumerated() {
          let selected = SameTerm.raw(
            "(select \(name) \(SameTerm.integer(String(fieldIndex)).smt()))")
          if case .bool = field.type {
            assumptions.append(
              SameTerm.disjunction([
                SameTerm.equality(selected, .integer("0")),
                SameTerm.equality(selected, .integer("1")),
              ]))
          } else if let kind = sameIntegerType(for: field.type) {
            assumptions.append(
              SameTerm.conjunction([
                SameTerm.atMost(.integer(kind.minimumText), selected),
                SameTerm.atMost(selected, .integer(kind.maximumText)),
              ]))
          }
        }
      default:
        break
      }
    }
    self.inputAssumptions = SameTerm.conjunction(assumptions)
  }

  func compare() async throws -> SameProofResult {
    let left = try run(leftFunction, program: leftProgram)
    let right = try run(rightFunction, program: rightProgram)
    guard left.sort == right.sort else {
      throw SameProofRefusal("they return different types")
    }
    let difference = SameTerm.disjunction([
      SameTerm.negation(SameTerm.equality(left.trap, right.trap)),
      SameTerm.conjunction([
        SameTerm.negation(left.trap),
        SameTerm.negation(right.trap),
        SameTerm.negation(SameTerm.equality(left.value, right.value)),
      ]),
    ])
    let bad = SameTerm.conjunction([inputAssumptions, difference])
    switch await SameSolver.solve(bad: bad, symbols: symbols) {
    case .unsat:
      if hasBoundedArrayLoop {
        return .cannotTell(
          "they do the same for every array of up to 3 elements, but it found no proof for longer ones")
      }
      return .same
    case .sat(let model):
      var input: [SameProofValue] = []
      for (index, symbol) in symbols.enumerated() {
        guard let found = model[symbol.name] else {
          return .cannotTell("the solver found a difference but returned no input")
        }
        switch (sorts[index], found) {
        case (.int, .int(let value)):
          if let kind = symbols[index].integerType, !kind.isSigned,
            case .signed(let number) = value
          {
            guard let converted = UInt64(exactly: number), kind.contains(.unsigned(converted)) else {
              return .cannotTell("the solver returned an out-of-range unsigned input")
            }
            input.append(.int(.unsigned(converted)))
          } else {
            input.append(.int(value))
          }
        case (.bool, .bool(let value)): input.append(.bool(value))
        default:
          return .cannotTell("the solver found a difference but returned an invalid input")
        }
      }
      return .different(input)
    case .unknown:
      return .cannotTell("it found no proof and no input where they differ")
    case .unavailable(let reason):
      return .cannotTell(reason)
    }
  }

  private func run(
    _ function: SwiftSourceFunction, program: SwiftSourceProgram
  ) throws -> SameSymbolicValue {
    var environment: [String: SameSymbolicValue] = [:]
    for (index, parameter) in function.parameters.enumerated() {
      let sort = sorts[index]
      var recordType: String?
      if case .named(let name) = parameter.type,
        leftProgram.structs.contains(where: { $0.name == name })
      {
        recordType = name
      }
      environment[parameter.name] = SameSymbolicValue(
        sort: sort, value: .symbol(symbols[index].name, sort), trap: .falseTerm,
        recordType: recordType)
    }
    return try execute(
      function.body, environment: environment, initialTrap: .falseTerm,
      program: program, stack: [function.name])
  }

  private func overflowTrap(_ value: SameTerm) -> SameTerm {
    let minimum = SameTerm.integer(integerType.minimumText)
    let maximum = SameTerm.integer(integerType.maximumText)
    return SameTerm.disjunction([
      SameTerm.less(value, minimum),
      SameTerm.less(maximum, value),
    ])
  }

  private func execute(
    _ statements: [SwiftSourceStatement], environment: [String: SameSymbolicValue],
    initialTrap: SameTerm, program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    var environment = environment
    var traps = initialTrap
    var index = 0
    while index < statements.count {
      let statement = statements[index]
      switch statement {
      case .bind(let name, _, let expression, _, _):
        let value = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        environment[name] = value
        traps = SameTerm.disjunction([traps, value.trap])
        index += 1
      case .assign(let name, let operation, let expression, _, _):
        let assigned: SwiftSourceExpr =
          operation == "="
          ? expression
          : .binary(String(operation.dropLast()), .variable(name), expression)
        let value = try evaluate(
          assigned, environment: environment, program: program, stack: stack)
        environment[name] = value
        traps = SameTerm.disjunction([traps, value.trap])
        index += 1
      case .branch(let condition, let thenStatements, let elseStatements, _, _):
        let test = try evaluate(
          condition, environment: environment, program: program, stack: stack)
        guard test.sort == .bool else {
          throw SameProofRefusal("it doesn't model a condition that is not a Bool")
        }
        let pathTrap = SameTerm.disjunction([traps, test.trap])
        let rest = Array(statements[(index + 1)...])
        let thenValue = try execute(
          thenStatements + rest, environment: environment, initialTrap: pathTrap,
          program: program, stack: stack)
        let elseValue = try execute(
          elseStatements + rest, environment: environment, initialTrap: pathTrap,
          program: program, stack: stack)
        guard thenValue.sort == elseValue.sort else {
          throw SameProofRefusal("it doesn't model branches that return different types")
        }
        return SameSymbolicValue(
          sort: thenValue.sort,
          value: SameTerm.ite(test.value, thenValue.value, elseValue.value),
          trap: SameTerm.ite(test.value, thenValue.trap, elseValue.trap))
      case .returnExpression(let expression, _, _):
        let value = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        return SameSymbolicValue(
          sort: value.sort, value: value.value, trap: SameTerm.disjunction([traps, value.trap]))
      case .returnVoid:
        throw SameProofRefusal("it doesn't model a function that returns Void")
      case .block:
        throw SameProofRefusal("it doesn't model nested blocks in a proof yet")
      case .guardCondition, .guardOptionalBind:
        throw SameProofRefusal("it doesn't model guard statements in a proof yet")
      case .optionalBranch:
        throw SameProofRefusal("it doesn't model optional binding in a proof yet")
      case .assignPath, .assignSubscript:
        throw SameProofRefusal("it doesn't model path mutation in a proof yet")
      case .methodStatement, .fieldMethodStatement:
        throw SameProofRefusal("it doesn't model method calls in a proof yet")
      case .throwStatement:
        throw SameProofRefusal("it doesn't model a throw in a proof yet")
      case .tryCatch:
        throw SameProofRefusal("it doesn't model try/catch in a proof yet")
      case .switchStatement:
        throw SameProofRefusal("it doesn't model switch statements in a proof yet")
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line, let column):
        let lowerValue = try evaluate(
          lower, environment: environment, program: program, stack: stack)
        let upperValue = try evaluate(
          upper, environment: environment, program: program, stack: stack)
        guard lowerValue.sort == .int, upperValue.sort == .int,
          case .integer(let lowerText) = lowerValue.value,
          case .integer(let upperText) = upperValue.value,
          let low = Int(lowerText), let high = Int(upperText),
          lowerValue.trap == .falseTerm, upperValue.trap == .falseTerm
        else {
          throw SameProofRefusal(
            "it only unrolls a for loop with constant bounds up to 64 times")
        }
        let end: Int
        if inclusive {
          end = high
        } else {
          if high == Int.min { end = high; } else { end = high - 1 }
        }
        if low <= end {
          let (difference, overflow) = end.subtractingReportingOverflow(low)
          if overflow || difference >= 64 {
            throw SameProofRefusal(
              "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound")
          }
        }
        var expanded: [SwiftSourceStatement] = []
        if low <= end {
          for value in low...end {
            expanded.append(
              .bind(
                name: variable, declaredType: .int,
                value: .integer(SwiftSourceInteger(String(value))), line: line, column: column))
            expanded.append(contentsOf: body)
          }
        }
        expanded.append(contentsOf: statements[(index + 1)...])
        return try execute(
          expanded, environment: environment, initialTrap: traps, program: program, stack: stack)
      case .forEachLoop(let variable, let collection, let body, let line, let column):
        var expanded: [SwiftSourceStatement] = []
        for offset in 0..<3 {
          let condition: SwiftSourceExpr = .binary(
            ">", .collectionCount(collection, .array),
            .integer(SwiftSourceInteger(String(offset))))
          let bind = SwiftSourceStatement.bind(
            name: variable, declaredType: nil,
            value: .subscriptAccess(collection, .integer(SwiftSourceInteger(String(offset)))),
            line: line, column: column)
          expanded.append(
            .branch(
              condition: condition, then: [bind] + body, otherwise: [], line: line,
              column: column))
        }
        expanded.append(contentsOf: statements[(index + 1)...])
        return try execute(
          expanded, environment: environment, initialTrap: traps, program: program, stack: stack)
      case .whileLoop:
        throw SameProofRefusal("it doesn't unroll while loops")
      case .call:
        throw SameProofRefusal("it doesn't model function calls as statements in a proof yet")
      }
    }
    throw SameProofRefusal("it doesn't model a function that can finish without returning a value")
  }

  private func evaluate(
    _ expression: SwiftSourceExpr, environment: [String: SameSymbolicValue],
    program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    switch expression {
    case .integer(let value):
      guard let parsed = integerType.parseLiteral(value) else {
        throw SameProofRefusal(
          "it doesn't model the integer literal \(value.text) as \(integerType.displayName)")
      }
      return SameSymbolicValue(
        sort: .int, value: .integer(parsed.description), trap: .falseTerm)
    case .boolean(let value):
      return SameSymbolicValue(sort: .bool, value: .boolean(value), trap: .falseTerm)
    case .string:
      throw SameProofRefusal("it doesn't model String values in a proof yet")
    case .variable(let name):
      guard let value = environment[name] else {
        throw SameProofRefusal("it doesn't model the variable \(name)")
      }
      return value
    case .not(let value):
      let evaluated = try evaluate(
        value, environment: environment, program: program, stack: stack)
      guard evaluated.sort == .bool else {
        throw SameProofRefusal("it doesn't model a negation that is not a Bool")
      }
      return SameSymbolicValue(
        sort: .bool, value: SameTerm.negation(evaluated.value), trap: evaluated.trap)
    case .negate(let value):
      let evaluated = try evaluate(
        value, environment: environment, program: program, stack: stack)
      guard evaluated.sort == .int else {
        throw SameProofRefusal("it doesn't model a negation that is not an Int")
      }
      guard integerType.isSigned else {
        throw SameProofRefusal("it doesn't model negating an unsigned integer")
      }
      let minimum = SameTerm.integer(integerType.minimumText)
      return SameSymbolicValue(
        sort: .int,
        value: SameTerm.difference(.integer("0"), evaluated.value),
        trap: SameTerm.disjunction([
          evaluated.trap,
          SameTerm.equality(evaluated.value, minimum),
        ]))
    case .binary(let operation, let lhs, let rhs):
      return try evaluateBinary(
        operation, lhs, rhs, environment: environment, program: program, stack: stack)
    case .choose(let condition, let thenExpression, let elseExpression):
      return try evaluateChoose(
        condition, thenExpression, elseExpression, environment: environment,
        program: program, stack: stack)
    case .call(let name, let arguments):
      if let declaration = program.structs.first(where: { $0.name == name }) {
        var storage = arrayEmpty()
        var trap = SameTerm.falseTerm
        var values: [String: SameSymbolicValue] = [:]
        for (index, argument) in arguments.enumerated() {
          guard index < declaration.fields.count else {
            throw SameProofRefusal("it doesn't model the call \(name) with too many arguments")
          }
          let fieldName = argument.label ?? declaration.fields[index].name
          let value = try evaluate(
            argument.value, environment: environment, program: program, stack: stack)
          trap = SameTerm.disjunction([trap, value.trap])
          values[fieldName] = value
        }
        for (index, field) in declaration.fields.enumerated() {
          let value = values[field.name]
            ?? SameSymbolicValue(sort: .int, value: .integer("0"), trap: .falseTerm)
          storage = arrayStore(
            storage, at: .integer(String(index)), value: arrayStoredValue(value))
        }
        return SameSymbolicValue(
          sort: .record, value: storage, trap: trap, recordType: name)
      }
      guard let target = program.functions.first(where: { $0.name == name }) else {
        throw SameProofRefusal("it doesn't model the call \(name)")
      }
      if stack.contains(name) { throw SameProofRefusal("it doesn't model recursion") }
      guard arguments.count == target.parameters.count else {
        throw SameProofRefusal("it doesn't model the call \(name) with a different arity")
      }
      var argumentValues: [SameSymbolicValue] = []
      var argumentTrap = SameTerm.falseTerm
      for argument in arguments {
        let value = try evaluate(
          argument.value, environment: environment, program: program, stack: stack)
        argumentTrap = SameTerm.disjunction([argumentTrap, value.trap])
        argumentValues.append(value)
      }
      var calledEnvironment: [String: SameSymbolicValue] = [:]
      for (index, parameter) in target.parameters.enumerated() {
        let value = argumentValues[index]
        calledEnvironment[parameter.name] = SameSymbolicValue(
          sort: value.sort, value: value.value, trap: .falseTerm)
      }
      let result = try execute(
        target.body, environment: calledEnvironment, initialTrap: argumentTrap,
        program: program, stack: stack + [name])
      return result
    case .member(let base, let name):
      if case .variable(let typeName) = base,
        let declaration = program.enums.first(where: { $0.name == typeName }),
        declaration.cases.contains(name)
      {
        throw SameProofRefusal("it doesn't model enum values in a proof yet")
      }
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      if receiver.sort == .record {
        guard let typeName = receiver.recordType,
          let declaration = program.structs.first(where: { $0.name == typeName }),
          let index = declaration.fields.firstIndex(where: { $0.name == name })
        else {
          throw SameProofRefusal("it doesn't model the member access \(name)")
        }
        let field = declaration.fields[index]
        let selected = SameTerm.raw(
          "(select \(receiver.value.smt()) \(SameTerm.integer(String(index)).smt()))")
        if case .bool = field.type {
          return SameSymbolicValue(
            sort: .bool,
            value: SameTerm.equality(selected, .integer("1")),
            trap: receiver.trap)
        }
        if sameIntegerType(for: field.type) != nil {
          return SameSymbolicValue(sort: .int, value: selected, trap: receiver.trap)
        }
        throw SameProofRefusal("it doesn't model the field \(name) in a proof yet")
      }
      if case .array(let elementSort) = receiver.sort {
        if name == "count" {
          return SameSymbolicValue(
            sort: .int, value: arrayLength(receiver.value), trap: receiver.trap)
        }
        if name == "isEmpty" {
          return SameSymbolicValue(
            sort: .bool,
            value: SameTerm.equality(arrayLength(receiver.value), .integer("0")),
            trap: receiver.trap)
        }
        throw SameProofRefusal("it doesn't model the member access \(name)")
      }
      throw SameProofRefusal("it doesn't model the member access \(name)")
    case .enumCase:
      throw SameProofRefusal("it doesn't model enum values in a proof yet")
    case .tuple:
      throw SameProofRefusal("it doesn't model tuples")
    case .record:
      throw SameProofRefusal("it doesn't model record literals")
    case .nilLiteral:
      throw SameProofRefusal("it doesn't model nil")
    case .modelValue:
      throw SameProofRefusal("it doesn't model model values")
    case .update:
      throw SameProofRefusal("it doesn't model updates")
    case .methodCall(let base, let name, let arguments):
      if name == "contains", arguments.count == 1 {
        let receiver = try evaluate(
          base, environment: environment, program: program, stack: stack)
        let needle = try evaluate(
          arguments[0].value, environment: environment, program: program, stack: stack)
        return try arrayContains(receiver, needle)
      }
      throw SameProofRefusal("it doesn't model the method call \(name)")
    case .closure:
      throw SameProofRefusal("it doesn't model closures")
    case .collectionClosure:
      throw SameProofRefusal("it doesn't model closure methods")
    case .subscriptAccess(let base, let index):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let position = try evaluate(
        index, environment: environment, program: program, stack: stack)
      return try arraySubscript(receiver, position)
    case .collectionLiteral(let elements), .arrayLiteral(let elements):
      return try arrayLiteral(
        elements, environment: environment, program: program, stack: stack)
    case .dictionaryLiteral:
      throw SameProofRefusal("it doesn't model dictionary literals")
    case .setLiteral, .dictionaryValueLiteral:
      throw SameProofRefusal("it doesn't model collection literals")
    case .collectionCount(let base, _):
      return try arrayLengthValue(
        base, environment: environment, program: program, stack: stack, isEmpty: false)
    case .collectionIsEmpty(let base, _):
      return try arrayLengthValue(
        base, environment: environment, program: program, stack: stack, isEmpty: true)
    case .arrayAppend(let base, let value):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let appended = try evaluate(
        value, environment: environment, program: program, stack: stack)
      return try arrayAppend(receiver, appended)
    case .arrayHead(let base):
      return try arraySubscript(
        try evaluate(base, environment: environment, program: program, stack: stack),
        SameSymbolicValue(sort: .int, value: .integer("0"), trap: .falseTerm))
    case .arrayLast(let base):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let lastIndex = SameSymbolicValue(
        sort: .int,
        value: SameTerm.difference(arrayLength(receiver.value), .integer("1")),
        trap: receiver.trap)
      return try arraySubscript(receiver, lastIndex)
    case .arrayTail, .arrayDropLast:
      throw SameProofRefusal("it doesn't model this array method in a proof yet")
    case .arrayUpdate(let base, let index, let value):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let position = try evaluate(
        index, environment: environment, program: program, stack: stack)
      let updated = try evaluate(
        value, environment: environment, program: program, stack: stack)
      return try arrayUpdate(receiver, position, updated)
    case .arrayContains(let base, let value):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let needle = try evaluate(
        value, environment: environment, program: program, stack: stack)
      return try arrayContains(receiver, needle)
    case .dictionaryUpdate, .setInsert, .setRemove, .setContains:
      throw SameProofRefusal("it doesn't model collection mutation")
    }
  }

  private func evaluateChoose(
    _ condition: SwiftSourceExpr, _ thenExpression: SwiftSourceExpr,
    _ elseExpression: SwiftSourceExpr, environment: [String: SameSymbolicValue],
    program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    let test = try evaluate(
      condition, environment: environment, program: program, stack: stack)
    guard test.sort == .bool else {
      throw SameProofRefusal("it doesn't model a condition that is not a Bool")
    }
    let thenValue = try evaluate(
      thenExpression, environment: environment, program: program, stack: stack)
    let elseValue = try evaluate(
      elseExpression, environment: environment, program: program, stack: stack)
    guard thenValue.sort == elseValue.sort else {
      throw SameProofRefusal("it doesn't model branches that return different types")
    }
    return SameSymbolicValue(
      sort: thenValue.sort,
      value: SameTerm.ite(test.value, thenValue.value, elseValue.value),
      trap: SameTerm.disjunction([
        test.trap,
        SameTerm.ite(test.value, thenValue.trap, elseValue.trap),
      ]))
  }

  private func evaluateBinary(
    _ operation: String, _ lhs: SwiftSourceExpr, _ rhs: SwiftSourceExpr,
    environment: [String: SameSymbolicValue], program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    if operation == "&&" || operation == "||" {
      let left = try evaluate(lhs, environment: environment, program: program, stack: stack)
      guard left.sort == .bool else {
        throw SameProofRefusal("it doesn't model a logical operator that is not a Bool")
      }
      let right = try evaluate(rhs, environment: environment, program: program, stack: stack)
      guard right.sort == .bool else {
        throw SameProofRefusal("it doesn't model a logical operator that is not a Bool")
      }
      let value: SameTerm =
        operation == "&&"
        ? SameTerm.conjunction([left.value, right.value])
        : SameTerm.disjunction([left.value, right.value])
      let rightTrap =
        operation == "&&"
        ? SameTerm.conjunction([left.value, right.trap])
        : SameTerm.conjunction([SameTerm.negation(left.value), right.trap])
      return SameSymbolicValue(
        sort: .bool, value: value, trap: SameTerm.disjunction([left.trap, rightTrap]))
    }
    let left = try evaluate(lhs, environment: environment, program: program, stack: stack)
    let right = try evaluate(rhs, environment: environment, program: program, stack: stack)
    if operation == "==" || operation == "!=" {
      guard left.sort == right.sort else {
        throw SameProofRefusal("it doesn't model comparing different types")
      }
      let equality = SameTerm.equality(left.value, right.value)
      return SameSymbolicValue(
        sort: .bool,
        value: operation == "==" ? equality : SameTerm.negation(equality),
        trap: SameTerm.disjunction([left.trap, right.trap]))
    }
    if operation == "<" || operation == "<=" || operation == ">" || operation == ">=" {
      guard left.sort == .int, right.sort == .int else {
        throw SameProofRefusal("it doesn't model ordering values that are not Ints")
      }
      let comparison: SameTerm
      switch operation {
      case "<": comparison = SameTerm.less(left.value, right.value)
      case "<=": comparison = SameTerm.atMost(left.value, right.value)
      case ">": comparison = SameTerm.less(right.value, left.value)
      default: comparison = SameTerm.atMost(right.value, left.value)
      }
      return SameSymbolicValue(
        sort: .bool, value: comparison, trap: SameTerm.disjunction([left.trap, right.trap]))
    }
    if operation == "+" || operation == "-" || operation == "*" {
      guard left.sort == .int, right.sort == .int else {
        throw SameProofRefusal("it doesn't model arithmetic on values that are not Ints")
      }
      let value: SameTerm
      switch operation {
      case "+": value = SameTerm.sum(left.value, right.value)
      case "-": value = SameTerm.difference(left.value, right.value)
      default: value = SameTerm.product(left.value, right.value)
      }
      return SameSymbolicValue(
        sort: .int,
        value: value,
        trap: SameTerm.disjunction([left.trap, right.trap, overflowTrap(value)]))
    }
    if operation == "/" || operation == "%" {
      guard left.sort == .int, right.sort == .int else {
        throw SameProofRefusal("it doesn't model division on values that are not Ints")
      }
      let zero = SameTerm.integer("0")
      let isZero = SameTerm.equality(right.value, zero)
      let isMinusOneOverflow: SameTerm
      if integerType.isSigned {
        isMinusOneOverflow = SameTerm.conjunction([
          SameTerm.equality(left.value, SameTerm.integer(integerType.minimumText)),
          SameTerm.equality(right.value, SameTerm.integer("-1")),
        ])
      } else {
        isMinusOneOverflow = .falseTerm
      }
      let trap = SameTerm.disjunction([
        left.trap, right.trap, isZero, isMinusOneOverflow,
      ])
      let quotient = self.quotientTerm(left.value, right.value)
      let value: SameTerm =
        operation == "/"
        ? quotient
        : SameTerm.difference(left.value, SameTerm.product(quotient, right.value))
      return SameSymbolicValue(sort: .int, value: value, trap: trap)
    }
    throw SameProofRefusal("it doesn't model the operator \(operation) in a proof yet")
  }

  private func arrayLength(_ array: SameTerm) -> SameTerm {
    .raw("(select \(array.smt()) (- 1))")
  }

  private func arrayEmpty() -> SameTerm {
    .raw("(as const (Array Int Int)) 0")
  }

  private func arrayStore(
    _ array: SameTerm, at index: SameTerm, value: SameTerm
  ) -> SameTerm {
    .raw("(store \(array.smt()) \(index.smt()) \(value.smt()))")
  }

  private func arrayStoredValue(_ value: SameSymbolicValue) -> SameTerm {
    if value.sort == .bool {
      return SameTerm.ite(value.value, .integer("1"), .integer("0"))
    }
    return value.value
  }

  private func arrayReadValue(_ term: SameTerm, sort: SameSort) -> SameTerm {
    if sort == .bool {
      return SameTerm.equality(term, .integer("1"))
    }
    return term
  }

  private func arrayLiteral(
    _ elements: [SwiftSourceExpr], environment: [String: SameSymbolicValue],
    program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    var result = arrayEmpty()
    var elementSort: SameSort = .int
    var trap = SameTerm.falseTerm
    for (index, expression) in elements.enumerated() {
      let value = try evaluate(
        expression, environment: environment, program: program, stack: stack)
      guard value.sort == .int || value.sort == .bool else {
        throw SameProofRefusal("it doesn't model an array with non-scalar elements in a proof yet")
      }
      if index == 0 { elementSort = value.sort }
      guard value.sort == elementSort else {
        throw SameProofRefusal("it doesn't model arrays with different element types")
      }
      trap = SameTerm.disjunction([trap, value.trap])
      result = arrayStore(
        result, at: .integer(String(index)), value: arrayStoredValue(value))
    }
    result = arrayStore(
      result, at: .integer("-1"), value: .integer(String(elements.count)))
    return SameSymbolicValue(sort: .array(elementSort), value: result, trap: trap)
  }

  private func arrayLengthValue(
    _ base: SwiftSourceExpr, environment: [String: SameSymbolicValue],
    program: SwiftSourceProgram, stack: [String], isEmpty: Bool
  ) throws -> SameSymbolicValue {
    let receiver = try evaluate(
      base, environment: environment, program: program, stack: stack)
    guard case .array = receiver.sort else {
      throw SameProofRefusal("it doesn't model this collection property in a proof yet")
    }
    let length = arrayLength(receiver.value)
    if isEmpty {
      return SameSymbolicValue(
        sort: .bool,
        value: SameTerm.equality(length, .integer("0")),
        trap: receiver.trap)
    }
    return SameSymbolicValue(sort: .int, value: length, trap: receiver.trap)
  }

  private func arraySubscript(
    _ receiver: SameSymbolicValue, _ position: SameSymbolicValue
  ) throws -> SameSymbolicValue {
    guard case .array(let elementSort) = receiver.sort, position.sort == .int else {
      throw SameProofRefusal("it doesn't model subscript access on these types")
    }
    let length = arrayLength(receiver.value)
    let trap = SameTerm.disjunction([
      receiver.trap,
      position.trap,
      SameTerm.less(position.value, .integer("0")),
      SameTerm.atMost(length, position.value),
    ])
    let selected = SameTerm.raw("(select \(receiver.value.smt()) \(position.value.smt()))")
    return SameSymbolicValue(
      sort: elementSort,
      value: arrayReadValue(selected, sort: elementSort),
      trap: trap)
  }

  private func arrayAppend(
    _ receiver: SameSymbolicValue, _ appended: SameSymbolicValue
  ) throws -> SameSymbolicValue {
    guard case .array(let elementSort) = receiver.sort, appended.sort == elementSort else {
      throw SameProofRefusal("it doesn't model appending these values in a proof yet")
    }
    let length = arrayLength(receiver.value)
    let next = arrayStore(
      receiver.value, at: length, value: arrayStoredValue(appended))
    let result = arrayStore(
      next, at: .integer("-1"), value: SameTerm.sum(length, .integer("1")))
    return SameSymbolicValue(
      sort: receiver.sort,
      value: result,
      trap: SameTerm.disjunction([receiver.trap, appended.trap]))
  }

  private func arrayUpdate(
    _ receiver: SameSymbolicValue, _ position: SameSymbolicValue,
    _ value: SameSymbolicValue
  ) throws -> SameSymbolicValue {
    guard case .array(let elementSort) = receiver.sort,
      position.sort == .int, value.sort == elementSort
    else {
      throw SameProofRefusal("it doesn't model updating these values in a proof yet")
    }
    let length = arrayLength(receiver.value)
    let trap = SameTerm.disjunction([
      receiver.trap,
      position.trap,
      value.trap,
      SameTerm.less(position.value, .integer("0")),
      SameTerm.atMost(length, position.value),
    ])
    let updated = arrayStore(
      receiver.value, at: position.value, value: arrayStoredValue(value))
    return SameSymbolicValue(sort: receiver.sort, value: updated, trap: trap)
  }

  private func arrayContains(
    _ receiver: SameSymbolicValue, _ needle: SameSymbolicValue
  ) throws -> SameSymbolicValue {
    guard case .array(let elementSort) = receiver.sort, needle.sort == elementSort else {
      throw SameProofRefusal("it doesn't model membership on these types in a proof yet")
    }
    let length = arrayLength(receiver.value)
    let index = SameTerm.raw("i")
    let selected = SameTerm.raw("(select \(receiver.value.smt()) \(index.smt()))")
    let equality = SameTerm.equality(selected, arrayStoredValue(needle))
    let condition = SameTerm.conjunction([
      SameTerm.atMost(.integer("0"), index),
      SameTerm.less(index, length),
      equality,
    ])
    let body = "(exists ((i Int)) \(condition.smt()))"
    return SameSymbolicValue(
      sort: .bool,
      value: .raw(body),
      trap: SameTerm.disjunction([receiver.trap, needle.trap]))
  }
}

extension SameProofEngine {
  fileprivate func quotientTerm(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if !integerType.isSigned {
      return .raw("(div \(left.smt()) \(right.smt()))")
    }
    let zero = SameTerm.integer("0")
    let leftNegative = SameTerm.less(left, zero)
    let rightNegative = SameTerm.less(right, zero)
    let absoluteLeft = SameTerm.ite(leftNegative, SameTerm.difference(zero, left), left)
    let absoluteRight = SameTerm.ite(rightNegative, SameTerm.difference(zero, right), right)
    let magnitude = SameTerm.raw("(div \(absoluteLeft.smt()) \(absoluteRight.smt()))")
    let differentSigns = SameTerm.negation(SameTerm.equality(leftNegative, rightNegative))
    return SameTerm.ite(differentSigns, SameTerm.difference(zero, magnitude), magnitude)
  }
}

enum SameProof {
  static func compare(
    leftProgram: SwiftSourceProgram, rightProgram: SwiftSourceProgram,
    leftFunction: SwiftSourceFunction, rightFunction: SwiftSourceFunction
  ) async -> SameProofResult {
    do {
      let engine = try SameProofEngine(
        leftProgram: leftProgram, rightProgram: rightProgram,
        leftFunction: leftFunction, rightFunction: rightFunction)
      return try await engine.compare()
    } catch let refusal as SameProofRefusal {
      return .cannotTell(refusal.message)
    } catch {
      return .cannotTell("it can't build a proof: \(error)")
    }
  }
}
