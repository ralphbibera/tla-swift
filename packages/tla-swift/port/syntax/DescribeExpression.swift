func describeLocation(_ expression: Expression) -> String {
  "line \(expression.location.line), column \(expression.location.column)"
}

func describeRange(_ expression: Expression) -> String {
  expression.location.range.map(formatRange) ?? describeLocation(expression)
}

func describeNode(_ expression: Expression) -> String {
  expression.kind == .number
    ? expression.text ?? getNumberText(expression.value) : describeRange(expression)
}
