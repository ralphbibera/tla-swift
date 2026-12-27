import Foundation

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

private func legacyKind(_ kind: SyntaxTokenKind) -> TokenKind {
  switch kind {
  case .identifier: return .identifier
  case .number, .decimal: return .number
  case .string: return .string
  case .operatorToken: return .symbol
  case .keyword: return .identifier
  case .step: return .step
  case .separator: return .separator
  case .moduleEnd: return .moduleEnd
  case .end: return .endOfFile
  }
}

func tokenizeLegacy(_ source: String) throws -> [Token] {
  try tokenizeSyntax(source, isTlapm: false).map { token in
    let newlines = token.text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
    return Token(
      kind: legacyKind(token.kind), text: token.text, line: token.line, column: token.column,
      endLine: token.line + newlines, endColumn: token.endColumn)
  }
}

func parseLegacyModules(_ source: String) throws -> [ModuleSyntax] {
  do {
    return [syntaxLowerModule(try parseModule(source))]
  } catch let error as SyntaxParseError {
    throw SyntaxError(
      message: error.message, line: error.line, column: error.column,
      stackTrace: error.stackTrace)
  }
}

extension String {
  func replacingLineEndings() -> String {
    guard contains("\r\n") else { return self }
    return String(map { $0 == "\r\n" ? "\n" : $0 })
  }
}

enum Parser {
  private static func headerModuleName(_ line: String) -> String? {
    let scalars = Array(line.unicodeScalars)
    var index = 0
    func isSpace(_ value: UInt32) -> Bool {
      value == 32 || value == 9 || value == 11 || value == 12
    }
    func isWord(_ value: UInt32) -> Bool {
      (value >= 48 && value <= 57) || (value >= 65 && value <= 90)
        || (value >= 97 && value <= 122) || value == 95
    }
    var dashes = 0
    while index < scalars.count, scalars[index].value == 45 {
      dashes += 1
      index += 1
    }
    guard dashes >= 4 else { return nil }
    while index < scalars.count, isSpace(scalars[index].value) { index += 1 }
    let module = Array("MODULE".unicodeScalars)
    guard index + module.count <= scalars.count else { return nil }
    for (offset, scalar) in module.enumerated() where scalars[index + offset] != scalar {
      return nil
    }
    index += module.count
    let beforeName = index
    while index < scalars.count, isSpace(scalars[index].value) { index += 1 }
    guard index > beforeName else { return nil }
    let nameStart = index
    while index < scalars.count, isWord(scalars[index].value) { index += 1 }
    guard index > nameStart else { return nil }
    let name = String(String.UnicodeScalarView(scalars[nameStart..<index]))
    while index < scalars.count, isSpace(scalars[index].value) { index += 1 }
    var trailingDashes = 0
    while index < scalars.count, scalars[index].value == 45 {
      trailingDashes += 1
      index += 1
    }
    guard trailingDashes >= 3, index == scalars.count else { return nil }
    return name
  }

  static func extractModule(source: String, name: String) -> String? {
    var text = source
    if text.hasSuffix("\r\n") {
      text.removeLast(2)
    } else if text.hasSuffix("\n") || text.hasSuffix("\r") {
      text.removeLast()
    }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
      line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
    }
    guard let start = lines.firstIndex(where: { headerModuleName($0) == name }) else {
      return nil
    }
    let end = lines.indices.first { $0 > start && lines[$0].hasPrefix("====") }
    let section = end.map { Array(lines[start...$0]) } ?? Array(lines[start...])
    return section.joined(separator: "\n") + "\n"
  }
}
