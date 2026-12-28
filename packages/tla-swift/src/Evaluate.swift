import Foundation

extension Expression {
  var booleanErrorMessageDescription: String {
    switch operation {
    case .numeral, .decimal: return text
    default: return location.description
    }
  }
}

/// Evaluates expressions the way TLC's `Tool` does.
final class Evaluator {
  var session: CheckSession
  // An evaluator is confined to one thread; fast path and general path never run concurrently.
  @exclusivity(unchecked) private var stackStart: UInt?

  init(session: CheckSession? = nil) {
    self.session = session ?? CheckSession.current
  }

  private func hasStackRoom() -> Bool {
    if stackStart == nil { stackStart = LargeStackThread.startAddress }
    guard let start = stackStart else { return true }
    var marker = 0
    let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
    guard address <= start else { return true }
    return start - address <= LargeStackThread.stackSize - LargeStackThread.margin
  }
  var coverage: Coverage?

  /// The expressions around the first error, from the outermost, while tracing.
  // An evaluator is confined to one thread; fast path and general path never run concurrently.
  @exclusivity(unchecked) private(set) var trace: [Location] = []
  @exclusivity(unchecked) private var isTraceFrozen = false
  @exclusivity(unchecked) private var ignoredTrace: [Location] = []
  var reportedTrace: [Location] { trace.filter { !ignoredTrace.contains($0) } }
  @exclusivity(unchecked) var isTracing = false {
    didSet {
      trace = []
      ignoredTrace = []
      isTraceFrozen = false
    }
  }
  // An evaluator is confined to one thread; fast path and general path never run concurrently.
  @exclusivity(unchecked) private var depth = 0
  var traceLevel: Int?
  var tracePrefix: [State]?
  var traceVariables: [Symbol]?
  var module: Module?

  func lookup(_ symbol: Symbol, _ context: Context?, stopsAtBranch: Bool = false) -> Binding? {
    if let found = context?.lookup(
      symbol, stopsAtBranch: stopsAtBranch && symbol.kind == .variable)
    {
      return found
    }
    if let replacement = symbol.replacement { return replacement }
    return symbol.kind == .definition ? .symbol(symbol) : nil
  }

  private func lookup(
    _ symbol: Symbol, _ context: Context?, _ state: State?, stopsAtBranch: Bool = false
  ) -> Binding? {
    if let found = lookup(symbol, context, stopsAtBranch: stopsAtBranch) { return found }
    return symbol.kind == .variable ? state?[symbol].map { .value($0) } : nil
  }

  func bind(_ argument: Expression, _ context: Context?, isCachable: Bool = true) -> Binding {
    guard let target = operatorArgumentTarget(argument) else {
      return .lazy(LazyValue(argument, context, isCachable: isCachable))
    }
    let symbol = target.symbol
    guard let definition = wrappedOperatorDefinition(symbol, target.wrappers) else {
      return lookup(symbol, context) ?? .symbol(symbol)
    }
    let wrappedSymbol = Symbol(symbol.name, .definition, arity: symbol.arity, at: symbol.location)
    wrappedSymbol.definition = definition
    return .symbol(wrappedSymbol)
  }

  private func wrappedOperatorDefinition(
    _ symbol: Symbol, _ wrappers: [Expression]
  ) -> OperatorDefinition? {
    guard !wrappers.isEmpty, let original = symbol.definition else { return nil }
    var body = original.body
    for wrapper in wrappers.reversed() {
      switch wrapper.operation {
      case .substitution:
        let wrapped = Expression(.substitution, [body], at: wrapper.location)
        wrapped.substitutions = wrapper.substitutions
        body = wrapped
      case .letIn:
        let wrapped = Expression(.letIn, [body], at: wrapper.location)
        wrapped.definedSymbols = wrapper.definedSymbols
        body = wrapped
      default:
        break
      }
    }
    return OperatorDefinition(
      name: original.name, parameters: original.parameters, body: body,
      location: original.location, module: original.module, isLocal: original.isLocal)
  }

  private func operatorArgumentTarget(_ expression: Expression) -> (
    symbol: Symbol, wrappers: [Expression]
  )? {
    var wrappers: [Expression] = []
    var current = expression
    while current.operation == .substitution || current.operation == .letIn
      || current.operation == .label, let first = current.arguments.first
    {
      wrappers.append(current)
      current = first
    }
    guard current.operation == .operatorArgument, let symbol = current.symbol else { return nil }
    return (symbol, wrappers)
  }

  func bindParameters(
    _ definition: OperatorDefinition, _ arguments: [Expression], _ context: Context?
  ) -> Context? {
    var result = context
    for (parameter, argument) in zip(definition.parameters, arguments) {
      result = Context(parameter, bind(argument, context), result)
    }
    return result
  }

  func bindSubstitutions(
    _ expression: Expression, _ context: Context?, isCachable: Bool = true
  ) -> Context? {
    var result = context
    for substitution in expression.substitutions {
      result = Context(
        substitution.symbol, bind(substitution.expression, context, isCachable: isCachable), result)
    }
    return result
  }

  func bindDefinitions(_ expression: Expression, _ context: Context?) -> Context? {
    var result = context
    for symbol in expression.definedSymbols where symbol.arity == 0 {
      guard let definition = symbol.definition, !definition.isRecursive else { continue }
      result = Context(symbol, .lazy(LazyValue(definition.body, result)), result)
    }
    return result
  }

  func collectVariables(
    _ expression: Expression, _ context: Context?, into result: inout [Symbol]
  ) {
    func add(_ symbol: Symbol) {
      if !result.contains(where: { $0 === symbol }) { result.append(symbol) }
    }
    func visit(_ expression: Expression, _ context: Context?) {
      switch expression.operation {
      case .label:
        return visit(expression.arguments[0], context)
      case .letIn:
        return visit(expression.arguments[0], bindDefinitions(expression, context))
      case .substitution:
        return visit(
          expression.arguments[0], bindSubstitutions(expression, context, isCachable: false))
      default:
        break
      }
      if let symbol = expression.symbol {
        switch lookup(symbol, context) {
        case .lazy(let lazy):
          visit(lazy.expression, lazy.context)
        case .symbol(let found):
          if let definition = found.definition {
            if !definition.isRecursive {
              visit(
                definition.body,
                bindParameters(definition, expression.arguments, context))
            }
          } else if found.kind == .variable {
            add(found)
          }
        case nil:
          if symbol.kind == .variable { add(symbol) }
        default:
          break
        }
      }
      for argument in expression.arguments { visit(argument, context) }
      for bound in expression.bounds {
        if let domain = bound.domain { visit(domain, context) }
      }
      if let other = expression.other { visit(other, context) }
      for update in expression.updates {
        for path in update.path { visit(path, context) }
        visit(update.value, context)
      }
    }
    visit(expression, context)
  }

  /// The variable an expression stands for, directly or through definitions.
  func findVariable(
    _ expression: Expression, _ context: Context?, stopsAtBranch: Bool = false
  ) -> Symbol? {
    switch expression.operation {
    case .substitution:
      return findVariable(
        expression.arguments[0], bindSubstitutions(expression, context, isCachable: false),
        stopsAtBranch: stopsAtBranch)
    case .letIn:
      return findVariable(
        expression.arguments[0], bindDefinitions(expression, context),
        stopsAtBranch: stopsAtBranch)
    case .label:
      return findVariable(expression.arguments[0], context, stopsAtBranch: stopsAtBranch)
    case .apply:
      guard let symbol = expression.symbol else { return nil }
      switch lookup(symbol, context, stopsAtBranch: stopsAtBranch) {
      case .lazy(let lazy):
        return findVariable(lazy.expression, lazy.context, stopsAtBranch: stopsAtBranch)
      case .symbol(let found):
        if found.kind == .variable { return found }
        guard let definition = found.definition, !definition.isRecursive else { return nil }
        return findVariable(
          definition.body, bindParameters(definition, expression.arguments, context),
          stopsAtBranch: stopsAtBranch)
      case .value: return nil
      case nil: return symbol.kind == .variable ? symbol : nil
      }
    default: return nil
    }
  }

  func findPrimedVariable(
    _ expression: Expression, _ context: Context?, stopsAtBranch: Bool
  ) -> Symbol? {
    switch expression.operation {
    case .prime:
      return findVariable(expression.arguments[0], context, stopsAtBranch: stopsAtBranch)
    case .substitution:
      return findPrimedVariable(
        expression.arguments[0], bindSubstitutions(expression, context, isCachable: false),
        stopsAtBranch: stopsAtBranch)
    case .letIn:
      return findPrimedVariable(
        expression.arguments[0], bindDefinitions(expression, context),
        stopsAtBranch: stopsAtBranch)
    case .label:
      return findPrimedVariable(expression.arguments[0], context, stopsAtBranch: stopsAtBranch)
    case .apply:
      guard let symbol = expression.symbol, symbol.arity == 0 else { return nil }
      switch lookup(symbol, context, stopsAtBranch: stopsAtBranch) {
      case .lazy(let lazy):
        return findPrimedVariable(lazy.expression, lazy.context, stopsAtBranch: stopsAtBranch)
      case .symbol(let found):
        if found.kind == .variable { return found }
        guard let definition = found.definition, !definition.isRecursive else { return nil }
        return findPrimedVariable(definition.body, context, stopsAtBranch: stopsAtBranch)
      default: return nil
      }
    default: return nil
    }
  }

  /// Evaluates an independent check so an error trace starts at that check instead of the
  /// next-state evaluation that yielded its successor.
  func withOwnTrace<Result>(_ body: () throws -> Result) rethrows -> Result {
    let saved = trace
    trace = []
    do {
      let result = try body()
      trace = saved
      return result
    } catch {
      throw error
    }
  }

  /// Runs `body` one level deeper, recording `location` for the error trace.
  func dropLastTrace(_ location: Location) {
    if trace.last == location { trace.removeLast() }
  }

  func removeTrace(_ location: Location) {
    ignoredTrace.append(location)
    trace.removeAll { $0 == location }
  }

  func dropTrace(_ location: Location) {
    ignoredTrace.append(location)
    trace.removeAll { $0 == location }
  }

  func nest<Result>(_ location: Location, _ body: () throws -> Result) throws -> Result {
    depth += 1
    defer { depth -= 1 }
    guard hasStackRoom() else { throw StackOverflow() }
    guard isTracing else { return try body() }
    if !isTraceFrozen { trace.append(location) }
    do {
      let result = try body()
      if !isTraceFrozen { trace.removeLast() }
      return result
    } catch {
      isTraceFrozen = true
      throw error
    }
  }

  // An evaluator is confined to one thread; fast path and general path never run concurrently.
  @exclusivity(unchecked) private let fastFrame = FastFrame()
  @exclusivity(unchecked) private var isVerifyingFastPath = false

  private func fastProgram(for expression: Expression) -> FastProgram? {
    switch expression.fast {
    case .program(let program):
      return program
    case .unsupported:
      return nil
    case .unchecked:
      if let program = FastCompiler.compile(expression) {
        expression.fast = .program(program)
        return program
      }
      expression.fast = .unsupported
      FastDiagnostics.record(
        "eval-compile \(expression.operation) at \(expression.location)")
      return nil
    }
  }

  private func evaluateGeneral(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let previousState = session.evalState
    session.evalState = state
    defer { session.evalState = previousState }
    return try nest(expression.location) {
      try evaluateNode(expression, context, state, next, control)
    }
  }

  func evaluate(
    _ expression: Expression, _ context: Context? = nil, _ state: State? = nil,
    _ next: State? = nil, _ control: Control = []
  ) throws -> Value {
    if let coverage { coverage.count(expression) }
    if let value = expression.value { return value }
    if context == nil, coverage == nil, !isTracing, !isVerifyingFastPath,
      let program = fastProgram(for: expression)
    {
      if session.verifyFastPath {
        isVerifyingFastPath = true
        let expected: Value
        do {
          expected = try evaluateGeneral(expression, context, state, next, control)
        } catch {
          isVerifyingFastPath = false
          throw error
        }
        isVerifyingFastPath = false
        fastFrame.state = state
        fastFrame.next = next
        fastFrame.control = control
        if let actual = try? program.evaluate(fastFrame) {
          guard actual.printed == expected.printed,
            actual.kindDescription == expected.kindDescription
          else {
            throw EvaluationError(
              "Fast path differs at \(expression.location): fast \(actual.printed) vs general \(expected.printed)")
          }
        }
        return expected
      }
      fastFrame.state = state
      fastFrame.next = next
      fastFrame.control = control
      do {
        return try program.evaluate(fastFrame)
      } catch {
        FastDiagnostics.record(
          "eval-runtime \(expression.operation) at \(expression.location): \(error)")
      }
    }
    return try evaluateGeneral(expression, context, state, next, control)
  }

  func evaluateBoolean(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control = [], or error: (Value) -> EvaluationError
  ) throws -> Bool {
    let value = try evaluate(expression, context, state, next, control)
    guard case .bool(let isTrue) = value else { throw error(value) }
    return isTrue
  }

  private func apply(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    guard let symbol = expression.symbol else {
      throw EvaluationError("Attempted to evaluate an expression that cannot be evaluated.\n\(expression.location)")
    }
    if symbol.name == "Trace", expression.arguments.isEmpty {
      let pending = CheckSession.current.traceView?.pending
      return try evaluateTrace(includePending: pending == nil || state === pending)
    }
    let stopsAtBranch = control.contains(.enabled) && control.contains(.primed)
    switch lookup(symbol, context, state, stopsAtBranch: stopsAtBranch) {
    case .value(let value):
      guard case .operation(let operation) = value else { return value }
      return try operation.apply(
        builtinArguments(expression, context, state, next, control), control: control)
    case .lazy(let lazy):
      return try lazy.evaluate(self, state, next, control)
    case .symbol(let found):
      guard let definition = found.definition else {
        if found.kind == .variable, let value = state?[found] { return value }
        break
      }
      if definition.module == "TLCExt" && definition.name == "AssertError" {
        return try evaluateAssertError(expression, context, state, next, control)
      }
      if definition.module == "TLCExt" && definition.name == "TLCCache" {
        return try evaluateTlcCache(expression, context, state, next, control)
      }
      if definition.module == "TLCExt" && definition.name == "PickSuccessor" {
        if state == nil || next == nil || !next!.isComplete { return .bool(true) }
        if CheckSession.current.isSeenState?(next!) == true { return .bool(true) }
        if let argument = expression.arguments.first {
          let value = try evaluate(argument, context, state, next, control)
          guard case .bool(let condition) = value else {
            let inner = EvaluationError(
              "In evaluating TLCExt!PickSuccessor, a non-boolean expression (\(value.kindDescription)) was used as the condition of an IF.\n\(argument.location.description)")
            throw overriddenError("public static synchronized tlc2.value.impl.Value tlc2.module.TLCExt.pickSuccessor(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)", inner)
          }
          if condition { return .bool(true) }
        }
        let session = CheckSession.current
        let action = session.currentAction
        let actionName = action?.name ?? action?.definition?.name ?? "UnnamedAction"
        let location = action?.expression.location.description ?? "unknown location"
        let prompt =
          "Extend behavior of length \(session.level) with a \"\(actionName)\" step [<Action \(location)>]? (Yes/no/explored/states/diff):"
        while true {
          session.reporter.report(Code.moduleOverrideStdout, .none, [prompt])
          guard let answer = readLine() else {
            throw EvaluationError(
              Code.general,
              ["PickSuccessor reached the end of standard input without an answer whether to extend the behavior."],
              isFromModule: false, isCodedEvaluator: true)
          }
          let trimmed = answer.trimmingCharacters(in: .whitespaces)
          if trimmed.isEmpty || trimmed.lowercased().hasPrefix("y") { return .bool(true) }
          if trimmed.lowercased().hasPrefix("n") { return .bool(false) }
        }
      }
      if definition.module == "TLCExt" && definition.name == "TLCEvalDefinition" {
        return try evaluateTlcDefinition(expression, context, state, next, control)
      }
      if definition.module == "TLCExt" && definition.name == "TLCDefer" {
        return try evaluateTlcDefer(expression, context, state, next, control)
      }
      if definition.module == "TLC" && definition.name == "TLCEval" {
        return try evaluateTlcEval(expression, context, state, next, control)
      }
      if let builtin = definition.builtin {
        return try builtin(builtinArguments(expression, context, state, next, control))
      }
      let bound = bindParameters(definition, expression.arguments, context)
      let value = try evaluate(definition.body, bound, state, next, control)
      if found.isMemoizableConstant, !definition.isRecursive {
        do {
          try value.normalizeDeeply()
        } catch {
          return value
        }
        found.replacement = .value(value)
      }
      return value
    case nil: break
    }
    if control.contains(.primed), !control.contains(.enabled), symbol.kind == .variable {
      throw EvaluationError(
        Code.stateNotCompletelySpecifiedLive, [symbol.name, expression.location.description])
    }
    throw EvaluationError(
      Code.configUndefinedOrNoOperator, [symbol.name, expression.location.description])
  }

  private func builtinArguments(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> BuiltinArguments {
    let arguments = expression.arguments
    switch arguments.count {
    case 0:
      return BuiltinArguments()
    case 1:
      return BuiltinArguments(
        try evaluateArgument(arguments[0], context, state, next, control))
    case 2:
      let first = try evaluateArgument(arguments[0], context, state, next, control)
      let second = try evaluateArgument(arguments[1], context, state, next, control)
      return BuiltinArguments(first, second)
    case 3:
      let first = try evaluateArgument(arguments[0], context, state, next, control)
      let second = try evaluateArgument(arguments[1], context, state, next, control)
      let third = try evaluateArgument(arguments[2], context, state, next, control)
      return BuiltinArguments(first, second, third)
    default:
      var values: [Value] = []
      values.reserveCapacity(arguments.count)
      for argument in arguments {
        values.append(try evaluateArgument(argument, context, state, next, control))
      }
      return BuiltinArguments(values)
    }
  }


  private func evaluateTrace(includePending: Bool = true) throws -> Value {
    let session = self.session
    if let provider = session.simulationTraceProvider { return provider() }
    if let prefix = tracePrefix, let variables = traceVariables {
      let values = prefix.map { item in
        Value.record(
          RecordValue(
            names: variables.map { InternedString.get($0.name) },
            values: variables.map { item[$0] ?? .model(ModelValue("null")) },
            isNormalized: false))
      }
      return .tuple(TupleValue(values))
    }
    func record(_ fields: [(String, Value)]) -> Value {
      .record(
        RecordValue(
          names: fields.map { InternedString.get($0.0) }, values: fields.map(\.1),
          isNormalized: false))
    }
    if session.evalState == nil {
      if session.traceView == nil {
        return .tuple(TupleValue([record([])]))
      }
      let missing = session.variableNames
      let noun = missing.count > 1 ? "variables" : "variable"
      let message =
        "In evaluating TLCExt!Trace, the state is not completely specified yet (\(noun) \(missing.joined(separator: ", ")) undefined)."
      let inner = EvaluationError(Code.general, [message])
      let method =
        "public static tlc2.value.impl.TupleValue tlc2.module.TLCExt.getTrace(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel) throws java.io.IOException"
      throw overriddenError(method, inner)
    }
    if let trace = session.traceView?.fields(includePending: includePending), !trace.isEmpty {
      return .tuple(TupleValue(trace.map(record)))
    }
    if let state = session.evalState {
      var fields: [(String, Value)] = []
      var missing: [String] = []
      for (index, name) in session.variableNames.enumerated() {
        if index < state.values.count, let value = state.values[index] {
          fields.append((name, value))
        } else {
          missing.append(name)
        }
      }
      if missing.isEmpty {
        return .tuple(TupleValue([record(fields)]))
      }
      let noun = missing.count > 1 ? "variables" : "variable"
      let message =
        "In evaluating TLCExt!Trace, the state is not completely specified yet (\(noun) \(missing.joined(separator: ", ")) undefined)."
      let inner = EvaluationError(Code.general, [message])
      let method =
        "public static tlc2.value.impl.TupleValue tlc2.module.TLCExt.getTrace(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel) throws java.io.IOException"
      throw overriddenError(method, inner)
    }
    return .emptyTuple
  }

  private func rawErrorMessage(_ error: EvaluationError) -> String {
    if EvaluationError.reporter.isToolMode { return error.message }
    if let parameters = error.parameters {
      return EvaluationError.reporter.format(error.code, parameters)
    }
    return error.message
  }


  private func overriddenError(_ method: String, _ error: EvaluationError) -> EvaluationError {
    EvaluationError(Code.moduleValueJavaMethodOverride, [method, error.message])
  }

  private func tlcExtMethod(_ name: String) -> String {
    "public static tlc2.value.impl.Value tlc2.module.TLCExt.\(name)(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
  }

  private func evaluateTlcDefer(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    if let argument = expression.arguments.first {
      let evaluator = self
      let capturedState = state
      _ = next
      session.pendingDeferred = { chosen in
        _ = try evaluator.evaluate(argument, context, capturedState, chosen, control)
      }
    }
    return .bool(true)
  }

  private func evaluateTlcCache(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let method = tlcExtMethod("tlcEval2")
    do {
      guard expression.arguments.count == 2 else {
        throw EvaluationError("Argument mismatch in operator application.\n\(expression.location)")
      }
      let source = expression.arguments[0]
      if source.level == .action {
        return try evaluate(source, context, state, next, control)
      }
      let closure = try evaluate(expression.arguments[1], context, state, next, control)
      if source.level == .state, state != nil, !CheckSession.current.isSimulation {
        _ = try evaluate(source, context, state, next, control)
        return try evaluate(source, context, state, next, control)
      }
      let closureFingerprint = try FP64.valueFingerprint(closure)
      let key = expression.location.description + "\u{1F}" + String(closureFingerprint)
      if let cached = session.tlcCache[key] { return cached }
      let value = try evaluate(source, context, state, next, control)
      _ = try FP64.valueFingerprint(value)
      session.tlcCache[key] = value
      return value
    } catch let error as EvaluationError where error.code != Code.moduleValueJavaMethodOverride {
      throw overriddenError(method, error)
    }
  }

  private func evaluateTlcDefinition(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let method = tlcExtMethod("tlcDefByName")
    guard expression.arguments.count == 1 else {
      throw EvaluationError("Argument mismatch in operator application.\n\(expression.location)")
    }
    let argument = try evaluate(expression.arguments[0], context, state, next, control)
    guard case .string(let name) = argument else {
      let inner = EvaluationError(
        Code.moduleOneArgumentError,
        ["TLCEvalDefinition", "string", argument.printed])
      throw overriddenError(method, inner)
    }
    let symbol = module?.symbols.first { $0.name == name.text }
    guard let symbol, let definition = symbol.definition else {
      let inner = EvaluationError(
        Code.moduleOneArgumentError,
        [
          "TLCEvalDefinition", "name of a definition reachable from the root module",
          argument.printed,
        ])
      throw overriddenError(method, inner)
    }
    if !definition.parameters.isEmpty {
      let parameters = definition.parameters.map { parameter -> String in
        parameter.arity == 0
          ? parameter.name
          : "\(parameter.name)(\(Array(repeating: "_", count: parameter.arity).joined(separator: ",")))"
      }
      let shown = "\(name.text)(\(parameters.joined(separator: ", ")))"
      let inner = EvaluationError(
        Code.moduleOneArgumentError,
        ["TLCEvalDefinition", "a zero-arity definition", shown])
      throw overriddenError(method, inner)
    }
    do {
      let value = try evaluate(definition.body, context, state, next, control)
      if definition.builtin != nil {
        throw EvaluationError(
          "Attempted to compare overridden value \(name.text) with non-overridden value:\n\(value.printed)")
      }
      return value
    } catch let error as EvaluationError {
      dropLastTrace(expression.location)
      if error.code == Code.general && error.parameters == nil { throw error }
      throw overriddenError(method, error)
    }
  }


  private func evaluateTlcEval(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let method =
      "public static tlc2.value.impl.Value tlc2.module.TLCEval.tlcEval(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
    do {
      guard expression.arguments.count == 1 else {
        throw EvaluationError("Argument mismatch in operator application.\n\(expression.location)")
      }
      let argument = expression.arguments[0]
      let cacheKey = "TLCEval:" + expression.location.description
      func readsRuntime(_ expression: Expression) -> Bool {
        if let name = expression.symbol?.name, name == "TLCGet" || name == "Trace" {
          return true
        }
        if expression.arguments.contains(where: readsRuntime) { return true }
        if expression.bounds.contains(where: { $0.domain.map(readsRuntime) ?? false }) {
          return true
        }
        if let other = expression.other, readsRuntime(other) { return true }
        if expression.updates.contains(where: { update in
          update.path.contains(where: readsRuntime) || readsRuntime(update.value)
        }) { return true }
        return false
      }
      let isCached = context == nil && argument.level == .constant && !readsRuntime(argument)
      if isCached, let cached = CheckSession.current.tlcCache[cacheKey] { return cached }
      guard var value = try Optional(
        evaluate(argument, context, state, next, control))
      else { throw EvaluationError("Argument mismatch in operator application.\n\(expression.location)") }
      switch value {
      case .interval, .filtered, .union, .intersection, .difference, .bigUnion:
        value = .set(try value.convertToCachedSet())
      case .lambda(let lambda):
        value = .function(try lambda.convert())
      case .functionSet, .recordSet, .tupleSet, .powerset:
        value = .set(try value.convertToCachedSet())
      default:
        try value.normalizeDeeply()
      }
      if isCached { CheckSession.current.tlcCache[cacheKey] = value }
      return value
    } catch let error as EvaluationError where error.code != Code.moduleValueJavaMethodOverride {
      throw EvaluationError(Code.moduleValueJavaMethodOverride, [method, error.message])
    } catch let error as EvaluationError {
      throw error
    } catch {
      throw EvaluationError(Code.moduleValueJavaMethodOverride, [method, "\(error)"])
    }
  }

  private func evaluateAssertError(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    guard expression.arguments.count == 2 else {
      throw EvaluationError("Argument mismatch in operator application.\n\(expression.location)")
    }
    let messageExpression = expression.arguments[0]
    let described: String
    switch messageExpression.operation {
    case .numeral: described = messageExpression.text
    case .string: described = messageExpression.location.description
    default: described = messageExpression.location.description
    }
    if messageExpression.operation != .string {
      let inner =
        "In computing AssertError, a non-string expression (\(described)) was used as the err of an AssertError(err, exp)."
      throw EvaluationError(
        Code.moduleValueJavaMethodOverride,
        [
          "public static synchronized tlc2.value.impl.Value tlc2.module.TLCExt.assertError(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)",
          inner,
        ])
    }
    let expected = try evaluate(messageExpression, context, state, next, control)
    guard case .string(let message) = expected else {
      throw EvaluationError(
        "In computing AssertError, a non-string expression was used as the err of an AssertError(err, exp).")
    }
    do {
      var value = try evaluate(expression.arguments[1], context, state, next, control)
      switch value {
      case .interval, .filtered, .union, .intersection, .difference, .bigUnion:
        value = .set(try value.convertToCachedSet())
      case .lambda(let lambda):
        value = .function(try lambda.convert())
      case .functionSet, .recordSet, .tupleSet, .powerset:
        value = .set(try value.convertToCachedSet())
      default:
        try value.normalizeDeeply()
      }
    } catch let error as EvaluationError {
      return .bool(rawErrorMessage(error) == message.text)
    } catch {
      return .bool(false)
    }
    return .bool(false)  }

  private func evaluateArgument(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    guard let target = operatorArgumentTarget(expression) else {
      do {
        return try evaluate(expression, context, state, next, control)
      } catch let error as EvaluationError where error.bypassesOverrideWrap {
        dropTrace(expression.location)
        throw error
      }
    }
    let symbol = target.symbol
    if let definition = wrappedOperatorDefinition(symbol, target.wrappers) {
      return .operation(
        OperatorValue(
          definition: definition,
          closure: Closure(self, definition.body, context, state, next, control)))
    }
    switch lookup(symbol, context) {
    case .value(let value): return value
    case .symbol(let found):
      guard let definition = found.definition else { break }
      return .operation(
        OperatorValue(
          definition: definition, closure: Closure(self, definition.body, context, state, next, control)))
    default: break
    }
    if control.contains(.primed) {
      throw EvaluationError(
        Code.stateNotCompletelySpecifiedLive, [symbol.name, expression.location.description])
    }
    throw EvaluationError(
      Code.configUndefinedOrNoOperator, [symbol.name, expression.location.description])
  }

  /// Visits each assignment of the bounds in TLC's order until `body` returns false.
  @discardableResult
  func forEachContext(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control, _ body: (Context?) throws -> Bool,
    domains supplied: [Value]? = nil
  ) throws -> Bool {
    var domains: [Value] = []
    var elementLists: [[Value]?] = []
    domains.reserveCapacity(expression.bounds.count)
    elementLists.reserveCapacity(expression.bounds.count)
    for (index, bound) in expression.bounds.enumerated() {
      let domain: Value
      if let supplied {
        domain = supplied[index]
      } else {
        domain = try evaluate(bound.domain!, context, state, next, control)
        guard domain.isEnumerable else {
          throw EvaluationError(
            domain.nonEnumerableMessage(describedAt: describeNode(bound.domain!)))
        }
      }
      domains.append(domain)
      if case .interval(let interval) = domain {
        _ = try interval.size()
        elementLists.append(nil)
      } else if StreamedElements.isLazyBound(domain) {
        elementLists.append(nil)
      } else {
        elementLists.append(try StreamedElements.collectBounded(domain))
      }
    }
    func bind(_ bound: Bound, _ element: Value, _ context: Context?, _ patternLocation: String)
      throws -> Context?
    {
      if bound.isTuple {
        guard let tuple = try element.toTuple(), tuple.elements.count == bound.symbols.count else {
          throw EvaluationError(Code.argumentMismatch, [patternLocation])
        }
        var extended = context
        for (symbol, item) in zip(bound.symbols, tuple.elements) {
          extended = Context(symbol, .value(item), extended)
        }
        return extended
      }
      if bound.symbols.count == 1 {
        return Context(bound.symbols[0], .value(element), context)
      }
      return context
    }
    func visit(_ index: Int, _ context: Context?) throws -> Bool {
      guard index >= 0 else { return try body(context) }
      let bound = expression.bounds[index]
      let domain = domains[index]
      let patternLocation = bound.names.first?.location.description ?? Location.unknown.description
      func visitElements(_ elements: [Value]) throws -> Bool {
        if bound.isTuple {
          for element in elements {
            let extended = try bind(bound, element, context, patternLocation)
            if try !visit(index - 1, extended) { return false }
          }
          return true
        }
        func visitSymbol(_ position: Int, _ context: Context?) throws -> Bool {
          guard position >= 0 else { return try visit(index - 1, context) }
          let symbol = bound.symbols[position]
          for element in elements {
            if try !visitSymbol(position - 1, Context(symbol, .value(element), context)) {
              return false
            }
          }
          return true
        }
        return try visitSymbol(bound.symbols.count - 1, context)
      }
      if let list = elementLists[index] { return try visitElements(list) }
      if case .interval(let interval) = domain {
        guard interval.low <= interval.high else { return true }
        let numbers = interval.low...interval.high
        if bound.isTuple {
          for number in numbers {
            let extended = try bind(bound, .integer(number), context, patternLocation)
            if try !visit(index - 1, extended) { return false }
          }
          return true
        }
        func visitSymbol(_ position: Int, _ context: Context?) throws -> Bool {
          guard position >= 0 else { return try visit(index - 1, context) }
          let symbol = bound.symbols[position]
          for number in numbers {
            if try !visitSymbol(position - 1, Context(symbol, .value(.integer(number)), context)) {
              return false
            }
          }
          return true
        }
        return try visitSymbol(bound.symbols.count - 1, context)
      }
      let stopped = try StreamedElements.someElement(domain, bounded: true) { element in
        if bound.isTuple {
          let extended = try bind(bound, element, context, patternLocation)
          return try !visit(index - 1, extended)
        }
        if bound.symbols.count == 1 {
          return try !visit(index - 1, Context(bound.symbols[0], .value(element), context))
        }
        var extended = context
        for symbol in bound.symbols { extended = Context(symbol, .value(element), extended) }
        return try !visit(index - 1, extended)
      }
      return !stopped
    }
    return try visit(expression.bounds.count - 1, context)
  }

  private func referencesAnySymbol(_ expression: Expression, _ symbols: Set<Symbol>) -> Bool {
    if let symbol = expression.symbol, symbols.contains(symbol) { return true }
    if expression.operation == .letIn {
      for defined in expression.definedSymbols {
        if let definition = defined.definition,
          referencesAnySymbol(definition.body, symbols)
        {
          return true
        }
      }
    }
    if expression.arguments.contains(where: { referencesAnySymbol($0, symbols) }) { return true }
    if expression.bounds.contains(where: {
      $0.domain.map { referencesAnySymbol($0, symbols) } ?? false
    }) { return true }
    if let other = expression.other, referencesAnySymbol(other, symbols) { return true }
    if expression.updates.contains(where: {
      $0.path.contains { referencesAnySymbol($0, symbols) } || referencesAnySymbol($0.value, symbols)
    }) { return true }
    return expression.substitutions.contains { referencesAnySymbol($0.expression, symbols) }
  }

  private func callsRuntimeModule(_ expression: Expression, _ visited: inout Set<Symbol>) -> Bool {
    if let symbol = expression.symbol, let definition = symbol.definition {
      if definition.module == "TLC" || definition.module == "TLCExt" { return true }
      if !visited.contains(symbol) {
        visited.insert(symbol)
        if callsRuntimeModule(definition.body, &visited) { return true }
      }
    }
    if expression.arguments.contains(where: { callsRuntimeModule($0, &visited) }) { return true }
    if expression.bounds.contains(where: {
      $0.domain.map { callsRuntimeModule($0, &visited) } ?? false
    }) { return true }
    if let other = expression.other, callsRuntimeModule(other, &visited) { return true }
    if expression.updates.contains(where: {
      $0.path.contains { callsRuntimeModule($0, &visited) }
        || callsRuntimeModule($0.value, &visited)
    }) { return true }
    return expression.substitutions.contains { callsRuntimeModule($0.expression, &visited) }
  }

  private func shouldAnalyzeBound(_ domain: Value) -> Bool {
    switch domain {
    case .set(let set): return set.elements.count > 64
    case .interval(let interval):
      guard interval.low <= interval.high else { return false }
      return Int64(interval.high) - Int64(interval.low) + 1 > 64
    case .powerset(let set):
      return ((try? set.base.size()) ?? Int.max) > 6
    case .functionSet, .recordSet, .tupleSet, .filtered, .union, .intersection,
      .difference, .bigUnion:
      return (try? domain.isFinite()) == true
    default: return false
    }
  }

  private func canEagerlyConvert(_ domains: [Value]) -> Bool {
    var total = 1
    for domain in domains {
      guard let size = try? domain.size(), size <= 2000 / max(total, 1) else { return false }
      total *= size
    }
    return true
  }

  private func evaluateNode(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let arguments = expression.arguments
    let location = expression.location
    func value(_ index: Int) throws -> Value {
      try evaluate(arguments[index], context, state, next, control)
    }
    func boolean(_ index: Int, _ error: (Value) -> EvaluationError) throws -> Bool {
      try evaluateBoolean(arguments[index], context, state, next, control, or: error)
    }
    func expectedBoolean(_ value: Value) -> EvaluationError {
      EvaluationError(Code.expectedValue, ["boolean", arguments[0].booleanErrorMessageDescription])
    }
    func operand(_ form: String, _ name: String) -> (Value) -> EvaluationError {
      {
        EvaluationError(
          "Attempted to evaluate an expression of form \(form) when \(name) was\n\($0.kindDescription).\n\(location)"
        )
      }
    }
    func isUnchanged(_ index: Int) throws -> Bool {
      try evaluate(arguments[index], context, state, nil, control).isEqual(
        to: evaluate(arguments[index], context, next, nil, control.priming))
    }

    switch expression.operation {
    case .apply: return try apply(expression, context, state, next, control)
    case .label: return try value(0)
    case .letIn:
      return try evaluate(
        arguments[0], bindDefinitions(expression, context), state, next, control)
    case .substitution:
      return try evaluate(
        arguments[0], bindSubstitutions(expression, context), state, next, control)
    case .at:
      guard let binding = context?.lookup(.exceptBase) else { break }
      switch binding {
      case .value(let base): return base
      case .lazy(let lazy): return try lazy.evaluate(self, state, next, control)
      case .symbol(let symbol):
        guard symbol.kind == .variable, let value = state?[symbol] else { break }
        return value
      }
    case .operatorArgument:
      return try evaluateArgument(expression, context, state, next, control)
    case .numeral, .decimal, .string:
      guard let constant = expression.value else { break }
      return constant

    case .boundedChoose:
      let bound = expression.bounds[0]
      let domain = try evaluate(bound.domain!, context, state, next, control)
      guard domain.isEnumerable else {
        throw EvaluationError(
          "Attempted to compute the value of an expression of\nform CHOOSE x \\in S: P, but S was not enumerable.\n\(location)"
        )
      }
      let predicate = arguments[0]
      let boundSymbols = Set(bound.symbols)
      do {
        if case .interval = domain {} else {
          try domain.normalizeDeeply()
        }
      } catch let error as EvaluationError {
        throw error.fingerprinted([location, bound.domain!.location])
      }
      var chosen: Value?
      func choose(_ element: Value) throws -> Bool {
        var extended = context
        if bound.isTuple {
          guard let tuple = try element.toTuple(), tuple.elements.count == bound.symbols.count
          else {
            throw EvaluationError(
              "Attempted to compute the value of an expression of form\nCHOOSE <<x1, ... , xN>> \\in S: P, but S was not a set\nof N-tuples.\n\(location)"
            )
          }
          for (symbol, item) in zip(bound.symbols, tuple.elements) {
            extended = Context(symbol, .value(item), extended)
          }
        } else {
          extended = Context(bound.symbols[0], .value(element), extended)
        }
        let description = expression.booleanErrorMessageDescription
        if try evaluateBoolean(predicate, extended, state, next, control, or: { _ in
          EvaluationError(Code.expectedValue, ["boolean", description])
        }) {
          chosen = element
          return true
        }
        return false
      }
      if shouldAnalyzeBound(domain), !referencesAnySymbol(predicate, boundSymbols) {
        let description = expression.booleanErrorMessageDescription
        let isSatisfied = try evaluateBoolean(predicate, context, state, next, control) { _ in
          EvaluationError(Code.expectedValue, ["boolean", description])
        }
        guard isSatisfied else {
          throw EvaluationError(
            "Attempted to compute the value of an expression of form\nCHOOSE x \\in S: P, but no element of S satisfied P.\n\(location)"
          )
        }
        _ = try StreamedElements.someElement(domain, bounded: true) { element in
          chosen = element
          return true
        }
      } else {
        _ = try StreamedElements.someElement(domain, bounded: true, choose)
      }
      if let chosen { return chosen }
      throw EvaluationError(
        "Attempted to compute the value of an expression of form\nCHOOSE x \\in S: P, but no element of S satisfied P.\n\(location)"
      )
    case .boundedExists, .boundedForall:
      let isExists = expression.operation == .boundedExists
      let boundSymbols = Set(expression.bounds.flatMap { $0.symbols })
      var runtimeVisited = Set<Symbol>()
      var evaluatedDomains: [Value] = []
      evaluatedDomains.reserveCapacity(expression.bounds.count)
      for bound in expression.bounds {
        let domain = try evaluate(bound.domain!, context, state, next, control)
        guard domain.isEnumerable else {
          throw EvaluationError(
            domain.nonEnumerableMessage(describedAt: describeNode(bound.domain!)))
        }
        evaluatedDomains.append(domain)
      }
      if !referencesAnySymbol(arguments[0], boundSymbols),
        !callsRuntimeModule(arguments[0], &runtimeVisited)
      {
        var hasEmpty = false
        var hasLargeInterval = false
        for domain in evaluatedDomains {
          if case .interval(let interval) = domain {
            _ = try interval.size()
            if interval.low > interval.high { hasEmpty = true }
            if interval.low <= interval.high,
              Int64(interval.high) - Int64(interval.low) + 1 > 64
            {
              hasLargeInterval = true
            }
          } else if try domain.isEmptySet() {
            hasEmpty = true
          }
        }
        if hasLargeInterval {
          if hasEmpty { return .bool(!isExists) }
          let isTrue = try evaluateBoolean(arguments[0], context, state, next, control) { _ in
            EvaluationError(Code.expectedValue, ["boolean", expression.booleanErrorMessageDescription])
          }
          return .bool(isTrue)
        }
      }
      let description = expression.booleanErrorMessageDescription
      let isExhausted = try forEachContext(
        expression, context, state, next, control,
        { try evaluateBoolean(arguments[0], $0, state, next, control) { _ in
          EvaluationError(Code.expectedValue, ["boolean", description])
        } != isExists }, domains: evaluatedDomains)
      return .bool(isExhausted != isExists)
    case .caseOf:
      for index in stride(from: 0, to: arguments.count, by: 2) {
        let isChosen = try boolean(index) {
          EvaluationError(
            "A non-boolean expression (\($0.kindDescription)) was used as a condition of a CASE. \(describeNode(arguments[index]))"
          )
        }
        if isChosen { return try value(index + 1) }
      }
      guard let other = expression.other else {
        throw EvaluationError("Attempted to evaluate a CASE with no conditions true.\n\(location)")
      }
      return try evaluate(other, context, state, next, control)
    case .product:
      let set = TupleSet(try arguments.indices.map(value))
      set.source = expression.location
      return .tupleSet(set)
    case .conjunctionList, .disjunctionList:
      let isConjunction = expression.operation == .conjunctionList
      for index in arguments.indices {
        let isTrue = try boolean(index) {
          EvaluationError(
            "A non-boolean expression (\($0.kindDescription)) was used as a formula in a \(isConjunction ? "conjunction" : "disjunction").\n\(describeNode(arguments[index]))"
          )
        }
        if isTrue != isConjunction { return .bool(isTrue) }
      }
      return .bool(isConjunction)
    case .except:
      do {
        var result = try value(0)
        func hasAt(_ expression: Expression, _ visited: Set<ObjectIdentifier>) -> Bool {
          var visited = visited
          guard visited.insert(ObjectIdentifier(expression)).inserted else { return false }
          if expression.operation == .at { return true }
          if expression.arguments.contains(where: { hasAt($0, visited) }) { return true }
          if expression.updates.contains(where: {
            $0.path.contains(where: { hasAt($0, visited) }) || hasAt($0.value, visited)
          }) { return true }
          if expression.bounds.contains(where: {
            $0.domain.map { hasAt($0, visited) } ?? false
          }) { return true }
          if let other = expression.other, hasAt(other, visited) { return true }
          for symbol in expression.definedSymbols {
            if let body = symbol.definition?.body, hasAt(body, visited) { return true }
          }
          for substitution in expression.substitutions {
            if hasAt(substitution.expression, visited) { return true }
          }
          return false
        }
        func hasActionAt(_ expression: Expression) -> Bool {
          if expression.operation == .at || expression.operation == .prime
            || expression.operation == .unchanged
          {
            return true
          }
          if expression.arguments.contains(where: hasActionAt) { return true }
          if expression.updates.contains(where: { hasActionAt($0.value) }) { return true }
          for symbol in expression.definedSymbols {
            if let body = symbol.definition?.body, hasActionAt(body) { return true }
          }
          return false
        }
        func exceptAtExpression(_ position: Int) -> Expression {
          var base: Expression
          if position == 0 {
            base = arguments[0]
          } else {
            let partial = Expression(.except, [arguments[0]], at: expression.location)
            partial.updates = Array(expression.updates.prefix(position))
            base = partial
          }
          for step in expression.updates[position].path {
            base = Expression(.functionApply, [base, step], at: expression.location)
          }
          return base
        }
        for (position, update) in expression.updates.enumerated() {
          let path = try update.path.map { try evaluate($0, context, state, next, control) }
          var base: Value? = result
          for key in path { base = try base?.select(key) }
          guard let base else {
            EvaluationError.reporter.warn(
              Code.exceptAppliedToUnknownField, [arguments[0].location.description])
            continue
          }
          let binding: Binding =
            hasAt(update.value, []) && hasActionAt(update.value)
            ? .lazy(LazyValue(exceptAtExpression(position), context, isCachable: false))
            : .value(base)
          let replacement = try evaluate(
            update.value, Context(.exceptBase, binding, context), state, next, control)
          result = try result.updating(Update(path: path[...], value: replacement))
        }
        return result
      } catch let error as EvaluationError where error.isFingerprint {
        throw error.fingerprinted([arguments[0].location])
      }
    case .functionApply:
      let targetControl =
        arguments[0].operation == .record ? control : control.union(.keepsLazy)
      let function = try nest(arguments[0].location) {
        try evaluate(arguments[0], context, state, next, targetControl)
      }
      guard function.isFunctionLike else {
        throw EvaluationError(
          "A non-function (\(function.kindDescription)) was applied as a function.\n\(location)")
      }
      do {
        return try function.apply(try value(1), control: control)
      } catch var error as EvaluationError {
        if control.contains(.keepsLazy)
          && error.message.contains("which is not in its domain."),
          !error.message.contains("\nwhich is not in its domain.")
        {
          let trimmed = error.message.trimmingCharacters(in: .newlines)
          throw EvaluationError(
            trimmed + "\n" + arguments[0].location.description)
        }
        if error.isFingerprint {
          if error.message.hasPrefix("Attempted to access index"),
            arguments[0].level > .constant
          {
            var copy = error
            copy.isFingerprint = false
            copy.fingerprintSources = []
            throw copy
          }
          if arguments[1].operation == .numeral
            || arguments[1].symbol?.kind != .parameter
          {
            throw error.fingerprinted([arguments[0].location])
          }
          error.isFingerprint = false
        }
        throw error
      }
    case .function, .recursiveFunction:
      let domains: [Value]
      if control.contains(.keepsLazy) {
        session.deferredSetBounds += 1
        defer { session.deferredSetBounds -= 1 }
        domains = try expression.bounds.map {
          try evaluate($0.domain!, context, state, next, control)
        }
      } else {
        domains = try expression.bounds.map {
          try evaluate($0.domain!, context, state, next, control)
        }
      }
      let lambda = LambdaFunction(
        bounds: expression.bounds, domains: domains,
        closure: Closure(self, arguments[0], context, state, next, control),
        location: expression.operation == .recursiveFunction ? nil : expression.location)
      if expression.operation == .recursiveFunction {
        lambda.makeRecursive(expression.symbol!)
        return .lambda(lambda)
      }
      if !control.contains(.keepsLazy), domains.allSatisfy(\.isReducible),
        canEagerlyConvert(domains)
      {
        return .function(try lambda.convertFingerprinted())
      }
      if !control.contains(.keepsLazy), expression.operation != .recursiveFunction,
        expression.bounds.count == 1, !expression.bounds[0].isTuple,
        expression.bounds[0].symbols.count == 1, let domain = domains.first
      {
        let isAnalyzed: Bool
        switch domain {
        case .set(let set): isAnalyzed = set.elements.count > 64
        case .interval(let interval):
          isAnalyzed =
            interval.low <= interval.high
            && Int64(interval.high) - Int64(interval.low) + 1 > 64
        default: isAnalyzed = false
        }
        if isAnalyzed {
          var first: Value?
          try domain.forEachElement { element in
            first = element
            return false
          }
          if let first {
            do {
              _ = try lambda.apply(first, control: control)
            } catch var error as EvaluationError {
              error.isFingerprint = false
              error.fingerprintSources = []
              throw error
            }
          }
        }
      }
      if !control.contains(.keepsLazy), expression.operation != .recursiveFunction,
        domains.allSatisfy(\.isReducible), expression.bounds.count == 1,
        !expression.bounds[0].isTuple,
        expression.bounds[0].symbols.count == 1, let domain = domains.first, domain.isEnumerable,
        shouldAnalyzeBound(domain)
      {
        var first: Value?
        try domain.forEachElement { element in
          first = element
          return false
        }
        if let first {
          do {
            _ = try lambda.apply(first, control: control)
          } catch var error as EvaluationError {
            error.isFingerprint = false
            error.fingerprintSources = []
            throw error
          }
        }
      }
      return .lambda(lambda)
    case .ifThenElse:
      let isTrue = try boolean(0) {
        EvaluationError(
          "A non-boolean expression (\($0.kindDescription)) was used as the condition of an IF.\n\(location)"
        )
      }
      return try value(isTrue ? 1 : 2)
    case .record:
      let names: [InternedString]
      if let cached = expression.cachedFieldNames {
        names = cached
      } else {
        names = expression.fields.map(InternedString.get)
        expression.cachedFieldNames = names
      }
      return .record(
        RecordValue(
          names: names, values: try arguments.indices.map(value), isNormalized: false))
    case .setOfRecords:
      let names: [InternedString]
      if let cached = expression.cachedFieldNames {
        names = cached
      } else {
        names = expression.fields.map(InternedString.get)
        expression.cachedFieldNames = names
      }
      let set = RecordSet(names: names, values: try arguments.indices.map(value))
      set.source = expression.location
      return .recordSet(set)
    case .recordSelect:
      let base = try value(0)
      let name: InternedString
      if let cached = expression.cachedFieldName {
        name = cached
      } else {
        name = InternedString.get(expression.text)
        expression.cachedFieldName = name
      }
      if case .record(let record) = base {
        guard let field = record.get(name) else {
          throw EvaluationError(
            "Attempted to select nonexistent field \(Value.string(name)) from the record\n\(base.printed)\n\(location)"
          )
        }
        return field
      }
      guard let function = try base.toFunction() else {
        throw EvaluationError(
          "Attempted to select field \(Value.string(name)) from a non-record value \(base.printed)\n\(location)"
        )
      }
      return try Value.function(function).apply(.string(name), control: control)
    case .setEnumeration:
      var elements = try arguments.indices.map(value)
      for index in elements.indices {
        if case .lambda(let lambda) = elements[index],
          lambda.domains.allSatisfy(\.isReducible)
        {
          elements[index] = .function(try lambda.convertFingerprinted())
        }
      }
      let set = EnumeratedSet(elements, isNormalized: false)
      set.source = expression.location
      return .set(set)
    case .setMap:
      if expression.bounds.count == 1, !expression.bounds[0].isTuple,
        expression.bounds[0].symbols.count == 1
      {
        let bound = expression.bounds[0]
        let domain = try evaluate(bound.domain!, context, state, next, control)
        guard domain.isEnumerable else {
          throw EvaluationError(
            domain.nonEnumerableMessage(describedAt: describeNode(bound.domain!)))
        }
        if case .set(let set) = domain { try set.normalize() }
        if case .interval(let interval) = domain {
          _ = try interval.size()
          if interval.low <= interval.high,
            Int64(interval.high) - Int64(interval.low) + 1 > Int64(SetBound.maximum)
          {
            throw EvaluationError(SetBound.message)
          }
        }
        var elements: [Value] = []
        _ = try StreamedElements.someElement(domain, bounded: true) { element in
          guard elements.count < SetBound.maximum else {
            throw EvaluationError(SetBound.message)
          }
          let extended = Context(bound.symbols[0], .value(element), context)
          elements.append(try evaluate(arguments[0], extended, state, next, control))
          return false
        }
        return .set(EnumeratedSet(elements, isNormalized: false))
      }
      var elements: [Value] = []
      try forEachContext(expression, context, state, next, control) {
        guard elements.count < SetBound.maximum else {
          throw EvaluationError(SetBound.message)
        }
        elements.append(try evaluate(arguments[0], $0, state, next, control))
        return true
      }
      return .set(EnumeratedSet(elements, isNormalized: false))
    case .setOfFunctions:
      let set = FunctionSet(domain: try value(0), range: try value(1))
      set.source = expression.location
      return .functionSet(set)
    case .setFilter:
      return try filter(expression, context, state, next, control)
    case .tuple: return .tuple(TupleValue(try arguments.indices.map(value)))
    case .unboundedChoose:
      throw EvaluationError(
        "TLC attempted to evaluate an unbounded CHOOSE.\nMake sure that the expression is of form CHOOSE x \\in S: P(x).\n\(location)"
      )
    case .unboundedExists, .unboundedForall:
      let quantifier = expression.operation == .unboundedExists ? "\\E" : "\\A"
      throw EvaluationError(
        "TLC attempted to evaluate an unbounded \(quantifier).\nMake sure that the expression is of form \(quantifier) x \\in S: P(x).\n\(location)"
      )
    case .not:
      return .bool(
        try !boolean(0) {
          EvaluationError(
            "Attempted to apply the operator ~ to a non-boolean\n(\($0.kindDescription))\n\(location)"
          )
        })
    case .powerset: return .powerset(Powerset(try value(0)))
    case .bigUnion:
      let base = try value(0)
      if !control.contains(.keepsLazy), case .set(let set) = base {
        for element in set.elements { try element.checkIntervalSize() }
      }
      return try base.flatten()
    case .domain:
      let function = try evaluate(
        arguments[0], context, state, next, control.subtracting(.keepsLazy))
      guard function.isFunctionLike else {
        throw EvaluationError(
          "Attempted to apply the operator DOMAIN to a non-function\n(\(function.kindDescription))\n\(location)"
        )
      }
      return try function.getDomain()
    case .enabled:
      return .bool(try isEnabled(arguments[0], context, state))
    case .equal, .notEqual:
      let left = try value(0)
      let right = try value(1)
      do {
        let isEqual = try left.isEqual(to: right)
        return .bool(expression.operation == .equal ? isEqual : !isEqual)
      } catch let error as EvaluationError where !error.isFromModule {
        if error.isFingerprint {
          var result: EvaluationError
          if error.fromSetNormalization {
            result = error.prependingFingerprint(expression.arguments[0].location)
          } else {
            result = error.fingerprintSources.isEmpty
              ? error.fingerprinted([expression.arguments[0].location]) : error
          }
          if let operand = expression.arguments.first, operand.operation == .bigUnion,
            let base = operand.arguments.first
          {
            result = result.fingerprinted([base.location])
          }
          throw result
        }
        let leftIsTupleOrRecord: Bool = {
          if case .record = left { return true }
          if case .tuple = left { return true }
          return false
        }()
        let isIntegerRightOperand =
          if case .integer = right { true } else { false }
        let hasBigUnion = expression.arguments.first?.operation == .bigUnion
        if !isIntegerRightOperand, (!error.isOverriddenCompare || hasBigUnion),
          left.isEnumerable || right.isEnumerable || leftIsTupleOrRecord,
          error.message.hasPrefix("Attempted to compare")
            || error.message.hasPrefix("Attempted to check equality")
        {
          var sources = [expression.arguments[0].location]
          if let operand = expression.arguments.first, operand.operation == .bigUnion,
            let base = operand.arguments.first
          {
            sources.append(base.location)
          }
          throw error.fingerprinted(sources)
        }
        throw error
      }
    case .and:
      guard try boolean(0, operand("P /\\ Q", "P")) else { return .bool(false) }
      return .bool(try boolean(1, operand("P /\\ Q", "Q")))
    case .or:
      if try boolean(0, operand("P \\/ Q", "P")) { return .bool(true) }
      return .bool(try boolean(1, operand("P \\/ Q", "Q")))
    case .implies:
      guard try boolean(0, operand("P => Q", "P")) else { return .bool(true) }
      return .bool(try boolean(1, operand("P => Q", "Q")))
    case .equivalent:
      let first = try value(0)
      let second = try value(1)
      guard case (.bool(let left), .bool(let right)) = (first, second) else {
        throw EvaluationError(
          "Attempted to evaluate an expression of form P <=> Q when P or Q was not a boolean.\n\(location)"
        )
      }
      return .bool(left == right)
    case .isSubset:
      let left = try value(0)
      let right = try value(1)
      guard left.isEnumerable else {
        throw EvaluationError(
          "Attempted to evaluate an expression of form S \\subseteq T, but S was not enumerable.\n\(location)"
        )
      }
      do {
        return .bool(try left.isSubset(of: right))
      } catch let error as EvaluationError {
        if error.message.hasPrefix("Cannot decide if element:") {
          throw error.fingerprinted()
        }
        throw error.fingerprinted([expression.arguments[0].location])
      }
    case .isIn, .isNotIn:
      let element = try value(0)
      let container = try value(1)
      let isTypedModelValue: Bool = {
        if case .model(let model) = element, model.type != nil { return true }
        return false
      }()
      let catchesMembershipError: Bool = {
        if case .record = container { return true }
        if case .tuple = container { return true }
        return container.isEnumerable
      }()
      do {
        return .bool(try container.contains(element) == (expression.operation == .isIn))
      } catch let error as EvaluationError where catchesMembershipError {
        if error.isFromModule, error.code == Code.moduleDivisionByZero { throw error }
        if case .filtered = container { throw error }
        if case .interval = container { throw error }
        if case .set = container, error.message.hasPrefix("Attempted to compare") { throw error }
        if error.message.hasPrefix("Cannot decide if element:") {
          throw error.fingerprinted()
        }
        let operand = expression.arguments[1]
        var sources = [operand.location]
        if [.union, .intersection, .difference].contains(operand.operation),
          operand.arguments.count > 1,
          error.message.hasPrefix("Attempted to check equality")
            || error.message.hasPrefix("Attempted to compare")
        {
          sources.append(operand.arguments[1].location)
        }
        if operand.operation == .bigUnion,
          error.message.hasPrefix("Attempted to compare"),
          let last = operand.arguments.first?.arguments.last
        {
          sources.append(last.location)
        }
        throw error.fingerprinted(sources)
      }
    case .difference, .intersection, .union:
      var left: Value?
      var right: Value?
      do {
        let value0 = try value(0)
        left = value0
        let value1 = try value(1)
        right = value1
        if !control.contains(.keepsLazy) {
          var checkIntervals = true
          if expression.operation == .union, value0.isReducible {
            checkIntervals = try !value0.isEmptySet()
          }
          if checkIntervals {
            try value0.checkIntervalSize()
            try value1.checkIntervalSize()
          }
        }
        if expression.operation == .difference {
          let result = try value0.subtract(value1)
          if case .difference(let pair) = result { pair.source = expression.location }
          return result
        } else if expression.operation == .intersection {
          let result = try value0.intersect(value1)
          if case .intersection(let pair) = result { pair.source = expression.location }
          return result
        } else {
          let result = try value0.unite(value1)
          if case .union(let pair) = result { pair.source = expression.location }
          return result
        }
      } catch let error as EvaluationError {
        if error.isFromModule, error.code == Code.moduleDivisionByZero { throw error }
        var sources: [Location] = []
        if left?.isReducible == true { sources.append(expression.arguments[0].location) }
        if right?.isReducible == true { sources.append(expression.arguments[1].location) }
        if sources.isEmpty { sources = arguments.map(\.location) }
        throw error.fingerprinted(sources)
      }
    case .prime:
      let savedLevel = session.level
      session.level = savedLevel + 1
      defer { session.level = savedLevel }
      return try evaluate(arguments[0], context, next, nil, control.priming)
    case .unchanged: return .bool(try isUnchanged(0))
    case .squareAction, .angleAction:
      let isSquare = expression.operation == .squareAction
      let isTrue = try boolean(0) { _ in
        EvaluationError(
          "Attempted to evaluate an expression of form \(isSquare ? "[A]_e" : "<A>_e"), but A was not a boolean.\n\(location)"
        )
      }
      if isTrue == isSquare { return .bool(isTrue) }
      return .bool(try isUnchanged(1) == isSquare)
    case .compose:
      throw EvaluationError(Self.composeMessage)
    case .weakFairness, .strongFairness, .temporalExists, .temporalForall, .leadsTo, .guarantees,
      .always, .eventually:
      throw EvaluationError(
        Code.encounteredFormulaInPredicate,
        [expression.operation.temporalForm, location.description])
    case .name, .lambda: break
    }
    throw EvaluationError(
      "Attempted to evaluate an expression that cannot be evaluated.\n\(location)")
  }

  static let composeMessage =
    "The current version of TLC does not support action composition.  An incomplete implementation can be enabled via the tlc2.tool.impl.Tool.cdot=true java property."

  private func filter(
    _ expression: Expression, _ context: Context?, _ state: State?, _ next: State?,
    _ control: Control
  ) throws -> Value {
    let bound = expression.bounds[0]
    let predicate = expression.arguments[0]
    let domain = try evaluate(bound.domain!, context, state, next, control)
    if domain.isReducible, domain.isEnumerable, shouldAnalyzeBound(domain),
      !referencesAnySymbol(predicate, Set(bound.symbols))
    {
      let description = expression.booleanErrorMessageDescription
      let isIncluded = try evaluateBoolean(predicate, context, state, next, control) { _ in
        EvaluationError(Code.expectedValue, ["boolean", description])
      }
      if !isIncluded { return .set(EnumeratedSet([], isNormalized: false)) }
      if try domain.size() > SetBound.maximum { throw EvaluationError(SetBound.message) }
    }
    guard domain.isReducible else {
      return .filtered(
        FilteredSet(
          bound: bound, base: domain,
          closure: Closure(self, predicate, context, state, next, control),
          expression: expression))
    }
    var elements: [Value] = []
    try domain.forEachElement { element in
      var extended = context
      if bound.isTuple {
        let patternLocation = bound.names.first?.location ?? .unknown
        guard let tuple = try element.toTuple(), tuple.elements.count == bound.symbols.count
        else {
          throw EvaluationError(Code.argumentMismatch, [patternLocation.description])
        }
        for (symbol, item) in zip(bound.symbols, tuple.elements) {
          extended = Context(symbol, .value(item), extended)
        }
      } else {
        extended = Context(bound.symbols[0], .value(element), extended)
      }
      let isIncluded = try evaluateBoolean(predicate, extended, state, next, control) {
        EvaluationError(
          "Attempted to evaluate an expression of form {x \\in S : P(x)} when P was \($0.kindDescription).\n\(predicate.booleanErrorMessageDescription)"
        )
      }
      if isIncluded {
        guard elements.count < SetBound.maximum else {
          throw EvaluationError(SetBound.message)
        }
        elements.append(element)
      }
      return true
    }
    if case .set(let set) = domain, !set.isNormalized {
      return .set(EnumeratedSet(elements, isNormalized: false))
    }
    return .set(EnumeratedSet(elements, isNormalized: true))
  }
}

extension Operation {
  var temporalForm: String {
    switch self {
    case .strongFairness: return "SF"
    case .weakFairness: return "WF"
    case .temporalExists: return "\\EE"
    case .temporalForall: return "\\AA"
    case .leadsTo: return "a ~> b"
    case .guarantees: return "a -+-> formula"
    case .always: return "[]A"
    default: return "<>A"
    }
  }
}

extension Value {
  func nonEnumerableMessage(describedAt location: String) -> String {
    if case .infinite(let set) = self {
      switch set.kind {
      case .naturals, .integers, .reals:
        return """
          TLC encountered the non-enumerable quantifier bound
          \(printed)
          \(location)
          The set \(set.name) contains infinitely many elements. As a result, TLC cannot evaluate expressions that
          universally (\\A) or existentially (\\E) quantify over \(printed), because this would require checking an
          infinite number of cases. Note that TLC handles set membership like T \\subseteq \(set.name) for any finite set T.
          """
      case .sequences:
        return """
          TLC encountered the non-enumerable quantifier bound
          \(printed)
          \(location)
          In TLA+, Seq(S) represents the set of all finite sequences whose elements come from the set S. Even when S
          is a finite set, the number of possible sequences in Seq(S) is unbounded because sequences can have any
          finite length (e.g., length 0, 1, 2, and so on). As a result, TLC cannot evaluate expressions that
          universally (\\A) or existentially (\\E) quantify over \(printed), because this would require checking an
          infinite number of cases. Note that for a finite set of sequences s, TLC handles s \\subseteq Seq(S).
          See https://explain.tlapl.us/seq-unenumerable for additional details.
          """
      default: break
      }
    }
    return "TLC encountered a non-enumerable quantifier bound\n\(printed).\n\(location)"
  }
}


private func describeNode(_ expression: Expression) -> String {
  if expression.operation == .numeral || expression.operation == .decimal {
    return expression.text
  }
  return expression.location.description
}
