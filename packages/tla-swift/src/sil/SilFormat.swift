import Foundation

let silFormatModule = #"""
  SilFormat(format, arguments) == SilNative
  SilFormatRefusal(format, arguments) == SilNative
  SilFormatted(format, arguments) ==
    LET refusal == SilFormatRefusal(format, arguments)
    IN IF refusal = "" THEN SilFormat(format, arguments)
       ELSE Assert(FALSE, "tla-swift can't model String(format:) with " \o refusal)
  """#

/// `String(format:)` is the one of Foundation, for the formats and arguments that C defines.
let silFormatOperators: [Builtin] = [
  defineOperator("SilFormatRefusal", 2) { arguments in
    let (format, values) = try readFormat(arguments)
    return .string(TlaString.get(findRefusal(format, values) ?? ""))
  },
  defineOperator("SilFormat", 2) { arguments in
    let (format, values) = try readFormat(arguments)
    let made = String(format: format, arguments: values.map(\.argument))
    if made.utf8.allSatisfy({ $0 < 0x80 }) { return .string(TlaString.get(made)) }
    let keepsBytes = swiftTextMode == .charactersAndBytes
    return .string(rankString(TlaString.get(try SwiftText.normalize(made, keepsBytes: keepsBytes))))
  },
]

private enum SilFormatValue {
  /// A number with the size that C sees.
  case integer(any CVarArg, isWide: Bool)
  case fraction(Double, any CVarArg)
  case text(String)
  case other(String)

  var argument: any CVarArg {
    switch self {
    case .integer(let number, _): return number
    case .fraction(_, let number): return number
    case .text(let text): return NSString(string: text)
    case .other: return 0
    }
  }
}

private func readFormat(_ arguments: ValueArray) throws -> (String, [SilFormatValue]) {
  guard case .string(let format) = arguments[0], let items = try getSequenceElements(arguments[1])
  else {
    throw try createModuleArgumentError("first", "SilFormat", "string", arguments[0])
  }
  return (format.text, try (0..<items.length).map { try readFormatValue(items[$0]) })
}

private func readFormatValue(_ item: Value) throws -> SilFormatValue {
  let record = try toFiniteFunction(item)
  var parts: [String: Value] = [:]
  for index in 0..<record.domain.length {
    if case .string(let name) = record.domain[index] { parts[name.text] = record.range[index] }
  }
  guard case .string(let type)? = parts["t"], let value = parts["v"] else {
    return .other("an unknown value")
  }
  switch (type.text, value) {
  case ("String", .string(let text)): return .text(text.text)
  case ("Double", .string(let text)), ("CGFloat", .string(let text)):
    let number = Double(text.text) ?? .nan
    return .fraction(number, number)
  case ("Float", .string(let text)):
    let number = Double(text.text) ?? .nan
    return .fraction(number, Float(number))
  case (let name, .number(let number)):
    guard let integer = makeInteger(number, name) else { return .other("a value of type \(name)") }
    return .integer(integer, isWide: integerBitWidth(name) == 64)
  default: return .other("a value of type \(type.text)")
  }
}

private func makeInteger(_ number: Int, _ type: String) -> (any CVarArg)? {
  switch type {
  case "Int": return number
  case "Int64": return Int64(number)
  case "Int32": return Int32(truncatingIfNeeded: number)
  case "Int16": return Int16(truncatingIfNeeded: number)
  case "Int8": return Int8(truncatingIfNeeded: number)
  case "UInt": return UInt(bitPattern: number)
  case "UInt64": return UInt64(bitPattern: Int64(number))
  case "UInt32": return UInt32(truncatingIfNeeded: number)
  case "UInt16": return UInt16(truncatingIfNeeded: number)
  case "UInt8": return UInt8(truncatingIfNeeded: number)
  default: return nil
  }
}

/// Why the result isn't the same everywhere, or why C doesn't define it. Nil when it is known.
private func findRefusal(_ format: String, _ values: [SilFormatValue]) -> String? {
  let texts = values.compactMap { if case .text(let text) = $0 { text } else { nil } }
  // NSString can take it for the mark of a byte order, and drop it.
  if ([format] + texts).contains(where: { $0.unicodeScalars.contains("\u{FEFF}") }) {
    return "U+FEFF"
  }
  var rest = format.unicodeScalars[...]
  var left = values[...]
  while let mark = rest.firstIndex(of: "%") {
    rest = rest[rest.index(after: mark)...]
    if rest.first == "%" {
      rest = rest.dropFirst()
      continue
    }
    let start = rest
    func take(_ allowed: String) -> String {
      let found = rest.prefix { allowed.unicodeScalars.contains($0) }
      rest = rest.dropFirst(found.count)
      return String(String.UnicodeScalarView(found))
    }
    _ = take("-+ #0")
    let width = take("0123456789")
    let precision = rest.first == "." ? String((take(".") + take("0123456789")).dropFirst()) : ""
    let size = take("hlqjzt")
    let kind = rest.first.map(Character.init)
    let end = rest.isEmpty ? rest.startIndex : rest.index(after: rest.startIndex)
    let text = "%" + String(String.UnicodeScalarView(start[..<end]))
    guard let kind, let count = Int("0" + width), let places = Int("0" + precision), count < 1000,
      places < 1000
    else { return text }
    rest = rest.dropFirst()
    guard let value = left.popFirst() else { return "fewer arguments than it has formats" }
    switch (kind, value) {
    case (_, .other(let name)): return name
    case ("d", .integer(_, let isWide)), ("i", .integer(_, let isWide)),
      ("u", .integer(_, let isWide)), ("x", .integer(_, let isWide)),
      ("X", .integer(_, let isWide)), ("o", .integer(_, let isWide)):
      guard ["", "h", "hh", "l", "ll", "q", "j", "z", "t"].contains(size) else { return text }
      if !["", "h", "hh"].contains(size), !isWide {
        return "\(text) and a number of fewer than 64 bits"
      }
    case ("f", .fraction(let number, _)), ("F", .fraction(let number, _)),
      ("e", .fraction(let number, _)), ("E", .fraction(let number, _)),
      ("g", .fraction(let number, _)), ("G", .fraction(let number, _)):
      guard ["", "l"].contains(size) else { return text }
      if number.isNaN { return "a NaN, which has another text on other systems" }
    case ("@", .text(let item)):
      guard size.isEmpty else { return text }
      if text != "%@", !item.utf8.allSatisfy({ $0 < 0x80 }) {
        return "\(text) and text outside ASCII"
      }
    case ("d", _), ("i", _), ("u", _), ("x", _), ("X", _), ("o", _), ("f", _), ("F", _), ("e", _),
      ("E", _), ("g", _), ("G", _), ("@", _):
      return "\(text) and an argument of another type"
    default: return text
    }
  }
  return nil
}
