struct SwiftSourceInteger: Equatable, ExpressibleByIntegerLiteral, CustomStringConvertible {
  let text: String

  init(integerLiteral value: Int) {
    self.text = String(value)
  }

  init(_ text: String) {
    self.text = text
  }

  var description: String { text }

  var int64Value: Int64? { Int64(text) }
  var uint64Value: UInt64? { UInt64(text) }

  static func negated(_ value: SwiftSourceInteger) -> SwiftSourceInteger {
    value.text.hasPrefix("-")
      ? SwiftSourceInteger(String(value.text.dropFirst()))
      : SwiftSourceInteger("-" + value.text)
  }
}

struct SwiftSourceCallArgument: Equatable {
  let label: String?
  let value: SwiftSourceExpr
}

struct SwiftSourceRecordField: Equatable {
  let name: String
  let value: SwiftSourceExpr
}

struct SwiftSourceDictionaryEntry: Equatable {
  let key: SwiftSourceExpr
  let value: SwiftSourceExpr
}

enum SwiftSourceCollectionKind: Equatable {
  case array
  case set
  case dictionary
}

enum SwiftSourceClosureOperation: Equatable {
  case map
  case filter
  case contains
  case allSatisfy
  case first
  case firstIndex
  case count
  case min
  case max
  case reduce
  case sorted
}

indirect enum SwiftSourceExpr: Equatable {
  case integer(SwiftSourceInteger)
  case boolean(Bool)
  case string(String)
  case variable(String)
  case not(SwiftSourceExpr)
  case negate(SwiftSourceExpr)
  case binary(String, SwiftSourceExpr, SwiftSourceExpr)
  case choose(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr)
  case call(String, [SwiftSourceCallArgument])
  case member(SwiftSourceExpr, String)
  case enumCase(String?, String)
  case enumCaseValue(String?, String, [SwiftSourceCallArgument])
  case enumTag(SwiftSourceExpr)
  case enumPayload(SwiftSourceExpr, String, String)
  case tuple([SwiftSourceExpr])
  case record([SwiftSourceRecordField])
  case nilLiteral
  case awaitExpression(SwiftSourceExpr)
  case modelValue(String)
  case update(SwiftSourceExpr, [String], SwiftSourceExpr)
  case mapUpdate(SwiftSourceExpr, SwiftSourceExpr, [String], SwiftSourceExpr)
  case mapAdd(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr)
  case methodCall(SwiftSourceExpr, String, [SwiftSourceCallArgument])
  case closure(parameters: [String], body: SwiftSourceExpr)
  case collectionClosure(
    operation: SwiftSourceClosureOperation, base: SwiftSourceExpr, initial: SwiftSourceExpr?,
    kind: SwiftSourceCollectionKind, parameters: [String], body: SwiftSourceExpr)
  case subscriptAccess(SwiftSourceExpr, SwiftSourceExpr)
  case dictionaryRead(SwiftSourceExpr, SwiftSourceExpr)
  case forceUnwrap(SwiftSourceExpr)
  case collectionLiteral([SwiftSourceExpr])
  case dictionaryLiteral([SwiftSourceDictionaryEntry])
  case arrayLiteral([SwiftSourceExpr])
  case setLiteral([SwiftSourceExpr])
  case dictionaryValueLiteral([SwiftSourceDictionaryEntry])
  case collectionCount(SwiftSourceExpr, SwiftSourceCollectionKind)
  case collectionIsEmpty(SwiftSourceExpr, SwiftSourceCollectionKind)
  case arrayAppend(SwiftSourceExpr, SwiftSourceExpr)
  case arrayConcat(SwiftSourceExpr, SwiftSourceExpr)
  case arrayInsertAt(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr)
  case arrayRemoveAt(SwiftSourceExpr, SwiftSourceExpr)
  case arrayHead(SwiftSourceExpr)
  case arrayTail(SwiftSourceExpr)
  case arrayLast(SwiftSourceExpr)
  case arrayDropLast(SwiftSourceExpr)
  case arrayUpdate(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr)
  case dictionaryUpdate(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr)
  case dictionaryRemove(SwiftSourceExpr, SwiftSourceExpr)
  case dictionaryKeys(SwiftSourceExpr)
  case dictionaryValues(SwiftSourceExpr)
  case setInsert(SwiftSourceExpr, SwiftSourceExpr)
  case setRemove(SwiftSourceExpr, SwiftSourceExpr)
  case arrayContains(SwiftSourceExpr, SwiftSourceExpr)
  case setContains(SwiftSourceExpr, SwiftSourceExpr)
  case setConversion(SwiftSourceExpr, SwiftSourceCollectionKind)
  case stringLength(SwiftSourceExpr)
  case stringHasPrefix(SwiftSourceExpr, SwiftSourceExpr)
  case stringHasSuffix(SwiftSourceExpr, SwiftSourceExpr)
  case stringConcat(SwiftSourceExpr, SwiftSourceExpr)
  case stringValue(SwiftSourceExpr)
  case setUnion(SwiftSourceExpr, SwiftSourceExpr)
  case setIntersection(SwiftSourceExpr, SwiftSourceExpr)
  case setSubtracting(SwiftSourceExpr, SwiftSourceExpr)
  case setSubset(SwiftSourceExpr, SwiftSourceExpr)
  case arraySlice(SwiftSourceExpr, SwiftSourceExpr, SwiftSourceExpr, Bool)
  case arrayPrefix(SwiftSourceExpr, SwiftSourceExpr)
  case arraySuffix(SwiftSourceExpr, SwiftSourceExpr)
  case arrayDropFirst(SwiftSourceExpr, SwiftSourceExpr)
  case arrayDropLastCount(SwiftSourceExpr, SwiftSourceExpr)
  case intRange(lower: SwiftSourceExpr, upper: SwiftSourceExpr, inclusive: Bool, indexName: String)
}

extension SwiftSourceExpr {
  var references: Set<String> {
    switch self {
    case .integer, .boolean, .string: return []
    case .variable(let name): return [name]
    case .not(let value), .negate(let value), .awaitExpression(let value): return value.references
    case .binary(_, let lhs, let rhs): return lhs.references.union(rhs.references)
    case .choose(let condition, let then, let otherwise):
      return condition.references.union(then.references).union(otherwise.references)
    case .call(_, let arguments):
      return arguments.reduce(into: Set<String>()) { $0.formUnion($1.value.references) }
    case .member(let base, _):
      return base.references
    case .enumCase, .nilLiteral, .modelValue:
      return []
    case .enumCaseValue(_, _, let arguments):
      return arguments.reduce(into: Set<String>()) { $0.formUnion($1.value.references) }
    case .enumTag(let base), .enumPayload(let base, _, _):
      return base.references
    case .tuple(let elements):
      return elements.reduce(into: Set<String>()) { $0.formUnion($1.references) }
    case .record(let fields):
      return fields.reduce(into: Set<String>()) { $0.formUnion($1.value.references) }
    case .update(let base, _, let value):
      return base.references.union(value.references)
    case .mapUpdate(let base, let key, _, let value):
      return base.references.union(key.references).union(value.references)
    case .mapAdd(let base, let key, let value):
      return base.references.union(key.references).union(value.references)
    case .methodCall(let base, _, let arguments):
      return arguments.reduce(into: base.references) { $0.formUnion($1.value.references) }
    case .closure(_, let body):
      return body.references
    case .collectionClosure(_, let base, let initial, _, let parameters, let body):
      return base.references.union(initial?.references ?? []).union(
        body.references.subtracting(parameters))
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
      return base.references.union(index.references)
    case .forceUnwrap(let value):
      return value.references
    case .collectionLiteral(let elements), .arrayLiteral(let elements), .setLiteral(let elements):
      return elements.reduce(into: Set<String>()) { $0.formUnion($1.references) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.reduce(into: Set<String>()) {
        $0.formUnion($1.key.references)
        $0.formUnion($1.value.references)
      }
    case .collectionCount(let base, _), .collectionIsEmpty(let base, _), .arrayHead(let base),
      .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base):
      return base.references
    case .arrayAppend(let base, let value), .setInsert(let base, let value),
      .setRemove(let base, let value), .arrayContains(let base, let value),
      .setContains(let base, let value):
      return base.references.union(value.references)
    case .arrayConcat(let base, let value), .stringConcat(let base, let value),
      .stringHasPrefix(let base, let value), .stringHasSuffix(let base, let value):
      return base.references.union(value.references)
    case .arrayInsertAt(let base, let index, let value):
      return base.references.union(index.references).union(value.references)
    case .arrayRemoveAt(let base, let index):
      return base.references.union(index.references)
    case .stringLength(let base), .stringValue(let base):
      return base.references
    case .setConversion(let base, _):
      return base.references
    case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
      return lhs.references.union(rhs.references)
    case .arraySlice(let base, let lower, let upper, _):
      return base.references.union(lower.references).union(upper.references)
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length):
      return base.references.union(length.references)
    case .intRange(let lower, let upper, _, _):
      return lower.references.union(upper.references)
    case .arrayUpdate(let base, let index, let value):
      return base.references.union(index.references).union(value.references)
    case .dictionaryUpdate(let base, let key, let value):
      return base.references.union(key.references).union(value.references)
    case .dictionaryRemove(let base, let key):
      return base.references.union(key.references)
    case .dictionaryKeys(let base), .dictionaryValues(let base):
      return base.references
    }
  }

  func contract() -> ContractExpression {
    switch self {
    case .integer(let value):
      return ContractExpression.integerText(value.text)
    case .boolean(let value):
      return ContractExpression(booleanLiteral: value)
    case .string(let value):
      return ContractExpression(stringLiteral: value)
    case .variable(let name):
      return .variable(name)
    case .not(let value):
      return !value.contract()
    case .negate(let value):
      return ContractExpression(integerLiteral: 0) - value.contract()
    case .binary(let operation, let lhs, let rhs):
      let left = lhs.contract()
      let right = rhs.contract()
      switch operation {
      case "+": return left + right
      case "-": return left - right
      case "*": return left * right
      case "/": return ContractExpression.swiftDivide(left, right)
      case "%": return ContractExpression.swiftRemainder(left, right)
      case "&": return ContractExpression.bitwiseAnd(left, right)
      case "|": return ContractExpression.bitwiseOr(left, right)
      case "^": return ContractExpression.bitwiseXor(left, right)
      case "~": return ContractExpression.bitwiseNot(left)
      case "<<": return ContractExpression.bitwiseShiftLeft(left, right)
      case ">>": return ContractExpression.bitwiseShiftRight(left, right)
      case "==": return left == right
      case "!=": return left != right
      case "<": return left < right
      case ">": return left > right
      case "<=": return left <= right
      case ">=": return left >= right
      case "&&": return left && right
      case "||": return left || right
      default: preconditionFailure("Unknown Swift source operator \(operation)")
      }
    case .choose(let condition, let then, let otherwise):
      return condition.contract().choose(then: then.contract(), else: otherwise.contract())
    case .call(let name, _):
      preconditionFailure("Unresolved helper call \(name)")
    case .member(let base, let field):
      return base.contract().field(field)
    case .enumCase(_, let name):
      return ContractExpression(stringLiteral: name)
    case .enumCaseValue:
      preconditionFailure("Unresolved enum value")
    case .enumTag, .enumPayload:
      preconditionFailure("Unresolved enum payload access")
    case .tuple(let elements):
      return ContractExpression.tuple(elements.map { $0.contract() })
    case .record(let fields):
      return ContractExpression.record(fields.map { ($0.name, $0.value.contract()) })
    case .awaitExpression(let value):
      return value.contract()
    case .nilLiteral:
      preconditionFailure("Unresolved nil literal")
    case .modelValue(let name):
      return ContractExpression.modelValue(name)
    case .update(let base, let path, let value):
      return base.contract().update(path: path, to: value.contract())
    case .mapUpdate(let base, let key, let path, let value):
      return base.contract().mapUpdate(key.contract(), path: path, to: value.contract())
    case .mapAdd(let base, let key, let value):
      return base.contract().mapAdd(key.contract(), value.contract())
    case .methodCall(let name, _, _):
      preconditionFailure("Unresolved method call \(name)")
    case .closure:
      preconditionFailure("Unresolved closure")
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters, let body):
      return ContractExpression.closureOperation(
        operation, base: base.contract(), initial: initial?.contract(), kind: kind,
        parameters: parameters, body: body.contract())
    case .subscriptAccess(let base, let index):
      return base.contract().subscripted(index.contract())
    case .dictionaryRead(let base, let key):
      return base.contract().dictionaryRead(key.contract())
    case .forceUnwrap(let value):
      return value.contract().forceUnwrap()
    case .collectionLiteral, .dictionaryLiteral:
      preconditionFailure("Unresolved collection literal")
    case .arrayLiteral(let elements):
      return ContractExpression.array(elements.map { $0.contract() })
    case .setLiteral(let elements):
      return ContractExpression.set(elements.map { $0.contract() })
    case .dictionaryValueLiteral(let entries):
      return ContractExpression.dictionary(
        entries.map { ($0.key.contract(), $0.value.contract()) })
    case .setConversion(let base, let kind):
      return ContractExpression.setConversion(base.contract(), kind: kind)
    case .collectionCount(let base, let kind):
      switch kind {
      case .array: return base.contract().arrayCount()
      case .set: return base.contract().setCount()
      case .dictionary: return base.contract().dictionaryCount()
      }
    case .collectionIsEmpty(let base, let kind):
      let count: ContractExpression
      switch kind {
      case .array: count = base.contract().arrayCount()
      case .set: count = base.contract().setCount()
      case .dictionary: count = base.contract().dictionaryCount()
      }
      return count == ContractExpression(integerLiteral: 0)
    case .arrayAppend(let base, let value):
      return base.contract().appending(value.contract())
    case .arrayConcat(let base, let value):
      return base.contract().arrayConcatenating(value.contract())
    case .arrayInsertAt(let base, let index, let value):
      return base.contract().arrayInserting(value.contract(), at: index.contract())
    case .arrayRemoveAt(let base, let index):
      return base.contract().arrayRemoving(at: index.contract())
    case .arrayHead(let base):
      return base.contract().head()
    case .arrayTail(let base):
      return base.contract().tail()
    case .arrayLast(let base):
      return base.contract().last()
    case .arrayDropLast(let base):
      return base.contract().droppingLast()
    case .arrayUpdate(let base, let index, let value):
      return base.contract().arrayUpdate(index.contract(), to: value.contract())
    case .dictionaryUpdate(let base, let key, let value):
      return base.contract().subscriptUpdate(key.contract(), to: value.contract())
    case .dictionaryRemove(let base, let key):
      return base.contract().dictionaryRemoving(key.contract())
    case .dictionaryKeys(let base):
      return base.contract().dictionaryKeys()
    case .dictionaryValues(let base):
      return base.contract().dictionaryValues()
    case .setInsert(let base, let value):
      return base.contract().inserting(value.contract())
    case .setRemove(let base, let value):
      return base.contract().removing(value.contract())
    case .arrayContains(let base, let value):
      return base.contract().containsElement(value.contract())
    case .setContains(let base, let value):
      return base.contract().containsMember(value.contract())
    case .stringLength(let base):
      return base.contract().stringLength()
    case .stringHasPrefix(let base, let prefix):
      return base.contract().stringHasPrefix(prefix.contract())
    case .stringHasSuffix(let base, let suffix):
      return base.contract().stringHasSuffix(suffix.contract())
    case .stringConcat(let lhs, let rhs):
      return lhs.contract().stringConcatenating(rhs.contract())
    case .stringValue(let value):
      return value.contract().stringValue()
    case .setUnion(let lhs, let rhs):
      return lhs.contract().setUnion(rhs.contract())
    case .setIntersection(let lhs, let rhs):
      return lhs.contract().setIntersection(rhs.contract())
    case .setSubtracting(let lhs, let rhs):
      return lhs.contract().setSubtracting(rhs.contract())
    case .setSubset(let lhs, let rhs):
      return lhs.contract().isSubset(rhs.contract())
    case .arraySlice(let base, let lower, let upper, let inclusive):
      return base.contract().arraySlice(
        lower: lower.contract(), upper: upper.contract(), inclusive: inclusive)
    case .arrayPrefix(let base, let length):
      return base.contract().arrayPrefix(length.contract())
    case .arraySuffix(let base, let length):
      return base.contract().arraySuffix(length.contract())
    case .arrayDropFirst(let base, let count):
      return base.contract().arrayDropFirst(count.contract())
    case .arrayDropLastCount(let base, let count):
      return base.contract().arrayDropLastCount(count.contract())
    case .intRange(let lower, let upper, let inclusive, let indexName):
      return ContractExpression.intRange(
        lower: lower.contract(), upper: upper.contract(), inclusive: inclusive, indexName: indexName
      )
    }
  }
}
