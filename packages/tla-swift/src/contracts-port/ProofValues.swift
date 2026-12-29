/// tla-ts src/typescript/proof-values.ts
import Foundation

enum ContractConstant: Equatable, Sendable {
  case int(Int64)
  case bool(Bool)
  case string(String)
}

final class ContractConditional: Sendable {
  let condition: ContractValue
  let whenTrue: ContractValue
  let whenFalse: ContractValue

  init(condition: ContractValue, whenTrue: ContractValue, whenFalse: ContractValue) {
    self.condition = condition
    self.whenTrue = whenTrue
    self.whenFalse = whenFalse
  }
}

/// Renamed from `Value` to avoid colliding with `src/ValuesTypes.swift`.
final class ContractValue: Sendable {
  let text: String
  let precedence: Int
  let `operator`: String?
  /// Whether the text is a name or a literal, which a LET binding wouldn't shorten.
  let isSimple: Bool?
  let conditional: ContractConditional?
  /// The state path an object local was read from, with each index as [], which a write under it stales.
  let alias: String?
  /// The state path whose write may have changed the object, after which a read is an error.
  let stale: String?
  let constant: ContractConstant?
  let isFresh: Bool?
  let negated: ContractValue?

  init(
    text: String,
    precedence: Int,
    `operator`: String? = nil,
    isSimple: Bool? = nil,
    conditional: ContractConditional? = nil,
    alias: String? = nil,
    stale: String? = nil,
    constant: ContractConstant? = nil,
    isFresh: Bool? = nil,
    negated: ContractValue? = nil
  ) {
    self.text = text
    self.precedence = precedence
    self.`operator` = `operator`
    self.isSimple = isSimple
    self.conditional = conditional
    self.alias = alias
    self.stale = stale
    self.constant = constant
    self.isFresh = isFresh
    self.negated = negated
  }
}

/// Renamed from `Binding` to avoid colliding with `src/ResolveTypes.swift`.
struct ContractBinding: Equatable, Sendable {
  let name: String
  var parameter: String?
  let value: String

  init(name: String, parameter: String? = nil, value: String) {
    self.name = name
    self.parameter = parameter
    self.value = value
  }
}

enum BinaryAssociativity: Equatable, Sendable {
  case both
  case left
  case none
}

struct BinaryOperator: Equatable, Sendable {
  let token: String
  let precedence: Int
  let associativity: BinaryAssociativity
}

let ATOM = 100
private let PREFIX_NOT = 4
let PREFIX_DOMAIN = 9
let PREFIX_MINUS = 12
let CONDITIONAL = 0
let LINE_WIDTH = 80

let CONJUNCTION = BinaryOperator(token: "/\\", precedence: 3, associativity: .both)
let DISJUNCTION = BinaryOperator(token: "\\/", precedence: 3, associativity: .both)
let EQUAL = BinaryOperator(token: "=", precedence: 5, associativity: .none)
let UNEQUAL = BinaryOperator(token: "#", precedence: 5, associativity: .none)
let MEMBER = BinaryOperator(token: "\\in", precedence: 5, associativity: .none)
let LESS = BinaryOperator(token: "<", precedence: 5, associativity: .none)
let AT_MOST = BinaryOperator(token: "<=", precedence: 5, associativity: .none)
let MORE = BinaryOperator(token: ">", precedence: 5, associativity: .none)
let AT_LEAST = BinaryOperator(token: ">=", precedence: 5, associativity: .none)
let UNION = BinaryOperator(token: "\\cup", precedence: 8, associativity: .both)
let DIFFERENCE = BinaryOperator(token: "\\", precedence: 8, associativity: .left)
let RANGE = BinaryOperator(token: "..", precedence: 9, associativity: .none)
let PLUS = BinaryOperator(token: "+", precedence: 10, associativity: .both)
let MINUS = BinaryOperator(token: "-", precedence: 11, associativity: .left)
let TIMES = BinaryOperator(token: "*", precedence: 13, associativity: .both)
let CONCATENATION = BinaryOperator(token: "\\o", precedence: 13, associativity: .both)
let POWER = BinaryOperator(token: "^", precedence: 14, associativity: .none)

func atom(_ text: String) -> ContractValue {
  ContractValue(text: text, precedence: ATOM)
}

func simple(_ text: String) -> ContractValue {
  ContractValue(text: text, precedence: ATOM, isSimple: true)
}

let TRUE = ContractValue(text: "TRUE", precedence: ATOM, isSimple: true, constant: .bool(true))

let FALSE = ContractValue(text: "FALSE", precedence: ATOM, isSimple: true, constant: .bool(false))

let EMPTY_SET = simple("{}")

let EMPTY_SEQUENCE = simple("<<>>")

func getNumber(_ constant: Int64) -> ContractValue {
  ContractValue(
    text: String(constant),
    precedence: constant < 0 ? PREFIX_MINUS : ATOM,
    isSimple: true,
    constant: .int(constant)
  )
}

func getConstant(_ constant: ContractConstant, _ node: any ContractNode) throws -> ContractValue {
  switch constant {
  case .bool(let flag):
    return flag ? TRUE : FALSE
  case .string(let value):
    let formatted = try formatProofString(value, node)
    return ContractValue(text: formatted, precedence: ATOM, isSimple: true, constant: constant)
  case .int(let number):
    return getNumber(number)
  }
}

func wrap(_ value: ContractValue, _ minimum: Int) -> String {
  value.precedence < minimum ? "(\(value.text))" : value.text
}

private func wrapOperand(
  _ operand: ContractValue,
  _ `operator`: BinaryOperator,
  _ isChained: Bool
) -> String {
  let keepUnwrapped =
    operand.precedence > `operator`.precedence
    || (isChained && operand.precedence == `operator`.precedence
      && operand.`operator` == `operator`.token)
  return keepUnwrapped ? operand.text : "(\(operand.text))"
}

func getBinary(
  _ `operator`: BinaryOperator,
  _ left: ContractValue,
  _ right: ContractValue
) -> ContractValue {
  let leftText = wrapOperand(left, `operator`, `operator`.associativity != .none)
  let rightText = wrapOperand(right, `operator`, `operator`.associativity == .both)
  return ContractValue(
    text: "\(leftText) \(`operator`.token) \(rightText)",
    precedence: `operator`.precedence,
    operator: `operator`.token
  )
}

func formatEquated(_ value: ContractValue) -> String {
  value.precedence == CONDITIONAL ? value.text : wrap(value, EQUAL.precedence + 1)
}

func getApplication(_ `operator`: String, _ args: [ContractValue]) -> ContractValue {
  atom("\(`operator`)(\(args.map(\.text).joined(separator: ", ")))")
}

func getLength(_ value: ContractValue) -> ContractValue {
  atom("Len(\(value.text))")
}

func getTuple(_ values: [ContractValue]) -> ContractValue {
  atom("<<\(values.map(\.text).joined(separator: ", "))>>")
}

func getConditional(
  _ condition: ContractValue,
  _ whenTrue: ContractValue,
  _ whenFalse: ContractValue
) -> ContractValue {
  if condition.constant == .bool(true) { return whenTrue }
  if condition.constant == .bool(false) { return whenFalse }
  return ContractValue(
    text: "IF \(condition.text) THEN \(whenTrue.text) ELSE \(whenFalse.text)",
    precedence: CONDITIONAL,
    conditional: ContractConditional(condition: condition, whenTrue: whenTrue, whenFalse: whenFalse)
  )
}

func getNot(_ value: ContractValue) -> ContractValue {
  if case .bool(let flag) = value.constant {
    return flag ? FALSE : TRUE
  }
  if let negated = value.negated { return negated }
  return ContractValue(
    text: "~\(wrap(value, ATOM))",
    precedence: PREFIX_NOT,
    negated: value
  )
}

func getAnd(_ left: ContractValue, _ right: ContractValue) -> ContractValue {
  if left.constant == .bool(false) || right.constant == .bool(true) { return left }
  if left.constant == .bool(true) || right.constant == .bool(false) { return right }
  return getBinary(CONJUNCTION, left, right)
}

func getOr(_ left: ContractValue, _ right: ContractValue) -> ContractValue {
  if left.constant == .bool(true) || right.constant == .bool(false) { return left }
  if left.constant == .bool(false) || right.constant == .bool(true) { return right }
  return getBinary(DISJUNCTION, left, right)
}

func getChoice(
  _ condition: ContractValue,
  _ whenTrue: ContractValue,
  _ whenFalse: ContractValue
) -> ContractValue {
  if whenTrue.text == whenFalse.text { return whenTrue }
  if whenTrue.constant == .bool(true) { return getOr(condition, whenFalse) }
  if whenTrue.constant == .bool(false) { return getAnd(getNot(condition), whenFalse) }
  if whenFalse.constant == .bool(true) { return getOr(getNot(condition), whenTrue) }
  if whenFalse.constant == .bool(false) { return getAnd(condition, whenTrue) }
  return getConditional(condition, whenTrue, whenFalse)
}

func getQuantified(
  _ quantifier: String,
  _ name: String,
  _ domain: ContractValue,
  _ body: ContractValue
) -> ContractValue {
  guard case .bool(let flag) = body.constant else {
    return ContractValue(
      text: "\(quantifier) \(name) \\in \(domain.text) : \(body.text)",
      precedence: CONDITIONAL
    )
  }
  let isForall = quantifier == "\\A"
  if flag == isForall {
    return isForall ? TRUE : getBinary(UNEQUAL, domain, EMPTY_SET)
  }
  return isForall ? getBinary(EQUAL, domain, EMPTY_SET) : FALSE
}

func pad(_ column: Int) -> String {
  column <= 0 ? "" : String(repeating: " ", count: column)
}

/// Renamed from `formatValue` to avoid colliding with `src/ValuesFormat.swift`.
func proofValuesFormatValue(_ value: ContractValue, _ column: Int) -> String {
  guard let conditional = value.conditional, column + value.text.utf16.count > LINE_WIDTH else {
    return value.text
  }
  let inner = column + 7
  return
    "IF \(conditional.condition.text)\n\(pad(column + 2))THEN \(proofValuesFormatValue(conditional.whenTrue, inner))\n\(pad(column + 2))ELSE \(proofValuesFormatValue(conditional.whenFalse, inner))"
}

private func formatBinding(_ binding: ContractBinding) -> String {
  let params = binding.parameter.map { "(\($0))" } ?? ""
  return "\(binding.name)\(params) == \(binding.value)"
}

func formatLets(_ lets: [ContractBinding], _ body: String, _ column: Int?) -> String {
  if lets.isEmpty { return body }
  let bindings = lets.map(formatBinding)
  guard let column else {
    return "LET \(bindings.joined(separator: " ")) IN \(body)"
  }
  let joined = bindings.joined(separator: "\n\(pad(column + 4))")
  let indentedBody = body.replacingOccurrences(of: "\n", with: "\n\(pad(4))")
  return "LET \(joined)\n\(pad(column))IN  \(indentedBody)"
}
