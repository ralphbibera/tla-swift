import Foundation

enum SameProofValue: Equatable {
  case int(SameIntegerValue)
  case bool(Bool)
  case string(String)
  case none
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
  let throwCondition: SameTerm
  let throwValue: SameTerm?
  let throwSort: SameSort?

  init(
    sort: SameSort, value: SameTerm, trap: SameTerm, recordType: String? = nil,
    throwCondition: SameTerm = .falseTerm, throwValue: SameTerm? = nil,
    throwSort: SameSort? = nil
  ) {
    self.sort = sort
    self.value = value
    self.trap = trap
    self.recordType = recordType
    self.throwCondition = throwCondition
    self.throwValue = throwValue
    self.throwSort = throwSort
  }
}

private final class ArrayLoopFlag {
  var isBounded = false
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
  let arrayLoopFlag = ArrayLoopFlag()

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
      case .string:
        sort = .string
      case .optional(let inner):
        if case .bool = inner {
          sort = .optional(.bool)
        } else if let kind = sameIntegerType(for: inner) {
          sort = .optional(.int)
          symbolIntegerType = kind
        } else {
          throw SameProofRefusal(
            "it doesn't model \(inner.name)? inputs in a proof yet")
        }
      case .tuple(let elements):
        var elementSorts: [SameSort] = []
        for element in elements {
          if case .bool = element {
            elementSorts.append(.bool)
          } else if let kind = sameIntegerType(for: element) {
            elementSorts.append(.int)
            if symbolIntegerType == nil { symbolIntegerType = kind }
          } else {
            throw SameProofRefusal("it doesn't model this tuple in a proof yet")
          }
        }
        sort = .tuple(elementSorts)
      case .dictionary(let keyType, let valueType):
        let keySort: SameSort
        if case .bool = keyType {
          keySort = .bool
        } else if case .string = keyType {
          keySort = .string
        } else if sameIntegerType(for: keyType) != nil {
          keySort = .int
        } else {
          throw SameProofRefusal("it doesn't model dictionaries with these keys in a proof yet")
        }
        let valueSort: SameSort
        if case .bool = valueType {
          valueSort = .bool
        } else if sameIntegerType(for: valueType) != nil {
          valueSort = .int
          if symbolIntegerType == nil { symbolIntegerType = sameIntegerType(for: valueType) }
        } else {
          throw SameProofRefusal("it doesn't model dictionaries with these values in a proof yet")
        }
        sort = .dictionary(keySort, valueSort)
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
        case .forLoop(_, _, _, _, let body, _, _),
          .tupleForEachLoop(_, _, let body, _, _):
          if hasForEach(body) { return true }
        case .whileLoop(_, let body, _, _), .repeatWhile(_, let body, _, _):
          if hasForEach(body) { return true }
        default:
          break
        }
      }
      return false
    }
    var assumptions: [SameTerm] = []
    for (index, parameter) in leftFunction.parameters.enumerated() {
      let name = symbols[index].name
      switch parameter.type {
      case .optional(let inner):
        let value = SameTerm.symbol(name, .int)
        if case .bool = inner {
          assumptions.append(
            SameTerm.disjunction([
              SameTerm.equality(value, .integer("2")),
              SameTerm.equality(value, .integer("0")),
              SameTerm.equality(value, .integer("1")),
            ]))
        } else if let kind = sameIntegerType(for: inner) {
          let sentinel: SameTerm =
            !integerType.isSigned
            ? .integer("-1")
            : .integer(String((UInt64(integerType.maximumText) ?? 0) + 1))
          assumptions.append(
            SameTerm.disjunction([
              SameTerm.equality(value, sentinel),
              SameTerm.conjunction([
                SameTerm.atMost(.integer(kind.minimumText), value),
                SameTerm.atMost(value, .integer(kind.maximumText)),
              ]),
            ]))
        }
      case .tuple(let elements):
        for (offset, element) in elements.enumerated() {
          let selected = SameTerm.raw(
            "(select \(name) \(SameTerm.integer(String(offset)).smt()))")
          if case .bool = element {
            assumptions.append(
              SameTerm.disjunction([
                SameTerm.equality(selected, .integer("0")),
                SameTerm.equality(selected, .integer("1")),
              ]))
          } else if let kind = sameIntegerType(for: element) {
            assumptions.append(
              SameTerm.conjunction([
                SameTerm.atMost(.integer(kind.minimumText), selected),
                SameTerm.atMost(selected, .integer(kind.maximumText)),
              ]))
          }
        }
      case .dictionary(let keyType, let valueType):
        let keySort: SameSort
        if case .bool = keyType {
          keySort = .bool
        } else if case .string = keyType {
          keySort = .string
        } else {
          keySort = .int
        }
        let valueSort: SameSort
        if case .bool = valueType {
          valueSort = .bool
        } else {
          valueSort = .int
        }
        let dictionary = SameTerm.symbol(name, .dictionary(keySort, valueSort))
        let keyName = keySort == .string ? "k String" : "k Int"
        let keyVariable: SameTerm = .raw("k")
        let selected = SameTerm.raw("(select \(dictionary.smt()) \(keyVariable.smt()))")
        let sentinel: SameTerm
        if valueSort == .bool {
          sentinel = .integer("2")
        } else {
          sentinel =
            !integerType.isSigned
            ? .integer("-1")
            : .integer(String((UInt64(integerType.maximumText) ?? 0) + 1))
        }
        let isValid: SameTerm
        if valueSort == .bool {
          isValid = SameTerm.disjunction([
            SameTerm.equality(selected, sentinel),
            SameTerm.equality(selected, .integer("0")),
            SameTerm.equality(selected, .integer("1")),
          ])
        } else if let kind = sameIntegerType(for: valueType) {
          isValid = SameTerm.disjunction([
            SameTerm.equality(selected, sentinel),
            SameTerm.conjunction([
              SameTerm.atMost(.integer(kind.minimumText), selected),
              SameTerm.atMost(selected, .integer(kind.maximumText)),
            ]),
          ])
        } else {
          isValid = .trueTerm
        }
        assumptions.append(
          .raw("(forall ((\(keyName))) \(isValid.smt()))"))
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
    let bothAlive = SameTerm.conjunction([
      SameTerm.negation(left.trap),
      SameTerm.negation(right.trap),
    ])
    let leftThrows = left.throwCondition
    let rightThrows = right.throwCondition
    let leftThrown = left.throwValue ?? .falseTerm
    let rightThrown = right.throwValue ?? .falseTerm
    let difference = SameTerm.disjunction([
      SameTerm.negation(SameTerm.equality(left.trap, right.trap)),
      SameTerm.conjunction([
        bothAlive,
        SameTerm.negation(SameTerm.equality(leftThrows, rightThrows)),
      ]),
      SameTerm.conjunction([
        bothAlive, leftThrows, rightThrows,
        SameTerm.negation(SameTerm.equality(leftThrown, rightThrown)),
      ]),
      SameTerm.conjunction([
        bothAlive,
        SameTerm.negation(leftThrows),
        SameTerm.negation(rightThrows),
        SameTerm.negation(SameTerm.equality(left.value, right.value)),
      ]),
    ])
    let bad = SameTerm.conjunction([inputAssumptions, difference])
    switch await SameSolver.solve(bad: bad, symbols: symbols) {
    case .unsat:
      if arrayLoopFlag.isBounded {
        return .cannotTell(
          "they do the same for every array of up to 3 elements, but it found no proof for longer ones"
        )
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
            guard let converted = UInt64(exactly: number), kind.contains(.unsigned(converted))
            else {
              return .cannotTell("the solver returned an out-of-range unsigned input")
            }
            input.append(.int(.unsigned(converted)))
          } else {
            input.append(.int(value))
          }
        case (.bool, .bool(let value)): input.append(.bool(value))
        case (.string, .string(let value)): input.append(.string(value))
        case (.optional(let inner), .int(let value)):
          if inner == .bool {
            switch value.description {
            case "2": input.append(.none)
            case "0": input.append(.bool(false))
            case "1": input.append(.bool(true))
            default:
              return .cannotTell("the solver returned an invalid optional input")
            }
          } else if inner == .int {
            let sentinel: String
            if !integerType.isSigned {
              sentinel = "-1"
            } else {
              sentinel = String((UInt64(integerType.maximumText) ?? 0) + 1)
            }
            if value.description == sentinel {
              input.append(.none)
            } else {
              input.append(.int(value))
            }
          } else {
            return .cannotTell("the solver returned an invalid optional input")
          }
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
      case .asyncLet:
        throw SameProofRefusal("it doesn't model async let")
      case .bind(let name, _, let expression, _, _):
        let value = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        environment[name] = value
        traps = SameTerm.disjunction([traps, value.trap])
        index += 1
      case .fieldSubscriptStatement:
        throw SameProofRefusal("it doesn't model a subscript assignment on a field")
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
        let mergedSort: SameSort
        if thenValue.sort == elseValue.sort {
          mergedSort = thenValue.sort
        } else if thenValue.throwCondition == .trueTerm {
          mergedSort = elseValue.sort
        } else if elseValue.throwCondition == .trueTerm {
          mergedSort = thenValue.sort
        } else {
          throw SameProofRefusal("it doesn't model branches that return different types")
        }
        let thenNormal = thenValue.sort == mergedSort ? thenValue.value : elseValue.value
        let elseNormal = elseValue.sort == mergedSort ? elseValue.value : thenValue.value
        let throwValue: SameTerm?
        if let lt = thenValue.throwValue, let rt = elseValue.throwValue {
          if thenValue.throwSort == elseValue.throwSort {
            throwValue = SameTerm.ite(test.value, lt, rt)
          } else if thenValue.throwCondition == .trueTerm {
            throwValue = rt
          } else if elseValue.throwCondition == .trueTerm {
            throwValue = lt
          } else {
            throwValue = nil
          }
        } else {
          throwValue = thenValue.throwValue ?? elseValue.throwValue
        }
        let throwSort = thenValue.throwSort ?? elseValue.throwSort
        return SameSymbolicValue(
          sort: mergedSort,
          value: SameTerm.ite(test.value, thenNormal, elseNormal),
          trap: SameTerm.ite(test.value, thenValue.trap, elseValue.trap),
          throwCondition: SameTerm.ite(
            test.value, thenValue.throwCondition, elseValue.throwCondition),
          throwValue: throwValue,
          throwSort: throwSort)
      case .returnExpression(let expression, _, _):
        let value = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        return SameSymbolicValue(
          sort: value.sort, value: value.value, trap: SameTerm.disjunction([traps, value.trap]))
      case .returnVoid:
        throw SameProofRefusal("it doesn't model a function that returns Void")
      case .breakStatement, .continueStatement:
        throw SameProofRefusal("it doesn't model break or continue statements in a proof yet")
      case .labeledStatement:
        throw SameProofRefusal("it doesn't model labeled loops in a proof yet")
      case .block:
        throw SameProofRefusal("it doesn't model nested blocks in a proof yet")
      case .guardCondition, .guardOptionalBind:
        throw SameProofRefusal("it doesn't model guard statements in a proof yet")
      case .optionalBranch(
        let name, let valueExpression, let thenStatements, let elseStatements, _, _):
        let value = try evaluate(
          valueExpression, environment: environment, program: program, stack: stack)
        guard case .optional(let inner) = value.sort else {
          throw SameProofRefusal("it doesn't model optional binding on a non-optional value")
        }
        let missing = SameTerm.equality(value.value, optionalSentinel(for: inner))
        let condition = SameTerm.negation(missing)
        let pathTrap = SameTerm.disjunction([traps, value.trap])
        let rest = Array(statements[(index + 1)...])
        var thenEnvironment = environment
        thenEnvironment[name] = SameSymbolicValue(
          sort: inner, value: decodeOptional(value.value, inner: inner), trap: .falseTerm)
        let thenValue = try execute(
          thenStatements + rest, environment: thenEnvironment, initialTrap: pathTrap,
          program: program, stack: stack)
        let elseValue = try execute(
          elseStatements + rest, environment: environment, initialTrap: pathTrap,
          program: program, stack: stack)
        guard thenValue.sort == elseValue.sort else {
          throw SameProofRefusal("it doesn't model optional branches that return different types")
        }
        return SameSymbolicValue(
          sort: thenValue.sort,
          value: SameTerm.ite(condition, thenValue.value, elseValue.value),
          trap: SameTerm.ite(condition, thenValue.trap, elseValue.trap))
      case .assignPath:
        throw SameProofRefusal("it doesn't model path mutation in a proof yet")
      case .assignSubscript(
        let base, let subscriptIndex, let operation, let value, _, _):
        guard operation == "=", let oldBase = environment[base] else {
          throw SameProofRefusal("it doesn't model this subscript assignment in a proof yet")
        }
        let key = try evaluate(
          subscriptIndex, environment: environment, program: program, stack: stack)
        let newValue = try evaluate(
          value, environment: environment, program: program, stack: stack)
        if case .dictionary(let keySort, let valueSort) = oldBase.sort {
          guard key.sort == keySort, newValue.sort == valueSort,
            valueSort == .int || valueSort == .bool
          else {
            throw SameProofRefusal("it doesn't model this dictionary update in a proof yet")
          }
          let updated = SameTerm.raw(
            "(store \(oldBase.value.smt()) \(arrayStoredValue(key).smt()) \(arrayStoredValue(newValue).smt()))"
          )
          environment[base] = SameSymbolicValue(
            sort: oldBase.sort, value: updated,
            trap: SameTerm.disjunction([oldBase.trap, key.trap, newValue.trap]))
          traps = SameTerm.disjunction([traps, oldBase.trap, key.trap, newValue.trap])
          index += 1
          continue
        }
        throw SameProofRefusal("it doesn't model this subscript assignment in a proof yet")
      case .methodStatement, .fieldMethodStatement:
        throw SameProofRefusal("it doesn't model method calls in a proof yet")
      case .throwStatement(let expression, _, _):
        let thrown = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        return SameSymbolicValue(
          sort: thrown.sort, value: thrown.value,
          trap: SameTerm.disjunction([traps, thrown.trap]),
          throwCondition: .trueTerm, throwValue: thrown.value, throwSort: thrown.sort)
      case .tryCatch:
        throw SameProofRefusal("it doesn't model try/catch in a proof yet")
      case .caseBranch, .guardCase:
        throw SameProofRefusal("it doesn't model enum pattern matching in a proof yet")
      case .switchStatement:
        throw SameProofRefusal("it doesn't model switch statements in a proof yet")
      case .forEachCollection:
        throw SameProofRefusal("it doesn't model forEach in a proof yet")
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
          if high == Int.min { end = high } else { end = high - 1 }
        }
        if low <= end {
          let (difference, overflow) = end.subtractingReportingOverflow(low)
          if overflow || difference >= 64 {
            throw SameProofRefusal(
              "it doesn't model a loop that runs more than 64 times unless it counts to a literal bound"
            )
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
        arrayLoopFlag.isBounded = true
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
      case .whileLoop, .repeatWhile:
        throw SameProofRefusal("it doesn't unroll while loops")
      case .tupleForEachLoop:
        throw SameProofRefusal("it doesn't model tuple for-each loops")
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
    case .string(let value):
      return SameSymbolicValue(sort: .string, value: .string(value), trap: .falseTerm)
    case .variable(let name):
      guard let value = environment[name] else {
        throw SameProofRefusal("it doesn't model the variable \(name)")
      }
      return value
    case .awaitExpression(let value):
      return try evaluate(value, environment: environment, program: program, stack: stack)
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
          let value =
            values[field.name]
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
      if case .tuple(let elementSorts) = receiver.sort {
        guard let index = Int(name), elementSorts.indices.contains(index) else {
          throw SameProofRefusal("it doesn't model the member access \(name)")
        }
        let selected = SameTerm.raw(
          "(select \(receiver.value.smt()) \(SameTerm.integer(String(index)).smt()))")
        let elementSort = elementSorts[index]
        return SameSymbolicValue(
          sort: elementSort,
          value: arrayReadValue(selected, sort: elementSort),
          trap: receiver.trap)
      }
      if case .array = receiver.sort {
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
    case .enumCaseValue:
      throw SameProofRefusal("it doesn't model enum cases with associated values")
    case .enumTag, .enumPayload:
      throw SameProofRefusal("it doesn't model enum payload access")
    case .setConversion, .dictionaryValues, .setUnion, .setIntersection,
      .setSubtracting, .setSubset, .arraySlice, .arrayPrefix, .arraySuffix,
      .arrayDropFirst, .arrayDropLastCount, .dictionaryRemove, .stringValue:
      throw SameProofRefusal("it doesn't model Set conversion yet")
    case .tuple(let elements):
      guard !elements.isEmpty else {
        throw SameProofRefusal("it doesn't model an empty tuple in a proof yet")
      }
      var storage = arrayEmpty()
      var sorts: [SameSort] = []
      var trap = SameTerm.falseTerm
      for (offset, expression) in elements.enumerated() {
        let value = try evaluate(
          expression, environment: environment, program: program, stack: stack)
        guard value.sort == .int || value.sort == .bool else {
          throw SameProofRefusal("it doesn't model a tuple with non-scalar elements in a proof yet")
        }
        sorts.append(value.sort)
        trap = SameTerm.disjunction([trap, value.trap])
        storage = arrayStore(
          storage, at: .integer(String(offset)), value: arrayStoredValue(value))
      }
      return SameSymbolicValue(sort: .tuple(sorts), value: storage, trap: trap)
    case .record:
      throw SameProofRefusal("it doesn't model record literals")
    case .nilLiteral:
      return SameSymbolicValue(
        sort: .optional(.int), value: optionalSentinel(for: .int), trap: .falseTerm)
    case .modelValue:
      throw SameProofRefusal("it doesn't model model values")
    case .update:
      throw SameProofRefusal("it doesn't model updates")
    case .mapUpdate, .mapAdd:
      throw SameProofRefusal("it doesn't model updates")
    case .methodCall(let base, let name, let arguments):
      if name == "contains", arguments.count == 1,
        case .member(let dictionaryExpression, "keys") = base
      {
        let dictionary = try evaluate(
          dictionaryExpression, environment: environment, program: program, stack: stack)
        let key = try evaluate(
          arguments[0].value, environment: environment, program: program, stack: stack)
        if case .dictionary(let keySort, let valueSort) = dictionary.sort {
          guard key.sort == keySort else {
            throw SameProofRefusal("it doesn't model this dictionary key type in a proof yet")
          }
          let selected = SameTerm.raw(
            "(select \(dictionary.value.smt()) \(arrayStoredValue(key).smt()))")
          let sentinel = dictionarySentinel(for: valueSort)
          return SameSymbolicValue(
            sort: .bool,
            value: SameTerm.negation(SameTerm.equality(selected, sentinel)),
            trap: SameTerm.disjunction([dictionary.trap, key.trap]))
        }
      }
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      if name == "contains", arguments.count == 1 {
        if case .closure(let parameters, let body) = arguments[0].value {
          return try arrayClosurePredicate(
            receiver, parameters: parameters, body: body, quantifier: "exists",
            environment: environment, program: program, stack: stack)
        }
        let needle = try evaluate(
          arguments[0].value, environment: environment, program: program, stack: stack)
        return try arrayContains(receiver, needle)
      }
      if name == "map", arguments.count == 1,
        case .closure(let parameters, let body) = arguments[0].value
      {
        return try arrayClosureMap(
          receiver, parameters: parameters, body: body, environment: environment,
          program: program, stack: stack)
      }
      if name == "allSatisfy", arguments.count == 1,
        case .closure(let parameters, let body) = arguments[0].value
      {
        return try arrayClosurePredicate(
          receiver, parameters: parameters, body: body, quantifier: "forall",
          environment: environment, program: program, stack: stack)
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
      if case .dictionary(let keySort, let valueSort) = receiver.sort {
        guard position.sort == keySort else {
          throw SameProofRefusal("it doesn't model a dictionary lookup with this key type")
        }
        let key = arrayStoredValue(position)
        let selected = SameTerm.raw(
          "(select \(receiver.value.smt()) \(key.smt()))")
        return SameSymbolicValue(
          sort: .optional(valueSort),
          value: selected,
          trap: SameTerm.disjunction([receiver.trap, position.trap]))
      }
      return try arraySubscript(receiver, position)
    case .dictionaryRead(let base, let keyExpression):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let position = try evaluate(
        keyExpression, environment: environment, program: program, stack: stack)
      guard case .dictionary(let keySort, let valueSort) = receiver.sort else {
        throw SameProofRefusal("it doesn't model a dictionary read on this value")
      }
      guard position.sort == keySort else {
        throw SameProofRefusal("it doesn't model a dictionary lookup with this key type")
      }
      let key = arrayStoredValue(position)
      let selected = SameTerm.raw(
        "(select \(receiver.value.smt()) \(key.smt()))")
      return SameSymbolicValue(
        sort: .optional(valueSort),
        value: selected,
        trap: SameTerm.disjunction([receiver.trap, position.trap]))
    case .forceUnwrap(let innerExpression):
      let evaluated = try evaluate(
        innerExpression, environment: environment, program: program, stack: stack)
      guard case .optional(let inner) = evaluated.sort else {
        throw SameProofRefusal("it doesn't model force unwrapping a non-optional value")
      }
      let missing = SameTerm.equality(evaluated.value, optionalSentinel(for: inner))
      return SameSymbolicValue(
        sort: inner,
        value: decodeOptional(evaluated.value, inner: inner),
        trap: SameTerm.disjunction([evaluated.trap, missing]))
    case .collectionLiteral(let elements), .arrayLiteral(let elements):
      return try arrayLiteral(
        elements, environment: environment, program: program, stack: stack)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return try dictionaryLiteral(
        entries, environment: environment, program: program, stack: stack)
    case .setLiteral:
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
    case .arrayInsertAt:
      throw SameProofRefusal("it doesn't model array insertion")
    case .arrayRemoveAt, .arrayConcat, .stringLength, .stringHasPrefix, .stringHasSuffix,
      .stringConcat, .intRange:
      throw SameProofRefusal("it doesn't model this expression yet")
    case .dictionaryKeys:
      throw SameProofRefusal("it doesn't model dictionary key or value views")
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
    case .dictionaryUpdate(let base, let key, let value):
      let receiver = try evaluate(
        base, environment: environment, program: program, stack: stack)
      let keyValue = try evaluate(
        key, environment: environment, program: program, stack: stack)
      let newValue = try evaluate(
        value, environment: environment, program: program, stack: stack)
      guard case .dictionary(let keySort, let valueSort) = receiver.sort,
        keyValue.sort == keySort, newValue.sort == valueSort,
        valueSort == .int || valueSort == .bool
      else {
        throw SameProofRefusal("it doesn't model this dictionary update")
      }
      let updated = SameTerm.raw(
        "(store \(receiver.value.smt()) \(arrayStoredValue(keyValue).smt()) \(arrayStoredValue(newValue).smt()))"
      )
      return SameSymbolicValue(
        sort: receiver.sort,
        value: updated,
        trap: SameTerm.disjunction([receiver.trap, keyValue.trap, newValue.trap]))
    case .setInsert, .setRemove, .setContains:
      throw SameProofRefusal("it doesn't model collection mutation")
    }
  }

  private func closureElement(
    _ receiver: SameSymbolicValue, parameters: [String], body: SwiftSourceExpr,
    environment: [String: SameSymbolicValue], program: SwiftSourceProgram, stack: [String]
  ) throws -> (name: String, result: SameSymbolicValue) {
    guard case .array(.int) = receiver.sort else {
      throw SameProofRefusal(
        "it doesn't model this closure over these array elements in a proof yet")
    }
    guard parameters.count == 1 else {
      throw SameProofRefusal("it doesn't model this closure arity in a proof yet")
    }
    let name = "e" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var inner = environment
    inner[parameters[0]] = SameSymbolicValue(
      sort: .int, value: .symbol(name, .int), trap: .falseTerm)
    let result = try evaluate(body, environment: inner, program: program, stack: stack)
    return (name, result)
  }

  private func arrayClosureMap(
    _ receiver: SameSymbolicValue, parameters: [String], body: SwiftSourceExpr,
    environment: [String: SameSymbolicValue], program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    let (name, result) = try closureElement(
      receiver, parameters: parameters, body: body, environment: environment, program: program,
      stack: stack)
    guard result.sort == .int else {
      throw SameProofRefusal("it doesn't model a map closure with this result in a proof yet")
    }
    let length = arrayLength(receiver.value)
    let index = SameTerm.raw("i")
    let selected = SameTerm.raw("(select \(receiver.value.smt()) i)")
    let valid = SameTerm.conjunction([
      SameTerm.atMost(.integer("0"), index),
      SameTerm.less(index, length),
    ])
    let mapped = result.value.substituting(name, with: selected)
    let mappedTrap = result.trap.substituting(name, with: selected)
    let body = SameTerm.ite(valid, mapped, .integer("0"))
    let array = SameTerm.raw(
      "(store (lambda ((i Int)) \(body.smt())) (- 1) \(length.smt()))")
    let elementTrap = SameTerm.raw(
      "(exists ((i Int)) (and \(valid.smt()) \(mappedTrap.smt())))")
    return SameSymbolicValue(
      sort: receiver.sort,
      value: array,
      trap: SameTerm.disjunction([receiver.trap, elementTrap]))
  }

  private func arrayClosurePredicate(
    _ receiver: SameSymbolicValue, parameters: [String], body: SwiftSourceExpr,
    quantifier: String, environment: [String: SameSymbolicValue], program: SwiftSourceProgram,
    stack: [String]
  ) throws -> SameSymbolicValue {
    let (name, result) = try closureElement(
      receiver, parameters: parameters, body: body, environment: environment, program: program,
      stack: stack)
    guard result.sort == .bool else {
      throw SameProofRefusal("it doesn't model a predicate closure in a proof yet")
    }
    let length = arrayLength(receiver.value)
    let index = SameTerm.raw("i")
    let selected = SameTerm.raw("(select \(receiver.value.smt()) i)")
    let valid = SameTerm.conjunction([
      SameTerm.atMost(.integer("0"), index),
      SameTerm.less(index, length),
    ])
    let predicate = result.value.substituting(name, with: selected)
    let predicateTrap = result.trap.substituting(name, with: selected)
    let bodyTerm: SameTerm
    if quantifier == "exists" {
      let subject = SameTerm.conjunction([valid, predicate])
      bodyTerm = .raw("(exists ((i Int)) \(subject.smt()))")
    } else {
      let implication = SameTerm.disjunction([SameTerm.negation(valid), predicate])
      bodyTerm = .raw("(forall ((i Int)) \(implication.smt()))")
    }
    let elementTrap = SameTerm.raw(
      "(exists ((i Int)) (and \(valid.smt()) \(predicateTrap.smt())))")
    return SameSymbolicValue(
      sort: .bool,
      value: bodyTerm,
      trap: SameTerm.disjunction([receiver.trap, elementTrap]))
  }

  private func dictionarySentinel(for valueSort: SameSort) -> SameTerm {
    if valueSort == .bool { return .integer("2") }
    if !integerType.isSigned { return .integer("-1") }
    return .integer(String((UInt64(integerType.maximumText) ?? 0) + 1))
  }

  private func dictionaryLiteral(
    _ entries: [SwiftSourceDictionaryEntry], environment: [String: SameSymbolicValue],
    program: SwiftSourceProgram, stack: [String]
  ) throws -> SameSymbolicValue {
    var evaluated: [(SameSymbolicValue, SameSymbolicValue)] = []
    var trap = SameTerm.falseTerm
    for entry in entries {
      let key = try evaluate(
        entry.key, environment: environment, program: program, stack: stack)
      let value = try evaluate(
        entry.value, environment: environment, program: program, stack: stack)
      trap = SameTerm.disjunction([trap, key.trap, value.trap])
      evaluated.append((key, value))
    }
    var keySort: SameSort = .int
    var valueSort: SameSort = .int
    if let first = evaluated.first {
      guard first.0.sort == .int || first.0.sort == .bool || first.0.sort == .string else {
        throw SameProofRefusal("it doesn't model dictionaries with these keys in a proof yet")
      }
      guard first.1.sort == .int || first.1.sort == .bool else {
        throw SameProofRefusal("it doesn't model dictionaries with these values in a proof yet")
      }
      keySort = first.0.sort
      valueSort = first.1.sort
    }
    let keyType = keySort == .string ? "String" : "Int"
    var dictionary = SameTerm.raw(
      "(as const (Array \(keyType) Int)) \(dictionarySentinel(for: valueSort).smt())")
    for (key, value) in evaluated {
      guard key.sort == keySort, value.sort == valueSort else {
        throw SameProofRefusal("it doesn't model a dictionary with mixed types")
      }
      dictionary = SameTerm.raw(
        "(store \(dictionary.smt()) \(arrayStoredValue(key).smt()) \(arrayStoredValue(value).smt()))"
      )
    }
    return SameSymbolicValue(
      sort: .dictionary(keySort, valueSort), value: dictionary, trap: trap)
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
    if operation == "??" {
      let left = try evaluate(lhs, environment: environment, program: program, stack: stack)
      let right = try evaluate(rhs, environment: environment, program: program, stack: stack)
      guard case .optional(let inner) = left.sort, right.sort == inner else {
        throw SameProofRefusal("it doesn't model nil coalescing on these types")
      }
      let missing = SameTerm.equality(left.value, optionalSentinel(for: inner))
      return SameSymbolicValue(
        sort: inner,
        value: SameTerm.ite(missing, right.value, decodeOptional(left.value, inner: inner)),
        trap: SameTerm.disjunction([left.trap, right.trap]))
    }
    if operation == "==" || operation == "!=" {
      if isNilLiteral(lhs) || isNilLiteral(rhs) {
        let otherExpression = isNilLiteral(lhs) ? rhs : lhs
        let other = try evaluate(
          otherExpression, environment: environment, program: program, stack: stack)
        guard case .optional(let inner) = other.sort else {
          throw SameProofRefusal("it doesn't model comparing nil with a value that is not optional")
        }
        let isNil = SameTerm.equality(other.value, optionalSentinel(for: inner))
        return SameSymbolicValue(
          sort: .bool,
          value: operation == "==" ? isNil : SameTerm.negation(isNil),
          trap: other.trap)
      }
    }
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
    if operation == "+" && left.sort == .string && right.sort == .string {
      return SameSymbolicValue(
        sort: .string,
        value: .raw("(str.++ \(left.value.smt()) \(right.value.smt()))"),
        trap: SameTerm.disjunction([left.trap, right.trap]))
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

  private func optionalSentinel(for sort: SameSort) -> SameTerm {
    switch sort {
    case .bool: return .integer("2")
    case .int:
      if !integerType.isSigned { return .integer("-1") }
      let maximum = integerType.maximumText
      let next = (UInt64(maximum) ?? 0) + 1
      return .integer(String(next))
    default: return .integer("0")
    }
  }

  private func encodeOptional(_ value: SameSymbolicValue) -> SameTerm {
    if value.sort == .bool {
      return SameTerm.ite(value.value, .integer("1"), .integer("0"))
    }
    return value.value
  }

  private func decodeOptional(_ term: SameTerm, inner: SameSort) -> SameTerm {
    if inner == .bool { return SameTerm.equality(term, .integer("1")) }
    return term
  }

  private func isNilLiteral(_ expression: SwiftSourceExpr) -> Bool {
    if case .nilLiteral = expression { return true }
    return false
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
