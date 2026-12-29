/// tla-ts src/contracts/subject.ts
import Foundation

struct ModuleFunction {
  let symbol: any ContractSymbol
  let name: String
  let node: any ContractFunctionLike
  let isExported: Bool
  let isWriting: Bool
}

struct SubjectInfo {
  let state: [any ContractVariableDeclaration]
  let isMutatingObjects: Bool
  let functions: OrderedMap<ObjectIdentifier, ModuleFunction>
}

func getValueSymbol(
  _ checker: any ContractTypeChecker,
  _ node: any ContractNode
) -> (any ContractSymbol)? {
  let symbol: (any ContractSymbol)?
  if let shorthand = node.parent as? any ContractShorthandPropertyAssignment {
    symbol = checker.getShorthandAssignmentValueSymbol(shorthand)
  } else {
    symbol = checker.getSymbolAtLocation(node)
  }
  if let symbol, symbol.flags.contains(.alias) {
    return checker.getAliasedSymbol(symbol)
  }
  return symbol
}

func isAssignment(_ node: any ContractNode) -> Bool {
  guard let binary = node as? any ContractBinaryExpression else { return false }
  let raw = binary.operatorTokenKind.rawValue
  return raw >= ContractSyntaxKind.firstAssignment.rawValue
    && raw <= ContractSyntaxKind.lastAssignment.rawValue
}

func isUpdate(_ node: any ContractNode) -> Bool {
  if let prefix = node as? any ContractPrefixUnaryExpression {
    return prefix.operatorKind == .plusPlusToken || prefix.operatorKind == .minusMinusToken
  }
  if let postfix = node as? any ContractPostfixUnaryExpression {
    return postfix.operatorKind == .plusPlusToken || postfix.operatorKind == .minusMinusToken
  }
  return false
}

func isPush(_ node: any ContractNode) -> Bool {
  guard let call = node as? any ContractCallExpression,
    let access = call.expression as? any ContractPropertyAccessExpression
  else {
    return false
  }
  return access.name.text == "push"
}

private let readingMethods: Set<String> = [
  "at",
  "concat",
  "entries",
  "every",
  "filter",
  "find",
  "findIndex",
  "flat",
  "flatMap",
  "forEach",
  "includes",
  "indexOf",
  "join",
  "keys",
  "lastIndexOf",
  "map",
  "reduce",
  "slice",
  "some",
  "toString",
  "values",
]

private let readingFunctions: Set<String> = [
  "JSON.stringify",
  "Object.entries",
  "Object.keys",
  "Object.values",
]

private struct CodeUses {
  let node: any ContractNode
  let writes: OrderedSet<ObjectIdentifier>
  let shares: OrderedSet<ObjectIdentifier>
  let callees: OrderedSet<ObjectIdentifier>
}

private func isAccess(_ node: any ContractNode) -> Bool {
  node is any ContractPropertyAccessExpression || node is any ContractElementAccessExpression
}

private func getAccessExpression(_ node: any ContractNode) -> (any ContractSyntaxExpression)? {
  if let property = node as? any ContractPropertyAccessExpression { return property.expression }
  if let element = node as? any ContractElementAccessExpression { return element.expression }
  return nil
}

private func getRoot(_ outer: any ContractSyntaxExpression) -> any ContractSyntaxExpression {
  var current = skipCasts(outer)
  while let inner = getAccessExpression(current) {
    current = skipCasts(inner)
  }
  return current
}

private func getPatternTargets(
  _ outer: any ContractSyntaxExpression
) -> [any ContractSyntaxExpression] {
  let node = skipCasts(outer)
  if let binary = node as? any ContractBinaryExpression {
    return getPatternTargets(binary.left)
  }
  if let spread = node as? any ContractSpreadElement {
    return getPatternTargets(spread.expression)
  }
  if let array = node as? any ContractArrayLiteralExpression {
    return array.elements.flatMap(getPatternTargets)
  }
  guard let object = node as? any ContractObjectLiteralExpression else {
    return node is any ContractOmittedExpression ? [] : [node]
  }
  return object.properties.flatMap { property -> [any ContractSyntaxExpression] in
    if let shorthand = property as? any ContractShorthandPropertyAssignment {
      return [shorthand.name]
    }
    if let assign = property as? any ContractPropertyAssignment {
      return getPatternTargets(assign.initializer)
    }
    if let spread = property as? any ContractSpreadAssignment {
      return getPatternTargets(spread.expression)
    }
    return []
  }
}

private func getWrittenTargets(_ node: any ContractNode) -> [any ContractSyntaxExpression] {
  if isAssignment(node), let binary = node as? any ContractBinaryExpression {
    return getPatternTargets(binary.left)
  }
  if isUpdate(node) {
    if let prefix = node as? any ContractPrefixUnaryExpression {
      return [skipCasts(prefix.operand)]
    }
    if let postfix = node as? any ContractPostfixUnaryExpression {
      return [skipCasts(postfix.operand)]
    }
  }
  if let deleteExpr = node as? any ContractDeleteExpression {
    return [skipCasts(deleteExpr.expression)]
  }
  if isPush(node),
    let call = node as? any ContractCallExpression,
    let access = call.expression as? any ContractPropertyAccessExpression
  {
    return [skipCasts(access.expression)]
  }
  if let forOf = node as? any ContractForOfStatement,
    !(forOf.initializer is any ContractVariableDeclarationList),
    let expr = forOf.initializer as? any ContractSyntaxExpression
  {
    return getPatternTargets(expr)
  }
  if let forIn = node as? any ContractForInStatement,
    !(forIn.initializer is any ContractVariableDeclarationList),
    let expr = forIn.initializer as? any ContractSyntaxExpression
  {
    return getPatternTargets(expr)
  }
  return []
}

private func getFunctionNode(
  _ node: (any ContractSyntaxExpression)?
) -> (any ContractFunctionLike)? {
  if let arrow = node as? any ContractArrowFunction { return arrow }
  if let fnExpr = node as? any ContractFunctionExpression { return fnExpr }
  return nil
}

private func getUseEnd(_ node: any ContractNode) -> any ContractNode {
  var current = node
  while let parent = current.parent {
    if isAccess(parent), getAccessExpression(parent) === current {
      current = parent
    } else if parent is any ContractParenthesizedExpression
      || parent is any ContractNonNullExpression
      || parent is any ContractAsExpression
      || parent is any ContractSatisfiesExpression
      || parent is any ContractTypeAssertionExpression
    {
      current = parent
    } else {
      break
    }
  }
  return current
}

private func hasClassLikeAncestor(_ node: any ContractNode) -> Bool {
  var current: (any ContractNode)? = node
  while let candidate = current {
    if candidate is any ContractClassLike { return true }
    current = candidate.parent
  }
  return false
}

private func createUseReader(
  _ checker: any ContractTypeChecker,
  _ values: OrderedSet<ObjectIdentifier>,
  _ functions: OrderedSet<ObjectIdentifier>
) -> (any ContractNode) throws -> (uses: CodeUses, isMutating: Bool) {
  func isPrimitive(_ type: any ContractType) -> Bool {
    isPrimitiveType(checker.getNonNullableType(type))
  }

  func isFlat(_ type: any ContractType) throws -> Bool {
    if checker.isArrayLikeType(type) {
      let elementType = try contractGetPresent(checker.getIndexTypeOfType(type, .number))
      return isPrimitive(elementType)
    }
    let propTypes = type.getProperties().map { checker.getTypeOfSymbol($0) }
    let indexTypes = checker.getIndexInfosOfType(type).map(\.type)
    return (propTypes + indexTypes).allSatisfy(isPrimitive)
  }

  func isFlatNode(_ node: any ContractNode) throws -> Bool {
    try isFlat(checker.getTypeAtLocation(node))
  }

  func isLibraryNode(_ node: any ContractNode) -> Bool {
    guard let declarations = checker.getSymbolAtLocation(node)?.declarations else { return false }
    return declarations.allSatisfy { $0.getSourceFile().isDeclarationFile }
  }

  func isReadingCall(_ node: any ContractCallExpression) -> Bool {
    guard let access = node.expression as? any ContractPropertyAccessExpression else {
      return false
    }
    return readingFunctions.contains(node.expression.getText()) && isLibraryNode(access.expression)
  }

  func isRead(_ identifier: any ContractIdentifier) throws -> Bool {
    let end = getUseEnd(identifier)
    guard let parent = end.parent else { return false }
    if isPrimitive(checker.getTypeAtLocation(end)) { return true }
    if isAssignment(parent), let binary = parent as? any ContractBinaryExpression {
      return binary.left === end
    }
    if parent is any ContractDeleteExpression || isPush(parent) {
      if let call = parent as? any ContractCallExpression {
        return call.expression === end
      }
      return true
    }
    if let call = parent as? any ContractCallExpression, call.expression === end {
      guard let access = end as? any ContractPropertyAccessExpression else { return false }
      guard readingMethods.contains(access.name.text) else { return false }
      return try isFlatNode(access.expression)
    }
    let isSpread =
      parent is any ContractSpreadElement || parent is any ContractSpreadAssignment
    let isForOfExpr =
      (parent as? any ContractForOfStatement).map { $0.expression === end } ?? false
    let isDestructured =
      (parent as? any ContractVariableDeclaration).map { !($0.name is any ContractIdentifier) }
      ?? false
    let isReading =
      (parent as? any ContractCallExpression).map(isReadingCall) ?? false
    guard isSpread || isForOfExpr || isDestructured || isReading else { return false }
    return try isFlatNode(end)
  }

  func isMutatingCall(
    _ expression: any ContractSyntaxExpression,
    _ arguments: [any ContractSyntaxExpression],
    _ isCall: Bool,
    _ node: any ContractNode
  ) -> Bool {
    let callee = getValueSymbol(checker, expression)
    if let callee, functions.has(ObjectIdentifier(callee)) { return false }
    if isCall, let call = node as? any ContractCallExpression, isReadingCall(call) {
      return false
    }
    let isPassingObject = arguments.contains { argument in
      let type = checker.getTypeAtLocation(argument)
      return !isPrimitive(type) && type.getCallSignatures().isEmpty
    }
    let target = skipCasts(expression)
    if isPassingObject { return true }
    guard isAccess(target), let base = getAccessExpression(target) else { return false }
    let isReadingMethod =
      (target as? any ContractPropertyAccessExpression).map {
        readingMethods.contains($0.name.text)
      } ?? false
    return isObjectType(checker.getTypeAtLocation(base))
      && !isLibraryNode(base)
      && !isReadingMethod
  }

  func isMutation(_ node: any ContractNode) -> Bool {
    if let call = node as? any ContractCallExpression {
      return isPush(call) || isMutatingCall(call.expression, call.arguments, true, call)
    }
    if let newExpr = node as? any ContractNewExpression {
      return isPush(newExpr)
        || isMutatingCall(newExpr.expression, newExpr.arguments ?? [], false, newExpr)
    }
    return getWrittenTargets(node).contains { target in
      guard isAccess(target), let base = getAccessExpression(target) else { return false }
      return !(base.kind == .thisKeyword && hasClassLikeAncestor(target))
    }
  }

  func readUses(_ code: any ContractNode) throws -> (uses: CodeUses, isMutating: Bool) {
    let writes = OrderedSet<ObjectIdentifier>()
    let shares = OrderedSet<ObjectIdentifier>()
    let callees = OrderedSet<ObjectIdentifier>()
    var isMutating = false

    func visit(_ node: any ContractNode) throws -> Bool? {
      if node is any ContractTypeNode && !(node is any ContractExpressionWithTypeArguments) {
        return nil
      }
      if isMutation(node) { isMutating = true }
      for target in getWrittenTargets(node) {
        let root = getRoot(target)
        if root is any ContractIdentifier {
          let symbol = try contractGetPresent(getValueSymbol(checker, root))
          writes.add(ObjectIdentifier(symbol))
        }
      }
      if let ident = node as? any ContractIdentifier, let used = getValueSymbol(checker, ident) {
        let usedId = ObjectIdentifier(used)
        if functions.has(usedId) { callees.add(usedId) }
        if values.has(usedId), !(try isRead(ident)) { shares.add(usedId) }
      }
      return try node.forEachChild(visit)
    }

    _ = try visit(code)
    return (
      uses: CodeUses(node: code, writes: writes, shares: shares, callees: callees),
      isMutating: isMutating
    )
  }

  return readUses
}

func readSubject(
  _ subjectFile: any ContractSourceFile,
  _ checker: any ContractTypeChecker
) throws -> SubjectInfo {
  let moduleSymbol = try contractGetPresent(checker.getSymbolAtLocation(subjectFile))
  let exported = OrderedSet<ObjectIdentifier>()
  for symbol in checker.getExportsOfModule(moduleSymbol) {
    let resolved = symbol.flags.contains(.alias) ? checker.getAliasedSymbol(symbol) : symbol
    exported.add(ObjectIdentifier(resolved))
  }

  func getSymbol(_ node: any ContractNode) throws -> any ContractSymbol {
    try contractGetPresent(getValueSymbol(checker, node))
  }

  struct PartialFunction {
    let symbol: any ContractSymbol
    let name: String
    let node: any ContractFunctionLike
    let isExported: Bool
  }

  let functions = OrderedMap<ObjectIdentifier, PartialFunction>()
  let values = OrderedMap<ObjectIdentifier, any ContractVariableDeclaration>()
  var classes: [any ContractClassDeclaration] = []

  func addFunction(_ name: any ContractIdentifier, _ node: any ContractFunctionLike) throws {
    let symbol = try getSymbol(name)
    let symbolId = ObjectIdentifier(symbol)
    functions.set(
      symbolId,
      PartialFunction(
        symbol: symbol,
        name: name.text,
        node: node,
        isExported: exported.has(symbolId)))
  }

  for statement in subjectFile.statements {
    if let fnDecl = statement as? any ContractFunctionDeclaration, let name = fnDecl.name {
      if fnDecl.body != nil { try addFunction(name, fnDecl) }
      continue
    }
    if let variableStatement = statement as? any ContractVariableStatement {
      for declaration in variableStatement.declarationList.declarations {
        guard let ident = declaration.name as? any ContractIdentifier,
          let initializer = declaration.initializer
        else {
          throw TlaTypeScriptError(
            "tla-ts reads a module's variables as one name with an initial value each",
            declaration)
        }
        if let fnNode = getFunctionNode(initializer) {
          try addFunction(ident, fnNode)
        } else {
          values.set(ObjectIdentifier(try getSymbol(ident)), declaration)
        }
      }
      continue
    }
    if let classDecl = statement as? any ContractClassDeclaration {
      classes.append(classDecl)
      continue
    }
    if !(statement is any ContractImportDeclaration)
      && !(statement is any ContractExportDeclaration)
      && !(statement is any ContractTypeAliasDeclaration)
      && !(statement is any ContractInterfaceDeclaration)
      && !(statement is any ContractEmptyStatement)
    {
      throw TlaTypeScriptError(
        "tla-ts can't prove a module that runs statements when it loads", statement)
    }
  }

  let valueIds = OrderedSet<ObjectIdentifier>(values.entries.map(\.key))
  let functionIds = OrderedSet<ObjectIdentifier>(functions.entries.map(\.key))
  let readUses = createUseReader(checker, valueIds, functionIds)
  let functionCode = OrderedMap<ObjectIdentifier, (uses: CodeUses, isMutating: Bool)>()
  for entry in functions.entries {
    functionCode.set(entry.key, try readUses(entry.value.node))
  }
  var otherCode: [(uses: CodeUses, isMutating: Bool)] = []
  for entry in values.entries {
    otherCode.append(try readUses(try contractGetPresent(entry.value.initializer)))
  }
  for classDecl in classes {
    otherCode.append(try readUses(classDecl))
  }
  let code = functionCode.entries.map(\.value) + otherCode
  let isMutatingObjects = code.contains(where: \.isMutating)
  let written = OrderedSet<ObjectIdentifier>()
  for part in code {
    for write in part.uses.writes { written.add(write) }
    if isMutatingObjects {
      for share in part.uses.shares { written.add(share) }
    }
  }
  for entry in functions.entries where written.has(entry.key) {
    throw TlaTypeScriptError(
      "tla-ts can't prove a call of \(entry.value.name), which the module assigns again",
      entry.value.node)
  }
  let state = OrderedMap<ObjectIdentifier, any ContractVariableDeclaration>()
  for entry in values.entries {
    if !entry.value.nodeFlags.contains(.const) || written.has(entry.key) {
      state.set(entry.key, entry.value)
    }
  }
  for entry in state.entries where !exported.has(entry.key) {
    throw TlaTypeScriptError(
      "Export \(entry.value.name.getText()): it is state, and a contract can only describe the state that the module exports",
      entry.value)
  }

  func isWriting(_ uses: CodeUses, _ seen: OrderedSet<ObjectIdentifier>) throws -> Bool {
    if uses.writes.items.contains(where: { state.has($0) }) { return true }
    if isMutatingObjects && uses.shares.size > 0 { return true }
    for callee in uses.callees {
      if seen.has(callee) { continue }
      seen.add(callee)
      let calleeUses = try contractGetPresent(functionCode.get(callee)).uses
      if try isWriting(calleeUses, seen) { return true }
    }
    return false
  }

  for part in otherCode {
    if try isWriting(part.uses, OrderedSet<ObjectIdentifier>()) {
      throw TlaTypeScriptError(
        "tla-ts follows the functions that a module declares by name, and this code can change the state too: move the change into a function of its own",
        part.uses.node)
    }
  }
  let resultFunctions = OrderedMap<ObjectIdentifier, ModuleFunction>()
  for entry in functions.entries {
    let uses = try contractGetPresent(functionCode.get(entry.key)).uses
    let writing = try isWriting(uses, OrderedSet<ObjectIdentifier>([entry.key]))
    resultFunctions.set(
      entry.key,
      ModuleFunction(
        symbol: entry.value.symbol,
        name: entry.value.name,
        node: entry.value.node,
        isExported: entry.value.isExported,
        isWriting: writing))
  }
  return SubjectInfo(
    state: state.entries.map(\.value),
    isMutatingObjects: isMutatingObjects,
    functions: resultFunctions)
}
