enum TokenKind {
  case identifier, number, string, symbol, step, separator, moduleEnd, endOfFile
}

struct Token {
  let kind: TokenKind
  let text: String
  let line: Int
  let column: Int
  let endLine: Int
  let endColumn: Int
}

struct SyntaxError: Error {
  let message: String
  let line: Int
  let column: Int
  let stackTrace: [String]

  init(message: String, line: Int, column: Int, stackTrace: [String] = []) {
    self.message = message
    self.line = line
    self.column = column
    self.stackTrace = stackTrace
  }
}

struct Lexer {
  private static let symbols: [String] = [
    "-+->", "::=", "...", "|->", "<=>", "(\\X)", "(+)", "(-)", "(.)", "(/)", "/\\", "\\/", "<<",
    ">>", "[]", "<>", "~>", "=>", "==", "=<", "<=", ">=", "=|", "/=", "->", "<-", "|-", "|=", "||",
    "-|", "..", ":=", ":>", "::", "<:", "^+", "^*", "^#", "^^", "**", "++", "--", "//", "##", "%%",
    "&&", "$$", "??", "!!", "@@", "-.",
  ]
  private static let symbolsByFirst: [Character: [[Character]]] = {
    var table: [Character: [[Character]]] = [:]
    for symbol in symbols { table[symbol.first!, default: []].append(Array(symbol)) }
    return table
  }()
  private static let singles = Set("=<>+-*/^&|%$#~@!:.,()[]{}'_\\")

  private let characters: [Character]
  private var index = 0
  private var line = 1
  private var column = 1
  private var tokens: [Token] = []

  init(_ source: String) {
    characters = Array(source.replacingLineEndings())
  }

  static func tokenize(_ source: String) throws -> [Token] {
    var lexer = Lexer(source)
    return try lexer.run()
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

  private mutating func emit(_ kind: TokenKind, length: Int, text: String? = nil) {
    let content = text ?? String(characters[index..<index + length])
    let start = (line, column)
    advance(by: length)
    tokens.append(
      Token(
        kind: kind, text: content, line: start.0, column: start.1, endLine: line,
        endColumn: column - 1))
  }

  private func startsWith(_ text: [Character], at offset: Int = 0) -> Bool {
    guard index + offset + text.count <= characters.count else { return false }
    for (position, character) in text.enumerated()
    where characters[index + offset + position] != character {
      return false
    }
    return true
  }

  private func countRun(of character: Character) -> Int {
    var count = 0
    while peek(count) == character { count += 1 }
    return count
  }

  private mutating func skipToModuleHeader() -> Bool {
    let header = Array("MODULE")
    while index < characters.count {
      let dashes = countRun(of: "-")
      guard dashes >= 4 else {
        advance(by: max(dashes, 1))
        continue
      }
      var offset = dashes
      while let next = peek(offset), next == " " || next == "\t" || next == "\n" { offset += 1 }
      if startsWith(header, at: offset) { return true }
      advance(by: dashes)
    }
    return false
  }

  private mutating func skipBlockComment() throws {
    let start = (line, column)
    var depth = 0
    while index < characters.count {
      if startsWith(["(", "*"]) {
        depth += 1
        advance(by: 2)
      } else if startsWith(["*", ")"]) {
        depth -= 1
        advance(by: 2)
        if depth == 0 { return }
      } else {
        advance()
      }
    }
    throw SyntaxError(
      message: "Lexical {error: EOF reached, possibly open comment starting around line \(start.0)",
      line: start.0, column: start.1)
  }

  private mutating func readString() throws {
    let start = (line, column)
    var text = ""
    advance()
    while true {
      guard let character = peek(), character != "\n" else {
        var escaped = ""
        for character in "\"" + text {
          switch character {
          case "\"": escaped += "\\\""
          case "\\": escaped += "\\\\"
          case "\n": escaped += "\\n"
          case "\t": escaped += "\\t"
          case "\r": escaped += "\\r"
          default: escaped.append(character)
          }
        }
        throw SyntaxError(
          message:
            "Lexical error at line \(line), column \(column).  Encountered: \"\\n\" (10), after : \"\(escaped)\"",
          line: line, column: column)
      }
      advance()
      if character == "\"" { break }
      guard character == "\\" else {
        text.append(character)
        continue
      }
      guard let escape = peek() else { continue }
      let escapes: [Character: Character] = [
        "\"": "\"", "\\": "\\", "t": "\t", "n": "\n", "f": "\u{0C}", "r": "\r",
      ]
      guard let value = escapes[escape] else {
        throw SyntaxError(message: "Invalid escape", line: line, column: column)
      }
      advance()
      text.append(value)
    }
    tokens.append(
      Token(
        kind: .string, text: text, line: start.0, column: start.1, endLine: line,
        endColumn: column - 1))
  }

  private func readRadixLength() -> Int? {
    guard peek() == "\\", let radix = peek(1) else { return nil }
    let digits: String
    switch radix {
    case "b", "B": digits = "01"
    case "o", "O": digits = "01234567"
    case "h", "H": digits = "0123456789abcdefABCDEF"
    default: return nil
    }
    var length = 2
    while let next = peek(length), digits.contains(next) { length += 1 }
    if let next = peek(length), next.isTLAIdentifier { return nil }
    return length > 2 ? length : nil
  }

  private func readStepLength() -> Int? {
    guard peek() == "<", let first = peek(1) else { return nil }
    var length = 1
    if first == "*" || first == "+" {
      length = 2
    } else {
      while let next = peek(length), next.isTLADigit { length += 1 }
    }
    guard length > 1, peek(length) == ">" else { return nil }
    length += 1
    while let next = peek(length), next.isTLAIdentifier { length += 1 }
    while peek(length) == "." && peek(length + 1) != "." { length += 1 }
    return length
  }

  private mutating func readWord() {
    var length = 0
    while let next = peek(length), next.isTLAIdentifier { length += 1 }
    let word = characters[index..<index + length]
    guard word.contains(where: { $0.isTLALetter }) else {
      if word.first == "_" {
        emit(.symbol, length: 1)
        return
      }
      length = 0
      while let next = peek(length), next.isTLADigit { length += 1 }
      if peek(length) == ".", let next = peek(length + 1), next.isTLADigit {
        length += 1
        while let next = peek(length), next.isTLADigit { length += 1 }
      }
      emit(.number, length: length)
      return
    }
    if length > 3, word.starts(with: ["W", "F", "_"]) || word.starts(with: ["S", "F", "_"]) {
      emit(.symbol, length: 3)
      return
    }
    if length == 3, word.elementsEqual(["W", "F", "_"]) || word.elementsEqual(["S", "F", "_"]) {
      emit(.symbol, length: 3)
      return
    }
    emit(.identifier, length: length)
  }

  private mutating func run() throws -> [Token] {
    var depth = 0
    var hasSeenModule = false
    while index < characters.count {
      if depth == 0 && tokens.last?.kind != .separator {
        if hasSeenModule || !skipToModuleHeader() { break }
        hasSeenModule = true
      }
      guard let character = peek() else { break }
      if character == " " || character == "\n" || character == "\t" || character == "\r"
        || character == "\u{0C}"
      {
        advance()
        continue
      }
      if startsWith(["\\", "*"]) {
        while let next = peek(), next != "\n", next != "\r" { advance() }
        continue
      }
      if startsWith(["(", "*"]) {
        try skipBlockComment()
        continue
      }
      if character == "\"" {
        try readString()
        continue
      }
      if character == "-" {
        let run = countRun(of: "-")
        if run >= 4 {
          emit(.separator, length: run)
          continue
        }
      }
      if character == "=" {
        let run = countRun(of: "=")
        if run >= 4 {
          emit(.moduleEnd, length: run)
          depth -= 1
          continue
        }
      }
      if let length = readRadixLength() {
        emit(.number, length: length)
        continue
      }
      if ["ℕ", "ℤ", "ℝ"].contains(character) {
        emit(.identifier, length: 1, text: String(character))
        continue
      }
      if character.isTLAIdentifier {
        readWord()
        if tokens.last?.text == "MODULE" { depth += 1 }
        continue
      }
      if character == "\\", let next = peek(1), next.isTLALetter {
        var length = 1
        while let next = peek(length), next.isTLALetter { length += 1 }
        emit(.symbol, length: length)
        continue
      }
      if let length = readStepLength() {
        emit(.step, length: length)
        continue
      }
      if (character == "]" && peek(1) == "_") || (startsWith([">", ">"]) && peek(2) == "_") {
        emit(.symbol, length: character == "]" ? 2 : 3)
        continue
      }
      if let match = Self.symbolsByFirst[character]?.first(where: { startsWith($0) }) {
        emit(.symbol, length: match.count)
        continue
      }
      let name = Operators.canonical(String(character))
      guard Self.singles.contains(character) || name != String(character) else {
        throw SyntaxError(
          message: "Lexical error at line \(line), column \(column).", line: line, column: column)
      }
      emit(
        name.first?.isTLALetter == true ? .identifier : .symbol, length: 1,
        text: name == String(character) && name != "LAMBDA" ? nil : name)
    }
    tokens.append(
      Token(
        kind: .endOfFile, text: "<EOF>", line: line, column: column, endLine: line,
        endColumn: column))
    return tokens
  }
}

extension Character {
  var isTLADigit: Bool { self >= "0" && self <= "9" }
  var isTLALetter: Bool { (self >= "a" && self <= "z") || (self >= "A" && self <= "Z") }
  var isTLAIdentifier: Bool { isTLALetter || isTLADigit || self == "_" }
}

extension String {
  func replacingLineEndings() -> String {
    guard contains("\r\n") else { return self }
    return String(map { $0 == "\r\n" ? "\n" : $0 })
  }
}

extension Lexer {
  /// Reads a config file, which has the same tokens as a module but no module header.
  static func tokenizeConfig(_ source: String) throws -> [Token] {
    var lexer = Lexer("---- MODULE config ----\n" + source + "\n====\n")
    return Array(try lexer.run().dropFirst(4).dropLast(2)).map {
      Token(
        kind: $0.kind, text: $0.text, line: $0.line - 1, column: $0.column,
        endLine: $0.endLine - 1, endColumn: $0.endColumn)
    }
  }
}
