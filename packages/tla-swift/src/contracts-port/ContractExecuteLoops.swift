/// tla-ts src/contracts/execute.ts
import Foundation

extension ContractExecution {
  func executeFunction(
    _ moduleFunction: ModuleFunction,
    _ args: [ContractTerm],
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    let node = moduleFunction.node
    if node.hasAsteriskToken || node.modifiers.contains(.asyncKeyword) {
      throw TlaTypeScriptError(
        "tla-ts proves functions that run to their end in one step", node)
    }
    for parameter in node.parameters { recordBindingName(parameter.name) }
    var entered = path
    entered.locals = try lowering.bindParameters(node.parameters, args)
    let body = try contractGetPresent(node.body)
    if let block = body as? any ContractBlock {
      return try executeBlock(block.statements, entered).map { ended in
        ended.completion == nil ? completePath(ended, .return(contractUndefinedTerm)) : ended
      }
    }
    let expr = try contractGetPresent(body as? any ContractSyntaxExpression)
    try checkSharing(expr)
    return try evaluate(expr, entered).map { evaluation in
      evaluation.path.completion == nil
        ? completePath(evaluation.path, .return(evaluation.value))
        : evaluation.path
    }
  }

  func executeBlock(
    _ statements: [any ContractStatement],
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    var paths = [path]
    for statement in statements {
      var continued: [ContractExecPath] = []
      for current in paths {
        if current.completion == nil {
          continued.append(contentsOf: try execute(statement, current))
        } else {
          continued.append(current)
        }
      }
      if continued.count > contractMaxPaths {
        throw TlaTypeScriptError(
          "\(subject.name) has more than \(contractMaxPaths) paths: give a part of it its own contract",
          statement)
      }
      paths = continued
    }
    return paths
  }

  func declareLocal(
    _ declaration: any ContractVariableDeclaration,
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    guard let name = declaration.name as? any ContractIdentifier,
      let initializer = declaration.initializer
    else {
      throw TlaTypeScriptError("Give each variable one name and a value", declaration)
    }
    try checkSharing(initializer)
    return try evaluate(initializer, path).map { evaluation in
      if evaluation.path.completion != nil { return evaluation.path }
      let named = nameValue(evaluation.path, name.text, evaluation.value, try getDomainOf(name))
      var updated = named.path
      let locals = evaluation.path.locals.copy()
      let symbol = try contractGetPresent(getValueSymbol(checker, name))
      localSymbols.set(ObjectIdentifier(symbol), symbol)
      locals.set(ObjectIdentifier(symbol), named.value)
      updated.locals = locals
      return updated
    }
  }

  func lowerAt(
    _ node: any ContractSyntaxExpression,
    _ path: ContractExecPath
  ) throws -> ContractTerm {
    var scope = getScope(path)
    scope.onIndex = nil
    return try lowering.lower(node, scope)
  }

  func getBounds(_ condition: (any ContractSyntaxExpression)?) -> [ContractLoopBound] {
    guard let condition else { return [] }
    return getConjuncts(condition).compactMap { node in
      guard let binary = node as? any ContractBinaryExpression,
        let comparison = contractLoopConditions[binary.operatorTokenKind],
        !hasEffect(node)
      else {
        return nil
      }
      return ContractLoopBound(
        isRising: comparison.isRising,
        isStrict: comparison.isStrict,
        relaxed: comparison.relaxed,
        symbol: comparison.symbol,
        node: binary)
    }
  }

  func lowerLimit(
    _ bound: ContractLoopBound,
    _ path: ContractExecPath
  ) throws -> ContractTerm {
    let right = try lowerAt(bound.node.right, path)
    if bound.isStrict { return right }
    return ContractTerm(
      value: getBinary(bound.isRising ? PLUS : MINUS, right.value, getNumber(1)))
  }

  func lowerDistance(
    _ bound: ContractLoopBound,
    _ path: ContractExecPath
  ) throws -> ContractTerm {
    let left = try lowerAt(bound.node.left, path)
    let limit = try lowerLimit(bound, path)
    let value =
      bound.isRising
      ? getBinary(MINUS, limit.value, left.value)
      : getBinary(MINUS, left.value, limit.value)
    return ContractTerm(value: value)
  }

  func describeLimit(_ bound: ContractLoopBound) -> String {
    let suffix = bound.isStrict ? "" : (bound.isRising ? " + 1" : " - 1")
    return "\(bound.node.right.getText())\(suffix)"
  }

  func getCounterFacts(
    _ loop: any ContractIterationStatement,
    _ entry: ContractExecPath
  ) -> [ContractLoopFact] {
    let steps = OrderedMap<
      ObjectIdentifier, (symbol: any ContractSymbol, directions: OrderedSet<Int>)
    >()

    func visit(_ node: any ContractNode) -> Bool? {
      let target: (any ContractSyntaxExpression)?
      if isAssignment(node), let binary = node as? any ContractBinaryExpression {
        target = binary.left
      } else if let prefix = node as? any ContractPrefixUnaryExpression, isUpdate(prefix) {
        target = prefix.operand
      } else if let postfix = node as? any ContractPostfixUnaryExpression, isUpdate(postfix) {
        target = postfix.operand
      } else {
        target = nil
      }
      if let target, let symbol = getValueSymbol(checker, skipWrappers(target)) {
        let symbolId = ObjectIdentifier(symbol)
        if entry.locals.has(symbolId) {
          let isAdding: Bool
          let isCounting: Bool
          if isUpdate(node) {
            if let prefix = node as? any ContractPrefixUnaryExpression {
              isAdding = prefix.operatorKind == .plusPlusToken
            } else if let postfix = node as? any ContractPostfixUnaryExpression {
              isAdding = postfix.operatorKind == .plusPlusToken
            } else {
              isAdding = false
            }
            isCounting = true
          } else if isAssignment(node), let binary = node as? any ContractBinaryExpression {
            isAdding = binary.operatorTokenKind == .plusEqualsToken
            isCounting =
              binary.right is any ContractNumericLiteral
              && (isAdding || binary.operatorTokenKind == .minusEqualsToken)
          } else {
            isAdding = false
            isCounting = false
          }
          let entryPair = steps.get(symbolId) ?? (symbol: symbol, directions: OrderedSet<Int>())
          entryPair.directions.add(isCounting ? (isAdding ? 1 : -1) : 0)
          steps.set(symbolId, entryPair)
        }
      }
      return node.forEachChild(visit)
    }

    _ = visit(loop)
    var facts: [ContractLoopFact] = []
    for entryItem in steps.entries {
      let symbol = entryItem.value.symbol
      let directions = entryItem.value.directions
      guard directions.size == 1, let direction = directions.items.first, direction != 0 else {
        continue
      }
      guard let first = entry.locals.get(entryItem.key) else { continue }
      let isRising = direction == 1
      let symbolId = entryItem.key
      facts.append(
        ContractLoopFact(
          guess: symbol.name,
          text: "\(symbol.name) \(isRising ? ">=" : "<=") \(first.text)",
          node: loop,
          lower: { path in
            let current = try contractGetPresent(path.locals.get(symbolId))
            return getBinary(isRising ? AT_LEAST : AT_MOST, current.value, first.value)
          }))
    }
    return facts
  }

  func getPromiseFacts(
    _ loop: any ContractIterationStatement,
    _ bounds: [ContractLoopBound]
  ) -> [ContractLoopFact] {
    let siblings = (loop.parent as? any ContractBlock)?.statements
    let next: (any ContractStatement)?
    if let siblings, let loopIndex = siblings.firstIndex(where: { $0 === loop }),
      loopIndex + 1 < siblings.count
    {
      next = siblings[loopIndex + 1]
    } else {
      next = nil
    }
    let returned = (next as? any ContractReturnStatement)?.expression
    let isKnown = next == nil || (returned.map { !hasEffect($0) } ?? false)
    guard formula.promises.count == 1 else { return [] }
    return getConjuncts(formula.promises[0])
      .filter { isKnown || !formulas.mentions($0, formula.exit) }
      .map { node in
        ContractLoopFact(
          guess: node.getText(),
          text: "\(node.getText()) so far",
          node: loop,
          lower: { path in
            let exitValue = try returned.map { try self.lowerAt($0, path) } ?? contractUndefinedTerm
            let scope = try self.getContractScope(
              self.contract,
              self.getContractArguments(self.args, path.callback),
              self.start,
              path.state,
              true,
              exitValue)
            var prefix: ContractScopePrefix?
            for bound in bounds where bound.isRising && bound.isStrict {
              let length = try self.lowerAt(bound.node.right, path).text
              if length.hasPrefix("Len(") {
                prefix = ContractScopePrefix(
                  length: length,
                  end: try self.lowerAt(bound.node.left, path))
                break
              }
            }
            var bodyScope = try self.lowering.enterBody(self.formula.body, scope).scope
            bodyScope.prefix = prefix
            return try self.lowering.lower(node, bodyScope).value
          })
      }
  }

  func getWrittenFacts(
    _ invariant: (any ContractArrowFunction)?,
    _ entry: ContractExecPath
  ) throws -> [ContractLoopFact] {
    guard let invariant, let body = invariant.body, !(body is any ContractBlock),
      let bodyExpr = body as? any ContractSyntaxExpression
    else {
      return []
    }
    let symbolNames = OrderedMap<ObjectIdentifier, String>()
    for local in entry.locals.entries {
      if let symbol = localSymbols.get(local.key) {
        symbolNames.set(local.key, symbol.name)
      }
    }

    func getVisible(_ path: ContractExecPath) -> OrderedMap<String, ContractTerm> {
      let map = OrderedMap<String, ContractTerm>()
      for entryItem in path.locals.entries {
        let name = symbolNames.get(entryItem.key) ?? ""
        if !name.isEmpty { map.set(name, entryItem.value) }
      }
      return map
    }

    let localsParam = invariant.parameters.count > 3 ? invariant.parameters[3] : nil
    let visible = getVisible(entry)
    if let localsParam {
      for property in checker.getTypeAtLocation(localsParam).getProperties() {
        if !visible.has(property.name) {
          throw TlaTypeScriptError(
            "\(subject.name) has no variable \(property.name) at this loop",
            localsParam)
        }
      }
    }
    return getConjuncts(bodyExpr).map { node in
      ContractLoopFact(
        guess: nil,
        text: node.getText(),
        node: node,
        lower: { path in
          let tupleArgs = [
            getKnownTuple(self.getContractArguments(self.args, path.callback)),
            getState(self.start, .current),
            getState(path.state, .next),
            getRecord(getVisible(path)),
          ]
          var scope = self.formulaScope
          scope.locals = try self.lowering.bindParameters(
            invariant.parameters,
            Array(tupleArgs.prefix(invariant.parameters.count)))
          return try self.lowering.lower(node, scope).value
        })
    }
  }

  func executeLoop(
    _ node: any ContractIterationStatement,
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    let whileLoop = node as? any ContractWhileStatement
    let forLoop = node as? any ContractForStatement
    guard whileLoop != nil || forLoop != nil else {
      throw TlaTypeScriptError("tla-ts proves while loops and for loops with an index", node)
    }
    let entries: [ContractExecPath]
    if let initializer = forLoop?.initializer {
      if let declList = initializer as? any ContractVariableDeclarationList {
        var paths = [path]
        for declaration in declList.declarations {
          var next: [ContractExecPath] = []
          for current in paths {
            next.append(contentsOf: try declareLocal(declaration, current))
          }
          paths = next
        }
        entries = paths
      } else if let expr = initializer as? any ContractSyntaxExpression {
        entries = try evaluate(expr, path).map(\.path)
      } else {
        entries = [path]
      }
    } else {
      entries = [path]
    }
    let condition: (any ContractSyntaxExpression)? =
      forLoop != nil ? forLoop?.condition : whileLoop?.expression
    let bounds = getBounds(condition)
    guard let measure = bounds.first else {
      throw TlaTypeScriptError(
        "tla-ts proves that a loop ends by the distance between the two sides of its condition: compare a counter with <, <=, > or >=",
        condition ?? node)
    }
    let loopIndex = loops.firstIndex(where: { $0 === node }) ?? 0
    let written = OrderedSet<ObjectIdentifier>()
    let writtenSymbols = OrderedMap<ObjectIdentifier, any ContractSymbol>()
    var isChangingState = false

    func visit(_ child: any ContractNode) -> Bool? {
      let target: (any ContractSyntaxExpression)?
      if isAssignment(child), let binary = child as? any ContractBinaryExpression {
        target = binary.left
      } else if let prefix = child as? any ContractPrefixUnaryExpression, isUpdate(prefix) {
        target = prefix.operand
      } else if let postfix = child as? any ContractPostfixUnaryExpression, isUpdate(postfix) {
        target = postfix.operand
      } else if isPush(child),
        let call = child as? any ContractCallExpression,
        let access = call.expression as? any ContractPropertyAccessExpression
      {
        target = access.expression
      } else {
        target = nil
      }
      if let target {
        _ = target.forEachChild(visit)
        var root = skipWrappers(target)
        while true {
          if let prop = root as? any ContractPropertyAccessExpression {
            root = skipWrappers(prop.expression)
          } else if let elem = root as? any ContractElementAccessExpression {
            root = skipWrappers(elem.expression)
          } else {
            break
          }
        }
        if let symbol = getValueSymbol(checker, root) {
          let symbolId = ObjectIdentifier(symbol)
          written.add(symbolId)
          writtenSymbols.set(symbolId, symbol)
        }
      }
      if child is any ContractCallExpression { isChangingState = true }
      return child.forEachChild(visit)
    }

    _ = visit(node)
    var results: [ContractExecPath] = []
    for entry in entries {
      if entry.completion != nil {
        results.append(entry)
        continue
      }
      if entry.callback == nil && isChangingState {
        func callsCallback(_ child: any ContractNode) -> Bool {
          if let call = child as? any ContractCallExpression,
            let calleeSymbol = getValueSymbol(checker, call.expression),
            subject.node.parameters.contains(where: { parameter in
              getValueSymbol(checker, parameter.name) === calleeSymbol
            })
          {
            return true
          }
          return child.forEachChild { grandChild in
            callsCallback(grandChild) ? true : nil
          } ?? false
        }
        if callsCallback(node) {
          throw TlaTypeScriptError("tla-ts can't prove a callback that a loop calls", node)
        }
      }
      let userInvariant = loopIndex < contract.loops.count ? contract.loops[loopIndex] : nil
      var facts = try getWrittenFacts(userInvariant, entry)
      let inferred =
        getCounterFacts(node, entry)
        + bounds.map { bound in
          ContractLoopFact(
            guess: bound.node.getText(),
            text: "\(bound.node.left.getText()) \(bound.symbol) \(describeLimit(bound))",
            node: bound.node,
            lower: { current in
              getBinary(
                bound.relaxed,
                try self.lowerAt(bound.node.left, current).value,
                try self.lowerLimit(bound, current).value)
            })
        }
        + getPromiseFacts(node, bounds)
      for fact in inferred {
        let guessKey = "\(loopIndex) \(fact.guess ?? "")"
        if !options.droppedGuesses.has(guessKey) {
          facts.append(
            ContractLoopFact(
              guess: guessKey,
              text: fact.text,
              node: fact.node,
              lower: fact.lower))
        }
      }

      func claimFacts(_ current: ContractExecPath, _ when: String) throws {
        for fact in facts {
          if fact.guess != nil { guesses.add(fact.text) }
          addClaim(
            current,
            "The loop invariant \(fact.text) \(when)",
            fact.node,
            try fact.lower(current),
            guess: fact.guess)
        }
      }

      try claimFacts(entry, "can be false when the loop starts")
      let changed = isChangingState || written.items.contains(where: { sourceVariables.has($0) })
      var head = changed ? try declareState(entry) : entry
      for localEntry in entry.locals.entries {
        let symbolId = localEntry.key
        if !written.has(symbolId) { continue }
        guard let symbol = writtenSymbols.get(symbolId) else { continue }
        let domain = try getValueDomain(checker, checker.getTypeOfSymbol(symbol), node)
        let declared = declareName(head, symbol.name, domain)
        var next = declared.path
        let locals = head.locals.copy()
        locals.set(symbolId, declared.value)
        next.locals = locals
        head = next
      }
      for fact in facts {
        head = assume(head, try fact.lower(head))
      }
      let distance = try lowerDistance(measure, head)
      let tested: [ContractEvaluation]
      if let condition {
        tested = try evaluate(condition, head)
      } else {
        tested = [
          ContractEvaluation(
            path: head, value: ContractTerm(value: try getConstant(.bool(true), node)))
        ]
      }
      for evaluation in tested {
        if evaluation.path.completion != nil {
          results.append(evaluation.path)
          continue
        }
        let branches = split(evaluation.path, evaluation.value.value)
        var ended: [ContractExecPath] = []
        for branch in branches.whenTrue {
          ended.append(contentsOf: try execute(node.statement, branch))
        }
        var exits: [ContractExecPath] = []
        var repeats: [ContractExecPath] = []
        for current in ended {
          switch current.completion {
          case .return, .throw:
            exits.append(current)
          case .break:
            exits.append(completePath(current, nil))
          case .continue, nil:
            let cleared = completePath(current, nil)
            if let incrementor = forLoop?.incrementor {
              repeats.append(contentsOf: try evaluate(incrementor, cleared).map(\.path))
            } else {
              repeats.append(cleared)
            }
          }
        }
        for repeated in repeats {
          if repeated.completion != nil {
            exits.append(repeated)
            continue
          }
          try claimFacts(repeated, "can become false in an iteration")
          let measureText =
            measure.isRising
            ? "\(describeLimit(measure)) - \(measure.node.left.getText())"
            : "\(measure.node.left.getText()) - \(describeLimit(measure))"
          addClaim(
            repeated,
            "\(measureText) may not decrease towards 0 in an iteration, so the loop may not end",
            measure.node,
            getAnd(
              getBinary(AT_LEAST, distance.value, getNumber(0)),
              getBinary(LESS, try lowerDistance(measure, repeated).value, distance.value)))
        }
        results.append(contentsOf: branches.whenFalse)
        results.append(contentsOf: exits)
      }
    }
    return results
  }

  func lowerError(
    _ outer: any ContractSyntaxExpression,
    _ path: ContractExecPath
  ) throws -> ContractTerm {
    let node = skipWrappers(outer)
    guard let newExpr = node as? any ContractNewExpression else {
      if isPrimitiveType(checker.getTypeAtLocation(node)) {
        throw TlaTypeScriptError("Throw an error: tla-ts names each error by its class", node)
      }
      return try lowering.lower(node, getScope(path))
    }
    if (newExpr.arguments ?? []).contains(where: hasEffect) {
      throw TlaTypeScriptError("Give this argument a name first: it has an effect", node)
    }
    let symbol = try contractGetPresent(getValueSymbol(checker, newExpr.expression))
    return ContractTerm(value: try getConstant(.string(symbol.name), node))
  }

  func executeTry(
    _ node: any ContractTryStatement,
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    var caught: [ContractExecPath] = []
    for ended in try executeBlock(node.tryBlock.statements, path) {
      guard let clause = node.catchClause, case .throw(let errorValue) = ended.completion else {
        caught.append(ended)
        continue
      }
      var catchPath = completePath(ended, nil)
      if let variable = clause.variableDeclaration?.name {
        let locals = ended.locals.copy()
        let symbol = try contractGetPresent(getValueSymbol(checker, variable))
        localSymbols.set(ObjectIdentifier(symbol), symbol)
        locals.set(ObjectIdentifier(symbol), errorValue)
        catchPath.locals = locals
      }
      caught.append(contentsOf: try executeBlock(clause.block.statements, catchPath))
    }
    guard let last = node.finallyBlock else { return caught }
    var results: [ContractExecPath] = []
    for ended in caught {
      for finished in try executeBlock(last.statements, completePath(ended, nil)) {
        results.append(
          finished.completion == nil ? completePath(finished, ended.completion) : finished)
      }
    }
    return results
  }

  func execute(
    _ node: any ContractStatement,
    _ path: ContractExecPath
  ) throws -> [ContractExecPath] {
    if let block = node as? any ContractBlock {
      return try executeBlock(block.statements, path)
    }
    if node is any ContractEmptyStatement { return [path] }
    if let exprStatement = node as? any ContractExpressionStatement {
      return try evaluate(exprStatement.expression, path).map(\.path)
    }
    if let varStatement = node as? any ContractVariableStatement {
      var paths = [path]
      for declaration in varStatement.declarationList.declarations {
        var next: [ContractExecPath] = []
        for current in paths {
          if current.completion == nil {
            next.append(contentsOf: try declareLocal(declaration, current))
          } else {
            next.append(current)
          }
        }
        paths = next
      }
      return paths
    }
    if let ifStatement = node as? any ContractIfStatement {
      if !isBooleanType(checker.getTypeAtLocation(ifStatement.expression)) {
        throw TlaTypeScriptError("tla-ts needs a boolean condition", ifStatement.expression)
      }
      var results: [ContractExecPath] = []
      for tested in try evaluate(ifStatement.expression, path) {
        if tested.path.completion != nil {
          results.append(tested.path)
          continue
        }
        let branches = split(tested.path, tested.value.value)
        for branch in branches.whenTrue {
          results.append(contentsOf: try execute(ifStatement.thenStatement, branch))
        }
        for branch in branches.whenFalse {
          if let elseStatement = ifStatement.elseStatement {
            results.append(contentsOf: try execute(elseStatement, branch))
          } else {
            results.append(branch)
          }
        }
      }
      return results
    }
    if let ret = node as? any ContractReturnStatement {
      guard let expression = ret.expression else {
        return [completePath(path, .return(contractUndefinedTerm))]
      }
      try checkSharing(expression)
      return try evaluate(expression, path).map { evaluation in
        evaluation.path.completion == nil
          ? completePath(evaluation.path, .return(evaluation.value))
          : evaluation.path
      }
    }
    if let throwStmt = node as? any ContractThrowStatement {
      return [completePath(path, .throw(try lowerError(throwStmt.expression, path)))]
    }
    if let tryStmt = node as? any ContractTryStatement {
      return try executeTry(tryStmt, path)
    }
    if let loop = node as? any ContractIterationStatement {
      return try executeLoop(loop, path)
    }
    if let breakStmt = node as? any ContractBreakStatement, breakStmt.label == nil {
      return [completePath(path, .break)]
    }
    if let continueStmt = node as? any ContractContinueStatement, continueStmt.label == nil {
      return [completePath(path, .continue)]
    }
    throw TlaTypeScriptError("tla-ts can't follow this statement yet", node)
  }

  func claimContract(_ path: ContractExecPath) throws {
    let isReturn: Bool
    let completionValue: ContractTerm
    switch path.completion {
    case .return(let value):
      isReturn = true
      completionValue = value
    case .throw(let value):
      isReturn = false
      completionValue = value
    case .break, .continue, nil:
      return
    }
    let values = getContractArguments(args, path.callback)
    let after = path.state.copy()
    for variable in contractModule.variables where variable.source == nil {
      let kept = try contractGetPresent(start.get(variable.field))
      let scope = try getContractScope(contract, values, start, after, isReturn, completionValue)
      let entered = try lowering.enterBody(formula.body, scope)
      for promise in formula.promises {
        let witness = try formulas.getWitness(
          promise, variable.field, formula.post, entered.scope, kept)
        if let witness {
          after.set(variable.field, witness)
          break
        }
      }
    }
    let contractScope = try getContractScope(
      contract, values, start, after, isReturn, completionValue)
    let scope = try lowering.enterBody(formula.body, contractScope).scope
    let ending = isReturn ? "returns" : "throws"

    func claimPart(_ outer: any ContractSyntaxExpression, _ guardValue: ContractValue) throws {
      let node = skipWrappers(outer)
      if let conditional = node as? any ContractConditionalExpression {
        let condition = try lowering.lower(conditional.condition, scope).value
        try claimPart(conditional.whenTrue, getAnd(guardValue, condition))
        try claimPart(conditional.whenFalse, getAnd(guardValue, getNot(condition)))
        return
      }
      let conjuncts = getConjuncts(node)
      if conjuncts.count > 1 {
        for conjunct in conjuncts { try claimPart(conjunct, guardValue) }
        return
      }
      addClaim(
        path,
        "\(subject.name) can break \(node.getText()) when it \(ending)",
        node,
        getImplication(guardValue, try lowering.lower(node, scope).value))
    }

    if formula.promises.count == 1 {
      try claimPart(formula.promises[0], TRUE)
    } else {
      let text = formula.promises.map { $0.getText() }.joined(separator: " || ")
      addClaim(
        path,
        "\(subject.name) can break \(text) when it \(ending)",
        formula.promises[0],
        try formulas.lowerPromise(contract, scope))
    }
    if !isReturn {
      addClaim(
        path,
        "\(subject.name) can throw where its contract doesn't mention exit",
        contract.definition.lambda.body ?? contract.definition.lambda,
        try formulas.getContractConstrained(contract, formula.exit, scope))
    }
    if let callback = path.callback {
      let index = callback.index
      let name = subject.node.parameters[index].name.getText()
      let callbackSymbols = try contractGetPresent(formula.callbacks.get(index))
      addClaim(
        path,
        "\(subject.name) can call \(name) where its contract doesn't mention \(name)",
        contract.definition.lambda.body ?? contract.definition.lambda,
        try formulas.getContractConstrained(contract, callbackSymbols, scope))
    }
    if contractModule.fairness.contains(where: { $0.contract === contract }) {
      let isSame = getEqual(getState(after, .next), getState(start, .current))
      addClaim(
        path,
        "\(subject.name) can leave the state as it was where its contract lets it change, so fairness wouldn't make it progress",
        contract.definition.lambda.body ?? contract.definition.lambda,
        getImplication(
          isSame.value,
          getNot(atom("ENABLED <<\(options.stepName)>>_\(contractModule.generated.vars)"))),
        isEnabledness: true)
    }
  }
}
