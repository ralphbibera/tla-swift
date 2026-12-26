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

  var constants: [Constant] = []
  var overrides: [Override] = []
  var names: [String: [String]] = [:]
  var checksDeadlock: Bool?

  private static let singleKeywords: Set = [
    "INIT", "NEXT", "SPECIFICATION", "VIEW", "SYMMETRY", "ALIAS", "PERIODIC", "RL_REWARD",
  ]
  private static let listKeywords = [
    "INVARIANT": "INVARIANT", "INVARIANTS": "INVARIANT", "PROPERTY": "PROPERTY",
    "PROPERTIES": "PROPERTY", "CONSTRAINT": "CONSTRAINT", "CONSTRAINTS": "CONSTRAINT",
    "ACTION_CONSTRAINT": "ACTION_CONSTRAINT", "ACTION_CONSTRAINTS": "ACTION_CONSTRAINT",
    "POSTCONDITION": "POSTCONDITION", "POSTCONDITIONS": "POSTCONDITION", "POSSIBLE": "POSSIBLE",
  ]

  subscript(keyword: String) -> String? { names[keyword]?.first }

  private static func isKeyword(_ text: String) -> Bool {
    singleKeywords.contains(text) || listKeywords[text] != nil
      || ["CONSTANT", "CONSTANTS", "CHECK_DEADLOCK"].contains(text)
  }

  static func parse(_ source: String) throws -> Config {
    var reader = ConfigReader(tokens: try Lexer.tokenizeConfig(source))
    var config = Config()
    while let token = reader.next() {
      let line = String(token.line)
      if singleKeywords.contains(token.text) {
        guard let name = reader.next() else {
          throw ConfigError(Code.cfgMissingId, line, token.text)
        }
        guard config.names[token.text] == nil else {
          throw ConfigError(Code.cfgTwiceKeyword, line, token.text)
        }
        config.names[token.text] = [name.text]
      } else if let keyword = listKeywords[token.text] {
        while let name = reader.peek, !isKeyword(name.text) {
          config.names[keyword, default: []].append(name.text)
          _ = reader.next()
        }
      } else if token.text == "CHECK_DEADLOCK" {
        guard let answer = reader.next(), ["TRUE", "FALSE"].contains(answer.text) else {
          throw ConfigError(Code.cfgExpectedSymbol, line, "TRUE or FALSE")
        }
        config.checksDeadlock = answer.text == "TRUE"
      } else if token.text == "CONSTANT" || token.text == "CONSTANTS" {
        while let name = reader.peek, !isKeyword(name.text) { try config.parseConstant(&reader) }
      } else {
        throw ConfigError(Code.cfgExpectedSymbol, line, "a keyword")
      }
    }
    return config
  }

  private mutating func parseConstant(_ reader: inout ConfigReader) throws {
    var name = reader.next()!.text
    while reader.takeIf("!") { name += "!" + (reader.next()?.text ?? "") }
    func parseModule() throws -> String? {
      guard reader.takeIf("[") else { return nil }
      guard let module = reader.next() else {
        throw ConfigError(Code.cfgExpectId, reader.line, "=[")
      }
      guard reader.takeIf("]") else { throw ConfigError(Code.cfgExpectedSymbol, reader.line, "]") }
      return module.text
    }
    if reader.takeIf("<-") {
      let module = try parseModule()
      guard let target = reader.next() else {
        throw ConfigError(Code.cfgExpectId, reader.line, "<-" + (module == nil ? "" : "[mod]"))
      }
      overrides.append(Override(name: name, target: target.text, module: module))
      return
    }
    var arguments: [Value] = []
    if reader.takeIf("(") {
      repeat { arguments.append(try parseValue(&reader)) } while reader.takeIf(",")
      guard reader.takeIf(")") else { throw ConfigError(Code.cfgGeneral, reader.line) }
    }
    guard reader.takeIf("=") else {
      throw ConfigError(Code.cfgExpectedSymbol, reader.line, "= or <-")
    }
    let module = try parseModule()
    constants.append(
      Constant(
        name: name, arguments: arguments, value: try parseValue(&reader), module: module))
  }

  private func parseValue(_ reader: inout ConfigReader) throws -> Value {
    guard let token = reader.next() else {
      throw ConfigError(Code.cfgExpectId, reader.line, "a value")
    }
    if token.text == "-", let number = reader.next(), let value = Int32("-" + number.text) {
      return .integer(value)
    }
    switch token.kind {
    case .number:
      guard let number = Int32(token.text) else {
        throw ConfigError(Code.cfgExpectedSymbol, reader.line, "a number")
      }
      return .integer(number)
    case .string: return .string(token.text)
    default: break
    }
    if token.text == "TRUE" || token.text == "FALSE" { return .bool(token.text == "TRUE") }
    if token.text == "{" {
      var elements: [Value] = []
      if reader.takeIf("}") { return .emptySet }
      repeat { elements.append(try parseValue(&reader)) } while reader.takeIf(",")
      guard reader.takeIf("}") else { throw ConfigError(Code.cfgExpectedSymbol, reader.line, "}") }
      let set = EnumeratedSet(elements, isNormalized: false)
      try set.normalize()
      return .set(set)
    }
    guard token.kind == .identifier else {
      throw ConfigError(Code.cfgExpectedSymbol, reader.line, "a value")
    }
    return .model(ModelValue(token.text))
  }
}

private struct ConfigReader {
  let tokens: [Token]
  var index = 0

  var peek: Token? {
    index < tokens.count && tokens[index].kind != .endOfFile ? tokens[index] : nil
  }

  var line: String { String(tokens[max(0, min(index, tokens.count) - 1)].line) }

  mutating func next() -> Token? {
    defer { index += 1 }
    return peek
  }

  mutating func takeIf(_ text: String) -> Bool {
    guard peek?.text == text, peek?.kind != .string else { return false }
    index += 1
    return true
  }
}
