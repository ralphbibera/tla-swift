struct ConfigError: Error {
  let code: Int
  let parameters: [String]

  init(_ code: Int, _ parameters: String...) {
    self.code = code
    self.parameters = parameters
  }
}

/// The contents of a TLC `.cfg` file.
struct Config {
  struct Constant {
    let name: String
    let arguments: [Value]
    let value: Value
    let module: String?
  }

  struct Override {
    let name: String
    let target: String
    let module: String?
  }

  struct Assignments {
    var values: [String: Value] = [:]
    var tables: [String: [Constant]] = [:]
    var targets: [String: String] = [:]

    func contains(_ name: String) -> Bool {
      values[name] != nil || tables[name] != nil || targets[name] != nil
    }
  }

  func assignments(in module: String?) throws -> Assignments {
    var result = Assignments()
    for row in constants where row.module == module {
      if row.arguments.isEmpty {
        result.values[row.name] = row.value
      } else {
        if let first = result.tables[row.name]?.first, first.arguments.count != row.arguments.count {
          throw ConfigError(Code.configOpArityInconsistent, row.name)
        }
        result.tables[row.name, default: []].append(row)
      }
    }
    for entry in overrides where entry.module == module {
      result.targets[entry.name] = entry.target
    }
    return result
  }

  static func table(_ rows: [Constant], dropping prefix: Int) -> Builtin {
    func describe(_ values: [Value]) -> String {
      values.map {
        if case .operation(let op) = $0 { return op.definition.name }
        return $0.description
      }.joined(separator: ", ")
    }
    func tableDescription() -> String {
      "{ " + rows.map { "<" + describe($0.arguments + [$0.value]) + ">" }.joined(separator: ", ") + "}"
    }
    return { values in
      let arguments = Array(values.dropFirst(prefix))
      for row in rows {
        guard row.arguments.count == arguments.count else {
          throw EvaluationError(
            "Attempted to apply the operator \(tableDescription())\nwith wrong number of arguments.")
        }
        if try zip(row.arguments, arguments).allSatisfy({ expected, actual in
          if case .operation = actual { return false }
          return try expected.isEqual(to: actual)
        }) { return row.value }
      }
      throw EvaluationError(
        "Attempted to apply operator:\n\(tableDescription())\nto arguments (\(describe(arguments))), which is undefined.")
    }
  }

  var constants: [Constant] = []
  var overrides: [Override] = []
  var names: [String: [String]] = [:]
  var checksDeadlock: Bool?

  private static let singleKeywords: Set = [
    "INIT", "NEXT", "SPECIFICATION", "VIEW", "SYMMETRY", "ALIAS", "_PERIODIC", "_RL_REWARD",
  ]
  private static let listKeywords = [
    "INVARIANT": "INVARIANT", "INVARIANTS": "INVARIANT", "PROPERTY": "PROPERTY",
    "PROPERTIES": "PROPERTY", "CONSTRAINT": "CONSTRAINT", "CONSTRAINTS": "CONSTRAINT",
    "ACTION_CONSTRAINT": "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS": "ACTION_CONSTRAINT",
    "POSTCONDITION": "POSTCONDITION", "POSTCONDITIONS": "POSTCONDITION",
    "_POSSIBLE": "POSSIBLE",
  ]

  subscript(keyword: String) -> String? { names[keyword]?.first }

  private static func isKeyword(_ text: String) -> Bool {
    singleKeywords.contains(text) || listKeywords[text] != nil
      || ["CONSTANT", "CONSTANTS", "CHECK_DEADLOCK"].contains(text)
  }

  static func parse(_ source: String) throws -> Config {
    let tokens = try ConfigTokenizer.tokenize(source)
    var reader = ConfigReader(
      tokens: tokens, endLine: 1 + source.filter(\.isNewline).count)
    var config = Config()
    var assigned: Set<String> = []
    while let token = reader.next() {
      let line = String(token.line)
      if singleKeywords.contains(token.text) {
        guard let name = reader.next() else {
          throw ConfigError(Code.cfgMissingId, line, token.text)
        }
        guard assigned.insert(token.text).inserted else {
          throw ConfigError(Code.cfgTwiceKeyword, line, token.text)
        }
        config.names[token.text] = [name.text]
      } else if let keyword = listKeywords[token.text] {
        while let name = reader.peek, !isKeyword(name.text) {
          config.names[keyword, default: []].append(name.text)
          _ = reader.next()
        }
      } else if token.text == "CHECK_DEADLOCK" {
        guard let answer = reader.next() else {
          throw ConfigError(Code.cfgMissingId, line, token.text)
        }
        guard ["TRUE", "FALSE"].contains(answer.text) else {
          throw ConfigError(Code.cfgExpectedSymbol, line, "TRUE or FALSE")
        }
        guard assigned.insert(token.text).inserted else {
          throw ConfigError(Code.cfgTwiceKeyword, line, token.text)
        }
        config.checksDeadlock = answer.text == "TRUE"
      } else if token.text == "CONSTANT" || token.text == "CONSTANTS" {
        while let name = reader.peek, !isKeyword(name.text) {
          try config.parseConstant(&reader, keywordLine: line)
        }
      } else {
        throw ConfigError(Code.cfgExpectedSymbol, line, "a keyword")
      }
    }
    return config
  }

  private mutating func parseConstant(_ reader: inout ConfigReader, keywordLine: String) throws {
    var name = reader.next()!.text
    while reader.takeIf("!") { name += "!" + (reader.next()?.text ?? "") }
    func parseModule(after operation: String) throws -> String? {
      guard reader.takeIf("[") else { return nil }
      guard let module = reader.next() else {
        throw ConfigError(Code.cfgExpectId, reader.line, operation + "[")
      }
      guard reader.takeIf("]") else { throw ConfigError(Code.cfgExpectedSymbol, reader.line, "]") }
      return module.text
    }
    if reader.takeIf("<-") {
      let module = try parseModule(after: "<-")
      guard let target = reader.next() else {
        throw ConfigError(Code.cfgExpectId, reader.line, "<-" + (module == nil ? "" : "[mod]"))
      }
      overrides.append(Override(name: name, target: target.text, module: module))
      return
    }
    var arguments: [Value] = []
    if reader.takeIf("(") {
      repeat { arguments.append(try parseValue(&reader)) } while reader.takeIf(",")
      guard reader.takeIf(")") else { throw ConfigError(Code.cfgGeneral, keywordLine) }
    }
    guard reader.takeIf("=") else {
      throw ConfigError(Code.cfgExpectedSymbol, reader.line, "= or <-")
    }
    let module = try parseModule(after: "=")
    constants.append(
      Constant(
        name: name, arguments: arguments, value: try parseValue(&reader), module: module))
  }

  private func parseValue(_ reader: inout ConfigReader) throws -> Value {
    guard let token = reader.next() else {
      throw ConfigError(Code.cfgExpectedSymbol, reader.line, "a value")
    }
    switch token.kind {
    case .number:
      guard let number = Int32(token.text) else {
        if token.text.hasPrefix("\\") {
          throw Config.unexpected(
            "java.lang.NumberFormatException", "For input string: \"\(token.text)\"")
        }
        throw ConfigError(Code.integerTooBig, token.text)
      }
      return .integer(number)
    case .string:
      if token.text.contains("\\") {
        throw ConfigError(
          Code.cfgLexicalError,
          "escape sequences are not supported in strings at line \(token.line)")
      }
      let text = String(token.text.dropFirst().dropLast())
      return .string(text)
    default: break
    }
    if token.text == "TRUE" || token.text == "FALSE" { return .bool(token.text == "TRUE") }
    if token.text == "{" {
      var elements: [Value] = []
      if reader.takeIf("}") { return .emptySet }
      repeat { elements.append(try parseValue(&reader)) } while reader.takeIf(",")
      guard reader.takeIf("}") else { throw ConfigError(Code.cfgExpectedSymbol, reader.line, "}") }
      let set = EnumeratedSet(elements, isNormalized: false)
      do {
        try set.normalize()
      } catch let error as EvaluationError {
        throw Config.unexpected("java.lang.RuntimeException", error.message)
      }
      return .set(set)
    }
    return .model(try ModelValue.create(token.text))
  }

  private static func unexpected(_ exception: String, _ detail: String) -> ConfigError {
    ConfigError(
      Code.general,
      "TLC threw an unexpected exception.\nThis was probably caused by an error in the spec or model.\nSee the User Output or TLC Console for clues to what happened.\nThe exception was a \(exception)\n: \(detail)")
  }

  /// The configuration block in a monolithic `.tla` file named by `-config`.
  static func extract(source: String, name: String) -> String {
    var config = ""
    for line in source.replacingLineEndings().split(separator: "\n", omittingEmptySubsequences: false) {
      let text = String(line)
      if !config.isEmpty && text.hasPrefix("====") { break }
      if config.isEmpty && matchesConfigMarker(text, name: name) {
        config = " "
        continue
      }
      if !config.isEmpty { config += text + "\n" }
    }
    return config.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func matchesConfigMarker(_ line: String, name: String) -> Bool {
    let characters = Array(line)
    var index = 0
    func skipSpaces() {
      while index < characters.count, characters[index] == " " || characters[index] == "\t" { index += 1 }
    }
    func skipDashes() -> Int {
      let start = index
      while index < characters.count, characters[index] == "-" { index += 1 }
      return index - start
    }
    guard skipDashes() >= 4 else { return false }
    skipSpaces()
    for character in "CONFIG" {
      guard index < characters.count, characters[index] == character else { return false }
      index += 1
    }
    let beforeName = index
    skipSpaces()
    guard index > beforeName else { return false }
    for character in name {
      guard index < characters.count, characters[index] == character else { return false }
      index += 1
    }
    skipSpaces()
    guard skipDashes() >= 4 else { return false }
    return index == characters.count
  }
}

private struct ConfigToken {
  enum Kind { case identifier, number, string, symbol, moduleEnd, endOfFile }
  let kind: Kind
  let text: String
  let line: Int
  let column: Int
}

private struct ConfigReader {
  let tokens: [ConfigToken]
  let endLine: Int
  var index = 0

  var peek: ConfigToken? {
    index < tokens.count && tokens[index].kind != .endOfFile ? tokens[index] : nil
  }

  var line: String { String(peek?.line ?? endLine) }

  mutating func next() -> ConfigToken? {
    defer { index += 1 }
    return peek
  }

  mutating func takeIf(_ text: String) -> Bool {
    guard peek?.text == text, peek?.kind != .string else { return false }
    index += 1
    return true
  }
}


private struct ConfigTokenizer {
  private let characters: [Character]
  private var index = 0
  private var line = 1
  private var column = 1
  private var tokens: [ConfigToken] = []

  static func tokenize(_ source: String) throws -> [ConfigToken] {
    var tokenizer = ConfigTokenizer(Array(source.replacingLineEndings()))
    try tokenizer.run()
    return tokenizer.tokens
  }

  private init(_ characters: [Character]) { self.characters = characters }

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

  private mutating func emit(_ kind: ConfigToken.Kind, from startIndex: Int, line: Int, column: Int) {
    tokens.append(
      ConfigToken(
        kind: kind, text: String(characters[startIndex..<index]), line: line, column: column))
  }

  private mutating func run() throws {
    while index < characters.count {
      let character = characters[index]
      if character == " " || character == "\t" || character == "\r" || character == "\n" {
        advance()
        continue
      }
      if character == "(", peek(1) == "*" {
        advance()
        advance()
        var depth = 1
        while depth > 0 {
          if index >= characters.count {
            let eofLine = characters.filter { $0 == "\n" }.count + 2
            throw ConfigError(
              Code.cfgLexicalError,
              "Lexical error at line \(eofLine), column 0.  Encountered: <EOF> after : \"\"")
          }
          if peek() == "(", peek(1) == "*" {
            depth += 1
            advance()
            advance()
          } else if peek() == "*", peek(1) == ")" {
            depth -= 1
            advance()
            advance()
          } else {
            advance()
          }
        }
        continue
      }
      if character == "\\", peek(1) == "*" {
        advance()
        advance()
        while let current = peek(), current != "\n" { advance() }
        continue
      }
      let startLine = line
      let startColumn = column
      if character == "\"" {
        let start = index
        advance()
        var raw = "\""
        while true {
          guard let current = peek(), current != "\n" else {
            let after = "\\" + raw
            throw ConfigError(
              Code.cfgLexicalError,
              "Lexical error at line \(startLine), column \(column).  Encountered: \"\\n\" (10), after : \"\(after)\"")
          }
          if current == "\"" {
            raw += "\""
            advance()
            break
          }
          raw.append(current)
          advance()
          if current == "\\", let next = peek(), next != "\n" {
            raw.append(next)
            advance()
          }
        }
        emit(.string, from: start, line: startLine, column: startColumn)
        continue
      }
      if character == "\\", peek(1) == "b" || peek(1) == "h" || peek(1) == "o" {
        let start = index
        advance()
        advance()
        while let current = peek(), current.isConfigLetter || current.isConfigDigit { advance() }
        emit(.number, from: start, line: startLine, column: startColumn)
        continue
      }
      if character.isConfigLetter || character == "_" {
        let start = index
        while let current = peek(), current.isConfigLetter || current.isConfigDigit || current == "_" {
          advance()
        }
        emit(.identifier, from: start, line: startLine, column: startColumn)
        continue
      }
      if character.isConfigDigit {
        let start = index
        while let current = peek(), current.isConfigDigit { advance() }
        if let next = peek(), next.isConfigLetter || next == "_" {
          while let current = peek(), current.isConfigLetter || current.isConfigDigit || current == "_" {
            advance()
          }
          emit(.identifier, from: start, line: startLine, column: startColumn)
        } else {
          emit(.number, from: start, line: startLine, column: startColumn)
        }
        continue
      }
      if character == "=", peek(1) == "=", peek(2) == "=", peek(3) == "=" {
        let start = index
        while peek() == "=" { advance() }
        emit(.moduleEnd, from: start, line: startLine, column: startColumn)
        continue
      }
      if (character == "<" && (peek(1) == "-" || peek(1) == "<" || peek(1) == ">"))
        || (character == ">" && peek(1) == ">") || (character == "=" && peek(1) == "=")
      {
        let start = index
        if character == ">" && peek(2) == "_" {
          advance()
          advance()
          advance()
        } else {
          advance()
          advance()
        }
        emit(.symbol, from: start, line: startLine, column: startColumn)
        continue
      }
      if "=<>+-*/^&|%$#~@!:.,()[]{}'_\\".contains(character) {
        let start = index
        advance()
        emit(.symbol, from: start, line: startLine, column: startColumn)
        continue
      }
      let code = character.asciiValue.map(String.init) ?? ""
      throw ConfigError(
        Code.cfgLexicalError,
        "Lexical error at line \(line), column \(column).  Encountered: \"\(character)\" (\(code)), after : \"\"")
    }
    tokens.append(ConfigToken(kind: .endOfFile, text: "", line: line, column: column))
  }
}

extension Character {
  fileprivate var isConfigDigit: Bool { self >= "0" && self <= "9" }
  fileprivate var isConfigLetter: Bool {
    (self >= "a" && self <= "z") || (self >= "A" && self <= "Z")
  }
}

public enum EmbeddedConfig {
  public static func extract(source: String, name: String) -> String {
    Config.extract(source: source, name: name)
  }
}
