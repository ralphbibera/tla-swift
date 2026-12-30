import Foundation

/// Rewrites an async function body so every await is a simple
/// `let t = await call(simple arguments)` or `await call(simple arguments)`.
enum SwiftAsyncNormalize {
  static func normalize(_ program: SwiftSourceProgram) throws -> SwiftSourceProgram {
    let classNames = Set(program.classes.map(\.name))
    let structs = Dictionary(uniqueKeysWithValues: program.structs.map { ($0.name, $0) })
    func containsClass(_ type: SwiftSourceType, visited: Set<String> = []) -> Bool {
      switch type {
      case .named(let name):
        if classNames.contains(name) { return true }
        guard !visited.contains(name), let declaration = structs[name] else { return false }
        var seen = visited
        seen.insert(name)
        return declaration.fields.contains { containsClass($0.type, visited: seen) }
      case .optional(let inner), .array(let inner), .set(let inner):
        return containsClass(inner, visited: visited)
      case .dictionary(let key, let value):
        return containsClass(key, visited: visited) || containsClass(value, visited: visited)
      case .tuple(let elements):
        return elements.contains { containsClass($0, visited: visited) }
      case .labeledTuple(let fields):
        return fields.contains { containsClass($0.type, visited: visited) }
      case .function(let parameters, let result):
        return parameters.contains { containsClass($0, visited: visited) }
          || containsClass(result, visited: visited)
      case .int, .uint, .bool, .string:
        return false
      }
    }
    let hasAsyncClassParameter = program.functions.contains { function in
      function.isAsync
        && function.parameters.contains { parameter in
          if case .named(let name) = parameter.type, classNames.contains(name) { return true }
          return false
        }
    }
    if hasAsyncClassParameter {
      for variable in program.variables {
        guard let type = variable.declaredType, containsClass(type) else { continue }
        if case .named(let name) = type, classNames.contains(name) {
          if let declaration = program.classes.first(where: { $0.name == name }),
            declaration.fields.contains(where: { field in
              field.declaredType.map { containsClass($0) } ?? false
            })
          {
            throw SwiftSourceError(
              "a global actor with an actor field is not supported while an async function takes an actor parameter; pass the actor directly",
              line: variable.line, column: variable.column)
          }
          continue
        }
        throw SwiftSourceError(
          "a global actor inside a collection, optional or struct is not supported while an async function takes an actor parameter; pass the actor directly",
          line: variable.line, column: variable.column)
      }
    }
    var functions: [SwiftSourceFunction] = []
    var needsYield = false
    var needsSleep = false
    var needsContract = false
    for function in program.functions {
      if function.isAsync {
        let rewriter = Rewriter(program: program, function: function)
        var body = rewriter.normalizeStatements(function.body)
        if let requires = rewriter.requiresExpression {
          body = [
            .branch(
              condition: requires, then: body,
              otherwise: [
                .assign(
                  name: "TlaSwiftAsyncContractFailed", operator: "=", value: .boolean(true),
                  line: function.line, column: function.column)
              ], line: function.line, column: function.column)
          ]
        }
        if rewriter.ensuresExpression != nil || rewriter.requiresExpression != nil {
          needsContract = true
        }
        needsYield = needsYield || rewriter.usedYield
        needsSleep = needsSleep || rewriter.usedSleep
        functions.append(
          SwiftSourceFunction(
            name: function.name, genericParameters: function.genericParameters,
            genericConstraints: function.genericConstraints, parameters: function.parameters,
            returnType: function.returnType, body: body, tag: function.tag,
            isPrivate: function.isPrivate, line: function.line, column: function.column,
            isAsync: function.isAsync, isMainActor: function.isMainActor))
      } else {
        functions.append(function)
      }
    }
    var variables = program.variables
    if needsContract {
      variables.append(
        SwiftSourceStateVariable(
          name: "TlaSwiftAsyncContractFailed", isMutable: true, declaredType: .bool,
          initial: .boolean(false), line: 1, column: 1))
      functions.append(
        SwiftSourceFunction(
          name: "TlaSwiftAsyncContract", genericParameters: [], genericConstraints: [:],
          parameters: [], returnType: .bool,
          body: [
            .returnExpression(.not(.variable("TlaSwiftAsyncContractFailed")), line: 1, column: 1)
          ],
          tag: SwiftSourceTag(name: "always", comment: "", line: 1, column: 1), isPrivate: false,
          line: 1, column: 1))
    }
    return SwiftSourceProgram(
      variables: variables, functions: functions, enums: program.enums,
      structs: program.structs, classes: program.classes, protocols: program.protocols,
      extensions: program.extensions)
  }
}

private final class Rewriter {
  let program: SwiftSourceProgram
  var usedYield = false
  var usedSleep = false
  var counter = 0
  var asyncLets = Set<String>()
  var awaitedLets = Set<String>()
  var ownerPrefix: String? = nil
  var localTypes: [String: SwiftSourceType] = [:]
  var loopCounter = 0

  private func fresh(_ base: String) -> String {
    loopCounter += 1
    return "__\(base)\(loopCounter)"
  }

  private func enumName(forCase caseName: String) -> String? {
    for declaration in program.enums where declaration.cases.contains(caseName) {
      return declaration.name
    }
    return nil
  }

  private func enumFieldName(_ enumName: String, _ caseName: String, _ index: Int) -> String {
    guard let declaration = program.enums.first(where: { $0.name == enumName }),
      let values = declaration.associated[caseName], index < values.count
    else { return "value\(index)" }
    return values[index].label ?? "value\(index)"
  }

  private func typeOf(_ expression: SwiftSourceExpr) -> SwiftSourceType? {
    switch expression {
    case .integer:
      return .int
    case .boolean:
      return .bool
    case .string:
      return .string
    case .variable(let name):
      return localTypes[name] ?? program.variables.first(where: { $0.name == name })?.declaredType
    case .awaitExpression(let inner):
      return typeOf(inner)
    case .not, .binary:
      if case .binary(let op, _, _) = expression,
        !["+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>"].contains(op)
      {
        return .bool
      }
      return .int
    case .negate:
      return .int
    case .arrayLiteral(let elements), .collectionLiteral(let elements):
      if let first = elements.first, let type = typeOf(first) { return .array(type) }
      return .array(.int)
    case .setLiteral(let elements):
      if let first = elements.first, let type = typeOf(first) { return .set(type) }
      return .set(.int)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      let key = entries.first.flatMap { typeOf($0.key) } ?? .int
      let value = entries.first.flatMap { typeOf($0.value) } ?? .int
      return .dictionary(key, value)
    case .choose(_, let then, _):
      return typeOf(then)
    case .forceUnwrap(let value):
      if case .optional(let inner)? = typeOf(value) { return inner }
      return typeOf(value)
    case .enumCase(let enumName, _), .enumCaseValue(let enumName, _, _):
      if let enumName { return .named(enumName) }
      return nil
    case .call(let name, _):
      if let function = program.functions.first(where: { $0.name == name }) {
        return function.returnType
      }
      if program.structs.contains(where: { $0.name == name })
        || program.classes.contains(where: { $0.name == name })
      {
        return .named(name)
      }
      return nil
    case .methodCall(let base, let method, _):
      guard let baseType = typeOf(base) else { return nil }
      switch baseType {
      case .array(let element):
        if method == "count" { return .int }
        if method == "isEmpty" { return .bool }
        if method == "first" || method == "last" { return .optional(element) }
        if method == "enumerated" { return .array(.tuple([.int, element])) }
        return nil
      case .set:
        if method == "count" { return .int }
        if method == "isEmpty" { return .bool }
        return nil
      case .dictionary(let key, let value):
        if method == "keys" { return .set(key) }
        if method == "values" { return .set(value) }
        if method == "count" { return .int }
        if method == "isEmpty" { return .bool }
        return nil
      case .string:
        if method == "count" { return .int }
        return nil
      case .named(let className):
        if let declaration = program.classes.first(where: { $0.name == className }),
          let candidate = declaration.methods.first(where: { $0.name == method })
        {
          return candidate.returnType
        }
        return nil
      default:
        return nil
      }
    case .member(let base, let field):
      guard let baseType = typeOf(base) else { return nil }
      switch baseType {
      case .array:
        if field == "count" { return .int }
        if field == "isEmpty" { return .bool }
        return nil
      case .set:
        if field == "count" { return .int }
        if field == "isEmpty" { return .bool }
        return nil
      case .dictionary:
        if field == "count" { return .int }
        if field == "isEmpty" { return .bool }
        return nil
      case .string:
        if field == "count" { return .int }
        return nil
      case .optional(let inner):
        return typeOf(.member(.variable("_"), field))
          ?? {
            _ = inner
            return nil
          }()
      case .named(let typeName):
        if let declaration = program.structs.first(where: { $0.name == typeName }) {
          return declaration.fields.first(where: { $0.name == field })?.type
        }
        return nil
      default:
        return nil
      }
    case .subscriptAccess(let base, _):
      if case .array(let element)? = typeOf(base) { return element }
      return nil
    case .dictionaryRead(let base, _):
      if case .dictionary(_, let value)? = typeOf(base) { return value }
      return nil
    case .tuple(let elements):
      return .tuple(elements.compactMap { typeOf($0) })
    default:
      return nil
    }
  }

  private func collectionKind(_ expression: SwiftSourceExpr) -> SwiftSourceCollectionKind? {
    guard let type = typeOf(expression) else { return nil }
    switch type {
    case .array: return .array
    case .set: return .set
    case .dictionary: return .dictionary
    default: return nil
    }
  }

  var ensuresExpression: SwiftSourceExpr?
  var requiresExpression: SwiftSourceExpr?

  init(program: SwiftSourceProgram, function: SwiftSourceFunction) {
    self.program = program
    for parameter in function.parameters { localTypes[parameter.name] = parameter.type }
    for variable in program.variables {
      if let type = variable.declaredType { localTypes[variable.name] = type }
    }
    guard let tag = function.tag, tag.name == "ensures" || tag.name == "requires" else {
      return
    }
    let check = Self.contractExpression(tag.comment, function: function)
    if tag.name == "ensures" {
      ensuresExpression = check
    } else {
      requiresExpression = check
    }
  }

  private static func contractExpression(
    _ text: String, function: SwiftSourceFunction
  ) -> SwiftSourceExpr? {
    let resultType = function.returnType?.name ?? "Int"
    var parameters = ["_ result: \(resultType)"]
    for parameter in function.parameters {
      parameters.append("_ \(parameter.name): \(parameter.type.name)")
    }
    let source = "func __check(\(parameters.joined(separator: ", "))) -> Bool { return \(text) }\n"
    guard let program = try? SwiftSourceParser.parse(source),
      let check = program.functions.first(where: { $0.name == "__check" }),
      check.body.count == 1,
      case .returnExpression(let expression, _, _) = check.body[0]
    else { return nil }
    return expression
  }

  private func replaceResult(_ expression: SwiftSourceExpr, with name: String) -> SwiftSourceExpr {
    switch expression {
    case .variable("result"):
      return .variable(name)
    case .not(let v):
      return .not(replaceResult(v, with: name))
    case .negate(let v):
      return .negate(replaceResult(v, with: name))
    case .binary(let op, let lhs, let rhs):
      return .binary(
        op, replaceResult(lhs, with: name), replaceResult(rhs, with: name))
    case .call(let callee, let args):
      return .call(
        callee,
        args.map {
          SwiftSourceCallArgument(
            label: $0.label, value: replaceResult($0.value, with: name))
        })
    case .methodCall(let base, let method, let args):
      return .methodCall(
        replaceResult(base, with: name), method,
        args.map {
          SwiftSourceCallArgument(
            label: $0.label, value: replaceResult($0.value, with: name))
        })
    case .member(let base, let field):
      return .member(replaceResult(base, with: name), field)
    default:
      return expression
    }
  }

  func temp() -> String {
    counter += 1
    return "__await\(counter)"
  }

  private func containsAwait(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .awaitExpression: return true
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue,
      .closure:
      return false
    case .not(let v), .negate(let v), .member(let v, _), .forceUnwrap(let v),
      .enumTag(let v), .arrayHead(let v), .arrayTail(let v), .arrayLast(let v),
      .arrayDropLast(let v), .arrayPrefix(let v, _), .arraySuffix(let v, _),
      .arrayDropFirst(let v, _), .arrayDropLastCount(let v, _),
      .dictionaryRemove(let v, _), .stringValue(let v),
      .collectionCount(let v, _), .collectionIsEmpty(let v, _):
      return containsAwait(v)
    case .enumPayload(let v, _, _):
      return containsAwait(v)
    case .enumCaseValue(_, _, let args):
      return args.contains { containsAwait($0.value) }
    case .binary(_, let lhs, let rhs), .arrayAppend(let lhs, let rhs),
      .arrayConcat(let lhs, let rhs), .dictionaryUpdate(let lhs, _, let rhs),
      .setInsert(let lhs, let rhs), .setRemove(let lhs, let rhs),
      .arrayContains(let lhs, let rhs), .setContains(let lhs, let rhs),
      .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs),
      .stringHasPrefix(let lhs, let rhs), .stringHasSuffix(let lhs, let rhs),
      .stringConcat(let lhs, let rhs), .intRange(let lhs, let rhs, _, _):
      return containsAwait(lhs) || containsAwait(rhs)
    case .choose(let c, let a, let b):
      return containsAwait(c) || containsAwait(a) || containsAwait(b)
    case .call(_, let args):
      return args.contains { containsAwait($0.value) }
    case .methodCall(let base, _, let args):
      return containsAwait(base) || args.contains { containsAwait($0.value) }
    case .tuple(let elements), .collectionLiteral(let elements),
      .arrayLiteral(let elements), .setLiteral(let elements):
      return elements.contains(where: containsAwait)
    case .record(let fields):
      return fields.contains { containsAwait($0.value) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { containsAwait($0.key) || containsAwait($0.value) }
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
      return containsAwait(base) || containsAwait(index)
    case .update(let base, _, let value), .mapUpdate(let base, _, _, let value):
      return containsAwait(base) || containsAwait(value)
    case .mapAdd(let base, let key, let value):
      return containsAwait(base) || containsAwait(key) || containsAwait(value)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return containsAwait(base) || (initial.map(containsAwait) ?? false) || containsAwait(body)
    case .arraySlice(let base, let lower, let upper, _):
      return containsAwait(base) || containsAwait(lower) || containsAwait(upper)
    case .arrayUpdate(let base, let index, let value),
      .arrayInsertAt(let base, let index, let value):
      return containsAwait(base) || containsAwait(index) || containsAwait(value)
    case .arrayRemoveAt(let base, let index):
      return containsAwait(base) || containsAwait(index)
    case .dictionaryKeys(let base), .dictionaryValues(let base), .setConversion(let base, _):
      return containsAwait(base)
    case .stringLength(let base):
      return containsAwait(base)
    }
  }

  private func hasAsyncLetRead(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .variable(let name):
      return asyncLets.contains(name) && !awaitedLets.contains(name)
    case .awaitExpression(let value):
      return hasAsyncLetRead(value)
    case .not(let v), .negate(let v), .member(let v, _), .forceUnwrap(let v),
      .enumTag(let v), .arrayHead(let v), .arrayTail(let v), .arrayLast(let v),
      .arrayDropLast(let v), .arrayPrefix(let v, _), .arraySuffix(let v, _),
      .arrayDropFirst(let v, _), .arrayDropLastCount(let v, _),
      .dictionaryRemove(let v, _), .stringValue(let v),
      .collectionCount(let v, _), .collectionIsEmpty(let v, _), .dictionaryKeys(let v),
      .dictionaryValues(let v), .setConversion(let v, _), .stringLength(let v):
      return hasAsyncLetRead(v)
    case .enumPayload(let v, _, _):
      return hasAsyncLetRead(v)
    case .enumCaseValue(_, _, let args):
      return args.contains { hasAsyncLetRead($0.value) }
    case .binary(_, let lhs, let rhs), .arrayAppend(let lhs, let rhs),
      .arrayConcat(let lhs, let rhs), .setInsert(let lhs, let rhs),
      .setRemove(let lhs, let rhs), .arrayContains(let lhs, let rhs),
      .setContains(let lhs, let rhs), .setUnion(let lhs, let rhs),
      .setIntersection(let lhs, let rhs), .setSubtracting(let lhs, let rhs),
      .setSubset(let lhs, let rhs), .stringHasPrefix(let lhs, let rhs),
      .stringHasSuffix(let lhs, let rhs), .stringConcat(let lhs, let rhs),
      .dictionaryUpdate(let lhs, _, let rhs), .intRange(let lhs, let rhs, _, _):
      return hasAsyncLetRead(lhs) || hasAsyncLetRead(rhs)
    case .choose(let c, let a, let b):
      return hasAsyncLetRead(c) || hasAsyncLetRead(a) || hasAsyncLetRead(b)
    case .call(_, let args):
      return args.contains { hasAsyncLetRead($0.value) }
    case .methodCall(let base, _, let args):
      return hasAsyncLetRead(base) || args.contains { hasAsyncLetRead($0.value) }
    case .tuple(let elements), .collectionLiteral(let elements),
      .arrayLiteral(let elements), .setLiteral(let elements):
      return elements.contains(where: hasAsyncLetRead)
    case .record(let fields):
      return fields.contains { hasAsyncLetRead($0.value) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { hasAsyncLetRead($0.key) || hasAsyncLetRead($0.value) }
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
      return hasAsyncLetRead(base) || hasAsyncLetRead(index)
    case .update(let base, _, let value), .mapUpdate(let base, _, _, let value):
      return hasAsyncLetRead(base) || hasAsyncLetRead(value)
    case .mapAdd(let base, let key, let value):
      return hasAsyncLetRead(base) || hasAsyncLetRead(key) || hasAsyncLetRead(value)
    case .integer, .boolean, .string, .nilLiteral, .modelValue, .closure,
      .collectionClosure, .enumCase(_, _):
      return false
    case .arraySlice(let base, let lower, let upper, _):
      return hasAsyncLetRead(base) || hasAsyncLetRead(lower) || hasAsyncLetRead(upper)
    case .arrayUpdate(let base, let index, let value),
      .arrayInsertAt(let base, let index, let value):
      return hasAsyncLetRead(base) || hasAsyncLetRead(index) || hasAsyncLetRead(value)
    case .arrayRemoveAt(let base, let index):
      return hasAsyncLetRead(base) || hasAsyncLetRead(index)
    }
  }

  private func isSyncActorMethod(_ expression: SwiftSourceExpr) -> Bool {
    guard case .methodCall(.variable(let base), let method, _) = expression, base != "self",
      base != "Task"
    else { return false }
    for declaration in program.classes {
      if let candidate = declaration.methods.first(where: { $0.name == method }) {
        return !candidate.isAsync
      }
    }
    return false
  }

  private func classMethod(named name: String) -> SwiftSourceFunction? {
    for declaration in program.classes {
      if let candidate = declaration.methods.first(where: { $0.name == name }) {
        return candidate
      }
    }
    return nil
  }

  private func getterField(for method: String) -> String? {
    guard let candidate = classMethod(named: method), candidate.body.count == 1,
      case .returnExpression(.variable(let field), _, _) = candidate.body[0]
    else { return nil }
    return field
  }

  private func setterField(for method: String) -> (field: String, parameter: String)? {
    guard let candidate = classMethod(named: method), candidate.body.count == 1,
      case .assign(let field, "=", .variable(let parameter), _, _) = candidate.body[0],
      candidate.parameters.contains(where: { $0.name == parameter })
    else { return nil }
    return (field, parameter)
  }

  private func literalOrTemp(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .integer, .boolean, .string, .nilLiteral, .variable:
      return true
    default:
      return false
    }
  }

  func normalizeStatements(_ statements: [SwiftSourceStatement]) -> [SwiftSourceStatement] {
    var result: [SwiftSourceStatement] = []
    for statement in statements {
      result.append(contentsOf: normalizeStatement(statement))
    }
    return result
  }

  private func normalizeStatement(_ statement: SwiftSourceStatement) -> [SwiftSourceStatement] {
    switch statement {
    case .asyncLet(let name, let declaredType, let value, let line, let column):
      if !name.isEmpty { asyncLets.insert(name) }
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .asyncLet(
          name: name, declaredType: declaredType, value: simple, line: line, column: column)
      ]
    case .bind(let name, let declaredType, let value, let line, let column):
      if case .awaitExpression(.tuple(let elements)) = value, name == "_" {
        var result: [SwiftSourceStatement] = []
        for element in elements {
          result.append(
            contentsOf: normalizeStatement(
              .bind(
                name: "_", declaredType: nil, value: .awaitExpression(element), line: line,
                column: column)))
        }
        return result
      }
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      if name != "_" {
        if let declaredType {
          localTypes[name] = declaredType
        } else if let inferred = typeOf(simple) {
          localTypes[name] = inferred
        }
      }
      if name == "_" {
        switch simple {
        case .call(let callee, let args):
          prefix.append(.call(callee, args, line: line, column: column))
        case .methodCall(.variable(let base), let method, let args):
          if let setter = setterField(for: method), args.count == 1 {
            prefix.append(
              .assignPath(
                base: base, path: [setter.field], operator: "=", value: args[0].value, line: line,
                column: column))
          } else {
            prefix.append(
              .methodStatement(
                base: base, method: method, arguments: args, line: line, column: column))
          }
        default:
          break
        }
        return prefix
      }
      return prefix + [
        .bind(
          name: name, declaredType: declaredType, value: simple, line: line, column: column)
      ]
    case .assign(let name, let operation, let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .assign(
          name: name, operator: operation, value: simple, line: line, column: column)
      ]
    case .assignPath(let base, let path, let operation, let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .assignPath(
          base: base, path: path, operator: operation, value: simple, line: line,
          column: column)
      ]
    case .assignSubscript(let base, let index, let operation, let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simpleIndex = lower(index, line: line, column: column, prefix: &prefix)
      let simpleValue = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .assignSubscript(
          base: base, index: simpleIndex, operator: operation, value: simpleValue, line: line,
          column: column)
      ]
    case .fieldSubscriptStatement(
      let base, let path, let index, let operation, let value,
      let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simpleIndex = lower(index, line: line, column: column, prefix: &prefix)
      let simpleValue = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .fieldSubscriptStatement(
          base: base, path: path, index: simpleIndex, operator: operation, value: simpleValue,
          line: line, column: column)
      ]
    case .methodStatement(let base, let method, let arguments, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let simple = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: simple))
      }
      return prefix + [
        .methodStatement(base: base, method: method, arguments: args, line: line, column: column)
      ]
    case .fieldMethodStatement(let base, let path, let method, let arguments, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let simple = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: simple))
      }
      return prefix + [
        .fieldMethodStatement(
          base: base, path: path, method: method, arguments: args, line: line, column: column)
      ]
    case .call(let name, let arguments, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let simple = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: simple))
      }
      return prefix + [.call(name, args, line: line, column: column)]
    case .branch(let condition, let then, let otherwise, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(condition, line: line, column: column, prefix: &prefix)
      let savedAwaited = awaitedLets
      let normalizedThen = normalizeStatements(then)
      let thenAwaited = awaitedLets
      awaitedLets = savedAwaited
      let normalizedOtherwise = normalizeStatements(otherwise)
      awaitedLets = thenAwaited.intersection(awaitedLets)
      return prefix + [
        .branch(
          condition: simple, then: normalizedThen,
          otherwise: normalizedOtherwise, line: line, column: column)
      ]
    case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      let savedAwaited = awaitedLets
      let normalizedThen = normalizeStatements(then)
      let thenAwaited = awaitedLets
      awaitedLets = savedAwaited
      let normalizedOtherwise = normalizeStatements(otherwise)
      awaitedLets = thenAwaited.intersection(awaitedLets)
      return prefix + [
        .optionalBranch(
          name: name, value: simple, then: normalizedThen,
          otherwise: normalizedOtherwise, line: line, column: column)
      ]
    case .caseBranch(let pattern, let value, let then, let otherwise, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      let savedAwaited = awaitedLets
      let normalizedThen = normalizeStatements(then)
      let thenAwaited = awaitedLets
      awaitedLets = savedAwaited
      let normalizedOtherwise = normalizeStatements(otherwise)
      awaitedLets = thenAwaited.intersection(awaitedLets)
      return prefix + [
        .caseBranch(
          pattern: pattern, value: simple, then: normalizedThen,
          otherwise: normalizedOtherwise, line: line, column: column)
      ]
    case .guardCondition(let condition, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(condition, line: line, column: column, prefix: &prefix)
      return prefix + [.guardCondition(simple, line: line, column: column)]
    case .guardOptionalBind(let name, let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .guardOptionalBind(name: name, value: simple, line: line, column: column)
      ]
    case .guardCase(let pattern, let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [
        .guardCase(pattern: pattern, value: simple, line: line, column: column)
      ]
    case .whileLoop(let condition, let body, let line, let column):
      if containsAwait(condition) || hasAsyncLetRead(condition) {
        let loopVar = temp()
        var result: [SwiftSourceStatement] = [
          .bind(
            name: loopVar, declaredType: .bool, value: .boolean(true), line: line,
            column: column)
        ]
        var prefix: [SwiftSourceStatement] = []
        let simple = lower(condition, line: line, column: column, prefix: &prefix)
        let savedAwaited = awaitedLets
        let normalizedBody = normalizeStatements(body)
        awaitedLets = savedAwaited
        var bodyStatements = prefix
        bodyStatements.append(
          .branch(
            condition: simple, then: normalizedBody,
            otherwise: [
              .assign(
                name: loopVar, operator: "=", value: .boolean(false), line: line,
                column: column)
            ], line: line, column: column))
        result.append(
          .whileLoop(
            condition: .variable(loopVar), body: bodyStatements, line: line, column: column))
        return result
      }
      let savedAwaited = awaitedLets
      let normalizedBody = normalizeStatements(body)
      awaitedLets = savedAwaited
      return [
        .whileLoop(
          condition: condition, body: normalizedBody, line: line, column: column)
      ]
    case .repeatWhile(let condition, let body, let line, let column):
      let savedAwaited = awaitedLets
      let normalizedBody = normalizeStatements(body)
      awaitedLets = savedAwaited
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(condition, line: line, column: column, prefix: &prefix)
      awaitedLets = savedAwaited
      if prefix.isEmpty {
        return [
          .repeatWhile(
            condition: simple, body: normalizedBody, line: line, column: column)
        ]
      }
      var bodyStatements = normalizedBody
      bodyStatements.append(
        .whileLoop(
          condition: .boolean(true),
          body: prefix + [
            .branch(
              condition: simple,
              then: [.breakStatement(label: nil, line: line, column: column)],
              otherwise: [], line: line, column: column)
          ], line: line, column: column))
      return bodyStatements
    case .forLoop(
      let variable, let lowerBound, let upper, let inclusive, let body, let line,
      let column):
      var prefix: [SwiftSourceStatement] = []
      let simpleLower = lower(lowerBound, line: line, column: column, prefix: &prefix)
      let simpleUpper = lower(upper, line: line, column: column, prefix: &prefix)
      let savedAwaited = awaitedLets
      let normalizedBody = normalizeStatements(body)
      awaitedLets = savedAwaited
      return prefix + [
        .forLoop(
          variable: variable, lower: simpleLower, upper: simpleUpper, inclusive: inclusive,
          body: normalizedBody, line: line, column: column)
      ]
    case .forEachLoop(let variable, let collection, let body, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(collection, line: line, column: column, prefix: &prefix)
      guard
        let rewritten = rewriteForEach(
          variable: variable, collection: simple, body: body, line: line, column: column,
          label: nil)
      else {
        return prefix + [
          .forEachLoop(
            variable: variable, collection: simple, body: normalizeStatements(body), line: line,
            column: column)
        ]
      }
      return prefix + rewritten
    case .tupleForEachLoop(let names, let collection, let body, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(collection, line: line, column: column, prefix: &prefix)
      guard
        let rewritten = rewriteTupleForEach(
          names: names, collection: simple, body: body, line: line, column: column, label: nil)
      else {
        return prefix + [
          .tupleForEachLoop(
            names: names, collection: simple, body: normalizeStatements(body), line: line,
            column: column)
        ]
      }
      return prefix + rewritten
    case .forEachCollection(let base, let parameters, let body, let line, let column):
      return [
        .forEachCollection(
          base: base, parameters: parameters, body: normalizeStatements(body), line: line,
          column: column)
      ]
    case .returnExpression(let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      if let ensures = ensuresExpression {
        let result = temp()
        prefix.append(
          .bind(
            name: result, declaredType: nil, value: simple, line: line, column: column))
        let condition = replaceResult(ensures, with: result)
        prefix.append(
          .branch(
            condition: condition, then: [],
            otherwise: [
              .assign(
                name: "TlaSwiftAsyncContractFailed", operator: "=", value: .boolean(true),
                line: line, column: column)
            ], line: line, column: column))
        return prefix + [.returnExpression(.variable(result), line: line, column: column)]
      }
      return prefix + [.returnExpression(simple, line: line, column: column)]
    case .throwStatement(let value, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      return prefix + [.throwStatement(simple, line: line, column: column)]
    case .tryCatch(let tryBody, let catchBody, let line, let column):
      return [
        .tryCatch(
          tryBody: normalizeStatements(tryBody), catchBody: normalizeStatements(catchBody),
          line: line, column: column)
      ]
    case .switchStatement(let value, let cases, let line, let column):
      var prefix: [SwiftSourceStatement] = []
      let simple = lower(value, line: line, column: column, prefix: &prefix)
      let savedAwaited = awaitedLets
      var commonAwaited: Set<String>? = nil
      let normalizedCases = cases.map { item in
        awaitedLets = savedAwaited
        let normalizedBody = normalizeStatements(item.body)
        commonAwaited = commonAwaited.map { $0.intersection(awaitedLets) } ?? awaitedLets
        return SwiftSourceSwitchCase(patterns: item.patterns, body: normalizedBody)
      }
      awaitedLets =
        cases.contains(where: { $0.patterns.isEmpty })
        ? (commonAwaited ?? savedAwaited) : savedAwaited
      return prefix + [
        .switchStatement(value: simple, cases: normalizedCases, line: line, column: column)
      ]
    case .block(let body):
      return [.block(normalizeStatements(body))]
    case .labeledStatement(let label, let content, let line, let column):
      switch content {
      case .forEachLoop(let variable, let collection, let body, let innerLine, let innerColumn):
        var prefix: [SwiftSourceStatement] = []
        let simple = lower(collection, line: innerLine, column: innerColumn, prefix: &prefix)
        if let rewritten = rewriteForEach(
          variable: variable, collection: simple, body: body, line: innerLine,
          column: innerColumn, label: label)
        {
          return prefix + rewritten
        }
      case .tupleForEachLoop(let names, let collection, let body, let innerLine, let innerColumn):
        var prefix: [SwiftSourceStatement] = []
        let simple = lower(collection, line: innerLine, column: innerColumn, prefix: &prefix)
        if let rewritten = rewriteTupleForEach(
          names: names, collection: simple, body: body, line: innerLine,
          column: innerColumn, label: label)
        {
          return prefix + rewritten
        }
      default:
        break
      }
      let normalized = normalizeStatements([content])
      if normalized.count == 1, case .whileLoop = normalized[0] {
        return [
          .labeledStatement(label: label, statement: normalized[0], line: line, column: column)
        ]
      }
      if normalized.count == 1, case .repeatWhile = normalized[0] {
        return [
          .labeledStatement(label: label, statement: normalized[0], line: line, column: column)
        ]
      }
      if normalized.count == 1, case .forLoop = normalized[0] {
        return [
          .labeledStatement(label: label, statement: normalized[0], line: line, column: column)
        ]
      }
      return [.labeledStatement(label: label, statement: content, line: line, column: column)]
    case .returnVoid, .breakStatement, .continueStatement:
      return [statement]
    }
  }

  private func stepMarker(_ line: Int, _ column: Int) -> SwiftSourceStatement {
    .call("__tlaSwiftStep", [], line: line, column: column)
  }

  private func wrapLabeled(
    _ label: String?, _ statement: SwiftSourceStatement, line: Int, column: Int
  ) -> SwiftSourceStatement {
    guard let label else { return statement }
    return .labeledStatement(label: label, statement: statement, line: line, column: column)
  }

  private func rewriteForEach(
    variable: String, collection: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int,
    column: Int, label: String?
  ) -> [SwiftSourceStatement]? {
    if case .member(let base, "indices") = collection {
      guard case .array(let element)? = typeOf(base) else { return nil }
      let array = fresh("indices")
      let index = fresh("idx")
      let read = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      localTypes[array] = .array(element)
      localTypes[index] = .int
      localTypes[variable] = .int
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(
            name: variable, declaredType: .int, value: .variable(index), line: line, column: column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
          stepMarker(line, column),
        ] + inner
      _ = read
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(name: array, declaredType: .array(element), value: base, line: line, column: column),
        stepMarker(line, column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    }
    guard let type = typeOf(collection) else { return nil }
    switch type {
    case .array(let element):
      let array = fresh("arr")
      let index = fresh("idx")
      let read = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      localTypes[array] = .array(element)
      localTypes[index] = .int
      localTypes[variable] = element
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(name: variable, declaredType: element, value: read, line: line, column: column),
          stepMarker(line, column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
        ] + inner
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(
          name: array, declaredType: .array(element), value: collection, line: line, column: column),
        stepMarker(line, column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    case .set(let element):
      let array = fresh("set")
      let index = fresh("idx")
      let sequence = SwiftSourceExpr.collectionClosure(
        operation: .map, base: collection, initial: nil, kind: .set,
        parameters: ["__setElement"], body: .variable("__setElement"))
      let read = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      localTypes[array] = .array(element)
      localTypes[index] = .int
      localTypes[variable] = element
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(name: variable, declaredType: element, value: read, line: line, column: column),
          stepMarker(line, column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
        ] + inner
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(
          name: array, declaredType: .array(element), value: sequence, line: line, column: column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    case .dictionary(let keyType, let valueType):
      let dictionary = fresh("dict")
      let array = fresh("keys")
      let index = fresh("idx")
      let keys = SwiftSourceExpr.collectionClosure(
        operation: .map, base: .member(.variable(dictionary), "keys"), initial: nil, kind: .set,
        parameters: ["__dictKey"], body: .variable("__dictKey"))
      let keyRead = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      let valueRead = SwiftSourceExpr.forceUnwrap(
        SwiftSourceExpr.dictionaryRead(.variable(dictionary), keyRead))
      localTypes[dictionary] = .dictionary(keyType, valueType)
      localTypes[array] = .array(keyType)
      localTypes[index] = .int
      localTypes[variable] = .tuple([keyType, valueType])
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(
            name: variable, declaredType: .tuple([keyType, valueType]),
            value: .tuple([keyRead, valueRead]), line: line, column: column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
          stepMarker(line, column),
        ] + inner
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(
          name: dictionary, declaredType: .dictionary(keyType, valueType), value: collection,
          line: line, column: column),
        .bind(name: array, declaredType: .array(keyType), value: keys, line: line, column: column),
        stepMarker(line, column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    default:
      return nil
    }
  }

  private func rewriteTupleForEach(
    names: [String], collection: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int,
    column: Int, label: String?
  ) -> [SwiftSourceStatement]? {
    if case .methodCall(let base, "enumerated", let arguments) = collection, arguments.isEmpty {
      guard case .array(let element)? = typeOf(base), names.count == 2 else { return nil }
      let array = fresh("arr")
      let index = fresh("idx")
      let read = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      localTypes[array] = .array(element)
      localTypes[index] = .int
      localTypes[names[0]] = .int
      localTypes[names[1]] = element
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(
            name: names[0], declaredType: .int, value: .variable(index), line: line, column: column),
          stepMarker(line, column),
          .bind(name: names[1], declaredType: element, value: read, line: line, column: column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
          stepMarker(line, column),
        ] + inner
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(name: array, declaredType: .array(element), value: base, line: line, column: column),
        stepMarker(line, column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    }
    if case .dictionary(let keyType, let valueType) = typeOf(collection), names.count == 2 {
      let dictionary = fresh("dict")
      let array = fresh("keys")
      let index = fresh("idx")
      let keys = SwiftSourceExpr.collectionClosure(
        operation: .map, base: .member(.variable(dictionary), "keys"), initial: nil, kind: .set,
        parameters: ["__dictKey"], body: .variable("__dictKey"))
      let keyRead = SwiftSourceExpr.subscriptAccess(.variable(array), .variable(index))
      let valueRead = SwiftSourceExpr.forceUnwrap(
        SwiftSourceExpr.dictionaryRead(.variable(dictionary), keyRead))
      localTypes[dictionary] = .dictionary(keyType, valueType)
      localTypes[array] = .array(keyType)
      localTypes[index] = .int
      localTypes[names[0]] = keyType
      localTypes[names[1]] = valueType
      let inner = normalizeStatements(body)
      let loopBody: [SwiftSourceStatement] =
        [
          .bind(name: names[0], declaredType: keyType, value: keyRead, line: line, column: column),
          stepMarker(line, column),
          .bind(
            name: names[1], declaredType: valueType, value: valueRead, line: line, column: column),
          .assign(name: index, operator: "+=", value: .integer(1), line: line, column: column),
          stepMarker(line, column),
        ] + inner
      let loop = SwiftSourceStatement.whileLoop(
        condition: .binary("<", .variable(index), .member(.variable(array), "count")),
        body: loopBody, line: line, column: column)
      return [
        .bind(
          name: dictionary, declaredType: .dictionary(keyType, valueType), value: collection,
          line: line, column: column),
        .bind(name: array, declaredType: .array(keyType), value: keys, line: line, column: column),
        stepMarker(line, column),
        .bind(name: index, declaredType: .int, value: .integer(0), line: line, column: column),
        stepMarker(line, column),
        wrapLabeled(label, loop, line: line, column: column),
      ]
    }
    return nil
  }

  private func lower(
    _ expression: SwiftSourceExpr, line: Int, column: Int,
    prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    if case .variable(let name) = expression,
      asyncLets.contains(name), !awaitedLets.contains(name)
    {
      awaitedLets.insert(name)
      let local = temp()
      prefix.append(
        .bind(
          name: local, declaredType: nil, value: .awaitExpression(.variable(name)), line: line,
          column: column))
      return .variable(local)
    }
    if !containsAwait(expression) && !hasAsyncLetRead(expression) {
      return expression
    }
    switch expression {
    case .awaitExpression(let inner):
      return lowerAwait(inner, line: line, column: column, prefix: &prefix)
    case .binary(let operation, let lhs, let rhs):
      if ["&&", "||", "??"].contains(operation)
        && (containsAwait(rhs) || hasAsyncLetRead(rhs))
      {
        return lowerShortCircuit(
          operation, lhs, rhs, line: line, column: column, prefix: &prefix)
      }
      var left = lower(lhs, line: line, column: column, prefix: &prefix)
      if containsAwait(rhs) || hasAsyncLetRead(rhs) {
        if !literalOrTemp(left) || true {
          let local = temp()
          prefix.append(
            .bind(name: local, declaredType: nil, value: left, line: line, column: column))
          left = .variable(local)
        }
      }
      let right = lower(rhs, line: line, column: column, prefix: &prefix)
      return .binary(operation, left, right)
    case .choose(let condition, let then, let otherwise):
      let test = lower(condition, line: line, column: column, prefix: &prefix)
      let result = temp()
      let resultType = typeOf(then) ?? typeOf(otherwise)
      if let resultType { localTypes[result] = resultType }
      let savedAwaited = awaitedLets
      var thenStatements: [SwiftSourceStatement] = []
      let thenValue = lower(then, line: line, column: column, prefix: &thenStatements)
      let thenAwaited = awaitedLets
      awaitedLets = savedAwaited
      var otherwiseStatements: [SwiftSourceStatement] = []
      let otherwiseValue = lower(
        otherwise, line: line, column: column, prefix: &otherwiseStatements)
      awaitedLets = thenAwaited.intersection(awaitedLets)
      let initial =
        resultType.map {
          SwiftSourceAsync.defaultValue(for: $0, program: program)
        } ?? .integer(0)
      prefix.append(
        .bind(name: result, declaredType: resultType, value: initial, line: line, column: column))
      thenStatements.append(
        .assign(name: result, operator: "=", value: thenValue, line: line, column: column))
      otherwiseStatements.append(
        .assign(name: result, operator: "=", value: otherwiseValue, line: line, column: column))
      prefix.append(
        .branch(
          condition: test, then: thenStatements, otherwise: otherwiseStatements,
          line: line, column: column))
      return .variable(result)
    case .call(let name, let arguments):
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let value = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: value))
      }
      return .call(name, args)
    case .methodCall(let base, let method, let arguments):
      let loweredBase = lower(base, line: line, column: column, prefix: &prefix)
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let value = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: value))
      }
      return .methodCall(loweredBase, method, args)
    case .not(let value):
      return .not(lower(value, line: line, column: column, prefix: &prefix))
    case .negate(let value):
      return .negate(lower(value, line: line, column: column, prefix: &prefix))
    case .member(let base, let field):
      let lowered = lower(base, line: line, column: column, prefix: &prefix)
      return .member(lowered, field)
    case .forceUnwrap(let value):
      return .forceUnwrap(lower(value, line: line, column: column, prefix: &prefix))
    case .enumTag(let value):
      return .enumTag(lower(value, line: line, column: column, prefix: &prefix))
    case .enumPayload(let value, let name, let field):
      return .enumPayload(lower(value, line: line, column: column, prefix: &prefix), name, field)
    case .tuple(let elements):
      var values: [SwiftSourceExpr] = []
      for element in elements {
        values.append(lower(element, line: line, column: column, prefix: &prefix))
      }
      return .tuple(values)
    case .record(let fields):
      var values: [SwiftSourceRecordField] = []
      for field in fields {
        values.append(
          SwiftSourceRecordField(
            name: field.name,
            value: lower(field.value, line: line, column: column, prefix: &prefix)))
      }
      return .record(values)
    case .collectionLiteral(let elements):
      return .collectionLiteral(
        elements.map { lower($0, line: line, column: column, prefix: &prefix) })
    case .arrayLiteral(let elements):
      return .arrayLiteral(
        elements.map { lower($0, line: line, column: column, prefix: &prefix) })
    case .setLiteral(let elements):
      return .setLiteral(
        elements.map { lower($0, line: line, column: column, prefix: &prefix) })
    case .dictionaryLiteral(let entries):
      var values: [SwiftSourceDictionaryEntry] = []
      for entry in entries {
        let key = lower(entry.key, line: line, column: column, prefix: &prefix)
        let value = lower(entry.value, line: line, column: column, prefix: &prefix)
        values.append(SwiftSourceDictionaryEntry(key: key, value: value))
      }
      return .dictionaryLiteral(values)
    case .dictionaryValueLiteral(let entries):
      var values: [SwiftSourceDictionaryEntry] = []
      for entry in entries {
        let key = lower(entry.key, line: line, column: column, prefix: &prefix)
        let value = lower(entry.value, line: line, column: column, prefix: &prefix)
        values.append(SwiftSourceDictionaryEntry(key: key, value: value))
      }
      return .dictionaryValueLiteral(values)
    case .subscriptAccess(let base, let index):
      let loweredBase = lower(base, line: line, column: column, prefix: &prefix)
      let loweredIndex = lower(index, line: line, column: column, prefix: &prefix)
      return .subscriptAccess(loweredBase, loweredIndex)
    case .dictionaryRead(let base, let key):
      return .dictionaryRead(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(key, line: line, column: column, prefix: &prefix))
    case .update(let base, let path, let value):
      return .update(
        lower(base, line: line, column: column, prefix: &prefix), path,
        lower(value, line: line, column: column, prefix: &prefix))
    case .mapUpdate(let base, let key, let path, let value):
      return .mapUpdate(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(key, line: line, column: column, prefix: &prefix), path,
        lower(value, line: line, column: column, prefix: &prefix))
    case .mapAdd(let base, let key, let value):
      return .mapAdd(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(key, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .arrayAppend(let base, let value):
      return .arrayAppend(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .arrayConcat(let lhs, let rhs):
      return .arrayConcat(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .arrayInsertAt(let base, let index, let value):
      return .arrayInsertAt(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(index, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .arrayRemoveAt(let base, let index):
      return .arrayRemoveAt(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(index, line: line, column: column, prefix: &prefix))
    case .arrayUpdate(let base, let index, let value):
      return .arrayUpdate(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(index, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .dictionaryUpdate(let base, let key, let value):
      return .dictionaryUpdate(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(key, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .setInsert(let base, let value):
      return .setInsert(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .setRemove(let base, let value):
      return .setRemove(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .arrayContains(let base, let value):
      return .arrayContains(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .setContains(let base, let value):
      return .setContains(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .arraySlice(let base, let lowerBound, let upper, let inclusive):
      return .arraySlice(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(lowerBound, line: line, column: column, prefix: &prefix),
        lower(upper, line: line, column: column, prefix: &prefix), inclusive)
    case .arrayPrefix(let base, let count):
      return .arrayPrefix(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(count, line: line, column: column, prefix: &prefix))
    case .arraySuffix(let base, let count):
      return .arraySuffix(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(count, line: line, column: column, prefix: &prefix))
    case .arrayDropFirst(let base, let count):
      return .arrayDropFirst(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(count, line: line, column: column, prefix: &prefix))
    case .arrayDropLastCount(let base, let count):
      return .arrayDropLastCount(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(count, line: line, column: column, prefix: &prefix))
    case .intRange(let lowerBound, let upperBound, let inclusive, let indexName):
      return .intRange(
        lower: lower(lowerBound, line: line, column: column, prefix: &prefix),
        upper: lower(upperBound, line: line, column: column, prefix: &prefix),
        inclusive: inclusive, indexName: indexName)
    case .dictionaryRemove(let base, let key):
      return .dictionaryRemove(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(key, line: line, column: column, prefix: &prefix))
    case .stringValue(let value):
      return .stringValue(lower(value, line: line, column: column, prefix: &prefix))
    case .stringHasPrefix(let base, let value):
      return .stringHasPrefix(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .stringHasSuffix(let base, let value):
      return .stringHasSuffix(
        lower(base, line: line, column: column, prefix: &prefix),
        lower(value, line: line, column: column, prefix: &prefix))
    case .stringConcat(let lhs, let rhs):
      return .stringConcat(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .setUnion(let lhs, let rhs):
      return .setUnion(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .setIntersection(let lhs, let rhs):
      return .setIntersection(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .setSubtracting(let lhs, let rhs):
      return .setSubtracting(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .setSubset(let lhs, let rhs):
      return .setSubset(
        lower(lhs, line: line, column: column, prefix: &prefix),
        lower(rhs, line: line, column: column, prefix: &prefix))
    case .collectionCount(let base, let kind):
      return .collectionCount(lower(base, line: line, column: column, prefix: &prefix), kind)
    case .collectionIsEmpty(let base, let kind):
      return .collectionIsEmpty(lower(base, line: line, column: column, prefix: &prefix), kind)
    case .arrayHead(let value):
      return .arrayHead(lower(value, line: line, column: column, prefix: &prefix))
    case .arrayTail(let value):
      return .arrayTail(lower(value, line: line, column: column, prefix: &prefix))
    case .arrayLast(let value):
      return .arrayLast(lower(value, line: line, column: column, prefix: &prefix))
    case .arrayDropLast(let value):
      return .arrayDropLast(lower(value, line: line, column: column, prefix: &prefix))
    case .dictionaryKeys(let value):
      return .dictionaryKeys(lower(value, line: line, column: column, prefix: &prefix))
    case .dictionaryValues(let value):
      return .dictionaryValues(lower(value, line: line, column: column, prefix: &prefix))
    case .setConversion(let value, let kind):
      return .setConversion(lower(value, line: line, column: column, prefix: &prefix), kind)
    case .stringLength(let value):
      return .stringLength(lower(value, line: line, column: column, prefix: &prefix))
    case .enumCaseValue(let enumName, let name, let arguments):
      return .enumCaseValue(
        enumName, name,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: lower($0.value, line: line, column: column, prefix: &prefix))
        })
    case .collectionClosure(let op, let base, let initial, let kind, let params, let body):
      return .collectionClosure(
        operation: op, base: lower(base, line: line, column: column, prefix: &prefix),
        initial: initial.map { lower($0, line: line, column: column, prefix: &prefix) },
        kind: kind, parameters: params, body: body)
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue,
      .closure:
      return expression
    }
  }

  private func lowerAwait(
    _ inner: SwiftSourceExpr, line: Int, column: Int, prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    switch inner {
    case .methodCall(.variable("Task"), let method, let arguments):
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let value = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: value))
      }
      if method == "yield" {
        usedYield = true
        let local = temp()
        prefix.append(
          .bind(
            name: local, declaredType: nil, value: .awaitExpression(.call("__task_yield", [])),
            line: line, column: column))
        return .variable(local)
      }
      if method == "sleep" {
        usedSleep = true
        let local = temp()
        prefix.append(
          .bind(
            name: local, declaredType: nil,
            value: .awaitExpression(.call("__task_sleep", args)), line: line, column: column))
        return .variable(local)
      }
      return lowerAwaitCovered(inner, line: line, column: column, prefix: &prefix)
    case .variable(let name):
      awaitedLets.insert(name)
      let local = temp()
      prefix.append(
        .bind(
          name: local, declaredType: nil, value: .awaitExpression(.variable(name)), line: line,
          column: column))
      return .variable(local)
    case .tuple(let elements):
      var values: [SwiftSourceExpr] = []
      for element in elements {
        var nested: [SwiftSourceStatement] = []
        let value = lowerAwaitCovered(element, line: line, column: column, prefix: &nested)
        prefix.append(contentsOf: nested)
        values.append(value)
      }
      return .tuple(values)
    default:
      if isSyncActorMethod(inner) {
        let loweredMethod = lowerPlainMethodCall(inner, line: line, column: column, prefix: &prefix)
        usedYield = true
        let local = temp()
        prefix.append(
          .bind(
            name: local, declaredType: nil, value: .awaitExpression(.call("__task_yield", [])),
            line: line, column: column))
        if case .methodCall(.variable(let base), let methodName, _) = loweredMethod,
          let field = getterField(for: methodName)
        {
          return .member(.variable(base), field)
        }
        return loweredMethod
      }
      if case .call = inner {
        let lowered = lowerPlainAssignment(inner, line: line, column: column, prefix: &prefix)
        let local = temp()
        prefix.append(
          .bind(
            name: local, declaredType: nil, value: .awaitExpression(lowered), line: line,
            column: column))
        return .variable(local)
      }
      if case .methodCall = inner {
        let lowered = lowerPlainMethodCall(inner, line: line, column: column, prefix: &prefix)
        let local = temp()
        prefix.append(
          .bind(
            name: local, declaredType: nil, value: .awaitExpression(lowered), line: line,
            column: column))
        return .variable(local)
      }
      return lowerAwaitCovered(inner, line: line, column: column, prefix: &prefix)
    }
  }

  private func lowerPlainAssignment(
    _ expression: SwiftSourceExpr, line: Int, column: Int, prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    switch expression {
    case .call(let name, let arguments):
      var args: [SwiftSourceCallArgument] = []
      for argument in arguments {
        let value = lower(argument.value, line: line, column: column, prefix: &prefix)
        args.append(SwiftSourceCallArgument(label: argument.label, value: value))
      }
      return .call(name, args)
    default:
      return expression
    }
  }

  private func lowerPlainMethodCall(
    _ expression: SwiftSourceExpr, line: Int, column: Int,
    prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    guard case .methodCall(let base, let method, let arguments) = expression else {
      return expression
    }
    let loweredBase = lower(base, line: line, column: column, prefix: &prefix)
    var args: [SwiftSourceCallArgument] = []
    for argument in arguments {
      let value = lower(argument.value, line: line, column: column, prefix: &prefix)
      args.append(SwiftSourceCallArgument(label: argument.label, value: value))
    }
    return .methodCall(loweredBase, method, args)
  }

  private func lowerAwaitCovered(
    _ expression: SwiftSourceExpr, line: Int, column: Int, prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    switch expression {
    case .variable(let name) where asyncLets.contains(name) && !awaitedLets.contains(name):
      awaitedLets.insert(name)
      let local = temp()
      prefix.append(
        .bind(
          name: local, declaredType: nil, value: .awaitExpression(.variable(name)), line: line,
          column: column))
      return .variable(local)
    case .binary(let operation, let lhs, let rhs):
      let left = lowerAwaitCovered(lhs, line: line, column: column, prefix: &prefix)
      let right = lowerAwaitCovered(rhs, line: line, column: column, prefix: &prefix)
      return .binary(operation, left, right)
    case .awaitExpression(let value):
      return lowerAwait(value, line: line, column: column, prefix: &prefix)
    default:
      return lower(expression, line: line, column: column, prefix: &prefix)
    }
  }

  private func lowerShortCircuit(
    _ operation: String, _ lhs: SwiftSourceExpr, _ rhs: SwiftSourceExpr, line: Int,
    column: Int, prefix: inout [SwiftSourceStatement]
  ) -> SwiftSourceExpr {
    let left = lower(lhs, line: line, column: column, prefix: &prefix)
    let result = temp()
    let initial: Bool = operation == "||"
    prefix.append(
      .bind(
        name: result, declaredType: .bool, value: .boolean(initial), line: line, column: column))
    var rightPrefix: [SwiftSourceStatement] = []
    let right = lower(rhs, line: line, column: column, prefix: &rightPrefix)
    let assign = SwiftSourceStatement.assign(
      name: result, operator: "=", value: right, line: line, column: column)
    if operation == "&&" {
      prefix.append(
        .branch(
          condition: left, then: rightPrefix + [assign], otherwise: [], line: line,
          column: column))
    } else if operation == "||" {
      prefix.append(
        .branch(
          condition: left, then: [], otherwise: rightPrefix + [assign], line: line,
          column: column))
    } else {
      prefix.append(
        .branch(
          condition: .binary("!=", left, .nilLiteral),
          then: [.assign(name: result, operator: "=", value: left, line: line, column: column)],
          otherwise: rightPrefix + [assign], line: line, column: column))
    }
    return .variable(result)
  }
}
