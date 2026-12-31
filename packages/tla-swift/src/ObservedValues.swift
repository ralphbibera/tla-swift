import Foundation

func checkObserved(_ observed: JsonElement, _ depth: Int = 0, isDecimal: Bool = false) throws {
  if depth > 64 { throw TlaTraceError("The trace nests more than 64 levels of values") }
  switch observed {
  case .array(let items):
    for item in items { try checkObserved(item, depth + 1, isDecimal: isDecimal) }
  case .object(let fields):
    for field in fields.entries {
      try checkObserved(field.value, depth + 1, isDecimal: isDecimal)
    }
  case .number(let text):
    guard isDecimal || Int(text) != nil
    else { throw TlaTraceError("The trace number \(text) isn't a supported integer") }
  default: break
  }
}

private func matchesElements(_ items: [JsonElement], _ elements: ValueArray) throws -> Bool {
  if items.count != elements.length { return false }
  var remaining = Array(0..<elements.length)
  for item in items {
    guard let index = try remaining.firstIndex(where: { try matchesValue(item, elements[$0]) })
    else { return false }
    remaining.remove(at: index)
  }
  return true
}

private func matchesObject(_ fields: ObservedState, _ value: Value) throws -> Bool {
  guard isFunctionValue(value) else { return false }
  let function = try toFiniteFunction(value)
  var seen = Set<[UInt16]>()
  for i in 0..<function.domain.length {
    let key: [UInt16]
    if case .string(let text) = function.domain[i] {
      key = text.units
    } else {
      key = Array(try formatValue(function.domain[i]).utf16)
    }
    guard seen.insert(key).inserted else {
      throw TlaTraceError("Ambiguous JSON field in trace comparison")
    }
    let field = function.range[i]
    if let item = fields.get(key) {
      if try !matchesValue(item, field) { return false }
    } else if field.object?.kind != .modelValue
      || field.object?.asModelValue.name.text != "Undefined"
    {
      return false
    }
  }
  return fields.entries.allSatisfy { seen.contains($0.key) }
}

func matchesValue(_ observed: JsonElement, _ value: Value) throws -> Bool {
  switch (observed, value) {
  case (.null, .object(let object)) where object.kind == .modelValue:
    return object.asModelValue.name.text == "Null"
  case (.boolean(let a), .boolean(let b)): return a == b
  case (.number(let text), .number(let n)):
    return Int(text) == n
  case (.string(let a), .string(let b)): return a == b.units
  case (.string(let a), .object(let object)) where object.kind == .modelValue:
    let name = object.asModelValue.name
    return name.units == a && name.text != "Null" && name.text != "Undefined"
  case (.array(let items), _):
    if isSetValue(value) { return try matchesElements(items, toFiniteSet(value).elements) }
    guard let sequence = try getSequenceElements(value), sequence.length == items.count else {
      return false
    }
    for i in items.indices where try !matchesValue(items[i], sequence[i]) { return false }
    return true
  case (.object(let fields), _): return try matchesObject(fields, value)
  default: return false
  }
}

func formatObserved(_ value: JsonElement) -> String {
  func list(_ open: String, _ parts: [String], _ close: String) -> String {
    parts.isEmpty ? open + close : open + " " + parts.joined(separator: ", ") + " " + close
  }
  switch value {
  case .null: return "null"
  case .number(let number): return number
  case .boolean(let flag): return String(flag)
  case .string(let units):
    let text = String(decoding: units, as: UTF16.self)
    let mark = text.contains("'") && !text.contains("\"") ? "\"" : "'"
    return mark
      + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
        of: mark, with: "\\" + mark
      ).replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")
      .replacingOccurrences(of: "\t", with: "\\t") + mark
  case .array(let items): return list("[", items.map(formatObserved), "]")
  case .object(let fields):
    return list(
      "{",
      fields.entries.map {
        "\(String(decoding:$0.key,as:UTF16.self)): \(formatObserved($0.value))"
      }, "}")
  }
}
