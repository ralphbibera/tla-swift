/// tla-ts src/contracts/contract-formula.ts
import Foundation

typealias ContractSymbols = OrderedSet<ObjectIdentifier>

struct ContractFormula {
  let preconditions: [any ContractSyntaxExpression]
  let promises: [any ContractSyntaxExpression]
  let body: any ContractConciseBody
  let post: ContractSymbols
  let exit: ContractSymbols
  let callbacks: OrderedMap<Int, ContractSymbols>
}

private func isOrExpression(
  _ node: any ContractSyntaxExpression
) -> (any ContractBinaryExpression)? {
  guard let binary = node as? any ContractBinaryExpression,
    binary.operatorTokenKind == .barBarToken
  else {
    return nil
  }
  return binary
}

func getNegated(_ outer: any ContractSyntaxExpression) -> (any ContractSyntaxExpression)? {
  let node = skipWrappers(outer)
  guard let unary = node as? any ContractPrefixUnaryExpression,
    unary.operatorKind == .exclamationToken
  else {
    return nil
  }
  return skipWrappers(unary.operand)
}

private func getDisjuncts(_ outer: any ContractSyntaxExpression) -> [any ContractSyntaxExpression] {
  let node = skipWrappers(outer)
  if let orExpr = isOrExpression(node) {
    return getDisjuncts(orExpr.left) + getDisjuncts(orExpr.right)
  }
  return [node]
}

private func isAssociatedCall(
  _ checker: any ContractTypeChecker,
  _ parameter: any ContractParameterDeclaration
) -> Bool {
  !checker.getTypeAtLocation(parameter).getCallSignatures().isEmpty
}

func lowerPrecondition(
  _ lowering: Lowering,
  _ node: any ContractSyntaxExpression,
  _ scope: ContractScope
) throws -> ContractValue {
  if let negated = getNegated(node) {
    return try lowering.lower(negated, scope).value
  }
  return getNot(try lowering.lower(node, scope).value)
}

func describePrecondition(_ node: any ContractSyntaxExpression) -> String {
  if let negated = getNegated(node) {
    return negated.getText()
  }
  return "!(\(node.getText()))"
}

private func scopeWith(
  _ scope: ContractScope,
  locals: ContractTerms,
  moduleState: ContractTerm?
) -> ContractScope {
  var copy = scope
  copy.locals = locals
  copy.moduleState = moduleState
  return copy
}

final class ContractFormulas {
  private let getHandler: (ContractEntry) -> ContractFormula
  private let mentionsHandler: (any ContractNode, ContractSymbols) -> Bool
  private let lowerPreconditionsHandler: (ContractEntry, ContractScope) throws -> ContractValue
  private let lowerPromiseHandler: (ContractEntry, ContractScope) throws -> ContractValue
  private let getContractConstrainedHandler:
    (ContractEntry, ContractSymbols, ContractScope) throws -> ContractValue
  private let getWitnessHandler:
    (any ContractSyntaxExpression, String, ContractSymbols, ContractScope, ContractTerm?) throws
      -> ContractTerm?
  private let getOpenVariablesHandler: ([any ContractNode], ContractSymbols) -> [StateVariable]
  private let bindContractHandler:
    (
      ContractEntry, ContractScope, [ContractTerm], (pre: ContractTerm, post: ContractTerm),
      (isReturned: ContractValue, value: ContractTerm, error: ContractTerm)
    ) throws -> ContractScope
  private let isReplayableHandler: (any ContractConciseBody, OrderedSet<String>) -> Bool
  private let getStateSymbolsHandler: (OperatorDefinition) throws -> ContractSymbols

  init(
    get: @escaping (ContractEntry) -> ContractFormula,
    mentions: @escaping (any ContractNode, ContractSymbols) -> Bool,
    lowerPreconditions: @escaping (ContractEntry, ContractScope) throws -> ContractValue,
    lowerPromise: @escaping (ContractEntry, ContractScope) throws -> ContractValue,
    getContractConstrained:
      @escaping (ContractEntry, ContractSymbols, ContractScope) throws -> ContractValue,
    getWitness:
      @escaping (
        any ContractSyntaxExpression, String, ContractSymbols, ContractScope, ContractTerm?
      ) throws -> ContractTerm?,
    getOpenVariables: @escaping ([any ContractNode], ContractSymbols) -> [StateVariable],
    bindContract:
      @escaping (
        ContractEntry, ContractScope, [ContractTerm], (pre: ContractTerm, post: ContractTerm),
        (isReturned: ContractValue, value: ContractTerm, error: ContractTerm)
      ) throws -> ContractScope,
    isReplayable: @escaping (any ContractConciseBody, OrderedSet<String>) -> Bool,
    getStateSymbols: @escaping (OperatorDefinition) throws -> ContractSymbols
  ) {
    self.getHandler = get
    self.mentionsHandler = mentions
    self.lowerPreconditionsHandler = lowerPreconditions
    self.lowerPromiseHandler = lowerPromise
    self.getContractConstrainedHandler = getContractConstrained
    self.getWitnessHandler = getWitness
    self.getOpenVariablesHandler = getOpenVariables
    self.bindContractHandler = bindContract
    self.isReplayableHandler = isReplayable
    self.getStateSymbolsHandler = getStateSymbols
  }

  func get(_ contract: ContractEntry) -> ContractFormula {
    getHandler(contract)
  }

  func mentions(_ outer: any ContractNode, _ symbols: ContractSymbols) -> Bool {
    mentionsHandler(outer, symbols)
  }

  func lowerPreconditions(_ contract: ContractEntry, _ scope: ContractScope) throws -> ContractValue
  {
    try lowerPreconditionsHandler(contract, scope)
  }

  func lowerPromise(_ contract: ContractEntry, _ scope: ContractScope) throws -> ContractValue {
    try lowerPromiseHandler(contract, scope)
  }

  func getContractConstrained(
    _ contract: ContractEntry,
    _ symbols: ContractSymbols,
    _ scope: ContractScope
  ) throws -> ContractValue {
    try getContractConstrainedHandler(contract, symbols, scope)
  }

  func getWitness(
    _ outer: any ContractSyntaxExpression,
    _ field: String,
    _ state: ContractSymbols,
    _ scope: ContractScope,
    _ kept: ContractTerm?
  ) throws -> ContractTerm? {
    try getWitnessHandler(outer, field, state, scope, kept)
  }

  func getOpenVariables(_ nodes: [any ContractNode], _ state: ContractSymbols) -> [StateVariable] {
    getOpenVariablesHandler(nodes, state)
  }

  func bindContract(
    _ contract: ContractEntry,
    _ scope: ContractScope,
    _ args: [ContractTerm],
    _ states: (pre: ContractTerm, post: ContractTerm),
    _ exit: (isReturned: ContractValue, value: ContractTerm, error: ContractTerm)
  ) throws -> ContractScope {
    try bindContractHandler(contract, scope, args, states, exit)
  }

  func isReplayable(_ outer: any ContractConciseBody, _ ghosts: OrderedSet<String>) -> Bool {
    isReplayableHandler(outer, ghosts)
  }

  func getStateSymbols(_ definition: OperatorDefinition) throws -> ContractSymbols {
    try getStateSymbolsHandler(definition)
  }
}

private let unboundedOperators: Set<String> = [
  "Nat",
  "Int",
  "Real",
  "STRING",
  "Seq",
  "enabled",
  "always",
  "eventually",
  "leadsTo",
  "WF",
  "SF",
  "whilePlus",
  "cdot",
  "EE",
  "AA",
]

private func orderedSetUnion(
  _ left: OrderedSet<String>,
  _ right: OrderedSet<String>
) -> OrderedSet<String> {
  let result = OrderedSet<String>()
  for item in left { result.add(item) }
  for item in right { result.add(item) }
  return result
}

private func orderedSetIntersection(
  _ left: OrderedSet<String>,
  _ right: OrderedSet<String>
) -> OrderedSet<String> {
  let result = OrderedSet<String>()
  for item in left where right.has(item) { result.add(item) }
  return result
}

func createContractFormulas(
  _ contractModule: ContractModule,
  _ lowering: Lowering
) throws -> ContractFormulas {
  let checker = contractModule.checker

  func getSymbols(_ parameter: (any ContractParameterDeclaration)?) throws -> ContractSymbols {
    guard let parameter else { return ContractSymbols() }
    guard let ident = parameter.name as? any ContractIdentifier else {
      throw TlaTypeScriptError("Give this parameter one name", parameter)
    }
    guard let symbol = getValueSymbol(checker, ident) else {
      throw TlaTypeScriptError("Missing symbol for parameter \(ident.text)", parameter)
    }
    return ContractSymbols([ObjectIdentifier(symbol)])
  }

  func mentions(_ outer: any ContractNode, _ symbols: ContractSymbols) -> Bool {
    func visit(_ node: any ContractNode) -> Bool {
      if node is any ContractIdentifier {
        guard let symbol = getValueSymbol(checker, node) else { return false }
        if symbols.has(ObjectIdentifier(symbol)) { return true }
        if let declaration = symbol.valueDeclaration as? any ContractVariableDeclaration,
          let parent = node.parent,
          ObjectIdentifier(parent) != ObjectIdentifier(declaration),
          let listParent = declaration.parent,
          let statementParent = listParent.parent,
          let blockParent = statementParent.parent,
          blockParent is any ContractBlock,
          ObjectIdentifier(declaration.getSourceFile())
            == ObjectIdentifier(contractModule.main.file),
          let initializer = declaration.initializer
        {
          return visit(initializer)
        }
        return false
      }
      return node.forEachChild { child in
        visit(child) ? true : nil
      } ?? false
    }
    return visit(outer)
  }

  func read(_ contract: ContractEntry) throws -> ContractFormula {
    let params = contract.definition.lambda.parameters
    let args = params.indices.contains(0) ? params[0] : nil
    let post = params.indices.contains(2) ? params[2] : nil
    let exit = params.indices.contains(3) ? params[3] : nil
    let subject = contract.subject.node
    var callbackIndexes: [Int] = []
    for (index, parameter) in subject.parameters.enumerated()
    where isAssociatedCall(checker, parameter) {
      callbackIndexes.append(index)
    }
    let pattern = args?.name as? any ContractArrayBindingPattern
    let elements = pattern?.elements
    if elements == nil && !callbackIndexes.isEmpty {
      let names = subject.parameters.map { contractBindingNameText($0.name) }.joined(
        separator: ", ")
      throw TlaTypeScriptError(
        "Name the arguments of \(contract.subject.name), as ([\(names)], pre, post, exit)",
        contract.definition.lambda
      )
    }
    let callbacks = OrderedMap<Int, ContractSymbols>()
    for index in callbackIndexes {
      let set = ContractSymbols()
      if let elements, elements.indices.contains(index),
        let element = elements[index] as? any ContractBindingElement,
        let ident = element.name as? any ContractIdentifier,
        let symbol = getValueSymbol(checker, ident)
      {
        set.add(ObjectIdentifier(symbol))
      }
      callbacks.set(index, set)
    }
    let postSymbols = try getSymbols(post)
    let exitSymbols = try getSymbols(exit)
    let decided = ContractSymbols()
    for sym in postSymbols { decided.add(sym) }
    for sym in exitSymbols { decided.add(sym) }
    for entry in callbacks.entries {
      for sym in entry.value { decided.add(sym) }
    }
    guard let body = contract.definition.lambda.body else {
      throw TlaTypeScriptError(
        "Write a formula as constants and one return: tla-ts translates it to TLA+ and never runs it",
        contract.definition.lambda
      )
    }
    let resultExpression: (any ContractSyntaxExpression)?
    if let block = body as? any ContractBlock {
      resultExpression =
        block.statements.compactMap {
          ($0 as? any ContractReturnStatement)?.expression
        }.first
    } else {
      resultExpression = body as? any ContractSyntaxExpression
    }
    guard let result = resultExpression else {
      throw TlaTypeScriptError(
        "Write a formula as constants and one return: tla-ts translates it to TLA+ and never runs it",
        body
      )
    }
    let disjuncts = getDisjuncts(result)
    let preconditions = disjuncts.filter { !mentions($0, decided) }
    let preconditionIds = OrderedSet(preconditions.map { ObjectIdentifier($0) })
    let promises = disjuncts.filter { !preconditionIds.has(ObjectIdentifier($0)) }
    return ContractFormula(
      preconditions: promises.isEmpty ? [] : preconditions,
      promises: promises.isEmpty ? disjuncts : promises,
      body: body,
      post: postSymbols,
      exit: exitSymbols,
      callbacks: callbacks
    )
  }

  let formulas = OrderedMap<ObjectIdentifier, ContractFormula>()
  for entry in contractModule.contracts.entries {
    formulas.set(ObjectIdentifier(entry.value), try read(entry.value))
  }

  func get(_ contract: ContractEntry) -> ContractFormula {
    guard let found = formulas.get(ObjectIdentifier(contract)) else {
      preconditionFailure("Missing formula for contract \(contract.definition.name)")
    }
    return found
  }

  func lowerPreconditions(_ contract: ContractEntry, _ scope: ContractScope) throws -> ContractValue
  {
    var joined = TRUE
    for node in get(contract).preconditions {
      joined = getAnd(joined, try lowerPrecondition(lowering, node, scope))
    }
    return joined
  }

  func lowerPromise(_ contract: ContractEntry, _ scope: ContractScope) throws -> ContractValue {
    let entered = try lowering.enterBody(get(contract).body, scope)
    var joined = FALSE
    for node in get(contract).promises {
      joined = getOr(joined, try lowering.lower(node, entered.scope).value)
    }
    return joined
  }

  func getConstrained(
    _ outer: any ContractSyntaxExpression,
    _ symbols: ContractSymbols,
    _ scope: ContractScope
  ) throws -> ContractValue {
    let node = skipWrappers(outer)
    if !mentions(node, symbols) { return FALSE }
    if let conditional = node as? any ContractConditionalExpression,
      !mentions(conditional.condition, symbols)
    {
      let condition = try lowering.lower(conditional.condition, scope).value
      let whenTrue = try getConstrained(conditional.whenTrue, symbols, scope)
      let whenFalse = try getConstrained(conditional.whenFalse, symbols, scope)
      return getOr(getAnd(condition, whenTrue), getAnd(getNot(condition), whenFalse))
    }
    let conjuncts = getConjuncts(node)
    if conjuncts.count > 1 {
      var joined = FALSE
      for conjunct in conjuncts {
        joined = getOr(joined, try getConstrained(conjunct, symbols, scope))
      }
      return joined
    }
    if let orExpr = isOrExpression(node) {
      let reading: any ContractSyntaxExpression
      let other: any ContractSyntaxExpression
      if mentions(orExpr.left, symbols) {
        reading = orExpr.right
        other = orExpr.left
      } else {
        reading = orExpr.left
        other = orExpr.right
      }
      if mentions(reading, symbols) { return TRUE }
      return getAnd(
        getNot(try lowering.lower(reading, scope).value),
        try getConstrained(other, symbols, scope)
      )
    }
    return TRUE
  }

  func getContractConstrained(
    _ contract: ContractEntry,
    _ symbols: ContractSymbols,
    _ scope: ContractScope
  ) throws -> ContractValue {
    let formula = get(contract)
    let entered = try lowering.enterBody(formula.body, scope)
    if formula.promises.count > 1 {
      return formula.promises.contains { mentions($0, symbols) } ? TRUE : FALSE
    }
    guard let first = formula.promises.first else { return FALSE }
    return try getConstrained(first, symbols, entered.scope)
  }

  func isInitialRead(_ node: any ContractPropertyAccessExpression) -> Bool {
    guard let symbol = getValueSymbol(checker, node.expression) else { return false }
    return symbol.flags.contains(.valueModule)
  }

  func getWitness(
    _ outer: any ContractSyntaxExpression,
    _ field: String,
    _ state: ContractSymbols,
    _ scope: ContractScope,
    _ kept: ContractTerm?
  ) throws -> ContractTerm? {
    let node = skipWrappers(outer)
    func recur(_ child: any ContractSyntaxExpression) throws -> ContractTerm? {
      try getWitness(child, field, state, scope, kept)
    }
    func isState(_ child: any ContractSyntaxExpression) -> Bool {
      guard let symbol = getValueSymbol(checker, skipWrappers(child)) else { return false }
      return state.has(ObjectIdentifier(symbol))
    }
    func choose(
      _ condition: any ContractSyntaxExpression,
      _ whenTrue: ContractTerm?,
      _ whenFalse: ContractTerm?
    ) throws -> ContractTerm? {
      let left = whenTrue ?? kept
      let right = whenFalse ?? kept
      if (whenTrue == nil && whenFalse == nil) || left == nil || right == nil {
        return nil
      }
      guard let left, let right else { return nil }
      let value = getConditional(
        try lowering.lower(condition, scope).value,
        left.value,
        right.value
      )
      return ContractTerm(value: value)
    }
    if let conditional = node as? any ContractConditionalExpression {
      return try choose(
        conditional.condition, recur(conditional.whenTrue), recur(conditional.whenFalse))
    }
    if let orExpr = isOrExpression(node) {
      return try choose(orExpr.left, recur(orExpr.left), recur(orExpr.right))
    }
    let conjuncts = getConjuncts(node)
    if conjuncts.count > 1 {
      for conjunct in conjuncts {
        if let found = try recur(conjunct) { return found }
      }
      return nil
    }
    let sides: (any ContractSyntaxExpression, any ContractSyntaxExpression)?
    if let binary = node as? any ContractBinaryExpression,
      binary.operatorTokenKind == .equalsEqualsEqualsToken
    {
      sides = (binary.left, binary.right)
    } else if let call = node as? any ContractCallExpression,
      contractGetOperatorName(contractModule, call.expression) == "eq",
      call.arguments.count >= 2
    {
      sides = (call.arguments[0], call.arguments[1])
    } else {
      sides = nil
    }
    if let sides {
      for (side, other) in [sides, (sides.1, sides.0)] {
        let inner = skipWrappers(side)
        if let access = inner as? any ContractPropertyAccessExpression,
          access.name.text == field,
          isState(access.expression)
        {
          return try lowering.lower(other, scope)
        }
        if isState(inner) {
          return try lowering.lower(other, scope).fields?.get(field)
        }
      }
      return nil
    }
    guard let call = node as? any ContractCallExpression else { return nil }
    guard let expanded = try lowering.expand(call, scope) else { return nil }
    let inner = ContractSymbols()
    for (index, parameter) in expanded.lambda.parameters.enumerated()
    where call.arguments.indices.contains(index) && isState(call.arguments[index]) {
      for sym in try getSymbols(parameter) { inner.add(sym) }
    }
    if inner.size == 0 { return nil }
    return try getWitness(expanded.result, field, inner, expanded.scope, kept)
  }

  func getOpenVariables(_ nodes: [any ContractNode], _ state: ContractSymbols) -> [StateVariable] {
    let all = OrderedSet(contractModule.variables.map(\.field))
    func collect(_ node: any ContractNode, _ symbols: ContractSymbols) -> OrderedSet<String> {
      if let access = node as? any ContractPropertyAccessExpression {
        if let symbol = getValueSymbol(checker, skipWrappers(access.expression)),
          symbols.has(ObjectIdentifier(symbol))
        {
          return OrderedSet([access.name.text])
        }
        if all.has(access.name.text) && symbols === state && isInitialRead(access) {
          return OrderedSet([access.name.text])
        }
      }
      if node is any ContractIdentifier {
        guard let symbol = getValueSymbol(checker, node) else { return OrderedSet() }
        return symbols.has(ObjectIdentifier(symbol)) ? all : OrderedSet()
      }
      if let conditional = node as? any ContractConditionalExpression {
        let condVars = collect(conditional.condition, symbols)
        let trueVars = collect(conditional.whenTrue, symbols)
        let falseVars = collect(conditional.whenFalse, symbols)
        return orderedSetUnion(condVars, orderedSetIntersection(trueVars, falseVars))
      }
      if let expr = node as? any ContractSyntaxExpression, let orExpr = isOrExpression(expr) {
        return orderedSetIntersection(
          collect(orExpr.left, symbols),
          collect(orExpr.right, symbols)
        )
      }
      if let call = node as? any ContractCallExpression,
        let lambda = lowering.getFormulaLambda(call.expression),
        let lambdaBody = lambda.body
      {
        let inner = ContractSymbols()
        for (index, parameter) in lambda.parameters.enumerated() {
          guard call.arguments.indices.contains(index),
            let symbol = getValueSymbol(checker, skipWrappers(call.arguments[index])),
            symbols.has(ObjectIdentifier(symbol)),
            let paramIdent = parameter.name as? any ContractIdentifier,
            let paramSymbol = getValueSymbol(checker, paramIdent)
          else {
            continue
          }
          inner.add(ObjectIdentifier(paramSymbol))
        }
        return inner.size == 0 ? OrderedSet() : collect(lambdaBody, inner)
      }
      var joined = OrderedSet<String>()
      _ = node.forEachChild { child -> Bool? in
        joined = orderedSetUnion(joined, collect(child, symbols))
        return nil
      }
      return joined
    }
    guard let first = nodes.first else { return contractModule.variables }
    var decided = collect(first, state)
    for node in nodes.dropFirst() {
      decided = orderedSetIntersection(decided, collect(node, state))
    }
    return contractModule.variables.filter { !decided.has($0.field) }
  }

  func bindContract(
    _ contract: ContractEntry,
    _ scope: ContractScope,
    _ args: [ContractTerm],
    _ states: (pre: ContractTerm, post: ContractTerm),
    _ exit: (isReturned: ContractValue, value: ContractTerm, error: ContractTerm)
  ) throws -> ContractScope {
    let lambda = contract.definition.lambda
    let record: ContractTerm
    if exit.isReturned.constant == .bool(true) {
      let fields = OrderedMap<String, ContractTerm>([
        (key: "ok", value: ContractTerm(value: TRUE)),
        (key: "value", value: exit.value),
      ])
      record = getRecord(fields)
    } else if exit.isReturned.constant == .bool(false) {
      let fields = OrderedMap<String, ContractTerm>([
        (key: "ok", value: ContractTerm(value: FALSE)),
        (key: "error", value: exit.error),
      ])
      record = getRecord(fields)
    } else {
      let okFields = OrderedMap<String, ContractTerm>([
        (key: "ok", value: ContractTerm(value: TRUE)),
        (key: "value", value: exit.value),
      ])
      let errFields = OrderedMap<String, ContractTerm>([
        (key: "ok", value: ContractTerm(value: FALSE)),
        (key: "error", value: exit.error),
      ])
      let parts = OrderedMap<String, ContractTerm>([
        (key: "ok", value: ContractTerm(value: exit.isReturned)),
        (key: "value", value: exit.value),
        (key: "error", value: exit.error),
      ])
      let conditional = getConditional(
        exit.isReturned,
        getRecord(okFields).value,
        getRecord(errFields).value
      )
      record = ContractTerm(value: conditional, parts: parts)
    }
    let terms: [ContractTerm] = [getKnownTuple(args), states.pre, states.post, record]
    let sliced = Array(terms.prefix(lambda.parameters.count))
    let locals = try lowering.bindParameters(lambda.parameters, sliced)
    return scopeWith(scope, locals: locals, moduleState: nil)
  }

  func isReplayable(_ outer: any ContractConciseBody, _ ghosts: OrderedSet<String>) -> Bool {
    func isState(_ node: any ContractNode) -> Bool {
      guard let stateType = contractModule.main.stateType else { return false }
      return checker.getTypeAtLocation(node) === stateType
    }
    func isGhostAccess(_ node: any ContractNode) -> Bool {
      guard let access = node as? any ContractPropertyAccessExpression else { return false }
      return ghosts.has(access.name.text) && isState(access.expression)
    }
    func visit(_ node: any ContractNode) -> Bool {
      if isGhostAccess(node) { return false }
      if let access = node as? any ContractPropertyAccessExpression,
        let op = contractGetOperatorName(contractModule, access)
      {
        return !unboundedOperators.contains(op)
      }
      if let call = node as? any ContractCallExpression {
        let op = contractGetOperatorName(contractModule, call.expression)
        if op == "eq" && ghosts.size > 0 && call.arguments.contains(where: isState) {
          return false
        }
        if op == "isIn", call.arguments.count >= 2,
          contractGetOperatorName(contractModule, call.arguments[1]) != nil
        {
          return visit(call.arguments[0])
        }
        if (op == "forall" || op == "exists" || op == "choose") && call.arguments.count == 1 {
          return false
        }
        if let lambda = lowering.getFormulaLambda(call.expression),
          let lambdaBody = lambda.body,
          !visit(lambdaBody)
        {
          return false
        }
      }
      return
        !(node.forEachChild { child -> Bool? in
          visit(child) ? nil : true
        } ?? false)
    }
    func visitClaim(_ claim: any ContractNode) -> Bool {
      if let block = claim as? any ContractBlock {
        return block.statements.allSatisfy { statement in
          if let returnStmt = statement as? any ContractReturnStatement,
            let expression = returnStmt.expression
          {
            return visitClaim(expression)
          }
          return visit(statement)
        }
      }
      guard let expression = claim as? any ContractSyntaxExpression else { return visit(claim) }
      let node = skipWrappers(expression)
      let conjuncts = getConjuncts(node)
      if conjuncts.count > 1 { return conjuncts.allSatisfy(visitClaim) }
      if let orExpr = isOrExpression(node) {
        return visitClaim(orExpr.left) && visitClaim(orExpr.right)
      }
      if let conditional = node as? any ContractConditionalExpression {
        return visit(conditional.condition) && visitClaim(conditional.whenTrue)
          && visitClaim(conditional.whenFalse)
      }
      let sides: [any ContractSyntaxExpression]?
      if let binary = node as? any ContractBinaryExpression,
        binary.operatorTokenKind == .equalsEqualsEqualsToken
      {
        sides = [binary.left, binary.right]
      } else if let call = node as? any ContractCallExpression,
        contractGetOperatorName(contractModule, call.expression) == "eq"
      {
        sides = call.arguments
      } else {
        sides = nil
      }
      if let sides {
        if sides.contains(where: { isGhostAccess(skipWrappers($0)) }) { return true }
        if sides.contains(where: isState) {
          return sides.map(skipWrappers).allSatisfy { side in
            if let literal = side as? any ContractObjectLiteralExpression {
              return literal.properties.allSatisfy { property in
                if let name = contractObjectElementName(property), ghosts.has(name) { return true }
                return visit(property)
              }
            }
            return visit(side)
          }
        }
      }
      if let call = node as? any ContractCallExpression,
        let lambda = lowering.getFormulaLambda(call.expression),
        let lambdaBody = lambda.body
      {
        return call.arguments.allSatisfy(visit) && visitClaim(lambdaBody)
      }
      return visit(node)
    }
    return visitClaim(outer)
  }

  return ContractFormulas(
    get: get,
    mentions: mentions,
    lowerPreconditions: lowerPreconditions,
    lowerPromise: lowerPromise,
    getContractConstrained: getContractConstrained,
    getWitness: getWitness,
    getOpenVariables: getOpenVariables,
    bindContract: bindContract,
    isReplayable: isReplayable,
    getStateSymbols: { definition in
      try getSymbols(definition.lambda.parameters.first)
    }
  )
}
