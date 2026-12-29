/// tla-ts src/contracts/execute.ts
import Foundation

struct Claim {
  let owner: String
  let message: String
  let node: any ContractNode
  let assumptions: [String]
  let goal: ContractValue
  var isEnabledness: Bool?
  var guess: String?
}

enum ContractCompletion {
  case `return`(ContractTerm)
  case `throw`(ContractTerm)
  case `break`
  case `continue`

  var isReturn: Bool {
    if case .return = self { return true }
    return false
  }

  var isThrow: Bool {
    if case .throw = self { return true }
    return false
  }

  var isBreak: Bool {
    if case .break = self { return true }
    return false
  }

  var isContinue: Bool {
    if case .continue = self { return true }
    return false
  }
}

typealias ContractExecState = OrderedMap<String, ContractTerm>

struct ContractCallbackCall {
  let index: Int
  let call: ContractTerm
}

struct ContractExecPath {
  var assumptions: [String]
  var state: ContractExecState
  var locals: ContractTerms
  var callback: ContractCallbackCall?
  var completion: ContractCompletion?
}

struct ContractEvaluation {
  let path: ContractExecPath
  let value: ContractTerm
}

struct ContractLoopFact {
  let guess: String?
  let text: String
  let node: any ContractNode
  let lower: (ContractExecPath) throws -> ContractValue
}

struct ContractProofOptions {
  let contractModule: ContractModule
  let lowering: Lowering
  let formulas: ContractFormulas
  let contract: ContractEntry
  let stepName: String
  let droppedGuesses: OrderedSet<String>
}

struct ContractProof {
  let claims: [Claim]
  let dependencies: OrderedSet<ObjectIdentifier>
  let dependencyFunctions: [ModuleFunction]
  let guesses: OrderedSet<String>?
}

struct ContractLoopCondition {
  let isRising: Bool
  let isStrict: Bool
  let relaxed: BinaryOperator
  let symbol: String
}

struct ContractLoopBound {
  let isRising: Bool
  let isStrict: Bool
  let relaxed: BinaryOperator
  let symbol: String
  let node: any ContractBinaryExpression
}

let contractMaxPaths = 256
var contractUndefinedTerm: ContractTerm {
  ContractTerm(
    text: "\"undefined\"", precedence: ATOM, isSimple: true, constant: .string("undefined"))
}

let contractCompoundOperators: [ContractSyntaxKind: BinaryOperator] = [
  .plusEqualsToken: PLUS,
  .minusEqualsToken: MINUS,
  .asteriskEqualsToken: TIMES,
]

let contractLoopConditions: [ContractSyntaxKind: ContractLoopCondition] = [
  .lessThanToken: ContractLoopCondition(
    isRising: true, isStrict: true, relaxed: AT_MOST, symbol: "<="),
  .lessThanEqualsToken: ContractLoopCondition(
    isRising: true, isStrict: false, relaxed: AT_MOST, symbol: "<="),
  .greaterThanToken: ContractLoopCondition(
    isRising: false, isStrict: true, relaxed: AT_LEAST, symbol: ">="),
  .greaterThanEqualsToken: ContractLoopCondition(
    isRising: false, isStrict: false, relaxed: AT_LEAST, symbol: ">="),
]

func getLoops(_ body: any ContractNode) -> [any ContractIterationStatement] {
  var loops: [any ContractIterationStatement] = []

  func visit(_ node: any ContractNode) -> Bool? {
    if let loop = node as? any ContractIterationStatement { loops.append(loop) }
    if !(node is any ContractFunctionLike) {
      return node.forEachChild(visit)
    }
    return nil
  }

  _ = visit(body)
  return loops
}

func completePath(
  _ path: ContractExecPath,
  _ completion: ContractCompletion?
) -> ContractExecPath {
  var copy = path
  copy.completion = completion
  return copy
}

final class ContractExecution {
  let options: ContractProofOptions
  let contractModule: ContractModule
  let lowering: Lowering
  let formulas: ContractFormulas
  let contract: ContractEntry
  let checker: any ContractTypeChecker
  let subject: ModuleFunction
  let formula: ContractFormula
  let names: Names
  var claims: [Claim] = []
  let guesses = OrderedSet<String>()
  let dependencies = OrderedSet<ObjectIdentifier>()
  var dependencyFunctions: [ModuleFunction] = []
  let start: ContractExecState
  let sourceVariables: OrderedMap<ObjectIdentifier, StateVariable>
  let loops: [any ContractIterationStatement]
  let running: OrderedSet<ObjectIdentifier>
  let formulaScope: ContractScope
  let localSymbols = OrderedMap<ObjectIdentifier, any ContractSymbol>()
  var args: [ContractTerm] = []

  init(_ options: ContractProofOptions) throws {
    self.options = options
    self.contractModule = options.contractModule
    self.lowering = options.lowering
    self.formulas = options.formulas
    self.contract = options.contract
    self.checker = options.contractModule.checker
    self.subject = options.contract.subject
    self.formula = options.formulas.get(options.contract)
    self.names = try options.contractModule.createLocalNames()
    let start = ContractExecState()
    for variable in options.contractModule.variables {
      start.set(variable.field, ContractTerm(value: simple(variable.name)))
    }
    self.start = start
    let sourceVariables = OrderedMap<ObjectIdentifier, StateVariable>()
    for variable in options.contractModule.variables {
      if let source = variable.source {
        let symbol = try contractGetPresent(getValueSymbol(checker, source.name))
        sourceVariables.set(ObjectIdentifier(symbol), variable)
      }
    }
    self.sourceVariables = sourceVariables
    self.loops = subject.node.body.map(getLoops) ?? []
    if contract.loops.count > loops.count {
      throw TlaTypeScriptError(
        "\(subject.name) has \(loops.count) loops, and \(contract.loops.count) TLA.loopInvariant calls",
        contract.loops[loops.count])
    }
    self.running = OrderedSet<ObjectIdentifier>([ObjectIdentifier(subject.symbol)])
    self.formulaScope = ContractScope(kind: .formula, locals: ContractTerms(), names: names)
  }

  func recordBindingName(_ name: any ContractBindingName) {
    if name is any ContractIdentifier, let symbol = getValueSymbol(checker, name) {
      localSymbols.set(ObjectIdentifier(symbol), symbol)
      return
    }
    if let pattern = name as? any ContractArrayBindingPattern {
      for element in pattern.elements {
        if let binding = element as? any ContractBindingElement {
          recordBindingName(binding.name)
        }
      }
    }
  }

  func addClaim(
    _ path: ContractExecPath,
    _ message: String,
    _ node: any ContractNode,
    _ goal: ContractValue,
    isEnabledness: Bool? = nil,
    guess: String? = nil
  ) {
    if goal.constant == .bool(true) { return }
    claims.append(
      Claim(
        owner: subject.name,
        message: message,
        node: node,
        assumptions: path.assumptions,
        goal: goal,
        isEnabledness: isEnabledness,
        guess: guess))
  }

  func assume(_ path: ContractExecPath, _ fact: ContractValue) -> ContractExecPath {
    if fact.constant == .bool(true) { return path }
    var updated = path
    updated.assumptions.append(fact.text)
    return updated
  }

  func isReachable(_ condition: ContractValue) -> Bool {
    condition.constant != .bool(false)
  }

  func declareName(
    _ path: ContractExecPath,
    _ base: String,
    _ domain: String?
  ) -> (value: ContractTerm, path: ContractExecPath) {
    let value = ContractTerm(value: simple(names.getFresh(base)))
    var updated = path
    let suffix = domain.map { " \\in \($0)" } ?? ""
    updated.assumptions.append("NEW \(value.text)\(suffix)")
    return (value, updated)
  }

  func nameValue(
    _ path: ContractExecPath,
    _ base: String,
    _ value: ContractTerm,
    _ domain: String?
  ) -> (path: ContractExecPath, value: ContractTerm) {
    if value.isSimple == true { return (path, value) }
    let declared = declareName(path, base, domain)
    return (assume(declared.path, getEqual(declared.value, value).value), declared.value)
  }

  func getScope(_ path: ContractExecPath) -> ContractScope {
    let state = ContractTerms()
    for entry in sourceVariables.entries {
      let value = path.state.get(entry.value.field)
      if let value { state.set(entry.key, value) }
    }
    return ContractScope(
      kind: .code,
      locals: path.locals,
      names: names,
      state: state,
      onIndex: { claim, node in
        let parentText = node.parent?.getText() ?? node.getText()
        self.addClaim(
          path,
          "\(parentText) can read outside the array",
          node,
          claim.value)
      })
  }

  func getContractScope(
    _ bound: ContractEntry,
    _ args: [ContractTerm],
    _ before: ContractExecState,
    _ after: ContractExecState,
    _ isReturned: Bool,
    _ value: ContractTerm
  ) throws -> ContractScope {
    try formulas.bindContract(
      bound,
      formulaScope,
      args,
      (pre: getState(before, .current), post: getState(after, .next)),
      (isReturned: isReturned ? TRUE : FALSE, value: value, error: value))
  }

  func getContractArguments(
    _ values: [ContractTerm],
    _ callback: ContractCallbackCall?
  ) -> [ContractTerm] {
    values.enumerated().map { index, value in
      if formula.callbacks.has(index) {
        if let callback, callback.index == index {
          return getKnownTuple([callback.call])
        }
        return getKnownTuple([])
      }
      return value
    }
  }

  func hasCallback(_ moduleFunction: ModuleFunction) -> Bool {
    moduleFunction.node.parameters.contains { parameter in
      !checker.getTypeAtLocation(parameter).getCallSignatures().isEmpty
    }
  }

  func getDomainOf(_ node: any ContractNode) throws -> String? {
    try getValueDomain(checker, checker.getTypeAtLocation(node), node)
  }

  func checkSharing(_ outer: any ContractSyntaxExpression) throws {
    let node = skipWrappers(outer)
    guard contractModule.isMutatingObjects, isObjectType(checker.getTypeAtLocation(node)) else {
      return
    }
    if let array = node as? any ContractArrayLiteralExpression {
      for part in array.elements where !(part is any ContractSpreadElement) {
        try checkSharing(part)
      }
      return
    }
    if let object = node as? any ContractObjectLiteralExpression {
      for property in object.properties {
        if let assign = property as? any ContractPropertyAssignment {
          try checkSharing(assign.initializer)
        }
      }
      return
    }
    throw TlaTypeScriptError(
      "\(node.getText()) shares an object, which this module also changes in place, so tla-ts can't tell which names see a change: copy the object, or build a new one for each change",
      node)
  }

  func hasEffect(_ node: any ContractNode) -> Bool {
    if isAssignment(node)
      || isUpdate(node)
      || node is any ContractCallExpression
      || node is any ContractAwaitExpression
      || node is any ContractFunctionLike
    {
      return true
    }
    return node.forEachChild { child in
      hasEffect(child) ? true : nil
    } ?? false
  }

  func continueEach(
    _ evaluations: [ContractEvaluation],
    _ run: (ContractEvaluation) throws -> [ContractEvaluation]
  ) rethrows -> [ContractEvaluation] {
    var result: [ContractEvaluation] = []
    for evaluation in evaluations {
      if evaluation.path.completion == nil {
        result.append(contentsOf: try run(evaluation))
      } else {
        result.append(evaluation)
      }
    }
    return result
  }

  func split(
    _ path: ContractExecPath,
    _ condition: ContractValue
  ) -> (whenTrue: [ContractExecPath], whenFalse: [ContractExecPath]) {
    let negated = getNot(condition)
    return (
      whenTrue: isReachable(condition) ? [assume(path, condition)] : [],
      whenFalse: isReachable(negated) ? [assume(path, negated)] : []
    )
  }

  func evaluateAll(
    _ nodes: [any ContractSyntaxExpression],
    _ path: ContractExecPath
  ) throws -> [(path: ContractExecPath, values: [ContractTerm])] {
    var results: [(path: ContractExecPath, values: [ContractTerm])] = [(path, [])]
    for node in nodes {
      var next: [(path: ContractExecPath, values: [ContractTerm])] = []
      for result in results {
        if result.path.completion != nil {
          next.append(result)
          continue
        }
        for evaluation in try evaluate(node, result.path) {
          next.append((evaluation.path, result.values + [evaluation.value]))
        }
      }
      results = next
    }
    return results
  }

  func getOperands(_ node: any ContractSyntaxExpression) throws -> [any ContractSyntaxExpression] {
    if let access = node as? any ContractPropertyAccessExpression { return [access.expression] }
    if let element = node as? any ContractElementAccessExpression {
      return [element.expression, element.argumentExpression]
    }
    if let prefix = node as? any ContractPrefixUnaryExpression { return [prefix.operand] }
    if let binary = node as? any ContractBinaryExpression { return [binary.left, binary.right] }
    if let array = node as? any ContractArrayLiteralExpression {
      return array.elements.map { element in
        (element as? any ContractSpreadElement)?.expression ?? element
      }
    }
    if let object = node as? any ContractObjectLiteralExpression {
      var operands: [any ContractSyntaxExpression] = []
      for property in object.properties {
        if let spread = property as? any ContractSpreadAssignment {
          operands.append(spread.expression)
        } else if let assign = property as? any ContractPropertyAssignment {
          if let computed = assign.name as? any ContractComputedPropertyName {
            operands.append(computed.expression)
          }
          operands.append(assign.initializer)
        }
      }
      return operands
    }
    throw TlaTypeScriptError("tla-ts can't follow \(node.getText())", node)
  }

  func evaluate(
    _ outer: any ContractSyntaxExpression,
    _ path: ContractExecPath
  ) throws -> [ContractEvaluation] {
    let node = skipWrappers(outer)
    if !hasEffect(node) {
      return [ContractEvaluation(path: path, value: try lowering.lower(node, getScope(path)))]
    }
    if let call = node as? any ContractCallExpression {
      return try evaluateCall(call, path)
    }
    if isAssignment(node), let binary = node as? any ContractBinaryExpression {
      return try evaluateAssignment(binary, path)
    }
    if isUpdate(node) {
      let operand: any ContractSyntaxExpression
      let isIncrement: Bool
      let isPostfix: Bool
      if let prefix = node as? any ContractPrefixUnaryExpression {
        operand = prefix.operand
        isIncrement = prefix.operatorKind == .plusPlusToken
        isPostfix = false
      } else if let postfix = node as? any ContractPostfixUnaryExpression {
        operand = postfix.operand
        isIncrement = postfix.operatorKind == .plusPlusToken
        isPostfix = true
      } else {
        throw TlaInvariantError("A value that must be present is missing")
      }
      let old = try contractGetPresent(try evaluate(operand, path).first)
      let step = isIncrement ? PLUS : MINUS
      let nextValue = ContractTerm(value: getBinary(step, old.value.value, getNumber(1)))
      return try write(operand, nextValue, old.path).map { written in
        ContractEvaluation(path: written.path, value: isPostfix ? old.value : written.value)
      }
    }
    if let conditional = node as? any ContractConditionalExpression {
      return try continueEach(try evaluate(conditional.condition, path)) { tested in
        let branches = split(tested.path, tested.value.value)
        var results: [ContractEvaluation] = []
        for branch in branches.whenTrue {
          results.append(contentsOf: try evaluate(conditional.whenTrue, branch))
        }
        for branch in branches.whenFalse {
          results.append(contentsOf: try evaluate(conditional.whenFalse, branch))
        }
        return results
      }
    }
    if let binary = node as? any ContractBinaryExpression,
      binary.operatorTokenKind == .ampersandAmpersandToken
        || binary.operatorTokenKind == .barBarToken,
      isBooleanType(checker.getTypeAtLocation(binary.left))
    {
      let isAnd = binary.operatorTokenKind == .ampersandAmpersandToken
      return try continueEach(try evaluate(binary.left, path)) { tested in
        let branches = split(tested.path, tested.value.value)
        let taken = isAnd ? branches.whenTrue : branches.whenFalse
        let skipped = isAnd ? branches.whenFalse : branches.whenTrue
        var results: [ContractEvaluation] = []
        for branch in taken {
          results.append(contentsOf: try evaluate(binary.right, branch))
        }
        let fallback = ContractTerm(value: try getConstant(.bool(!isAnd), node))
        for branch in skipped {
          results.append(ContractEvaluation(path: branch, value: fallback))
        }
        return results
      }
    }
    let operands = try getOperands(node)
    return try evaluateAll(operands, path).map { result in
      if result.path.completion != nil {
        return ContractEvaluation(path: result.path, value: contractUndefinedTerm)
      }
      var scope = getScope(result.path)
      let evaluated = OrderedMap<ObjectIdentifier, ContractTerm>()
      for (index, operand) in operands.enumerated() where index < result.values.count {
        evaluated.set(ObjectIdentifier(skipWrappers(operand)), result.values[index])
      }
      scope.evaluated = evaluated
      return ContractEvaluation(path: result.path, value: try lowering.lower(node, scope))
    }
  }

  func evaluateAssignment(
    _ node: any ContractBinaryExpression,
    _ path: ContractExecPath
  ) throws -> [ContractEvaluation] {
    let operatorToken = node.operatorTokenKind
    if !(skipWrappers(node.left) is any ContractIdentifier) && hasEffect(node.right) {
      throw TlaTypeScriptError(
        "Give the assigned value a name first: JavaScript reads the place it goes to before it runs this call",
        node.right)
    }
    if operatorToken == .equalsToken {
      try checkSharing(node.right)
      return try continueEach(try evaluate(node.right, path)) { assigned in
        try write(node.left, assigned.value, assigned.path)
      }
    }
    guard let `operator` = contractCompoundOperators[operatorToken] else {
      throw TlaTypeScriptError("tla-ts can't follow \(node.operatorTokenText)", node)
    }
    return try continueEach(try evaluate(node.left, path)) { old in
      try continueEach(try evaluate(node.right, old.path)) { added in
        try write(
          node.left,
          ContractTerm(value: getBinary(`operator`, old.value.value, added.value.value)),
          added.path)
      }
    }
  }

  func write(
    _ outer: any ContractSyntaxExpression,
    _ value: ContractTerm,
    _ path: ContractExecPath
  ) throws -> [ContractEvaluation] {
    let target = skipWrappers(outer)
    if target is any ContractIdentifier {
      let symbol = try contractGetPresent(getValueSymbol(checker, target))
      let symbolId = ObjectIdentifier(symbol)
      let named = nameValue(path, target.getText(), value, try getDomainOf(target))
      if let variable = sourceVariables.get(symbolId) {
        var updated = named.path
        let state = path.state.copy()
        state.set(variable.field, named.value)
        updated.state = state
        return [ContractEvaluation(path: updated, value: named.value)]
      }
      if !path.locals.has(symbolId) {
        throw TlaTypeScriptError("tla-ts can't write \(target.getText()) here", target)
      }
      var updated = named.path
      let locals = path.locals.copy()
      locals.set(symbolId, named.value)
      updated.locals = locals
      return [ContractEvaluation(path: updated, value: named.value)]
    }
    let targetExpr: any ContractSyntaxExpression
    let propertyAccess = target as? any ContractPropertyAccessExpression
    let elementAccess = target as? any ContractElementAccessExpression
    if let propertyAccess {
      targetExpr = propertyAccess.expression
    } else if let elementAccess {
      targetExpr = elementAccess.expression
    } else {
      throw TlaTypeScriptError("tla-ts can't write \(target.getText())", target)
    }
    if let elementAccess, hasEffect(elementAccess.argumentExpression) {
      throw TlaTypeScriptError(
        "Give this index a name first: it changes the state it indexes", target)
    }
    let targetType = checker.getTypeAtLocation(targetExpr)
    if propertyAccess != nil && checker.isArrayLikeType(targetType) {
      throw TlaTypeScriptError("tla-ts can't write \(target.getText())", target)
    }
    let object = try lowering.lower(targetExpr, getScope(path))
    let key: ContractTerm
    if let propertyAccess {
      key = ContractTerm(value: try getConstant(.string(propertyAccess.name.text), target))
    } else if let elementAccess {
      key = try lowering.lowerIndex(
        object, elementAccess.argumentExpression, targetType, getScope(path))
    } else {
      throw TlaInvariantError("A value that must be present is missing")
    }
    let updatedObject = ContractTerm(
      value: atom("[\(object.text) EXCEPT ![\(key.text)] = \(value.text)]"))
    return try write(targetExpr, updatedObject, path).map { written in
      ContractEvaluation(path: written.path, value: value)
    }
  }

  func declareState(_ path: ContractExecPath) throws -> ContractExecPath {
    var current = path
    for variable in contractModule.variables {
      let domain = try getValueDomain(checker, variable.type, variable.node)
      let declared = declareName(current, variable.name, domain)
      var next = declared.path
      let state = current.state.copy()
      state.set(variable.field, declared.value)
      next.state = state
      current = next
    }
    return current
  }

  func evaluateCallback(
    _ node: any ContractCallExpression,
    _ parameter: any ContractSyntaxExpression,
    _ path: ContractExecPath,
    _ index: Int
  ) throws -> [ContractEvaluation] {
    if path.callback != nil {
      throw TlaTypeScriptError(
        "tla-ts proves a function that calls its callback once at most", node)
    }
    for argument in node.arguments { try checkSharing(argument) }
    var results: [ContractEvaluation] = []
    for called in try evaluateAll(node.arguments, path) {
      if called.path.completion != nil {
        results.append(ContractEvaluation(path: called.path, value: contractUndefinedTerm))
        continue
      }
      let callArgs = getKnownTuple(called.values)

      func getInvariant(
        _ invariant: OperatorDefinition,
        _ state: ContractExecState
      ) throws -> ContractValue {
        try lowerPredicate(lowering, invariant, getState(state, .current), formulaScope)
      }

      func createCall(_ exit: OrderedMap<String, ContractTerm>) -> ContractCallbackCall {
        let fields = OrderedMap<String, ContractTerm>()
        fields.set("args", callArgs)
        fields.set("exit", getRecord(exit))
        return ContractCallbackCall(index: index, call: getRecord(fields))
      }

      for invariant in contractModule.invariants {
        addClaim(
          called.path,
          "\(invariant.name) can be false when \(subject.name) calls \(parameter.getText()), which may call this module again",
          node,
          try getInvariant(invariant, called.path.state))
      }
      var havocked = try declareState(called.path)
      for invariant in contractModule.invariants {
        havocked = assume(havocked, try getInvariant(invariant, havocked.state))
      }
      let replied = declareName(havocked, "reply", try getDomainOf(node))
      let thrown = declareName(havocked, "error", nil)
      let okExit = OrderedMap<String, ContractTerm>()
      okExit.set("ok", ContractTerm(value: TRUE))
      okExit.set("value", replied.value)
      var returnPath = replied.path
      returnPath.callback = createCall(okExit)
      let errExit = OrderedMap<String, ContractTerm>()
      errExit.set("ok", ContractTerm(value: FALSE))
      errExit.set("error", thrown.value)
      var throwPath = thrown.path
      throwPath.callback = createCall(errExit)
      throwPath.completion = .throw(thrown.value)
      results.append(ContractEvaluation(path: returnPath, value: replied.value))
      results.append(ContractEvaluation(path: throwPath, value: contractUndefinedTerm))
    }
    return results
  }

  func evaluateContractedCall(
    _ node: any ContractCallExpression,
    _ callee: ContractEntry,
    _ args: [ContractTerm],
    _ path: ContractExecPath
  ) throws -> [ContractEvaluation] {
    let calleeId = ObjectIdentifier(callee.subject.symbol)
    if !dependencies.has(calleeId) {
      dependencies.add(calleeId)
      dependencyFunctions.append(callee.subject)
    }
    let required = try getContractScope(
      callee, args, path.state, path.state, true, contractUndefinedTerm)
    for precondition in formulas.get(callee).preconditions {
      addClaim(
        path,
        "This call of \(callee.subject.name) doesn't establish \(describePrecondition(precondition)), without which its contract promises nothing",
        node,
        try lowerPrecondition(lowering, precondition, required))
    }

    func settle(_ isReturn: Bool) throws -> [ContractEvaluation] {
      let changed = callee.subject.isWriting ? try declareState(path) : path
      let settled = declareName(
        changed,
        isReturn ? "\(callee.subject.name)_result" : "error",
        isReturn ? try getDomainOf(node) : nil)
      let scope = try getContractScope(
        callee, args, path.state, changed.state, isReturn, settled.value)
      let promise = try formulas.lowerPromise(callee, scope)
      let documented: ContractValue
      if isReturn {
        documented = TRUE
      } else {
        documented = try formulas.getContractConstrained(callee, formulas.get(callee).exit, scope)
      }
      if !isReachable(promise) || !isReachable(documented) { return [] }
      let promised = assume(assume(settled.path, promise), documented)
      if isReturn {
        return [ContractEvaluation(path: promised, value: settled.value)]
      }
      return [
        ContractEvaluation(
          path: completePath(promised, .throw(settled.value)),
          value: contractUndefinedTerm)
      ]
    }

    return (try settle(true)) + (try settle(false))
  }

  func evaluateCall(
    _ node: any ContractCallExpression,
    _ path: ContractExecPath
  ) throws -> [ContractEvaluation] {
    if isPush(node), let access = node.expression as? any ContractPropertyAccessExpression {
      let array = access.expression
      if !checker.isArrayType(checker.getTypeAtLocation(array))
        || node.arguments.count != 1
        || !(node.parent is any ContractExpressionStatement)
      {
        throw TlaTypeScriptError("Push one element, in a statement of its own", node)
      }
      try checkSharing(node.arguments[0])
      return try continueEach(try evaluate(node.arguments[0], path)) { added in
        let loweredArray = try lowering.lower(array, getScope(added.path))
        let appended = ContractTerm(
          value: getApplication("Append", [loweredArray.value, added.value.value]))
        return try write(array, appended, added.path)
      }
    }
    let symbol = getValueSymbol(checker, node.expression)
    if let decl = symbol?.valueDeclaration as? any ContractParameterDeclaration,
      decl.parent === subject.node,
      let paramIndex = subject.node.parameters.firstIndex(where: { $0 === decl })
    {
      return try evaluateCallback(node, node.expression, path, paramIndex)
    }
    let callee = symbol.flatMap { contractModule.functions.get(ObjectIdentifier($0)) }
    guard let symbol, let callee else {
      throw TlaTypeScriptError(
        "tla-ts knows nothing about \(node.expression.getText()): it proves calls of the module's own functions and of callbacks",
        node)
    }
    let symbolId = ObjectIdentifier(symbol)
    if running.has(symbolId) {
      throw TlaTypeScriptError("tla-ts can't prove \(callee.name), which calls itself", node)
    }
    if node.arguments.count != callee.node.parameters.count {
      throw TlaTypeScriptError("Pass every argument of \(callee.name)", node)
    }
    for argument in node.arguments { try checkSharing(argument) }
    if hasCallback(callee) {
      throw TlaTypeScriptError(
        "tla-ts can't prove a call of \(callee.name), which takes a callback, from inside its own module",
        node)
    }
    let calleeContract = contractModule.contracts.get(symbolId)
    if calleeContract == nil && callee.isWriting && callee.isExported {
      addClaim(
        path,
        "\(subject.name) calls \(callee.name), which changes the state and has no contract: export const … = TLA.contract(\(callee.name), …)",
        node,
        FALSE)
      return []
    }
    var results: [ContractEvaluation] = []
    for called in try evaluateAll(node.arguments, path) {
      if called.path.completion != nil {
        results.append(ContractEvaluation(path: called.path, value: contractUndefinedTerm))
        continue
      }
      if let calleeContract {
        results.append(
          contentsOf: try evaluateContractedCall(node, calleeContract, called.values, called.path))
        continue
      }
      if let body = callee.node.body, !getLoops(body).isEmpty {
        throw TlaTypeScriptError(
          "\(callee.name) has a loop: export it and give it a contract", node)
      }
      running.add(symbolId)
      defer { running.delete(symbolId) }
      for ended in try executeFunction(callee, called.values, called.path) {
        var nextPath = ended
        nextPath.locals = called.path.locals
        if case .return(let returnValue) = ended.completion {
          nextPath.completion = nil
          results.append(ContractEvaluation(path: nextPath, value: returnValue))
        } else {
          results.append(ContractEvaluation(path: nextPath, value: contractUndefinedTerm))
        }
      }
    }
    return results
  }
}

func proveContract(_ options: ContractProofOptions) throws -> ContractProof {
  let execution = try ContractExecution(options)
  let contractModule = options.contractModule
  let checker = contractModule.checker
  let subject = execution.subject
  let formula = execution.formula
  let lowering = execution.lowering
  var path = ContractExecPath(
    assumptions: contractModule.variables.isEmpty ? [] : [contractModule.generated.typeOk],
    state: execution.start,
    locals: ContractTerms(),
    callback: nil,
    completion: nil)
  let args = try subject.node.parameters.map { parameter -> ContractTerm in
    let type = checker.getTypeAtLocation(parameter)
    if !type.getCallSignatures().isEmpty { return ContractTerm(value: simple("callback")) }
    if contractModule.isMutatingObjects && isObjectType(type) {
      throw TlaTypeScriptError(
        "This module changes objects in place, and a caller may pass one of them here: pass a number, a string or a boolean",
        parameter)
    }
    let declared = execution.declareName(
      path,
      parameter.name.getText(),
      try getValueDomain(checker, type, parameter))
    path = declared.path
    return declared.value
  }
  execution.args = args
  let entry = try execution.getContractScope(
    options.contract,
    execution.getContractArguments(args, nil),
    execution.start,
    execution.start,
    true,
    contractUndefinedTerm)
  for node in formula.preconditions {
    path = execution.assume(path, try lowerPrecondition(lowering, node, entry))
  }
  if execution.hasCallback(subject) {
    for invariant in contractModule.invariants {
      path = execution.assume(path, simple(invariant.name))
    }
  }
  for ended in try execution.executeFunction(subject, args, path) {
    try execution.claimContract(ended)
  }
  return ContractProof(
    claims: execution.claims,
    dependencies: execution.dependencies,
    dependencyFunctions: execution.dependencyFunctions,
    guesses: execution.loops.isEmpty ? nil : execution.guesses)
}
