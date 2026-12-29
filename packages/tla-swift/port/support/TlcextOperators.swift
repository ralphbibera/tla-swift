/// tla-ts src/tlc/tlcext-operators.ts

private func checkFingerprint(_ value: Value) throws {
  if let error = try getFingerprintError(value) { throw error }
}

func createActionRecord(_ action: String?) throws -> FunctionValue {
  try createTlcRecord([
    (TlaString.get("name"), .string(TlaString.get(action ?? "UnnamedAction"))),
    (
      TlaString.get("location"),
      .object(
        try createTlcRecord([
          (TlaString.get("beginLine"), .number(0)),
          (TlaString.get("beginColumn"), .number(0)),
          (TlaString.get("endLine"), .number(0)),
          (TlaString.get("endColumn"), .number(0)),
          (TlaString.get("module"), .string(TlaString.get("--TLA+ BUILTINS--"))),
        ]))
    ),
  ])
}

func createTlcRecord(_ fields: [(TlaString, Value)]) throws -> FunctionValue {
  try setFunctionClass(createWrittenFunction(fields.map { (.string($0.0), $0.1) }), .record)
}

/// Object.entries(record)
private func getFields(_ record: OrderedMap<String, Value>) -> [(TlaString, Value)] {
  record.entries.map { (TlaString.get($0.key), $0.value) }
}

private func toStateRecord(_ record: OrderedMap<String, Value>) -> StateRecord {
  let fields = getFields(record)
  return StateRecord(names: fields.map { $0.0 }, values: fields.map { $0.1 })
}

private func createCounterExampleRecord(
  _ runtime: CheckerRuntime, _ action: ValueArray, _ states: ValueArray, _ isConsole: Bool = true
) throws -> FunctionValue {
  // TLC's CounterExample interns its field names as the class loads, which orders them as strings.
  for item in ["state", "action", "console"] { _ = rankString(TlaString.get(item)) }
  var fields: [(TlaString, Value)] = [
    (TlaString.get("action"), .object(try createSet(action))),
    (TlaString.get("state"), .object(try createSet(states))),
  ]
  if !isConsole { fields.append((TlaString.get("console"), .boolean(false))) }
  let counterExample = try createTlcRecord(fields)
  runtime.counterExamples.set(counterExample, true)
  return counterExample
}

struct CounterExampleLoop {
  let start: Int
  let action: Value
}

func createCounterExample(
  _ runtime: CheckerRuntime, _ stateRecords: [OrderedMap<String, Value>], _ actions: [Value],
  _ loop: CounterExampleLoop?, _ isConsole: Bool = true
) throws -> FunctionValue {
  let states = try stateRecords.enumerated().map { index, state -> Value in
    .object(
      createTuple(
        ValueArray([.number(index + 1), .object(try createTlcRecord(getFields(state)))])))
  }
  var steps = states.dropFirst().enumerated().map { index, state -> Value in
    .object(createTuple(ValueArray([states[index], actions[index], state])))
  }
  if let loop {
    steps.append(
      .object(createTuple(ValueArray([states[states.count - 1], loop.action, states[loop.start]]))))
  }
  return try createCounterExampleRecord(runtime, ValueArray(steps), ValueArray(states), isConsole)
}

private func getRegister(_ runtime: CheckerRuntime, _ key: Value) throws -> Value? {
  if case .number(let key) = key { return runtime.registers.get(key) }
  if case .string(let key) = key, key.text.utf16.starts(with: namedRegisterPrefix.utf16) {
    return try getNamedRegisters(runtime).get(key.text)
  }
  return nil
}

private func createBeforeCheckerError(_ key: Value) throws -> TlaModuleError {
  TlaModuleError(
    "TLCSet can't set \(prettyPrint(try formatValue(key))) before model checking starts.")
}

func setTlcValue(_ runtime: CheckerRuntime, _ key: Value, _ value: Value, _ state: State?) throws {
  // TLC splits Next, evaluates constant definitions and builds the liveness tableau before its checker exists.
  if case .number(let register) = key, register >= 0 {
    // Deviation from TLC: TLCGetSet#TLCSet throws a NullPointerException on a numbered register before any checker exists.
    if isBeforeChecker(state) { throw try createBeforeCheckerError(key) }
    if let setEveryWorkerRegister = runtime.setEveryWorkerRegister {
      try setEveryWorkerRegister(key, value)
    } else {
      runtime.registers.set(register, value)
    }
    return
  }
  if case .string(let string) = key {
    let text = string.text
    // Deviation from TLC: TLCGetSet#TLCSet drops the exit, the pause and a named register's write before any checker exists, so each fails here as a numbered register's does.
    if text == "exit" {
      if value !== .boolean(true) { return }
      if isBeforeChecker(state) { throw try createBeforeCheckerError(key) }
      runtime.isStopped = true
      return
    }
    if text == "pause" {
      guard value === .boolean(true), let pause = runtime.pause else { return }
      if isBeforeChecker(state) { throw try createBeforeCheckerError(key) }
      runtime.printPrompt("Press enter to resume model checking.", nil)
      try pause()
      return
    }
    if runtime.version != .v174 {
      if text.utf16.starts(with: namedRegisterPrefix.utf16) {
        if isBeforeChecker(state) { throw try createBeforeCheckerError(key) }
        if let setEveryWorkerRegister = runtime.setEveryWorkerRegister {
          try setEveryWorkerRegister(key, value)
        } else {
          runtime.namedRegisters.set(text, value)
        }
        return
      }
      if text.utf16.starts(with: "-D".utf16) {
        runtime.properties.set(
          String(decoding: text.utf16.dropFirst(2), as: UTF16.self), try formatValue(value))
        return
      }
    }
  }
  throw TlaModuleError(
    "The first argument of TLCSet should be a nonnegative integer, but instead it is:\n\(prettyPrint(try formatValue(key)))"
  )
}

private func describeTlcextNode(_ expression: Expression) -> String {
  switch expression.kind {
  case .number: expression.text ?? getNumberText(expression.value)
  case .decimal: expression.text!
  default: describeRange(expression)
  }
}

private func getMentionedLevel(
  _ expression: Expression, _ environment: Environment, _ visited: OrderedSet<ObjectIdentifier>
) -> Int {
  if expression.kind == .prime || expression.kind == .unchanged { return actionLevel }
  let name =
    expression.kind == .identifier
    ? expression.name : expression.kind == .apply ? expression.operatorName : nil
  let globalName = isLocallyResolved(expression) ? nil : name
  if let globalName, environment.variableIndex.has(globalName) { return variableLevel }
  var levels = getChildren(expression).map { getMentionedLevel($0, environment, visited) }
  let definition = globalName.flatMap { getDefinition($0, environment) }
  if let definition, !visited.has(ObjectIdentifier(definition)) {
    visited.add(ObjectIdentifier(definition))
    levels.append(getMentionedLevel(definition.body, environment, visited))
  }
  return max(constantLevel, levels.max() ?? constantLevel)
}

private typealias CachedValues = WeakMap<Expression, OrderedMap<String, Value>>

func createTlcExtOperators(_ runtime: CheckerRuntime) -> [Builtin] {
  [
    createAssertErrorOperator(runtime),
    // Deviation from TLC: TLCExt#tlcGetOrDefault lacks TLCGet's minLevel = 1, so TLC evaluates a constant definition that calls it as it starts and keeps the default.
    defineStateOperator("TLCGetOrDefault", 2) { args, _ in
      try getRegister(runtime, getValue(args, 0, "TLCGetOrDefault"))
        ?? getValue(args, 1, "TLCGetOrDefault")
    },
    createTraceOperator(runtime),
    defineStateOperator("CounterExample", 0) { _, _ in
      try runtime.counterExample
        ?? .object(createCounterExampleRecord(runtime, ValueArray(), ValueArray()))
    },
    createToTraceOperator(runtime),
    defineOperator("TLCModelValue", 1) { args in
      let name = try getValue(args, 0, "TLCModelValue")
      guard case .string(let text) = name else {
        throw TlaModuleError(
          "The argument of ModelValue should be a string, but instead it is:\n\(prettyPrint(try formatValue(name)))"
        )
      }
      return .object(try createModelValue(text.text))
    },
    createDeferOperator(runtime),
    defineOperator("TLCNoOp", 1) { args in try getValue(args, 0, "TLCNoOp") },
    createPickSuccessorOperator(runtime),
    createCacheOperator(runtime),
    defineOperator("TLCFP", 1) { args in
      let value = try getValue(args, 0, "TLCFP")
      try normalizeDeeply(value)
      try checkFingerprint(value)
      return .number(Int(Int32(truncatingIfNeeded: try getTlcFingerprint(ValueArray([value])))))
    },
    createEvalDefinitionOperator(),
  ]
}

private func createAssertErrorOperator(_ runtime: CheckerRuntime) -> Builtin {
  let builtin = defineLazyOperator("AssertError", 2) { args, _ in
    let message = try getOperator(args, 0, "AssertError").expression as? Expression
    if let message, message.kind != .string {
      throw TlaEvaluationError(
        "In computing AssertError, a non-string expression (\(describeTlcextNode(message))) was used as the err of an AssertError(err, exp)."
      )
    }
    let fingerprint = setTrace.callStack?.fingerprint
    do {
      _ = try getThunk(args, 1, "AssertError")()
    } catch {
      // TLC's TLCExt#assertError catches no FingerprintException, so the rerun that builds the call stack ends here.
      guard let error = error as? TlaEvaluationError,
        setTrace.callStack?.fingerprint === fingerprint
      else { throw error }
      let text = Value.string(
        TlaString.get(formatNestedMessage(try error.message, runtime.isTool)))
      return .boolean(text === (try getThunk(args, 0, "AssertError")()))
    }
    return .boolean(false)
  }
  builtin.isStateLevel = false
  return builtin
}

private func createTraceOperator(_ runtime: CheckerRuntime) -> Builtin {
  defineStateOperator("Trace", 0) { _, context in
    let variables = context?.environment.variables ?? []
    let state = context?.state ?? .unassignedState(variables.count)
    guard let context, state.length >= variables.count, isComplete(state) else {
      let unassigned = getUnassignedVariables(state, variables)
      throw TlaEvaluationError(
        "In evaluating TLCExt!Trace, the state is not completely specified yet (variable\(unassigned.count > 1 ? "s" : "") \(unassigned.joined(separator: ", ")) undefined)."
      )
    }
    if context.state == nil {
      return .object(createTuple(ValueArray([.object(try createRecord([]))])))
    }
    let steps = try runtime.getBehavior(state).map { step -> Value in
      let fields = getFields(try runtime.toRecord(step))
      let action = try runtime.getSimulationValue?("action", step)
      guard let action else { return .object(try createTlcRecord(fields)) }
      return .object(try createTlcRecord([(TlaString.get("_action"), action)] + fields))
    }
    return .object(createTuple(ValueArray(steps)))
  }
}

private func createToTraceOperator(_ runtime: CheckerRuntime) -> Builtin {
  defineOperator("ToTrace", 1) { args in
    let counterExample = try getValue(args, 0, "ToTrace")
    guard case .object(let object) = counterExample, runtime.counterExamples.has(object) else {
      throw TlaModuleError(
        "The argument of ToTrace should be a CounterExample, but instead it is:\n\(prettyPrint(try formatValue(counterExample)))"
      )
    }
    let states = try toFiniteSet(
      applyFunction(counterExample, .string(TlaString.get("state")))
    ).elements.items.map { pair in try getSequenceElements(pair) ?? ValueArray() }
    let sorted = try ArraySort.sort(states) { left, right in
      guard case .number(let first) = left[0], case .number(let second) = right[0] else { return 0 }
      return first - second
    }
    return .object(createTuple(ValueArray(sorted.map { $0[1] })))
  }
}

private func createDeferOperator(_ runtime: CheckerRuntime) -> Builtin {
  let builtin = defineLazyOperator("TLCDefer", 1) { args, context in
    let expression = try getOperator(args, 0, "TLCDefer").expression as? Expression
    if let context, let expression {
      runtime.deferred = { next in
        var deferred = context
        deferred.next = next
        _ = try evaluate(expression, deferred)
      }
    }
    return .boolean(true)
  }
  builtin.isStateLevel = false
  return builtin
}

/// text.trimEnd()
private func trimEnd(_ text: String) -> String {
  var units = Array(text.utf16)
  while let last = units.last, isJavaScriptSpace(last) { units.removeLast() }
  return String(decoding: units, as: UTF16.self)
}

private func isJavaScriptSpace(_ unit: UInt16) -> Bool {
  switch unit {
  case 0x09...0x0d, 0x20, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000,
    0xfeff:
    true
  default: false
  }
}

private func createPickSuccessorOperator(_ runtime: CheckerRuntime) -> Builtin {
  let builtin = defineLazyOperator("PickSuccessor", 1) { args, context in
    let next = context?.next ?? .unassignedState(context?.environment.variables.count ?? 0)
    // A simulation remembers no states, so TLC evaluates the guard before it looks at the successor.
    if runtime.getSimulationValue == nil {
      // Deviation from TLC: TLCExt#pickSuccessor fingerprints a partial successor and fails, where TLCExt.tla promises TRUE.
      if !isComplete(next) { return .boolean(true) }
      if try context?.next != nil && runtime.isSeen(next) { return .boolean(true) }
    }
    let `guard` = try getOperator(args, 0, "PickSuccessor")
    let condition = try `guard`.call(ValueArray())
    guard case .boolean(let isPicked) = condition else {
      let expression = `guard`.expression as? Expression
      throw TlaEvaluationError(
        "In evaluating TLCExt!PickSuccessor, a non-boolean expression (\(getKindString(condition))) was used as the condition of an IF.\n\(expression.map(describeTlcextNode) ?? "")"
      )
    }
    guard !isPicked, context?.next != nil, isComplete(next), let state = context?.state,
      isComplete(state)
    else { return .boolean(true) }
    return .boolean(try askToExtend(runtime, state, next))
  }
  builtin.isActionLevel = true
  return builtin
}

/// The questions PickSuccessor asks.
private func askToExtend(_ runtime: CheckerRuntime, _ state: State, _ next: State) throws -> Bool {
  let action = try runtime.getSuccessorAction(state, next)
  let printOverride = { (text: String) in
    runtime.printPrompt(text, MessageCode.moduleOverrideStdout)
  }
  let name = action?.name ?? "undefined"
  let location = action?.location.range.map(formatRange) ?? "undefined"
  while true {
    printOverride(
      "Extend behavior of length \(try runtime.getLevel(state)) with a \"\(name)\" step [<Action \(location)>]? (Yes/no/explored/states/diff):"
    )
    // Deviation from TLC: at the end of standard input, TLC's Scanner leaks a NoSuchElementException.
    guard let answer = try runtime.readLine?() else { throw TlaEndOfInputError() }
    let first = answer.utf16.first.map { UnicodeScalar($0).map(Character.init) ?? " " }
    if answer.utf16.allSatisfy({ $0 <= 0x20 }) || first == "y" || first == "Y" { return true }
    if first == "s" {
      let from = trimEnd(try formatState(toStateRecord(runtime.toRecord(state))))
      let to = trimEnd(try formatState(toStateRecord(runtime.toRecord(next))))
      printOverride("\(from)\n~>\n\(to)")
    } else if first == "d" {
      printOverride(
        try formatState(
          toStateRecord(runtime.toRecord(next)), toStateRecord(runtime.toRecord(state))))
    } else if first == "e" {
      if let markExplored = runtime.markExplored {
        try markExplored(next)
        return true
      }
      if runtime.getSimulationValue == nil {
        throw TlaUnsupportedError(
          "tla-swift can't mark a state explored while it searches depth first.")
      }
      printOverride(
        "Marking a state explored is unsupported by the current TLC mode. Is TLC running in simulation mode?"
      )
    } else if first == "n" {
      return false
    }
  }
}

private func createCacheOperator(_ runtime: CheckerRuntime) -> Builtin {
  let globalCaches = CachedValues()
  let stateCaches = WeakMap<State, CachedValues>()
  func getStateCaches(_ state: State) -> CachedValues {
    let caches = stateCaches.get(state) ?? CachedValues()
    stateCaches.set(state, caches)
    return caches
  }
  // Deviation from TLC: TLCExt#tlcEval2 casts the tool object of its first argument to a HashMap, but TLC keeps the value of a numeral or string there, so TLCCache("a", c) fails with a ClassCastException.
  let builtin = defineLazyOperator("TLCCache", 2) { args, context in
    let expression = try getOperator(args, 0, "TLCCache")
    let source = expression.expression as? Expression
    let level = source.flatMap { source in
      context.map { getMentionedLevel(source, $0.environment, OrderedSet([])) }
    }
    // TLC's tlcEval2 leaves an action-level expression to the TLA+ definition, which never evaluates the closure.
    if level == actionLevel { return try expression.call(ValueArray()) }
    let closureValue = try getThunk(args, 1, "TLCCache")()
    // TLC's tlcEval2 hashes the closure, and Value#hashCode fingerprints it, which sorts every set it holds in place.
    try checkFingerprint(closureValue)
    let closure = try getValueKey(closureValue)
    guard let source, let context else { return try expression.call(ValueArray()) }
    let isStateLevel = level == variableLevel
    // TLC's model checker keeps no cache in a state, so its TLA+ definition evaluates it again.
    if isStateLevel && context.state != nil && runtime.getSimulationValue == nil {
      _ = try expression.call(ValueArray())
      return try expression.call(ValueArray())
    }
    let state = isStateLevel ? context.state : nil
    let caches = state.map(getStateCaches) ?? globalCaches
    let cache = caches.get(source) ?? OrderedMap<String, Value>()
    caches.set(source, cache)
    if let cached = cache.get(closure) { return cached }
    let value = try expression.call(ValueArray())
    if !isStateLevel {
      try normalizeDeeply(value)
      try checkFingerprint(value)
    }
    cache.set(closure, value)
    return value
  }
  builtin.isStateLevel = false
  return builtin
}

private func createEvalDefinitionOperator() -> Builtin {
  // Deviation from TLC: TLCExt#tlcDefByName lacks a minLevel, so TLC evaluates a constant definition with it as it starts, running the argument before a null getSpecProcessor() fails.
  defineLazyOperator("TLCEvalDefinition", 1) { args, context in
    let nameValue = try getThunk(args, 0, "TLCEvalDefinition")()
    guard case .string(let string) = nameValue else {
      throw TlaModuleError(
        "The argument of TLCEvalDefinition should be a string, but instead it is:\n\(prettyPrint(try formatValue(nameValue)))"
      )
    }
    let name = string.text
    let key = context.map { getRootKey(name, $0.environment) } ?? name
    let definition = context.flatMap { getDefinition(key, $0.environment) }
    let builtin = definition == nil ? context?.environment.builtins.get(key) : nil
    if let builtin, builtin.arity == 0 { return try builtin.evaluate(ValueArray(), context) }
    guard let definition, let context else {
      throw TlaModuleError(
        "The argument of TLCEvalDefinition should be a name of a definition reachable from the root module, but instead it is:\n\(prettyPrint(try formatValue(nameValue)))"
      )
    }
    if definition.kind == .operatorDef && !definition.params.isEmpty {
      let parameters = definition.params.map { param in
        param.arity == 0
          ? param.name
          : "\(param.name)(\(Array(repeating: "_", count: param.arity).joined(separator: ",")))"
      }
      // TLC's message template puts another "a" before the expected kind.
      throw TlaModuleError(
        "The argument of TLCEvalDefinition should be a a zero-arity definition, but instead it is:\n\(name)(\(parameters.joined(separator: ", ")))"
      )
    }
    if definition.kind == .operatorDef { return try evaluate(definition.body, context) }
    let identifier = Expression(kind: .identifier, location: definition.location)
    identifier.name = key
    return try evaluate(identifier, context)
  }
}

func createTraceStateOperator(_ runtime: CheckerRuntime) -> Builtin {
  defineLazyOperator("_TLCState", 1) { _, context in
    guard let state = context?.state, isComplete(state) else {
      return .object(try createRecord([]))
    }
    return .object(try createTlcRecord(getFields(runtime.toRecord(state))))
  }
}

/// String(value)
private func getText(_ value: Value) -> String {
  switch value {
  case .boolean(let value): String(value)
  case .number(let value): String(value)
  case .string(let value): value.text
  case .object: "[object Object]"
  }
}

func createPossibleOperators(
  _ print: @escaping (_ text: String) throws -> Void, _ runtime: CheckerRuntime
) -> [Builtin] {
  let printCounts = {
    try print(
      prettyPrintT(
        formatValue(.object(getPossibleCounts(runtime)), true), runtime.hasUserFile))
  }
  return [
    defineStateOperator("_Track", 2) { args, _ in
      let name = getText(try getValue(args, 1, "_Track"))
      let count = runtime.possibleCounts.get(name) ?? 0
      let isPossible = try getValue(args, 0, "_Track") === .boolean(true)
      runtime.possibleCounts.set(name, isPossible ? count + 1 : count)
      return .boolean(true)
    },
    defineStateOperator("_Counts", 0) { _, _ in .object(try getPossibleCounts(runtime)) },
    defineStateOperator("_CheckName", 1) { args, _ in
      let name = getText(try getValue(args, 0, "_CheckName"))
      if (getPossibleTotals(runtime).get(name) ?? 0) != 0 { return .boolean(true) }
      try printCounts()
      return .boolean(false)
    },
    defineStateOperator("_PrintCounts", 0) { _, _ in
      try printCounts()
      return .boolean(true)
    },
  ]
}
