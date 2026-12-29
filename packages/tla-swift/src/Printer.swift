/// tla-ts src/printer.ts, lines 1-361
import Foundation

private let prefixOperators = OrderedMap<String, (text: String, precedence: Int)>([
  (key: "~", value: (text: "~", precedence: 4)),
  (key: "-.", value: (text: "-", precedence: 12)),
  (key: "DOMAIN", value: (text: "DOMAIN ", precedence: 9)),
  (key: "SUBSET", value: (text: "SUBSET ", precedence: 8)),
  (key: "UNION", value: (text: "UNION ", precedence: 8)),
])

private let junctionPrecedence = 3

private let product = (low: 10, high: 13)

func printerFormatString(_ value: String) -> String {
  let units = Array(value.utf16)
  let length = units.count
  var start = 0
  var escaped = ""
  for index in 0..<length {
    let code = units[index]
    if code > 34 {
      if code != 92 { continue }
      escaped += "\(String(decoding: units[start..<index], as: UTF16.self))\\\\"
      start = index + 1
      continue
    }
    var replacement: String?
    if code == 34 {
      replacement = "\\\""
    } else if code == 10 {
      replacement = "\\n"
    } else if code == 9 {
      replacement = "\\t"
    } else if code == 13 {
      replacement = "\\r"
    } else if code == 12 {
      replacement = "\\f"
    }
    if let replacement {
      escaped += String(decoding: units[start..<index], as: UTF16.self) + replacement
      start = index + 1
    }
  }
  return start == 0
    ? "\"\(value)\"" : "\"\(escaped)\(String(decoding: units[start...], as: UTF16.self))\""
}

private enum PrintFragment {
  case text(String)
  case lines([String])
}

private func join(_ parts: [PrintFragment], _ separator: String = "") -> [String] {
  var lines = [""]
  for index in parts.indices {
    let part = parts[index]
    let last = lines.count - 1
    if index > 0 { lines[last] += separator }
    switch part {
    case .text(let part):
      lines[last] += part
      continue
    case .lines(let part):
      let padding = part.count > 1 ? String(repeating: " ", count: lines[last].utf16.count) : ""
      lines[last] += getItem(part, 0) ?? "undefined"
      for line in part.indices.dropFirst() { lines.append(padding + part[line]) }
    }
  }
  return lines
}

private func getInfix(_ expression: Expression) -> InfixOperator? {
  expression.kind == .apply && expression.args.count == 2
    ? infixOperators[expression.operatorName!]
    : nil
}

private func getPrefix(_ expression: Expression) -> (text: String, precedence: Int)? {
  expression.kind == .apply && expression.args.count == 1
    ? prefixOperators.get(expression.operatorName!)
    : nil
}

private func isAtomic(_ expression: Expression) -> Bool {
  switch expression.kind {
  case .apply:
    return getInfix(expression) == nil && getPrefix(expression) == nil
  case .prime:
    return isAtomic(expression.expression!)
  case .number:
    return expression.value >= 0
  case .identifier, .decimal, .string, .operatorReference, .exceptAt, .tuple, .setEnumeration,
    .setFilter, .setMap, .record, .recordSet, .functionConstruction, .functionSet, .except,
    .functionApplication, .fieldAccess, .boxAction, .angleAction, .weakFairness, .strongFairness:
    return true
  default:
    return false
  }
}

private func printPattern(_ pattern: BoundPattern) -> String {
  pattern.kind == .name ? pattern.name! : "<<\(pattern.names.joined(separator: ", "))>>"
}

private func printBounds(_ bounds: [Bound]) throws -> [String] {
  join(
    try bounds.map { bound in
      .lines(join([.text("\(printPattern(bound.pattern)) \\in "), .lines(try print(bound.set))]))
    },
    ", "
  )
}

private func printPath(_ step: ExceptPathStep) throws -> PrintFragment {
  step.kind == .field
    ? .text(".\(step.name!)")
    : .lines(
      join([
        .text("["), .lines(join(try step.args.map { .lines(try print($0)) }, ", ")), .text("]"),
      ]))
}

private func parenthesize(_ lines: [String]) -> [String] {
  join([.text("("), .lines(lines), .text(")")])
}

private func printOperand(
  _ expression: Expression, _ parentPrecedence: Int, _ lines: [String]
) -> [String] {
  if isAtomic(expression) { return lines }
  let infix = getInfix(expression)
  if let infix, infix.low > parentPrecedence { return lines }
  let prefix = getPrefix(expression)
  if let prefix, prefix.precedence > parentPrecedence { return lines }
  if expression.kind == .product && product.low > parentPrecedence { return lines }
  return parenthesize(lines)
}

private func printAtom(_ expression: Expression) throws -> [String] {
  isAtomic(expression) && expression.kind != .prime
    ? try print(expression)
    : parenthesize(try print(expression))
}

private func printPart(
  _ prefix: [String], _ expression: Expression, _ lines: [String], _ indent: String = ""
) -> [String] {
  lines.count > 1
    && (expression.kind == .letIn || expression.kind == .ifThenElse || expression.kind == .exists)
    ? prefix.map {
      $0.replacingOccurrences(
        of:
          #"[\u0009-\u000D\u0020\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+\z"#,
        with: "", options: .regularExpression)
    } + lines.map { line in indent + line }
    : join([.lines(prefix), .lines(lines)])
}

private func printIf(_ condition: [String], _ consequent: Expression, _ alternative: Expression)
  throws -> [String]
{
  let consequentLines = try print(consequent)
  let alternativeLines = try print(alternative)
  let inline =
    "IF \(getItem(condition, 0) ?? "undefined") THEN \(getItem(consequentLines, 0) ?? "undefined") ELSE \(getItem(alternativeLines, 0) ?? "undefined")"
  return [condition, consequentLines, alternativeLines].allSatisfy({ $0.count == 1 })
    && inline.utf16.count <= 80
    ? [inline]
    : join([.text("IF "), .lines(condition)])
      + printPart(["THEN "], consequent, consequentLines)
      + printPart(["ELSE "], alternative, alternativeLines)
}

private func print(_ expression: Expression) throws -> [String] {
  switch expression.kind {
  case .number:
    return [expression.text ?? getNumberText(expression.value)]
  case .decimal:
    return [expression.text!]
  case .string:
    return [printerFormatString(expression.stringValue!)]
  case .identifier:
    return [expression.name!]
  case .operatorReference:
    return [expression.operatorName!]
  case .exceptAt:
    return ["@"]
  case .apply:
    let infix = getInfix(expression)
    if let infix {
      return join([
        .lines(
          infix.isAssociative && getInfix(expression.args[0])?.text == infix.text
            ? try print(expression.args[0])
            : printOperand(expression.args[0], infix.high, try print(expression.args[0]))),
        .text(" \(expression.operatorName!) "),
        .lines(printOperand(expression.args[1], infix.high, try print(expression.args[1]))),
      ])
    }
    let prefix = getPrefix(expression)
    if let prefix {
      return join([
        .text(prefix.text),
        .lines(printOperand(expression.args[0], prefix.precedence, try print(expression.args[0]))),
      ])
    }
    return join([
      .text("\(expression.operatorName!)("),
      .lines(join(try expression.args.map { .lines(try print($0)) }, ", ")),
      .text(")"),
    ])
  case .lambda:
    return join([
      .text("LAMBDA \(expression.params.joined(separator: ", ")) : "),
      .lines(try print(expression.body!)),
    ])
  case .and, .or:
    let operands = try expression.operands.map(print)
    let symbol = expression.kind == .and ? "/\\" : "\\/"
    if operands.count == 1 || expression.isBulleted == true
      || operands.contains(where: { $0.count > 1 })
    {
      return operands.flatMap { operand in join([.text("\(symbol) "), .lines(operand)]) }
    }
    return join(
      operands.enumerated().map { index, lines in
        .lines(printOperand(expression.operands[index], junctionPrecedence, lines))
      },
      " \(symbol) "
    )
  case .prime:
    return join([.lines(try printAtom(expression.expression!)), .text("'")])
  case .unchanged:
    return join([.text("UNCHANGED "), .lines(try printAtom(expression.expression!))])
  case .enabled:
    return join([.text("ENABLED "), .lines(try printAtom(expression.expression!))])
  case .always:
    return join([.text("[]"), .lines(try printAtom(expression.expression!))])
  case .eventually:
    return join([.text("<>"), .lines(try printAtom(expression.expression!))])
  case .ifThenElse:
    return try printIf(
      try print(expression.condition!), expression.consequent!, expression.alternative!)
  case .caseOf:
    let arms =
      (try expression.arms.map { arm in
        join([.lines(try print(arm.condition)), .text(" -> "), .lines(try print(arm.body))])
      })
      + (expression.other == nil
        ? [] : [join([.text("OTHER -> "), .lines(try print(expression.other!))])])
    return arms.enumerated().flatMap { index, arm in
      join([.text(index == 0 ? "CASE " : "  [] "), .lines(arm)])
    }
  case .letIn:
    if let instances = expression.instances, instances.count > 0 {
      throw TlaUnsupportedError("tla-swift can't print a LET that instantiates a module")
    }
    return
      (try expression.definitions.flatMap { definition in
        definition.kind == .operatorDef && definition.isRecursive
          ? [
            [
              "RECURSIVE \(formatParameter(PrintParameter(name: definition.name, arity: definition.params.count)))"
            ],
            try getDefinitionLines(definition),
          ]
          : [try getDefinitionLines(definition)]
      }).enumerated().flatMap { index, lines in
        join([.text(index == 0 ? "LET " : "    "), .lines(lines)])
      } + printPart(["IN  "], expression.body!, try print(expression.body!))
  case .forall, .exists:
    return printPart(
      join([
        .text(expression.kind == .forall ? "\\A " : "\\E "),
        .lines(try printBounds(expression.bounds)),
        .text(" : "),
      ]),
      expression.body!,
      try print(expression.body!)
    )
  case .unboundedQuantifier:
    return join([
      .text(
        "\(expression.quantifier == .forall ? "\\A" : "\\E")\(expression.isTemporal == true ? "\\E" : "") "
      ),
      .text(expression.names!.joined(separator: ", ")),
      .text(" : "),
      .lines(try print(expression.body!)),
    ])
  case .choose:
    return join([
      .text("CHOOSE \(printPattern(expression.pattern!))"),
      expression.set == nil
        ? .text("") : .lines(join([.text(" \\in "), .lines(try print(expression.set!))])),
      .text(" : "),
      .lines(try print(expression.body!)),
    ])
  case .setEnumeration:
    return join([
      .text("{"), .lines(join(try expression.elements.map { .lines(try print($0)) }, ", ")),
      .text("}"),
    ])
  case .tuple:
    return join([
      .text("<<"), .lines(join(try expression.elements.map { .lines(try print($0)) }, ", ")),
      .text(">>"),
    ])
  case .setFilter:
    return join([
      .text("{"), .lines(try printBounds([expression.bound!])), .text(" : "),
      .lines(try print(expression.predicate!)), .text("}"),
    ])
  case .setMap:
    return join([
      .text("{"), .lines(try print(expression.expression!)), .text(" : "),
      .lines(try printBounds(expression.bounds)), .text("}"),
    ])
  case .functionConstruction:
    return join([
      .text("["), .lines(try printBounds(expression.bounds)), .text(" |-> "),
      .lines(try print(expression.body!)), .text("]"),
    ])
  case .functionSet:
    return join([
      .text("["), .lines(try print(expression.domain!)), .text(" -> "),
      .lines(try print(expression.range!)), .text("]"),
    ])
  case .record, .recordSet:
    return join([
      .text("["),
      .lines(
        join(
          try expression.fields.map { field in
            .lines(
              join([
                .text("\(field.name) \(expression.kind == .record ? "|->" : ":") "),
                .lines(try print(field.value)),
              ]))
          },
          ", "
        )),
      .text("]"),
    ])
  case .except:
    return join([
      .text("["),
      .lines(try print(expression.function!)),
      .text(" EXCEPT "),
      .lines(
        join(
          try expression.updates.map { update in
            .lines(
              join([
                .text("!"), .lines(join(try update.path.map(printPath))), .text(" = "),
                .lines(try print(update.value)),
              ]))
          },
          ", "
        )),
      .text("]"),
    ])
  case .functionApplication:
    return join([
      .lines(try printAtom(expression.function!)),
      .text("["),
      .lines(join(try expression.args.map { .lines(try print($0)) }, ", ")),
      .text("]"),
    ])
  case .fieldAccess:
    return join([.lines(try printAtom(expression.record!)), .text(".\(expression.field!)")])
  case .product:
    return join(
      try expression.factors.map { factor in
        .lines(printOperand(factor, product.high, try print(factor)))
      },
      " \\X "
    )
  case .boxAction:
    return join([
      .text("["), .lines(try print(expression.action!)), .text("]_"),
      .lines(try printAtom(expression.`subscript`!)),
    ])
  case .angleAction:
    return join([
      .text("<<"), .lines(try print(expression.action!)), .text(">>_"),
      .lines(try printAtom(expression.`subscript`!)),
    ])
  case .weakFairness, .strongFairness:
    return join([
      .text(expression.kind == .weakFairness ? "WF_" : "SF_"),
      .lines(try printAtom(expression.`subscript`!)),
      .text("("),
      .lines(try print(expression.action!)),
      .text(")"),
    ])
  default:
    let kind = String(describing: expression.kind)
    throw TlaUnsupportedError(
      "tla-swift can't print a \(String(kind.prefix(1)).uppercased())\(kind.dropFirst()) expression"
    )
  }
}

private func getDefinitionLines(_ definition: Definition) throws -> [String] {
  let head =
    definition.kind == .function
    ? join([
      .text(definition.name), .text("["), .lines(try printBounds(definition.bounds)), .text("]"),
    ])
    : [
      definition.params.count == 0
        ? definition.name
        : "\(definition.name)(\(definition.params.map { formatParameter(PrintParameter(name: $0.name, arity: $0.arity)) }.joined(separator: ", ")))"
    ]
  return printPart(
    join([.lines(head), .text(" == ")]), definition.body, try print(definition.body), "  ")
}

func printDefinition(_ definition: Definition) throws -> String {
  try getDefinitionLines(definition).joined(separator: "\n")
}

private struct PrintParameter {
  let name: String
  let arity: Int
}

private func formatParameter(_ parameter: PrintParameter) -> String {
  parameter.arity == 0
    ? parameter.name
    : "\(parameter.name)(\(Array(repeating: "_", count: max(0, parameter.arity)).joined(separator: ", ")))"
}
