/// Compiles a Swift expression used by a check into a formula that is false where the
/// expression would trap, so the checker reports an invariant violation with a trace.
enum SwiftSourceCheckExpression {
  private struct Checked {
    let value: ContractExpression
    let guardExpression: ContractExpression
  }

  private static let alwaysTrue = ContractExpression(booleanLiteral: true)
  private static let alwaysFalse = ContractExpression(booleanLiteral: false)

  private static func combine(_ expressions: [ContractExpression]) -> ContractExpression {
    expressions.dropFirst().reduce(expressions[0]) { $0 && $1 }
  }

  private static func conjoin(_ left: ContractExpression, _ right: ContractExpression)
    -> ContractExpression
  {
    if left.text == "TRUE" { return right }
    if right.text == "TRUE" { return left }
    return left && right
  }

  private static func guarded(
    _ body: ContractExpression, _ guardExpression: ContractExpression
  ) -> ContractExpression {
    if guardExpression.text == "TRUE" { return body }
    return ContractExpression(text: "(IF \(guardExpression.text) THEN \(body.text) ELSE FALSE)")
  }

  private static func value(_ expression: SwiftSourceExpr) -> Checked {
    switch expression {
    case .not(let inner):
      let checked = value(inner)
      return Checked(value: !checked.value, guardExpression: checked.guardExpression)
    case .negate(let inner):
      let checked = value(inner)
      return Checked(
        value: ContractExpression(integerLiteral: 0) - checked.value,
        guardExpression: checked.guardExpression)
    case .binary(let operation, let lhs, let rhs):
      let left = value(lhs)
      let right = value(rhs)
      if operation == "&&" {
        let shortValue = ContractExpression(
          text: "(IF \(left.value.text) THEN \(right.value.text) ELSE FALSE)",
          references: left.value.references.union(right.value.references))
        let rightGuard =
          right.guardExpression.text == "TRUE"
          ? alwaysTrue
          : ContractExpression(
            text: "(IF \(left.value.text) THEN \(right.guardExpression.text) ELSE TRUE)",
            references: left.value.references.union(right.guardExpression.references))
        return Checked(
          value: shortValue, guardExpression: conjoin(left.guardExpression, rightGuard))
      }
      if operation == "||" {
        let shortValue = ContractExpression(
          text: "(IF \(left.value.text) THEN TRUE ELSE \(right.value.text))",
          references: left.value.references.union(right.value.references))
        let rightGuard =
          right.guardExpression.text == "TRUE"
          ? alwaysTrue
          : ContractExpression(
            text: "(IF \(left.value.text) THEN TRUE ELSE \(right.guardExpression.text))",
            references: left.value.references.union(right.guardExpression.references))
        return Checked(
          value: shortValue, guardExpression: conjoin(left.guardExpression, rightGuard))
      }
      let guardExpression = conjoin(left.guardExpression, right.guardExpression)
      switch operation {
      case "+": return Checked(value: left.value + right.value, guardExpression: guardExpression)
      case "-": return Checked(value: left.value - right.value, guardExpression: guardExpression)
      case "*": return Checked(value: left.value * right.value, guardExpression: guardExpression)
      case "/":
        return Checked(
          value: ContractExpression.swiftDivide(left.value, right.value),
          guardExpression: conjoin(
            guardExpression, right.value != ContractExpression(integerLiteral: 0)))
      case "%":
        return Checked(
          value: ContractExpression.swiftRemainder(left.value, right.value),
          guardExpression: conjoin(
            guardExpression, right.value != ContractExpression(integerLiteral: 0)))
      case "==": return Checked(value: left.value == right.value, guardExpression: guardExpression)
      case "!=": return Checked(value: left.value != right.value, guardExpression: guardExpression)
      case "<": return Checked(value: left.value < right.value, guardExpression: guardExpression)
      case ">": return Checked(value: left.value > right.value, guardExpression: guardExpression)
      case "<=": return Checked(value: left.value <= right.value, guardExpression: guardExpression)
      case ">=": return Checked(value: left.value >= right.value, guardExpression: guardExpression)
      default: return Checked(value: expression.contract(), guardExpression: alwaysTrue)
      }
    case .choose(let condition, let then, let otherwise):
      let c = value(condition)
      let t = value(then)
      let o = value(otherwise)
      let branchGuard = (c.value && t.guardExpression) || (!c.value && o.guardExpression)
      return Checked(
        value: c.value.choose(then: t.value, else: o.value),
        guardExpression: conjoin(c.guardExpression, branchGuard))
    case .member(let base, let field):
      let checked = value(base)
      return Checked(value: checked.value.field(field), guardExpression: checked.guardExpression)
    case .tuple(let elements):
      let checked = elements.map(value)
      return Checked(
        value: ContractExpression.tuple(checked.map(\.value)),
        guardExpression: checked.map(\.guardExpression).reduce(alwaysTrue, conjoin))
    case .record(let fields):
      let checked = fields.map { ($0.name, value($0.value)) }
      return Checked(
        value: ContractExpression.record(checked.map { ($0.0, $0.1.value) }),
        guardExpression: checked.map(\.1.guardExpression).reduce(alwaysTrue, conjoin))
    case .update(let base, let path, let newValue):
      let b = value(base)
      let v = value(newValue)
      return Checked(
        value: b.value.update(path: path, to: v.value),
        guardExpression: conjoin(b.guardExpression, v.guardExpression))
    case .mapUpdate(let base, let key, let path, let newValue):
      let b = value(base)
      let k = value(key)
      let v = value(newValue)
      let valid = k.value.isIn("DOMAIN \(b.value.text)")
      return Checked(
        value: b.value.mapUpdate(k.value, path: path, to: v.value),
        guardExpression: conjoin(
          conjoin(b.guardExpression, k.guardExpression), conjoin(valid, v.guardExpression)))
    case .mapAdd(let base, let key, let newValue):
      let b = value(base)
      let k = value(key)
      let v = value(newValue)
      return Checked(
        value: b.value.mapAdd(k.value, v.value),
        guardExpression: conjoin(conjoin(b.guardExpression, k.guardExpression), v.guardExpression))
    case .subscriptAccess(let base, let index):
      let b = value(base)
      let i = value(index)
      let valid = i.value.isIn("DOMAIN \(b.value.text)")
      return Checked(
        value: b.value.subscripted(i.value),
        guardExpression: conjoin(conjoin(b.guardExpression, i.guardExpression), valid))
    case .dictionaryRead(let base, let key):
      let b = value(base)
      let k = value(key)
      return Checked(
        value: b.value.dictionaryRead(k.value),
        guardExpression: conjoin(b.guardExpression, k.guardExpression))
    case .forceUnwrap(let inner):
      let checked = value(inner)
      return Checked(
        value: checked.value,
        guardExpression: conjoin(
          checked.guardExpression, checked.value != ContractExpression.modelValue("Null")))
    case .arrayHead(let base):
      let b = value(base)
      let guardExpression = conjoin(
        b.guardExpression, b.value.arrayCount() > ContractExpression(integerLiteral: 0))
      return Checked(value: b.value.head(), guardExpression: guardExpression)
    case .arrayLast(let base):
      let b = value(base)
      let guardExpression = conjoin(
        b.guardExpression, b.value.arrayCount() > ContractExpression(integerLiteral: 0))
      return Checked(value: b.value.last(), guardExpression: guardExpression)
    case .arrayTail(let base):
      let b = value(base)
      let guardExpression = conjoin(
        b.guardExpression, b.value.arrayCount() > ContractExpression(integerLiteral: 0))
      return Checked(value: b.value.tail(), guardExpression: guardExpression)
    case .arrayDropLast(let base):
      let b = value(base)
      let guardExpression = conjoin(
        b.guardExpression, b.value.arrayCount() > ContractExpression(integerLiteral: 0))
      return Checked(value: b.value.droppingLast(), guardExpression: guardExpression)
    case .arrayUpdate(let base, let index, let newValue):
      let b = value(base)
      let i = value(index)
      let v = value(newValue)
      let valid =
        (i.value >= ContractExpression(integerLiteral: 0))
        && (i.value < b.value.arrayCount())
      return Checked(
        value: b.value.arrayUpdate(i.value, to: v.value),
        guardExpression:
          conjoin(conjoin(b.guardExpression, i.guardExpression), conjoin(v.guardExpression, valid)))
    case .arrayAppend(let base, let newValue):
      let b = value(base)
      let v = value(newValue)
      return Checked(
        value: b.value.appending(v.value),
        guardExpression: conjoin(b.guardExpression, v.guardExpression))
    case .arrayContains(let base, let item):
      let b = value(base)
      let i = value(item)
      return Checked(
        value: b.value.containsElement(i.value),
        guardExpression: conjoin(b.guardExpression, i.guardExpression))
    case .setInsert(let base, let item):
      let b = value(base)
      let i = value(item)
      return Checked(
        value: b.value.inserting(i.value),
        guardExpression: conjoin(b.guardExpression, i.guardExpression))
    case .setRemove(let base, let item):
      let b = value(base)
      let i = value(item)
      return Checked(
        value: b.value.removing(i.value),
        guardExpression: conjoin(b.guardExpression, i.guardExpression))
    case .setContains(let base, let item):
      let b = value(base)
      let i = value(item)
      return Checked(
        value: b.value.containsMember(i.value),
        guardExpression: conjoin(b.guardExpression, i.guardExpression))
    case .collectionCount(let base, _):
      let b = value(base)
      return Checked(value: b.value.arrayCount(), guardExpression: b.guardExpression)
    case .collectionIsEmpty(let base, _):
      let b = value(base)
      return Checked(
        value: b.value.arrayCount() == ContractExpression(integerLiteral: 0),
        guardExpression: b.guardExpression)
    default:
      return Checked(value: expression.contract(), guardExpression: alwaysTrue)
    }
  }

  static func assertion(for expression: SwiftSourceExpr) -> ContractExpression {
    let checked = value(expression)
    return guarded(checked.value == checked.value, checked.guardExpression)
  }

  static func predicate(for expression: SwiftSourceExpr) -> ContractExpression {
    let checked = value(expression)
    return guarded(checked.value, checked.guardExpression)
  }
}
