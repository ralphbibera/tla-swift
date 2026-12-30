private final class AsyncCFGBuilder {
  struct Block {
    var statements: [SwiftSourceStatement] = []
    var terminator: Terminator = .unreachable
  }

  enum Terminator {
    case unreachable
    case goto(Int)
    case branch(SwiftSourceExpr, Int, Int)
    case awaitStart(AwaitCall, Int)
    case awaitResume(AwaitCall, Int)
    case suspend(Int)
    case suspendResume(Int)
    case step(Int)
    case asyncLetStart(AwaitCall, Int, String, Int)
    case taskStart(AwaitCall, Int, Int)
    case asyncLetWait(AwaitCall, Int, String, String?, Int)
    case storeReturn(SwiftSourceExpr, Int)
    case finish
    case returnValue(SwiftSourceExpr?)
    case throwValue(SwiftSourceExpr)
  }

  struct AwaitCall {
    let callee: String
    let arguments: [SwiftSourceCallArgument]
    let resultLocal: String?
    let line: Int
  }

  var blocks: [Block] = []
  let localNames: Set<String>
  let functions: [String: SwiftSourceFunction]
  let asyncNames: Set<String>
  let ownerPrefix: String?
  let maxCalls: Int
  var asyncLetBindings: [String: (call: AwaitCall, slot: Int)] = [:]
  var asyncLetOrder: [String] = []
  var activeAsyncLets: [String] = []
  var awaitedAsyncLets: Set<String> = []
  var asyncLetCounts: [String: Int] = [:]
  var controlStack: [(breakTarget: Int, continueTarget: Int, label: String?)] = []
  var pendingLoopLabel: String? = nil

  init(
    localNames: Set<String>, functions: [String: SwiftSourceFunction], asyncNames: Set<String>,
    ownerPrefix: String?, maxCalls: Int
  ) {
    self.localNames = localNames
    self.functions = functions
    self.asyncNames = asyncNames
    self.ownerPrefix = ownerPrefix
    self.maxCalls = maxCalls
  }

  func newBlock() -> Int {
    blocks.append(Block())
    return blocks.count - 1
  }

  private func resolveCallee(_ name: String) -> String? {
    if asyncNames.contains(name) { return name }
    if let ownerPrefix, asyncNames.contains("\(ownerPrefix)_\(name)") {
      return "\(ownerPrefix)_\(name)"
    }
    return nil
  }

  private func flattened(_ statements: [SwiftSourceStatement]) -> [SwiftSourceStatement] {
    var result: [SwiftSourceStatement] = []
    for statement in statements {
      if case .block(let body) = statement {
        result.append(contentsOf: flattened(body))
      } else {
        result.append(statement)
      }
    }
    return result
  }

  private func containsAwait(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .awaitExpression:
      return true
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .enumTag(let value), .enumPayload(let value, _, _), .collectionCount(let value, _),
      .collectionIsEmpty(let value, _), .arrayHead(let value), .arrayTail(let value),
      .arrayLast(let value), .arrayDropLast(let value),
      .dictionaryKeys(let value), .dictionaryValues(let value), .stringLength(let value),
      .setConversion(let value, _), .dictionaryRead(let value, _):
      return containsAwait(value)
    case .binary(_, let lhs, let rhs), .arrayAppend(let lhs, let rhs),
      .setInsert(let lhs, let rhs), .setRemove(let lhs, let rhs),
      .arrayContains(let lhs, let rhs), .setContains(let lhs, let rhs),
      .arrayConcat(let lhs, let rhs), .stringConcat(let lhs, let rhs),
      .stringHasPrefix(let lhs, let rhs), .stringHasSuffix(let lhs, let rhs),
      .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs),
      .intRange(let lhs, let rhs, _, _):
      return containsAwait(lhs) || containsAwait(rhs)
    case .choose(let condition, let then, let otherwise):
      return containsAwait(condition) || containsAwait(then) || containsAwait(otherwise)
    case .call(_, let arguments):
      return arguments.contains { containsAwait($0.value) }
    case .member(let base, _):
      return containsAwait(base)
    case .enumCaseValue(_, _, let arguments):
      return arguments.contains { containsAwait($0.value) }
    case .tuple(let elements):
      return elements.contains(where: containsAwait)
    case .record(let fields):
      return fields.contains { containsAwait($0.value) }
    case .update(let base, _, let value):
      return containsAwait(base) || containsAwait(value)
    case .mapUpdate(let base, let key, _, let value):
      return containsAwait(base) || containsAwait(key) || containsAwait(value)
    case .mapAdd(let base, let key, let value):
      return containsAwait(base) || containsAwait(key) || containsAwait(value)
    case .methodCall(let base, _, let arguments):
      return containsAwait(base) || arguments.contains { containsAwait($0.value) }
    case .closure(_, let body):
      return containsAwait(body)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return containsAwait(base) || (initial.map(containsAwait) ?? false) || containsAwait(body)
    case .subscriptAccess(let base, let index):
      return containsAwait(base) || containsAwait(index)
    case .collectionLiteral(let elements), .arrayLiteral(let elements),
      .setLiteral(let elements):
      return elements.contains(where: containsAwait)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { containsAwait($0.key) || containsAwait($0.value) }
    case .arrayInsertAt(let base, let index, let value):
      return containsAwait(base) || containsAwait(index) || containsAwait(value)
    case .arrayRemoveAt(let base, let index):
      return containsAwait(base) || containsAwait(index)
    case .arraySlice(let base, let lower, let upper, _):
      return containsAwait(base) || containsAwait(lower) || containsAwait(upper)
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length):
      return containsAwait(base) || containsAwait(length)
    case .stringValue(let value):
      return containsAwait(value)
    case .dictionaryRemove(let base, let key):
      return containsAwait(base) || containsAwait(key)
    case .arrayUpdate(let base, let index, let value):
      return containsAwait(base) || containsAwait(index) || containsAwait(value)
    case .dictionaryUpdate(let base, let key, let value):
      return containsAwait(base) || containsAwait(key) || containsAwait(value)
    }
  }

  private func makeAwaitCall(
    _ value: SwiftSourceExpr, resultLocal: String?, line: Int, column: Int,
    currentFunction: String
  ) throws -> AwaitCall {
    guard case .awaitExpression(let inner) = value else {
      throw SwiftSourceError("expected an await expression", line: line, column: column)
    }
    var calleeName: String?
    var arguments: [SwiftSourceCallArgument] = []
    switch inner {
    case .call(let name, let args):
      calleeName = name
      arguments = args
    case .methodCall(.variable(let base), let method, let args) where base == "self":
      if let ownerPrefix, asyncNames.contains("\(ownerPrefix)_\(method)") {
        calleeName = "\(ownerPrefix)_\(method)"
      } else if asyncNames.contains(method) {
        calleeName = method
      }
      arguments = args
    default:
      throw SwiftSourceError(
        "await must call an async function directly; assign the expression to a local first",
        line: line, column: column)
    }
    guard let calleeName else {
      throw SwiftSourceError("await must call an async function", line: line, column: column)
    }
    guard let resolved = resolveCallee(calleeName) else {
      throw SwiftSourceError(
        "await calls '\(calleeName)', which is not an async function", line: line, column: column)
    }
    guard let callee = functions[resolved] else {
      throw SwiftSourceError(
        "async function '\(resolved)' was not found", line: line, column: column)
    }
    guard arguments.count <= callee.parameters.count else {
      throw SwiftSourceError(
        "async function '\(resolved)' takes \(callee.parameters.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    var mapped: [SwiftSourceCallArgument] = []
    for (index, parameter) in callee.parameters.enumerated() {
      if index < arguments.count {
        let argument = arguments[index]
        if let label = parameter.label {
          guard argument.label == label else {
            throw SwiftSourceError(
              "argument \(index + 1) of '\(resolved)' must have label '\(label)'", line: line,
              column: column)
          }
        } else if argument.label != nil {
          throw SwiftSourceError(
            "argument \(index + 1) of '\(resolved)' must not have a label", line: line,
            column: column)
        }
        mapped.append(argument)
      } else if let defaultValue = parameter.defaultValue {
        mapped.append(SwiftSourceCallArgument(label: parameter.label, value: defaultValue))
      } else {
        throw SwiftSourceError(
          "async function '\(resolved)' takes \(callee.parameters.count) argument(s), found \(arguments.count)",
          line: line, column: column)
      }
    }
    return AwaitCall(
      callee: resolved, arguments: mapped, resultLocal: resultLocal, line: line)
  }

  private func statementsContainAwait(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .bind(_, _, let value, _, _), .assign(_, _, let value, _, _),
        .assignPath(_, _, _, let value, _, _), .returnExpression(let value, _, _),
        .throwStatement(let value, _, _), .guardCondition(let value, _, _):
        if containsAwait(value) { return true }
      case .asyncLet(_, _, let value, _, _):
        if containsAwait(value) { return true }
      case .branch(let condition, let then, let otherwise, _, _),
        .optionalBranch(_, let condition, let then, let otherwise, _, _):
        if containsAwait(condition) || statementsContainAwait(then)
          || statementsContainAwait(otherwise)
        {
          return true
        }
      case .whileLoop(let condition, let body, _, _):
        if containsAwait(condition) || statementsContainAwait(body) { return true }
      case .repeatWhile(let condition, let body, _, _):
        if containsAwait(condition) || statementsContainAwait(body) { return true }
      case .forLoop(_, let lower, let upper, _, let body, _, _):
        if containsAwait(lower) || containsAwait(upper) || statementsContainAwait(body) {
          return true
        }
      case .block(let body):
        if statementsContainAwait(body) { return true }
      case .labeledStatement(_, let inner, _, _):
        if statementsContainAwait([inner]) { return true }
      default:
        break
      }
    }
    return false
  }

  private func pendingAsyncLets() -> [String] {
    activeAsyncLets.filter { !awaitedAsyncLets.contains($0) }
  }

  private func emitDrainChain(from start: Int, names: [String]) -> Int {
    var cursor = start
    for name in names {
      guard let binding = asyncLetBindings[name] else { continue }
      let next = newBlock()
      blocks[cursor].terminator = .asyncLetWait(binding.call, binding.slot, name, nil, next)
      cursor = next
    }
    return cursor
  }

  @discardableResult
  func compileSequence(
    _ statements: [SwiftSourceStatement], entry: Int, exit: Int, currentFunction: String
  ) throws -> Bool {
    var current = entry
    for statement in flattened(statements) {
      if case .call(let name, let arguments, _, _) = statement,
        name == "__tlaSwiftStep", arguments.isEmpty
      {
        let next = newBlock()
        blocks[current].terminator = .step(next)
        current = next
        continue
      }
      switch statement {
      case .bind(let name, let declaredType, let value, let line, let column):
        if case .awaitExpression(.call(let callee, _)) = value,
          callee == "__task_yield" || callee == "__task_sleep"
        {
          let resume = newBlock()
          let next = newBlock()
          blocks[current].terminator = .suspend(resume)
          blocks[resume].terminator = .suspendResume(next)
          current = next
        } else if case .awaitExpression(.variable(let reference)) = value,
          let binding = asyncLetBindings[reference]
        {
          awaitedAsyncLets.insert(reference)
          let rest = newBlock()
          let result = name == "_" ? nil : name
          blocks[current].terminator = .asyncLetWait(
            binding.call, binding.slot, reference, result, rest)
          current = rest
        } else if containsAwait(value) {
          guard !containsAwaitExceptTopLevel(value) else {
            throw SwiftSourceError(
              "await inside a larger expression is not supported; bind it to a local first",
              line: line, column: column)
          }
          let result = name == "_" ? nil : name
          let call = try makeAwaitCall(
            value, resultLocal: result, line: line, column: column,
            currentFunction: currentFunction)
          let wait = newBlock()
          let rest = newBlock()
          blocks[current].terminator = .awaitStart(call, wait)
          blocks[wait].terminator = .awaitResume(call, rest)
          current = rest
        } else {
          blocks[current].statements.append(
            .bind(
              name: name, declaredType: declaredType, value: value, line: line, column: column))
        }
      case .assign(let name, let operation, let value, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in an assignment is not supported; bind it to a local first", line: line,
            column: column)
        }
        blocks[current].statements.append(
          .assign(name: name, operator: operation, value: value, line: line, column: column))
      case .assignPath(let base, let path, let operation, let value, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in an assignment is not supported; bind it to a local first", line: line,
            column: column)
        }
        blocks[current].statements.append(
          .assignPath(
            base: base, path: path, operator: operation, value: value, line: line, column: column))
      case .assignSubscript(let base, let index, let operation, let value, let line, let column):
        if containsAwait(index) || containsAwait(value) {
          throw SwiftSourceError(
            "await in a subscript assignment is not supported", line: line, column: column)
        }
        blocks[current].statements.append(
          .assignSubscript(
            base: base, index: index, operator: operation, value: value, line: line,
            column: column))
      case .fieldSubscriptStatement(
        let base, let path, let index, let operation, let value,
        let line, let column):
        if containsAwait(index) || containsAwait(value) {
          throw SwiftSourceError(
            "await in a subscript assignment is not supported", line: line, column: column)
        }
        blocks[current].statements.append(
          .fieldSubscriptStatement(
            base: base, path: path, index: index, operator: operation, value: value, line: line,
            column: column))
      case .methodStatement(let base, let method, let arguments, let line, let column):
        if arguments.contains(where: { containsAwait($0.value) }) {
          throw SwiftSourceError(
            "await inside a method argument is not supported; bind it to a local first",
            line: line, column: column)
        }
        blocks[current].statements.append(
          .methodStatement(
            base: base, method: method, arguments: arguments, line: line, column: column))
      case .fieldMethodStatement(
        let base, let path, let method, let arguments, let line,
        let column):
        if arguments.contains(where: { containsAwait($0.value) }) {
          throw SwiftSourceError(
            "await inside a method argument is not supported; bind it to a local first",
            line: line, column: column)
        }
        blocks[current].statements.append(
          .fieldMethodStatement(
            base: base, path: path, method: method, arguments: arguments, line: line,
            column: column))
      case .call(let name, let arguments, let line, let column):
        if arguments.contains(where: { containsAwait($0.value) }) {
          throw SwiftSourceError(
            "await inside a call argument is not supported; bind it to a local first",
            line: line, column: column)
        }
        blocks[current].statements.append(
          .call(name, arguments, line: line, column: column))
      case .branch(let condition, let then, let otherwise, let line, let column):
        if containsAwait(condition) {
          throw SwiftSourceError(
            "await in a condition is not supported; bind it to a local first", line: line,
            column: column)
        }
        let join = newBlock()
        let thenEntry = newBlock()
        let elseEntry = newBlock()
        let savedActive = activeAsyncLets
        let savedAwaited = awaitedAsyncLets
        let thenFallsThrough = try compileSequence(
          then, entry: thenEntry, exit: join, currentFunction: currentFunction)
        let thenAwaited = awaitedAsyncLets
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        let elseFallsThrough = try compileSequence(
          otherwise, entry: elseEntry, exit: join, currentFunction: currentFunction)
        let elseAwaited = awaitedAsyncLets
        activeAsyncLets = savedActive
        if thenFallsThrough && elseFallsThrough {
          awaitedAsyncLets = thenAwaited.intersection(elseAwaited)
        } else if thenFallsThrough {
          awaitedAsyncLets = thenAwaited
        } else if elseFallsThrough {
          awaitedAsyncLets = elseAwaited
        } else {
          awaitedAsyncLets = savedAwaited
        }
        blocks[current].terminator = .branch(condition, thenEntry, elseEntry)
        current = join
        if !thenFallsThrough && !elseFallsThrough {
          return false
        }
      case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in an optional binding is not supported; bind it to a local first", line: line,
            column: column)
        }
        let join = newBlock()
        let thenEntry = newBlock()
        let elseEntry = newBlock()
        let bound: [SwiftSourceStatement] = [
          .bind(
            name: name, declaredType: nil, value: .forceUnwrap(value), line: line,
            column: column)
        ]
        let savedActive = activeAsyncLets
        let savedAwaited = awaitedAsyncLets
        let thenFallsThrough = try compileSequence(
          bound + then, entry: thenEntry, exit: join, currentFunction: currentFunction)
        let thenAwaited = awaitedAsyncLets
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        let elseFallsThrough = try compileSequence(
          otherwise, entry: elseEntry, exit: join, currentFunction: currentFunction)
        let elseAwaited = awaitedAsyncLets
        activeAsyncLets = savedActive
        if thenFallsThrough && elseFallsThrough {
          awaitedAsyncLets = thenAwaited.intersection(elseAwaited)
        } else if thenFallsThrough {
          awaitedAsyncLets = thenAwaited
        } else if elseFallsThrough {
          awaitedAsyncLets = elseAwaited
        } else {
          awaitedAsyncLets = savedAwaited
        }
        blocks[current].terminator = .branch(
          .binary("!=", value, .nilLiteral), thenEntry, elseEntry)
        current = join
        if !thenFallsThrough && !elseFallsThrough {
          return false
        }
      case .guardCondition(let condition, let line, let column):
        if containsAwait(condition) {
          throw SwiftSourceError(
            "await in a guard condition is not supported; bind it to a local first", line: line,
            column: column)
        }
        let success = newBlock()
        let failure = newBlock()
        let pending = pendingAsyncLets()
        let failureEnd = pending.isEmpty ? failure : emitDrainChain(from: failure, names: pending)
        blocks[failureEnd].terminator = .finish
        blocks[current].terminator = .branch(condition, success, failure)
        current = success
      case .guardOptionalBind(let name, let value, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in a guard binding is not supported; bind it to a local first", line: line,
            column: column)
        }
        let success = newBlock()
        let failure = newBlock()
        let pending = pendingAsyncLets()
        let failureEnd = pending.isEmpty ? failure : emitDrainChain(from: failure, names: pending)
        blocks[failureEnd].terminator = .finish
        blocks[current].terminator = .branch(
          .binary("!=", value, .nilLiteral), success, failure)
        blocks[success].statements.append(
          .bind(
            name: name, declaredType: nil, value: .forceUnwrap(value), line: line, column: column))
        current = success
      case .whileLoop(let condition, let body, let line, let column):
        if containsAwait(condition) {
          throw SwiftSourceError(
            "await in a loop condition is not supported; bind it to a local first", line: line,
            column: column)
        }
        let conditionBlock = newBlock()
        let bodyEntry = newBlock()
        let after = newBlock()
        let loopLabel = pendingLoopLabel
        pendingLoopLabel = nil
        blocks[current].terminator = .goto(conditionBlock)
        blocks[conditionBlock].terminator = .branch(condition, bodyEntry, after)
        controlStack.append((after, conditionBlock, loopLabel))
        let savedActive = activeAsyncLets
        let savedAwaited = awaitedAsyncLets
        try compileSequence(
          body, entry: bodyEntry, exit: conditionBlock, currentFunction: currentFunction)
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        controlStack.removeLast()
        current = after
      case .repeatWhile(let condition, let body, let line, let column):
        if containsAwait(condition) {
          throw SwiftSourceError(
            "await in a loop condition is not supported; bind it to a local first", line: line,
            column: column)
        }
        if !statementsContainAwait(body) {
          blocks[current].statements.append(
            .repeatWhile(condition: condition, body: body, line: line, column: column))
          continue
        }
        let bodyEntry = newBlock()
        let conditionBlock = newBlock()
        let after = newBlock()
        blocks[current].terminator = .goto(bodyEntry)
        let savedActive = activeAsyncLets
        let savedAwaited = awaitedAsyncLets
        try compileSequence(
          body, entry: bodyEntry, exit: conditionBlock, currentFunction: currentFunction)
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        blocks[conditionBlock].terminator = .branch(condition, bodyEntry, after)
        let loopLabel = pendingLoopLabel
        pendingLoopLabel = nil
        controlStack.append((after, conditionBlock, loopLabel))
        try compileSequence(
          body, entry: bodyEntry, exit: conditionBlock, currentFunction: currentFunction)
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        controlStack.removeLast()
        current = after
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line,
        let column):
        if containsAwait(lower) || containsAwait(upper) {
          throw SwiftSourceError(
            "await in a for-loop bound is not supported; bind it to a local first", line: line,
            column: column)
        }
        if !statementsContainAwait(body) {
          blocks[current].statements.append(
            .forLoop(
              variable: variable, lower: lower, upper: upper, inclusive: inclusive, body: body,
              line: line, column: column))
          continue
        }
        let conditionBlock = newBlock()
        let bodyEntry = newBlock()
        let incrementBlock = newBlock()
        let after = newBlock()
        blocks[current].statements.append(
          .bind(name: variable, declaredType: .int, value: lower, line: line, column: column))
        blocks[current].terminator = .goto(conditionBlock)
        let comparison = inclusive ? "<=" : "<"
        blocks[conditionBlock].terminator = .branch(
          .binary(comparison, .variable(variable), upper), bodyEntry, after)
        blocks[incrementBlock].statements.append(
          .assign(name: variable, operator: "+=", value: .integer(1), line: line, column: column))
        blocks[incrementBlock].terminator = .goto(conditionBlock)
        let loopLabel = pendingLoopLabel
        pendingLoopLabel = nil
        controlStack.append((after, incrementBlock, loopLabel))
        let savedActive = activeAsyncLets
        let savedAwaited = awaitedAsyncLets
        try compileSequence(
          body, entry: bodyEntry, exit: incrementBlock, currentFunction: currentFunction)
        activeAsyncLets = savedActive
        awaitedAsyncLets = savedAwaited
        controlStack.removeLast()
        current = after
      case .asyncLet(let name, let declaredType, let value, let line, let column):
        _ = declaredType
        guard !containsAwait(value) else {
          throw SwiftSourceError(
            "await inside an async let value is not supported", line: line, column: column)
        }
        let call = try makeAwaitCall(
          .awaitExpression(value), resultLocal: name.isEmpty ? nil : name, line: line,
          column: column, currentFunction: currentFunction)
        let slot = asyncLetCounts[call.callee] ?? 0
        guard slot < maxCalls else {
          throw SwiftSourceError(
            "at most \(maxCalls) concurrent async let calls of '\(call.callee)' are supported; raise the call limit with -calls",
            line: line, column: column)
        }
        asyncLetCounts[call.callee] = slot + 1
        let next = newBlock()
        if name.isEmpty {
          blocks[current].terminator = .taskStart(call, slot, next)
        } else {
          asyncLetBindings[name] = (call, slot)
          if !asyncLetOrder.contains(name) { asyncLetOrder.append(name) }
          if !activeAsyncLets.contains(name) { activeAsyncLets.append(name) }
          awaitedAsyncLets.remove(name)
          blocks[current].terminator = .asyncLetStart(call, slot, name, next)
        }
        current = next
      case .returnVoid:
        let pending = pendingAsyncLets()
        if pending.isEmpty {
          blocks[current].terminator = .finish
        } else {
          let end = emitDrainChain(from: current, names: pending)
          blocks[end].terminator = .finish
        }
        return false
      case .returnExpression(let value, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in a return expression is not supported; bind it to a local first", line: line,
            column: column)
        }
        let pending = pendingAsyncLets()
        if pending.isEmpty {
          blocks[current].terminator = .returnValue(value)
        } else {
          let drainStart = newBlock()
          blocks[current].terminator = .storeReturn(value, drainStart)
          let end = emitDrainChain(from: drainStart, names: pending)
          blocks[end].terminator = .finish
        }
        return false
      case .throwStatement(let value, let line, let column):
        if containsAwait(value) {
          throw SwiftSourceError(
            "await in a throw expression is not supported; bind it to a local first", line: line,
            column: column)
        }
        let pending = pendingAsyncLets()
        if pending.isEmpty {
          blocks[current].terminator = .throwValue(value)
        } else {
          let end = emitDrainChain(from: current, names: pending)
          blocks[end].terminator = .throwValue(value)
        }
        return false
      case .tryCatch(_, _, let line, let column):
        throw SwiftSourceError(
          "do/catch around an await is not supported; keep the throwing call in its own async function",
          line: line, column: column)
      case .switchStatement(_, _, let line, let column):
        throw SwiftSourceError(
          "switch inside an async function is not supported; use if/else", line: line,
          column: column)
      case .caseBranch(_, _, _, _, let line, let column):
        throw SwiftSourceError(
          "switch inside an async function is not supported; use if/else", line: line,
          column: column)
      case .guardCase(_, _, let line, let column):
        throw SwiftSourceError(
          "guard case inside an async function is not supported", line: line, column: column)
      case .forEachLoop(_, _, _, let line, let column),
        .tupleForEachLoop(_, _, _, let line, let column),
        .forEachCollection(_, _, _, let line, let column):
        throw SwiftSourceError(
          "collection loops inside async functions are not supported; use a while loop",
          line: line, column: column)
      case .breakStatement(let label, let line, let column):
        guard let loop = controlStack.last(where: { label == nil || $0.label == label }) else {
          throw SwiftSourceError(
            "break does not name an enclosing loop", line: line, column: column)
        }
        blocks[current].terminator = .goto(loop.breakTarget)
        return false
      case .continueStatement(let label, let line, let column):
        guard let loop = controlStack.last(where: { label == nil || $0.label == label }) else {
          throw SwiftSourceError(
            "continue does not name an enclosing loop", line: line, column: column)
        }
        blocks[current].terminator = .goto(loop.continueTarget)
        return false
      case .labeledStatement(let label, let statement, let line, let column):
        switch statement {
        case .whileLoop, .repeatWhile, .forLoop:
          pendingLoopLabel = label
          return try compileSequence(
            [statement], entry: current, exit: exit, currentFunction: currentFunction)
        default:
          throw SwiftSourceError(
            "a label in an async function must name a loop", line: line, column: column)
        }
      case .block:
        continue
      }
    }
    blocks[current].terminator = .goto(exit)
    return true
  }

  private func containsAwaitExceptTopLevel(_ expression: SwiftSourceExpr) -> Bool {
    guard case .awaitExpression(let inner) = expression else { return containsAwait(expression) }
    return containsAwait(inner)
  }
}

private func asyncInt(_ value: Int) -> SwiftSourceExpr {
  .integer(SwiftSourceInteger(String(value)))
}

enum SwiftSourceAsync {
  static func lower(
    _ program: SwiftSourceProgram, notes: inout [String], maxCalls: Int = 2,
    trace: inout SwiftAsyncTrace?
  ) throws -> SwiftSourceProgram {
    let program = try SwiftAsyncNormalize.normalize(program)
    let globalNames = Set(program.variables.map(\.name))
    let asyncFunctions = program.functions.filter(\.isAsync)
    guard !asyncFunctions.isEmpty else { return program }
    let asyncNames = Set(asyncFunctions.map(\.name))
    let functionsByName = Dictionary(
      uniqueKeysWithValues: program.functions.map { ($0.name, $0) })
    func sanitize(_ name: String) -> String {
      String(name.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })
    }
    let sortedAsync = asyncFunctions
    var machineIndex: [String: Int] = [:]
    for (index, function) in sortedAsync.enumerated() { machineIndex[function.name] = index }
    var generatedStructs: [SwiftSourceStruct] = []
    var generatedVariables: [SwiftSourceStateVariable] = []
    var generatedFunctions: [SwiftSourceFunction] = []
    var replacedNames = Set<String>()
    var traceFrames: [SwiftAsyncTrace.Frame] = []
    var actionLabels: [String: String] = [:]
    var displayNames: [String: String] = [:]
    if !asyncFunctions.isEmpty {
      notes.append(
        "TLA-swift checked for at most \(maxCalls) calls of each async function at the same time")
    }

    var machineEntry: [String: Int] = [:]
    let stateTypes = try stateVariableTypes(program)
    let structMap = Dictionary(uniqueKeysWithValues: program.structs.map { ($0.name, $0) })
    let enumMap = Dictionary(uniqueKeysWithValues: program.enums.map { ($0.name, $0) })

    var builders: [String: AsyncCFGBuilder] = [:]
    generatedVariables.append(
      SwiftSourceStateVariable(
        name: "TlaSwiftRunning", isMutable: true, declaredType: .int,
        initial: .integer(0), line: 1, column: 1))
    generatedVariables.append(
      SwiftSourceStateVariable(
        name: "TlaSwiftLoopTurns", isMutable: true, declaredType: .int,
        initial: .integer(0), line: 1, column: 1))
    var localTypesByName: [String: [String: SwiftSourceType]] = [:]
    var exitBlocks: [String: Int] = [:]
    for function in sortedAsync {
      let functionLocalTypes = try collectLocalTypes(
        function: function, program: program, stateTypes: stateTypes, structMap: structMap,
        enumMap: enumMap, functionsByName: functionsByName)
      let localNames = Set(functionLocalTypes.keys)
      let ownerPrefix: String? = {
        guard let separator = function.name.firstIndex(of: "_") else { return nil }
        let prefix = String(function.name[..<separator])
        if program.classes.contains(where: { $0.name == prefix })
          || program.variables.contains(where: { $0.name == prefix })
          || asyncNames.contains(where: { $0.hasPrefix(prefix + "_") })
        {
          return prefix
        }
        return nil
      }()
      if let ownerPrefix {
        let owner =
          program.classes.first(where: { $0.name == ownerPrefix })
          ?? program.variables.first { variable in
            variable.name == ownerPrefix
          }.flatMap { variable -> SwiftSourceClass? in
            guard case .call(let callee, _) = variable.initial else { return nil }
            return program.classes.first(where: { $0.name == callee })
          }
        if let owner, !owner.isActor, !owner.isMainActor, !function.isMainActor {
          throw SwiftSourceError(
            "concurrent calls on non-isolated class '\(owner.name)' are a data race; use an actor or mark '\(owner.name)' @MainActor",
            line: function.line, column: function.column)
        }
      }
      displayNames[function.name] = {
        guard let ownerPrefix, function.name.hasPrefix(ownerPrefix + "_") else {
          return function.name
        }
        return String(function.name.dropFirst(ownerPrefix.count + 1))
      }()
      let builder = AsyncCFGBuilder(
        localNames: localNames, functions: functionsByName, asyncNames: asyncNames,
        ownerPrefix: ownerPrefix, maxCalls: maxCalls)
      let exitBlock = builder.newBlock()
      builder.blocks[exitBlock].terminator = .finish
      let entryBlock = builder.newBlock()
      let waits = implicitAsyncLetWaits(function.body, function: function)
      try builder.compileSequence(
        function.body + waits, entry: entryBlock, exit: exitBlock,
        currentFunction: function.name)
      builders[function.name] = builder
      localTypesByName[function.name] = functionLocalTypes
      exitBlocks[function.name] = exitBlock
      machineEntry[function.name] = entryBlock
    }
    for function in sortedAsync {
      replacedNames.insert(function.name)
      guard let builder = builders[function.name],
        let functionLocalTypes = localTypesByName[function.name],
        let entryBlock = machineEntry[function.name]
      else { continue }
      let localNames = Set(functionLocalTypes.keys)
      guard let index = machineIndex[function.name] else { continue }
      let safeName = sanitize(function.name)
      var frameVariables: [String] = []
      let classLocalNames = Set(
        functionLocalTypes.filter { _, type in
          if case .named(let name) = type {
            return program.classes.contains(where: { $0.name == name })
          }
          return false
        }.keys)
      func frameFieldType(_ type: SwiftSourceType) -> SwiftSourceType {
        if case .named(let name) = type,
          program.classes.contains(where: { $0.name == name })
        {
          return .optional(.named(name))
        }
        return type
      }
      for slot in 0..<maxCalls {
        let frameTypeName = "AsyncFrame_\(safeName)_\(slot)"
        let frameVarName = "asyncFrame_\(safeName)_\(slot)"
        frameVariables.append(frameVarName)
        var fields: [SwiftSourceRecordField] = [
          SwiftSourceRecordField(name: "state", value: defaultValue(for: .int, program: program)),
          SwiftSourceRecordField(name: "pc", value: defaultValue(for: .int, program: program)),
          SwiftSourceRecordField(
            name: "parent", value: defaultValue(for: .int, program: program)),
          SwiftSourceRecordField(
            name: "calleeSlot", value: defaultValue(for: .int, program: program)),
          SwiftSourceRecordField(
            name: "threw", value: defaultValue(for: .bool, program: program)),
          SwiftSourceRecordField(
            name: "ret",
            value: defaultValue(
              for: frameFieldType(function.returnType ?? .int), program: program)),
        ]
        var structFields: [SwiftSourceField] = [
          SwiftSourceField(
            name: "state", type: .int, line: function.line, column: function.column, initial: nil),
          SwiftSourceField(
            name: "pc", type: .int, line: function.line, column: function.column, initial: nil),
          SwiftSourceField(
            name: "parent", type: .int, line: function.line, column: function.column,
            initial: nil),
          SwiftSourceField(
            name: "calleeSlot", type: .int, line: function.line, column: function.column,
            initial: nil),
          SwiftSourceField(
            name: "threw", type: .bool, line: function.line, column: function.column,
            initial: nil),
          SwiftSourceField(
            name: "ret", type: frameFieldType(function.returnType ?? .int), line: function.line,
            column: function.column, initial: nil),
        ]
        for (name, type) in functionLocalTypes.sorted(by: { $0.key < $1.key }) {
          let fieldName = "v_\(name)"
          let storedType = frameFieldType(type)
          fields.append(
            SwiftSourceRecordField(
              name: fieldName, value: defaultValue(for: storedType, program: program)))
          structFields.append(
            SwiftSourceField(
              name: fieldName, type: storedType, line: function.line, column: function.column,
              initial: nil))
        }
        for name in builder.asyncLetOrder.sorted() {
          let flagName = "awaited_\(name)"
          fields.append(SwiftSourceRecordField(name: flagName, value: .boolean(false)))
          structFields.append(
            SwiftSourceField(
              name: flagName, type: .bool, line: function.line, column: function.column,
              initial: nil))
        }
        generatedStructs.append(
          SwiftSourceStruct(
            name: frameTypeName, genericParameters: [], genericConstraints: [:],
            conformances: [], fields: structFields, line: function.line,
            column: function.column))
        generatedVariables.append(
          SwiftSourceStateVariable(
            name: frameVarName, isMutable: true, declaredType: .named(frameTypeName),
            initial: .record(fields), line: function.line, column: function.column))
        traceFrames.append(
          SwiftAsyncTrace.Frame(
            variable: frameVarName,
            displayName: displayNames[function.name] ?? function.name,
            callNumber: slot + 1,
            locals: functionLocalTypes.sorted(by: { $0.key < $1.key }).map { name, type in
              let printed: String
              switch type {
              case .int, .uint: printed = "0"
              case .bool: printed = "FALSE"
              case .string: printed = "\"\""
              default: printed = ""
              }
              return ("v_\(name)", name, printed)
            }))
      }
      let mustAwaitedAtBlock = computeMustAwaited(builder: builder, entry: entryBlock)
      func resetAsyncLetFlags(
        _ targetFrame: String, for calleeName: String
      ) -> [SwiftSourceStatement] {
        guard let calleeBuilder = builders[calleeName] else { return [] }
        return calleeBuilder.asyncLetOrder.sorted().map { name in
          assignField(targetFrame, "awaited_\(name)", .boolean(false), function)
        }
      }
      for slot in 0..<maxCalls {
        let frame = frameVariables[slot]
        let parentToken = index * maxCalls + slot + 1
        var actionGuards: [SwiftSourceExpr] = []
        var clearedFrameName: String? = nil
        var loopContinuationBlocks: Set<Int> = []
        func drainUnawaitedLets(at blockIndex: Int) -> (
          guards: [SwiftSourceExpr], statements: [SwiftSourceStatement]
        ) {
          let mustAwaited = mustAwaitedAtBlock[blockIndex]
          var guards: [SwiftSourceExpr] = []
          var statements: [SwiftSourceStatement] = []
          for name in builder.asyncLetOrder where !mustAwaited.contains(name) {
            guard let binding = builder.asyncLetBindings[name] else { continue }
            let safeCallee = sanitize(binding.call.callee)
            let calleeFrame = "asyncFrame_\(safeCallee)_\(binding.slot)"
            let awaitedFlag = field(frame, "awaited_\(name)")
            guards.append(
              .binary(
                "||",
                .binary(
                  "||", awaitedFlag,
                  .binary("!=", field(calleeFrame, "parent"), asyncInt(parentToken))),
                .binary("==", field(calleeFrame, "state"), .integer(2))))
            statements.append(
              .branch(
                condition: .binary(
                  "&&", .not(awaitedFlag),
                  .binary("==", field(calleeFrame, "parent"), asyncInt(parentToken))),
                then: [
                  assignField(calleeFrame, "state", .integer(0), function),
                  assignField(calleeFrame, "parent", .integer(0), function),
                  assignField(frame, "awaited_\(name)", .boolean(true), function),
                ],
                otherwise: [],
                line: function.line, column: function.column))
          }
          return (guards, statements)
        }
        func emitPath(
          _ blockIndex: Int, _ visited: Set<Int>
        ) throws -> [SwiftSourceStatement] {
          if visited.contains(blockIndex) {
            loopContinuationBlocks.insert(blockIndex)
            let limit = SwiftSourceExpr.choose(
              .binary(">=", .variable("TlaSwiftLoopTurns"), .integer(9999)),
              .modelValue(
                "Assert(FALSE, \"loop at Swift:\(function.line) did not end after 10000 turns\")"),
              .binary("+", .variable("TlaSwiftLoopTurns"), .integer(1)))
            return [
              assignField(frame, "pc", asyncInt(blockIndex), function),
              .assign(
                name: "TlaSwiftRunning", operator: "=", value: asyncInt(parentToken),
                line: function.line, column: function.column),
              .assign(
                name: "TlaSwiftLoopTurns", operator: "=", value: limit,
                line: function.line, column: function.column),
            ]
          }
          var seen = visited
          seen.insert(blockIndex)
          let block = builder.blocks[blockIndex]
          var statements = rewriteStatements(
            block.statements, locals: localNames, frameVar: frame, classLocals: classLocalNames)
          switch block.terminator {
          case .unreachable:
            return statements
          case .goto(let target):
            statements.append(contentsOf: try emitPath(target, seen))
            return statements
          case .branch(let condition, let thenTarget, let elseTarget):
            statements.append(
              .branch(
                condition: rewriteExpression(
                  condition, locals: localNames, frameVar: frame, classLocals: classLocalNames),
                then: try emitPath(thenTarget, seen),
                otherwise: try emitPath(elseTarget, seen),
                line: function.line, column: function.column))
            return statements
          case .suspend(let resumeBlock):
            statements.append(assignField(frame, "pc", asyncInt(resumeBlock), function))
            statements.append(resetRunningStatement(function))
            return statements
          case .step(let nextBlock):
            loopContinuationBlocks.insert(nextBlock)
            statements.append(assignField(frame, "pc", asyncInt(nextBlock), function))
            statements.append(
              .assign(
                name: "TlaSwiftRunning", operator: "=", value: asyncInt(parentToken),
                line: function.line, column: function.column))
            return statements
          case .suspendResume(let nextBlock):
            statements.append(contentsOf: try emitPath(nextBlock, seen))
            return statements
          case .storeReturn(let value, let nextBlock):
            if function.returnType != nil {
              statements.append(
                assignField(
                  frame, "ret",
                  rewriteExpression(
                    value, locals: localNames, frameVar: frame, classLocals: classLocalNames),
                  function))
            }
            statements.append(contentsOf: try emitPath(nextBlock, seen))
            return statements
          case .finish:
            let drain = drainUnawaitedLets(at: blockIndex)
            actionGuards.append(contentsOf: drain.guards)
            statements.append(contentsOf: drain.statements)
            statements.append(
              contentsOf: finishStatements(frame: frame, threw: false, function: function))
            return statements
          case .returnValue(let value):
            if let value, function.returnType != nil {
              statements.append(
                assignField(
                  frame, "ret",
                  rewriteExpression(
                    value, locals: localNames, frameVar: frame, classLocals: classLocalNames),
                  function))
            }
            let drain = drainUnawaitedLets(at: blockIndex)
            actionGuards.append(contentsOf: drain.guards)
            statements.append(contentsOf: drain.statements)
            statements.append(
              contentsOf: finishStatements(frame: frame, threw: false, function: function))
            return statements
          case .throwValue:
            let drain = drainUnawaitedLets(at: blockIndex)
            actionGuards.append(contentsOf: drain.guards)
            statements.append(contentsOf: drain.statements)
            statements.append(
              contentsOf: finishStatements(frame: frame, threw: true, function: function))
            return statements
          case .asyncLetStart(let call, let letSlot, let declaredName, let nextBlock):
            guard let calleeEntry = machineEntry[call.callee] else {
              throw SwiftSourceError(
                "async let call '\(call.callee)' could not be resolved", line: function.line,
                column: function.column)
            }
            let safeCallee = sanitize(call.callee)
            let calleeFrame = "asyncFrame_\(safeCallee)_\(letSlot)"
            if clearedFrameName == calleeFrame {
              clearedFrameName = nil
            } else {
              actionGuards.append(.binary("==", field(calleeFrame, "state"), .integer(0)))
            }
            statements.append(
              assignField(frame, "awaited_\(declaredName)", .boolean(false), function))
            statements.append(assignField(calleeFrame, "state", .integer(1), function))
            statements.append(assignField(calleeFrame, "pc", asyncInt(calleeEntry), function))
            statements.append(assignField(calleeFrame, "parent", asyncInt(parentToken), function))
            statements.append(assignField(calleeFrame, "calleeSlot", .integer(0), function))
            statements.append(assignField(calleeFrame, "threw", .boolean(false), function))
            statements.append(contentsOf: resetAsyncLetFlags(calleeFrame, for: call.callee))
            if let calleeFunction = functionsByName[call.callee] {
              for (parameter, argument) in zip(calleeFunction.parameters, call.arguments) {
                statements.append(
                  assignField(
                    calleeFrame, "v_\(parameter.name)",
                    rewriteExpression(
                      argument.value, locals: localNames, frameVar: frame,
                      classLocals: classLocalNames),
                    function))
              }
            }
            statements.append(contentsOf: try emitPath(nextBlock, seen))
            return statements
          case .taskStart(let call, let taskSlot, let nextBlock):
            guard let calleeEntry = machineEntry[call.callee] else {
              throw SwiftSourceError(
                "Task call '\(call.callee)' could not be resolved", line: function.line,
                column: function.column)
            }
            let safeCallee = sanitize(call.callee)
            let calleeFrame = "asyncFrame_\(safeCallee)_\(taskSlot)"
            if clearedFrameName == calleeFrame {
              clearedFrameName = nil
            } else {
              actionGuards.append(.binary("==", field(calleeFrame, "state"), .integer(0)))
            }
            statements.append(assignField(calleeFrame, "state", .integer(1), function))
            statements.append(assignField(calleeFrame, "pc", asyncInt(calleeEntry), function))
            statements.append(assignField(calleeFrame, "parent", .integer(0), function))
            statements.append(assignField(calleeFrame, "calleeSlot", .integer(0), function))
            statements.append(assignField(calleeFrame, "threw", .boolean(false), function))
            statements.append(contentsOf: resetAsyncLetFlags(calleeFrame, for: call.callee))
            if let calleeFunction = functionsByName[call.callee] {
              for (parameter, argument) in zip(calleeFunction.parameters, call.arguments) {
                statements.append(
                  assignField(
                    calleeFrame, "v_\(parameter.name)",
                    rewriteExpression(
                      argument.value, locals: localNames, frameVar: frame,
                      classLocals: classLocalNames),
                    function))
              }
            }
            statements.append(contentsOf: try emitPath(nextBlock, seen))
            return statements
          case .asyncLetWait(_, _, _, _, _):
            statements.append(assignField(frame, "pc", asyncInt(blockIndex), function))
            statements.append(resetRunningStatement(function))
            return statements
          case .awaitStart(let call, let waitBlock):
            guard machineEntry[call.callee] != nil, let calleeEntry = machineEntry[call.callee]
            else {
              throw SwiftSourceError(
                "async call '\(call.callee)' could not be resolved", line: function.line,
                column: function.column)
            }
            let calleeSlot = slot
            let safeCallee = sanitize(call.callee)
            let calleeFrame = "asyncFrame_\(safeCallee)_\(calleeSlot)"
            if clearedFrameName == calleeFrame {
              clearedFrameName = nil
            } else {
              actionGuards.append(
                .binary("==", field(calleeFrame, "state"), .integer(0)))
            }
            statements.append(assignField(calleeFrame, "state", .integer(1), function))
            statements.append(
              assignField(calleeFrame, "pc", asyncInt(calleeEntry), function))
            statements.append(
              assignField(calleeFrame, "parent", asyncInt(parentToken), function))
            statements.append(assignField(calleeFrame, "calleeSlot", .integer(0), function))
            statements.append(assignField(calleeFrame, "threw", .boolean(false), function))
            statements.append(contentsOf: resetAsyncLetFlags(calleeFrame, for: call.callee))
            if let calleeFunction = functionsByName[call.callee] {
              for (parameter, argument) in zip(calleeFunction.parameters, call.arguments) {
                statements.append(
                  assignField(
                    calleeFrame, "v_\(parameter.name)",
                    rewriteExpression(
                      argument.value, locals: localNames, frameVar: frame,
                      classLocals: classLocalNames),
                    function))
              }
            }
            statements.append(assignField(frame, "calleeSlot", asyncInt(calleeSlot), function))
            statements.append(assignField(frame, "pc", asyncInt(waitBlock), function))
            statements.append(resetRunningStatement(function))
            return statements
          case .awaitResume:
            throw SwiftSourceError(
              "internal async resume block reached as synchronous code", line: function.line,
              column: function.column)
          }
        }
        let entryBody = try emitPath(entryBlock, [])
        let displayName = displayNames[function.name] ?? function.name
        let hasContract = function.tag?.name == "ensures" || function.tag?.name == "requires"
        func globalVariables(ofClass className: String) -> [String] {
          program.variables.compactMap { variable in
            if case .named(let name)? = variable.declaredType, name == className {
              return variable.name
            }
            return nil
          }
        }
        let classParameters = function.parameters.compactMap {
          parameter -> (name: String, className: String)? in
          if case .named(let className) = parameter.type,
            program.classes.contains(where: { $0.name == className })
          {
            return (parameter.name, className)
          }
          return nil
        }
        let globalsForParameters = classParameters.allSatisfy {
          !globalVariables(ofClass: $0.className).isEmpty
        }
        var visited = Set<String>()
        let environmentCanStart =
          !function.isPrivate && globalsForParameters
          && (hasContract
            || functionReferencesGlobal(
              function, globals: globalNames, functions: functionsByName, visited: &visited))
        if environmentCanStart {
          let startName = "async_\(safeName)_start_\(slot)"
          var setup: [SwiftSourceStatement] = []
          setup.append(assignField(frame, "state", .integer(1), function))
          setup.append(assignField(frame, "pc", asyncInt(entryBlock), function))
          setup.append(assignField(frame, "parent", .integer(0), function))
          setup.append(assignField(frame, "calleeSlot", .integer(0), function))
          setup.append(assignField(frame, "threw", .boolean(false), function))
          setup.append(contentsOf: resetAsyncLetFlags(frame, for: function.name))
          setup.append(
            .assign(
              name: "TlaSwiftLoopTurns", operator: "=", value: .integer(0),
              line: function.line, column: function.column))
          for parameter in function.parameters {
            setup.append(
              assignField(frame, "v_\(parameter.name)", .variable(parameter.name), function))
          }
          var startGuards =
            [
              SwiftSourceExpr.binary("==", field(frame, "state"), .integer(0)),
              .binary("==", .variable("TlaSwiftRunning"), .integer(0)),
            ] + actionGuards
          for parameter in classParameters {
            let candidates = globalVariables(ofClass: parameter.className).map {
              SwiftSourceExpr.binary(
                "==", .variable(parameter.name), .variable($0))
            }
            if let first = candidates.first {
              let reachable = candidates.dropFirst().reduce(first) { .binary("||", $0, $1) }
              startGuards.append(reachable)
            }
          }
          let combined = startGuards.dropFirst().reduce(startGuards[0]) {
            .binary("&&", $0, $1)
          }
          generatedFunctions.append(
            SwiftSourceFunction(
              name: startName, genericParameters: [], genericConstraints: [:],
              parameters: function.parameters, returnType: nil,
              body: [
                SwiftSourceStatement.guardCondition(
                  combined, line: function.line, column: function.column)
              ] + setup + entryBody,
              tag: nil, isPrivate: false, line: function.line, column: function.column))
          actionLabels[startName] = "\(displayName) (call \(slot + 1)) starts"
        }
        let entryName = "async_\(safeName)_\(slot)_entry"
        generatedFunctions.append(
          makeAction(
            name: entryName, frame: frame, blockIndex: entryBlock,
            extraGuards: actionGuards, body: entryBody, function: function,
            runningToken: parentToken))
        actionLabels[entryName] = "\(displayName) (call \(slot + 1)) starts"
        for (blockIndex, block) in builder.blocks.enumerated() {
          guard case .awaitResume(let call, let nextBlock) = block.terminator else { continue }
          let calleeSlot = slot
          let safeCallee = sanitize(call.callee)
          let calleeFrame = "asyncFrame_\(safeCallee)_\(calleeSlot)"
          actionGuards = []
          var resumeBody: [SwiftSourceStatement] = []
          if let resultLocal = call.resultLocal {
            resumeBody.append(
              assignField(frame, "v_\(resultLocal)", field(calleeFrame, "ret"), function))
          }
          resumeBody.append(assignField(calleeFrame, "state", .integer(0), function))
          resumeBody.append(assignField(calleeFrame, "parent", .integer(0), function))
          resumeBody.append(resetRunningStatement(function))
          clearedFrameName = calleeFrame
          resumeBody.append(contentsOf: try emitPath(nextBlock, []))
          clearedFrameName = nil
          var thrownBody: [SwiftSourceStatement] = [
            assignField(calleeFrame, "state", .integer(0), function),
            assignField(calleeFrame, "parent", .integer(0), function),
            resetRunningStatement(function),
          ]
          thrownBody.append(
            contentsOf: finishStatements(frame: frame, threw: true, function: function))
          let body: [SwiftSourceStatement] = [
            .branch(
              condition: field(calleeFrame, "threw"), then: thrownBody, otherwise: resumeBody,
              line: function.line, column: function.column)
          ]
          let guards: [SwiftSourceExpr] =
            [
              .binary("==", field(calleeFrame, "state"), .integer(2)),
              .binary("==", field(frame, "calleeSlot"), asyncInt(calleeSlot)),
            ] + actionGuards
          let waitName = "async_\(safeName)_\(slot)_wait_\(blockIndex)"
          generatedFunctions.append(
            makeAction(
              name: waitName, frame: frame,
              blockIndex: blockIndex, extraGuards: guards, body: body, function: function,
              runningToken: parentToken))
          actionLabels[waitName] =
            "\(displayNames[function.name] ?? function.name) (call \(slot + 1)) continues after the await in line \(call.line)"
        }
        for (blockIndex, block) in builder.blocks.enumerated() {
          guard case .suspendResume(let nextBlock) = block.terminator else { continue }
          actionGuards = []
          let body = try emitPath(nextBlock, [])
          let guards: [SwiftSourceExpr] = actionGuards
          let suspendName = "async_\(safeName)_\(slot)_suspend_\(blockIndex)"
          generatedFunctions.append(
            makeAction(
              name: suspendName, frame: frame, blockIndex: blockIndex, extraGuards: guards,
              body: body, function: function, runningToken: parentToken))
          actionLabels[suspendName] =
            "\(displayNames[function.name] ?? function.name) (call \(slot + 1)) continues"
        }
        for (blockIndex, block) in builder.blocks.enumerated() {
          guard
            case .asyncLetWait(
              let call, let letSlot, let declared, let resultLocal, let nextBlock) = block
              .terminator
          else { continue }
          let safeCallee = sanitize(call.callee)
          let calleeFrame = "asyncFrame_\(safeCallee)_\(letSlot)"
          let awaitedFlag = field(frame, "awaited_\(declared)")
          actionGuards = []
          var waitBody: [SwiftSourceStatement] = [
            assignField(frame, "v_\(declared)", field(calleeFrame, "ret"), function)
          ]
          if let resultLocal, resultLocal != declared {
            waitBody.append(
              assignField(frame, "v_\(resultLocal)", field(calleeFrame, "ret"), function))
          }
          waitBody.append(assignField(frame, "awaited_\(declared)", .boolean(true), function))
          waitBody.append(assignField(calleeFrame, "state", .integer(0), function))
          waitBody.append(assignField(calleeFrame, "parent", .integer(0), function))
          waitBody.append(resetRunningStatement(function))
          clearedFrameName = calleeFrame
          waitBody.append(contentsOf: try emitPath(nextBlock, []))
          clearedFrameName = nil
          let guards: [SwiftSourceExpr] =
            [
              .not(awaitedFlag),
              .binary("==", field(calleeFrame, "parent"), asyncInt(parentToken)),
              .binary("==", field(calleeFrame, "state"), .integer(2)),
            ] + actionGuards
          let waitName = "async_\(safeName)_\(slot)_letwait_\(blockIndex)"
          generatedFunctions.append(
            makeAction(
              name: waitName, frame: frame, blockIndex: blockIndex, extraGuards: guards,
              body: waitBody, function: function, runningToken: parentToken))
          actionLabels[waitName] =
            "\(displayNames[function.name] ?? function.name) (call \(slot + 1)) continues after awaiting \(declared) in line \(call.line)"

          actionGuards = []
          var cachedBody: [SwiftSourceStatement] = []
          if let resultLocal, resultLocal != declared {
            cachedBody.append(
              assignField(frame, "v_\(resultLocal)", field(frame, "v_\(declared)"), function))
          }
          cachedBody.append(resetRunningStatement(function))
          cachedBody.append(contentsOf: try emitPath(nextBlock, []))
          let cachedGuards: [SwiftSourceExpr] =
            [
              .binary(
                "||", awaitedFlag,
                .binary("!=", field(calleeFrame, "parent"), asyncInt(parentToken)))
            ] + actionGuards
          let cachedWaitName = "async_\(safeName)_\(slot)_letwait_\(blockIndex)_cached"
          generatedFunctions.append(
            makeAction(
              name: cachedWaitName, frame: frame, blockIndex: blockIndex,
              extraGuards: cachedGuards, body: cachedBody, function: function,
              runningToken: parentToken))
          actionLabels[cachedWaitName] =
            "\(displayNames[function.name] ?? function.name) (call \(slot + 1)) continues after awaiting \(declared) in line \(call.line)"
        }
        var emittedLoopBlocks = Set<Int>()
        while true {
          guard
            let blockIndex = loopContinuationBlocks.first(where: {
              !emittedLoopBlocks.contains($0)
            })
          else { break }
          emittedLoopBlocks.insert(blockIndex)
          actionGuards = []
          let body = try emitPath(blockIndex, [])
          let guards: [SwiftSourceExpr] = actionGuards
          let loopName = "async_\(safeName)_\(slot)_loop_\(blockIndex)"
          generatedFunctions.append(
            makeAction(
              name: loopName, frame: frame, blockIndex: blockIndex, extraGuards: guards,
              body: body, function: function, runningToken: parentToken))
          actionLabels[loopName] =
            "\(displayNames[function.name] ?? function.name) (call \(slot + 1)) continues"
        }
      }
    }
    let remainingFunctions = program.functions.filter { !replacedNames.contains($0.name) }
    trace = SwiftAsyncTrace(
      frames: traceFrames, actionLabels: actionLabels,
      hiddenVariables: ["TlaSwiftRunning", "TlaSwiftLoopTurns"])
    return SwiftSourceProgram(
      variables: program.variables + generatedVariables,
      functions: remainingFunctions + generatedFunctions,
      enums: program.enums, structs: program.structs + generatedStructs,
      classes: program.classes, protocols: program.protocols, extensions: program.extensions)
  }

  private static func computeMustAwaited(
    builder: AsyncCFGBuilder, entry: Int
  ) -> [Set<String>] {
    let count = builder.blocks.count
    var mustIn: [Set<String>?] = Array(repeating: nil, count: count)
    if entry < count { mustIn[entry] = [] }
    var changed = true
    while changed {
      changed = false
      for index in 0..<count {
        guard let currentIn = mustIn[index] else { continue }
        var out = currentIn
        var targets: [Int] = []
        switch builder.blocks[index].terminator {
        case .goto(let target), .suspend(let target), .suspendResume(let target),
          .step(let target), .awaitStart(_, let target), .awaitResume(_, let target),
          .taskStart(_, _, let target), .storeReturn(_, let target):
          targets = [target]
        case .asyncLetStart(_, _, let declared, let target):
          out.remove(declared)
          targets = [target]
        case .asyncLetWait(_, _, let declared, _, let target):
          out.insert(declared)
          targets = [target]
        case .branch(_, let thenTarget, let elseTarget):
          targets = [thenTarget, elseTarget]
        case .unreachable, .finish, .returnValue, .throwValue:
          targets = []
        }
        for target in targets where target < count {
          if let existing = mustIn[target] {
            let narrowed = existing.intersection(out)
            if narrowed != existing {
              mustIn[target] = narrowed
              changed = true
            }
          } else {
            mustIn[target] = out
            changed = true
          }
        }
      }
    }
    return mustIn.map { $0 ?? [] }
  }

  private static func functionReferencesGlobal(
    _ function: SwiftSourceFunction, globals: Set<String>,
    functions: [String: SwiftSourceFunction], visited: inout Set<String>
  ) -> Bool {
    if !visited.insert(function.name).inserted { return false }
    let ownerPrefix: String? = {
      guard let separator = function.name.firstIndex(of: "_") else { return nil }
      return String(function.name[..<separator])
    }()
    func referencesCallee(_ name: String) -> Bool {
      if let callee = functions[name] {
        return functionReferencesGlobal(
          callee, globals: globals, functions: functions, visited: &visited)
      }
      if let ownerPrefix, let callee = functions["\(ownerPrefix)_\(name)"] {
        return functionReferencesGlobal(
          callee, globals: globals, functions: functions, visited: &visited)
      }
      return false
    }
    func expression(_ value: SwiftSourceExpr) -> Bool {
      if !value.references.isDisjoint(with: globals) { return true }
      switch value {
      case .awaitExpression(let inner):
        return expression(inner)
      case .methodCall(let base, let method, let args):
        if case .variable("self") = base, referencesCallee(method) { return true }
        return expression(base) || args.contains { expression($0.value) }
      case .call(let name, let args):
        if args.contains(where: { expression($0.value) }) { return true }
        return referencesCallee(name)
      case .binary(_, let lhs, let rhs):
        return expression(lhs) || expression(rhs)
      case .choose(let condition, let then, let otherwise):
        return expression(condition) || expression(then) || expression(otherwise)
      case .not(let inner), .negate(let inner), .forceUnwrap(let inner):
        return expression(inner)
      case .tuple(let elements), .arrayLiteral(let elements), .collectionLiteral(let elements),
        .setLiteral(let elements):
        return elements.contains(where: expression)
      default:
        return false
      }
    }
    func statements(_ list: [SwiftSourceStatement]) -> Bool {
      for statement in list {
        switch statement {
        case .asyncLet(_, _, let value, _, _):
          if expression(value) { return true }
        case .bind(_, _, let value, _, _), .throwStatement(let value, _, _),
          .returnExpression(let value, _, _), .guardCondition(let value, _, _):
          if expression(value) { return true }
        case .assign(let name, _, let value, _, _), .assignPath(let name, _, _, let value, _, _):
          if globals.contains(name) || expression(value) { return true }
        case .call(let name, let args, _, _):
          if args.contains(where: { expression($0.value) }) || referencesCallee(name) {
            return true
          }
        case .methodStatement(let base, let method, let args, _, _):
          if globals.contains(base) || args.contains(where: { expression($0.value) }) {
            return true
          }
          if base == "self" && referencesCallee(method) { return true }
        case .fieldMethodStatement(let base, _, _, let args, _, _):
          if globals.contains(base) || args.contains(where: { expression($0.value) }) {
            return true
          }
        case .branch(let c, let t, let o, _, _):
          if expression(c) || statements(t) || statements(o) { return true }
        case .optionalBranch(_, let v, let t, let o, _, _):
          if expression(v) || statements(t) || statements(o) { return true }
        case .whileLoop(let c, let body, _, _), .repeatWhile(let c, let body, _, _):
          if expression(c) || statements(body) { return true }
        case .forLoop(_, let l, let u, _, let body, _, _):
          if expression(l) || expression(u) || statements(body) { return true }
        case .forEachLoop(_, let c, let body, _, _), .tupleForEachLoop(_, let c, let body, _, _):
          if expression(c) || statements(body) { return true }
        case .block(let body):
          if statements(body) { return true }
        case .tryCatch(let tryBody, let catchBody, _, _):
          if statements(tryBody) || statements(catchBody) { return true }
        case .switchStatement(let v, let cases, _, _):
          if expression(v) || cases.contains(where: { statements($0.body) }) { return true }
        case .labeledStatement(_, let inner, _, _):
          if statements([inner]) { return true }
        default:
          break
        }
      }
      return false
    }
    return statements(function.body)
  }

  private static func makeAction(
    name: String, frame: String, blockIndex: Int, extraGuards: [SwiftSourceExpr],
    body: [SwiftSourceStatement], function: SwiftSourceFunction, runningToken: Int
  ) -> SwiftSourceFunction {
    var guards: [SwiftSourceExpr] = [
      .binary("==", field(frame, "state"), .integer(1)),
      .binary("==", field(frame, "pc"), asyncInt(blockIndex)),
      .binary(
        "||", .binary("==", .variable("TlaSwiftRunning"), .integer(0)),
        .binary("==", .variable("TlaSwiftRunning"), asyncInt(runningToken))),
    ]
    guards.append(contentsOf: extraGuards)
    let combined = guards.dropFirst().reduce(guards[0]) { .binary("&&", $0, $1) }
    let fullBody =
      [
        SwiftSourceStatement.guardCondition(
          combined, line: function.line, column: function.column)
      ] + body
    return SwiftSourceFunction(
      name: name, genericParameters: [], genericConstraints: [:], parameters: [],
      returnType: nil, body: fullBody, tag: nil, isPrivate: false, line: function.line,
      column: function.column)
  }

  private static func field(_ frame: String, _ name: String) -> SwiftSourceExpr {
    .member(.variable(frame), name)
  }

  private static func assignField(
    _ frame: String, _ name: String, _ value: SwiftSourceExpr, _ function: SwiftSourceFunction
  ) -> SwiftSourceStatement {
    .assignPath(
      base: frame, path: [name], operator: "=", value: value, line: function.line,
      column: function.column)
  }

  private static func resetRunningStatement(_ function: SwiftSourceFunction)
    -> SwiftSourceStatement
  {
    .assign(
      name: "TlaSwiftRunning", operator: "=", value: .integer(0), line: function.line,
      column: function.column)
  }

  private static func finishStatements(
    frame: String, threw: Bool, function: SwiftSourceFunction
  ) -> [SwiftSourceStatement] {
    var result: [SwiftSourceStatement] = []
    result.append(resetRunningStatement(function))
    result.append(
      .assign(
        name: "TlaSwiftLoopTurns", operator: "=", value: .integer(0), line: function.line,
        column: function.column))
    if threw {
      result.append(assignField(frame, "threw", .boolean(true), function))
    }
    result.append(
      .branch(
        condition: .binary("==", field(frame, "parent"), .integer(0)),
        then: [assignField(frame, "state", .integer(0), function)],
        otherwise: [assignField(frame, "state", .integer(2), function)],
        line: function.line, column: function.column))
    return result
  }

  private static func rewriteExpression(
    _ expression: SwiftSourceExpr, locals: Set<String>, frameVar: String,
    classLocals: Set<String> = []
  ) -> SwiftSourceExpr {
    switch expression {
    case .variable(let name):
      if locals.contains(name) {
        let field = SwiftSourceExpr.member(.variable(frameVar), "v_\(name)")
        return classLocals.contains(name) ? .forceUnwrap(field) : field
      }
      return expression
    case .integer, .boolean, .string, .enumCase, .nilLiteral, .modelValue:
      return expression
    case .awaitExpression(let value):
      return rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals)
    case .not(let value):
      return .not(
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .negate(let value):
      return .negate(
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .binary(let operation, let lhs, let rhs):
      return .binary(
        operation,
        rewriteExpression(lhs, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(rhs, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        rewriteExpression(condition, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(then, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(otherwise, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .call(let name, let arguments):
      return .call(
        name,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .member(let base, let field):
      return .member(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals), field
      )
    case .enumCaseValue(let enumName, let caseName, let arguments):
      return .enumCaseValue(
        enumName, caseName,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .enumTag(let base):
      return .enumTag(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .enumPayload(let base, let caseName, let field):
      return .enumPayload(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        caseName, field)
    case .tuple(let elements):
      return .tuple(
        elements.map {
          rewriteExpression($0, locals: locals, frameVar: frameVar, classLocals: classLocals)
        })
    case .record(let fields):
      return .record(
        fields.map {
          SwiftSourceRecordField(
            name: $0.name,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .update(let base, let path, let value):
      return .update(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals), path,
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .mapUpdate(let base, let key, let path, let value):
      return .mapUpdate(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(key, locals: locals, frameVar: frameVar, classLocals: classLocals), path,
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .mapAdd(let base, let key, let value):
      return .mapAdd(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(key, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .methodCall(let base, let method, let arguments):
      return .methodCall(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        method,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .closure(let parameters, let body):
      return .closure(
        parameters: parameters,
        body: rewriteExpression(
          body, locals: locals.subtracting(parameters), frameVar: frameVar))
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters,
      let body):
      return .collectionClosure(
        operation: operation,
        base: rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        initial: initial.map {
          rewriteExpression($0, locals: locals, frameVar: frameVar, classLocals: classLocals)
        },
        kind: kind, parameters: parameters,
        body: rewriteExpression(
          body, locals: locals.subtracting(parameters), frameVar: frameVar))
    case .subscriptAccess(let base, let index):
      return .subscriptAccess(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(index, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .dictionaryRead(let base, let key):
      return .dictionaryRead(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(key, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .forceUnwrap(let value):
      return .forceUnwrap(
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .collectionLiteral(let elements):
      return .collectionLiteral(
        elements.map {
          rewriteExpression($0, locals: locals, frameVar: frameVar, classLocals: classLocals)
        })
    case .dictionaryLiteral(let entries):
      return .dictionaryLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(
            key: rewriteExpression(
              $0.key, locals: locals, frameVar: frameVar, classLocals: classLocals),
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .arrayLiteral(let elements):
      return .arrayLiteral(
        elements.map {
          rewriteExpression($0, locals: locals, frameVar: frameVar, classLocals: classLocals)
        })
    case .setLiteral(let elements):
      return .setLiteral(
        elements.map {
          rewriteExpression($0, locals: locals, frameVar: frameVar, classLocals: classLocals)
        })
    case .dictionaryValueLiteral(let entries):
      return .dictionaryValueLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(
            key: rewriteExpression(
              $0.key, locals: locals, frameVar: frameVar, classLocals: classLocals),
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        })
    case .collectionCount(let base, let kind):
      return .collectionCount(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals), kind)
    case .collectionIsEmpty(let base, let kind):
      return .collectionIsEmpty(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals), kind)
    case .arrayAppend(let base, let value):
      return .arrayAppend(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayConcat(let base, let value):
      return .arrayConcat(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayInsertAt(let base, let index, let value):
      return .arrayInsertAt(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(index, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayRemoveAt(let base, let index):
      return .arrayRemoveAt(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(index, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayHead(let base):
      return .arrayHead(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayTail(let base):
      return .arrayTail(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayLast(let base):
      return .arrayLast(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayDropLast(let base):
      return .arrayDropLast(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayUpdate(let base, let index, let value):
      return .arrayUpdate(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(index, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .dictionaryUpdate(let base, let key, let value):
      return .dictionaryUpdate(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(key, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .dictionaryKeys(let base):
      return .dictionaryKeys(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .dictionaryValues(let base):
      return .dictionaryValues(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setInsert(let base, let value):
      return .setInsert(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setRemove(let base, let value):
      return .setRemove(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayContains(let base, let value):
      return .arrayContains(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setContains(let base, let value):
      return .setContains(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setConversion(let base, let kind):
      return .setConversion(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals), kind)
    case .stringLength(let base):
      return .stringLength(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .stringHasPrefix(let base, let value):
      return .stringHasPrefix(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .stringHasSuffix(let base, let value):
      return .stringHasSuffix(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .stringConcat(let base, let value):
      return .stringConcat(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setUnion(let lhs, let rhs):
      return .setUnion(
        rewriteExpression(lhs, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(rhs, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setIntersection(let lhs, let rhs):
      return .setIntersection(
        rewriteExpression(lhs, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(rhs, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setSubtracting(let lhs, let rhs):
      return .setSubtracting(
        rewriteExpression(lhs, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(rhs, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .setSubset(let lhs, let rhs):
      return .setSubset(
        rewriteExpression(lhs, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(rhs, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arraySlice(let base, let lower, let upper, let inclusive):
      return .arraySlice(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(lower, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(upper, locals: locals, frameVar: frameVar, classLocals: classLocals),
        inclusive)
    case .arrayPrefix(let base, let length):
      return .arrayPrefix(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(length, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arraySuffix(let base, let length):
      return .arraySuffix(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(length, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayDropFirst(let base, let length):
      return .arrayDropFirst(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(length, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .arrayDropLastCount(let base, let length):
      return .arrayDropLastCount(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(length, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .intRange(let lower, let upper, let inclusive, let indexName):
      return .intRange(
        lower: rewriteExpression(
          lower, locals: locals, frameVar: frameVar, classLocals: classLocals),
        upper: rewriteExpression(
          upper, locals: locals, frameVar: frameVar, classLocals: classLocals),
        inclusive: inclusive, indexName: indexName)
    case .dictionaryRemove(let base, let key):
      return .dictionaryRemove(
        rewriteExpression(base, locals: locals, frameVar: frameVar, classLocals: classLocals),
        rewriteExpression(key, locals: locals, frameVar: frameVar, classLocals: classLocals))
    case .stringValue(let value):
      return .stringValue(
        rewriteExpression(value, locals: locals, frameVar: frameVar, classLocals: classLocals))
    }
  }

  private static func rewriteStatements(
    _ statements: [SwiftSourceStatement], locals: Set<String>, frameVar: String,
    classLocals: Set<String> = []
  ) -> [SwiftSourceStatement] {
    statements.map { statement in
      switch statement {
      case .bind(let name, _, let value, let line, let column):
        return .assignPath(
          base: frameVar, path: ["v_\(name)"], operator: "=",
          value: rewriteExpression(
            value, locals: locals, frameVar: frameVar, classLocals: classLocals), line: line,
          column: column)
      case .assign(let name, let operation, let value, let line, let column):
        let rewritten = rewriteExpression(
          value, locals: locals, frameVar: frameVar, classLocals: classLocals)
        if locals.contains(name) {
          return .assignPath(
            base: frameVar, path: ["v_\(name)"], operator: operation, value: rewritten,
            line: line, column: column)
        }
        return .assign(
          name: name, operator: operation, value: rewritten, line: line, column: column)
      case .assignPath(let base, let path, let operation, let value, let line, let column):
        let rewritten = rewriteExpression(
          value, locals: locals, frameVar: frameVar, classLocals: classLocals)
        if locals.contains(base) {
          return .assignPath(
            base: frameVar, path: ["v_\(base)"] + path, operator: operation, value: rewritten,
            line: line, column: column)
        }
        return .assignPath(
          base: base, path: path, operator: operation, value: rewritten, line: line,
          column: column)
      case .methodStatement(let base, let method, let arguments, let line, let column):
        let args = arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        }
        if locals.contains(base) {
          return .fieldMethodStatement(
            base: frameVar, path: ["v_\(base)"], method: method, arguments: args, line: line,
            column: column)
        }
        return .methodStatement(
          base: base, method: method, arguments: args, line: line, column: column)
      case .fieldMethodStatement(
        let base, let path, let method, let arguments, let line,
        let column):
        let args = arguments.map {
          SwiftSourceCallArgument(
            label: $0.label,
            value: rewriteExpression(
              $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
        }
        if locals.contains(base) {
          return .fieldMethodStatement(
            base: frameVar, path: ["v_\(base)"] + path, method: method, arguments: args,
            line: line, column: column)
        }
        return .fieldMethodStatement(
          base: base, path: path, method: method, arguments: args, line: line, column: column)
      case .call(let name, let arguments, let line, let column):
        return .call(
          name,
          arguments.map {
            SwiftSourceCallArgument(
              label: $0.label,
              value: rewriteExpression(
                $0.value, locals: locals, frameVar: frameVar, classLocals: classLocals))
          }, line: line, column: column)
      case .assignSubscript(let base, let index, let operation, let value, let line, let column):
        return .assignSubscript(
          base: base,
          index: rewriteExpression(
            index, locals: locals, frameVar: frameVar, classLocals: classLocals),
          operator: operation,
          value: rewriteExpression(
            value, locals: locals, frameVar: frameVar, classLocals: classLocals), line: line,
          column: column)
      case .fieldSubscriptStatement(
        let base, let path, let index, let operation, let value,
        let line, let column):
        return .fieldSubscriptStatement(
          base: base, path: path,
          index: rewriteExpression(
            index, locals: locals, frameVar: frameVar, classLocals: classLocals),
          operator: operation,
          value: rewriteExpression(
            value, locals: locals, frameVar: frameVar, classLocals: classLocals), line: line,
          column: column)
      case .whileLoop(let condition, let body, let line, let column):
        return .whileLoop(
          condition: rewriteExpression(
            condition, locals: locals, frameVar: frameVar, classLocals: classLocals),
          body: rewriteStatements(
            body, locals: locals, frameVar: frameVar, classLocals: classLocals),
          line: line, column: column)
      case .repeatWhile(let condition, let body, let line, let column):
        return .repeatWhile(
          condition: rewriteExpression(
            condition, locals: locals, frameVar: frameVar, classLocals: classLocals),
          body: rewriteStatements(
            body, locals: locals, frameVar: frameVar, classLocals: classLocals),
          line: line, column: column)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line,
        let column):
        return .forLoop(
          variable: variable,
          lower: rewriteExpression(
            lower, locals: locals, frameVar: frameVar, classLocals: classLocals),
          upper: rewriteExpression(
            upper, locals: locals, frameVar: frameVar, classLocals: classLocals),
          inclusive: inclusive,
          body: rewriteStatements(
            body, locals: locals, frameVar: frameVar, classLocals: classLocals),
          line: line, column: column)
      case .branch(let condition, let then, let otherwise, let line, let column):
        return .branch(
          condition: rewriteExpression(
            condition, locals: locals, frameVar: frameVar, classLocals: classLocals),
          then: rewriteStatements(
            then, locals: locals, frameVar: frameVar, classLocals: classLocals),
          otherwise: rewriteStatements(
            otherwise, locals: locals, frameVar: frameVar, classLocals: classLocals),
          line: line, column: column)
      case .block(let body):
        return .block(
          rewriteStatements(
            body, locals: locals, frameVar: frameVar, classLocals: classLocals))
      default:
        return statement
      }
    }
  }

  private static func implicitAsyncLetWaits(
    _ statements: [SwiftSourceStatement], function: SwiftSourceFunction
  ) -> [SwiftSourceStatement] {
    var declared: [String] = []
    var mustAwaited: Set<String> = []
    func expr(_ value: SwiftSourceExpr) {
      switch value {
      case .awaitExpression(.variable(let name)):
        mustAwaited.insert(name)
      case .awaitExpression(let inner), .not(let inner), .negate(let inner),
        .forceUnwrap(let inner), .enumTag(let inner), .enumPayload(let inner, _, _),
        .member(let inner, _), .collectionCount(let inner, _), .collectionIsEmpty(let inner, _),
        .arrayHead(let inner), .arrayTail(let inner), .arrayLast(let inner),
        .arrayDropLast(let inner), .dictionaryKeys(let inner), .dictionaryValues(let inner),
        .setConversion(let inner, _), .stringLength(let inner), .stringValue(let inner):
        expr(inner)
      case .binary(_, let lhs, let rhs), .arrayAppend(let lhs, let rhs),
        .arrayConcat(let lhs, let rhs), .setInsert(let lhs, let rhs), .setRemove(let lhs, let rhs),
        .arrayContains(let lhs, let rhs), .setContains(let lhs, let rhs),
        .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
        .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs),
        .stringHasPrefix(let lhs, let rhs), .stringHasSuffix(let lhs, let rhs),
        .stringConcat(let lhs, let rhs), .subscriptAccess(let lhs, let rhs),
        .dictionaryRead(let lhs, let rhs), .dictionaryRemove(let lhs, let rhs),
        .arrayPrefix(let lhs, let rhs), .arraySuffix(let lhs, let rhs),
        .arrayDropFirst(let lhs, let rhs), .arrayDropLastCount(let lhs, let rhs):
        expr(lhs)
        expr(rhs)
      case .call(_, let arguments), .enumCaseValue(_, _, let arguments):
        for argument in arguments { expr(argument.value) }
      case .methodCall(let base, _, let arguments):
        expr(base)
        for argument in arguments { expr(argument.value) }
      case .choose(let condition, let then, let otherwise):
        expr(condition)
        let saved = mustAwaited
        expr(then)
        let thenAwaited = mustAwaited
        mustAwaited = saved
        expr(otherwise)
        mustAwaited = thenAwaited.intersection(mustAwaited)
      case .tuple(let elements), .arrayLiteral(let elements), .collectionLiteral(let elements),
        .setLiteral(let elements):
        for element in elements { expr(element) }
      case .record(let fields):
        for field in fields { expr(field.value) }
      case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
        for entry in entries {
          expr(entry.key)
          expr(entry.value)
        }
      case .update(let base, _, let value), .dictionaryUpdate(let base, _, let value):
        expr(base)
        expr(value)
      case .mapUpdate(let base, let key, _, let value), .mapAdd(let base, let key, let value),
        .arrayUpdate(let base, let key, let value), .arrayInsertAt(let base, let key, let value),
        .arraySlice(let base, let key, let value, _):
        expr(base)
        expr(key)
        expr(value)
      case .arrayRemoveAt(let base, let index):
        expr(base)
        expr(index)
      default:
        break
      }
    }
    @discardableResult
    func walk(_ list: [SwiftSourceStatement], isTopLevel: Bool) -> Bool {
      for statement in list {
        switch statement {
        case .asyncLet(let name, _, let value, _, _):
          expr(value)
          if isTopLevel && !name.isEmpty {
            if !declared.contains(name) { declared.append(name) }
            mustAwaited.remove(name)
          }
        case .bind(_, _, let value, _, _), .assign(_, _, let value, _, _),
          .assignPath(_, _, _, let value, _, _), .guardCondition(let value, _, _):
          expr(value)
        case .guardOptionalBind(_, let value, _, _):
          expr(value)
        case .call(_, let arguments, _, _):
          for argument in arguments { expr(argument.value) }
        case .methodStatement(_, _, let arguments, _, _),
          .fieldMethodStatement(_, _, _, let arguments, _, _):
          for argument in arguments { expr(argument.value) }
        case .returnVoid, .returnExpression, .throwStatement:
          return false
        case .branch(let condition, let then, let otherwise, _, _),
          .optionalBranch(_, let condition, let then, let otherwise, _, _),
          .caseBranch(_, let condition, let then, let otherwise, _, _):
          expr(condition)
          let saved = mustAwaited
          let thenFallsThrough = walk(then, isTopLevel: false)
          let thenAwaited = mustAwaited
          mustAwaited = saved
          let elseFallsThrough = walk(otherwise, isTopLevel: false)
          let elseAwaited = mustAwaited
          if thenFallsThrough && elseFallsThrough {
            mustAwaited = thenAwaited.intersection(elseAwaited)
          } else if thenFallsThrough {
            mustAwaited = thenAwaited
          } else if elseFallsThrough {
            mustAwaited = elseAwaited
          } else {
            mustAwaited = saved
            return false
          }
        case .block(let body):
          if !walk(body, isTopLevel: isTopLevel) { return false }
        case .whileLoop(let condition, let body, _, _),
          .repeatWhile(let condition, let body, _, _):
          expr(condition)
          let saved = mustAwaited
          _ = walk(body, isTopLevel: false)
          mustAwaited = saved
        case .forLoop(_, let lower, let upper, _, let body, _, _):
          expr(lower)
          expr(upper)
          let saved = mustAwaited
          _ = walk(body, isTopLevel: false)
          mustAwaited = saved
        case .forEachLoop(_, let collection, let body, _, _),
          .tupleForEachLoop(_, let collection, let body, _, _):
          expr(collection)
          let saved = mustAwaited
          _ = walk(body, isTopLevel: false)
          mustAwaited = saved
        case .forEachCollection(_, _, let body, _, _):
          let saved = mustAwaited
          _ = walk(body, isTopLevel: false)
          mustAwaited = saved
        case .switchStatement(let value, let cases, _, _):
          expr(value)
          let saved = mustAwaited
          var common: Set<String>? = nil
          var anyFallsThrough = false
          for item in cases {
            mustAwaited = saved
            if walk(item.body, isTopLevel: false) {
              anyFallsThrough = true
              common = common.map { $0.intersection(mustAwaited) } ?? mustAwaited
            }
          }
          let hasDefault = cases.contains { $0.patterns.isEmpty }
          if hasDefault && !anyFallsThrough {
            mustAwaited = saved
            return false
          }
          mustAwaited = hasDefault ? (common ?? saved) : saved
        default:
          break
        }
      }
      return true
    }
    guard walk(statements, isTopLevel: true) else { return [] }
    return declared.filter { !mustAwaited.contains($0) }.map { name in
      .bind(
        name: "_", declaredType: nil, value: .awaitExpression(.variable(name)),
        line: function.line, column: function.column)
    }
  }

  private static func collectLocalTypes(
    function: SwiftSourceFunction, program: SwiftSourceProgram,
    stateTypes: [String: SwiftSourceType], structMap: [String: SwiftSourceStruct],
    enumMap: [String: SwiftSourceEnum], functionsByName: [String: SwiftSourceFunction]
  ) throws -> [String: SwiftSourceType] {
    var types: [String: SwiftSourceType] = [:]
    for parameter in function.parameters { types[parameter.name] = parameter.type }
    let ownerPrefix: String? = {
      guard let separator = function.name.firstIndex(of: "_") else { return nil }
      let prefix = String(function.name[..<separator])
      return functionsByName.keys.contains(where: { $0.hasPrefix(prefix + "_") }) ? prefix : nil
    }()
    func infer(_ expression: SwiftSourceExpr, locals: [String: SwiftSourceType]) throws
      -> SwiftSourceType?
    {
      try inferType(
        expression, locals: locals, stateTypes: stateTypes, structMap: structMap,
        enumMap: enumMap, functionsByName: functionsByName, program: program)
    }
    func visit(_ statements: [SwiftSourceStatement]) throws {
      for statement in statements {
        switch statement {
        case .asyncLet(let name, let declaredType, let value, let line, let column):
          if name.isEmpty { continue }
          if let declaredType {
            types[name] = declaredType == .named("Void") ? .int : declaredType
          } else if case .call(let callee, _) = value {
            let resolved: String
            if functionsByName[callee] != nil {
              resolved = callee
            } else if let ownerPrefix, functionsByName["\(ownerPrefix)_\(callee)"] != nil {
              resolved = "\(ownerPrefix)_\(callee)"
            } else {
              throw SwiftSourceError(
                "async let calls '\(callee)', which is not an async function", line: line,
                column: column)
            }
            guard let calleeFunction = functionsByName[resolved] else {
              throw SwiftSourceError(
                "async let calls '\(callee)', which is not an async function", line: line,
                column: column)
            }
            if let returnType = calleeFunction.returnType {
              types[name] = returnType
            } else {
              throw SwiftSourceError(
                "async let '\(name)' has no declared type and '\(callee)' returns nothing",
                line: line, column: column)
            }
          } else if let inferred = try infer(value, locals: types) {
            types[name] = inferred
          } else {
            throw SwiftSourceError(
              "TLA-swift can't infer the type of async let '\(name)' in async function '\(function.name)'",
              line: line, column: column)
          }
        case .bind(let name, let declaredType, let value, let line, let column):
          if name == "_" { continue }
          if let declaredType {
            types[name] = declaredType
          } else if case .awaitExpression(.call(let callee, _)) = value,
            callee == "__task_yield" || callee == "__task_sleep"
          {
            types[name] = .int
          } else if case .awaitExpression(.variable(let reference)) = value,
            let type = types[reference]
          {
            types[name] = type
          } else if case .awaitExpression(.call(let callee, _)) = value,
            let ownerPrefix, functionsByName[callee] == nil,
            let calleeFunction = functionsByName["\(ownerPrefix)_\(callee)"]
          {
            types[name] = calleeFunction.returnType ?? .int
          } else if case .awaitExpression(.call(let callee, _)) = value,
            let calleeFunction = functionsByName[callee]
          {
            types[name] = calleeFunction.returnType ?? .int
          } else if let inferred = try infer(value, locals: types) {
            types[name] = inferred
          } else {
            throw SwiftSourceError(
              "TLA-swift can't infer the type of local '\(name)' in async function '\(function.name)'",
              line: line, column: column)
          }
        case .branch(let condition, let then, let otherwise, _, _):
          _ = try infer(condition, locals: types)
          try visit(then)
          try visit(otherwise)
        case .optionalBranch(let name, let value, let then, let otherwise, _, _):
          _ = try infer(value, locals: types)
          if let valueType = try infer(value, locals: types), case .optional(let inner) = valueType
          {
            types[name] = inner
          }
          try visit(then)
          try visit(otherwise)
        case .guardCondition(let condition, _, _):
          _ = try infer(condition, locals: types)
        case .guardOptionalBind(let name, let value, _, _):
          if let valueType = try infer(value, locals: types), case .optional(let inner) = valueType
          {
            types[name] = inner
          }
        case .whileLoop(let condition, let body, _, _):
          _ = try infer(condition, locals: types)
          try visit(body)
        case .repeatWhile(let condition, let body, _, _):
          _ = try infer(condition, locals: types)
          try visit(body)
        case .forLoop(let variable, let lower, let upper, _, let body, _, _):
          _ = try infer(lower, locals: types)
          _ = try infer(upper, locals: types)
          types[variable] = .int
          try visit(body)
        case .forEachLoop(let variable, let collection, let body, _, _):
          if let collectionType = try infer(collection, locals: types) {
            switch collectionType {
            case .array(let element), .set(let element):
              types[variable] = element
            default:
              break
            }
          }
          try visit(body)
        case .block(let body):
          try visit(body)
        case .returnExpression(let value, _, _):
          _ = try infer(value, locals: types)
        case .throwStatement(let value, _, _):
          _ = try infer(value, locals: types)
        case .assign(_, _, let value, _, _):
          _ = try infer(value, locals: types)
        case .assignPath(_, _, _, let value, _, _):
          _ = try infer(value, locals: types)
        case .methodStatement(_, _, let arguments, _, _):
          for argument in arguments { _ = try infer(argument.value, locals: types) }
        case .fieldMethodStatement(_, _, _, let arguments, _, _):
          for argument in arguments { _ = try infer(argument.value, locals: types) }
        case .call(_, let arguments, _, _):
          for argument in arguments { _ = try infer(argument.value, locals: types) }
        case .tryCatch(let tryBody, let catchBody, _, _):
          try visit(tryBody)
          try visit(catchBody)
        case .switchStatement(let value, let cases, _, _):
          _ = try infer(value, locals: types)
          for item in cases { try visit(item.body) }
        default:
          break
        }
      }
    }
    try visit(function.body)
    return types
  }

  private static func stateVariableTypes(_ program: SwiftSourceProgram) throws -> [String:
    SwiftSourceType]
  {
    var types: [String: SwiftSourceType] = [:]
    let structMap = Dictionary(uniqueKeysWithValues: program.structs.map { ($0.name, $0) })
    let enumMap = Dictionary(uniqueKeysWithValues: program.enums.map { ($0.name, $0) })
    let functions = Dictionary(uniqueKeysWithValues: program.functions.map { ($0.name, $0) })
    for variable in program.variables {
      if let declaredType = variable.declaredType {
        types[variable.name] = declaredType
      } else if let initial = variable.initial,
        let inferred = try inferType(
          initial, locals: [:], stateTypes: types, structMap: structMap, enumMap: enumMap,
          functionsByName: functions, program: program)
      {
        types[variable.name] = inferred
      }
    }
    return types
  }

  private static func memberType(
    _ baseType: SwiftSourceType, field: String, structMap: [String: SwiftSourceStruct],
    enumMap: [String: SwiftSourceEnum]
  ) -> SwiftSourceType? {
    var type = baseType
    if case .optional(let inner) = type { type = inner }
    switch type {
    case .named(let typeName):
      if let declaration = structMap[typeName] {
        if let fieldType = declaration.fields.first(where: { $0.name == field })?.type {
          return fieldType
        }
      }
      if let declaration = enumMap[typeName] {
        if field == "rawValue" { return declaration.rawType }
        if declaration.cases.contains(where: { $0 == field }) {
          return .named(typeName)
        }
      }
      return nil
    case .array(let element):
      if field == "count" || field == "isEmpty" { return field == "count" ? .int : .bool }
      if field == "first" || field == "last" { return .optional(element) }
      return nil
    case .set:
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      return nil
    case .dictionary(let key, let value):
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      if field == "keys" { return .set(key) }
      if field == "values" { return .set(value) }
      return nil
    case .string:
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      return nil
    default:
      return nil
    }
  }

  private static func inferType(
    _ expression: SwiftSourceExpr, locals: [String: SwiftSourceType],
    stateTypes: [String: SwiftSourceType], structMap: [String: SwiftSourceStruct],
    enumMap: [String: SwiftSourceEnum], functionsByName: [String: SwiftSourceFunction],
    program: SwiftSourceProgram
  ) throws -> SwiftSourceType? {
    switch expression {
    case .integer:
      return .int
    case .boolean:
      return .bool
    case .string:
      return .string
    case .nilLiteral:
      return nil
    case .modelValue:
      return nil
    case .variable(let name):
      return locals[name] ?? stateTypes[name]
    case .awaitExpression(let value):
      return try inferType(
        value, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
        functionsByName: functionsByName, program: program)
    case .not:
      return .bool
    case .negate:
      return .int
    case .binary(let operation, let lhs, let rhs):
      if ["==", "!=", "<", "<=", ">", ">=", "&&", "||"].contains(operation) { return .bool }
      if operation == "??" {
        if let left = try inferType(
          lhs, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
          functionsByName: functionsByName, program: program),
          case .optional(let inner) = left
        {
          return inner
        }
        return try inferType(
          rhs, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
          functionsByName: functionsByName, program: program)
      }
      return .int
    case .choose(_, let then, let otherwise):
      return try inferType(
        then, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
        functionsByName: functionsByName, program: program)
        ?? inferType(
          otherwise, locals: locals, stateTypes: stateTypes, structMap: structMap,
          enumMap: enumMap, functionsByName: functionsByName, program: program)
    case .call(let name, _):
      if let function = functionsByName[name] { return function.returnType }
      if program.structs.contains(where: { $0.name == name })
        || program.classes.contains(where: { $0.name == name })
      {
        return .named(name)
      }
      if enumMap["Set"] != nil { return nil }
      return nil
    case .methodCall(let base, let method, _):
      let baseType = try inferType(
        base, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
        functionsByName: functionsByName, program: program)
      if let baseType,
        let result = memberType(
          baseType, field: method, structMap: structMap, enumMap: enumMap)
      {
        return result
      }
      if case .named(let className)? = baseType,
        let declaration = program.classes.first(where: { $0.name == className }),
        let candidate = declaration.methods.first(where: { $0.name == method })
      {
        return candidate.returnType
      }
      return nil
    case .member(let base, let field):
      guard
        let baseType = try inferType(
          base, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
          functionsByName: functionsByName, program: program)
      else { return nil }
      return memberType(baseType, field: field, structMap: structMap, enumMap: enumMap)
    case .enumCase(let enumName, let caseName):
      if let enumName { return .named(enumName) }
      if let match = enumMap.first(where: { $0.value.cases.contains(caseName) }) {
        return .named(match.key)
      }
      return nil
    case .enumCaseValue(let enumName, _, _):
      if let enumName { return .named(enumName) }
      return nil
    case .forceUnwrap(let value):
      if let type = try inferType(
        value, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
        functionsByName: functionsByName, program: program),
        case .optional(let inner) = type
      {
        return inner
      }
      return nil
    case .arrayLiteral(let elements), .collectionLiteral(let elements):
      if let first = elements.first,
        let type = try inferType(
          first, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
          functionsByName: functionsByName, program: program)
      {
        return .array(type)
      }
      return nil
    case .setLiteral(let elements):
      if let first = elements.first,
        let type = try inferType(
          first, locals: locals, stateTypes: stateTypes, structMap: structMap, enumMap: enumMap,
          functionsByName: functionsByName, program: program)
      {
        return .set(type)
      }
      return nil
    default:
      return nil
    }
  }

  static func defaultValue(
    for type: SwiftSourceType, program: SwiftSourceProgram
  ) -> SwiftSourceExpr {
    switch type {
    case .int, .uint: return .integer(0)
    case .bool: return .boolean(false)
    case .string: return .string("")
    case .optional: return .nilLiteral
    case .array: return .arrayLiteral([])
    case .set: return .setLiteral([])
    case .dictionary: return .dictionaryValueLiteral([])
    case .tuple(let elements):
      return .tuple(elements.map { defaultValue(for: $0, program: program) })
    case .named(let name):
      if name == "Void" { return .integer(0) }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        return .record(
          declaration.fields.map {
            SwiftSourceRecordField(
              name: $0.name, value: defaultValue(for: $0.type, program: program))
          })
      }
      if let declaration = program.enums.first(where: { $0.name == name }),
        let first = declaration.cases.first
      {
        if declaration.associated[first] == nil {
          return .enumCase(name, first)
        }
        return .enumCaseValue(name, first, [])
      }
      return .modelValue("Null")
    default:
      return .modelValue("Null")
    }
  }
}
