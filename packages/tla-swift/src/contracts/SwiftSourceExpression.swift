struct SwiftSourceCallArgument: Equatable {
  let label: String?
  let value: SwiftSourceExpr
}

struct SwiftSourceRecordField: Equatable {
  let name: String
  let value: SwiftSourceExpr
}

indirect enum SwiftSourceExpr: Equatable {
  case integer(Int32)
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
  case tuple([SwiftSourceExpr])
  case record([SwiftSourceRecordField])
  case nilLiteral
  case modelValue(String)
  case update(SwiftSourceExpr, [String], SwiftSourceExpr)
}

extension SwiftSourceExpr {
  var references: Set<String> {
    switch self {
    case .integer, .boolean, .string: return []
    case .variable(let name): return [name]
    case .not(let value), .negate(let value): return value.references
    case .binary(_, let lhs, let rhs): return lhs.references.union(rhs.references)
    case .choose(let condition, let then, let otherwise):
      return condition.references.union(then.references).union(otherwise.references)
    case .call(_, let arguments):
      return arguments.reduce(into: Set<String>()) { $0.formUnion($1.value.references) }
    case .member(let base, _):
      return base.references
    case .enumCase, .nilLiteral, .modelValue:
      return []
    case .tuple(let elements):
      return elements.reduce(into: Set<String>()) { $0.formUnion($1.references) }
    case .record(let fields):
      return fields.reduce(into: Set<String>()) { $0.formUnion($1.value.references) }
    case .update(let base, _, let value):
      return base.references.union(value.references)
    }
  }

  func contract() -> ContractExpression {
    switch self {
    case .integer(let value):
      return ContractExpression(integerLiteral: value)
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
      case "/": return left / right
      case "%": return left % right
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
    case .tuple(let elements):
      return ContractExpression.tuple(elements.map { $0.contract() })
    case .record(let fields):
      return ContractExpression.record(fields.map { ($0.name, $0.value.contract()) })
    case .nilLiteral:
      preconditionFailure("Unresolved nil literal")
    case .modelValue(let name):
      return ContractExpression.modelValue(name)
    case .update(let base, let path, let value):
      return base.contract().update(path: path, to: value.contract())
    }
  }
}
