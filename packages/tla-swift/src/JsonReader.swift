/// tla-ts src/json-reader.ts

enum JsonElement {
  case null
  case boolean(Bool)
  case string([UInt16])
  /// The literal of a number.
  case number(String)
  case array([JsonElement])
  case object(OrderedMap<[UInt16], JsonElement>)
}

private struct Keyword {
  let lower: [UInt16]
  let upper: [UInt16]
  let token: Peeked
}

private enum JsonScope {
  case emptyArray
  case nonemptyArray
  case emptyObject
  case danglingName
  case nonemptyObject
  case emptyDocument
  case nonemptyDocument
}

private enum Peeked {
  case none
  case beginObject
  case endObject
  case beginArray
  case endArray
  case `true`
  case `false`
  case null
  case singleQuoted
  case doubleQuoted
  case unquoted
  case singleQuotedName
  case doubleQuotedName
  case unquotedName
  case number
  case eof
}

private enum NumberChar {
  case none
  case sign
  case digit
  case decimal
  case fractionDigit
  case exponentE
  case exponentSign
  case exponentDigit
}

private let literalKeywords = [
  Keyword(lower: Array("true".utf16), upper: Array("TRUE".utf16), token: .true),
  Keyword(lower: Array("false".utf16), upper: Array("FALSE".utf16), token: .false),
  Keyword(lower: Array("null".utf16), upper: Array("NULL".utf16), token: .null),
]

private let bufferSize = 1024
private let nestingLimit = 255
private let nonExecutePrefix = Array(")]}'\n".utf16)
private let malformedJsonGuide =
  "\nSee https://github.com/google/gson/blob/main/Troubleshooting.md#malformed-json"

/// The UTF-16 unit of an ASCII character.
private func unit(_ character: Unicode.Scalar) -> UInt16 { UInt16(character.value) }

private let newline = unit("\n")
private let tab = unit("\t")
private let formFeed = unit("\u{c}")
private let carriageReturn = unit("\r")
private let space = unit(" ")
private let quote = unit("\"")
private let apostrophe = unit("'")
private let backslash = unit("\\")
private let slash = unit("/")
private let hash = unit("#")

private func toText(_ units: some Sequence<UInt16>) -> String {
  String(decoding: Array(units), as: UTF16.self)
}

func readJson(_ text: [UInt16]) throws -> JsonElement {
  let byteOrderMarkLength = text.first == 0xfeff ? 1 : 0
  var position = byteOrderMarkLength
  var lineNumber = 0
  var lineStart = byteOrderMarkLength
  var isLenient = true
  var peeked = Peeked.none
  var peekedNumberLength = 0
  var stack = [JsonScope.emptyDocument]
  var pathNames: [[UInt16]?] = [nil]
  var pathIndices = [0]

  func getPath() -> String {
    var path = "$"
    for index in 0..<stack.count {
      let scope = stack[index]
      if scope == .emptyArray || scope == .nonemptyArray {
        path += "[\(pathIndices[index])]"
      } else if scope == .emptyDocument || scope == .nonemptyDocument {
        path += ""
      } else {
        path += "." + (pathNames[index].map { toText($0) } ?? "")
      }
    }
    return path
  }

  func getLocation() -> String {
    " at line \(lineNumber + 1) column \(position - lineStart + 1) path \(getPath())"
  }

  func createSyntaxError(_ message: String) -> TlaEvaluationError {
    TlaEvaluationError(
      "com.google.gson.stream.MalformedJsonException: \(message)\(getLocation())\(malformedJsonGuide)"
    )
  }

  func createEndOfInputError() -> TlaEvaluationError {
    TlaEvaluationError("java.io.EOFException: End of input\(getLocation())")
  }

  func checkLenient() throws {
    if !isLenient {
      throw createSyntaxError(
        "Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON")
    }
  }

  func isLiteral(_ char: UInt16) throws -> Bool {
    if char == slash || char == backslash || char == unit(";") || char == hash || char == unit("=")
    {
      try checkLenient()
      return false
    }
    switch char {
    case unit("{"), unit("}"), unit("["), unit("]"), unit(":"), unit(","), space, tab, formFeed,
      carriageReturn, newline:
      return false
    default:
      return true
    }
  }

  func skipToEndOfLine() {
    while position < text.count {
      let char = text[position]
      position += 1
      if char == newline {
        lineNumber += 1
        lineStart = position
        return
      }
      if char == carriageReturn { return }
    }
  }

  func skipTo(_ target: [UInt16]) -> Bool {
    while position + target.count <= text.count {
      if text[position] == newline {
        lineNumber += 1
        lineStart = position + 1
      } else if text[position...].starts(with: target) {
        return true
      }
      position += 1
    }
    return false
  }

  func nextNonWhitespace() throws -> UInt16? {
    while position < text.count {
      let char = text[position]
      position += 1
      if char == newline {
        lineNumber += 1
        lineStart = position
      } else if char == slash {
        if position == text.count { return char }
        try checkLenient()
        let next = text[position]
        if next != unit("*") && next != slash { return char }
        position += 1
        if next == slash {
          skipToEndOfLine()
        } else if skipTo(Array("*/".utf16)) {
          position += 2
        } else {
          throw createSyntaxError("Unterminated comment")
        }
      } else if char == hash {
        try checkLenient()
        skipToEndOfLine()
      } else if char != space && char != carriageReturn && char != tab {
        return char
      }
    }
    return nil
  }

  func nextNonWhitespaceBeforeEnd() throws -> UInt16 {
    guard let char = try nextNonWhitespace() else { throw createEndOfInputError() }
    return char
  }

  func peekKeyword() throws -> Peeked {
    var keyword: Keyword? = nil
    for candidate in literalKeywords {
      if position < text.count
        && (text[position] == candidate.lower[0] || text[position] == candidate.upper[0])
      {
        keyword = candidate
        break
      }
    }
    guard let keyword else { return .none }
    let length = keyword.lower.count
    for index in 0..<length {
      if position + index >= text.count { return .none }
      let char = text[position + index]
      if char != keyword.lower[index] && char != keyword.upper[index] { return .none }
    }
    if position + length < text.count {
      if try isLiteral(text[position + length]) { return .none }
    }
    position += length
    return keyword.token
  }

  func peekNumber() throws -> Peeked {
    var last = NumberChar.none
    var isLeadingZero = false
    var index = 0
    scan: while position + index < text.count {
      if index == bufferSize { return .none }
      let char = text[position + index]
      if char == unit("-") {
        if last == .none {
          last = .sign
        } else if last == .exponentE {
          last = .exponentSign
        } else {
          return .none
        }
      } else if char == unit("+") {
        if last != .exponentE { return .none }
        last = .exponentSign
      } else if char == unit("e") || char == unit("E") {
        if last != .digit && last != .fractionDigit { return .none }
        last = .exponentE
      } else if char == unit(".") {
        if last != .digit { return .none }
        last = .decimal
      } else if char < unit("0") || char > unit("9") {
        if try isLiteral(char) { return .none }
        break scan
      } else if last == .sign || last == .none {
        isLeadingZero = char == unit("0")
        last = .digit
      } else if last == .digit {
        if isLeadingZero { return .none }
      } else if last == .decimal {
        last = .fractionDigit
      } else if last == .exponentE || last == .exponentSign {
        last = .exponentDigit
      }
      index += 1
    }
    if index == bufferSize { return .none }
    let isComplete = last == .digit || last == .fractionDigit || last == .exponentDigit
    if !isComplete { return .none }
    peekedNumberLength = index
    return .number
  }

  func doPeek() throws -> Peeked {
    let top = stack.count - 1
    let peekStack = stack[top]
    if peekStack == .emptyArray {
      stack[top] = .nonemptyArray
    } else if peekStack == .nonemptyArray {
      let char = try nextNonWhitespaceBeforeEnd()
      if char == unit("]") { return .endArray }
      if char == unit(";") {
        try checkLenient()
      } else if char != unit(",") {
        throw createSyntaxError("Unterminated array")
      }
    } else if peekStack == .emptyObject || peekStack == .nonemptyObject {
      stack[top] = .danglingName
      if peekStack == .nonemptyObject {
        let separator = try nextNonWhitespaceBeforeEnd()
        if separator == unit("}") { return .endObject }
        if separator == unit(";") {
          try checkLenient()
        } else if separator != unit(",") {
          throw createSyntaxError("Unterminated object")
        }
      }
      let char = try nextNonWhitespaceBeforeEnd()
      if char == quote { return .doubleQuotedName }
      if char == apostrophe {
        try checkLenient()
        return .singleQuotedName
      }
      if char == unit("}") {
        if peekStack != .nonemptyObject { return .endObject }
        throw createSyntaxError("Expected name")
      }
      try checkLenient()
      position -= 1
      if try isLiteral(char) { return .unquotedName }
      throw createSyntaxError("Expected name")
    } else if peekStack == .danglingName {
      stack[top] = .nonemptyObject
      let char = try nextNonWhitespaceBeforeEnd()
      if char == unit("=") {
        try checkLenient()
        if position < text.count && text[position] == unit(">") { position += 1 }
      } else if char != unit(":") {
        throw createSyntaxError("Expected ':'")
      }
    } else if peekStack == .emptyDocument {
      if try nextNonWhitespace() == nil { return .eof }
      position -= 1
      if text[position...].starts(with: nonExecutePrefix) { position += nonExecutePrefix.count }
      stack[top] = .nonemptyDocument
    } else if peekStack == .nonemptyDocument {
      if try nextNonWhitespace() == nil { return .eof }
      try checkLenient()
      position -= 1
    }

    let char = try nextNonWhitespace()
    guard let char else {
      if peekStack == .emptyDocument { return .eof }
      throw createEndOfInputError()
    }
    if char == unit("]") && peekStack == .emptyArray { return .endArray }
    if char == unit("]") || char == unit(";") || char == unit(",") {
      if peekStack != .emptyArray && peekStack != .nonemptyArray {
        throw createSyntaxError("Unexpected value")
      }
      try checkLenient()
      position -= 1
      return .null
    }
    if char == apostrophe {
      try checkLenient()
      return .singleQuoted
    }
    if char == quote { return .doubleQuoted }
    if char == unit("[") { return .beginArray }
    if char == unit("{") { return .beginObject }
    position -= 1
    let keyword = try peekKeyword()
    if keyword != .none { return keyword }
    let number = try peekNumber()
    if number != .none { return number }
    if try !isLiteral(text[position]) { throw createSyntaxError("Expected value") }
    try checkLenient()
    return .unquoted
  }

  func peek() throws -> Peeked {
    if peeked == .none { peeked = try doPeek() }
    return peeked
  }

  func readEscapeCharacter() throws -> UInt16 {
    if position == text.count { throw createSyntaxError("Unterminated escape sequence") }
    let escaped = text[position]
    position += 1
    if escaped == unit("u") {
      if position + 4 > text.count { throw createSyntaxError("Unterminated escape sequence") }
      let digits = Array(text[position..<(position + 4)])
      guard
        digits.allSatisfy({
          (unit("0")...unit("9")).contains($0) || (unit("a")...unit("f")).contains($0)
            || (unit("A")...unit("F")).contains($0)
        }), let code = UInt16(toText(digits), radix: 16)
      else {
        throw createSyntaxError("Malformed Unicode escape \\u\(toText(digits))")
      }
      position += 4
      return code
    }
    switch escaped {
    case unit("t"): return tab
    case unit("b"): return 8
    case unit("n"): return newline
    case unit("r"): return carriageReturn
    case unit("f"): return formFeed
    default: break
    }
    if escaped == newline {
      lineNumber += 1
      lineStart = position
      return escaped
    }
    if escaped == apostrophe || escaped == quote || escaped == backslash || escaped == slash {
      return escaped
    }
    throw createSyntaxError("Invalid escape sequence")
  }

  func nextQuotedValue(_ quote: UInt16) throws -> [UInt16] {
    var result: [UInt16] = []
    var start = position
    while position < text.count {
      let char = text[position]
      position += 1
      if char == quote { return result + Array(text[start..<(position - 1)]) }
      if char == backslash {
        result += Array(text[start..<(position - 1)])
        result.append(try readEscapeCharacter())
        start = position
      } else if char == newline {
        lineNumber += 1
        lineStart = position
      }
    }
    throw createSyntaxError("Unterminated string")
  }

  func nextUnquotedValue() throws -> [UInt16] {
    let start = position
    while position < text.count, try isLiteral(text[position]) { position += 1 }
    return Array(text[start..<position])
  }

  func push(_ scope: JsonScope) throws {
    if stack.count - 1 >= nestingLimit {
      throw TlaEvaluationError(
        "com.google.gson.stream.MalformedJsonException: Nesting limit \(nestingLimit) reached\(getLocation())"
      )
    }
    stack.append(scope)
    pathNames.append(nil)
    pathIndices.append(0)
    peeked = .none
  }

  func pop() {
    _ = stack.popLast()
    _ = pathNames.popLast()
    _ = pathIndices.popLast()
    pathIndices[stack.count - 1] += 1
    peeked = .none
  }

  func hasNext() throws -> Bool {
    let token = try peek()
    return token != .endObject && token != .endArray && token != .eof
  }

  func nextName() throws -> [UInt16] {
    let token = try peek()
    let name: [UInt16]
    if token == .unquotedName {
      name = try nextUnquotedValue()
    } else {
      name = try nextQuotedValue(token == .singleQuotedName ? apostrophe : quote)
    }
    peeked = .none
    pathNames[stack.count - 1] = name
    return name
  }

  func nextTerminal(_ token: Peeked) throws -> JsonElement {
    if token == .true || token == .false { return .boolean(token == .true) }
    if token == .null { return .null }
    if token == .number {
      position += peekedNumberLength
      return .number(toText(text[(position - peekedNumberLength)..<position]))
    }
    if token == .unquoted { return .string(try nextUnquotedValue()) }
    return .string(try nextQuotedValue(token == .singleQuoted ? apostrophe : quote))
  }

  func readElement() throws -> JsonElement {
    let token = try peek()
    if token == .beginArray {
      try push(.emptyArray)
      var elements: [JsonElement] = []
      while try hasNext() { elements.append(try readElement()) }
      pop()
      return .array(elements)
    }
    if token == .beginObject {
      try push(.emptyObject)
      let members = OrderedMap<[UInt16], JsonElement>()
      while try hasNext() {
        let name = try nextName()
        members.set(name, try readElement())
      }
      pop()
      return .object(members)
    }
    let element = try nextTerminal(token)
    peeked = .none
    pathIndices[stack.count - 1] += 1
    return element
  }

  if try peek() == .eof { return .null }
  let element = try readElement()
  isLenient = false
  if case .null = element {} else { _ = try peek() }
  return element
}
