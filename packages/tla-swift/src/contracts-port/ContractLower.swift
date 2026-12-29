/// tla-ts src/contracts/lower.ts
import Foundation

enum ContractMoment: String {
  case current
  case next
}

struct ContractTermMapping {
  let variable: String
  let domain: String
  let body: String
}

struct ContractTerm {
  var text: String
  var precedence: Int
  var `operator`: String?
  var isSimple: Bool?
  var conditional: ContractConditional?
  var alias: String?
  var stale: String?
  var constant: ContractConstant?
  var isFresh: Bool?
  var negated: ContractValue?
  var fields: OrderedMap<String, ContractTerm>?
  var parts: OrderedMap<String, ContractTerm>?
  var elements: [ContractTerm]?
  var apply: (([ContractTerm]) throws -> ContractTerm)?
  var moment: ContractMoment?
  var reads: ContractMoment?
  var isStale: Bool?
  var mapping: ContractTermMapping?

  init(
    text: String,
    precedence: Int,
    `operator`: String? = nil,
    isSimple: Bool? = nil,
    conditional: ContractConditional? = nil,
    alias: String? = nil,
    stale: String? = nil,
    constant: ContractConstant? = nil,
    isFresh: Bool? = nil,
    negated: ContractValue? = nil,
    fields: OrderedMap<String, ContractTerm>? = nil,
    parts: OrderedMap<String, ContractTerm>? = nil,
    elements: [ContractTerm]? = nil,
    apply: (([ContractTerm]) throws -> ContractTerm)? = nil,
    moment: ContractMoment? = nil,
    reads: ContractMoment? = nil,
    isStale: Bool? = nil,
    mapping: ContractTermMapping? = nil
  ) {
    self.text = text
    self.precedence = precedence
    self.operator = `operator`
    self.isSimple = isSimple
    self.conditional = conditional
    self.alias = alias
    self.stale = stale
    self.constant = constant
    self.isFresh = isFresh
    self.negated = negated
    self.fields = fields
    self.parts = parts
    self.elements = elements
    self.apply = apply
    self.moment = moment
    self.reads = reads
    self.isStale = isStale
    self.mapping = mapping
  }

  init(
    value: ContractValue,
    fields: OrderedMap<String, ContractTerm>? = nil,
    parts: OrderedMap<String, ContractTerm>? = nil,
    elements: [ContractTerm]? = nil,
    apply: (([ContractTerm]) throws -> ContractTerm)? = nil,
    moment: ContractMoment? = nil,
    reads: ContractMoment? = nil,
    isStale: Bool? = nil,
    mapping: ContractTermMapping? = nil
  ) {
    self.text = value.text
    self.precedence = value.precedence
    self.operator = value.operator
    self.isSimple = value.isSimple
    self.conditional = value.conditional
    self.alias = value.alias
    self.stale = value.stale
    self.constant = value.constant
    self.isFresh = value.isFresh
    self.negated = value.negated
    self.fields = fields
    self.parts = parts
    self.elements = elements
    self.apply = apply
    self.moment = moment
    self.reads = reads
    self.isStale = isStale
    self.mapping = mapping
  }

  var value: ContractValue {
    ContractValue(
      text: text,
      precedence: precedence,
      operator: `operator`,
      isSimple: isSimple,
      conditional: conditional,
      alias: alias,
      stale: stale,
      constant: constant,
      isFresh: isFresh,
      negated: negated)
  }

  func withValue(_ value: ContractValue) -> ContractTerm {
    var copy = self
    copy.text = value.text
    copy.precedence = value.precedence
    copy.operator = value.operator
    copy.isSimple = value.isSimple
    copy.conditional = value.conditional
    copy.alias = value.alias
    copy.stale = value.stale
    copy.constant = value.constant
    copy.isFresh = value.isFresh
    copy.negated = value.negated
    return copy
  }
}

typealias ContractTerms = OrderedMap<ObjectIdentifier, ContractTerm>

struct ContractInstance {
  let specFile: SpecFile
  let name: String
  let constants: OrderedMap<String, ContractTerm>
  let variables: OrderedMap<String, ContractTerm>
  let bound: [String]
}

final class ContractWriterHandle {
  let specFile: SpecFile
  let current: ContractTerm
  let next: ContractTerm
  let subscriptText: String
  let define: (ContractModuleDefinition) throws -> String
  let defineInstance: (ContractInstance) throws -> String
  let useReals: () -> Void

  init(
    specFile: SpecFile,
    current: ContractTerm,
    next: ContractTerm,
    subscriptText: String,
    define: @escaping (ContractModuleDefinition) throws -> String,
    defineInstance: @escaping (ContractInstance) throws -> String,
    useReals: @escaping () -> Void
  ) {
    self.specFile = specFile
    self.current = current
    self.next = next
    self.subscriptText = subscriptText
    self.define = define
    self.defineInstance = defineInstance
    self.useReals = useReals
  }
}

enum ContractScopeKind {
  case formula
  case code
}

struct ContractScopePrefix {
  let length: String
  let end: ContractTerm
}

struct ContractScope {
  var kind: ContractScopeKind
  var locals: ContractTerms
  var names: Names
  var moduleState: ContractTerm?
  var state: ContractTerms?
  var writer: ContractWriterHandle?
  var erasedGhosts: OrderedSet<String>?
  var prefix: ContractScopePrefix?
  var evaluated: OrderedMap<ObjectIdentifier, ContractTerm>?
  var onIndex: ((ContractTerm, any ContractNode) throws -> Void)?
}

struct ContractCallable {
  let names: [String]
  let apply: ([ContractTerm]) throws -> ContractTerm
  let parameters: [any ContractParameterDeclaration]
}

struct ContractEnteredBody {
  let result: any ContractSyntaxExpression
  let scope: ContractScope
  let lets: [ContractBinding]
}

struct ContractExpandedCall {
  let lambda: any ContractArrowFunction
  let result: any ContractSyntaxExpression
  let scope: ContractScope
  let lets: [ContractBinding]
}

struct ContractFoundDefinition {
  let definition: ContractModuleDefinition
  let specFile: SpecFile
}

let contractImpliesOperator = BinaryOperator(token: "=>", precedence: 1, associativity: .none)

let contractInfixOperators: [String: BinaryOperator] = [
  "union": UNION,
  "intersection": BinaryOperator(token: "\\cap", precedence: 8, associativity: .both),
  "difference": DIFFERENCE,
  "isIn": MEMBER,
  "isSubset": BinaryOperator(token: "\\subseteq", precedence: 5, associativity: .none),
  "range": RANGE,
]

let contractGuardedOperators: [String: String] = [
  "div": "\\div",
  "mod": "%",
  "divide": "/",
]

let contractPrefixOperators: [String: Int] = [
  "SUBSET": 8,
  "UNION": 8,
  "DOMAIN": PREFIX_DOMAIN,
]

let contractArithmeticOperators: [ContractSyntaxKind: BinaryOperator] = [
  .plusToken: PLUS,
  .minusToken: MINUS,
  .asteriskToken: TIMES,
]

let contractComparisonOperators: [ContractSyntaxKind: BinaryOperator] = [
  .lessThanToken: LESS,
  .lessThanEqualsToken: AT_MOST,
  .greaterThanToken: MORE,
  .greaterThanEqualsToken: AT_LEAST,
]

let contractStandardErrors: [String] = [
  "AggregateError",
  "Error",
  "EvalError",
  "RangeError",
  "ReferenceError",
  "SyntaxError",
  "TypeError",
  "URIError",
]

var contractOne: ContractTerm { ContractTerm(value: getNumber(1)) }

func getGuarded(
  _ token: String,
  _ left: ContractValue,
  _ right: ContractValue,
  _ precedence: Int
) -> ContractTerm {
  ContractTerm(
    text: "\(wrap(left, ATOM)) \(token) \(wrap(right, ATOM))",
    precedence: precedence)
}

func getPrefix(
  _ token: String,
  _ operand: ContractValue,
  _ precedence: Int
) -> ContractTerm {
  ContractTerm(
    text: "\(token) \(wrap(operand, ATOM))",
    precedence: precedence)
}

func getUnchanged(_ terms: [ContractTerm]) -> ContractTerm {
  let body = terms.count == 1 ? terms[0].text : getTuple(terms.map(\.value)).text
  return ContractTerm(text: "UNCHANGED \(body)", precedence: EQUAL.precedence)
}

private func isAsciiWordByteLocal(_ byte: UInt8) -> Bool {
  (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
    || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
    || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
    || byte == UInt8(ascii: "_")
}

private func isAsciiIdentStartByte(_ byte: UInt8) -> Bool {
  (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
    || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
    || byte == UInt8(ascii: "_")
}

private func isPrimedName(_ text: String) -> Bool {
  let bytes = Array(text.utf8)
  guard bytes.count >= 2, bytes[bytes.count - 1] == UInt8(ascii: "'") else { return false }
  return bytes[0..<(bytes.count - 1)].allSatisfy(isAsciiWordByteLocal)
}

private func matchPredecessor(_ text: String) -> String? {
  let bytes = Array(text.utf8)
  let suffix = Array(" - 1".utf8)
  guard bytes.count > suffix.count else { return nil }
  let prefixCount = bytes.count - suffix.count
  guard Array(bytes[prefixCount...]) == suffix else { return nil }
  guard isAsciiIdentStartByte(bytes[0]) else { return nil }
  guard bytes[1..<prefixCount].allSatisfy(isAsciiWordByteLocal) else { return nil }
  return String(decoding: bytes[0..<prefixCount], as: UTF8.self)
}

func formatSubscript(_ text: String) -> String {
  let bytes = Array(text.utf8)
  let isWord = !bytes.isEmpty && bytes.allSatisfy(isAsciiWordByteLocal)
  let isTuple = bytes.count >= 2 && bytes[0] == UInt8(ascii: "<") && bytes[1] == UInt8(ascii: "<")
  return (isWord || isTuple) ? text : "(\(text))"
}

func isPrimeOf(_ left: ContractTerm, _ right: ContractTerm) -> Bool {
  left.text == "\(right.text)'"
}

func getPlainEqual(_ left: ContractTerm, _ right: ContractTerm) -> ContractTerm {
  if left.text == right.text { return ContractTerm(value: TRUE) }
  if let leftConstant = left.constant, let rightConstant = right.constant {
    return ContractTerm(value: leftConstant == rightConstant ? TRUE : FALSE)
  }
  if isPrimeOf(left, right) { return getUnchanged([right]) }
  if isPrimeOf(right, left) { return getUnchanged([left]) }
  // TLC reads an assignment to the next state only from the left side.
  if isPrimedName(right.text) && !isPrimedName(left.text) {
    return getPlainEqual(right, left)
  }
  return ContractTerm(value: getBinary(EQUAL, left.value, right.value))
}

private func getParts(_ term: ContractTerm) -> OrderedMap<String, ContractTerm>? {
  if let fields = term.fields { return fields }
  guard let elements = term.elements else { return nil }
  let map = OrderedMap<String, ContractTerm>()
  for (index, element) in elements.enumerated() {
    map.set(String(index), element)
  }
  return map
}

func getEqual(_ left: ContractTerm, _ right: ContractTerm) -> ContractTerm {
  guard let leftParts = getParts(left), let rightParts = getParts(right), leftParts.size > 0 else {
    return getPlainEqual(left, right)
  }
  var pairs: [(left: ContractTerm, right: ContractTerm)] = []
  for entry in leftParts.entries {
    if let other = rightParts.get(entry.key) {
      pairs.append((entry.value, other))
    }
  }
  if pairs.count < max(leftParts.size, rightParts.size) {
    return ContractTerm(value: FALSE)
  }
  var kept: [ContractTerm] = []
  var changed = ContractTerm(value: TRUE)
  for pair in pairs {
    if isPrimeOf(pair.left, pair.right) {
      kept.append(pair.right)
    } else {
      changed = ContractTerm(value: getAnd(changed.value, getEqual(pair.left, pair.right).value))
    }
  }
  return kept.isEmpty
    ? changed : ContractTerm(value: getAnd(changed.value, getUnchanged(kept).value))
}

func getImplication(_ premise: ContractValue, _ conclusion: ContractValue) -> ContractValue {
  if premise.constant == .bool(true) || conclusion.constant == .bool(true) {
    return conclusion
  }
  if premise.constant == .bool(false) { return TRUE }
  return getBinary(contractImpliesOperator, premise, conclusion)
}

func getPlainBinary(
  _ `operator`: BinaryOperator,
  _ left: ContractValue,
  _ right: ContractValue
) -> ContractValue {
  if case .int(let lhs) = left.constant, case .int(let rhs) = right.constant {
    let computed: (partialValue: Int64, overflow: Bool)
    if `operator`.token == PLUS.token {
      computed = lhs.addingReportingOverflow(rhs)
    } else if `operator`.token == MINUS.token {
      computed = lhs.subtractingReportingOverflow(rhs)
    } else {
      computed = lhs.multipliedReportingOverflow(by: rhs)
    }
    if !computed.overflow {
      return getNumber(computed.partialValue)
    }
  }
  return getBinary(`operator`, left, right)
}

func getPosition(_ index: ContractTerm) -> ContractTerm {
  if let name = matchPredecessor(index.text) {
    return ContractTerm(value: simple(name))
  }
  return ContractTerm(value: getPlainBinary(PLUS, index.value, contractOne.value))
}

func getRecord(_ fields: OrderedMap<String, ContractTerm>) -> ContractTerm {
  let inner = fields.entries.map { "\($0.key) |-> \($0.value.text)" }.joined(separator: ", ")
  return ContractTerm(value: atom("[\(inner)]"), fields: fields)
}

func getState(_ fields: OrderedMap<String, ContractTerm>, _ moment: ContractMoment? = nil)
  -> ContractTerm
{
  var record = getRecord(fields)
  record.moment = moment
  return record
}

func getKnownTuple(_ elements: [ContractTerm]) -> ContractTerm {
  ContractTerm(value: getTuple(elements.map(\.value)), elements: elements)
}

func describeImpurity(_ node: any ContractSyntaxExpression) -> String {
  if isAssignment(node) || isUpdate(node) || node is any ContractDeleteExpression {
    return "writes a value"
  }
  if node is any ContractAwaitExpression { return "awaits a promise" }
  if node is any ContractNewExpression { return "creates an object with new" }
  if let call = node as? any ContractCallExpression {
    return "calls \(call.expression.getText()), which isn't a formula or a TLA operator"
  }
  return "uses \(node.getText())"
}

func parseSafeIntegerLiteral(_ text: String) -> Int64? {
  let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
  guard value.rounded(.towardZero) == value else { return nil }
  guard abs(value) <= 9_007_199_254_740_991.0 else { return nil }
  return Int64(value)
}

final class Lowering {
  let program: ContractSpecProgram
  let checker: any ContractTypeChecker
  let running = OrderedSet<ObjectIdentifier>()

  init(_ program: ContractSpecProgram) {
    self.program = program
    self.checker = program.checker
  }

  func getType(_ node: any ContractNode) -> any ContractType {
    checker.getTypeAtLocation(node)
  }

  func enterDefinition(_ definition: ContractModuleDefinition, _ node: any ContractNode) throws {
    let symbolId = ObjectIdentifier(definition.symbol)
    if running.has(symbolId) {
      throw TlaTypeScriptError(
        "tla-ts can't expand \(definition.name), which calls itself", node)
    }
    running.add(symbolId)
  }

  func getDefinition(_ symbol: (any ContractSymbol)?) -> ContractFoundDefinition? {
    guard let symbol, let declaration = symbol.valueDeclaration else { return nil }
    guard let specFile = program.specFiles.get(ObjectIdentifier(declaration.getSourceFile())) else {
      return nil
    }
    guard let definition = specFile.definitions.get(ObjectIdentifier(symbol)) else {
      return nil
    }
    return ContractFoundDefinition(definition: definition, specFile: specFile)
  }

  func isModuleAccess(_ node: any ContractPropertyAccessExpression) -> Bool {
    guard let symbol = getValueSymbol(checker, node.expression) else { return false }
    return symbol.flags.contains(.valueModule)
  }

  func isModuleVariable(_ node: any ContractPropertyAccessExpression) -> Bool {
    isModuleAccess(node) && getDefinition(getValueSymbol(checker, node.name)) == nil
  }

  func isStateParameter(
    _ parameter: any ContractParameterDeclaration,
    _ specFile: SpecFile
  ) -> Bool {
    guard let stateType = specFile.stateType else { return false }
    return getType(parameter) === stateType
  }

  func readsModule(_ definition: OperatorDefinition) -> Bool {
    let seen = OrderedSet<ObjectIdentifier>()

    func visit(_ node: any ContractNode) -> Bool {
      if let access = node as? any ContractPropertyAccessExpression, isModuleVariable(access) {
        return true
      }
      if node is any ContractIdentifier,
        let found = getDefinition(getValueSymbol(checker, node)),
        case .operator(let used) = found.definition,
        !seen.has(ObjectIdentifier(used.symbol))
      {
        seen.add(ObjectIdentifier(used.symbol))
        if used.lambda.parameters.isEmpty, let body = used.lambda.body, visit(body) {
          return true
        }
      }
      return node.forEachChild { child in
        visit(child) ? true : nil
      } ?? false
    }

    guard let body = definition.lambda.body else { return false }
    return visit(body)
  }

  func getReads(_ outer: any ContractNode, _ scope: ContractScope) -> ContractMoment? {
    var reads: ContractMoment?

    func add(_ moment: ContractMoment?) {
      if reads != .next, let moment { reads = moment }
    }

    func visit(_ node: any ContractNode) -> Bool? {
      if node is any ContractIdentifier {
        let symbol = getValueSymbol(checker, node)
        if let symbol, let local = scope.locals.get(ObjectIdentifier(symbol)) {
          add(local.moment ?? local.reads)
        }
        if let found = getDefinition(symbol),
          case .operator(let used) = found.definition,
          used.lambda.parameters.isEmpty,
          readsModule(used)
        {
          add(.current)
        }
      }
      if let access = node as? any ContractPropertyAccessExpression, isModuleVariable(access) {
        add(.current)
      }
      return node.forEachChild(visit)
    }

    _ = visit(outer)
    return reads
  }

  func bindName(
    _ name: any ContractBindingName,
    _ term: ContractTerm
  ) throws -> [(ObjectIdentifier, ContractTerm)] {
    if name is any ContractIdentifier {
      let symbol = try contractGetPresent(getValueSymbol(checker, name))
      return [(ObjectIdentifier(symbol), term)]
    }
    guard let pattern = name as? any ContractArrayBindingPattern else {
      throw TlaTypeScriptError("Give each name here one value", name)
    }
    let reads = term.moment ?? term.reads
    var bindings: [(ObjectIdentifier, ContractTerm)] = []
    for (index, element) in pattern.elements.enumerated() {
      if element is any ContractOmittedExpression { continue }
      guard let bindingElement = element as? any ContractBindingElement else {
        throw TlaTypeScriptError("Give each name here one value", element)
      }
      if bindingElement.initializer != nil || bindingElement.hasDotDotDotToken {
        throw TlaTypeScriptError("Give each name here one value", bindingElement)
      }
      var value: ContractTerm
      if let elements = term.elements, index < elements.count {
        value = elements[index]
      } else {
        value = ContractTerm(value: atom("\(wrap(term.value, ATOM))[\(index + 1)]"))
      }
      value.reads = reads
      bindings.append(contentsOf: try bindName(bindingElement.name, value))
    }
    return bindings
  }

  func checkParameter(_ parameter: any ContractParameterDeclaration) throws {
    if parameter.hasQuestionToken || parameter.hasDotDotDotToken || parameter.initializer != nil {
      throw TlaTypeScriptError("tla-ts needs each parameter as one required value", parameter)
    }
  }

  func bindParameters(
    _ parameters: [any ContractParameterDeclaration],
    _ args: [ContractTerm]
  ) throws -> ContractTerms {
    let result = ContractTerms()
    for (index, parameter) in parameters.enumerated() {
      try checkParameter(parameter)
      guard index < args.count else {
        throw TlaTypeScriptError("tla-ts has no value for this parameter", parameter)
      }
      for (symbolId, term) in try bindName(parameter.name, args[index]) {
        result.set(symbolId, term)
      }
    }
    return result
  }

  func bind(_ scope: ContractScope, _ locals: ContractTerms) -> ContractScope {
    var updated = scope
    let merged = scope.locals.copy()
    for entry in locals.entries {
      merged.set(entry.key, entry.value)
    }
    updated.locals = merged
    return updated
  }

  func lowerBody(_ body: any ContractConciseBody, _ scope: ContractScope) throws -> ContractTerm {
    let entered = try enterBody(body, scope)
    let result = try lower(entered.result, entered.scope)
    if entered.lets.isEmpty { return result }
    return ContractTerm(
      text: formatLets(entered.lets, result.text, nil),
      precedence: CONDITIONAL)
  }

  func enterBody(
    _ body: any ContractConciseBody,
    _ scope: ContractScope
  ) throws -> ContractEnteredBody {
    var lets: [ContractBinding] = []
    guard let block = body as? any ContractBlock else {
      let expr = try contractGetPresent(body as? any ContractSyntaxExpression)
      return ContractEnteredBody(result: expr, scope: scope, lets: lets)
    }
    var current = scope
    for statement in block.statements {
      if let ret = statement as? any ContractReturnStatement, let expr = ret.expression {
        return ContractEnteredBody(result: expr, scope: current, lets: lets)
      }
      let declarations =
        (statement as? any ContractVariableStatement)?.declarationList.declarations ?? []
      if declarations.isEmpty { break }
      for declaration in declarations {
        let initializer = skipWrappers(try contractGetPresent(declaration.initializer))
        let outer = current
        let callable: ContractCallable?
        if initializer is any ContractArrowFunction {
          callable = try getCallable(initializer, outer)
        } else {
          callable = nil
        }
        let value: ContractTerm
        if let callable {
          value = ContractTerm(value: atom("LAMBDA"), apply: callable.apply)
        } else {
          value = try lower(initializer, outer)
        }
        let isNamed =
          scope.writer != nil
          && declaration.name is any ContractIdentifier
          && callable == nil
          && value.fields == nil
          && value.isSimple != true
        let name = isNamed ? scope.names.getFresh(declaration.name.getText()) : nil
        if let name {
          lets.append(ContractBinding(name: name, value: value.text))
        }
        var term = name.map { value.withValue(simple($0)) } ?? value
        term.reads = getReads(initializer, outer)
        let bound = ContractTerms()
        for (symbolId, entryTerm) in try bindName(declaration.name, term) {
          bound.set(symbolId, entryTerm)
        }
        current = bind(outer, bound)
      }
    }
    throw TlaTypeScriptError(
      "Write a formula as constants and one return: tla-ts translates it to TLA+ and never runs it",
      body)
  }

  func lowerDefinition(
    _ definition: ContractModuleDefinition,
    _ specFile: SpecFile,
    _ args: [ContractTerm],
    _ scope: ContractScope,
    _ node: any ContractNode
  ) throws -> ContractTerm {
    try applyDefinition(definition, specFile, args, scope, node)
  }

  func getFormulaLambda(_ callee: any ContractSyntaxExpression) -> (any ContractArrowFunction)? {
    guard let found = getDefinition(getValueSymbol(checker, callee)),
      case .operator(let opDef) = found.definition
    else {
      return nil
    }
    return opDef.lambda
  }

  func expand(
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractExpandedCall? {
    guard let lambda = getFormulaLambda(node.expression), let body = lambda.body else {
      return nil
    }
    let args = try node.arguments.map { try lowerArgument($0, scope) }
    let entered = try enterBody(
      body,
      ContractScope(
        kind: scope.kind,
        locals: try bindParameters(lambda.parameters, args),
        names: scope.names,
        moduleState: scope.moduleState,
        state: scope.state,
        writer: scope.writer,
        erasedGhosts: scope.erasedGhosts,
        prefix: scope.prefix,
        evaluated: scope.evaluated,
        onIndex: scope.onIndex))
    return ContractExpandedCall(
      lambda: lambda,
      result: entered.result,
      scope: entered.scope,
      lets: entered.lets)
  }
}

func createLowering(_ program: ContractSpecProgram) -> Lowering {
  Lowering(program)
}
