/// Selector resolution for TLA+ subexpression references such as `Op!1`,
/// `M!Op!2`, `Op!l!1` and labels reached through LET clauses.
struct Subexpressions {
  static func isOperandName(_ name: String) -> Int? {
    guard let index = Int(name), index > 0 else { return nil }
    return index
  }

  /// Splits the trailing numeric operand selector off a name expression's parts.
  static func trailingOperand(_ parts: [NamePart]) -> (base: [NamePart], index: Int)? {
    guard parts.count > 1, let last = parts.last, let index = isOperandName(last.name),
      index > 0, last.arguments.isEmpty
    else { return nil }
    return (Array(parts.dropLast()), index)
  }

  static func unwrap(_ expression: Expression) -> (body: Expression, substitutions: [(Symbol, Expression)]) {
    var body = expression
    var substitutions: [(Symbol, Expression)] = []
    while body.operation == .substitution || body.operation == .label {
      if body.operation == .substitution {
        substitutions.append(contentsOf: body.substitutions)
        body = body.arguments[0]
      } else {
        body = body.arguments[0]
      }
    }
    return (body, substitutions)
  }

  static func plainOperand(of expression: Expression, index: Int) -> Expression? {
    let body = unwrap(expression).body
    guard index > 0, index <= body.arguments.count else { return nil }
    return body.arguments[index - 1]
  }

  /// Returns the operand selected by a 1-based index, preserving any
  /// substitution wrapper around the expression.
  static func operand(of expression: Expression, index: Int) -> Expression? {
    let unwrapped = unwrap(expression)
    guard index > 0, index <= unwrapped.body.arguments.count else { return nil }
    let selected = unwrapped.body.arguments[index - 1]
    if expression.operation == .substitution || !unwrapped.substitutions.isEmpty {
      let wrapped = Expression(.substitution, [selected], at: selected.location)
      wrapped.substitutions = unwrapped.substitutions
      return wrapped
    }
    return selected
  }

  static func findLabel(_ expression: Expression, named name: String) -> Expression? {
    if expression.operation == .label {
      if expression.text == name { return expression.arguments[0] }
      return findLabel(expression.arguments[0], named: name)
    }
    if expression.operation == .letIn {
      return findLabel(expression.arguments[0], named: name)
    }
    for argument in expression.arguments {
      if let found = findLabel(argument, named: name) { return found }
    }
    if let other = expression.other, let found = findLabel(other, named: name) {
      return found
    }
    for bound in expression.bounds {
      if let domain = bound.domain, let found = findLabel(domain, named: name) {
        return found
      }
    }
    return nil
  }

  static func findLetDefinition(_ expression: Expression, named name: String) -> Symbol? {
    if expression.operation == .letIn {
      if let symbol = expression.definedSymbols.first(where: { $0.name == name }) {
        return symbol
      }
      for symbol in expression.definedSymbols {
        if let definition = symbol.definition,
          let found = findLetDefinition(definition.body, named: name)
        {
          return found
        }
      }
      return findLetDefinition(expression.arguments[0], named: name)
    }
    for argument in expression.arguments {
      if let found = findLetDefinition(argument, named: name) { return found }
    }
    return nil
  }

  static func select(_ expression: Expression, inside body: Expression, index: Int) -> Expression? {
    guard let selected = operand(of: body, index: index) else { return nil }
    let wrapped = Expression(.substitution, [selected], at: selected.location)
    wrapped.substitutions = body.substitutions
    return wrapped
  }
}
