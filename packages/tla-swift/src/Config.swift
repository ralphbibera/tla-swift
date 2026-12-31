/// tla-ts src/config.ts, lines 7-359

enum ConfigValue {
  case number(value: Int)
  case string(value: String)
  case boolean(value: Bool)
  case modelValue(name: String)
  case set(elements: [ConfigValue])
}

struct ConstantAssignment {
  var name: String
  var value: ConfigValue
  var args: [ConfigValue]?
  var module: String?
}

struct ConfigSubstitution {
  var name: String
  var target: String
  var module: String?
}

struct ModelConfig {
  var `init`: String?
  var next: String?
  var specification: String?
  var invariants: [String]
  var properties: [String]
  var constraints: [String]
  var actionConstraints: [String]
  var constants: [ConstantAssignment]
  var substitutions: [ConfigSubstitution]
  var rawConstants: [String]
  var checkDeadlock: Bool
  var symmetry: String?
  var view: String?
  var alias: String?
  var postconditions: [String]
  var possible: [String]
  var periodic: String?
  var rlReward: String?
  /// How to show the states of a Swift program.
  var programView: SilView?
}

private struct ConfigToken {
  enum Kind: String {
    case word = "Word"
    case number = "Number"
    case string = "String"
    case end = "End"
    case error = "Error"
  }

  let kind: Kind
  let text: String
  let line: Int
}

private enum Keyword {
  enum NameField: String {
    case `init`
    case next
    case specification
    case view
    case symmetry
    case alias
    case periodic
    case rlReward
  }

  enum ListField: String {
    case invariants
    case properties
    case constraints
    case actionConstraints
    case postconditions
    case possible
  }

  case name(field: NameField)
  case list(field: ListField)
  case constants
  case deadlock
  case type
}

private let sharedKeywords: [(key: String, value: Keyword)] = [
  ("CONSTANT", .constants),
  ("CONSTANTS", .constants),
  ("INIT", .name(field: .`init`)),
  ("NEXT", .name(field: .next)),
  ("SPECIFICATION", .name(field: .specification)),
  ("INVARIANT", .list(field: .invariants)),
  ("INVARIANTS", .list(field: .invariants)),
  ("PROPERTY", .list(field: .properties)),
  ("PROPERTIES", .list(field: .properties)),
  ("CONSTRAINT", .list(field: .constraints)),
  ("CONSTRAINTS", .list(field: .constraints)),
  ("ACTION_CONSTRAINT", .list(field: .actionConstraints)),
  ("ACTION_CONSTRAINTS", .list(field: .actionConstraints)),
  ("SYMMETRY", .name(field: .symmetry)),
  ("VIEW", .name(field: .view)),
  ("CHECK_DEADLOCK", .deadlock),
]

private let configKeywords = FrozenMap(
  sharedKeywords + [
    ("ALIAS", .name(field: .alias)),
    ("POSTCONDITION", .list(field: .postconditions)),
    ("POSTCONDITIONS", .list(field: .postconditions)),
    ("_POSSIBLE", .list(field: .possible)),
    ("_PERIODIC", .name(field: .periodic)),
    ("_RL_REWARD", .name(field: .rlReward)),
  ])

private let keywords174 = FrozenMap(
  sharedKeywords + [
    ("TYPE", .type),
    ("TYPE_CONSTRAINT", .type),
  ])

private func tokenizeConfig(_ source: String) -> [ConfigToken] {
  // TLC appends a line break, so a \* comment can end the file.
  let readToken = createSanyLexer("\(source)\n", startMode: "SPEC")
  var tokens: [ConfigToken] = []
  var token = readToken()
  while case .token(let current) = token, current.kind != getKind("EOF") {
    let kind: ConfigToken.Kind =
      current.kind == getKind("NUMBER_LITERAL")
      ? .number
      : current.kind == getKind("STRING_LITERAL")
        ? .string
        : .word
    tokens.append(ConfigToken(kind: kind, text: current.image, line: current.beginLine))
    token = readToken()
  }
  let last =
    switch token {
    case .token(let current): ConfigToken(kind: .end, text: "", line: current.beginLine)
    case .error(let error): ConfigToken(kind: .error, text: error.message, line: error.endLine)
    }
  tokens.append(last)
  return tokens
}

private func createSyntaxError(_ line: Int, _ problem: String) -> TlaConfigError {
  return TlaConfigError("TLC found an error in the configuration file at line \(line)\n\(problem)")
}

private func createDuplicateKeywordError(_ line: Int, _ keyword: String) -> TlaConfigError {
  return createSyntaxError(line, "The keyword \(keyword) appeared twice.")
}

func parseConfig(_ source: String, _ version: TlcVersion = .master) throws -> ModelConfig {
  let keywords = version == .v174 ? keywords174 : configKeywords
  let tokens = tokenizeConfig(source)
  var tokenIndex = 0
  var config = ModelConfig(
    init: nil,
    next: nil,
    specification: nil,
    invariants: [],
    properties: [],
    constraints: [],
    actionConstraints: [],
    constants: [],
    substitutions: [],
    rawConstants: [],
    checkDeadlock: true,
    symmetry: nil,
    view: nil,
    alias: nil,
    postconditions: [],
    possible: [],
    periodic: nil,
    rlReward: nil)
  let assigned = OrderedSet<String>()
  func advance() throws -> ConfigToken {
    let token = tokens[min(tokenIndex, tokens.count - 1)]
    tokenIndex += 1
    if token.kind == .error {
      throw TlaConfigError("TLC found an error in the configuration file:\n\(token.text)")
    }
    return token
  }

  func parseLeaf(_ token: ConfigToken) throws -> ConfigValue {
    if token.kind == .number && token.text.hasPrefix("\\") {
      throw setExitCode(
        TlaConfigError(
          "\(getUnexpectedException("java.lang.NumberFormatException"))For input string: \"\(token.text)\""
        ),
        ExitStatus.error)
    }
    if token.kind == .number {
      let value = Double(token.text) ?? .nan
      // Deviation from TLC: ModelConfig#parseValue lets Integer.parseInt fail on a number too big, where tla-swift reports it as TLC reports such a number in a module.
      guard let value = Int(exactly: value), isTlcInteger(value) else {
        throw setExitCode(
          TlaConfigError("TLC can't handle a number this big.\n\(token.text)"),
          ExitStatus.error)
      }
      return .number(value: value)
    }
    if token.kind == .string && token.text.utf16.contains(0x5C) {
      throw TlaConfigError(
        "TLC found an error in the configuration file:\nescape sequences are not supported in strings at line \(token.line)"
      )
    }
    if token.kind == .string {
      return .string(
        value: String(decoding: token.text.utf16.dropFirst().dropLast(), as: UTF16.self))
    }
    if token.text == "TRUE" || token.text == "FALSE" {
      return .boolean(value: token.text == "TRUE")
    }
    if token.kind != .end { return .modelValue(name: token.text) }
    throw createSyntaxError(token.line, "It was expecting a value, but did not find it.")
  }

  func parseValue(_ first: ConfigToken) throws -> ConfigValue {
    var sets: [[ConfigValue]] = []
    var token = first
    while true {
      if token.text == "{" {
        let element = try advance()
        if element.text != "}" {
          sets.append([])
          token = element
          continue
        }
      }
      var value: ConfigValue = token.text == "{" ? .set(elements: []) : try parseLeaf(token)
      while true {
        let index = sets.indices.last
        guard let index else { return value }
        sets[index].append(value)
        let separator = try advance()
        if separator.text == "," {
          token = try advance()
          break
        }
        if separator.text != "}" {
          throw createSyntaxError(separator.line, "It was expecting }, but did not find it.")
        }
        let elements = sets.removeLast()
        value = .set(elements: elements)
      }
    }
  }

  func parseModuleScope(_ `operator`: String) throws -> String {
    let name = try advance()
    if name.kind == .end {
      throw createSyntaxError(name.line, "Expected an identifier after \(`operator`)[.")
    }
    let close = try advance()
    if close.text != "]" {
      throw createSyntaxError(close.line, "It was expecting ], but did not find it.")
    }
    return name.text
  }

  func parseConstant(_ first: ConfigToken, _ keywordLine: Int) throws {
    var name = first.text
    var token = try advance()
    while token.text == "!" {
      name = "\(name)!\(try advance().text)"
      token = try advance()
    }
    if token.text == "<-" {
      token = try advance()
      if token.text == "[" {
        let module = try parseModuleScope("<-")
        let target = try advance()
        if target.kind == .end {
          throw createSyntaxError(target.line, "Expected an identifier after <-[mod].")
        }
        config.substitutions.append(
          ConfigSubstitution(name: name, target: target.text, module: module))
        return
      }
      if token.kind == .end {
        throw createSyntaxError(token.line, "Expected an identifier after <-.")
      }
      config.substitutions.append(ConfigSubstitution(name: name, target: token.text, module: nil))
      return
    }
    var args: [ConfigValue] = []
    let hasArgs = token.text == "("
    if hasArgs {
      while true {
        args.append(try parseValue(try advance()))
        token = try advance()
        if token.text != "," { break }
      }
      if token.text != ")" {
        throw createSyntaxError(keywordLine, "")
      }
      token = try advance()
    }
    if token.text != "=" {
      throw createSyntaxError(token.line, "It was expecting = or <-, but did not find it.")
    }
    token = try advance()
    let module: String? = token.text == "[" ? try parseModuleScope("=") : nil
    let value = try parseValue(module == nil ? token : try advance())
    config.constants.append(
      ConstantAssignment(name: name, value: value, args: hasArgs ? args : nil, module: module))
  }

  func parseConstants(_ keywordLine: Int) throws -> ConfigToken {
    while true {
      let first = try advance()
      if first.kind == .end || keywords.has(first.text) { return first }
      let start = tokenIndex - 1
      try parseConstant(first, keywordLine)
      config.rawConstants.append(
        tokens
          .prefix(tokenIndex)
          .dropFirst(start)
          .map { $0.text }
          .joined(separator: " "))
    }
  }

  func parseNames(_ names: inout [String]) throws -> ConfigToken {
    while true {
      let token = try advance()
      if token.kind == .end || keywords.has(token.text) { return token }
      names.append(token.text)
    }
  }

  var keywordToken = try advance()
  while keywordToken.kind != .end {
    let keyword = keywordToken.text
    let line = keywordToken.line
    let entry = keywords.get(keyword)
    guard let entry else {
      throw createSyntaxError(line, "It was expecting a keyword, but did not find it.")
    }
    if case .list(let field) = entry {
      keywordToken =
        switch field {
        case .invariants: try parseNames(&config.invariants)
        case .properties: try parseNames(&config.properties)
        case .constraints: try parseNames(&config.constraints)
        case .actionConstraints: try parseNames(&config.actionConstraints)
        case .postconditions: try parseNames(&config.postconditions)
        case .possible: try parseNames(&config.possible)
        }
      continue
    }
    if case .constants = entry {
      keywordToken = try parseConstants(line)
      continue
    }
    let argument = try advance()
    if argument.kind == .end {
      throw createSyntaxError(line, "The keyword \(keyword) was not followed by an identifier.")
    }
    if case .deadlock = entry, argument.text != "TRUE" && argument.text != "FALSE" {
      throw createSyntaxError(
        argument.line,
        "It was expecting TRUE or FALSE, but did not find it.")
    }
    if assigned.has(keyword) { throw createDuplicateKeywordError(line, keyword) }
    assigned.add(keyword)
    if case .name(let field) = entry {
      switch field {
      case .`init`: config.`init` = argument.text
      case .next: config.next = argument.text
      case .specification: config.specification = argument.text
      case .view: config.view = argument.text
      case .symmetry: config.symmetry = argument.text
      case .alias: config.alias = argument.text
      case .periodic: config.periodic = argument.text
      case .rlReward: config.rlReward = argument.text
      }
    }
    if case .deadlock = entry { config.checkDeadlock = argument.text == "TRUE" }
    keywordToken = try advance()
  }
  return config
}
