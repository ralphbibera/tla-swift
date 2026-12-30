import Foundation

enum SwiftControlFlow {
  struct Result {
    let statements: [SwiftSourceStatement]
    let exitVariable: String?
    let valueVariable: String?
  }

  static func lower(
    _ statements: [SwiftSourceStatement],
    returnType: SwiftSourceType?,
    preserveLeadingActionGuards: Bool,
    reservedNames: Set<String>,
    enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct],
    canPreserveGuard: (SwiftSourceStatement) -> Bool = { _ in true }
  ) throws -> Result {
    var leading: [SwiftSourceStatement] = []
    var rest = statements
    if preserveLeadingActionGuards {
      while let first = rest.first, isGuard(first), canPreserveGuard(first) {
        leading.append(first)
        rest.removeFirst()
      }
    }
    if returnType != nil, isSimpleReturn(statements) {
      return Result(statements: statements, exitVariable: nil, valueVariable: nil)
    }
    guard containsJump(rest, preserveLeadingActionGuards: false)
    else { return Result(statements: statements, exitVariable: nil, valueVariable: nil) }
    let exitVariable = freshName("swiftControlExit", reserved: reservedNames)
    let valueVariable = returnType.map { _ in
      freshName("swiftControlValue", reserved: reservedNames.union([exitVariable]))
    }
    var context = Context(exitVariable: exitVariable, valueVariable: valueVariable)
    let transformed = transform(rest, context: &context)
    var prefix: [SwiftSourceStatement] = [
      .bind(name: exitVariable, declaredType: .int, value: .integer(0), line: 0, column: 0)
    ]
    if let returnType, let valueVariable {
      let value = try defaultValue(
        for: returnType, enums: enums, structs: structs, reserved: reservedNames)
      prefix.append(
        .bind(name: valueVariable, declaredType: returnType, value: value, line: 0, column: 0))
    }
    return Result(
      statements: prefix + leading + transformed, exitVariable: exitVariable,
      valueVariable: valueVariable)
  }

  private struct LoopTarget {
    let label: String?
    let breakCode: Int
    let continueCode: Int
  }

  private struct Context {
    let exitVariable: String
    let valueVariable: String?
    var loopStack: [LoopTarget] = []
    var switchLoopDepths: [Int] = []
    var tryDepth: Int = 0
    var nextCode: Int = 4
  }

  private static func isSimpleReturn(_ statements: [SwiftSourceStatement]) -> Bool {
    guard let last = statements.last,
      case .returnExpression = last
    else { return false }
    for statement in statements.dropLast() {
      guard case .bind = statement else { return false }
    }
    return true
  }

  private static func isGuard(_ statement: SwiftSourceStatement) -> Bool {
    switch statement {
    case .guardCondition, .guardOptionalBind, .guardCase: return true
    default: return false
    }
  }

  private static func freshName(_ base: String, reserved: Set<String>) -> String {
    if !reserved.contains(base) { return base }
    var suffix = 1
    while reserved.contains("\(base)\(suffix)") { suffix += 1 }
    return "\(base)\(suffix)"
  }

  private static func containsJump(
    _ statements: [SwiftSourceStatement], preserveLeadingActionGuards: Bool
  ) -> Bool {
    var rest = statements[...]
    if preserveLeadingActionGuards {
      while let first = rest.first, isGuard(first) { rest = rest.dropFirst() }
    }
    return rest.contains { statementCanJump($0) }
  }

  private static func statementCanJump(_ statement: SwiftSourceStatement) -> Bool {
    switch statement {
    case .returnExpression, .returnVoid, .guardCondition, .guardOptionalBind, .guardCase,
      .breakStatement, .continueStatement, .throwStatement:
      return true
    case .labeledStatement(_, let statement, _, _):
      return statementCanJump(statement)
    case .branch(_, let then, let otherwise, _, _),
      .optionalBranch(_, _, let then, let otherwise, _, _),
      .caseBranch(_, _, let then, let otherwise, _, _):
      return then.contains(where: statementCanJump) || otherwise.contains(where: statementCanJump)
    case .switchStatement(_, let cases, _, _):
      return cases.contains { $0.body.contains(where: statementCanJump) }
    case .block(let body):
      return body.contains(where: statementCanJump)
    case .forLoop(_, _, _, _, let body, _, _), .forEachLoop(_, _, let body, _, _),
      .tupleForEachLoop(_, _, let body, _, _), .forEachCollection(_, _, let body, _, _),
      .whileLoop(_, let body, _, _), .repeatWhile(_, let body, _, _):
      return body.contains(where: statementCanJump)
    case .tryCatch(let tryBody, let catchBody, _, _):
      return tryBody.contains(where: statementCanJump)
        || catchBody.contains(where: statementCanJump)
    default:
      return false
    }
  }

  private static func transform(
    _ statements: [SwiftSourceStatement], context: inout Context
  ) -> [SwiftSourceStatement] {
    var output: [SwiftSourceStatement] = []
    for (index, statement) in statements.enumerated() {
      let rest = Array(statements[(index + 1)...])
      switch statement {
      case .returnExpression(let expression, let line, let column):
        if let valueVariable = context.valueVariable {
          output.append(
            .assign(
              name: valueVariable, operator: "=", value: expression, line: line,
              column: column))
        }
        output.append(
          .assign(
            name: context.exitVariable, operator: "=", value: .integer(3), line: line,
            column: column))
        return output
      case .returnVoid(let line, let column):
        output.append(
          .assign(
            name: context.exitVariable, operator: "=", value: .integer(3), line: line,
            column: column))
        return output
      case .breakStatement(let label, let line, let column):
        if label == nil, context.switchLoopDepths.last == context.loopStack.count {
          return output
        }
        let code = loopTarget(label: label, context: context)?.breakCode ?? 2
        output.append(
          .assign(
            name: context.exitVariable, operator: "=",
            value: .integer(SwiftSourceInteger(String(code))), line: line,
            column: column))
        return output
      case .continueStatement(let label, let line, let column):
        let code = loopTarget(label: label, context: context)?.continueCode ?? 1
        output.append(
          .assign(
            name: context.exitVariable, operator: "=",
            value: .integer(SwiftSourceInteger(String(code))), line: line,
            column: column))
        return output
      case .throwStatement(_, let line, let column):
        if !context.loopStack.isEmpty && context.tryDepth == 0 {
          output.append(
            .assign(
              name: context.exitVariable, operator: "=", value: .integer(SwiftSourceInteger("4")),
              line: line,
              column: column))
          return output
        }
        output.append(statement)
      case .labeledStatement(let label, let inner, let line, let column):
        let transformed = transformLabeled(inner, label: label, context: &context)
        output.append(contentsOf: transformed)
        if statementCanJump(inner) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .guardCondition(let condition, let line, let column):
        let body = transform(rest, context: &context)
        let failure = SwiftSourceStatement.assign(
          name: context.exitVariable, operator: "=", value: .integer(3), line: line, column: column)
        output.append(
          .branch(
            condition: condition, then: body, otherwise: [failure], line: line, column: column))
        return output
      case .guardOptionalBind(let name, let value, let line, let column):
        let body = transform(rest, context: &context)
        let failure = SwiftSourceStatement.assign(
          name: context.exitVariable, operator: "=", value: .integer(3), line: line, column: column)
        output.append(
          .optionalBranch(
            name: name, value: value, then: body, otherwise: [failure], line: line,
            column: column))
        return output
      case .guardCase(let pattern, let value, let line, let column):
        let body = transform(rest, context: &context)
        let failure = SwiftSourceStatement.assign(
          name: context.exitVariable, operator: "=", value: .integer(3), line: line, column: column)
        output.append(
          .caseBranch(
            pattern: pattern, value: value, then: body, otherwise: [failure], line: line,
            column: column))
        return output
      case .branch(let condition, let thenBody, let otherwiseBody, let line, let column):
        let thenTransformed = transform(thenBody, context: &context)
        let otherwiseTransformed = transform(otherwiseBody, context: &context)
        output.append(
          .branch(
            condition: condition, then: thenTransformed, otherwise: otherwiseTransformed,
            line: line, column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .optionalBranch(
        let name, let value, let thenBody, let otherwiseBody, let line,
        let column):
        let thenTransformed = transform(thenBody, context: &context)
        let otherwiseTransformed = transform(otherwiseBody, context: &context)
        output.append(
          .optionalBranch(
            name: name, value: value, then: thenTransformed, otherwise: otherwiseTransformed,
            line: line, column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .caseBranch(
        let pattern, let value, let thenBody, let otherwiseBody, let line,
        let column):
        let thenTransformed = transform(thenBody, context: &context)
        let otherwiseTransformed = transform(otherwiseBody, context: &context)
        output.append(
          .caseBranch(
            pattern: pattern, value: value, then: thenTransformed,
            otherwise: otherwiseTransformed, line: line, column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .switchStatement(let value, let cases, let line, let column):
        context.switchLoopDepths.append(context.loopStack.count)
        let transformedCases = cases.map {
          SwiftSourceSwitchCase(
            patterns: $0.patterns, body: transform($0.body, context: &context))
        }
        context.switchLoopDepths.removeLast()
        output.append(
          .switchStatement(
            value: value, cases: transformedCases, line: line, column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .block(let body):
        let transformedBody = transform(body, context: &context)
        output.append(.block(transformedBody))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: 0, column: 0)
          return output
        }
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line,
        let column):
        let loop = transformLoop(
          body: body, label: nil, context: &context, line: line, column: column)
        output.append(
          .forLoop(
            variable: variable, lower: lower, upper: upper, inclusive: inclusive,
            body: loop.body, line: line, column: column))
        output.append(contentsOf: loop.after)
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .forEachLoop(let variable, let collection, let body, let line, let column):
        let loop = transformLoop(
          body: body, label: nil, context: &context, line: line, column: column)
        output.append(
          .forEachLoop(
            variable: variable, collection: collection, body: loop.body, line: line,
            column: column))
        output.append(contentsOf: loop.after)
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .tupleForEachLoop(let names, let collection, let body, let line, let column):
        let loop = transformLoop(
          body: body, label: nil, context: &context, line: line, column: column)
        output.append(
          .tupleForEachLoop(
            names: names, collection: collection, body: loop.body, line: line,
            column: column))
        output.append(contentsOf: loop.after)
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .forEachCollection(let base, let parameters, let body, let line, let column):
        let loop = transformLoop(
          body: body, label: nil, context: &context, line: line, column: column)
        output.append(
          .forEachCollection(
            base: base, parameters: parameters, body: loop.body, line: line,
            column: column))
        output.append(contentsOf: loop.after)
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .whileLoop(let condition, let body, let line, let column):
        let loop = transformLoop(
          body: body, label: nil, context: &context, line: line, column: column)
        output.append(
          .whileLoop(
            condition: condition, body: loop.body, line: line, column: column))
        output.append(contentsOf: loop.after)
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .repeatWhile(let condition, let body, let line, let column):
        output.append(
          contentsOf: transformRepeat(
            condition: condition, body: body, label: nil, context: &context, line: line,
            column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      case .tryCatch(let tryBody, let catchBody, let line, let column):
        if !context.loopStack.isEmpty {
          context.tryDepth += 1
        }
        let tryTransformed = transform(tryBody, context: &context)
        if !context.loopStack.isEmpty {
          context.tryDepth -= 1
        }
        let catchTransformed = transform(catchBody, context: &context)
        output.append(
          .tryCatch(
            tryBody: tryTransformed, catchBody: catchTransformed, line: line, column: column))
        if statementCanJump(statement) {
          appendRest(rest, to: &output, context: &context, line: line, column: column)
          return output
        }
      default:
        output.append(statement)
      }
    }
    return output
  }

  private static func loopTarget(label: String?, context: Context) -> LoopTarget? {
    if let label {
      return context.loopStack.last(where: { $0.label == label })
    }
    return context.loopStack.last
  }

  private static func resetStatement(
    exitVariable: String, when code: Int, line: Int, column: Int
  ) -> SwiftSourceStatement {
    .branch(
      condition: .binary("==", .variable(exitVariable), .integer(SwiftSourceInteger(String(code)))),
      then: [
        .assign(
          name: exitVariable, operator: "=", value: .integer(0), line: line, column: column)
      ],
      otherwise: [], line: line, column: column)
  }

  private static func transformLoop(
    body: [SwiftSourceStatement], label: String?, context: inout Context, line: Int,
    column: Int
  ) -> (body: [SwiftSourceStatement], after: [SwiftSourceStatement]) {
    var target = LoopTarget(label: label, breakCode: 2, continueCode: 1)
    if label != nil {
      target = LoopTarget(
        label: label, breakCode: context.nextCode, continueCode: context.nextCode + 1)
      context.nextCode += 2
    }
    context.loopStack.append(target)
    var bodyTransformed = transform(body, context: &context)
    context.loopStack.removeLast()
    var after: [SwiftSourceStatement] = []
    if label != nil {
      bodyTransformed.append(
        resetStatement(
          exitVariable: context.exitVariable, when: target.continueCode, line: line,
          column: column))
      after.append(
        resetStatement(
          exitVariable: context.exitVariable, when: target.breakCode, line: line,
          column: column))
    }
    return (bodyTransformed, after)
  }

  private static func transformRepeat(
    condition: SwiftSourceExpr, body: [SwiftSourceStatement], label: String?,
    context: inout Context, line: Int, column: Int
  ) -> [SwiftSourceStatement] {
    var target = LoopTarget(label: label, breakCode: 2, continueCode: 1)
    if label != nil {
      target = LoopTarget(
        label: label, breakCode: context.nextCode, continueCode: context.nextCode + 1)
      context.nextCode += 2
    }
    context.loopStack.append(target)
    let initial = transform(body, context: &context)
    let loopBody = transform(body, context: &context)
    context.loopStack.removeLast()
    var initialBody = initial
    initialBody.append(
      resetStatement(
        exitVariable: context.exitVariable, when: target.continueCode, line: line, column: column))
    var repeatedBody = loopBody
    repeatedBody.append(
      resetStatement(
        exitVariable: context.exitVariable, when: target.continueCode, line: line, column: column))
    var output: [SwiftSourceStatement] = [.block(initialBody)]
    output.append(
      .branch(
        condition: .binary("==", .variable(context.exitVariable), .integer(0)),
        then: [
          .whileLoop(
            condition: condition, body: repeatedBody, line: line, column: column)
        ],
        otherwise: [], line: line, column: column))
    output.append(
      resetStatement(
        exitVariable: context.exitVariable, when: target.breakCode, line: line, column: column))
    return output
  }

  private static func transformLabeled(
    _ statement: SwiftSourceStatement, label: String, context: inout Context
  ) -> [SwiftSourceStatement] {
    switch statement {
    case .forLoop(
      let variable, let lower, let upper, let inclusive, let body, let line,
      let column):
      let loop = transformLoop(
        body: body, label: label, context: &context, line: line, column: column)
      return [
        .forLoop(
          variable: variable, lower: lower, upper: upper, inclusive: inclusive,
          body: loop.body, line: line, column: column)
      ] + loop.after
    case .forEachLoop(let variable, let collection, let body, let line, let column):
      let loop = transformLoop(
        body: body, label: label, context: &context, line: line, column: column)
      return [
        .forEachLoop(
          variable: variable, collection: collection, body: loop.body, line: line,
          column: column)
      ] + loop.after
    case .tupleForEachLoop(let names, let collection, let body, let line, let column):
      let loop = transformLoop(
        body: body, label: label, context: &context, line: line, column: column)
      return [
        .tupleForEachLoop(
          names: names, collection: collection, body: loop.body, line: line,
          column: column)
      ] + loop.after
    case .forEachCollection(let base, let parameters, let body, let line, let column):
      let loop = transformLoop(
        body: body, label: label, context: &context, line: line, column: column)
      return [
        .forEachCollection(
          base: base, parameters: parameters, body: loop.body, line: line,
          column: column)
      ] + loop.after
    case .whileLoop(let condition, let body, let line, let column):
      let loop = transformLoop(
        body: body, label: label, context: &context, line: line, column: column)
      return [
        .whileLoop(
          condition: condition, body: loop.body, line: line, column: column)
      ] + loop.after
    case .repeatWhile(let condition, let body, let line, let column):
      return transformRepeat(
        condition: condition, body: body, label: label, context: &context, line: line,
        column: column)
    default:
      return transform([statement], context: &context)
    }
  }

  private static func appendRest(
    _ rest: [SwiftSourceStatement], to output: inout [SwiftSourceStatement], context: inout Context,
    line: Int, column: Int
  ) {
    guard !rest.isEmpty else { return }
    let transformed = transform(rest, context: &context)
    output.append(
      .branch(
        condition: .binary("==", .variable(context.exitVariable), .integer(0)),
        then: transformed, otherwise: [], line: line, column: column))
  }

  static func defaultValue(
    for type: SwiftSourceType, enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct], reserved: Set<String>
  ) throws -> SwiftSourceExpr {
    switch type {
    case .int, .uint: return .integer(0)
    case .bool: return .boolean(false)
    case .string: return .string("")
    case .optional: return .nilLiteral
    case .array, .set, .dictionary: return .collectionLiteral([])
    case .named(let name):
      if let declaration = enums[name], let first = declaration.cases.first {
        let values = declaration.associated[first] ?? []
        if values.isEmpty { return .enumCase(name, first) }
        var arguments: [SwiftSourceCallArgument] = []
        for value in values {
          arguments.append(
            SwiftSourceCallArgument(
              label: value.label,
              value: try defaultValue(
                for: value.type, enums: enums, structs: structs, reserved: reserved)))
        }
        return .enumCaseValue(name, first, arguments)
      }
      if let declaration = structs[name] {
        var fields: [SwiftSourceRecordField] = []
        for field in declaration.fields {
          fields.append(
            SwiftSourceRecordField(
              name: field.name,
              value: try defaultValue(
                for: field.type, enums: enums, structs: structs, reserved: reserved)))
        }
        return .record(fields)
      }
      throw SwiftSourceError("cannot pick a default value for \(type.name)", line: 0, column: 0)
    default:
      throw SwiftSourceError("cannot pick a default value for \(type.name)", line: 0, column: 0)
    }
  }
}
