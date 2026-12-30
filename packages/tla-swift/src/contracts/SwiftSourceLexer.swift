import Foundation

enum SwiftSourceTokenKind: Equatable {
  case identifier(String)
  case integer(SwiftSourceInteger)
  case string(String)
  case stringInterpolationStart(String)
  case stringInterpolationMiddle(String)
  case stringInterpolationEnd(String)
  case symbol(String)
  case docComment(String)
  case endOfFile

  var description: String {
    switch self {
    case .identifier(let name): return "'\(name)'"
    case .integer(let value): return "'\(value)'"
    case .string(let value): return "string \"\(value)\""
    case .stringInterpolationStart(let value): return "string interpolation \"\(value)\\(\""
    case .stringInterpolationMiddle(let value): return "string interpolation \")\(value)\\(\""
    case .stringInterpolationEnd(let value): return "string interpolation \")\(value)\""
    case .symbol(let symbol): return "'\(symbol)'"
    case .docComment: return "doc comment"
    case .endOfFile: return "end of file"
    }
  }
}

struct SwiftSourceToken: Equatable {
  let kind: SwiftSourceTokenKind
  let line: Int
  let column: Int
}

struct SwiftSourceLexer {
  private static let multiSymbols = [
    "??", "-=", "+=", "*=", "/=", "%=", "&+", "&-", "&*", "->", "===", "!==", "==", "!=",
    "<=", ">=", "&&", "||", "...", "..<", "<<", ">>",
  ]
  private static let singleSymbols = Set("{ } ( ) [ ] : , . ; = < > + - * / % ! ? & @ | ^ ~")

  private let characters: [Character]
  private var index = 0
  private var line: Int
  private var column = 1
  private var tokens: [SwiftSourceToken] = []
  private var interpolationDepths: [Int] = []

  init(_ source: String, line: Int = 1) {
    characters = Array(
      source.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n"))
    self.line = line
  }

  static func tokenize(_ source: String, line: Int = 1) throws -> [SwiftSourceToken] {
    var lexer = SwiftSourceLexer(source, line: line)
    return try lexer.run()
  }

  private mutating func run() throws -> [SwiftSourceToken] {
    while index < characters.count {
      let character = characters[index]
      if character == "\n" {
        advance()
        continue
      }
      if character == " " || character == "\t" {
        advance()
        continue
      }
      if character == "/" && peek(1) == "/" {
        lexLineComment()
        continue
      }
      if character == "/" && peek(1) == "*" {
        try skipBlockComment()
        continue
      }
      if matchMultiSymbol() {
        continue
      }
      if character == "(" && !interpolationDepths.isEmpty {
        interpolationDepths[interpolationDepths.count - 1] += 1
        emitSymbol("(", length: 1)
        continue
      }
      if character == ")" && !interpolationDepths.isEmpty {
        if interpolationDepths[interpolationDepths.count - 1] > 0 {
          interpolationDepths[interpolationDepths.count - 1] -= 1
          emitSymbol(")", length: 1)
        } else {
          interpolationDepths.removeLast()
          try lexString(continuing: true)
        }
        continue
      }
      if Self.singleSymbols.contains(character) {
        emitSymbol(String(character), length: 1)
        continue
      }
      if Self.isIdentifierStart(character) {
        lexIdentifier()
        continue
      }
      if character.isASCII && character.isNumber {
        try lexInteger()
        continue
      }
      if character == "\"" {
        try lexString()
        continue
      }
      throw SwiftSourceError(
        "unsupported character '\(character)'", line: line, column: column)
    }
    if !interpolationDepths.isEmpty {
      throw SwiftSourceError(
        "unterminated string interpolation", line: line, column: column)
    }
    tokens.append(SwiftSourceToken(kind: .endOfFile, line: line, column: column))
    return tokens
  }

  private func peek(_ offset: Int = 0) -> Character? {
    index + offset < characters.count ? characters[index + offset] : nil
  }

  private mutating func advance() {
    if characters[index] == "\n" {
      line += 1
      column = 1
    } else {
      column += 1
    }
    index += 1
  }

  private mutating func advance(by count: Int) {
    for _ in 0..<count { advance() }
  }

  private mutating func emitSymbol(_ text: String, length: Int) {
    let start = (line, column)
    advance(by: length)
    tokens.append(SwiftSourceToken(kind: .symbol(text), line: start.0, column: start.1))
  }

  private mutating func emitIdentifier(_ text: String, start: (Int, Int)) {
    tokens.append(SwiftSourceToken(kind: .identifier(text), line: start.0, column: start.1))
  }

  private mutating func emitInteger(_ value: SwiftSourceInteger, start: (Int, Int)) {
    tokens.append(SwiftSourceToken(kind: .integer(value), line: start.0, column: start.1))
  }

  private mutating func emitString(_ value: String, start: (Int, Int)) {
    tokens.append(SwiftSourceToken(kind: .string(value), line: start.0, column: start.1))
  }

  private mutating func matchMultiSymbol() -> Bool {
    for symbol in Self.multiSymbols where startsWith(symbol) {
      emitSymbol(symbol, length: symbol.count)
      return true
    }
    return false
  }

  private func startsWith(_ text: String) -> Bool {
    let pieces = Array(text)
    guard index + pieces.count <= characters.count else { return false }
    for (offset, character) in pieces.enumerated()
    where characters[index + offset] != character {
      return false
    }
    return true
  }

  private static func isIdentifierStart(_ character: Character) -> Bool {
    character == "_" || character == "$" || (character.isASCII && character.isLetter)
  }

  private static func isIdentifierContinue(_ character: Character) -> Bool {
    isIdentifierStart(character) || (character.isASCII && character.isNumber)
  }

  private mutating func lexIdentifier() {
    let start = (line, column)
    var name = ""
    while let character = peek(), Self.isIdentifierContinue(character) {
      name.append(character)
      advance()
    }
    emitIdentifier(name, start: start)
  }

  private mutating func lexInteger() throws {
    let start = (line, column)
    var digits = ""
    var trailingUnderscore = false
    while let character = peek() {
      if character == "_" {
        if digits.isEmpty || trailingUnderscore {
          throw SwiftSourceError(
            "invalid underscore in integer literal", line: start.0, column: start.1)
        }
        trailingUnderscore = true
        advance()
      } else if character.isASCII && character.isNumber {
        digits.append(character)
        trailingUnderscore = false
        advance()
      } else {
        break
      }
    }
    if trailingUnderscore {
      throw SwiftSourceError(
        "invalid underscore in integer literal", line: start.0, column: start.1)
    }
    if let next = peek(), next == ".", let digit = peek(1), digit.isASCII && digit.isNumber {
      throw SwiftSourceError(
        "floating-point literals are not supported", line: start.0, column: start.1)
    }
    if let next = peek(), Self.isIdentifierStart(next) {
      throw SwiftSourceError(
        "unsupported numeric literal", line: start.0, column: start.1)
    }
    guard UInt64(digits) != nil else {
      throw SwiftSourceError(
        "integer literal is out of range", line: start.0, column: start.1)
    }
    emitInteger(SwiftSourceInteger(digits), start: start)
  }

  private mutating func lexString(continuing: Bool = false) throws {
    let start = (line, column)
    if !continuing && peek(1) == "\"" && peek(2) == "\"" {
      throw SwiftSourceError(
        "multiline string literals are not supported", line: start.0, column: start.1)
    }
    advance()
    var value = ""
    while true {
      guard let character = peek() else {
        throw SwiftSourceError(
          "unterminated string literal", line: start.0, column: start.1)
      }
      if character == "\n" {
        throw SwiftSourceError(
          "unterminated string literal", line: start.0, column: start.1)
      }
      if character == "\"" {
        advance()
        if continuing {
          tokens.append(
            SwiftSourceToken(kind: .stringInterpolationEnd(value), line: start.0, column: start.1))
        } else {
          emitString(value, start: start)
        }
        return
      }
      if character == "\\" {
        advance()
        guard let escape = peek() else {
          throw SwiftSourceError(
            "unterminated string literal", line: start.0, column: start.1)
        }
        switch escape {
        case "\\": value.append("\\")
        case "\"": value.append("\"")
        case "n":
          guard value.last != "\r" else { throw makeCharacterError() }
          value.append("\n")
        case "t": value.append("\t")
        case "r": value.append("\r")
        case "0": value.append("\0")
        case "(":
          advance()
          interpolationDepths.append(0)
          tokens.append(
            SwiftSourceToken(
              kind: continuing
                ? .stringInterpolationMiddle(value) : .stringInterpolationStart(value),
              line: start.0, column: start.1))
          return
        default:
          throw SwiftSourceError(
            "unsupported string escape '\\\(escape)'", line: line, column: column)
        }
        advance()
      } else {
        guard character.utf16.count == 1, "a\(character)".count == 2 else {
          throw makeCharacterError()
        }
        value.append(character)
        advance()
      }
    }
  }

  private func makeCharacterError() -> SwiftSourceError {
    SwiftSourceError(
      "a character made of several UTF-16 units is not supported in a string: TLA+ counts each unit",
      line: line, column: column)
  }

  private mutating func lexLineComment() {
    let start = (line, column)
    var slashes = 0
    while peek(slashes) == "/" { slashes += 1 }
    advance(by: slashes)
    var content = ""
    while let character = peek(), character != "\n" {
      content.append(character)
      advance()
    }
    guard slashes == 3 else { return }
    if content.hasPrefix(" ") { content.removeFirst() }
    tokens.append(SwiftSourceToken(kind: .docComment(content), line: start.0, column: start.1))
  }

  private mutating func skipBlockComment() throws {
    let start = (line, column)
    advance(by: 2)
    var depth = 1
    while depth > 0 {
      guard index < characters.count else {
        throw SwiftSourceError(
          "unterminated block comment", line: start.0, column: start.1)
      }
      if startsWith("/*") {
        depth += 1
        advance(by: 2)
      } else if startsWith("*/") {
        depth -= 1
        advance(by: 2)
      } else {
        advance()
      }
    }
  }
}
