/// tla-ts src/typescript/proof-loops.ts
import Foundation

final class TlaTypeScriptPortError: TlaError, @unchecked Sendable {
  let node: AnyObject?

  init(_ message: String, _ node: AnyObject? = nil) {
    self.node = node
    super.init(message)
  }
}

// Minimal proof-values.ts surface (owned by W6; prefixed to avoid collision).
enum ProofPortConstant: Equatable, Sendable {
  case integer(String)
  case bool(Bool)
  case string(String)
}

enum ProofPortAssociativity {
  case both
  case left
  case none
}

struct ProofPortBinaryOperator {
  let token: String
  let precedence: Int
  let associativity: ProofPortAssociativity
}

final class ProofPortConditional: Sendable {
  let condition: ProofPortValue
  let whenTrue: ProofPortValue
  let whenFalse: ProofPortValue

  init(condition: ProofPortValue, whenTrue: ProofPortValue, whenFalse: ProofPortValue) {
    self.condition = condition
    self.whenTrue = whenTrue
    self.whenFalse = whenFalse
  }
}

final class ProofPortValue: Sendable {
  let text: String
  let precedence: Int
  let operatorToken: String?
  let isSimple: Bool
  let conditional: ProofPortConditional?
  let alias: String?
  let stale: String?
  let constant: ProofPortConstant?
  let isFresh: Bool
  let negated: ProofPortValue?

  init(
    text: String,
    precedence: Int,
    operatorToken: String? = nil,
    isSimple: Bool = false,
    conditional: ProofPortConditional? = nil,
    alias: String? = nil,
    stale: String? = nil,
    constant: ProofPortConstant? = nil,
    isFresh: Bool = false,
    negated: ProofPortValue? = nil
  ) {
    self.text = text
    self.precedence = precedence
    self.operatorToken = operatorToken
    self.isSimple = isSimple
    self.conditional = conditional
    self.alias = alias
    self.stale = stale
    self.constant = constant
    self.isFresh = isFresh
    self.negated = negated
  }
}

struct ProofPortBinding {
  let name: String
  let parameter: String?
  let value: String
}

let proofPortAtomPrecedence = 100
let proofPortPrefixNotPrecedence = 4
let proofPortPrefixMinusPrecedence = 12
let proofPortConditionalPrecedence = 0
let proofPortLineWidth = 80

let proofPortConjunction = ProofPortBinaryOperator(
  token: "/\\", precedence: 3, associativity: .both)
let proofPortDisjunction = ProofPortBinaryOperator(
  token: "\\/", precedence: 3, associativity: .both)
let proofPortUnequal = ProofPortBinaryOperator(token: "#", precedence: 5, associativity: .none)
let proofPortUnion = ProofPortBinaryOperator(token: "\\cup", precedence: 8, associativity: .both)
let proofPortDifference = ProofPortBinaryOperator(token: "\\", precedence: 8, associativity: .left)
let proofPortRange = ProofPortBinaryOperator(token: "..", precedence: 9, associativity: .none)
let proofPortPlus = ProofPortBinaryOperator(token: "+", precedence: 10, associativity: .both)
let proofPortTimes = ProofPortBinaryOperator(token: "*", precedence: 13, associativity: .both)
let proofPortConcatenation = ProofPortBinaryOperator(
  token: "\\o", precedence: 13, associativity: .both)

func proofPortAtom(_ text: String) -> ProofPortValue {
  ProofPortValue(text: text, precedence: proofPortAtomPrecedence)
}

func proofPortSimple(_ text: String) -> ProofPortValue {
  ProofPortValue(text: text, precedence: proofPortAtomPrecedence, isSimple: true)
}

let proofPortTrue = ProofPortValue(
  text: "TRUE", precedence: proofPortAtomPrecedence, isSimple: true, constant: .bool(true))
let proofPortFalse = ProofPortValue(
  text: "FALSE", precedence: proofPortAtomPrecedence, isSimple: true, constant: .bool(false))
let proofPortEmptySet = proofPortSimple("{}")
let proofPortEmptySequence = proofPortSimple("<<>>")

func proofPortGetNumber(_ constant: String) -> ProofPortValue {
  let isNegative = constant.hasPrefix("-")
  return ProofPortValue(
    text: constant,
    precedence: isNegative ? proofPortPrefixMinusPrecedence : proofPortAtomPrecedence,
    isSimple: true,
    constant: .integer(constant))
}

func proofPortWrap(_ value: ProofPortValue, _ minimum: Int) -> String {
  value.precedence < minimum ? "(\(value.text))" : value.text
}

private func wrapOperand(
  _ operand: ProofPortValue, _ op: ProofPortBinaryOperator, _ isChained: Bool
) -> String {
  if operand.precedence > op.precedence
    || (isChained && operand.precedence == op.precedence && operand.operatorToken == op.token)
  {
    return operand.text
  }
  return "(\(operand.text))"
}

func proofPortGetBinary(
  _ op: ProofPortBinaryOperator, _ left: ProofPortValue, _ right: ProofPortValue
) -> ProofPortValue {
  let lhs = wrapOperand(left, op, op.associativity != .none)
  let rhs = wrapOperand(right, op, op.associativity == .both)
  return ProofPortValue(
    text: "\(lhs) \(op.token) \(rhs)", precedence: op.precedence, operatorToken: op.token)
}

func proofPortGetTuple(_ values: [ProofPortValue]) -> ProofPortValue {
  proofPortAtom("<<\(values.map(\.text).joined(separator: ", "))>>")
}

func proofPortGetConditional(
  _ condition: ProofPortValue, _ whenTrue: ProofPortValue, _ whenFalse: ProofPortValue
) -> ProofPortValue {
  if condition.constant == .bool(true) { return whenTrue }
  if condition.constant == .bool(false) { return whenFalse }
  return ProofPortValue(
    text: "IF \(condition.text) THEN \(whenTrue.text) ELSE \(whenFalse.text)",
    precedence: proofPortConditionalPrecedence,
    conditional: ProofPortConditional(
      condition: condition, whenTrue: whenTrue, whenFalse: whenFalse))
}

func proofPortGetNot(_ value: ProofPortValue) -> ProofPortValue {
  if case .bool(let flag) = value.constant {
    return flag ? proofPortFalse : proofPortTrue
  }
  return value.negated
    ?? ProofPortValue(
      text: "~\(proofPortWrap(value, proofPortAtomPrecedence))",
      precedence: proofPortPrefixNotPrecedence,
      negated: value)
}

func proofPortGetAnd(_ left: ProofPortValue, _ right: ProofPortValue) -> ProofPortValue {
  if left.constant == .bool(false) || right.constant == .bool(true) { return left }
  if left.constant == .bool(true) || right.constant == .bool(false) { return right }
  return proofPortGetBinary(proofPortConjunction, left, right)
}

func proofPortGetOr(_ left: ProofPortValue, _ right: ProofPortValue) -> ProofPortValue {
  if left.constant == .bool(true) || right.constant == .bool(false) { return left }
  if left.constant == .bool(false) || right.constant == .bool(true) { return right }
  return proofPortGetBinary(proofPortDisjunction, left, right)
}

func proofPortGetChoice(
  _ condition: ProofPortValue, _ whenTrue: ProofPortValue, _ whenFalse: ProofPortValue
) -> ProofPortValue {
  if whenTrue.text == whenFalse.text { return whenTrue }
  if whenTrue.constant == .bool(true) { return proofPortGetOr(condition, whenFalse) }
  if whenTrue.constant == .bool(false) {
    return proofPortGetAnd(proofPortGetNot(condition), whenFalse)
  }
  if whenFalse.constant == .bool(true) {
    return proofPortGetOr(proofPortGetNot(condition), whenTrue)
  }
  if whenFalse.constant == .bool(false) { return proofPortGetAnd(condition, whenTrue) }
  return proofPortGetConditional(condition, whenTrue, whenFalse)
}

func proofPortPad(_ column: Int) -> String {
  String(repeating: " ", count: max(0, column))
}

private func formatBinding(_ binding: ProofPortBinding) -> String {
  let param = binding.parameter.map { "(\($0))" } ?? ""
  return "\(binding.name)\(param) == \(binding.value)"
}

func proofPortFormatLets(_ lets: [ProofPortBinding], _ body: String, _ column: Int?) -> String {
  if lets.isEmpty { return body }
  let bindings = lets.map(formatBinding)
  guard let column else {
    return "LET \(bindings.joined(separator: " ")) IN \(body)"
  }
  let joined = bindings.joined(separator: "\n\(proofPortPad(column + 4))")
  let indentedBody = body.replacingOccurrences(of: "\n", with: "\n\(proofPortPad(4))")
  return "LET \(joined)\n\(proofPortPad(column))IN  \(indentedBody)"
}

// MARK: - proof-loops.ts

enum ProofLoopOperation: String {
  case add
  case delete
  case count
}

struct ProofLoopMember {
  let condition: ProofPortValue
  let value: ProofPortValue
  var isSet: Bool = false
}

enum ProofLoopDelta {
  case members(operation: ProofLoopOperation, members: [ProofLoopMember])
  case assign(when: ProofPortValue, value: ProofPortValue)
  case push(elements: [ProofPortValue])
}

final class ProofLoopCarried {
  let name: String
  let initial: ProofPortValue?
  let delta: ProofLoopDelta
  let node: AnyObject?

  init(name: String, initial: ProofPortValue?, delta: ProofLoopDelta, node: AnyObject?) {
    self.name = name
    self.initial = initial
    self.delta = delta
    self.node = node
  }
}

enum ProofLoopRange {
  case sequence(ProofPortValue)
  case interval(low: ProofPortValue, high: ProofPortValue, isDescending: Bool, size: ProofPortValue)
  case set(ProofPortValue)
  case record(ProofPortValue)
}

enum ProofLoopEffect {
  case set(operation: ProofLoopOperation, elements: ProofPortValue)
  case count(amount: ProofPortValue)
  case assign(when: ProofPortValue, value: ProofPortValue)
  case append(sequence: ProofPortValue)
}

struct ProofLoopSummary {
  let name: String
  let domain: ProofPortValue
  let isWhole: Bool
  let size: ProofPortValue?
  let getSequence: (ProofPortValue) -> ProofPortValue?
}

enum ProofValueOrDelta {
  case value(ProofPortValue)
  case delta(ProofLoopDelta)
}

private let verbs: [String: String] = [
  "add": "adds to",
  "delete": "deletes from",
  "count": "counts with",
  "assign": "assigns",
  "push": "pushes to",
]

private func getOperation(_ delta: ProofLoopDelta) -> String {
  switch delta {
  case .members(let operation, _): return operation.rawValue
  case .assign: return "assign"
  case .push: return "push"
  }
}

private func getUnchanged(_ delta: ProofLoopDelta) -> ProofLoopDelta {
  switch delta {
  case .members(let operation, _):
    return .members(operation: operation, members: [])
  case .assign:
    return .assign(when: proofPortFalse, value: proofPortFalse)
  case .push:
    return .push(elements: [])
  }
}

private func requireSameOperation(
  _ carried: ProofLoopCarried, _ first: ProofLoopDelta, _ second: ProofLoopDelta
) throws {
  let left = getOperation(first)
  let right = getOperation(second)
  if left != right {
    let leftVerb = verbs[left] ?? left
    let rightVerb = verbs[right] ?? right
    throw TlaTypeScriptPortError(
      "tla-ts can't prove a loop over a collection of unknown size that both \(leftVerb) and \(rightVerb) \(carried.name): the result depends on the order of the iterations, so write the loop with a literal bound",
      carried.node)
  }
}

func proofLoopGetSequenced(
  _ carried: ProofLoopCarried, _ second: ProofLoopDelta
) throws -> ProofLoopDelta {
  let first = carried.delta
  try requireSameOperation(carried, first, second)
  if case .assign(let firstWhen, let firstValue) = first,
    case .assign(let secondWhen, let secondValue) = second
  {
    if secondWhen.constant == .bool(true) || firstWhen.constant == .bool(false) {
      return second
    }
    return .assign(
      when: proofPortGetOr(firstWhen, secondWhen),
      value: proofPortGetConditional(secondWhen, secondValue, firstValue))
  }
  if case .push(let firstElements) = first, case .push(let secondElements) = second {
    return .push(elements: firstElements + secondElements)
  }
  if case .members(let operation, let firstMembers) = first,
    case .members(_, let secondMembers) = second
  {
    return .members(operation: operation, members: firstMembers + secondMembers)
  }
  return second
}

private func guardMembers(
  _ members: [ProofLoopMember], _ condition: ProofPortValue
) -> [ProofLoopMember] {
  members.map { member in
    ProofLoopMember(
      condition: proofPortGetAnd(condition, member.condition),
      value: member.value,
      isSet: member.isSet)
  }
}

func proofLoopGetMerged(
  _ carried: ProofLoopCarried,
  _ condition: ProofPortValue,
  _ whenTrue: ProofLoopDelta?,
  _ whenFalse: ProofLoopDelta?
) throws -> ProofLoopDelta {
  let known = whenTrue ?? whenFalse ?? carried.delta
  let left = whenTrue ?? getUnchanged(known)
  let right = whenFalse ?? getUnchanged(known)
  try requireSameOperation(carried, left, right)
  if case .assign(let leftWhen, let leftValue) = left,
    case .assign(let rightWhen, let rightValue) = right
  {
    let value: ProofPortValue
    if whenTrue == nil {
      value = rightValue
    } else if whenFalse == nil || leftValue.text == rightValue.text {
      value = leftValue
    } else {
      value = proofPortGetConditional(condition, leftValue, rightValue)
    }
    return .assign(when: proofPortGetChoice(condition, leftWhen, rightWhen), value: value)
  }
  if case .push(let leftElements) = left, case .push(let rightElements) = right {
    if leftElements.count != rightElements.count {
      throw TlaTypeScriptPortError(
        "tla-ts can't prove a loop over a collection of unknown size that pushes to \(carried.name) on only some iterations: TLAPS can't filter a sequence, so push on every iteration, or write the loop with a literal bound",
        carried.node)
    }
    var elements: [ProofPortValue] = []
    elements.reserveCapacity(leftElements.count)
    for index in 0..<leftElements.count {
      let element = leftElements[index]
      let other = rightElements[index]
      elements.append(
        element.text == other.text ? element : proofPortGetConditional(condition, element, other))
    }
    return .push(elements: elements)
  }
  if case .members(let operation, let leftMembers) = left,
    case .members(_, let rightMembers) = right
  {
    return .members(
      operation: operation,
      members: guardMembers(leftMembers, condition)
        + guardMembers(rightMembers, proofPortGetNot(condition)))
  }
  return left
}

private func isIdentifierUnit(_ unit: UInt16) -> Bool {
  (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)
    || unit == 95
}

private func isWhitespaceUnit(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func stripStringLiterals(_ text: String) -> [UInt16] {
  let units = Array(text.utf16)
  var out: [UInt16] = []
  out.reserveCapacity(units.count)
  var index = 0
  while index < units.count {
    let unit = units[index]
    if unit == 34 {
      var cursor = index + 1
      var closed = false
      while cursor < units.count {
        if units[cursor] == 92 && cursor + 1 < units.count {
          cursor += 2
          continue
        }
        if units[cursor] == 34 {
          closed = true
          cursor += 1
          break
        }
        cursor += 1
      }
      if closed {
        out.append(34)
        out.append(34)
        index = cursor
        continue
      }
    }
    out.append(unit)
    index += 1
  }
  return out
}

private func startsWithLambdaArrow(_ units: [UInt16], from start: Int) -> Bool {
  var index = start
  while index < units.count && isWhitespaceUnit(units[index]) { index += 1 }
  return index + 2 < units.count && units[index] == 124 && units[index + 1] == 45
    && units[index + 2] == 62
}

func proofLoopMentions(_ text: String, _ name: String) -> Bool {
  let unquoted = stripStringLiterals(text)
  let needle = Array(name.utf16)
  if needle.isEmpty { return true }
  guard unquoted.count >= needle.count else { return false }
  let limit = unquoted.count - needle.count
  var from = 0
  while from <= limit {
    if unquoted[from..<(from + needle.count)].elementsEqual(needle) {
      let before = from > 0 ? unquoted[from - 1] : 0
      let afterIndex = from + needle.count
      let afterFirst = afterIndex < unquoted.count ? unquoted[afterIndex] : 0
      if (before == 0 || (!isIdentifierUnit(before) && before != 46))
        && (afterFirst == 0 || !isIdentifierUnit(afterFirst))
        && !startsWithLambdaArrow(unquoted, from: afterIndex)
      {
        return true
      }
    }
    from += 1
  }
  return false
}

private func mentionsDelta(_ delta: ProofLoopDelta, _ name: String) -> Bool {
  switch delta {
  case .members(_, let members):
    return members.contains {
      proofLoopMentions($0.condition.text, name) || proofLoopMentions($0.value.text, name)
    }
  case .assign(let when, let value):
    return proofLoopMentions(when.text, name) || proofLoopMentions(value.text, name)
  case .push(let elements):
    return elements.contains { proofLoopMentions($0.text, name) }
  }
}

func proofLoopIsDependent(_ value: ProofValueOrDelta, _ name: String) -> Bool {
  switch value {
  case .value(let inner):
    return proofLoopMentions(inner.text, name)
  case .delta(let delta):
    return mentionsDelta(delta, name)
  }
}

func proofLoopCloseValue(_ value: ProofPortValue, _ lets: [ProofPortBinding]) -> ProofPortValue {
  let needed = OrderedSet<String>()
  for binding in lets where proofLoopMentions(value.text, binding.name) {
    needed.add(binding.name)
  }
  if !lets.isEmpty {
    for index in stride(from: lets.count - 1, through: 0, by: -1) {
      if !needed.has(lets[index].name) { continue }
      for earlier in 0..<index where proofLoopMentions(lets[index].value, lets[earlier].name) {
        needed.add(lets[earlier].name)
      }
    }
  }
  if needed.size == 0 { return value }
  return ProofPortValue(
    text: proofPortFormatLets(lets.filter { needed.has($0.name) }, value.text, nil),
    precedence: proofPortConditionalPrecedence)
}

func proofLoopCloseDelta(_ delta: ProofLoopDelta, _ lets: [ProofPortBinding]) -> ProofLoopDelta {
  if lets.isEmpty { return delta }
  switch delta {
  case .assign(let when, let value):
    return .assign(when: proofLoopCloseValue(when, lets), value: proofLoopCloseValue(value, lets))
  case .push(let elements):
    return .push(elements: elements.map { proofLoopCloseValue($0, lets) })
  case .members(let operation, let members):
    return .members(
      operation: operation,
      members: members.map {
        ProofLoopMember(
          condition: proofLoopCloseValue($0.condition, lets),
          value: proofLoopCloseValue($0.value, lets),
          isSet: $0.isSet)
      })
  }
}

func proofLoopGetRangeDomain(_ range: ProofLoopRange) -> ProofPortValue {
  switch range {
  case .sequence(let sequence):
    return proofPortAtom("DOMAIN \(proofPortWrap(sequence, proofPortAtomPrecedence))")
  case .set(let set):
    return set
  case .record(let record):
    return proofPortAtom("DOMAIN \(proofPortWrap(record, proofPortAtomPrecedence))")
  case .interval(let low, let high, _, _):
    return proofPortGetBinary(proofPortRange, low, high)
  }
}

private func getFiltered(
  _ name: String, _ domain: ProofPortValue, _ condition: ProofPortValue
) -> ProofPortValue {
  condition.constant == .bool(true)
    ? domain : proofPortAtom("{\(name) \\in \(domain.text) : \(condition.text)}")
}

private func getUnion(_ values: [ProofPortValue]) -> ProofPortValue {
  values.reduce(proofPortEmptySet) { left, right in
    if left.text == proofPortEmptySet.text { return right }
    if right.text == proofPortEmptySet.text { return left }
    return proofPortGetBinary(proofPortUnion, left, right)
  }
}

private func getSum(_ values: [ProofPortValue]) -> ProofPortValue {
  values.reduce(proofPortGetNumber("0")) { left, right in
    if left.constant == .integer("0") { return right }
    if right.constant == .integer("0") { return left }
    return proofPortGetBinary(proofPortPlus, left, right)
  }
}

private func getTimes(_ amount: ProofPortValue, _ count: ProofPortValue) -> ProofPortValue {
  if amount.constant == .integer("1") { return count }
  if count.constant == .integer("1") { return amount }
  return proofPortGetBinary(proofPortTimes, amount, count)
}

private func getImage(
  _ members: [ProofLoopMember], _ name: String, _ domain: ProofPortValue
) -> ProofPortValue {
  getUnion(
    members.map { member in
      let filtered = getFiltered(name, domain, member.condition)
      if member.isSet {
        return proofPortAtom(
          "UNION {\(proofPortWrap(member.value, proofPortConditionalPrecedence + 1)) : \(name) \\in \(filtered.text)}"
        )
      }
      if member.value.text == name { return filtered }
      return proofPortAtom(
        "{\(proofPortWrap(member.value, proofPortConditionalPrecedence + 1)) : \(name) \\in \(filtered.text)}"
      )
    })
}

func proofLoopGetEffect(
  _ carried: ProofLoopCarried, _ summary: ProofLoopSummary
) throws -> ProofLoopEffect {
  let delta = carried.delta
  let name = summary.name
  switch delta {
  case .members(let operation, let members) where operation != .count:
    return .set(operation: operation, elements: getImage(members, name, summary.domain))
  case .members(_, let members):
    if let dependent = members.first(where: { proofLoopMentions($0.value.text, name) }) {
      throw TlaTypeScriptPortError(
        "tla-ts can't prove a loop over a collection of unknown size that adds \(dependent.value.text) to \(carried.name), which changes from one iteration to the next: TLAPS has no sum over a collection, so write the loop with a literal bound",
        carried.node)
    }
    guard let size = summary.size,
      summary.isWhole,
      members.allSatisfy({ $0.condition.constant == .bool(true) })
    else {
      let hasSize = summary.size != nil
      let target =
        hasSize
        ? "a collection of unknown size that counts on only some iterations"
        : "a set or a record that counts"
      let reason = hasSize ? "the iterations it counts" : "a set"
      throw TlaTypeScriptPortError(
        "tla-ts can't prove a loop over \(target) with \(carried.name): TLAPS can't prove that the Cardinality of \(reason) is an integer, so count on every iteration over an array or a range, or write the loop with a literal bound",
        carried.node)
    }
    return .count(amount: getSum(members.map { getTimes($0.value, size) }))
  case .assign(let when, let value):
    if proofLoopMentions(value.text, name) {
      throw TlaTypeScriptPortError(
        "tla-ts can't prove a loop over a collection of unknown size that assigns \(carried.name) a value that changes from one iteration to the next: the last assignment wins, and which one that is depends on the order, so write the loop with a literal bound",
        carried.node)
    }
    let effectWhen: ProofPortValue =
      when.constant == .bool(true)
      ? proofPortGetBinary(proofPortUnequal, summary.domain, proofPortEmptySet)
      : ProofPortValue(
        text: "\\E \(name) \\in \(summary.domain.text) : \(when.text)",
        precedence: proofPortConditionalPrecedence)
    return .assign(when: effectWhen, value: value)
  case .push(let elements):
    if elements.count != 1 {
      throw TlaTypeScriptPortError(
        "tla-ts can't prove a loop over a collection of unknown size that pushes \(elements.count) values to \(carried.name) on an iteration: push one value on every iteration, or write the loop with a literal bound",
        carried.node)
    }
    guard let sequence = summary.isWhole ? summary.getSequence(elements[0]) : nil else {
      let message =
        summary.isWhole
        ? "tla-ts can't prove a loop over a set or a record that pushes to \(carried.name): the order of the pushes depends on an order TLA+ leaves out"
        : "tla-ts can't prove a loop over a collection of unknown size that pushes to \(carried.name) and may stop early: TLAPS can't find the iteration it stops at, so write the loop with a literal bound"
      throw TlaTypeScriptPortError(message, carried.node)
    }
    return .append(sequence: sequence)
  }
}

func proofLoopApplyEffect(
  _ initial: ProofPortValue, _ effect: ProofLoopEffect
) -> ProofPortValue {
  switch effect {
  case .set(let operation, let elements):
    if elements.text == proofPortEmptySet.text { return initial }
    if operation == .add && initial.text == proofPortEmptySet.text { return elements }
    return proofPortGetBinary(
      operation == .add ? proofPortUnion : proofPortDifference, initial, elements)
  case .count(let amount):
    return amount.constant == .integer("0")
      ? initial : proofPortGetBinary(proofPortPlus, initial, amount)
  case .assign(let when, let value):
    return proofPortGetConditional(when, value, initial)
  case .append(let sequence):
    if sequence.text == proofPortEmptySequence.text { return initial }
    return initial.text == proofPortEmptySequence.text
      ? sequence : proofPortGetBinary(proofPortConcatenation, initial, sequence)
  }
}

func proofLoopGetOnceEffect(_ delta: ProofLoopDelta) -> ProofLoopEffect {
  switch delta {
  case .assign(let when, let value):
    return .assign(when: when, value: value)
  case .push(let elements):
    return .append(
      sequence: elements.isEmpty ? proofPortEmptySequence : proofPortGetTuple(elements))
  case .members(.count, let members):
    return .count(
      amount: getSum(
        members.map {
          proofPortGetConditional($0.condition, $0.value, proofPortGetNumber("0"))
        }))
  case .members(let operation, let members):
    return .set(
      operation: operation,
      elements: getUnion(
        members.map {
          proofPortGetConditional(
            $0.condition,
            $0.isSet ? $0.value : proofPortAtom("{\($0.value.text)}"),
            proofPortEmptySet)
        }))
  }
}

func proofLoopGetEffectDelta(
  _ carried: ProofLoopCarried, _ effect: ProofLoopEffect
) throws -> ProofLoopDelta {
  switch effect {
  case .append:
    throw TlaTypeScriptPortError(
      "tla-ts can't prove a loop over a collection of unknown size inside another that pushes to \(carried.name): push in one loop, or write the inner loop with a literal bound",
      carried.node)
  case .assign(let when, let value):
    return .assign(when: when, value: value)
  case .count(let amount):
    return .members(
      operation: .count, members: [ProofLoopMember(condition: proofPortTrue, value: amount)])
  case .set(let operation, let elements):
    return .members(
      operation: operation,
      members: [ProofLoopMember(condition: proofPortTrue, value: elements, isSet: true)])
  }
}
