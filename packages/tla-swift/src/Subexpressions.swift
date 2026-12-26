/// Selector resolution for TLA+ subexpression references such as `Op!1`,
/// `M!Op!2` and `L!G(1)!1`.
struct Subexpressions {
  /// Splits the trailing numeric operand selector off a name expression's parts.
  static func trailingOperand(_ parts: [NamePart]) -> (base: [NamePart], index: Int)? {
    guard parts.count > 1, let last = parts.last, let index = Int(last.name), index > 0,
      last.arguments.isEmpty
    else { return nil }
    return (Array(parts.dropLast()), index)
  }

  /// Returns the operand selected by a 1-based index, preserving any
  /// substitution wrapper around the expression.
  static func operand(of expression: Expression, index: Int) -> Expression? {
    let body = expression.operation == .substitution ? expression.arguments[0] : expression
    guard index > 0, index <= body.arguments.count else { return nil }
    let selected = body.arguments[index - 1]
    if expression.operation == .substitution {
      let wrapped = Expression(.substitution, [selected], at: selected.location)
      wrapped.substitutions = expression.substitutions
      return wrapped
    }
    return selected
  }

  static func select(_ expression: Expression, inside body: Expression, index: Int) -> Expression? {
    guard let selected = operand(of: body, index: index) else { return nil }
    let wrapped = Expression(.substitution, [selected], at: selected.location)
    wrapped.substitutions = body.substitutions
    return wrapped
  }
}
