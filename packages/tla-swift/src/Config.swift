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
    var reader = ConfigReader(
      tokens: try Lexer.tokenizeConfig(source), endLine: 1 + source.filter(\.isNewline).count)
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
        guard config.checksDeadlock == nil else {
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
    return .model(ModelValue(token.text))
  }
}

private struct ConfigReader {
  let tokens: [Token]
  let endLine: Int
  var index = 0

  var peek: Token? {
    index < tokens.count && tokens[index].kind != .endOfFile ? tokens[index] : nil
  }

  var line: String { String(peek?.line ?? endLine) }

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
