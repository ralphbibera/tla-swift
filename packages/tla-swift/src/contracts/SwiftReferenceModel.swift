import Foundation

struct SwiftReferencePlan {
  let classes: Set<String>
  let heapVariables: [String: String]
  let stateVariableClasses: [String: String]
  let variableIDs: [String: Int]
  let needsCanonicalization: Bool
  let variables: [SwiftSourceStateVariable]
}

enum SwiftReferenceModel {
  private static func containsClassReference(
    _ type: SwiftSourceType, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct], visited: Set<String> = []
  ) -> Bool {
    switch type {
    case .named(let name):
      if classes[name] != nil { return true }
      guard !visited.contains(name), let declaration = structs[name] else { return false }
      var seen = visited
      seen.insert(name)
      return declaration.fields.contains {
        containsClassReference($0.type, classes: classes, structs: structs, visited: seen)
      }
    case .optional(let inner), .array(let inner), .set(let inner):
      return containsClassReference(inner, classes: classes, structs: structs, visited: visited)
    case .dictionary(let key, let value):
      return containsClassReference(key, classes: classes, structs: structs, visited: visited)
        || containsClassReference(value, classes: classes, structs: structs, visited: visited)
    case .tuple(let elements):
      return elements.contains {
        containsClassReference($0, classes: classes, structs: structs, visited: visited)
      }
    case .labeledTuple(let fields):
      return fields.contains {
        containsClassReference($0.type, classes: classes, structs: structs, visited: visited)
      }
    case .function(let parameters, let result):
      return parameters.contains {
        containsClassReference($0, classes: classes, structs: structs, visited: visited)
      } || containsClassReference(result, classes: classes, structs: structs, visited: visited)
    case .int, .uint, .bool, .string:
      return false
    }
  }

  private static func collectClassReferences(
    _ type: SwiftSourceType, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct], into result: inout Set<String>, visited: Set<String> = []
  ) {
    switch type {
    case .named(let name):
      if classes[name] != nil {
        result.insert(name)
        return
      }
      guard !visited.contains(name), let declaration = structs[name] else { return }
      var seen = visited
      seen.insert(name)
      for field in declaration.fields {
        collectClassReferences(
          field.type, classes: classes, structs: structs, into: &result, visited: seen)
      }
    case .optional(let inner), .array(let inner), .set(let inner):
      collectClassReferences(
        inner, classes: classes, structs: structs, into: &result, visited: visited)
    case .dictionary(let key, let value):
      collectClassReferences(
        key, classes: classes, structs: structs, into: &result, visited: visited)
      collectClassReferences(
        value, classes: classes, structs: structs, into: &result, visited: visited)
    case .tuple(let elements):
      for element in elements {
        collectClassReferences(
          element, classes: classes, structs: structs, into: &result, visited: visited)
      }
    case .labeledTuple(let fields):
      for field in fields {
        collectClassReferences(
          field.type, classes: classes, structs: structs, into: &result, visited: visited)
      }
    case .function(let parameters, let returnType):
      for parameter in parameters {
        collectClassReferences(
          parameter, classes: classes, structs: structs, into: &result, visited: visited)
      }
      collectClassReferences(
        returnType, classes: classes, structs: structs, into: &result, visited: visited)
    case .int, .uint, .bool, .string:
      break
    }
  }

  private static func isExportedClassVariable(
    _ variable: SwiftSourceStateVariable, classes: [String: SwiftSourceClass]
  ) -> Bool {
    guard variable.name.hasSuffix("_this"),
      let declared = variable.declaredType, case .named(let name) = declared,
      classes[name] != nil, variable.name == "\(name)_this"
    else { return false }
    if case .record = variable.initial { return true }
    return false
  }

  private static func directClass(
    of variable: SwiftSourceStateVariable, classes: [String: SwiftSourceClass]
  ) -> String? {
    if isExportedClassVariable(variable, classes: classes) { return nil }
    if let declared = variable.declaredType, case .named(let name) = declared,
      name.hasPrefix("any ")
    {
      return nil
    }
    if let declared = variable.declaredType, case .optional(.named(let name)) = declared,
      classes[name] != nil
    {
      return nil
    }
    if case .call(let name, let arguments) = variable.initial, arguments.isEmpty,
      classes[name] != nil
    {
      return name
    }
    if let declared = variable.declaredType, case .named(let name) = declared,
      classes[name] != nil
    {
      return name
    }
    return nil
  }

  static func replacingClassIDs(
    _ expression: SwiftSourceExpr, ids: [String: Int]
  ) -> SwiftSourceExpr {
    switch expression {
    case .integer, .boolean, .string, .enumCase, .nilLiteral, .modelValue:
      return expression
    case .enumCaseValue(let enumName, let caseName, let arguments):
      return .enumCaseValue(
        enumName, caseName,
        arguments.map {
          SwiftSourceCallArgument(label: $0.label, value: replacingClassIDs($0.value, ids: ids))
        })
    case .enumTag(let base):
      return .enumTag(replacingClassIDs(base, ids: ids))
    case .enumPayload(let base, let enumName, let caseName):
      return .enumPayload(replacingClassIDs(base, ids: ids), enumName, caseName)
    case .setConversion(let base, let kind):
      return .setConversion(replacingClassIDs(base, ids: ids), kind)
    case .dictionaryValues(let base):
      return .dictionaryValues(replacingClassIDs(base, ids: ids))
    case .setUnion(let lhs, let rhs):
      return .setUnion(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .setIntersection(let lhs, let rhs):
      return .setIntersection(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .setSubtracting(let lhs, let rhs):
      return .setSubtracting(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .setSubset(let lhs, let rhs):
      return .setSubset(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .variable(let name):
      if let id = ids[name] { return .integer(SwiftSourceInteger(String(id))) }
      return expression
    case .awaitExpression(let value):
      return .awaitExpression(replacingClassIDs(value, ids: ids))
    case .not(let value):
      return .not(replacingClassIDs(value, ids: ids))
    case .negate(let value):
      return .negate(replacingClassIDs(value, ids: ids))
    case .forceUnwrap(let value):
      return .forceUnwrap(replacingClassIDs(value, ids: ids))
    case .binary(let operation, let lhs, let rhs):
      return .binary(
        operation, replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        replacingClassIDs(condition, ids: ids), replacingClassIDs(then, ids: ids),
        replacingClassIDs(otherwise, ids: ids))
    case .call(let name, let arguments):
      return .call(
        name,
        arguments.map {
          SwiftSourceCallArgument(label: $0.label, value: replacingClassIDs($0.value, ids: ids))
        })
    case .member(let base, let field):
      return .member(replacingClassIDs(base, ids: ids), field)
    case .tuple(let elements):
      return .tuple(elements.map { replacingClassIDs($0, ids: ids) })
    case .record(let fields):
      return .record(
        fields.map {
          SwiftSourceRecordField(name: $0.name, value: replacingClassIDs($0.value, ids: ids))
        })
    case .update(let base, let path, let value):
      return .update(
        replacingClassIDs(base, ids: ids), path, replacingClassIDs(value, ids: ids))
    case .mapUpdate(let base, let key, let path, let value):
      return .mapUpdate(
        replacingClassIDs(base, ids: ids), replacingClassIDs(key, ids: ids), path,
        replacingClassIDs(value, ids: ids))
    case .mapAdd(let base, let key, let value):
      return .mapAdd(
        replacingClassIDs(base, ids: ids), replacingClassIDs(key, ids: ids),
        replacingClassIDs(value, ids: ids))
    case .methodCall(let base, let method, let arguments):
      return .methodCall(
        replacingClassIDs(base, ids: ids), method,
        arguments.map {
          SwiftSourceCallArgument(label: $0.label, value: replacingClassIDs($0.value, ids: ids))
        })
    case .closure(let parameters, let body):
      return .closure(parameters: parameters, body: replacingClassIDs(body, ids: ids))
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters, let body):
      return .collectionClosure(
        operation: operation, base: replacingClassIDs(base, ids: ids),
        initial: initial.map { replacingClassIDs($0, ids: ids) }, kind: kind,
        parameters: parameters, body: replacingClassIDs(body, ids: ids))
    case .subscriptAccess(let base, let index):
      return .subscriptAccess(
        replacingClassIDs(base, ids: ids), replacingClassIDs(index, ids: ids))
    case .dictionaryRead(let base, let key):
      return .dictionaryRead(
        replacingClassIDs(base, ids: ids), replacingClassIDs(key, ids: ids))
    case .collectionLiteral(let elements):
      return .collectionLiteral(elements.map { replacingClassIDs($0, ids: ids) })
    case .dictionaryLiteral(let entries):
      return .dictionaryLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(
            key: replacingClassIDs($0.key, ids: ids),
            value: replacingClassIDs($0.value, ids: ids))
        })
    case .arrayLiteral(let elements):
      return .arrayLiteral(elements.map { replacingClassIDs($0, ids: ids) })
    case .setLiteral(let elements):
      return .setLiteral(elements.map { replacingClassIDs($0, ids: ids) })
    case .dictionaryValueLiteral(let entries):
      return .dictionaryValueLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(
            key: replacingClassIDs($0.key, ids: ids),
            value: replacingClassIDs($0.value, ids: ids))
        })
    case .collectionCount(let base, let kind):
      return .collectionCount(replacingClassIDs(base, ids: ids), kind)
    case .collectionIsEmpty(let base, let kind):
      return .collectionIsEmpty(replacingClassIDs(base, ids: ids), kind)
    case .arrayAppend(let base, let value):
      return .arrayAppend(replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .arrayHead(let base):
      return .arrayHead(replacingClassIDs(base, ids: ids))
    case .arrayTail(let base):
      return .arrayTail(replacingClassIDs(base, ids: ids))
    case .arrayLast(let base):
      return .arrayLast(replacingClassIDs(base, ids: ids))
    case .arrayDropLast(let base):
      return .arrayDropLast(replacingClassIDs(base, ids: ids))
    case .arrayUpdate(let base, let index, let value):
      return .arrayUpdate(
        replacingClassIDs(base, ids: ids), replacingClassIDs(index, ids: ids),
        replacingClassIDs(value, ids: ids))
    case .dictionaryUpdate(let base, let key, let value):
      return .dictionaryUpdate(
        replacingClassIDs(base, ids: ids), replacingClassIDs(key, ids: ids),
        replacingClassIDs(value, ids: ids))
    case .dictionaryRemove(let base, let key):
      return .dictionaryRemove(
        replacingClassIDs(base, ids: ids), replacingClassIDs(key, ids: ids))
    case .setInsert(let base, let value):
      return .setInsert(replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .setRemove(let base, let value):
      return .setRemove(replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .arrayContains(let base, let value):
      return .arrayContains(
        replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .setContains(let base, let value):
      return .setContains(
        replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .arrayInsertAt(let base, let index, let value):
      return .arrayInsertAt(
        replacingClassIDs(base, ids: ids), replacingClassIDs(index, ids: ids),
        replacingClassIDs(value, ids: ids))
    case .arrayRemoveAt(let base, let index):
      return .arrayRemoveAt(
        replacingClassIDs(base, ids: ids), replacingClassIDs(index, ids: ids))
    case .arraySlice(let base, let start, let end, let exclusive):
      return .arraySlice(
        replacingClassIDs(base, ids: ids), replacingClassIDs(start, ids: ids),
        replacingClassIDs(end, ids: ids), exclusive)
    case .arrayPrefix(let base, let count):
      return .arrayPrefix(
        replacingClassIDs(base, ids: ids), replacingClassIDs(count, ids: ids))
    case .arraySuffix(let base, let count):
      return .arraySuffix(
        replacingClassIDs(base, ids: ids), replacingClassIDs(count, ids: ids))
    case .arrayDropFirst(let base, let count):
      return .arrayDropFirst(
        replacingClassIDs(base, ids: ids), replacingClassIDs(count, ids: ids))
    case .arrayDropLastCount(let base, let count):
      return .arrayDropLastCount(
        replacingClassIDs(base, ids: ids), replacingClassIDs(count, ids: ids))
    case .intRange(let lower, let upper, let inclusive, let indexName):
      return .intRange(
        lower: replacingClassIDs(lower, ids: ids), upper: replacingClassIDs(upper, ids: ids),
        inclusive: inclusive, indexName: indexName)
    case .arrayConcat(let lhs, let rhs):
      return .arrayConcat(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    case .dictionaryKeys(let base):
      return .dictionaryKeys(replacingClassIDs(base, ids: ids))
    case .stringLength(let base):
      return .stringLength(replacingClassIDs(base, ids: ids))
    case .stringValue(let value):
      return .stringValue(replacingClassIDs(value, ids: ids))
    case .stringHasPrefix(let base, let value):
      return .stringHasPrefix(
        replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .stringHasSuffix(let base, let value):
      return .stringHasSuffix(
        replacingClassIDs(base, ids: ids), replacingClassIDs(value, ids: ids))
    case .stringConcat(let lhs, let rhs):
      return .stringConcat(replacingClassIDs(lhs, ids: ids), replacingClassIDs(rhs, ids: ids))
    }
  }

  private static func classFieldType(
    _ field: SwiftSourceClassField, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct]
  ) -> SwiftSourceType? {
    if let declared = field.declaredType { return declared }
    guard let initial = field.initial else { return nil }
    switch initial {
    case .call(let name, let arguments) where arguments.isEmpty && classes[name] != nil:
      return .named(name)
    case .nilLiteral:
      return nil
    case .arrayLiteral:
      return nil
    default:
      return nil
    }
  }

  static func constructsClass(
    _ className: String, in statements: [SwiftSourceStatement]
  ) -> Bool {
    containsClassConstruction(statements, classes: [className])
  }

  private static func containsClassConstruction(
    _ expression: SwiftSourceExpr, classes: Set<String>
  ) -> Bool {
    switch expression {
    case .call(let name, let arguments):
      if classes.contains(name) && arguments.isEmpty { return true }
      return arguments.contains { containsClassConstruction($0.value, classes: classes) }
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .awaitExpression(let value), .dictionaryValues(let value):
      return containsClassConstruction(value, classes: classes)
    case .binary(_, let lhs, let rhs),
      .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
      return containsClassConstruction(lhs, classes: classes)
        || containsClassConstruction(rhs, classes: classes)
    case .choose(let condition, let then, let otherwise):
      return containsClassConstruction(condition, classes: classes)
        || containsClassConstruction(then, classes: classes)
        || containsClassConstruction(otherwise, classes: classes)
    case .member(let base, _):
      return containsClassConstruction(base, classes: classes)
    case .tuple(let elements), .collectionLiteral(let elements), .arrayLiteral(let elements),
      .setLiteral(let elements):
      return elements.contains { containsClassConstruction($0, classes: classes) }
    case .record(let fields):
      return fields.contains { containsClassConstruction($0.value, classes: classes) }
    case .update(let base, _, let value), .arrayAppend(let base, let value),
      .setInsert(let base, let value), .setRemove(let base, let value),
      .arrayContains(let base, let value), .setContains(let base, let value):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(value, classes: classes)
    case .mapUpdate(let base, let key, _, let value):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(key, classes: classes)
        || containsClassConstruction(value, classes: classes)
    case .mapAdd(let base, let key, let value):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(key, classes: classes)
        || containsClassConstruction(value, classes: classes)
    case .methodCall(let base, _, let arguments):
      return containsClassConstruction(base, classes: classes)
        || arguments.contains { containsClassConstruction($0.value, classes: classes) }
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(index, classes: classes)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains {
        containsClassConstruction($0.key, classes: classes)
          || containsClassConstruction($0.value, classes: classes)
      }
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return containsClassConstruction(base, classes: classes)
        || (initial.map { containsClassConstruction($0, classes: classes) } ?? false)
        || containsClassConstruction(body, classes: classes)
    case .arrayUpdate(let base, let index, let value),
      .dictionaryUpdate(let base, let index, let value):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(index, classes: classes)
        || containsClassConstruction(value, classes: classes)
    case .enumCaseValue(_, _, let arguments):
      return arguments.contains { containsClassConstruction($0.value, classes: classes) }
    case .enumTag(let base), .enumPayload(let base, _, _):
      return containsClassConstruction(base, classes: classes)
    case .setConversion(let base, _), .dictionaryKeys(let base), .stringLength(let base),
      .stringValue(let base):
      return containsClassConstruction(base, classes: classes)
    case .arrayInsertAt(let base, let index, let value):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(index, classes: classes)
        || containsClassConstruction(value, classes: classes)
    case .arrayRemoveAt(let base, let index):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(index, classes: classes)
    case .arraySlice(let base, let start, let end, _):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(start, classes: classes)
        || containsClassConstruction(end, classes: classes)
    case .arrayPrefix(let base, let count), .arraySuffix(let base, let count),
      .arrayDropFirst(let base, let count), .arrayDropLastCount(let base, let count),
      .dictionaryRemove(let base, let count):
      return containsClassConstruction(base, classes: classes)
        || containsClassConstruction(count, classes: classes)
    case .arrayConcat(let lhs, let rhs), .stringHasPrefix(let lhs, let rhs),
      .stringHasSuffix(let lhs, let rhs), .stringConcat(let lhs, let rhs),
      .intRange(let lhs, let rhs, _, _):
      return containsClassConstruction(lhs, classes: classes)
        || containsClassConstruction(rhs, classes: classes)
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue,
      .closure, .collectionCount, .collectionIsEmpty, .arrayHead, .arrayTail, .arrayLast,
      .arrayDropLast:
      return false
    }
  }

  private static func containsClassConstruction(
    _ statements: [SwiftSourceStatement], classes: Set<String>
  ) -> Bool {
    for statement in statements {
      switch statement {
      case .bind(_, _, let value, _, _), .asyncLet(_, _, let value, _, _),
        .assign(_, _, let value, _, _),
        .assignPath(_, _, _, let value, _, _), .assignSubscript(_, _, _, let value, _, _):
        if containsClassConstruction(value, classes: classes) { return true }
      case .fieldSubscriptStatement(_, _, let index, _, let value, _, _):
        if containsClassConstruction(index, classes: classes)
          || containsClassConstruction(value, classes: classes)
        {
          return true
        }
      case .branch(let condition, let then, let otherwise, _, _):
        if containsClassConstruction(condition, classes: classes)
          || containsClassConstruction(then, classes: classes)
          || containsClassConstruction(otherwise, classes: classes)
        {
          return true
        }
      case .caseBranch(_, let value, let then, let otherwise, _, _):
        if containsClassConstruction(value, classes: classes)
          || containsClassConstruction(then, classes: classes)
          || containsClassConstruction(otherwise, classes: classes)
        {
          return true
        }
      case .optionalBranch(_, let value, let then, let otherwise, _, _):
        if containsClassConstruction(value, classes: classes)
          || containsClassConstruction(then, classes: classes)
          || containsClassConstruction(otherwise, classes: classes)
        {
          return true
        }
      case .switchStatement(let value, let cases, _, _):
        if containsClassConstruction(value, classes: classes)
          || cases.contains(where: { containsClassConstruction($0.body, classes: classes) })
        {
          return true
        }
      case .block(let body):
        if containsClassConstruction(body, classes: classes) { return true }
      case .forLoop(_, let lower, let upper, _, let body, _, _):
        if containsClassConstruction(lower, classes: classes)
          || containsClassConstruction(upper, classes: classes)
          || containsClassConstruction(body, classes: classes)
        {
          return true
        }
      case .forEachLoop(_, let collection, let body, _, _),
        .tupleForEachLoop(_, let collection, let body, _, _):
        if containsClassConstruction(collection, classes: classes)
          || containsClassConstruction(body, classes: classes)
        {
          return true
        }
      case .whileLoop(let condition, let body, _, _),
        .repeatWhile(let condition, let body, _, _):
        if containsClassConstruction(condition, classes: classes)
          || containsClassConstruction(body, classes: classes)
        {
          return true
        }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if containsClassConstruction(tryBody, classes: classes)
          || containsClassConstruction(catchBody, classes: classes)
        {
          return true
        }
      case .methodStatement(_, _, let arguments, _, _),
        .fieldMethodStatement(_, _, _, let arguments, _, _):
        if arguments.contains(where: { containsClassConstruction($0.value, classes: classes) }) {
          return true
        }
      case .call(_, let arguments, _, _):
        if arguments.contains(where: { containsClassConstruction($0.value, classes: classes) }) {
          return true
        }
      case .guardCondition(let condition, _, _),
        .guardOptionalBind(_, let condition, _, _):
        if containsClassConstruction(condition, classes: classes) { return true }
      case .guardCase(_, let value, _, _):
        if containsClassConstruction(value, classes: classes) { return true }
      case .forEachCollection(_, _, let body, _, _):
        if containsClassConstruction(body, classes: classes) { return true }
      case .throwStatement(let value, _, _), .returnExpression(let value, _, _):
        if containsClassConstruction(value, classes: classes) { return true }
      case .returnVoid, .breakStatement, .continueStatement:
        break
      case .labeledStatement(_, let statement, _, _):
        if containsClassConstruction([statement], classes: classes) { return true }
      }
    }
    return false
  }

  private static func containsClassAliasingOrIdentity(
    _ expression: SwiftSourceExpr, classVars: Set<String>,
    classes: [String: SwiftSourceClass], structs: [String: SwiftSourceStruct]
  ) -> Bool {
    func check(_ expr: SwiftSourceExpr) -> Bool {
      containsClassAliasingOrIdentity(
        expr, classVars: classVars, classes: classes, structs: structs)
    }
    switch expression {
    case .integer, .boolean, .string, .enumCase, .nilLiteral, .modelValue:
      return false
    case .variable(let name):
      return classVars.contains(name)
    case .member(let base, _):
      if case .variable(let name) = base, classVars.contains(name) {
        return false
      }
      return check(base)
    case .methodCall(let base, _, let arguments):
      if case .variable(let name) = base, classVars.contains(name) {
        return arguments.contains { check($0.value) }
      }
      return check(base) || arguments.contains { check($0.value) }
    case .binary(let operation, let lhs, let rhs):
      if operation == "===" || operation == "!==" { return true }
      return check(lhs) || check(rhs)
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .awaitExpression(let value), .dictionaryValues(let value), .enumTag(let value),
      .enumPayload(let value, _, _), .setConversion(let value, _), .dictionaryKeys(let value),
      .stringLength(let value), .stringValue(let value), .collectionCount(let value, _),
      .collectionIsEmpty(let value, _), .arrayHead(let value), .arrayTail(let value),
      .arrayLast(let value), .arrayDropLast(let value):
      return check(value)
    case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs),
      .arrayAppend(let lhs, let rhs), .arrayConcat(let lhs, let rhs),
      .arrayRemoveAt(let lhs, let rhs), .dictionaryRemove(let lhs, let rhs),
      .setInsert(let lhs, let rhs), .setRemove(let lhs, let rhs),
      .arrayContains(let lhs, let rhs), .setContains(let lhs, let rhs),
      .subscriptAccess(let lhs, let rhs), .dictionaryRead(let lhs, let rhs),
      .stringHasPrefix(let lhs, let rhs), .stringHasSuffix(let lhs, let rhs),
      .stringConcat(let lhs, let rhs), .arrayPrefix(let lhs, let rhs),
      .arraySuffix(let lhs, let rhs), .arrayDropFirst(let lhs, let rhs),
      .arrayDropLastCount(let lhs, let rhs), .intRange(let lhs, let rhs, _, _),
      .update(let lhs, _, let rhs):
      return check(lhs) || check(rhs)
    case .choose(let a, let b, let c), .mapUpdate(let a, let b, _, let c),
      .mapAdd(let a, let b, let c), .arrayUpdate(let a, let b, let c),
      .dictionaryUpdate(let a, let b, let c), .arrayInsertAt(let a, let b, let c),
      .arraySlice(let a, let b, let c, _):
      return check(a) || check(b) || check(c)
    case .call(_, let arguments), .enumCaseValue(_, _, let arguments):
      return arguments.contains { check($0.value) }
    case .tuple(let elements), .collectionLiteral(let elements), .arrayLiteral(let elements),
      .setLiteral(let elements):
      return elements.contains(where: check)
    case .record(let fields):
      return fields.contains { check($0.value) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { check($0.key) || check($0.value) }
    case .closure(_, let body):
      return check(body)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return check(base) || (initial.map(check) ?? false) || check(body)
    }
  }

  private static func containsClassAliasingOrIdentity(
    _ statements: [SwiftSourceStatement], classVars: Set<String>,
    classes: [String: SwiftSourceClass], structs: [String: SwiftSourceStruct]
  ) -> Bool {
    func checkExpr(_ expr: SwiftSourceExpr) -> Bool {
      containsClassAliasingOrIdentity(
        expr, classVars: classVars, classes: classes, structs: structs)
    }
    func checkStmts(_ body: [SwiftSourceStatement]) -> Bool {
      containsClassAliasingOrIdentity(
        body, classVars: classVars, classes: classes, structs: structs)
    }
    for statement in statements {
      switch statement {
      case .assign(let name, _, let value, _, _):
        if classVars.contains(name) || checkExpr(value) { return true }
      case .bind(_, let declaredType, let value, _, _),
        .asyncLet(_, let declaredType, let value, _, _):
        if let declaredType,
          containsClassReference(declaredType, classes: classes, structs: structs)
        {
          return true
        }
        if checkExpr(value) { return true }
      case .assignPath(_, _, _, let value, _, _):
        if checkExpr(value) { return true }
      case .assignSubscript(_, let index, _, let value, _, _),
        .fieldSubscriptStatement(_, _, let index, _, let value, _, _):
        if checkExpr(index) || checkExpr(value) { return true }
      case .methodStatement(_, _, let arguments, _, _),
        .fieldMethodStatement(_, _, _, let arguments, _, _),
        .call(_, let arguments, _, _):
        if arguments.contains(where: { checkExpr($0.value) }) { return true }
      case .branch(let condition, let then, let otherwise, _, _):
        if checkExpr(condition) || checkStmts(then) || checkStmts(otherwise) { return true }
      case .optionalBranch(_, let value, let then, let otherwise, _, _),
        .caseBranch(_, let value, let then, let otherwise, _, _):
        if checkExpr(value) || checkStmts(then) || checkStmts(otherwise) { return true }
      case .switchStatement(let value, let cases, _, _):
        if checkExpr(value) || cases.contains(where: { checkStmts($0.body) }) { return true }
      case .block(let body), .forEachCollection(_, _, let body, _, _):
        if checkStmts(body) { return true }
      case .forLoop(_, let lower, let upper, _, let body, _, _):
        if checkExpr(lower) || checkExpr(upper) || checkStmts(body) { return true }
      case .forEachLoop(_, let collection, let body, _, _),
        .tupleForEachLoop(_, let collection, let body, _, _):
        if checkExpr(collection) || checkStmts(body) { return true }
      case .whileLoop(let condition, let body, _, _),
        .repeatWhile(let condition, let body, _, _):
        if checkExpr(condition) || checkStmts(body) { return true }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if checkStmts(tryBody) || checkStmts(catchBody) { return true }
      case .guardCondition(let condition, _, _),
        .guardOptionalBind(_, let condition, _, _):
        if checkExpr(condition) { return true }
      case .guardCase(_, let value, _, _),
        .throwStatement(let value, _, _),
        .returnExpression(let value, _, _):
        if checkExpr(value) { return true }
      case .labeledStatement(_, let inner, _, _):
        if checkStmts([inner]) { return true }
      case .returnVoid, .breakStatement, .continueStatement:
        break
      }
    }
    return false
  }

  static func plan(
    for program: SwiftSourceProgram, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct]
  ) throws -> SwiftReferencePlan? {
    var classOfVariable: [String: String] = [:]
    for variable in program.variables {
      if let name = directClass(of: variable, classes: classes) {
        classOfVariable[variable.name] = name
      }
    }
    var foundAlias = true
    while foundAlias {
      foundAlias = false
      for variable in program.variables where classOfVariable[variable.name] == nil {
        if let declared = variable.declaredType, case .optional(.named(let name)) = declared,
          classes[name] != nil
        {
          continue
        }
        if case .variable(let other) = variable.initial, let name = classOfVariable[other] {
          classOfVariable[variable.name] = name
          foundAlias = true
        }
      }
    }

    var needsHeap = false
    for declaration in classes.values {
      if declaration.fields.contains(where: {
        guard let type = classFieldType($0, classes: classes, structs: structs) else {
          return false
        }
        return containsClassReference(type, classes: classes, structs: structs)
      }) {
        needsHeap = true
      }
    }
    for declaration in structs.values where !declaration.isClass {
      if declaration.fields.contains(where: {
        containsClassReference($0.type, classes: classes, structs: structs)
      }) {
        needsHeap = true
      }
    }
    var stateClassNames = Set(classOfVariable.values)
    for variable in program.variables {
      if let declared = variable.declaredType {
        collectClassReferences(
          declared, classes: classes, structs: structs, into: &stateClassNames)
      }
    }
    for variable in program.variables {
      if isExportedClassVariable(variable, classes: classes) { continue }
      if let declared = variable.declaredType,
        containsClassReference(declared, classes: classes, structs: structs)
      {
        needsHeap = true
      }
      if case .variable(let other) = variable.initial, classOfVariable[other] != nil {
        needsHeap = true
      }
      if let initial = variable.initial,
        initial.references.contains(where: { classOfVariable[$0] != nil })
      {
        needsHeap = true
      }
      if classOfVariable[variable.name] == nil, let initial = variable.initial,
        containsClassConstruction(initial, classes: stateClassNames)
      {
        needsHeap = true
      }
    }

    let classVars = Set(classOfVariable.keys)
    let methodClassVars = classVars.union(["self"])
    for function in program.functions {
      if function.parameters.contains(where: {
        containsClassReference($0.type, classes: classes, structs: structs)
      })
        || (function.returnType.map {
          containsClassReference($0, classes: classes, structs: structs)
        } ?? false)
      {
        needsHeap = true
      }
      if containsClassConstruction(function.body, classes: stateClassNames)
        || containsClassAliasingOrIdentity(
          function.body, classVars: classVars, classes: classes, structs: structs)
      {
        needsHeap = true
      }
    }
    for className in stateClassNames {
      guard let declaration = classes[className] else { continue }
      if declaration.methods.contains(where: {
        containsClassConstruction($0.body, classes: stateClassNames)
          || containsClassAliasingOrIdentity(
            $0.body, classVars: methodClassVars, classes: classes, structs: structs)
      }) {
        needsHeap = true
      }
      if declaration.fields.contains(where: {
        containsClassConstruction($0.didSet, classes: stateClassNames)
          || containsClassConstruction($0.willSet, classes: stateClassNames)
          || containsClassAliasingOrIdentity(
            $0.didSet, classVars: methodClassVars, classes: classes, structs: structs)
          || containsClassAliasingOrIdentity(
            $0.willSet, classVars: methodClassVars, classes: classes, structs: structs)
      }) {
        needsHeap = true
      }
    }
    guard needsHeap else { return nil }

    var heapClasses = Set<String>()
    for variable in program.variables {
      if isExportedClassVariable(variable, classes: classes) { continue }
      if let name = classOfVariable[variable.name] {
        heapClasses.insert(name)
      }
      if let declared = variable.declaredType {
        collectClassReferences(
          declared, classes: classes, structs: structs, into: &heapClasses)
      }
    }
    for declaration in structs.values where !declaration.isClass {
      for field in declaration.fields {
        collectClassReferences(field.type, classes: classes, structs: structs, into: &heapClasses)
      }
    }
    var changed = true
    while changed {
      changed = false
      for name in Array(heapClasses) {
        guard let declaration = classes[name] else { continue }
        for field in declaration.fields {
          let before = heapClasses.count
          if let type = classFieldType(field, classes: classes, structs: structs) {
            collectClassReferences(
              type, classes: classes, structs: structs, into: &heapClasses)
          }
          if heapClasses.count != before { changed = true }
        }
      }
    }

    var usedNames = Set(program.variables.map(\.name))
    usedNames.formUnion(program.functions.map(\.name))
    var heapVariables: [String: String] = [:]
    for name in heapClasses.sorted() {
      var heapName = "TlaSwiftHeap_\(name)"
      var suffix = 2
      while usedNames.contains(heapName) {
        heapName = "TlaSwiftHeap_\(name)_\(suffix)"
        suffix += 1
      }
      usedNames.insert(heapName)
      heapVariables[name] = heapName
    }

    var heaps: [String: [(id: Int, fields: [SwiftSourceRecordField])]] = [:]
    var nextID: [String: Int] = [:]
    var variableIDs: [String: Int] = [:]
    var initialExpressions: [String: SwiftSourceExpr] = [:]
    var transformed: [SwiftSourceStateVariable] = []
    var stateVariableClasses: [String: String] = [:]

    for variable in program.variables {
      guard let className = classOfVariable[variable.name] else {
        let initial: SwiftSourceExpr?
        let isOptionalClassAlias: Bool
        if let declared = variable.declaredType, case .optional(.named(let name)) = declared,
          classes[name] != nil
        {
          isOptionalClassAlias = true
        } else {
          isOptionalClassAlias = false
        }
        if !isOptionalClassAlias, case .variable(let other)? = variable.initial,
          let copied = initialExpressions[other]
        {
          initial = copied
        } else {
          initial = variable.initial
        }
        if let initial { initialExpressions[variable.name] = initial }
        transformed.append(
          SwiftSourceStateVariable(
            name: variable.name, isMutable: variable.isMutable,
            declaredType: variable.declaredType, initial: initial, line: variable.line,
            column: variable.column))
        continue
      }
      stateVariableClasses[variable.name] = className
      let initial: SwiftSourceExpr
      if case .variable(let other) = variable.initial, classOfVariable[other] != nil {
        if let id = variableIDs[other] {
          variableIDs[variable.name] = id
          initial = .integer(SwiftSourceInteger(String(id)))
        } else {
          initial = .variable(other)
        }
      } else if case .call(let name, let arguments) = variable.initial, arguments.isEmpty,
        classes[name] != nil
      {
        guard let declaration = classes[name] else {
          throw SwiftSourceError(
            "unknown class '\(name)'", line: variable.line, column: variable.column)
        }
        var fields: [SwiftSourceRecordField] = []
        for field in declaration.fields {
          guard let value = field.initial else {
            throw SwiftSourceError(
              "class field '\(field.name)' needs an initial value", line: field.line,
              column: field.column)
          }
          fields.append(SwiftSourceRecordField(name: field.name, value: value))
        }
        let id = (nextID[className] ?? 0) + 1
        nextID[className] = id
        heaps[className, default: []].append((id, fields))
        variableIDs[variable.name] = id
        initial = .integer(SwiftSourceInteger(String(id)))
      } else if let declared = variable.declaredType, case .named(let name) = declared,
        classes[name] != nil
      {
        var fields: [SwiftSourceRecordField] = []
        if case .record(let entries) = variable.initial {
          fields = entries
        } else if let declaration = classes[name] {
          for field in declaration.fields {
            guard let value = field.initial else {
              throw SwiftSourceError(
                "class field '\(field.name)' needs an initial value", line: field.line,
                column: field.column)
            }
            fields.append(SwiftSourceRecordField(name: field.name, value: value))
          }
        }
        let id = (nextID[className] ?? 0) + 1
        nextID[className] = id
        heaps[className, default: []].append((id, fields))
        variableIDs[variable.name] = id
        initial = .integer(SwiftSourceInteger(String(id)))
      } else if let value = variable.initial {
        initial = value
      } else {
        throw SwiftSourceError(
          "state variable '\(variable.name)' needs an initial class instance", line: variable.line,
          column: variable.column)
      }
      initialExpressions[variable.name] = initial
      transformed.append(
        SwiftSourceStateVariable(
          name: variable.name, isMutable: variable.isMutable,
          declaredType: .named(className), initial: initial, line: variable.line,
          column: variable.column))
    }

    for className in heapClasses.sorted() {
      let entries = (heaps[className] ?? []).map { instance in
        SwiftSourceDictionaryEntry(
          key: .integer(SwiftSourceInteger(String(instance.id))),
          value: .record(instance.fields))
      }
      transformed.append(
        SwiftSourceStateVariable(
          name: heapVariables[className]!, isMutable: true,
          declaredType: .dictionary(.int, .named(className)),
          initial: .dictionaryLiteral(entries), line: 1, column: 1))
    }

    let needsCanonicalization =
      heapClasses.contains(where: { className in
        let hasWeak = classes[className]?.fields.contains(where: \.isWeak) == true
        return hasWeak
          || program.functions.contains {
            containsClassConstruction($0.body, classes: [className])
          }
      })
    return SwiftReferencePlan(
      classes: heapClasses, heapVariables: heapVariables,
      stateVariableClasses: stateVariableClasses, variableIDs: variableIDs,
      needsCanonicalization: needsCanonicalization, variables: transformed)
  }
}
