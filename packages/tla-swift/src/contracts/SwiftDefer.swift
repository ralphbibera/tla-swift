enum SwiftDefer {
  private struct Scope {
    var isInLoop = false
    var isInSwitch = false
    var isInTry = false
    var labels: Set<String> = []
  }

  static func running(
    _ deferred: [SwiftSourceStatement], after statements: [SwiftSourceStatement]
  ) -> [SwiftSourceStatement] {
    let body = insert(deferred, into: statements, scope: Scope())
    if let last = body.last, isExit(last) { return body }
    return body + [.block(deferred)]
  }

  private static func isExit(_ statement: SwiftSourceStatement) -> Bool {
    switch statement {
    case .returnVoid, .returnExpression, .throwStatement, .breakStatement, .continueStatement:
      return true
    default: return false
    }
  }

  private static func insert(
    _ deferred: [SwiftSourceStatement], into statements: [SwiftSourceStatement], scope: Scope
  ) -> [SwiftSourceStatement] {
    var output: [SwiftSourceStatement] = []
    for (index, statement) in statements.enumerated() {
      func rest() -> [SwiftSourceStatement] {
        insert(deferred, into: Array(statements[(index + 1)...]), scope: scope)
      }
      switch statement {
      case .guardCondition(let condition, let line, let column):
        output.append(
          .branch(
            condition: condition, then: rest(),
            otherwise: [.block(deferred), .returnVoid(line: line, column: column)],
            line: line, column: column))
        return output
      case .guardOptionalBind(let name, let value, let line, let column):
        output.append(
          .optionalBranch(
            name: name, value: value, then: rest(),
            otherwise: [.block(deferred), .returnVoid(line: line, column: column)],
            line: line, column: column))
        return output
      case .guardCase(let pattern, let value, let line, let column):
        output.append(
          .caseBranch(
            pattern: pattern, value: value, then: rest(),
            otherwise: [.block(deferred), .returnVoid(line: line, column: column)],
            line: line, column: column))
        return output
      default:
        output += insert(deferred, into: statement, scope: scope)
      }
    }
    return output
  }

  private static func insert(
    _ deferred: [SwiftSourceStatement], into statement: SwiftSourceStatement, scope: Scope
  ) -> [SwiftSourceStatement] {
    func nested(_ statements: [SwiftSourceStatement], _ scope: Scope) -> [SwiftSourceStatement] {
      insert(deferred, into: statements, scope: scope)
    }
    var loopScope = scope
    loopScope.isInLoop = true
    loopScope.isInSwitch = false
    switch statement {
    case .returnVoid:
      return [.block(deferred), statement]
    case .returnExpression(let value, let line, let column):
      let name = "swiftDeferResult\(line)_\(column)"
      switch value {
      case .integer, .boolean, .string, .nilLiteral, .enumCase, .variable(name):
        return [.block(deferred), statement]
      default: break
      }
      return [
        .bind(name: name, declaredType: nil, value: value, line: line, column: column),
        .block(deferred),
        .returnExpression(.variable(name), line: line, column: column),
      ]
    case .throwStatement:
      return scope.isInTry ? [statement] : [.block(deferred), statement]
    case .breakStatement(let label, _, _):
      let staysInside = label.map(scope.labels.contains) ?? (scope.isInLoop || scope.isInSwitch)
      return staysInside ? [statement] : [.block(deferred), statement]
    case .continueStatement(let label, _, _):
      let staysInside = label.map(scope.labels.contains) ?? scope.isInLoop
      return staysInside ? [statement] : [.block(deferred), statement]
    case .block(let body):
      return [.block(nested(body, scope))]
    case .branch(let condition, let then, let otherwise, let line, let column):
      return [
        .branch(
          condition: condition, then: nested(then, scope), otherwise: nested(otherwise, scope),
          line: line, column: column)
      ]
    case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
      return [
        .optionalBranch(
          name: name, value: value, then: nested(then, scope),
          otherwise: nested(otherwise, scope), line: line, column: column)
      ]
    case .caseBranch(let pattern, let value, let then, let otherwise, let line, let column):
      return [
        .caseBranch(
          pattern: pattern, value: value, then: nested(then, scope),
          otherwise: nested(otherwise, scope), line: line, column: column)
      ]
    case .switchStatement(let value, let cases, let line, let column):
      var switchScope = scope
      switchScope.isInSwitch = true
      return [
        .switchStatement(
          value: value,
          cases: cases.map {
            SwiftSourceSwitchCase(patterns: $0.patterns, body: nested($0.body, switchScope))
          }, line: line, column: column)
      ]
    case .forLoop(
      let variable, let lower, let upper, let inclusive, let body, let line, let column):
      return [
        .forLoop(
          variable: variable, lower: lower, upper: upper, inclusive: inclusive,
          body: nested(body, loopScope), line: line, column: column)
      ]
    case .forEachLoop(let variable, let collection, let body, let line, let column):
      return [
        .forEachLoop(
          variable: variable, collection: collection, body: nested(body, loopScope), line: line,
          column: column)
      ]
    case .tupleForEachLoop(let names, let collection, let body, let line, let column):
      return [
        .tupleForEachLoop(
          names: names, collection: collection, body: nested(body, loopScope), line: line,
          column: column)
      ]
    case .whileLoop(let condition, let body, let line, let column):
      return [
        .whileLoop(
          condition: condition, body: nested(body, loopScope), line: line, column: column)
      ]
    case .repeatWhile(let condition, let body, let line, let column):
      return [
        .repeatWhile(
          condition: condition, body: nested(body, loopScope), line: line, column: column)
      ]
    case .labeledStatement(let label, let inner, let line, let column):
      var labeled = scope
      labeled.labels.insert(label)
      let transformed = insert(deferred, into: inner, scope: labeled)
      return [
        .labeledStatement(label: label, statement: transformed[0], line: line, column: column)
      ]
    case .tryCatch(let tryBody, let catchBody, let line, let column):
      var tryScope = scope
      tryScope.isInTry = true
      return [
        .tryCatch(
          tryBody: nested(tryBody, tryScope), catchBody: nested(catchBody, scope), line: line,
          column: column)
      ]
    case .bind, .assign, .assignPath, .assignSubscript, .fieldSubscriptStatement,
      .methodStatement, .fieldMethodStatement, .guardCondition, .guardOptionalBind, .guardCase,
      .forEachCollection, .call, .asyncLet:
      return [statement]
    }
  }
}
