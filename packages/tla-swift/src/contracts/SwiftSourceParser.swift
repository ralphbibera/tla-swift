import Foundation

enum SwiftSourceType: Equatable {
  case int
  case bool
  case string

  init?(name: String) {
    switch name {
    case "Int": self = .int
    case "Bool": self = .bool
    case "String": self = .string
    default: return nil
    }
  }

  var name: String {
    switch self {
    case .int: return "Int"
    case .bool: return "Bool"
    case .string: return "String"
    }
  }

  var domain: String {
    switch self {
    case .int: return "Int"
    case .bool: return "BOOLEAN"
    case .string: return "STRING"
    }
  }
}

struct SwiftSourceStateVariable {
  let name: String
  let isMutable: Bool
  let declaredType: SwiftSourceType?
  let initial: SwiftSourceExpr?
  let line: Int
  let column: Int
}

struct SwiftSourceParameter {
  let label: String?
  let name: String
  let type: SwiftSourceType
}

enum SwiftSourceFunctionTag: Equatable {
  case always
  case eventually
  case alwaysEventually
  case eventuallyAlways
  case weakFair
  case strongFair
}

struct SwiftSourceFunction {
  let name: String
  let parameters: [SwiftSourceParameter]
  let returnType: SwiftSourceType?
  let body: [SwiftSourceStatement]
  let tag: SwiftSourceFunctionTag?
  let isPrivate: Bool
  let line: Int
  let column: Int
}

struct SwiftSourceProgram {
  let variables: [SwiftSourceStateVariable]
  let functions: [SwiftSourceFunction]
}

indirect enum SwiftSourceStatement {
  case bind(
    name: String, declaredType: SwiftSourceType?, value: SwiftSourceExpr, line: Int, column: Int)
  case assign(name: String, operator: String, value: SwiftSourceExpr, line: Int, column: Int)
  case branch(
    condition: SwiftSourceExpr, then: [SwiftSourceStatement],
    otherwise: [SwiftSourceStatement], line: Int, column: Int)
  case guardCondition(SwiftSourceExpr, line: Int, column: Int)
  case returnVoid(line: Int, column: Int)
  case returnExpression(SwiftSourceExpr, line: Int, column: Int)
  case call(String, [SwiftSourceCallArgument], line: Int, column: Int)
}

private struct SwiftSourceDocTag {
  let name: String
  let line: Int
  let column: Int
}

struct SwiftSourceParser {
  private static let knownTags: Set<String> = [
    "always", "eventually", "alwaysEventually", "eventuallyAlways", "fair", "strongFair",
  ]
  private static let assignmentOperators: Set<String> = ["=", "+=", "-=", "*=", "/=", "%="]
  private static let divisionOperators: Set<String> = ["/", "%", "/=", "%="]
  private static let keywords: Set<String> = [
    "if", "else", "guard", "let", "var", "func", "return", "for", "while", "repeat",
    "switch", "case", "default", "do", "catch", "defer", "break", "continue", "throw",
    "throws", "try", "await", "async", "import", "struct", "class", "enum", "protocol",
    "extension", "typealias", "init", "deinit", "self", "super", "in", "where", "as", "is",
  ]

  private let tokens: [SwiftSourceToken]
  private var index = 0
  private var pendingTags: [SwiftSourceDocTag] = []

  init(tokens: [SwiftSourceToken]) {
    self.tokens = tokens
  }

  static func parse(_ source: String) throws -> SwiftSourceProgram {
    let tokens = try SwiftSourceLexer.tokenize(source)
    var parser = SwiftSourceParser(tokens: tokens)
    return try parser.parseProgram()
  }

  private var current: SwiftSourceToken { tokens[index] }

  private func peek(_ offset: Int) -> SwiftSourceToken {
    tokens[min(index + offset, tokens.count - 1)]
  }

  @discardableResult
  private mutating func advance() -> SwiftSourceToken {
    let token = current
    if index < tokens.count - 1 { index += 1 }
    return token
  }

  private func isKeyword(_ name: String) -> Bool {
    if case .identifier(let currentName) = current.kind { return currentName == name }
    return false
  }

  private mutating func matchSymbol(_ symbol: String) -> Bool {
    if case .symbol(let currentSymbol) = current.kind, currentSymbol == symbol {
      advance()
      return true
    }
    return false
  }

  private mutating func expectSymbol(_ symbol: String) throws {
    guard matchSymbol(symbol) else {
      throw error("expected '\(symbol)', found \(current.kind.description)", at: current)
    }
  }

  private mutating func expectIdentifier(_ role: String) throws -> (String, SwiftSourceToken) {
    guard case .identifier(let name) = current.kind else {
      throw error("expected \(role), found \(current.kind.description)", at: current)
    }
    let token = advance()
    return (name, token)
  }

  private func error(_ message: String, at token: SwiftSourceToken) -> SwiftSourceError {
    SwiftSourceError(message, line: token.line, column: token.column)
  }

  private mutating func parseProgram() throws -> SwiftSourceProgram {
    var variables: [SwiftSourceStateVariable] = []
    var variableNames = Set<String>()
    var functions: [SwiftSourceFunction] = []
    var functionNames = Set<String>()

    while true {
      if case .docComment(let content) = current.kind {
        pendingTags.append(
          contentsOf: try parseTags(content, line: current.line, column: current.column))
        advance()
        continue
      }
      if current.kind == .endOfFile {
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) is not attached to a function", line: tag.line, column: tag.column)
        }
        break
      }
      if matchSymbol(";") { continue }

      var isPrivate = false
      if case .identifier(let modifier) = current.kind,
        modifier == "private" || modifier == "fileprivate"
      {
        isPrivate = true
        advance()
      }
      guard case .identifier(let keyword) = current.kind else {
        throw error("unsupported top-level construct \(current.kind.description)", at: current)
      }
      switch keyword {
      case "var", "let":
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        let variable = try parseStateVariable()
        guard variableNames.insert(variable.name).inserted else {
          throw SwiftSourceError(
            "duplicate state variable '\(variable.name)'", line: variable.line,
            column: variable.column)
        }
        variables.append(variable)
      case "func":
        let tag = try consumePendingTags()
        let function = try parseFunction(tag: tag, isPrivate: isPrivate)
        guard functionNames.insert(function.name).inserted else {
          throw SwiftSourceError(
            "duplicate function '\(function.name)'", line: function.line,
            column: function.column)
        }
        functions.append(function)
      default:
        throw error("unsupported top-level declaration '\(keyword)'", at: current)
      }
    }

    return SwiftSourceProgram(variables: variables, functions: functions)
  }

  private mutating func parseStateVariable() throws -> SwiftSourceStateVariable {
    let keyword = advance()
    let isMutable: Bool
    if case .identifier("var") = keyword.kind {
      isMutable = true
    } else {
      isMutable = false
    }
    let (name, nameToken) = try expectIdentifier("state variable name")
    var declaredType: SwiftSourceType?
    if matchSymbol(":") {
      declaredType = try parseTypeAnnotation("state variable type")
    }
    var initial: SwiftSourceExpr?
    if matchSymbol("=") {
      let value = try parseExpression()
      guard value.references.isEmpty else {
        throw error(
          "initial value of state variable '\(name)' must be a constant expression",
          at: nameToken)
      }
      initial = value
    } else {
      guard declaredType != nil else {
        throw error(
          "state variable '\(name)' needs a type or an initial value", at: nameToken)
      }
      guard isMutable else {
        throw error(
          "immutable state variable '\(name)' needs an initial value", at: nameToken)
      }
    }
    if case .symbol(",") = current.kind {
      throw error("multiple bindings in one declaration are not supported", at: current)
    }
    return SwiftSourceStateVariable(
      name: name, isMutable: isMutable, declaredType: declaredType, initial: initial,
      line: nameToken.line, column: nameToken.column)
  }

  private mutating func parseTypeAnnotation(_ role: String) throws -> SwiftSourceType {
    let (name, token) = try expectIdentifier(role)
    guard let type = SwiftSourceType(name: name) else {
      throw error("unsupported type '\(name)'", at: token)
    }
    return type
  }

  private mutating func parseFunction(
    tag: SwiftSourceDocTag?, isPrivate: Bool
  ) throws -> SwiftSourceFunction {
    advance()
    let (name, nameToken) = try expectIdentifier("function name")
    try expectSymbol("(")
    var parameters: [SwiftSourceParameter] = []
    if !matchSymbol(")") {
      while true {
        let (first, firstToken) = try expectIdentifier("parameter name")
        let label: String?
        let parameterName: String
        if case .identifier(let second) = current.kind {
          advance()
          label = first == "_" ? nil : first
          parameterName = second
        } else {
          guard first != "_" else {
            throw error("expected parameter name after '_'", at: firstToken)
          }
          label = first
          parameterName = first
        }
        try expectSymbol(":")
        let type = try parseTypeAnnotation("parameter type")
        parameters.append(
          SwiftSourceParameter(label: label, name: parameterName, type: type))
        if matchSymbol(",") { continue }
        try expectSymbol(")")
        break
      }
    }
    var returnType: SwiftSourceType?
    if matchSymbol("->") {
      if isKeyword("Void") {
        advance()
      } else {
        returnType = try parseTypeAnnotation("return type")
      }
    }
    if isPrivate, let tag {
      throw SwiftSourceError(
        "@\(tag.name) applies only to exported functions", line: tag.line, column: tag.column)
    }
    let isPredicate = returnType == .bool
    let functionTag = try validateTag(tag, isPredicate: isPredicate)
    let body = try parseBlock()
    return SwiftSourceFunction(
      name: name, parameters: parameters, returnType: returnType, body: body,
      tag: functionTag, isPrivate: isPrivate, line: nameToken.line, column: nameToken.column)
  }

  private func validateTag(
    _ tag: SwiftSourceDocTag?, isPredicate: Bool
  ) throws -> SwiftSourceFunctionTag? {
    guard let tag else { return nil }
    switch tag.name {
    case "always":
      guard isPredicate else {
        throw SwiftSourceError(
          "@always requires a function returning Bool", line: tag.line, column: tag.column)
      }
      return .always
    case "eventually":
      guard isPredicate else {
        throw SwiftSourceError(
          "@eventually requires a function returning Bool", line: tag.line, column: tag.column)
      }
      return .eventually
    case "alwaysEventually":
      guard isPredicate else {
        throw SwiftSourceError(
          "@alwaysEventually requires a function returning Bool", line: tag.line,
          column: tag.column)
      }
      return .alwaysEventually
    case "eventuallyAlways":
      guard isPredicate else {
        throw SwiftSourceError(
          "@eventuallyAlways requires a function returning Bool", line: tag.line,
          column: tag.column)
      }
      return .eventuallyAlways
    case "fair":
      guard !isPredicate else {
        throw SwiftSourceError(
          "@fair applies only to an action function", line: tag.line, column: tag.column)
      }
      return .weakFair
    case "strongFair":
      guard !isPredicate else {
        throw SwiftSourceError(
          "@strongFair applies only to an action function", line: tag.line, column: tag.column)
      }
      return .strongFair
    default:
      throw SwiftSourceError(
        "unsupported doc tag @\(tag.name)", line: tag.line, column: tag.column)
    }
  }

  private mutating func parseBlock() throws -> [SwiftSourceStatement] {
    try expectSymbol("{")
    var statements: [SwiftSourceStatement] = []
    while true {
      if matchSymbol("}") { return statements }
      if current.kind == .endOfFile {
        throw error("unterminated function body", at: current)
      }
      if case .docComment = current.kind {
        throw error("doc comments are only supported before top-level declarations", at: current)
      }
      if matchSymbol(";") { continue }
      statements.append(try parseStatement())
    }
  }

  private mutating func parseStatement() throws -> SwiftSourceStatement {
    guard case .identifier(let keyword) = current.kind else {
      throw error("unsupported statement \(current.kind.description)", at: current)
    }
    switch keyword {
    case "let":
      return try parseLocalBinding()
    case "var":
      throw error("mutable local variables are not supported", at: current)
    case "if":
      return try parseIf()
    case "guard":
      return try parseGuard()
    case "return":
      let token = advance()
      if case .symbol("}") = current.kind {
        return .returnVoid(line: token.line, column: token.column)
      }
      if case .symbol(";") = current.kind {
        return .returnVoid(line: token.line, column: token.column)
      }
      let value = try parseExpression()
      return .returnExpression(value, line: token.line, column: token.column)
    case "for", "while", "repeat", "switch", "do", "defer", "break", "continue", "throw",
      "try", "await":
      throw error("'\(keyword)' statements are not supported", at: current)
    default:
      if case .symbol(let operation) = peek(1).kind,
        Self.assignmentOperators.contains(operation)
      {
        let nameToken = advance()
        let operatorToken = advance()
        if Self.divisionOperators.contains(operation) {
          throw SwiftSourceError(
            "operator '\(operation)' is not supported: Swift and TLA+ division differ",
            line: operatorToken.line, column: operatorToken.column)
        }
        let value = try parseExpression()
        return .assign(
          name: keyword, operator: operation, value: value, line: nameToken.line,
          column: nameToken.column)
      }
      if case .symbol("(") = peek(1).kind {
        let nameToken = advance()
        let arguments = try parseCallArguments()
        return .call(keyword, arguments, line: nameToken.line, column: nameToken.column)
      }
      throw error("unsupported statement starting with '\(keyword)'", at: current)
    }
  }

  private mutating func parseLocalBinding() throws -> SwiftSourceStatement {
    advance()
    let (name, nameToken) = try expectIdentifier("local binding name")
    var declaredType: SwiftSourceType?
    if matchSymbol(":") {
      declaredType = try parseTypeAnnotation("local binding type")
    }
    try expectSymbol("=")
    let value = try parseExpression()
    if case .symbol(",") = current.kind {
      throw error("multiple bindings in one declaration are not supported", at: current)
    }
    return .bind(
      name: name, declaredType: declaredType, value: value, line: nameToken.line,
      column: nameToken.column)
  }

  private mutating func parseIf() throws -> SwiftSourceStatement {
    let keyword = advance()
    let condition = try parseExpression()
    let thenBlock = try parseBlock()
    var otherwise: [SwiftSourceStatement] = []
    if isKeyword("else") {
      advance()
      if isKeyword("if") {
        otherwise = [try parseIf()]
      } else {
        otherwise = try parseBlock()
      }
    }
    if otherwise.isEmpty, thenBlock.count == 1, case .returnVoid = thenBlock[0] {
      return .guardCondition(.not(condition), line: keyword.line, column: keyword.column)
    }
    return .branch(
      condition: condition, then: thenBlock, otherwise: otherwise, line: keyword.line,
      column: keyword.column)
  }

  private mutating func parseGuard() throws -> SwiftSourceStatement {
    let keyword = advance()
    let condition = try parseExpression()
    guard isKeyword("else") else {
      throw error("guard must be followed by else", at: current)
    }
    advance()
    try expectSymbol("{")
    guard isKeyword("return") else {
      throw error("guard body must contain only 'return'", at: current)
    }
    advance()
    _ = matchSymbol(";")
    try expectSymbol("}")
    return .guardCondition(condition, line: keyword.line, column: keyword.column)
  }

  private mutating func parseTags(
    _ content: String, line startLine: Int, column startColumn: Int
  ) throws -> [SwiftSourceDocTag] {
    var tags: [SwiftSourceDocTag] = []
    for (offset, rawLine) in content.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      let lineNumber = startLine + offset
      let leading = rawLine.prefix { $0 == " " || $0 == "\t" }.count
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("@") else { continue }
      let tagColumn = (offset == 0 ? startColumn + 4 + leading : leading + 1)
      let characters = Array(trimmed)
      var position = 1
      var name = ""
      while position < characters.count,
        Self.isTagNameCharacter(characters[position])
      {
        name.append(characters[position])
        position += 1
      }
      guard !name.isEmpty else {
        throw SwiftSourceError("malformed doc tag", line: lineNumber, column: tagColumn)
      }
      guard Self.knownTags.contains(name) else {
        throw SwiftSourceError(
          "unsupported doc tag @\(name)", line: lineNumber, column: tagColumn)
      }
      let argument = String(characters[position...]).trimmingCharacters(in: .whitespaces)
      guard argument.isEmpty else {
        throw SwiftSourceError(
          "doc tag @\(name) takes no argument", line: lineNumber, column: tagColumn)
      }
      tags.append(SwiftSourceDocTag(name: name, line: lineNumber, column: tagColumn))
    }
    return tags
  }

  private static func isTagNameCharacter(_ character: Character) -> Bool {
    character == "_" || character == "." || character == "-"
      || (character.isASCII && (character.isLetter || character.isNumber))
  }

  private mutating func consumePendingTags() throws -> SwiftSourceDocTag? {
    let tags = pendingTags
    pendingTags.removeAll()
    guard tags.count <= 1 else {
      throw SwiftSourceError(
        "duplicate @\(tags[1].name) doc tag", line: tags[1].line, column: tags[1].column)
    }
    return tags.first
  }

  // MARK: Expressions

  mutating func parseExpression() throws -> SwiftSourceExpr {
    try parseTernary()
  }

  private mutating func parseTernary() throws -> SwiftSourceExpr {
    let condition = try parseBinary(0)
    if matchSymbol("?") {
      let thenExpression = try parseTernary()
      try expectSymbol(":")
      let elseExpression = try parseTernary()
      return .choose(condition, thenExpression, elseExpression)
    }
    return condition
  }

  private static let binaryLevels: [[String]] = [
    ["||"],
    ["&&"],
    ["==", "!=", "<", "<=", ">", ">="],
    ["+", "-"],
    ["*", "/", "%"],
  ]

  private mutating func parseBinary(_ level: Int) throws -> SwiftSourceExpr {
    if level == Self.binaryLevels.count {
      return try parseUnary()
    }
    var left = try parseBinary(level + 1)
    while case .symbol(let operation) = current.kind,
      Self.binaryLevels[level].contains(operation)
    {
      if Self.divisionOperators.contains(operation) {
        throw error(
          "operator '\(operation)' is not supported: Swift and TLA+ division differ",
          at: current)
      }
      advance()
      let right = try parseBinary(level + 1)
      left = .binary(operation, left, right)
    }
    return left
  }

  private mutating func parseUnary() throws -> SwiftSourceExpr {
    if matchSymbol("!") {
      return .not(try parseUnary())
    }
    if matchSymbol("-") {
      let operand = try parseUnary()
      if case .integer(let value) = operand {
        return .integer(-value)
      }
      if case .negate(let inner) = operand {
        return inner
      }
      return .negate(operand)
    }
    if matchSymbol("+") {
      return try parseUnary()
    }
    return try parsePrimary()
  }

  private mutating func parseCallArguments() throws -> [SwiftSourceCallArgument] {
    try expectSymbol("(")
    var arguments: [SwiftSourceCallArgument] = []
    if matchSymbol(")") { return arguments }
    while true {
      var label: String?
      if case .identifier(let name) = current.kind,
        case .symbol(":") = peek(1).kind
      {
        label = name
        advance()
        advance()
      }
      let value = try parseExpression()
      arguments.append(SwiftSourceCallArgument(label: label, value: value))
      if matchSymbol(",") { continue }
      try expectSymbol(")")
      return arguments
    }
  }

  private mutating func parsePrimary() throws -> SwiftSourceExpr {
    let token = current
    switch token.kind {
    case .integer(let value):
      advance()
      return .integer(value)
    case .string(let value):
      advance()
      return .string(value)
    case .identifier(let name):
      if name == "true" {
        advance()
        return .boolean(true)
      }
      if name == "false" {
        advance()
        return .boolean(false)
      }
      if name == "nil" {
        throw error("'nil' is not supported", at: token)
      }
      if Self.keywords.contains(name) || SwiftSourceType(name: name) != nil {
        throw error("unexpected keyword '\(name)' in expression", at: token)
      }
      advance()
      if case .symbol("(") = current.kind {
        let arguments = try parseCallArguments()
        return .call(name, arguments)
      }
      if case .symbol(".") = current.kind {
        throw error("member access is not supported in contract expressions", at: current)
      }
      if case .symbol("[") = current.kind {
        throw error("subscripts are not supported in contract expressions", at: current)
      }
      return .variable(name)
    case .symbol("("):
      advance()
      let expression = try parseTernary()
      try expectSymbol(")")
      return expression
    default:
      throw error("expected an expression, found \(token.kind.description)", at: token)
    }
  }
}
