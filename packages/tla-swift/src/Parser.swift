struct Parser {
  private static let reserved: Set<String> = [
    "ASSUME", "ASSUMPTION", "AXIOM", "CASE", "CHOOSE", "CONSTANT", "CONSTANTS", "ELSE", "EXCEPT",
    "EXTENDS", "IF", "IN", "INSTANCE", "LET", "LOCAL", "MODULE", "OTHER", "THEN", "THEOREM",
    "LEMMA", "PROPOSITION", "COROLLARY", "VARIABLE", "VARIABLES", "WITH", "DOMAIN", "ENABLED",
    "SUBSET", "UNCHANGED", "UNION", "BY", "HAVE", "HIDE", "LAMBDA", "NEW", "OBVIOUS", "OMITTED",
    "PICK", "PROOF", "PROVE", "QED", "RECURSIVE", "STATE", "SUFFICES", "TAKE", "TEMPORAL", "USE",
    "WITNESS", "ACTION", "DEFINE", "ONLY", "DEF", "DEFS",
  ]
  private static let theoremWords: Set = ["THEOREM", "LEMMA", "PROPOSITION", "COROLLARY"]
  private static let maximumDepth = 2_000

  private struct Operand {
    var expression: Expression
    var span: Location
  }

  private struct PendingOperator {
    let name: String
    let info: OperatorInfo
    let location: Location
  }

  private struct CallContext {
    let functionLocation: Location
    let openParenLocation: Location
  }

  private let tokens: [Token]
  private var index = 0
  private var moduleName = ""
  private var junctionColumns: [Int] = []
  private var callContexts: [CallContext] = []
  private var depth = 0

  private init(tokens: [Token]) { self.tokens = tokens }

  static func parseFile(_ source: String) throws -> [ModuleSyntax] {
    let tokens = try Lexer.tokenize(source)
    var parser = Parser(tokens: tokens)
    return try parser.parseModules()
  }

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

  private var token: Token { tokens[index] }
  private var next: Token { tokens[min(index + 1, tokens.count - 1)] }

  private var isBlocked: Bool {
    guard let column = junctionColumns.last else { return false }
    return token.column <= column
  }

  private func isAt(_ text: String) -> Bool {
    (token.kind == .symbol || token.kind == .identifier) && token.text == text && !isBlocked
  }

  private func fail<Result>(_ expected: String? = nil) throws -> Result {
    let token = token
    throw SyntaxError(
      message: """
        Encountered "\(token.text)" at line \(token.line), column \(token.column)\
        \(expected.map { " and expected \"\($0)\"" } ?? "")
        """, line: token.line, column: token.column)
  }

  private func locate(_ token: Token) -> Location {
    Location(
      module: moduleName, beginLine: token.line, beginColumn: token.column,
      endLine: token.endLine, endColumn: token.endColumn)
  }

  private func precedenceStackTrace(left: Location?, right: Location?) -> [String] {
    guard let context = callContexts.last, let left, let right else { return [] }
    return [
      "ExtendableExpr starting at line \(right.beginLine), column \(right.beginColumn).",
      "ExtendableExpr starting at line \(left.beginLine), column \(left.beginColumn).",
      "Expression starting at line \(left.beginLine), column \(left.beginColumn).",
      "Optional Arguments starting at line \(context.openParenLocation.beginLine), column \(context.openParenLocation.beginColumn).",
      "Primitive expression starting at line \(context.functionLocation.beginLine), column \(context.functionLocation.beginColumn).",
    ]
  }

  private var previousLocation: Location { locate(tokens[max(index - 1, 0)]) }

  private func span(from start: Token) -> Location {
    locate(start).union(previousLocation)
  }

  @discardableResult
  private mutating func take(_ text: String) throws -> Token {
    guard isAt(text) else { return try fail(text) }
    index += 1
    return tokens[index - 1]
  }

  private mutating func takeIf(_ text: String) -> Bool {
    guard isAt(text) else { return false }
    index += 1
    return true
  }

  private mutating func takeIdentifier() throws -> Identifier {
    guard token.kind == .identifier, !isBlocked, !Self.reserved.contains(token.text) else {
      return try fail("identifier")
    }
    index += 1
    return Identifier(name: tokens[index - 1].text, location: previousLocation)
  }

  private mutating func takeModuleIdentifier() throws -> Identifier {
    guard token.kind == .identifier, !isBlocked,
      !Self.reserved.contains(token.text) || token.text != "IF"
    else {
      return try fail("identifier")
    }
    index += 1
    return Identifier(name: tokens[index - 1].text, location: previousLocation)
  }

  private func isFieldName(_ token: Token) -> Bool {
    token.kind == .identifier
      || (token.kind == .symbol && ["_", "WF_", "SF_"].contains(token.text))
  }

  private mutating func parseCommaList<Element>(
    _ parse: (inout Parser) throws -> Element
  ) rethrows -> [Element] {
    var elements = [try parse(&self)]
    while takeIf(",") { elements.append(try parse(&self)) }
    return elements
  }

  private mutating func parseModules() throws -> [ModuleSyntax] {
    guard token.kind == .separator else { return try fail("---- (beginning of module)") }
    var modules = [try parseModule()]
    while index < tokens.count, token.kind == .separator, next.text == "MODULE" {
      modules.append(try parseModule())
    }
    return modules
  }

  private mutating func parseModule() throws -> ModuleSyntax {
    let start = token
    let outerName = moduleName
    let outerColumns = junctionColumns
    junctionColumns = []
    defer {
      moduleName = outerName
      junctionColumns = outerColumns
    }
    index += 1
    try take("MODULE")
    let nameToken = token
    let name = try takeModuleIdentifier().name
    if outerName.isEmpty { moduleName = name }
    let identifier = Identifier(name: name, location: locate(nameToken))
    guard token.kind == .separator else { return try fail("----") }
    index += 1
    let extends = takeIf("EXTENDS") ? try parseCommaList { try $0.takeModuleIdentifier() } : []
    var units: [Unit] = []
    while token.kind != .moduleEnd {
      if token.kind == .separator {
        if next.text == "MODULE" { units.append(.module(try parseModule())) } else { index += 1 }
      } else {
        units.append(contentsOf: try parseUnit())
      }
    }
    index += 1
    return ModuleSyntax(
      name: identifier, extends: extends, units: units, location: span(from: start))
  }

  private mutating func parseUnit() throws -> [Unit] {
    let start = token
    switch token.text {
    case "CONSTANT", "CONSTANTS":
      index += 1
      return [.constants(try parseCommaList { try $0.parseDeclaration() })]
    case "VARIABLE", "VARIABLES":
      index += 1
      return [.variables(try parseCommaList { try $0.takeIdentifier() })]
    case "RECURSIVE":
      index += 1
      return [.recursive(try parseCommaList { try $0.parseDeclaration() })]
    case "ASSUME", "ASSUMPTION", "AXIOM":
      let isAxiom = token.text == "AXIOM"
      index += 1
      let name = try parseOptionalName()
      let body = try parseExpression()
      return [.assumption(name: name, body, isAxiom: isAxiom, span(from: start))]
    case let word where Self.theoremWords.contains(word) && token.kind == .identifier:
      index += 1
      let name = try parseOptionalName()
      let body = try parseStatement()
      let location = span(from: start)
      try skipProof(above: -1)
      return [.theorem(name: name, body, location)]
    case "USE", "HIDE":
      index += 1
      try skipFacts()
      return []
    case "LOCAL":
      index += 1
      if isAt("INSTANCE") { return [.instance(try parseInstance(), isLocal: true)] }
      return [.definition(try parseDefinition(isLocal: true, start: start))]
    case "INSTANCE":
      return [.instance(try parseInstance(), isLocal: false)]
    default:
      return [.definition(try parseDefinition(isLocal: false, start: start))]
    }
  }

  private mutating func parseOptionalName() throws -> Identifier? {
    guard token.kind == .identifier, next.text == "==", !Self.reserved.contains(token.text) else {
      return nil
    }
    let name = try takeIdentifier()
    try take("==")
    return name
  }

  private mutating func parseStatement() throws -> Expression? {
    guard isAt("ASSUME") else { return try parseExpression() }
    index += 1
    repeat { try skipAssumption() } while takeIf(",")
    try take("PROVE")
    _ = try parseExpression()
    return nil
  }

  private mutating func skipAssumption() throws {
    let declarationWords: Set = ["NEW", "CONSTANT", "VARIABLE", "STATE", "ACTION", "TEMPORAL"]
    if isAt("ASSUME") {
      _ = try parseStatement()
      return
    }
    guard token.kind == .identifier, declarationWords.contains(token.text) else {
      if token.kind == .identifier && next.text == "::" { index += 2 }
      if isAt("ASSUME") { _ = try parseStatement() } else { _ = try parseExpression() }
      return
    }
    while token.kind == .identifier && declarationWords.contains(token.text) { index += 1 }
    _ = try parseDeclaration()
    if takeIf("\\in") { _ = try parseExpression() }
  }

  private mutating func skipFacts() throws {
    _ = takeIf("ONLY")
    while true {
      if isAt("DEF") || isAt("DEFS") {
        index += 1
        repeat {
          if takeIf("MODULE") {
            _ = try takeIdentifier()
          } else if token.kind == .symbol {
            index += 1
          } else {
            _ = try parseExpression()
          }
        } while takeIf(",")
        return
      }
      if takeIf("MODULE") { _ = try takeIdentifier() } else { _ = try parseExpression() }
      if takeIf(",") { continue }
      if !isAt("DEF") && !isAt("DEFS") { return }
    }
  }

  private func getStepLevel(_ text: String) -> Int? {
    Int(text.dropFirst().prefix { $0 != ">" })
  }

  private mutating func skipProof(above parentLevel: Int) throws {
    let hasProofWord = takeIf("PROOF")
    if takeIf("OBVIOUS") || takeIf("OMITTED") { return }
    if takeIf("BY") { return try skipFacts() }
    guard token.kind == .step else {
      if hasProofWord { return try fail("proof") }
      return
    }
    let level = getStepLevel(token.text) ?? parentLevel + 1
    guard level > parentLevel else { return }
    while token.kind == .step {
      let stepLevel = getStepLevel(token.text) ?? level
      guard stepLevel == level else {
        if stepLevel < level { return try fail("QED step") }
        return try fail()
      }
      index += 1
      if takeIf("QED") {
        try skipProof(above: level)
        return
      }
      try skipStep()
      try skipProof(above: level)
    }
    return try fail("QED step")
  }

  private mutating func skipStep() throws {
    switch token.text {
    case "USE", "HIDE":
      index += 1
      try skipFacts()
    case "DEFINE":
      index += 1
      repeat { _ = try parseDefinition(isLocal: false, start: token) } while token.kind != .step
        && !isProofStart
    case "INSTANCE":
      _ = try parseInstance()
    case "HAVE", "WITNESS", "CASE":
      index += 1
      _ = try parseCommaList { try $0.parseExpression() }
    case "TAKE":
      index += 1
      _ = try parseBounds(allowsUnbounded: true)
    case "PICK":
      index += 1
      _ = try parseBounds(allowsUnbounded: true)
      try take(":")
      _ = try parseExpression()
    case "SUFFICES":
      index += 1
      _ = try parseStatement()
    default:
      if token.kind == .identifier, !Self.reserved.contains(token.text), isDefinitionStart {
        repeat { _ = try parseDefinition(isLocal: false, start: token) } while token.kind != .step
          && !isProofStart
      } else {
        _ = try parseStatement()
      }
    }
  }

  private var isProofStart: Bool {
    ["PROOF", "BY", "OBVIOUS", "OMITTED"].contains(token.text) || token.kind == .moduleEnd
  }

  private var isDefinitionStart: Bool {
    var position = index + 1
    guard tokens[position].text == "(" || tokens[position].text == "[" else {
      return tokens[position].text == "=="
    }
    var nesting = 0
    while position < tokens.count - 1 {
      let text = tokens[position].text
      if text == "(" || text == "[" { nesting += 1 }
      if text == ")" || text == "]" { nesting -= 1 }
      position += 1
      if nesting == 0 { return tokens[position].text == "==" }
    }
    return false
  }

  private mutating func parseDeclaration() throws -> OperatorDeclaration {
    let start = token
    if takeIf("_") {
      let name = Operators.canonical(token.text)
      guard let info = Operators.table[name], info.fixity != .prefix else { return try fail() }
      index += 1
      if info.fixity == .postfix {
        return OperatorDeclaration(name: name, arity: 1, location: span(from: start))
      }
      try take("_")
      return OperatorDeclaration(name: name, arity: 2, location: span(from: start))
    }
    let prefixName = Operators.canonical(token.text)
    if token.kind == .symbol, let info = Operators.table[prefixName], info.fixity == .prefix {
      index += 1
      try take("_")
      return OperatorDeclaration(name: prefixName, arity: 1, location: span(from: start))
    }
    let name = try takeIdentifier().name
    var arity = 0
    if takeIf("(") {
      arity = try parseCommaList { try $0.take("_") }.count
      try take(")")
    }
    return OperatorDeclaration(name: name, arity: arity, location: span(from: start))
  }

  private func getPrefixName(_ text: String) -> String {
    text == "-" || text == "-." ? "-." : Operators.canonical(text)
  }

  private mutating func parseInstance() throws -> InstanceSyntax {
    let start = try take("INSTANCE")
    let module = try takeModuleIdentifier()
    var substitutions: [(name: Identifier, expression: Expression)] = []
    if takeIf("WITH") {
      substitutions = try parseCommaList { parser in
        let name: Identifier
        if parser.token.kind == .symbol {
          name = Identifier(
            name: Operators.canonical(parser.token.text), location: parser.locate(parser.token))
          parser.index += 1
        } else {
          name = try parser.takeIdentifier()
        }
        try parser.take("<-")
        return (name, try parser.parseArgument())
      }
    }
    return InstanceSyntax(
      module: module, substitutions: substitutions, location: span(from: start))
  }

  private mutating func parseDefinition(isLocal: Bool, start: Token) throws -> DefinitionSyntax {
    var parameters: [OperatorDeclaration] = []
    var functionBounds: [Bound]?
    var name: Identifier
    if token.kind == .symbol, let info = Operators.table[Operators.canonical(token.text)],
      info.fixity == .prefix
    {
      name = Identifier(name: Operators.canonical(token.text), location: locate(token))
      index += 1
      let parameter = try takeIdentifier()
      parameters = [
        OperatorDeclaration(name: parameter.name, arity: 0, location: parameter.location)
      ]
    } else {
      name = try takeIdentifier()
      if takeIf("(") {
        parameters = try parseCommaList { try $0.parseDeclaration() }
        try take(")")
      } else if takeIf("[") {
        functionBounds = try parseBounds(allowsUnbounded: false)
        try take("]")
      } else if token.kind == .symbol,
        let info = Operators.table[Operators.canonical(token.text)], info.fixity != .prefix
      {
        parameters = [OperatorDeclaration(name: name.name, arity: 0, location: name.location)]
        name = Identifier(name: Operators.canonical(token.text), location: locate(token))
        index += 1
        if info.fixity == .infix {
          let right = try takeIdentifier()
          parameters.append(
            OperatorDeclaration(name: right.name, arity: 0, location: right.location))
        }
      }
    }
    try take("==")
    let body: DefinitionBody
    if isAt("INSTANCE") {
      body = .instance(try parseInstance())
    } else if let functionBounds {
      body = .function(functionBounds, try parseExpression())
    } else {
      body = .expression(try parseExpression())
    }
    return DefinitionSyntax(
      name: name, parameters: parameters, body: body, isLocal: isLocal, location: span(from: start))
  }

  private mutating func parseBounds(allowsUnbounded: Bool) throws -> [Bound] {
    var bounds: [Bound] = []
    repeat {
      if takeIf("<<") {
        let names = try parseCommaList { try $0.takeIdentifier() }
        try take(">>")
        try take("\\in")
        bounds.append(Bound(names: names, isTuple: true, domain: try parseExpression()))
        continue
      }
      var names = [try takeIdentifier()]
      while isAt(","), next.kind == .identifier {
        index += 1
        names.append(try takeIdentifier())
      }
      if isAt("\\in") || token.text == "∈" {
        index += 1
        bounds.append(Bound(names: names, isTuple: false, domain: try parseExpression()))
      } else if allowsUnbounded && bounds.isEmpty {
        return [Bound(names: names, isTuple: false, domain: nil)]
      } else {
        return try fail("\\in")
      }
    } while takeIf(",")
    return bounds
  }

  private mutating func parseExpression() throws -> Expression {
    try parseOperand().expression
  }

  private mutating func parseOperand() throws -> Operand {
    depth += 1
    defer { depth -= 1 }
    guard depth < Self.maximumDepth else { return try fail() }
    var operands: [Operand] = []
    var operators: [PendingOperator] = []

    func reduce() {
      let pending = operators.removeLast()
      let right = operands.removeLast()
      if pending.info.fixity == .prefix {
        let span = pending.location.union(right.span)
        operands.append(
          Operand(expression: makeApplication(pending, [right.expression], span), span: span))
        return
      }
      let left = operands.removeLast()
      let span = left.span.union(right.span)
      if pending.name == "\\times", left.expression.operation == .product,
        left.span == left.expression.location
      {
        left.expression.arguments.append(right.expression)
        left.expression.location = span
        operands.append(Operand(expression: left.expression, span: span))
        return
      }
      operands.append(
        Operand(
          expression: makeApplication(pending, [left.expression, right.expression], span),
          span: span))
    }

    func reduceOperators(before incoming: OperatorInfo, named name: String) throws {
      while let top = operators.last {
        if top.info.low > incoming.high {
          reduce()
        } else if top.info.high < incoming.low {
          return
        } else if incoming.fixity == .infix, top.info.fixity == .infix,
          top.info.isLeftAssociative, incoming.isLeftAssociative, top.info.low == incoming.low,
          top.info.high == incoming.high, top.name == name
        {
          reduce()
        } else {
          let rightSpan = operands.last?.span
          let leftSpan = operands.count >= 2 ? operands[operands.count - 2].span : nil
          throw SyntaxError(
            message:
              "  Precedence conflict between ops \(top.name) in block \(top.location) and \(name).",
            line: token.line, column: token.column,
            stackTrace: precedenceStackTrace(left: leftSpan, right: rightSpan))
        }
      }
    }

    while true {
      if !isBlocked, token.kind == .symbol || token.kind == .identifier, token.text != "-." {
        let name = getPrefixName(token.text)
        if let info = Operators.table[name], info.fixity == .prefix, !isOperatorName {
          operators.append(PendingOperator(name: name, info: info, location: locate(token)))
          index += 1
          continue
        }
      }
      operands.append(try parsePrimary())
      while !isBlocked, token.kind == .symbol {
        if isAt("[") {
          let start = operands.last!
          let info = OperatorInfo(low: 160, high: 160, isLeftAssociative: true, fixity: .postfix)
          try reduceOperators(before: info, named: "[")
          index += 1
          let arguments = try parseCommaList { try $0.parseOperand() }
          try take("]")
          let left = operands.removeLast()
          let span = start.span.union(previousLocation)
          let argument =
            arguments.count == 1
            ? arguments[0].expression
            : Expression(
              .tuple, arguments.map(\.expression),
              at: arguments[0].span.union(arguments.last!.span))
          operands.append(
            Operand(
              expression: Expression(.functionApply, [left.expression, argument], at: span),
              span: span))
          continue
        }
        if isAt("."), isFieldName(next) {
          index += 1
          let field = token.text
          index += 1
          let left = operands.removeLast()
          let span = left.span.union(previousLocation)
          let select = Expression(.recordSelect, [left.expression], at: span)
          select.text = field
          operands.append(Operand(expression: select, span: span))
          continue
        }
        let name = Operators.canonical(token.text)
        guard let info = Operators.table[name], info.fixity == .postfix else { break }
        try reduceOperators(before: info, named: name)
        let pending = PendingOperator(name: name, info: info, location: locate(token))
        index += 1
        let left = operands.removeLast()
        let span = left.span.union(pending.location)
        operands.append(
          Operand(expression: makeApplication(pending, [left.expression], span), span: span))
      }
      guard !isBlocked, token.kind == .symbol else { break }
      let name = token.text == "-." ? "" : Operators.canonical(token.text)
      guard let info = Operators.table[name], info.fixity == .infix else { break }
      try reduceOperators(before: info, named: name)
      let pending = PendingOperator(name: name, info: info, location: locate(token))
      operators.append(pending)
      index += 1
      if info.low > 120, token.kind == .symbol, token.text == "-" {
        throw SyntaxError(
          message:
            "  Precedence conflict between ops \(name) in block \(pending.location) and -..",
          line: token.line, column: token.column)
      }
    }
    while !operators.isEmpty { reduce() }
    return operands[0]
  }

  private var isOperatorName: Bool {
    let following = next
    return following.kind == .symbol && (following.text == "," || following.text == ")")
  }

  private func makeApplication(
    _ pending: PendingOperator, _ arguments: [Expression], _ span: Location
  ) -> Expression {
    if pending.name == "\\times" { return Expression(.product, arguments, at: span) }
    if let operation = Operation.builtins[pending.name] {
      let expression = Expression(operation, arguments, at: span)
      expression.text = pending.name
      return expression
    }
    let expression = Expression(.name, at: span)
    expression.parts = [
      NamePart(name: pending.name, arguments: arguments, location: pending.location)
    ]
    return expression
  }

  private mutating func parseArgument() throws -> Expression {
    if token.kind == .symbol || ["SUBSET", "UNION", "DOMAIN", "ENABLED", "UNCHANGED"].contains(token.text) {
      let following = next
      let afterFollowing = tokens[min(index + 2, tokens.count - 1)]
      let name = token.text == "-." ? "-." : Operators.canonical(token.text)
      let endsArgument =
        [.endOfFile, .moduleEnd, .separator].contains(following.kind)
        || [",", ")", "\\land", "/\\", "\\/", "<-"].contains(following.text)
        || (following.kind == .identifier && Self.reserved.contains(following.text))
        || (following.kind == .identifier && afterFollowing.text == "==")
      if Operators.table[name] != nil, !isBlocked, endsArgument,
        Operators.table[name]?.fixity != .prefix
          || [.moduleEnd, .endOfFile, .separator].contains(following.kind)
          || [",", ")"].contains(following.text)
      {
        let expression = Expression(.name, at: locate(token))
        expression.parts = [NamePart(name: name, arguments: [], location: locate(token))]
        index += 1
        return expression
      }
    }
    return try parseExpression()
  }

  private mutating func parseJunctionList() throws -> Operand {
    let symbol = Operators.canonical(token.text)
    let column = token.column
    let start = token
    var items: [Expression] = []
    while token.kind == .symbol, token.column == column,
      Operators.canonical(token.text) == symbol
    {
      index += 1
      junctionColumns.append(column)
      defer { junctionColumns.removeLast() }
      items.append(try parseExpression())
    }
    let location = span(from: start)
    return Operand(
      expression: Expression(
        symbol == "\\land" ? .conjunctionList : .disjunctionList, items, at: location),
      span: location)
  }

  private mutating func parsePrimary() throws -> Operand {
    guard !isBlocked else { return try fail() }
    let start = token
    switch token.kind {
    case .number:
      index += 1
      let expression = Expression(start.text.contains(".") ? .decimal : .numeral, at: locate(start))
      expression.text = start.text
      return Operand(expression: expression, span: expression.location)
    case .string:
      index += 1
      let expression = Expression(.string, at: locate(start))
      expression.text = start.text
      return Operand(expression: expression, span: expression.location)
    case .step:
      index += 1
      let expression = Expression(.name, at: locate(start))
      expression.parts = [NamePart(name: start.text, arguments: [], location: locate(start))]
      return Operand(expression: expression, span: expression.location)
    case .identifier:
      return try parseWord(start)
    case .symbol:
      return try parseSymbol(start)
    case .separator, .moduleEnd, .endOfFile:
      return try fail()
    }
  }

  private func finish(_ expression: Expression, from start: Token) -> Operand {
    expression.location = span(from: start)
    return Operand(expression: expression, span: expression.location)
  }

  private mutating func parseWord(_ start: Token) throws -> Operand {
    switch start.text {
    case "IF":
      index += 1
      let condition = try parseExpression()
      try take("THEN")
      let positive = try parseExpression()
      try take("ELSE")
      let negative = try parseExpression()
      return finish(
        Expression(.ifThenElse, [condition, positive, negative], at: .unknown), from: start)
    case "CASE":
      return try parseCase(start)
    case "LET":
      return try parseLet(start)
    case "CHOOSE":
      index += 1
      let expression = Expression(.boundedChoose, at: .unknown)
      if takeIf("<<") {
        let names = try parseCommaList { try $0.takeIdentifier() }
        try take(">>")
        let domain = takeIf("\\in") ? try parseExpression() : nil
        expression.bounds = [Bound(names: names, isTuple: true, domain: domain)]
      } else {
        let name = try takeIdentifier()
        let domain = takeIf("\\in") ? try parseExpression() : nil
        expression.bounds = [Bound(names: [name], isTuple: false, domain: domain)]
      }
      if expression.bounds[0].domain == nil { expression.operation = .unboundedChoose }
      try take(":")
      expression.arguments = [try parseExpression()]
      return finish(expression, from: start)
    case "LAMBDA":
      index += 1
      let expression = Expression(.lambda, at: .unknown)
      let names = try parseCommaList { try $0.takeIdentifier() }
      expression.bounds = [Bound(names: names, isTuple: false, domain: nil)]
      try take(":")
      expression.arguments = [try parseExpression()]
      return finish(expression, from: start)
    default:
      return try parseName(start)
    }
  }

  private mutating func parseCase(_ start: Token) throws -> Operand {
    index += 1
    let expression = Expression(.caseOf, at: .unknown)
    repeat {
      let armStart = token
      if takeIf("OTHER") {
        try take("->")
        expression.other = try parseExpression()
        expression.caseLocations.append(span(from: armStart))
        break
      }
      let condition = try parseExpression()
      try take("->")
      expression.arguments.append(contentsOf: [condition, try parseExpression()])
      expression.caseLocations.append(span(from: armStart))
    } while takeIf("[]") || takeIf("□")
    return finish(expression, from: start)
  }

  private mutating func parseLet(_ start: Token) throws -> Operand {
    index += 1
    let expression = Expression(.letIn, at: .unknown)
    while !isAt("IN") {
      if takeIf("RECURSIVE") {
        expression.units.append(.recursive(try parseCommaList { try $0.parseDeclaration() }))
      } else if isAt("LOCAL") {
        let localStart = token
        index += 1
        expression.units.append(
          .definition(try parseDefinition(isLocal: true, start: localStart)))
      } else {
        guard !isBlocked else { return try fail("IN") }
        expression.units.append(.definition(try parseDefinition(isLocal: false, start: token)))
      }
    }
    try take("IN")
    expression.arguments = [try parseExpression()]
    return finish(expression, from: start)
  }

  private mutating func parseName(_ start: Token, fair: Bool = false) throws -> Operand {
    guard !Self.reserved.contains(start.text) else { return try fail() }
    let expression = Expression(.name, at: .unknown)
    index += 1
    var part = NamePart(name: start.text, arguments: [], location: locate(start))
    while true {
      if !fair, isAt("("), part.arguments.isEmpty {
        let open = token
        index += 1
        callContexts.append(
          CallContext(
            functionLocation: locate(start), openParenLocation: locate(open)))
        part.arguments = try parseCommaList { try $0.parseArgument() }
        callContexts.removeLast()
        try take(")")
        part.argumentLocation = locate(open).union(previousLocation)
      }
      expression.parts.append(part)
      guard isAt("!") else { break }
      index += 1
      guard !isBlocked, token.kind != .endOfFile else { return try fail() }
      part = NamePart(
        name: token.kind == .symbol ? Operators.canonical(token.text) : token.text, arguments: [],
        location: locate(token))
      if token.text == "(" {
        part.name = "()"
        expression.parts.append(part)
        index += 1
        expression.parts[expression.parts.count - 1].arguments = try parseCommaList {
          try $0.parseArgument()
        }
        try take(")")
        guard takeIf("!") else { break }
        part = NamePart(
          name: Operators.canonical(token.text), arguments: [], location: locate(token))
      }
      index += 1
    }
    if isAt("::"), expression.parts.count == 1 {
      index += 1
      let label = Expression(.label, at: .unknown)
      label.text = start.text
      label.parts = expression.parts
      label.arguments = [try parseExpression()]
      return finish(label, from: start)
    }
    return finish(expression, from: start)
  }

  private mutating func parseSymbol(_ start: Token) throws -> Operand {
    let name = Operators.canonical(start.text)
    if let info = Operators.table[name], next.text == "(", start.text != "/\\",
      start.text != "\\/"
    {
      index += 1
      let open = try take("(")
      let arguments = try parseCommaList { try $0.parseArgument() }
      try take(")")
      let span = span(from: start)
      let pending = PendingOperator(name: name, info: info, location: locate(start))
      let expression = makeApplication(pending, arguments, span)
      expression.argumentLocation = locate(open).union(previousLocation)
      return Operand(expression: expression, span: span)
    }
    switch name {
    case "\\land", "\\lor":
      return try parseJunctionList()
    case "(":
      index += 1
      let inner = try parseOperand()
      try take(")")
      return Operand(expression: inner.expression, span: span(from: start))
    case "@":
      index += 1
      return finish(Expression(.at, at: .unknown), from: start)
    case "<<":
      return try parseTuple(start)
    case "{":
      return try parseSet(start)
    case "[":
      return try parseBracket(start)
    case "\\E", "\\A", "\\EE", "\\AA":
      index += 1
      let expression = Expression(.boundedExists, at: .unknown)
      if name.count == 3 {
        expression.operation = name == "\\EE" ? .temporalExists : .temporalForall
        let names = try parseCommaList { try $0.takeIdentifier() }
        expression.bounds = [Bound(names: names, isTuple: false, domain: nil)]
      } else {
        expression.bounds = try parseBounds(allowsUnbounded: true)
        let isBounded = expression.bounds[0].domain != nil
        expression.operation =
          name == "\\E"
          ? (isBounded ? .boundedExists : .unboundedExists)
          : (isBounded ? .boundedForall : .unboundedForall)
      }
      try take(":")
      expression.arguments = [try parseExpression()]
      return finish(expression, from: start)
    case "WF_", "SF_":
      index += 1
      let subscript_ = token.kind == .identifier ? try parseName(token, fair: true).expression : try parseSubscript()
      try take("(")
      let action = try parseExpression()
      try take(")")
      return finish(
        Expression(name == "WF_" ? .weakFairness : .strongFairness, [subscript_, action], at: .unknown),
        from: start)
    default:
      return try fail()
    }
  }

  private mutating func parseSubscript() throws -> Expression {
    if token.kind == .identifier { return try parseName(token).expression }
    return try parsePrimary().expression
  }

  private mutating func parseTuple(_ start: Token) throws -> Operand {
    index += 1
    if takeIf(">>") { return finish(Expression(.tuple, at: .unknown), from: start) }
    let elements = try parseCommaList { try $0.parseExpression() }
    if takeIf(">>_") {
      guard elements.count == 1 else { return try fail(">>") }
      let subscript_ = try parseSubscript()
      return finish(Expression(.angleAction, [elements[0], subscript_], at: .unknown), from: start)
    }
    try take(">>")
    return finish(Expression(.tuple, elements, at: .unknown), from: start)
  }

  private mutating func parseSet(_ start: Token) throws -> Operand {
    index += 1
    if takeIf("}") { return finish(Expression(.setEnumeration, at: .unknown), from: start) }
    let isFilter = isSetFilter
    if isFilter {
      let expression = Expression(.setFilter, at: .unknown)
      let isTuple = takeIf("<<")
      let names = try parseCommaList { try $0.takeIdentifier() }
      if isTuple { try take(">>") }
      try take("\\in")
      let domain = try parseExpression()
      if takeIf("}") {
        return try finishMembershipSet(names, isTuple, domain, start)
      }
      if isAt(",") {
        return try finishMembershipSet(names, isTuple, domain, start)
      }
      expression.bounds = [Bound(names: names, isTuple: isTuple, domain: domain)]
      try take(":")
      expression.arguments = [try parseExpression()]
      try take("}")
      return finish(expression, from: start)
    }
    let first = try parseExpression()
    if takeIf(":") {
      let expression = Expression(.setMap, [first], at: .unknown)
      expression.bounds = try parseBounds(allowsUnbounded: false)
      try take("}")
      return finish(expression, from: start)
    }
    var elements = [first]
    while takeIf(",") { elements.append(try parseExpression()) }
    try take("}")
    return finish(Expression(.setEnumeration, elements, at: .unknown), from: start)
  }

  private mutating func finishMembershipSet(
    _ names: [Identifier], _ isTuple: Bool, _ domain: Expression, _ start: Token
  ) throws -> Operand {
    let elements = names.map { name -> Expression in
      let expression = Expression(.name, at: name.location)
      expression.parts = [NamePart(name: name.name, arguments: [], location: name.location)]
      return expression
    }
    let left =
      isTuple
      ? Expression(.tuple, elements, at: names[0].location.union(names.last!.location))
      : elements[0]
    var members = [Expression(.isIn, [left, domain], at: left.location.union(domain.location))]
    while takeIf(",") { members.append(try parseExpression()) }
    if tokens[index - 1].text != "}" { try take("}") }
    return finish(Expression(.setEnumeration, members, at: .unknown), from: start)
  }

  private var isSetFilter: Bool {
    var position = index
    if tokens[position].text == "<<" {
      position += 1
      while tokens[position].kind == .identifier && tokens[position + 1].text == "," {
        position += 2
      }
      guard tokens[position].kind == .identifier, tokens[position + 1].text == ">>" else {
        return false
      }
      return ["\\in", "∈"].contains(tokens[position + 2].text)
    }
    return tokens[position].kind == .identifier && !Self.reserved.contains(tokens[position].text)
      && ["\\in", "∈"].contains(tokens[position + 1].text)
  }

  private mutating func parseBracket(_ start: Token) throws -> Operand {
    index += 1
    if isFieldName(token), ["|->", "↦"].contains(next.text) {
      let expression = Expression(.record, at: .unknown)
      repeat {
        let fieldStart = token
        expression.fields.append(token.text)
        expression.fieldLocations.append(locate(fieldStart))
        guard isFieldName(token) else { return try fail("identifier") }
        index += 1
        try take(token.text == "↦" ? "↦" : "|->")
        expression.arguments.append(try parseExpression())
        expression.caseLocations.append(span(from: fieldStart))
      } while takeIf(",")
      try take("]")
      return finish(expression, from: start)
    }
    if isFieldName(token), next.text == ":" {
      let expression = Expression(.setOfRecords, at: .unknown)
      repeat {
        let fieldStart = token
        expression.fields.append(token.text)
        expression.fieldLocations.append(locate(fieldStart))
        guard isFieldName(token) else { return try fail("identifier") }
        index += 1
        try take(":")
        expression.arguments.append(try parseExpression())
        expression.caseLocations.append(span(from: fieldStart))
      } while takeIf(",")
      try take("]")
      return finish(expression, from: start)
    }
    if isFunctionConstructor {
      let expression = Expression(.function, at: .unknown)
      expression.bounds = try parseBounds(allowsUnbounded: false)
      try take(token.text == "↦" ? "↦" : "|->")
      expression.arguments = [try parseExpression()]
      try take("]")
      return finish(expression, from: start)
    }
    let first = try parseExpression()
    if takeIf("]_") {
      let subscript_ = try parseSubscript()
      return finish(Expression(.squareAction, [first, subscript_], at: .unknown), from: start)
    }
    if takeIf("->") || takeIf("→") {
      let range = try parseExpression()
      try take("]")
      return finish(Expression(.setOfFunctions, [first, range], at: .unknown), from: start)
    }
    try take("EXCEPT")
    let expression = Expression(.except, [first], at: .unknown)
    repeat { expression.updates.append(try parseUpdate()) } while takeIf(",")
    try take("]")
    return finish(expression, from: start)
  }

  private mutating func parseUpdate() throws -> ExceptUpdate {
    let start = token
    try take("!")
    var path: [Expression] = []
    while true {
      if takeIf(".") {
        guard isFieldName(token) else { return try fail("identifier") }
        let field = Expression(.string, at: locate(token))
        field.text = token.text
        index += 1
        path.append(field)
      } else if takeIf("[") {
        let arguments = try parseCommaList { try $0.parseOperand() }
        try take("]")
        path.append(
          arguments.count == 1
            ? arguments[0].expression
            : Expression(
              .tuple, arguments.map(\.expression),
              at: arguments[0].span.union(arguments.last!.span)))
      } else {
        break
      }
    }
    guard !path.isEmpty else { return try fail() }
    let pathLocation = span(from: start)
    try take("=")
    let value = try parseExpression()
    return ExceptUpdate(
      path: path, value: value, location: span(from: start), pathLocation: pathLocation)
  }

  private var isFunctionConstructor: Bool {
    var position = index
    if tokens[position].text == "<<" {
      position += 1
      while tokens[position].kind == .identifier && tokens[position + 1].text == "," {
        position += 2
      }
      guard tokens[position].kind == .identifier, tokens[position + 1].text == ">>",
        ["\\in", "∈"].contains(tokens[position + 2].text)
      else { return false }
      position += 2
    } else {
      while tokens[position].kind == .identifier && tokens[position + 1].text == "," {
        position += 2
      }
      guard tokens[position].kind == .identifier,
        ["\\in", "∈"].contains(tokens[position + 1].text)
      else { return false }
    }
    var nesting = 0
    while position < tokens.count - 1 {
      switch tokens[position].text {
      case "[", "{", "(", "<<": nesting += 1
      case "]", "}", ")", ">>", "]_", ">>_":
        nesting -= 1
        if nesting < 0 { return false }
      case "|->", "↦": if nesting == 0 { return true }
      default: break
      }
      position += 1
    }
    return false
  }
}
