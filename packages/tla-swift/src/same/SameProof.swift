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
}

private struct SameProofEngine {
  let leftProgram: SwiftSourceProgram
  let rightProgram: SwiftSourceProgram
  let leftFunction: SwiftSourceFunction
  let rightFunction: SwiftSourceFunction
  let symbols: [SameSymbol]
  let sorts: [SameSort]
  let integerType: SameIntegerType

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
  }

  func compare() async throws -> SameProofResult {
    let left = try run(leftFunction, program: leftProgram)
    let right = try run(rightFunction, program: rightProgram)
    guard left.sort == right.sort else {
      throw SameProofRefusal("they return different types")
    }
    let bad = SameTerm.disjunction([
      SameTerm.negation(SameTerm.equality(left.trap, right.trap)),
      SameTerm.conjunction([
        SameTerm.negation(left.trap),
        SameTerm.negation(right.trap),
        SameTerm.negation(SameTerm.equality(left.value, right.value)),
      ]),
    ])
    switch await SameSolver.solve(bad: bad, symbols: symbols) {
    case .unsat:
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
      environment[parameter.name] = SameSymbolicValue(
        sort: sort, value: .symbol(symbols[index].name, sort), trap: .falseTerm)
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
      case .assign, .assignPath, .assignSubscript:
        throw SameProofRefusal("it doesn't model mutation in a proof yet")
      case .methodStatement, .fieldMethodStatement:
        throw SameProofRefusal("it doesn't model method calls in a proof yet")
      case .throwStatement:
        throw SameProofRefusal("it doesn't model a throw in a proof yet")
      case .tryCatch:
        throw SameProofRefusal("it doesn't model try/catch in a proof yet")
      case .switchStatement:
        throw SameProofRefusal("it doesn't model switch statements in a proof yet")
      case .forLoop:
        throw SameProofRefusal("it doesn't model loops in a proof yet")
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
    case .member(_, let name):
      throw SameProofRefusal("it doesn't model the member access \(name)")
    case .enumCase:
      throw SameProofRefusal("it doesn't model enum cases")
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
    case .methodCall(_, let name, _):
      throw SameProofRefusal("it doesn't model the method call \(name)")
    case .subscriptAccess:
      throw SameProofRefusal("it doesn't model subscript access")
    case .collectionLiteral, .dictionaryLiteral, .arrayLiteral, .setLiteral,
      .dictionaryValueLiteral:
      throw SameProofRefusal("it doesn't model collection literals")
    case .collectionCount, .collectionIsEmpty:
      throw SameProofRefusal("it doesn't model collection properties")
    case .arrayAppend, .arrayHead, .arrayTail, .arrayLast, .arrayDropLast:
      throw SameProofRefusal("it doesn't model array methods")
    case .arrayUpdate, .dictionaryUpdate, .setInsert, .setRemove:
      throw SameProofRefusal("it doesn't model collection mutation")
    case .arrayContains, .setContains:
      throw SameProofRefusal("it doesn't model collection membership")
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
