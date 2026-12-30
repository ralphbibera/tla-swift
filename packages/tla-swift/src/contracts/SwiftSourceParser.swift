import Foundation

struct SwiftSourceTupleField: Equatable {
  let name: String
  let type: SwiftSourceType
}

indirect enum SwiftSourceType: Equatable {
  case int
  case uint
  case bool
  case string
  case named(String)
  case optional(SwiftSourceType)
  case array(SwiftSourceType)
  case set(SwiftSourceType)
  case dictionary(SwiftSourceType, SwiftSourceType)
  case tuple([SwiftSourceType])
  case labeledTuple([SwiftSourceTupleField])
  case function([SwiftSourceType], SwiftSourceType)

  var isInteger: Bool {
    switch self {
    case .int: return true
    default: return false
    }
  }

  var name: String {
    switch self {
    case .int: return "Int"
    case .uint: return "UInt"
    case .bool: return "Bool"
    case .string: return "String"
    case .named(let name): return name
    case .optional(let inner): return "\(inner.name)?"
    case .array(let element): return "[\(element.name)]"
    case .set(let element): return "Set<\(element.name)>"
    case .dictionary(let key, let value): return "[\(key.name): \(value.name)]"
    case .tuple(let elements): return "(\(elements.map(\.name).joined(separator: ", ")))"
    case .labeledTuple(let fields):
      return "(\(fields.map { "\($0.name): \($0.type.name)" }.joined(separator: ", ")))"
    case .function(let parameters, let result):
      return "(\(parameters.map(\.name).joined(separator: ", "))) -> \(result.name)"
    }
  }
}

struct SwiftSourceField {
  let name: String
  let type: SwiftSourceType
  let line: Int
  let column: Int
  let initial: SwiftSourceExpr?
}

struct SwiftSourceEnumAssociatedValue: Equatable {
  let label: String?
  let type: SwiftSourceType
}

struct SwiftSourceEnum {
  let name: String
  let cases: [String]
  let associated: [String: [SwiftSourceEnumAssociatedValue]]
  let isSymmetric: Bool
  let line: Int
  let column: Int
  var rawType: SwiftSourceType? = nil
  var rawValues: [String: SwiftSourceExpr] = [:]
  var isCaseIterable: Bool = false
}

struct SwiftSourceStruct {
  let name: String
  let genericParameters: [String]
  let genericConstraints: [String: [String]]
  let conformances: [String]
  let fields: [SwiftSourceField]
  let line: Int
  let column: Int
  var isClass: Bool = false
  var initializers: [SwiftSourceClassInitializer] = []
}

struct SwiftSourceClassField {
  let name: String
  let declaredType: SwiftSourceType?
  let initial: SwiftSourceExpr?
  let isWeak: Bool
  let didSet: [SwiftSourceStatement]
  let willSet: [SwiftSourceStatement]
  let line: Int
  let column: Int
}

struct SwiftSourceClassInitializer {
  let parameters: [SwiftSourceParameter]
  let body: [SwiftSourceStatement]
  let line: Int
  let column: Int
}

struct SwiftSourceClass {
  let name: String
  let conformances: [String]
  let fields: [SwiftSourceClassField]
  let initializers: [SwiftSourceClassInitializer]
  let methods: [SwiftSourceFunction]
  let inheritedTypes: [SwiftSourceType]
  let line: Int
  let column: Int
  var isActor: Bool = false
  var isMainActor: Bool = false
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
  let defaultValue: SwiftSourceExpr?
  let isInout: Bool
}

struct SwiftSourceFunction {
  let name: String
  let genericParameters: [String]
  let genericConstraints: [String: [String]]
  let parameters: [SwiftSourceParameter]
  let returnType: SwiftSourceType?
  let body: [SwiftSourceStatement]
  let tag: SwiftSourceTag?
  var boundTags: [SwiftSourceTag] = []
  let isPrivate: Bool
  let line: Int
  let column: Int
  var isAsync: Bool = false
  var isMainActor: Bool = false
}

struct SwiftSourceProgram {
  let variables: [SwiftSourceStateVariable]
  let functions: [SwiftSourceFunction]
  let enums: [SwiftSourceEnum]
  let structs: [SwiftSourceStruct]
  let classes: [SwiftSourceClass]
  let protocols: [String]
  let extensions: [String: [SwiftSourceFunction]]
}

struct SwiftSourceCasePattern: Equatable {
  let caseName: String
  let bindings: [String?]
}

struct SwiftSourceSwitchCase {
  let patterns: [SwiftSourceCasePattern]
  let body: [SwiftSourceStatement]
}

indirect enum SwiftSourceStatement {
  case bind(
    name: String, declaredType: SwiftSourceType?, value: SwiftSourceExpr, line: Int, column: Int)
  case assign(name: String, operator: String, value: SwiftSourceExpr, line: Int, column: Int)
  case assignPath(
    base: String, path: [String], operator: String, value: SwiftSourceExpr, line: Int,
    column: Int)
  case assignSubscript(
    base: String, index: SwiftSourceExpr, operator: String, value: SwiftSourceExpr, line: Int,
    column: Int)
  case fieldSubscriptStatement(
    base: String, path: [String], index: SwiftSourceExpr, operator: String, value: SwiftSourceExpr,
    line: Int, column: Int)
  case methodStatement(
    base: String, method: String, arguments: [SwiftSourceCallArgument], line: Int, column: Int)
  case fieldMethodStatement(
    base: String, path: [String], method: String, arguments: [SwiftSourceCallArgument],
    line: Int, column: Int)
  case branch(
    condition: SwiftSourceExpr, then: [SwiftSourceStatement],
    otherwise: [SwiftSourceStatement], line: Int, column: Int)
  case optionalBranch(
    name: String, value: SwiftSourceExpr, then: [SwiftSourceStatement],
    otherwise: [SwiftSourceStatement], line: Int, column: Int)
  case caseBranch(
    pattern: SwiftSourceCasePattern, value: SwiftSourceExpr, then: [SwiftSourceStatement],
    otherwise: [SwiftSourceStatement], line: Int, column: Int)
  case guardCondition(SwiftSourceExpr, line: Int, column: Int)
  case guardOptionalBind(name: String, value: SwiftSourceExpr, line: Int, column: Int)
  case guardCase(pattern: SwiftSourceCasePattern, value: SwiftSourceExpr, line: Int, column: Int)
  case switchStatement(
    value: SwiftSourceExpr, cases: [SwiftSourceSwitchCase], line: Int, column: Int)
  case block([SwiftSourceStatement])
  case forLoop(
    variable: String, lower: SwiftSourceExpr, upper: SwiftSourceExpr, inclusive: Bool,
    body: [SwiftSourceStatement], line: Int, column: Int)
  case forEachLoop(
    variable: String, collection: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int,
    column: Int)
  case tupleForEachLoop(
    names: [String], collection: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int,
    column: Int)
  case forEachCollection(
    base: String, parameters: [String], body: [SwiftSourceStatement], line: Int, column: Int)
  case whileLoop(
    condition: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int, column: Int)
  case repeatWhile(
    condition: SwiftSourceExpr, body: [SwiftSourceStatement], line: Int, column: Int)
  case throwStatement(SwiftSourceExpr, line: Int, column: Int)
  case tryCatch(
    tryBody: [SwiftSourceStatement], catchBody: [SwiftSourceStatement], line: Int, column: Int)
  case returnVoid(line: Int, column: Int)
  case returnExpression(SwiftSourceExpr, line: Int, column: Int)
  case breakStatement(label: String?, line: Int, column: Int)
  case continueStatement(label: String?, line: Int, column: Int)
  case labeledStatement(
    label: String, statement: SwiftSourceStatement, line: Int, column: Int)
  case call(String, [SwiftSourceCallArgument], line: Int, column: Int)
  case asyncLet(
    name: String, declaredType: SwiftSourceType?, value: SwiftSourceExpr, line: Int, column: Int)
}

private let sliceIndexMembers: Set<String> = [
  "startIndex", "endIndex", "indices", "firstIndex", "remove", "insert", "swapAt",
]

struct SwiftSourceParser {
  private static let assignmentOperators: Set<String> = ["=", "+=", "-=", "*=", "/=", "%="]
  private var suppressTrailingClosures = false
  private var suppressRangeOperators = false
  private var uncaughtTries = 0
  /// Local values that keep the indices of the array they are part of.
  private var sliceNames: Set<String> = []
  private static let keywords: Set<String> = [
    "if", "else", "guard", "let", "var", "func", "return", "for", "while", "repeat",
    "switch", "case", "default", "do", "catch", "defer", "break", "continue", "throw",
    "throws", "try", "await", "async", "import", "struct", "class", "enum", "protocol",
    "extension", "typealias", "init", "deinit", "self", "super", "in", "where", "as", "is",
  ]

  private let tokens: [SwiftSourceToken]
  private var index = 0
  private var pendingTags: [SwiftSourceTag] = []
  private var typeAliases: [String: SwiftSourceType] = [:]
  private var declaredTypeNames: Set<String> = []
  private var extraFunctions: [SwiftSourceFunction] = []
  private var sawMainActor = false
  private var mainActorToken: SwiftSourceToken?
  private var nestedStructs: [SwiftSourceStruct] = []
  private var nestedEnums: [SwiftSourceEnum] = []
  private var nestedClasses: [SwiftSourceClass] = []

  init(tokens: [SwiftSourceToken]) {
    self.tokens = tokens
  }

  static func parse(_ source: String) throws -> SwiftSourceProgram {
    var depth = 0
    let filtered = source.split(separator: "\n", omittingEmptySubsequences: false).map {
      line -> String in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("#if") {
        depth += 1
        return ""
      }
      if trimmed.hasPrefix("#endif") {
        depth = max(0, depth - 1)
        return ""
      }
      if trimmed.hasPrefix("#else") || trimmed.hasPrefix("#elseif") { return "" }
      return depth > 0 ? "" : String(line)
    }.joined(separator: "\n")
    let tokens = try SwiftSourceLexer.tokenize(filtered)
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

  private static let harmlessAttributes: Set<String> = [
    "discardableResult", "inlinable", "available", "escaping", "autoclosure",
    "usableFromInline", "frozen", "inline",
  ]

  private mutating func skipDeclarationPrefix() throws -> Bool {
    var isPrivate = false
    while true {
      if matchSymbol("@") {
        let attribute = current
        guard case .identifier(let name) = current.kind else {
          throw error("unsupported attribute", at: attribute)
        }
        if name == "MainActor" {
          sawMainActor = true
          mainActorToken = attribute
          advance()
          if matchSymbol("(") {
            var depth = 1
            while depth > 0 {
              if matchSymbol("(") {
                depth += 1
              } else if matchSymbol(")") {
                depth -= 1
              } else if current.kind == .endOfFile {
                break
              } else {
                advance()
              }
            }
          }
          continue
        }
        guard Self.harmlessAttributes.contains(name) else {
          if name == "invariant" {
            throw error(
              "attribute @invariant is not supported; write `/// @always` above the function",
              at: attribute)
          }
          if SwiftSourceTags.knownTags.contains(name) {
            throw error(
              "attribute @\(name) is not supported; write `/// @\(name)` above the function",
              at: attribute)
          }
          throw error("attribute @\(name) is not supported", at: attribute)
        }
        advance()
        if matchSymbol("(") {
          var depth = 1
          while depth > 0 {
            if matchSymbol("(") {
              depth += 1
            } else if matchSymbol(")") {
              depth -= 1
            } else if current.kind == .endOfFile {
              break
            } else {
              advance()
            }
          }
        }
        continue
      }
      if case .identifier(let modifier) = current.kind,
        ["private", "fileprivate", "public", "internal", "open", "final"].contains(modifier)
      {
        if modifier == "private" || modifier == "fileprivate" { isPrivate = true }
        advance()
        if matchSymbol("(") {
          var depth = 1
          while depth > 0 {
            if matchSymbol("(") {
              depth += 1
            } else if matchSymbol(")") {
              depth -= 1
            } else if current.kind == .endOfFile {
              break
            } else {
              advance()
            }
          }
        }
        continue
      }
      return isPrivate
    }
  }

  @_optimize(none)
  private mutating func parseProgram() throws -> SwiftSourceProgram {
    var variables: [SwiftSourceStateVariable] = []
    var variableNames = Set<String>()
    var functions: [SwiftSourceFunction] = []
    var functionNames = Set<String>()
    var enums: [SwiftSourceEnum] = []
    var structs: [SwiftSourceStruct] = []
    var classes: [SwiftSourceClass] = []
    var protocolNames: [String] = []
    var extensions: [String: [SwiftSourceFunction]] = [:]
    var typeNames = Set<String>()

    while true {
      if case .docComment(let content) = current.kind {
        pendingTags.append(
          contentsOf: try SwiftSourceTags.parse(
            content, line: current.line, column: current.column))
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

      if isKeyword("import") {
        advance()
        if case .identifier = current.kind { advance() }
        while matchSymbol(".") {
          if case .identifier = current.kind { advance() }
        }
        continue
      }
      sawMainActor = false
      mainActorToken = nil
      let isPrivate = try skipDeclarationPrefix()
      let isMainActor = sawMainActor
      guard case .identifier(let keyword) = current.kind else {
        throw error(
          "unsupported top-level construct \(current.kind.description); only declarations such as var, func, enum, struct, and class are supported at file scope",
          at: current)
      }
      switch keyword {
      case "var", "let":
        if let tag = pendingTags.first {
          if tag.name == "symmetric" {
            throw SwiftSourceError(
              "@symmetric can only tag an enum", line: tag.line, column: tag.column)
          }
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
        if case .symbol("{") = current.kind {
          throw error(
            "computed properties are not supported; define a function that returns the value",
            at: current)
        }
      case "func":
        if isMainActor {
          throw error("attribute @MainActor is not supported", at: mainActorToken ?? current)
        }
        let (tag, boundTags) = try consumePendingTags()
        let function = try parseFunction(
          tag: tag, boundTags: boundTags, isPrivate: isPrivate, isMainActor: isMainActor)
        guard functionNames.insert(function.name).inserted else {
          throw SwiftSourceError(
            "duplicate function '\(function.name)'; rename or remove one definition",
            line: function.line,
            column: function.column)
        }
        functions.append(function)
      case "enum":
        let unsupported = pendingTags.first { $0.name != "symmetric" }
        if let tag = unsupported ?? pendingTags.first(where: { $0.name == "symmetric" }),
          tag.name != "symmetric"
        {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        let isSymmetric = pendingTags.contains { $0.name == "symmetric" }
        pendingTags.removeAll()
        let declaration = try parseEnum(isSymmetric: isSymmetric)
        guard typeNames.insert(declaration.name).inserted else {
          throw SwiftSourceError(
            "duplicate type '\(declaration.name)'", line: declaration.line,
            column: declaration.column)
        }
        enums.append(declaration)
      case "struct":
        if let tag = pendingTags.first {
          if tag.name == "symmetric" {
            throw SwiftSourceError(
              "@symmetric can only tag an enum", line: tag.line, column: tag.column)
          }
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        let declaration = try parseStruct()
        guard typeNames.insert(declaration.name).inserted else {
          throw SwiftSourceError(
            "duplicate type '\(declaration.name)'", line: declaration.line,
            column: declaration.column)
        }
        declaredTypeNames.insert(declaration.name)
        structs.append(declaration)
      case "class", "actor":
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        let declaration = try parseClass(isMainActor: isMainActor)
        guard typeNames.insert(declaration.name).inserted else {
          throw SwiftSourceError(
            "duplicate type '\(declaration.name)'", line: declaration.line,
            column: declaration.column)
        }
        declaredTypeNames.insert(declaration.name)
        classes.append(declaration)
      case "protocol":
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        let name = try parseProtocol()
        typeNames.insert(name)
        declaredTypeNames.insert(name)
        protocolNames.append(name)
      case "extension":
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        let (name, methods) = try parseExtension()
        extensions[name, default: []].append(contentsOf: methods)
        for method in methods {
          extraFunctions.append(
            SwiftSourceFunction(
              name: "\(name).\(method.name)", genericParameters: method.genericParameters,
              genericConstraints: method.genericConstraints, parameters: method.parameters,
              returnType: method.returnType, body: method.body, tag: method.tag,
              isPrivate: true, line: method.line, column: method.column))
        }
      case "typealias":
        if let tag = pendingTags.first {
          throw SwiftSourceError(
            "@\(tag.name) applies only to a function", line: tag.line, column: tag.column)
        }
        pendingTags.removeAll()
        advance()
        let (name, _) = try expectIdentifier("typealias name")
        try expectSymbol("=")
        typeAliases[name] = try parseTypeAnnotation("typealias type")
      default:
        if ["if", "for", "while", "switch", "return", "guard", "do", "repeat"].contains(keyword) {
          throw error(
            "top-level statements are not supported; put this code inside an action function",
            at: current)
        }
        throw error(
          "unsupported top-level declaration '\(keyword)'; only var, let, func, enum, struct, class, actor, protocol, extension, and typealias are supported",
          at: current)
      }
    }

    return SwiftSourceProgram(
      variables: variables, functions: functions + extraFunctions,
      enums: enums + nestedEnums, structs: structs + nestedStructs,
      classes: classes + nestedClasses, protocols: protocolNames, extensions: extensions)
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
      if !value.references.isEmpty {
        switch value {
        case .variable, .collectionLiteral, .dictionaryLiteral, .tuple, .record, .call, .member:
          break
        default:
          throw error(
            "initial value of state variable '\(name)' must be a constant expression",
            at: nameToken)
        }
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

  private func genericTypeName(_ base: String, _ arguments: [SwiftSourceType]) -> String {
    "\(base)<\(arguments.map(\.name).joined(separator: ","))>"
  }

  private mutating func parseGenericParameterNames() throws -> (
    names: [String], constraints: [String: [String]]
  ) {
    guard matchSymbol("<") else { return ([], [:]) }
    var names: [String] = []
    var constraints: [String: [String]] = [:]
    while true {
      let (name, _) = try expectIdentifier("generic parameter name")
      if matchSymbol(":") {
        var protocols: [String] = []
        while true {
          let constraint = try parseTypeAnnotation("generic constraint")
          if case .named(let protocolName) = constraint {
            protocols.append(protocolName)
          } else {
            protocols.append(constraint.name)
          }
          if matchSymbol("&") { continue }
          break
        }
        constraints[name] = protocols
      }
      names.append(name)
      if matchSymbol(",") { continue }
      try expectSymbol(">")
      break
    }
    return (names, constraints)
  }

  private mutating func parseWhereClause(
    into constraints: inout [String: [String]]
  ) throws {
    guard isKeyword("where") else { return }
    advance()
    while true {
      let (name, _) = try expectIdentifier("generic parameter name")
      if matchSymbol(":") {
        var protocols: [String] = []
        while true {
          let constraint = try parseTypeAnnotation("where constraint")
          if case .named(let protocolName) = constraint {
            protocols.append(protocolName)
          } else {
            protocols.append(constraint.name)
          }
          if matchSymbol("&") { continue }
          break
        }
        constraints[name, default: []].append(contentsOf: protocols)
      } else if matchSymbol("==") {
        _ = try parseTypeAnnotation("same-type constraint")
      } else {
        throw error("expected ':' or '==' in where clause", at: current)
      }
      if matchSymbol(",") { continue }
      break
    }
  }

  private mutating func parseGenericArgumentTypes() throws -> [SwiftSourceType] {
    try expectSymbol("<")
    var arguments: [SwiftSourceType] = []
    while true {
      arguments.append(try parseTypeAnnotation("generic argument"))
      if matchSymbol(",") { continue }
      try expectSymbol(">")
      break
    }
    return arguments
  }

  private mutating func parseTypeAnnotation(_ role: String) throws -> SwiftSourceType {
    var type = try parsePrimaryType(role)
    while matchSymbol("?") {
      type = .optional(type)
    }
    return type
  }

  @_optimize(none)
  private mutating func parsePrimaryType(_ role: String) throws -> SwiftSourceType {
    if matchSymbol("[") {
      let first = try parseTypeAnnotation("element type")
      if matchSymbol(":") {
        let second = try parseTypeAnnotation("value type")
        try expectSymbol("]")
        return .dictionary(first, second)
      }
      try expectSymbol("]")
      return .array(first)
    }
    if matchSymbol("(") {
      var types: [SwiftSourceType] = []
      var fields: [SwiftSourceTupleField] = []
      if !matchSymbol(")") {
        while true {
          if case .identifier(let label) = current.kind, case .symbol(":") = peek(1).kind {
            advance()
            advance()
            let type = try parseTypeAnnotation("tuple element type")
            fields.append(SwiftSourceTupleField(name: label, type: type))
          } else {
            types.append(try parseTypeAnnotation("tuple element type"))
          }
          if matchSymbol(",") { continue }
          try expectSymbol(")")
          break
        }
      }
      if matchSymbol("->") {
        guard fields.isEmpty else {
          throw error("function type parameters cannot have labels", at: current)
        }
        guard !types.isEmpty else {
          throw error("function types need at least one parameter", at: current)
        }
        let result = try parseTypeAnnotation("function return type")
        return .function(types, result)
      }
      if !fields.isEmpty {
        guard types.isEmpty else {
          throw error("tuple element labels must be present on every element", at: current)
        }
        return .labeledTuple(fields)
      }
      guard !types.isEmpty else {
        throw error("empty tuple types are not supported", at: current)
      }
      return types.count == 1 ? types[0] : .tuple(types)
    }
    let (firstName, token) = try expectIdentifier(role)
    if firstName == "any" || firstName == "some" {
      let (protocolName, _) = try expectIdentifier("protocol name")
      return .named("any \(protocolName)")
    }
    var name = firstName
    while matchSymbol(".") {
      let (part, _) = try expectIdentifier("nested type name")
      name += ".\(part)"
    }
    switch name {
    case "Int": return .int
    case "Bool": return .bool
    case "String": return .string
    case "Set", "Optional", "Array", "Dictionary":
      try expectSymbol("<")
      var arguments: [SwiftSourceType] = []
      while true {
        arguments.append(try parseTypeAnnotation("generic argument"))
        if matchSymbol(",") { continue }
        try expectSymbol(">")
        break
      }
      switch name {
      case "Set":
        guard arguments.count == 1 else {
          throw error("Set takes one type argument", at: token)
        }
        return .set(arguments[0])
      case "Optional":
        guard arguments.count == 1 else {
          throw error("Optional takes one type argument", at: token)
        }
        return .optional(arguments[0])
      case "Array":
        guard arguments.count == 1 else {
          throw error("Array takes one type argument", at: token)
        }
        return .array(arguments[0])
      default:
        guard arguments.count == 2 else {
          throw error("Dictionary takes two type arguments", at: token)
        }
        return .dictionary(arguments[0], arguments[1])
      }
    default:
      if let alias = typeAliases[name] { return alias }
      if case .symbol("<") = current.kind {
        let arguments = try parseGenericArgumentTypes()
        return .named(genericTypeName(name, arguments))
      }
      return .named(name)
    }
  }

  private mutating func parseEnum(isSymmetric: Bool) throws -> SwiftSourceEnum {
    advance()
    let (name, nameToken) = try expectIdentifier("enum name")
    var rawType: SwiftSourceType? = nil
    var isCaseIterable = false
    if matchSymbol(":") {
      while true {
        let type = try parseTypeAnnotation("enum raw type")
        if case .named("CaseIterable") = type {
          isCaseIterable = true
        } else if rawType == nil {
          rawType = type
        }
        if matchSymbol(",") { continue }
        break
      }
    }
    try expectSymbol("{")
    var cases: [String] = []
    var associated: [String: [SwiftSourceEnumAssociatedValue]] = [:]
    var rawValues: [String: SwiftSourceExpr] = [:]
    var seenCases = Set<String>()
    while true {
      if matchSymbol("}") { break }
      if matchSymbol(";") { continue }
      if case .docComment = current.kind {
        advance()
        continue
      }
      if isKeyword("func") {
        advance()
        let (methodName, methodToken) = try expectIdentifier("method name")
        let method = try parseClassMethod(name: methodName, nameToken: methodToken)
        extraFunctions.append(
          SwiftSourceFunction(
            name: "\(name).\(methodName)", genericParameters: [],
            genericConstraints: [:], parameters: method.parameters,
            returnType: method.returnType, body: method.body, tag: nil, isPrivate: true,
            line: methodToken.line, column: methodToken.column))
        continue
      }
      if isKeyword("var") || isKeyword("let") {
        advance()
        let (propertyName, propertyToken) = try expectIdentifier("property name")
        try expectSymbol(":")
        let type = try parseTypeAnnotation("property type")
        let body = try parseComputedPropertyBody()
        extraFunctions.append(
          SwiftSourceFunction(
            name: "\(name).\(propertyName)", genericParameters: [],
            genericConstraints: [:], parameters: [], returnType: type, body: body,
            tag: SwiftSourceTag(
              name: "computedProperty", comment: "", line: propertyToken.line,
              column: propertyToken.column),
            isPrivate: true, line: propertyToken.line, column: propertyToken.column))
        continue
      }
      guard isKeyword("case") else {
        throw error("expected 'case' in enum; list the enum cases first", at: current)
      }
      advance()
      while true {
        let (caseName, caseToken) = try expectIdentifier("enum case name")
        guard seenCases.insert(caseName).inserted else {
          throw error("duplicate enum case '\(caseName)'", at: caseToken)
        }
        if matchSymbol("(") {
          var values: [SwiftSourceEnumAssociatedValue] = []
          if !matchSymbol(")") {
            while true {
              var label: String?
              if case .identifier(let name) = current.kind,
                case .symbol(":") = peek(1).kind
              {
                label = name
                advance()
                advance()
              }
              let type = try parseTypeAnnotation("associated value type")
              values.append(SwiftSourceEnumAssociatedValue(label: label, type: type))
              if matchSymbol(",") { continue }
              try expectSymbol(")")
              break
            }
          }
          associated[caseName] = values
        }
        if matchSymbol("=") {
          rawValues[caseName] = try parseExpression()
        }
        cases.append(caseName)
        if matchSymbol(",") { continue }
        break
      }
    }
    return SwiftSourceEnum(
      name: name, cases: cases, associated: associated, isSymmetric: isSymmetric,
      line: nameToken.line, column: nameToken.column, rawType: rawType,
      rawValues: rawValues, isCaseIterable: isCaseIterable)
  }

  private mutating func parseClass(isMainActor: Bool = false) throws -> SwiftSourceClass {
    let isActor = isKeyword("actor")
    advance()
    let (name, nameToken) = try expectIdentifier("class name")
    var conformances: [String] = []
    var inheritedTypes: [SwiftSourceType] = []
    if matchSymbol(":") {
      while true {
        let type = try parseTypeAnnotation("superclass or conformance")
        inheritedTypes.append(type)
        if case .named(let typeName) = type {
          conformances.append(typeName)
        }
        if matchSymbol(",") { continue }
        break
      }
    }
    try expectSymbol("{")
    var fields: [SwiftSourceClassField] = []
    var methods: [SwiftSourceFunction] = []
    var initializers: [SwiftSourceClassInitializer] = []
    var seen = Set<String>()
    while true {
      if matchSymbol("}") { break }
      if matchSymbol(";") { continue }
      if case .docComment = current.kind {
        advance()
        continue
      }
      var isWeak = false
      var memberIsPrivate = false
      while true {
        if case .identifier(let modifier) = current.kind {
          if modifier == "weak" {
            isWeak = true
            advance()
            continue
          }
          if modifier == "override" || modifier == "lazy" {
            advance()
            continue
          }
          if modifier == "deinit" {
            throw error("deinit is not supported", at: current)
          }
        }
        let previousLine = current.line
        let previousColumn = current.column
        sawMainActor = false
        if try skipDeclarationPrefix() { memberIsPrivate = true }
        if current.line == previousLine && current.column == previousColumn { break }
      }
      if case .identifier(let nestedKeyword) = current.kind,
        nestedKeyword == "struct" || nestedKeyword == "enum" || nestedKeyword == "class"
          || nestedKeyword == "actor"
      {
        try parseNestedType(keyword: nestedKeyword, prefix: name)
        continue
      }
      if case .identifier("mutating") = current.kind {
        advance()
      }
      var isStatic = false
      if case .identifier("static") = current.kind {
        isStatic = true
        advance()
      }
      guard case .identifier(let keyword) = current.kind else {
        throw error("unsupported class member \(current.kind.description)", at: current)
      }
      if keyword == "func" {
        advance()
        let (methodName, methodToken) = try expectIdentifier("method name")
        let method = try parseClassMethod(
          name: methodName, nameToken: methodToken, isPrivate: memberIsPrivate,
          isMainActor: sawMainActor)
        methods.append(method)
        continue
      }
      switch keyword {
      case "var", "let":
        advance()
        let (fieldName, fieldToken) = try expectIdentifier("field name")
        var declaredType: SwiftSourceType?
        if matchSymbol(":") {
          declaredType = try parseTypeAnnotation("field type")
        }
        if case .symbol("{") = current.kind {
          guard let declaredType else {
            throw error("computed property '\(fieldName)' needs a type", at: fieldToken)
          }
          let body = try parseBlock()
          extraFunctions.append(
            SwiftSourceFunction(
              name: "\(name).\(fieldName)", genericParameters: [],
              genericConstraints: [:], parameters: [], returnType: declaredType, body: body,
              tag: nil, isPrivate: true, line: fieldToken.line, column: fieldToken.column))
          continue
        }
        var initial: SwiftSourceExpr?
        if matchSymbol("=") {
          initial = try parseExpression()
        }
        var didSet: [SwiftSourceStatement] = []
        var willSet: [SwiftSourceStatement] = []
        if matchSymbol("{") {
          while !matchSymbol("}") {
            let (observerName, observerToken) = try expectIdentifier("property observer")
            guard observerName == "didSet" || observerName == "willSet" else {
              throw error(
                "unsupported property observer '\(observerName)'", at: observerToken)
            }
            let body = try parseBlock()
            if observerName == "didSet" { didSet = body } else { willSet = body }
          }
        }
        if isStatic {
          guard let initial else {
            throw error(
              "static property '\(fieldName)' needs an initial value", at: fieldToken)
          }
          let staticType =
            declaredType
            ?? {
              if case .call(let callee, let arguments) = initial, arguments.isEmpty {
                return SwiftSourceType.named(callee)
              }
              return nil
            }()
          guard let staticType else {
            throw error(
              "static property '\(fieldName)' needs a type or a class initializer",
              at: fieldToken)
          }
          extraFunctions.append(
            SwiftSourceFunction(
              name: "\(name).\(fieldName)", genericParameters: [],
              genericConstraints: [:], parameters: [], returnType: staticType,
              body: [.returnExpression(initial, line: fieldToken.line, column: fieldToken.column)],
              tag: SwiftSourceTag(
                name: "staticProperty", comment: "", line: fieldToken.line,
                column: fieldToken.column),
              isPrivate: true, line: fieldToken.line, column: fieldToken.column))
          continue
        }
        guard seen.insert(fieldName).inserted else {
          throw error("duplicate class field '\(fieldName)'", at: fieldToken)
        }
        guard declaredType != nil || initial != nil else {
          throw error("class field '\(fieldName)' needs a type or an initial value", at: fieldToken)
        }
        fields.append(
          SwiftSourceClassField(
            name: fieldName, declaredType: declaredType, initial: initial, isWeak: isWeak,
            didSet: didSet, willSet: willSet, line: fieldToken.line,
            column: fieldToken.column))
      case "init":
        let token = advance()
        let parameters = try parseParameterList()
        let body = try parseBlock()
        initializers.append(
          SwiftSourceClassInitializer(
            parameters: parameters, body: body, line: token.line, column: token.column))
      case "deinit":
        let token = advance()
        throw error("deinit is not supported", at: token)
      case "func":
        advance()
        let (methodName, methodToken) = try expectIdentifier("method name")
        let method = try parseClassMethod(name: methodName, nameToken: methodToken)
        methods.append(method)
      default:
        throw error("unsupported class member '\(keyword)'", at: current)
      }
    }
    return SwiftSourceClass(
      name: name, conformances: conformances, fields: fields, initializers: initializers,
      methods: methods, inheritedTypes: inheritedTypes, line: nameToken.line,
      column: nameToken.column, isActor: isActor, isMainActor: isMainActor)
  }

  private mutating func parseParameterList() throws -> [SwiftSourceParameter] {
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
        var isInout = false
        if isKeyword("inout") {
          advance()
          isInout = true
        }
        let type = try parseTypeAnnotation("parameter type")
        if case .symbol("...") = current.kind {
          throw error(
            "variadic parameters are not supported; pass an array parameter instead",
            at: current)
        }
        var defaultValue: SwiftSourceExpr?
        if matchSymbol("=") {
          defaultValue = try parseExpression()
        }
        parameters.append(
          SwiftSourceParameter(
            label: label, name: parameterName, type: type, defaultValue: defaultValue,
            isInout: isInout))
        if matchSymbol(",") { continue }
        try expectSymbol(")")
        break
      }
    }
    return parameters
  }

  private mutating func parseClassMethod(
    name: String, nameToken: SwiftSourceToken, isPrivate: Bool = false,
    isMainActor: Bool = false
  ) throws -> SwiftSourceFunction {
    let parameters = try parseParameterList()
    var isAsync = false
    while isKeyword("async") || isKeyword("throws") {
      if isKeyword("async") { isAsync = true }
      advance()
    }
    var returnType: SwiftSourceType?
    if matchSymbol("->") {
      if isKeyword("Void") {
        advance()
      } else {
        returnType = try parseTypeAnnotation("return type")
      }
    }
    let body = try parseBlock()
    return SwiftSourceFunction(
      name: name, genericParameters: [], genericConstraints: [:], parameters: parameters,
      returnType: returnType, body: body, tag: nil, isPrivate: isPrivate, line: nameToken.line,
      column: nameToken.column, isAsync: isAsync, isMainActor: isMainActor)
  }

  private mutating func qualifyNewFunctions(from start: Int, with prefix: String) {
    guard start < extraFunctions.count else { return }
    for index in start..<extraFunctions.count {
      let function = extraFunctions[index]
      extraFunctions[index] = SwiftSourceFunction(
        name: "\(prefix).\(function.name)", genericParameters: function.genericParameters,
        genericConstraints: function.genericConstraints, parameters: function.parameters,
        returnType: function.returnType, body: function.body, tag: function.tag,
        isPrivate: function.isPrivate, line: function.line, column: function.column)
    }
  }

  private mutating func parseNestedType(
    keyword: String, prefix: String
  ) throws {
    let start = extraFunctions.count
    switch keyword {
    case "struct":
      let inner = try parseStruct()
      var fields = inner.fields
      fields = fields.map { field in
        SwiftSourceField(
          name: field.name, type: field.type, line: field.line, column: field.column,
          initial: field.initial)
      }
      nestedStructs.append(
        SwiftSourceStruct(
          name: "\(prefix).\(inner.name)", genericParameters: inner.genericParameters,
          genericConstraints: inner.genericConstraints, conformances: inner.conformances,
          fields: inner.fields, line: inner.line, column: inner.column))
    case "enum":
      let inner = try parseEnum(isSymmetric: false)
      nestedEnums.append(
        SwiftSourceEnum(
          name: "\(prefix).\(inner.name)", cases: inner.cases, associated: inner.associated,
          isSymmetric: inner.isSymmetric, line: inner.line, column: inner.column,
          rawType: inner.rawType, rawValues: inner.rawValues,
          isCaseIterable: inner.isCaseIterable))
    default:
      let inner = try parseClass()
      nestedClasses.append(
        SwiftSourceClass(
          name: "\(prefix).\(inner.name)", conformances: inner.conformances,
          fields: inner.fields, initializers: inner.initializers, methods: inner.methods,
          inheritedTypes: inner.inheritedTypes, line: inner.line, column: inner.column))
    }
    qualifyNewFunctions(from: start, with: prefix)
  }

  private mutating func parseComputedPropertyBody() throws -> [SwiftSourceStatement] {
    let saved = index
    do {
      return try parseBlock()
    } catch {
      index = saved
      let token = current
      try expectSymbol("{")
      let expression = try parseExpression()
      try expectSymbol("}")
      return [.returnExpression(expression, line: token.line, column: token.column)]
    }
  }

  private mutating func parseExtension() throws -> (String, [SwiftSourceFunction]) {
    advance()
    let (name, _) = try expectIdentifier("extension type")
    var constraints: [String: [String]] = [:]
    try parseWhereClause(into: &constraints)
    try expectSymbol("{")
    var methods: [SwiftSourceFunction] = []
    while true {
      if matchSymbol("}") { break }
      if matchSymbol(";") { continue }
      if case .docComment = current.kind {
        advance()
        continue
      }
      _ = try skipDeclarationPrefix()
      if case .identifier("mutating") = current.kind {
        advance()
      }
      guard case .identifier(let keyword) = current.kind else {
        throw error("unsupported extension member \(current.kind.description)", at: current)
      }
      if keyword == "var" || keyword == "let" {
        advance()
        let (propertyName, propertyToken) = try expectIdentifier("property name")
        var propertyType: SwiftSourceType?
        if matchSymbol(":") { propertyType = try parseTypeAnnotation("property type") }
        if case .symbol("{") = current.kind {
          let body = try parseComputedPropertyBody()
          if let propertyType {
            methods.append(
              SwiftSourceFunction(
                name: propertyName, genericParameters: [], genericConstraints: [:],
                parameters: [], returnType: propertyType, body: body,
                tag: SwiftSourceTag(
                  name: "computedProperty", comment: "", line: propertyToken.line,
                  column: propertyToken.column),
                isPrivate: true, line: propertyToken.line, column: propertyToken.column))
          }
        } else if matchSymbol("=") {
          _ = try parseExpression()
        }
        continue
      }
      guard keyword == "func" else {
        throw error("unsupported extension member '\(keyword)'", at: current)
      }
      advance()
      let (methodName, methodToken) = try expectIdentifier("method name")
      let method = try parseClassMethod(name: methodName, nameToken: methodToken)
      methods.append(method)
    }
    return (name, methods)
  }

  private mutating func parseProtocol() throws -> String {
    advance()
    let (name, token) = try expectIdentifier("protocol name")
    if matchSymbol(":") {
      while true {
        _ = try parseTypeAnnotation("protocol inheritance")
        if matchSymbol(",") { continue }
        break
      }
    }
    try expectSymbol("{")
    var depth = 1
    while depth > 0 {
      if case .endOfFile = current.kind {
        throw error("unterminated protocol '\(name)'", at: token)
      }
      if matchSymbol("{") {
        depth += 1
      } else if matchSymbol("}") {
        depth -= 1
      } else {
        advance()
      }
    }
    return name
  }

  private mutating func parseStruct() throws -> SwiftSourceStruct {
    advance()
    let (name, nameToken) = try expectIdentifier("struct name")
    let genericParameters = try parseGenericParameterNames()
    var genericConstraints = genericParameters.constraints
    var conformances: [String] = []
    if matchSymbol(":") {
      while true {
        let type = try parseTypeAnnotation("struct conformance")
        if case .named(let typeName) = type {
          conformances.append(typeName)
        }
        if matchSymbol(",") { continue }
        break
      }
    }
    try parseWhereClause(into: &genericConstraints)
    try expectSymbol("{")
    var fields: [SwiftSourceField] = []
    var initializers: [SwiftSourceClassInitializer] = []
    var seenFields = Set<String>()
    while true {
      if matchSymbol("}") { break }
      if matchSymbol(";") { continue }
      if case .docComment = current.kind {
        advance()
        continue
      }
      _ = try skipDeclarationPrefix()
      if case .identifier(let nestedKeyword) = current.kind,
        nestedKeyword == "struct" || nestedKeyword == "enum" || nestedKeyword == "class"
          || nestedKeyword == "actor"
      {
        try parseNestedType(keyword: nestedKeyword, prefix: name)
        continue
      }
      if case .identifier("mutating") = current.kind {
        advance()
      }
      var isStatic = false
      if case .identifier("static") = current.kind {
        isStatic = true
        advance()
      }
      guard case .identifier(let keyword) = current.kind else {
        throw error("unsupported struct member \(current.kind.description)", at: current)
      }
      if keyword == "func" {
        advance()
        let (methodName, methodToken) = try expectIdentifier("method name")
        let method = try parseClassMethod(name: methodName, nameToken: methodToken)
        extraFunctions.append(
          SwiftSourceFunction(
            name: "\(name).\(methodName)", genericParameters: [],
            genericConstraints: [:], parameters: method.parameters,
            returnType: method.returnType, body: method.body, tag: nil, isPrivate: true,
            line: methodToken.line, column: methodToken.column))
        continue
      }
      if keyword == "init" {
        let token = advance()
        let parameters = try parseParameterList()
        let body = try parseBlock()
        initializers.append(
          SwiftSourceClassInitializer(
            parameters: parameters, body: body, line: token.line, column: token.column))
        continue
      }
      guard keyword == "var" || keyword == "let" else {
        throw error("unsupported struct member '\(keyword)'", at: current)
      }
      advance()
      let (fieldName, fieldToken) = try expectIdentifier("field name")
      try expectSymbol(":")
      let type = try parseTypeAnnotation("field type")
      if case .symbol("{") = current.kind {
        let body = try parseComputedPropertyBody()
        extraFunctions.append(
          SwiftSourceFunction(
            name: "\(name).\(fieldName)", genericParameters: [],
            genericConstraints: [:], parameters: [], returnType: type, body: body,
            tag: SwiftSourceTag(
              name: "computedProperty", comment: "", line: fieldToken.line,
              column: fieldToken.column),
            isPrivate: true, line: fieldToken.line, column: fieldToken.column))
        continue
      }
      if isStatic {
        try expectSymbol("=")
        let initial = try parseExpression()
        extraFunctions.append(
          SwiftSourceFunction(
            name: "\(name).\(fieldName)", genericParameters: [],
            genericConstraints: [:], parameters: [], returnType: type,
            body: [.returnExpression(initial, line: fieldToken.line, column: fieldToken.column)],
            tag: nil, isPrivate: true, line: fieldToken.line, column: fieldToken.column))
        continue
      }
      guard seenFields.insert(fieldName).inserted else {
        throw error("duplicate struct field '\(fieldName)'", at: fieldToken)
      }
      var fieldInitial: SwiftSourceExpr? = nil
      if matchSymbol("=") {
        fieldInitial = try parseExpression()
      }
      fields.append(
        SwiftSourceField(
          name: fieldName, type: type, line: fieldToken.line, column: fieldToken.column,
          initial: fieldInitial))
      if matchSymbol(",") { continue }
    }
    let qualifiedFields = fields.map { field in
      SwiftSourceField(
        name: field.name, type: qualifyNestedType(field.type, prefix: name),
        line: field.line, column: field.column, initial: field.initial)
    }
    return SwiftSourceStruct(
      name: name, genericParameters: genericParameters.names,
      genericConstraints: genericConstraints, conformances: conformances,
      fields: qualifiedFields, line: nameToken.line, column: nameToken.column,
      initializers: initializers)
  }

  private func qualifyNestedType(_ type: SwiftSourceType, prefix: String) -> SwiftSourceType {
    switch type {
    case .named(let name):
      let candidate = "\(prefix).\(name)"
      if nestedStructs.contains(where: { $0.name == candidate })
        || nestedEnums.contains(where: { $0.name == candidate })
        || nestedClasses.contains(where: { $0.name == candidate })
      {
        return .named(candidate)
      }
      return type
    case .optional(let inner):
      return .optional(qualifyNestedType(inner, prefix: prefix))
    case .array(let inner):
      return .array(qualifyNestedType(inner, prefix: prefix))
    case .set(let inner):
      return .set(qualifyNestedType(inner, prefix: prefix))
    case .dictionary(let key, let value):
      return .dictionary(
        qualifyNestedType(key, prefix: prefix), qualifyNestedType(value, prefix: prefix))
    case .tuple(let elements):
      return .tuple(elements.map { qualifyNestedType($0, prefix: prefix) })
    default:
      return type
    }
  }

  private func isRange(_ expression: SwiftSourceExpr) -> Bool {
    guard case .binary(let operation, _, _) = expression else { return false }
    return operation == "..<" || operation == "..."
  }

  private func isSlice(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .variable(let name): return sliceNames.contains(name)
    case .subscriptAccess(_, let index): return isRange(index)
    case .methodCall(_, let method, _): return ["dropFirst", "suffix"].contains(method)
    case .choose(_, let first, let second): return isSlice(first) || isSlice(second)
    default: return false
    }
  }

  private func makeSliceError() -> SwiftSourceError {
    error("a slice keeps the indices of its array; copy it with Array(...) first", at: current)
  }

  private mutating func parseFunction(
    tag: SwiftSourceTag?, boundTags: [SwiftSourceTag] = [], isPrivate: Bool,
    isMainActor: Bool = false
  ) throws -> SwiftSourceFunction {
    sliceNames = []
    advance()
    if case .symbol(_) = current.kind {
      throw error(
        "operator declarations are not supported; define a named function instead",
        at: current)
    }
    let (name, nameToken) = try expectIdentifier("function name")
    let genericParameters = try parseGenericParameterNames()
    var genericConstraints = genericParameters.constraints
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
        var isInout = false
        if isKeyword("inout") {
          advance()
          isInout = true
        }
        let type = try parseTypeAnnotation("parameter type")
        if case .symbol("...") = current.kind {
          throw error(
            "variadic parameters are not supported; pass an array parameter instead",
            at: current)
        }
        var defaultValue: SwiftSourceExpr?
        if matchSymbol("=") {
          defaultValue = try parseExpression()
        }
        parameters.append(
          SwiftSourceParameter(
            label: label, name: parameterName, type: type, defaultValue: defaultValue,
            isInout: isInout))
        if matchSymbol(",") { continue }
        try expectSymbol(")")
        break
      }
    }
    var isAsync = false
    while isKeyword("async") || isKeyword("throws") {
      if isKeyword("async") { isAsync = true }
      advance()
    }
    var returnType: SwiftSourceType?
    if matchSymbol("->") {
      if isKeyword("Void") {
        advance()
      } else {
        returnType = try parseTypeAnnotation("return type")
      }
    }
    try parseWhereClause(into: &genericConstraints)
    if isPrivate, let rejected = tag ?? boundTags.first {
      throw SwiftSourceError(
        "@\(rejected.name) applies only to exported functions", line: rejected.line,
        column: rejected.column)
    }
    let isPredicate = returnType == .bool
    let functionTag = try validateTag(tag, isPredicate: isPredicate)
    let body = try parseBlock()
    return SwiftSourceFunction(
      name: name, genericParameters: genericParameters.names,
      genericConstraints: genericConstraints, parameters: parameters,
      returnType: returnType, body: body, tag: functionTag, boundTags: boundTags,
      isPrivate: isPrivate, line: nameToken.line, column: nameToken.column, isAsync: isAsync,
      isMainActor: isMainActor)
  }

  private func validateTag(
    _ tag: SwiftSourceTag?, isPredicate: Bool
  ) throws -> SwiftSourceTag? {
    guard let tag else { return nil }
    switch tag.name {
    case "always", "eventually", "alwaysEventually", "eventuallyAlways", "leadsTo", "constraint",
      "actionConstraint":
      guard isPredicate else {
        throw SwiftSourceError(
          "@\(tag.name) requires a function returning Bool", line: tag.line, column: tag.column)
      }
      return tag
    case "fair", "strongFair":
      guard !isPredicate else {
        throw SwiftSourceError(
          "@\(tag.name) applies only to an action function", line: tag.line, column: tag.column)
      }
      return tag
    case "view", "refines", "ensures", "requires":
      return tag
    default:
      if tag.name == "symmetric" {
        throw SwiftSourceError(
          "@symmetric can only tag an enum", line: tag.line, column: tag.column)
      }
      throw SwiftSourceError(
        "unsupported doc tag @\(tag.name)", line: tag.line, column: tag.column)
    }
  }

  private mutating func parseBlock() throws -> [SwiftSourceStatement] {
    try expectSymbol("{")
    var statements: [SwiftSourceStatement] = []
    var deferred: [(start: Int, body: [SwiftSourceStatement])] = []
    var firstDefer: (token: SwiftSourceToken, uncaughtTries: Int)?
    while true {
      if matchSymbol("}") {
        if let firstDefer, uncaughtTries > firstDefer.uncaughtTries {
          throw error(
            "a throwing call after 'defer' is not supported; handle its error with do/catch",
            at: firstDefer.token)
        }
        for block in deferred.reversed() {
          statements.replaceSubrange(
            block.start...,
            with: SwiftDefer.running(block.body, after: Array(statements[block.start...])))
        }
        return statements
      }
      if current.kind == .endOfFile {
        throw error("unterminated function body", at: current)
      }
      if case .docComment = current.kind {
        advance()
        continue
      }
      if matchSymbol(";") { continue }
      if isKeyword("defer") {
        let token = advance()
        if firstDefer == nil { firstDefer = (token, uncaughtTries) }
        deferred.append((statements.count, try parseBlock()))
        continue
      }
      statements.append(try parseStatement())
    }
  }

  private mutating func parseStatement() throws -> SwiftSourceStatement {
    guard case .identifier(let keyword) = current.kind else {
      throw error("unsupported statement \(current.kind.description)", at: current)
    }
    if case .symbol(":") = peek(1).kind, case .identifier(let innerKeyword) = peek(2).kind,
      innerKeyword == "for" || innerKeyword == "while" || innerKeyword == "repeat"
    {
      let labelToken = advance()
      advance()
      let statement = try parseStatement()
      return .labeledStatement(
        label: keyword, statement: statement, line: labelToken.line, column: labelToken.column)
    }
    switch keyword {
    case "let":
      return try parseLocalBinding()
    case "var":
      return try parseLocalBinding()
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
    case "switch":
      return try parseSwitch()
    case "for":
      return try parseForStatement()
    case "while":
      let token = advance()
      let condition = try parseConditionExpression()
      return .whileLoop(
        condition: condition, body: try parseBlock(), line: token.line, column: token.column)
    case "throw":
      let token = advance()
      let value = try parseExpression()
      return .throwStatement(value, line: token.line, column: token.column)
    case "do":
      let token = advance()
      let outerTries = uncaughtTries
      let tryBody = try parseBlock()
      uncaughtTries = outerTries
      guard isKeyword("catch") else {
        throw error("do must be followed by catch", at: current)
      }
      advance()
      if case .identifier = current.kind {
        advance()
      }
      let catchBody = try parseBlock()
      return .tryCatch(
        tryBody: tryBody, catchBody: catchBody, line: token.line, column: token.column)
    case "try":
      advance()
      uncaughtTries += 1
      if matchSymbol("!") { return try parseStatement() }
      if matchSymbol("?") {
        throw error(
          "try? is not supported; handle the error with do/catch instead", at: current)
      }
      return try parseStatement()
    case "break":
      let token = advance()
      var label: String?
      if case .identifier(let name) = current.kind, !Self.keywords.contains(name) {
        label = name
        advance()
      }
      return .breakStatement(label: label, line: token.line, column: token.column)
    case "continue":
      let token = advance()
      var label: String?
      if case .identifier(let name) = current.kind, !Self.keywords.contains(name) {
        label = name
        advance()
      }
      return .continueStatement(label: label, line: token.line, column: token.column)
    case "repeat":
      let token = advance()
      let body = try parseBlock()
      guard isKeyword("while") else {
        throw error("repeat must be followed by while", at: current)
      }
      advance()
      let condition = try parseConditionExpression()
      return .repeatWhile(
        condition: condition, body: body, line: token.line, column: token.column)
    case "defer":
      throw error("'\(keyword)' statements are not supported", at: current)
    case "async":
      let token = advance()
      if isKeyword("let") {
        advance()
        let (name, _) = try expectIdentifier("async let name")
        var declaredType: SwiftSourceType?
        if matchSymbol(":") {
          declaredType = try parseTypeAnnotation("async let type")
        }
        try expectSymbol("=")
        let value = try parseExpression()
        return .asyncLet(
          name: name, declaredType: declaredType, value: value, line: token.line,
          column: token.column)
      }
      throw error("unsupported statement starting with 'async'", at: token)
    case "await":
      let token = advance()
      if case .identifier(let name) = current.kind,
        name == "withTaskGroup" || name == "withThrowingTaskGroup"
      {
        throw error(
          "withTaskGroup is not supported; call the async functions directly", at: current)
      }
      let inner = try parseExpression()
      return .bind(
        name: "_", declaredType: nil, value: .awaitExpression(inner), line: token.line,
        column: token.column)
    default:
      if keyword == "Task", case .symbol("{") = peek(1).kind {
        let token = advance()
        try expectSymbol("{")
        var body: [SwiftSourceStatement] = []
        while !matchSymbol("}") {
          if current.kind == .endOfFile {
            throw error("unterminated Task closure", at: current)
          }
          body.append(try parseStatement())
          _ = matchSymbol(";")
        }
        guard body.count == 1, case .bind(_, _, let value, _, _) = body[0],
          case .awaitExpression(let inner) = value
        else {
          throw error("Task closures support one awaited call", at: token)
        }
        return .asyncLet(
          name: "", declaredType: nil, value: inner, line: token.line, column: token.column)
      }
      if case .symbol("[") = peek(1).kind {
        let nameToken = advance()
        try expectSymbol("[")
        let index = try parseExpression()
        var subscriptDefault: SwiftSourceExpr?
        if matchSymbol(",") {
          if isKeyword("default") { advance() }
          try expectSymbol(":")
          subscriptDefault = try parseExpression()
        }
        try expectSymbol("]")
        var memberPath: [String] = []
        while matchSymbol(".") {
          let (field, _) = try expectIdentifier("member name")
          memberPath.append(field)
        }
        guard case .symbol(let operation) = current.kind,
          Self.assignmentOperators.contains(operation)
        else {
          throw error("expected an assignment after subscript", at: current)
        }
        _ = advance()
        let value = try parseExpression()
        if let subscriptDefault, memberPath.isEmpty {
          let existing = SwiftSourceExpr.subscriptAccess(.variable(keyword), index)
          let present = SwiftSourceExpr.binary("!=", existing, .nilLiteral)
          let thenStatement = SwiftSourceStatement.assignSubscript(
            base: keyword, index: index, operator: operation, value: value,
            line: nameToken.line, column: nameToken.column)
          let elseValue: SwiftSourceExpr
          if operation == "=" {
            elseValue = value
          } else {
            elseValue = .binary(String(operation.dropLast()), subscriptDefault, value)
          }
          let elseStatement = SwiftSourceStatement.assignSubscript(
            base: keyword, index: index, operator: "=", value: elseValue,
            line: nameToken.line, column: nameToken.column)
          return .block([
            .branch(
              condition: present, then: [thenStatement], otherwise: [elseStatement],
              line: nameToken.line, column: nameToken.column)
          ])
        }
        guard !memberPath.isEmpty else {
          return .assignSubscript(
            base: keyword, index: index, operator: operation, value: value, line: nameToken.line,
            column: nameToken.column)
        }
        let element = SwiftSourceExpr.subscriptAccess(.variable(keyword), index)
        var previous = element
        for field in memberPath { previous = .member(previous, field) }
        let newValue: SwiftSourceExpr
        if operation == "=" {
          newValue = value
        } else {
          newValue = .binary(String(operation.dropLast()), previous, value)
        }
        return .assignSubscript(
          base: keyword, index: index, operator: "=",
          value: .update(element, memberPath, newValue), line: nameToken.line,
          column: nameToken.column)
      }
      var path: [String] = []
      var offset = 1
      while case .symbol(".") = peek(offset).kind {
        if case .identifier(let field) = peek(offset + 1).kind {
          path.append(field)
          offset += 2
        } else if case .integer(let index) = peek(offset + 1).kind {
          path.append(index.text)
          offset += 2
        } else {
          break
        }
        if case .symbol("!") = peek(offset).kind { offset += 1 }
      }
      if !path.isEmpty, case .symbol("[") = peek(offset).kind {
        let nameToken = advance()
        for _ in 1..<offset { advance() }
        try expectSymbol("[")
        let index = try parseExpression()
        try expectSymbol("]")
        guard case .symbol(let operation) = current.kind,
          Self.assignmentOperators.contains(operation)
        else {
          throw error("expected an assignment after subscript", at: current)
        }
        _ = advance()
        let value = try parseExpression()
        return .fieldSubscriptStatement(
          base: keyword, path: path, index: index, operator: operation, value: value,
          line: nameToken.line, column: nameToken.column)
      }
      if case .symbol(let operation) = peek(offset).kind,
        Self.assignmentOperators.contains(operation)
      {
        let nameToken = advance()
        for _ in 1..<offset { advance() }
        _ = advance()
        let value = try parseExpression()
        if path.isEmpty {
          return .assign(
            name: keyword, operator: operation, value: value, line: nameToken.line,
            column: nameToken.column)
        }
        return .assignPath(
          base: keyword, path: path, operator: operation, value: value, line: nameToken.line,
          column: nameToken.column)
      }
      if path.count == 1, path[0] == "forEach", case .symbol("{") = peek(offset).kind {
        let nameToken = advance()
        for _ in 0..<(path.count * 2) { advance() }
        let (parameters, body) = try parseForEachClosure()
        return .forEachCollection(
          base: keyword, parameters: parameters, body: body, line: nameToken.line,
          column: nameToken.column)
      }
      if path.count == 1, path[0] == "addTask", case .symbol("{") = peek(offset).kind {
        throw error("task groups are not supported", at: current)
      }
      if path.count == 1, path[0] == "removeAll", case .symbol("{") = peek(offset).kind {
        let nameToken = advance()
        for _ in 0..<(path.count * 2) { advance() }
        let closure = try parseClosure()
        return .methodStatement(
          base: keyword, method: "removeAll",
          arguments: [SwiftSourceCallArgument(label: nil, value: closure)],
          line: nameToken.line, column: nameToken.column)
      }
      if path.count >= 1, case .symbol("(") = peek(offset).kind {
        let nameToken = advance()
        for _ in 0..<(path.count * 2) { advance() }
        let arguments = try parseCallArguments()
        if path.count == 1 {
          return .methodStatement(
            base: keyword, method: path[0], arguments: arguments, line: nameToken.line,
            column: nameToken.column)
        }
        return .fieldMethodStatement(
          base: keyword, path: Array(path.dropLast()), method: path[path.count - 1],
          arguments: arguments, line: nameToken.line, column: nameToken.column)
      }
      if case .symbol("<") = peek(1).kind {
        let saved = index
        let nameToken = advance()
        do {
          let genericArguments = try parseGenericArgumentTypes()
          if case .symbol("(") = current.kind {
            let arguments = try parseCallArguments()
            return .call(
              genericTypeName(keyword, genericArguments), arguments, line: nameToken.line,
              column: nameToken.column)
          }
        } catch {
        }
        index = saved
      }
      if case .symbol("(") = peek(1).kind {
        let nameToken = advance()
        let arguments = try parseCallArguments()
        return .call(keyword, arguments, line: nameToken.line, column: nameToken.column)
      }
      throw error("unsupported statement starting with '\(keyword)'", at: current)
    }
  }

  private mutating func parseForStatement() throws -> SwiftSourceStatement {
    let keyword = advance()
    if isKeyword("await") {
      throw error("for await is not supported; await the call directly", at: current)
    }
    let savedTrailingClosures = suppressTrailingClosures
    let savedRangeOperators = suppressRangeOperators
    func whereCondition() throws -> SwiftSourceExpr? {
      guard isKeyword("where") else { return nil }
      advance()
      return try parseExpression()
    }
    func loopBody(_ condition: SwiftSourceExpr?) throws -> [SwiftSourceStatement] {
      suppressTrailingClosures = savedTrailingClosures
      suppressRangeOperators = savedRangeOperators
      let body = try parseBlock()
      if let condition {
        return [
          .branch(
            condition: condition, then: body, otherwise: [], line: keyword.line,
            column: keyword.column)
        ]
      }
      return body
    }
    if matchSymbol("(") {
      var names: [String] = []
      while true {
        let (name, _) = try expectIdentifier("loop variable")
        names.append(name)
        if matchSymbol(",") { continue }
        try expectSymbol(")")
        break
      }
      guard isKeyword("in") else {
        throw error("for loop must use 'in'", at: current)
      }
      advance()
      suppressTrailingClosures = true
      suppressRangeOperators = true
      let collection = try parseExpression()
      suppressRangeOperators = savedRangeOperators
      let condition = try whereCondition()
      return .tupleForEachLoop(
        names: names, collection: collection, body: try loopBody(condition),
        line: keyword.line, column: keyword.column)
    }
    let (variable, _) = try expectIdentifier("loop variable")
    guard isKeyword("in") else {
      throw error("for loop must use 'in'", at: current)
    }
    advance()
    suppressTrailingClosures = true
    suppressRangeOperators = true
    let lower = try parseExpression()
    suppressRangeOperators = savedRangeOperators
    if matchSymbol("...") {
      let upper = try parseExpression()
      let condition = try whereCondition()
      return .forLoop(
        variable: variable, lower: lower, upper: upper, inclusive: true,
        body: try loopBody(condition), line: keyword.line, column: keyword.column)
    }
    if matchSymbol("..<") {
      let upper = try parseExpression()
      let condition = try whereCondition()
      return .forLoop(
        variable: variable, lower: lower, upper: upper, inclusive: false,
        body: try loopBody(condition), line: keyword.line, column: keyword.column)
    }
    let condition = try whereCondition()
    return .forEachLoop(
      variable: variable, collection: lower, body: try loopBody(condition), line: keyword.line,
      column: keyword.column)
  }

  private mutating func parseLocalBinding() throws -> SwiftSourceStatement {
    advance()
    var bindings: [SwiftSourceStatement] = []
    while true {
      let (name, nameToken) = try expectIdentifier("local binding name")
      var declaredType: SwiftSourceType?
      if matchSymbol(":") {
        declaredType = try parseTypeAnnotation("local binding type")
      }
      try expectSymbol("=")
      let value = try parseExpression()
      if isSlice(value) { sliceNames.insert(name) } else { sliceNames.remove(name) }
      bindings.append(
        .bind(
          name: name, declaredType: declaredType, value: value, line: nameToken.line,
          column: nameToken.column))
      if !matchSymbol(",") { break }
    }
    if bindings.count == 1 { return bindings[0] }
    return .block(bindings)
  }

  private mutating func parseConditionValueExpression() throws -> SwiftSourceExpr {
    let saved = suppressTrailingClosures
    suppressTrailingClosures = true
    defer { suppressTrailingClosures = saved }
    return try parseExpression()
  }

  private mutating func parseConditionExpression() throws -> SwiftSourceExpr {
    let first = try parseConditionValueExpression()
    return try parseAdditionalConditions() ?? first
  }

  private mutating func parseIf() throws -> SwiftSourceStatement {
    let keyword = advance()
    if isKeyword("case") {
      advance()
      let pattern = try parseCasePattern()
      try expectSymbol("=")
      let value = try parseConditionValueExpression()
      let condition = try parseAdditionalConditions()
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
      if let condition {
        return .caseBranch(
          pattern: pattern, value: value,
          then: [
            .branch(
              condition: condition, then: thenBlock, otherwise: otherwise,
              line: keyword.line, column: keyword.column)
          ],
          otherwise: otherwise, line: keyword.line, column: keyword.column)
      }
      return .caseBranch(
        pattern: pattern, value: value, then: thenBlock, otherwise: otherwise,
        line: keyword.line, column: keyword.column)
    }
    if isKeyword("let") || isKeyword("var") {
      advance()
      let (name, _) = try expectIdentifier("optional binding name")
      try expectSymbol("=")
      let value = try parseConditionExpression()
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
      return .optionalBranch(
        name: name, value: value, then: thenBlock, otherwise: otherwise, line: keyword.line,
        column: keyword.column)
    }
    let condition = try parseConditionExpression()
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
    if isKeyword("case") {
      advance()
      let pattern = try parseCasePattern()
      try expectSymbol("=")
      let value = try parseConditionValueExpression()
      let fallback = try parseGuardReturn()
      guard fallback == nil else {
        throw error("guard case cannot return a value yet", at: keyword)
      }
      return .guardCase(
        pattern: pattern, value: value, line: keyword.line, column: keyword.column)
    }
    if isKeyword("let") {
      advance()
      let (name, _) = try expectIdentifier("optional binding name")
      try expectSymbol("=")
      let value = try parseExpression()
      _ = try parseGuardReturn()
      return .guardOptionalBind(
        name: name, value: value, line: keyword.line, column: keyword.column)
    }
    let condition = try parseConditionExpression()
    if isKeyword("else") {
      let saved = index
      advance()
      if matchSymbol("{"), isKeyword("throw") {
        let thrown = try parseStatement()
        _ = matchSymbol(";")
        try expectSymbol("}")
        return .branch(
          condition: .not(condition), then: [thrown], otherwise: [], line: keyword.line,
          column: keyword.column)
      }
      index = saved
    }
    let fallback = try parseGuardReturn()
    if let fallback {
      return .branch(
        condition: .not(condition),
        then: [.returnExpression(fallback, line: keyword.line, column: keyword.column)],
        otherwise: [], line: keyword.line, column: keyword.column)
    }
    return .guardCondition(condition, line: keyword.line, column: keyword.column)
  }

  private mutating func parseAdditionalConditions() throws -> SwiftSourceExpr? {
    var condition: SwiftSourceExpr?
    while matchSymbol(",") {
      let next = try parseExpression()
      if let previous = condition {
        condition = .binary("&&", previous, next)
      } else {
        condition = next
      }
    }
    return condition
  }

  private mutating func parseGuardReturn() throws -> SwiftSourceExpr? {
    guard isKeyword("else") else {
      throw error("guard must be followed by else", at: current)
    }
    advance()
    try expectSymbol("{")
    guard isKeyword("return") else {
      throw error("guard body must contain only 'return'", at: current)
    }
    advance()
    if case .symbol("}") = current.kind {
      try expectSymbol("}")
      return nil
    }
    if case .symbol(";") = current.kind {
      advance()
      try expectSymbol("}")
      return nil
    }
    let value = try parseExpression()
    _ = matchSymbol(";")
    try expectSymbol("}")
    return value
  }

  private mutating func parseSwitch() throws -> SwiftSourceStatement {
    let keyword = advance()
    let value = try parseConditionExpression()
    try expectSymbol("{")
    var cases: [SwiftSourceSwitchCase] = []
    while !matchSymbol("}") {
      if isKeyword("case") {
        advance()
        var patterns: [SwiftSourceCasePattern] = []
        while true {
          patterns.append(try parseCasePattern())
          if matchSymbol(",") { continue }
          try expectSymbol(":")
          break
        }
        cases.append(SwiftSourceSwitchCase(patterns: patterns, body: try parseSwitchBody()))
      } else if isKeyword("default") {
        advance()
        try expectSymbol(":")
        cases.append(SwiftSourceSwitchCase(patterns: [], body: try parseSwitchBody()))
      } else {
        throw error("expected 'case' or 'default' in switch", at: current)
      }
    }
    return .switchStatement(
      value: value, cases: cases, line: keyword.line, column: keyword.column)
  }

  private mutating func parseCasePattern() throws -> SwiftSourceCasePattern {
    var outerBinding = false
    if isKeyword("let") || isKeyword("var") {
      outerBinding = true
      advance()
    }
    let caseName: String
    if matchSymbol(".") {
      caseName = try expectIdentifier("enum case").0
    } else {
      guard case .identifier = current.kind else {
        throw error(
          "switch over non-enum values is not supported; use if/else comparisons",
          at: current)
      }
      let first = try expectIdentifier("enum case").0
      if matchSymbol(".") {
        caseName = try expectIdentifier("enum case").0
      } else {
        caseName = first
      }
    }
    var bindings: [String?] = []
    if matchSymbol("(") {
      if !matchSymbol(")") {
        while true {
          var elementBinding = outerBinding
          if isKeyword("let") || isKeyword("var") {
            elementBinding = true
            advance()
          }
          if case .identifier("_") = current.kind {
            advance()
            bindings.append(nil)
          } else {
            let (name, token) = try expectIdentifier("pattern binding")
            guard elementBinding else {
              throw error("associated value pattern requires let", at: token)
            }
            bindings.append(name)
          }
          if matchSymbol(",") { continue }
          try expectSymbol(")")
          break
        }
      }
    }
    return SwiftSourceCasePattern(caseName: caseName, bindings: bindings)
  }

  private mutating func parseSwitchBody() throws -> [SwiftSourceStatement] {
    var statements: [SwiftSourceStatement] = []
    while true {
      if case .symbol("}") = current.kind { return statements }
      if isKeyword("case") || isKeyword("default") { return statements }
      if current.kind == .endOfFile {
        throw error("unterminated switch statement", at: current)
      }
      if matchSymbol(";") { continue }
      statements.append(try parseStatement())
    }
  }

  private mutating func consumePendingTags() throws -> (
    tag: SwiftSourceTag?, bounds: [SwiftSourceTag]
  ) {
    let tags = pendingTags
    pendingTags.removeAll()
    var primaryTags: [SwiftSourceTag] = []
    var bounds: [SwiftSourceTag] = []
    for tag in tags {
      if SwiftSourceTags.boundTags.contains(tag.name) {
        _ = try SwiftSourceTags.parseBound(tag)
        bounds.append(tag)
      } else {
        primaryTags.append(tag)
      }
    }
    guard primaryTags.count <= 1 else {
      throw SwiftSourceError(
        "duplicate @\(primaryTags[1].name) doc tag", line: primaryTags[1].line,
        column: primaryTags[1].column)
    }
    return (primaryTags.first, bounds)
  }

  // MARK: Expressions

  mutating func parseExpression() throws -> SwiftSourceExpr {
    try parseTernary()
  }

  private mutating func parseTernary() throws -> SwiftSourceExpr {
    let condition = try parseBinary(0)
    let question = current
    if matchSymbol("?") {
      if case .symbol(".") = current.kind, current.line == question.line,
        current.column == question.column + 1
      {
        throw error(
          "optional chaining is not supported; check for nil before reading the member",
          at: current)
      }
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
    ["===", "!==", "==", "!=", "<", "<=", ">", ">="],
    ["??"],
    ["...", "..<"],
    ["+", "-", "&+", "&-", "|", "^"],
    ["*", "/", "%", "&*", "&"],
    ["<<", ">>"],
  ]

  private mutating func parseBinary(_ level: Int) throws -> SwiftSourceExpr {
    if level == Self.binaryLevels.count {
      return try parseUnary()
    }
    var left = try parseBinary(level + 1)
    while case .symbol(let operation) = current.kind,
      Self.binaryLevels[level].contains(operation)
    {
      if suppressRangeOperators && (operation == "..." || operation == "..<") { break }
      advance()
      let right = try parseBinary(operation == "??" ? level : level + 1)
      left = .binary(operation, left, right)
    }
    return left
  }

  private mutating func parseUnary() throws -> SwiftSourceExpr {
    if isKeyword("await") {
      advance()
      return .awaitExpression(try parseUnary())
    }
    if isKeyword("try") {
      advance()
      uncaughtTries += 1
      return try parseUnary()
    }
    if matchSymbol("!") {
      return .not(try parseUnary())
    }
    if matchSymbol("~") {
      return .binary("~", try parseUnary(), .integer(0))
    }
    if matchSymbol("-") {
      let operand = try parseUnary()
      if case .integer(let value) = operand {
        return .integer(SwiftSourceInteger.negated(value))
      }
      if case .negate(let inner) = operand {
        return inner
      }
      return .negate(operand)
    }
    if matchSymbol("+") {
      return try parseUnary()
    }
    if matchSymbol("&") {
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

  private mutating func parseClosure() throws -> SwiftSourceExpr {
    try expectSymbol("{")
    var parameters: [String] = []
    var scan = index
    var depth = 0
    var foundIn = false
    while scan < tokens.count {
      let kind = tokens[scan].kind
      if case .symbol("{") = kind { depth += 1 }
      if case .symbol("}") = kind {
        if depth == 0 { break }
        depth -= 1
      }
      if depth == 0, case .identifier("in") = kind {
        foundIn = true
        break
      }
      if case .symbol(";") = kind { break }
      scan += 1
    }
    if foundIn {
      var afterColon = false
      while !isKeyword("in") {
        if case .identifier(let name) = current.kind {
          if !afterColon, !Self.keywords.contains(name) { parameters.append(name) }
        } else if case .symbol(":") = current.kind {
          afterColon = true
        } else if case .symbol(",") = current.kind {
          afterColon = false
        } else if case .symbol(")") = current.kind {
          afterColon = false
        }
        advance()
      }
      advance()
    }
    let body = try parseExpression()
    if case .symbol(let operation) = current.kind,
      Self.assignmentOperators.contains(operation)
    {
      throw error(
        "closures cannot assign values; move the assignment into an action function",
        at: current)
    }
    try expectSymbol("}")
    return .closure(parameters: parameters, body: body)
  }

  private mutating func parseForEachClosure() throws -> ([String], [SwiftSourceStatement]) {
    try expectSymbol("{")
    var parameters: [String] = []
    var scan = index
    var depth = 0
    var foundIn = false
    while scan < tokens.count {
      let kind = tokens[scan].kind
      if case .symbol("{") = kind { depth += 1 }
      if case .symbol("}") = kind {
        if depth == 0 { break }
        depth -= 1
      }
      if depth == 0, case .identifier("in") = kind {
        foundIn = true
        break
      }
      if case .symbol(";") = kind { break }
      scan += 1
    }
    if foundIn {
      var afterColon = false
      while !isKeyword("in") {
        if case .identifier(let name) = current.kind {
          if !afterColon, !Self.keywords.contains(name) { parameters.append(name) }
        } else if case .symbol(":") = current.kind {
          afterColon = true
        } else if case .symbol(",") = current.kind {
          afterColon = false
        } else if case .symbol(")") = current.kind {
          afterColon = false
        }
        advance()
      }
      advance()
    }
    var body: [SwiftSourceStatement] = []
    while true {
      if matchSymbol("}") { return (parameters, body) }
      if current.kind == .endOfFile {
        throw error("unterminated forEach closure", at: current)
      }
      if matchSymbol(";") { continue }
      body.append(try parseStatement())
    }
  }

  @_optimize(none)
  private mutating func parsePrimary() throws -> SwiftSourceExpr {
    let token = current
    var expression: SwiftSourceExpr
    switch token.kind {
    case .integer(let value):
      advance()
      expression = .integer(value)
    case .string(let value):
      advance()
      expression = .string(value)
    case .stringInterpolationStart(let prefix):
      advance()
      var parts: [SwiftSourceExpr] = []
      if !prefix.isEmpty { parts.append(.string(prefix)) }
      var finished = false
      while !finished {
        parts.append(.stringValue(try parseExpression()))
        switch current.kind {
        case .stringInterpolationMiddle(let middle):
          advance()
          if !middle.isEmpty { parts.append(.string(middle)) }
        case .stringInterpolationEnd(let suffix):
          advance()
          if !suffix.isEmpty { parts.append(.string(suffix)) }
          finished = true
        default:
          throw error("unterminated string interpolation", at: current)
        }
      }
      expression = parts.dropFirst().reduce(parts[0]) { .stringConcat($0, $1) }
    case .identifier(let name):
      if name == "true" {
        advance()
        expression = .boolean(true)
      } else if name == "false" {
        advance()
        expression = .boolean(false)
      } else if name == "nil" {
        advance()
        expression = .nilLiteral
      } else if name == "Set" || name == "Array", case .symbol("(") = peek(1).kind {
        advance()
        let arguments = try parseCallArguments()
        expression = .call(name, arguments)
      } else {
        if (Self.keywords.contains(name) && name != "self")
          || [
            "Int", "Int8", "Int16", "Int32", "Int64",
            "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
            "Bool", "String", "Set", "Optional", "Array", "Dictionary",
          ].contains(name)
        {
          throw error("unexpected keyword '\(name)' in expression", at: token)
        }
        advance()
        var callName = name
        if case .symbol("<") = current.kind {
          let saved = index
          do {
            let genericArguments = try parseGenericArgumentTypes()
            if case .symbol("(") = current.kind {
              callName = genericTypeName(name, genericArguments)
            } else {
              index = saved
            }
          } catch {
            index = saved
          }
        }
        if case .symbol("(") = current.kind {
          var arguments = try parseCallArguments()
          if !suppressTrailingClosures, case .symbol("{") = current.kind {
            let closure = try parseClosure()
            arguments.append(SwiftSourceCallArgument(label: nil, value: closure))
          }
          expression = .call(callName, arguments)
        } else {
          expression = .variable(name)
        }
      }
    case .symbol("."):
      advance()
      let (caseName, _) = try expectIdentifier("enum case")
      if case .symbol("(") = current.kind {
        let arguments = try parseCallArguments()
        expression = .enumCaseValue(nil, caseName, arguments)
      } else {
        expression = .enumCase(nil, caseName)
      }
    case .symbol("["):
      advance()
      if matchSymbol(":") {
        try expectSymbol("]")
        expression = .dictionaryLiteral([])
      } else if matchSymbol("]") {
        expression = .collectionLiteral([])
      } else {
        let first = try parseTernary()
        if matchSymbol(":") {
          let firstValue = try parseTernary()
          var entries = [SwiftSourceDictionaryEntry(key: first, value: firstValue)]
          var closed = false
          while matchSymbol(",") {
            if matchSymbol("]") {
              closed = true
              break
            }
            let key = try parseTernary()
            try expectSymbol(":")
            let value = try parseTernary()
            entries.append(SwiftSourceDictionaryEntry(key: key, value: value))
          }
          if !closed { try expectSymbol("]") }
          expression = .dictionaryLiteral(entries)
        } else if matchSymbol(",") {
          var elements = [first]
          var closed = false
          while true {
            if matchSymbol("]") {
              closed = true
              break
            }
            elements.append(try parseTernary())
            if matchSymbol(",") { continue }
            break
          }
          if !closed { try expectSymbol("]") }
          expression = .collectionLiteral(elements)
        } else {
          try expectSymbol("]")
          expression = .collectionLiteral([first])
        }
      }
    case .symbol("{"):
      expression = try parseClosure()
    case .symbol("("):
      advance()
      if case .identifier(_) = current.kind, case .symbol(":") = peek(1).kind {
        var fields: [SwiftSourceRecordField] = []
        while true {
          let (label, _) = try expectIdentifier("tuple label")
          try expectSymbol(":")
          let value = try parseTernary()
          fields.append(SwiftSourceRecordField(name: label, value: value))
          if matchSymbol(",") { continue }
          try expectSymbol(")")
          break
        }
        expression = .record(fields)
      } else {
        let first = try parseTernary()
        if matchSymbol(",") {
          var elements = [first]
          while true {
            elements.append(try parseTernary())
            if matchSymbol(",") { continue }
            try expectSymbol(")")
            break
          }
          expression = .tuple(elements)
        } else {
          try expectSymbol(")")
          expression = first
        }
      }
    default:
      throw error("expected an expression, found \(token.kind.description)", at: token)
    }
    while true {
      if matchSymbol(".") {
        let field: String
        if case .identifier(let name) = current.kind {
          field = name
          advance()
        } else if case .integer(let value) = current.kind {
          field = value.text
          advance()
        } else {
          throw error("expected member name after '.'", at: current)
        }
        if case .symbol("(") = current.kind {
          var arguments = try parseCallArguments()
          if case .variable(let typeName) = expression,
            declaredTypeNames.contains(typeName)
          {
            expression = .call("\(typeName).\(field)", arguments)
          } else {
            if isSlice(expression), sliceIndexMembers.contains(field) { throw makeSliceError() }
            if !suppressTrailingClosures,
              field == "reduce" || field == "sorted" || field == "min" || field == "max",
              case .symbol("{") = current.kind
            {
              let closure = try parseClosure()
              arguments.append(SwiftSourceCallArgument(label: nil, value: closure))
            }
            expression = .methodCall(expression, field, arguments)
          }
          continue
        }
        let closureMethods: Set<String> = [
          "map", "mapValues", "flatMap", "filter", "reduce", "contains", "allSatisfy", "first",
          "sorted", "firstIndex", "count", "min", "max",
        ]
        if !suppressTrailingClosures, closureMethods.contains(field),
          case .symbol("{") = current.kind
        {
          let closure = try parseClosure()
          expression = .methodCall(
            expression, field, [SwiftSourceCallArgument(label: nil, value: closure)])
        } else if case .symbol("(") = current.kind {
          var arguments = try parseCallArguments()
          if !suppressTrailingClosures,
            field == "reduce" || field == "sorted" || field == "min" || field == "max",
            case .symbol("{") = current.kind
          {
            let closure = try parseClosure()
            arguments.append(SwiftSourceCallArgument(label: nil, value: closure))
          }
          expression = .methodCall(expression, field, arguments)
        } else {
          if isSlice(expression), sliceIndexMembers.contains(field) { throw makeSliceError() }
          expression = .member(expression, field)
        }
      } else if case .symbol("?") = current.kind,
        case .symbol(".") = peek(1).kind, peek(1).line == current.line,
        peek(1).column == current.column + 1
      {
        advance()
        continue
      } else if matchSymbol("[") {
        let index = try parseTernary()
        if matchSymbol(",") {
          if isKeyword("default") { advance() }
          try expectSymbol(":")
          let fallback = try parseTernary()
          try expectSymbol("]")
          let lookup = SwiftSourceExpr.subscriptAccess(expression, index)
          expression = .choose(
            .binary("!=", lookup, .nilLiteral), .forceUnwrap(lookup), fallback)
        } else {
          try expectSymbol("]")
          if isSlice(expression), !isRange(index) { throw makeSliceError() }
          expression = .subscriptAccess(expression, index)
        }
      } else if matchSymbol("!") {
        expression = .forceUnwrap(expression)
      } else {
        break
      }
    }
    return expression
  }
}
