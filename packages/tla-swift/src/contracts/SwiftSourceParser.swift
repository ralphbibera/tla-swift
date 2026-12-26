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
  let initial: SwiftSourceExpr
  let line: Int
  let column: Int
}

enum SwiftSourceFunctionBody {
  case action([SwiftSourceStatement])
  case predicate(SwiftSourceExpr)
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
  let body: SwiftSourceFunctionBody
  let tag: SwiftSourceFunctionTag?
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
        let alwaysTag = try consumePendingTags()
        let function = try parseFunction(alwaysTag: alwaysTag)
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
    try expectSymbol("=")
    let initial = try parseExpression()
    guard initial.references.isEmpty else {
      throw error(
        "initial value of state variable '\(name)' must be a constant expression", at: nameToken)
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
    alwaysTag: SwiftSourceDocTag?
  ) throws -> SwiftSourceFunction {
    advance()
    let (name, nameToken) = try expectIdentifier("function name")
    try expectSymbol("(")
    if !matchSymbol(")") {
      throw error("function parameters are not supported", at: current)
    }
    var returnType: SwiftSourceType?
    if matchSymbol("->") {
      let (typeName, typeToken) = try expectIdentifier("return type")
      if typeName == "Void" {
        returnType = nil
      } else if let type = SwiftSourceType(name: typeName) {
        returnType = type
      } else {
        throw error("unsupported return type '\(typeName)'", at: typeToken)
      }
    }

    let isPredicate = returnType == .bool
    let tag = try validateTag(alwaysTag, isPredicate: isPredicate)
    if isPredicate {
      let expression = try parsePredicateBody()
      return SwiftSourceFunction(
        name: name, body: .predicate(expression), tag: tag, line: nameToken.line,
        column: nameToken.column)
    }
    let body = try parseBlock()
    return SwiftSourceFunction(
      name: name, body: .action(body), tag: tag, line: nameToken.line, column: nameToken.column)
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

  private mutating func parsePredicateBody() throws -> SwiftSourceExpr {
    try expectSymbol("{")
    if isKeyword("return") {
      advance()
    }
    let expression = try parseExpression()
    _ = matchSymbol(";")
    try expectSymbol("}")
    return expression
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
      throw error("return values are not supported in action functions", at: token)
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
        throw error("function calls are not supported in contract expressions", at: current)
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
