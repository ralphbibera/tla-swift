/// The rest of a conjunction, still to solve.
final class PendingFormula {
  enum Kind { case formula, conjunct, unchanged, changed }

  let expression: Expression
  let context: Context?
  let kind: Kind
  let rest: PendingFormula?

  init(
    _ expression: Expression, _ context: Context?, _ kind: Kind,
    _ rest: PendingFormula?
  ) {
    self.expression = expression
    self.context = context
    self.kind = kind
    self.rest = rest
  }
}

final class SuccessorGenerator {
  var random: Randomization.JavaRandom?
  var kept = 0
}

extension Evaluator {
  func isEnabled(
    _ action: Expression, _ context: Context?, _ state: State?, pending: PendingFormula? = nil
  ) throws -> Bool {
    let base = state?.values.count ?? 0
    let branch = Context.branch(context, base: base)
    let count = base + branch.enabledCount
    return try !Solver(self, .enabled, state, State(count: count)) { _ in false }
      .solve(action, branch, pending)
  }

  func forEachInitialState(
    _ predicates: [Action], variableCount: Int, _ body: @escaping (State) throws -> Bool
  ) throws {
    guard let first = predicates.first else { return }
    var pending: PendingFormula?
    for predicate in predicates.dropFirst().reversed() {
      pending = PendingFormula(predicate.expression, predicate.context, .formula, pending)
    }
    try Solver(self, .initial, nil, State(count: variableCount), body)
      .solve(first.expression, first.context, pending)
  }

  private func fastNextProgram(for expression: Expression) -> FastNextProgram? {
    switch expression.fastNext {
    case .program(let program):
      return program
    case .unsupported:
      return nil
    case .unchecked:
      if let program = FastNextCompiler.compile(expression) {
        expression.fastNext = .program(program)
        return program
      }
      expression.fastNext = .unsupported
      FastDiagnostics.record(
        "next-compile \(expression.operation) at \(expression.location)")
      return nil
    }
  }

  private func fastSuccessors(of state: State, _ expression: Expression) throws -> [State]? {
    guard coverage == nil, !isTracing, let program = fastNextProgram(for: expression) else {
      return nil
    }
    do {
      return try NextRunner().run(program, state, state.values.count)
    } catch {
      FastDiagnostics.record(
        "next-runtime \(expression.operation) at \(expression.location): \(error)")
      return nil
    }
  }

  private func slowSuccessors(of state: State, _ action: Action) throws -> [State] {
    var result: [State] = []
    try Solver(self, .next, state, State(count: state.values.count), { state in
      result.append(state)
      return true
    }).solve(action.expression, action.context, nil)
    return result
  }

  func forEachSuccessor(
    of state: State, _ action: Action, generator: SuccessorGenerator? = nil,
    _ body: @escaping (State) throws -> Bool
  ) throws {
    if generator == nil, action.context == nil {
      if let fast = try fastSuccessors(of: state, action.expression) {
        if session.verifyFastPath {
          let slow = try slowSuccessors(of: state, action)
          let same = fast.count == slow.count && zip(fast, slow).allSatisfy { left, right in
            zip(left.values, right.values).allSatisfy { left, right in
              left?.printed == right?.printed
            }
          }
          if !same {
            throw EvaluationError(
              "Fast successor path differs for \(action.expression.location)")
          }
          for successor in slow {
            if try !body(successor) { return }
          }
          return
        }
        for successor in fast {
          if try !body(successor) { return }
        }
        return
      }
    }
    try Solver(self, .next, state, State(count: state.values.count), body, generator: generator)
      .solve(action.expression, action.context, nil)
  }
}

/// Finds the assignments that satisfy a formula, in TLC's order. Every method returns false once
/// `emit` asks to stop.
private final class Solver {
  enum Mode: String {
    case initial = "initial states"
    case next = "next states"
    case enabled = "ENABLED"
  }

  private let evaluator: Evaluator
  private let mode: Mode
  private let current: State?
  private let solution: State
  private let emit: (State) throws -> Bool
  private let generator: SuccessorGenerator?
  // Only the solver that owns this instance touches the field.
  @exclusivity(unchecked) private var countedFormulas: [Expression] = []

  init(
    _ evaluator: Evaluator, _ mode: Mode, _ current: State?, _ solution: State,
    _ emit: @escaping (State) throws -> Bool, generator: SuccessorGenerator? = nil
  ) {
    self.evaluator = evaluator
    self.mode = mode
    self.current = current
    self.solution = solution
    self.emit = emit
    self.generator = generator
  }

  private var control: Control {
    mode == .enabled ? .enabled : mode == .next ? .keepsLazy : []
  }
  private var state: State? { mode == .initial ? solution : current }
  private var next: State? { mode == .initial ? nil : solution }

  private func evaluate(
    _ expression: Expression, _ context: Context?, _ extra: Control = []
  ) throws -> Value {
    try evaluator.evaluate(expression, context, state, next, control.union(extra))
  }

  private func adjustConditionCount(_ formula: Expression, _ value: Value) {
    guard let coverage = evaluator.coverage, let node = coverage.tree.node(for: formula) else {
      return
    }
    if case .bool(false) = value, formula.operation != .equal {
      coverage.tree.add(primary: -1, to: node)
    } else if case .bool(true) = value, formula.operation == .equal {
      coverage.tree.add(primary: 1, to: node)
    }
  }

  private func proceed(_ pending: PendingFormula?) throws -> Bool {
    guard let pending else {
      if let coverage = evaluator.coverage {
        for formula in countedFormulas { coverage.count(formula) }
      }
      return try emit(solution.copy())
    }
    if mode != .enabled, solution.isComplete {
      var isDirect = true
      var probe: PendingFormula? = pending
      while let current = probe {
        if current.kind == .unchanged || current.kind == .changed
          || current.expression.operation == .unchanged
        {
          isDirect = false
          break
        }
        probe = current.rest
      }
      if isDirect {
        var item: PendingFormula? = pending
        while let current = item {
          let value = try evaluate(current.expression, current.context)
          adjustConditionCount(current.expression, value)
          guard case .bool(let isTrue) = value else {
            let expression = current.expression
            let isLiteral =
              expression.operation == .numeral || expression.operation == .decimal
              || expression.operation == .string
            let found = isLiteral && current.kind == .conjunct ? expression.text : value.description
            let description =
              isLiteral && current.kind == .conjunct
              ? expression.booleanErrorMessageDescription : expression.location.description
            if isLiteral && current.kind == .conjunct {
              evaluator.dropLastTrace(expression.location)
            }
            throw EvaluationError(
              Code.expectedExpressionInComputing,
              [mode.rawValue, "boolean", found, description])
          }
          if !isTrue { return true }
          item = current.rest
        }
        if let coverage = evaluator.coverage {
          for formula in countedFormulas { coverage.count(formula) }
        }
        return try emit(solution.copy())
      }
    }
    switch pending.kind {
    case .formula: return try solve(pending.expression, pending.context, pending.rest)
    case .conjunct:
      return try solve(pending.expression, pending.context, pending.rest, conjunct: true)
    case .unchanged: return try solveUnchanged(pending.expression, pending.context, pending.rest)
    case .changed:
      let before = try evaluator.evaluate(pending.expression, pending.context, current, nil, control)
      let after = try evaluator.evaluate(
        pending.expression, pending.context, solution, nil, control.priming)
      return try before.isEqual(to: after) ? true : proceed(pending.rest)
    }
  }

  @discardableResult
  func solve(
    _ formula: Expression, _ context: Context?, _ pending: PendingFormula?,
    conjunct: Bool = false
  ) throws -> Bool {
    try evaluator.nest(formula.location) {
      try solveNode(formula, context, pending, conjunct: conjunct)
    }
  }

  private func check(
    _ value: Value, _ formula: Expression, _ pending: PendingFormula?
  ) throws -> Bool {
    guard case .bool(let isTrue) = value else {
      if formula.operation == .numeral || formula.operation == .decimal {
        let relation = mode == .initial ? "init" : "next"
        throw EvaluationError(
          "The \(relation) state relation is not a boolean expression.\n\(formula.text)")
      }
      throw EvaluationError(
        Code.expectedExpressionInComputing,
        [mode.rawValue, "boolean", value.description, formula.booleanErrorMessageDescription])
    }
    return try isTrue ? proceed(pending) : true
  }

  private func evaluateGuard(
    _ expression: Expression, _ context: Context?, _ message: (String) -> String
  ) throws -> Bool {
    let value = try evaluate(expression, context)
    guard case .bool(let isTrue) = value else {
      throw EvaluationError(message(value.kindDescription))
    }
    return isTrue
  }

  private func assign(
    _ value: Value, to variable: Symbol, _ pending: PendingFormula?
  ) throws -> Bool {
    solution.assign(value, to: variable)
    defer { solution.assign(nil, to: variable) }
    return try proceed(pending)
  }

  private func solveNode(
    _ formula: Expression, _ context: Context?, _ pending: PendingFormula?,
    conjunct: Bool = false
  ) throws -> Bool {
    let arguments = formula.arguments
    let location = formula.location
    var computing: String { "In computing \(mode.rawValue)" }
    var space: String { mode == .enabled ? "" : " " }

    switch formula.operation {
    case .label: return try solve(arguments[0], context, pending)
    case .letIn:
      return try solve(arguments[0], evaluator.bindDefinitions(formula, context), pending)
    case .substitution:
      return try solve(
        arguments[0], evaluator.bindSubstitutions(formula, context, isCachable: false), pending)
    case .apply: return try solveApply(formula, context, pending)
    case .and, .conjunctionList:
      var rest = pending
      for argument in arguments.dropFirst().reversed() {
        rest = PendingFormula(argument, context, .conjunct, rest)
      }
      return try solve(arguments[0], context, rest, conjunct: true)
    case .or, .disjunctionList:
      if generator != nil, arguments.count > 1 {
        let kept = generator!.kept
        let order: [Int]
        if var random = generator!.random {
          order = Randomization.randomChoiceOrder(arguments.count, &random)
          generator!.random = random
        } else {
          order = CheckSession.current.randomization.randomChoiceOrder(arguments.count)
        }
        for index in order {
          let argument = arguments[index]
          if try !solve(argument, context, pending, conjunct: conjunct) { return false }
          if generator!.kept > kept { return false }
        }
        return true
      }
      for argument in arguments where try !solve(argument, context, pending, conjunct: conjunct) {
        return false
      }
      return true
    case .boundedExists:
      if generator != nil, !formula.bounds.isEmpty, arguments.count == 1,
        formula.bounds.allSatisfy({ $0.symbols.count == 1 && !$0.isTuple })
      {
        let kept = generator!.kept
        func drawBound(_ position: Int, _ current: Context?) throws -> Bool {
          guard position < formula.bounds.count else {
            if try !solve(arguments[0], current, pending) { return false }
            return generator!.kept <= kept
          }
          let bound = formula.bounds[position]
          let domain = try evaluate(bound.domain!, current)
          guard domain.isEnumerable else {
            throw EvaluationError(
              domain.nonEnumerableMessage(describedAt: bound.domain!.location.description))
          }
          if let order = try evaluator.session.randomization.makeElementOrder(domain) {
            while let chosen = order.next() {
              let extended = Context(bound.symbols[0], .value(chosen), current)
              if try !drawBound(position + 1, extended) { return false }
              if generator!.kept > kept { return false }
              order.retry()
            }
            return true
          }
          guard let chosen = try evaluator.session.randomization.someRandomElement(domain)
          else { return true }
          let extended = Context(bound.symbols[0], .value(chosen), current)
          return try drawBound(position + 1, extended)
        }
        return try drawBound(0, context)
      }
      return try evaluator.forEachContext(formula, context, state, next, control) {
        try solve(arguments[0], $0, pending)
      }
    case .boundedForall:
      var contexts: [Context?] = []
      try evaluator.forEachContext(formula, context, state, next, control) {
        contexts.append($0)
        return true
      }
      guard let first = contexts.first else { return try proceed(pending) }
      var rest = pending
      for extended in contexts.dropFirst() { rest = PendingFormula(arguments[0], extended, .formula, rest) }
      return try solve(arguments[0], first, rest)
    case .ifThenElse:
      let isTrue = try evaluateGuard(arguments[0], context) {
        mode == .enabled
          ? "\(computing), a non-boolean expression(\($0)) was used as the guard condition of an IF.\n\(location)"
          : "\(computing), a non-boolean expression (\($0)) was used as the condition of an IF.\(mode == .initial ? "\n" : "")\(location)"
      }
      return try solve(arguments[isTrue ? 1 : 2], context, pending)
    case .caseOf:
      for index in stride(from: 0, to: arguments.count, by: 2) {
        let isChosen = try evaluateGuard(arguments[index], context) {
          "\(computing), a non-boolean expression\(space)(\($0)) was used as a guard condition of a CASE.\n\(arguments[index + 1].location)"
        }
        if isChosen { return try solve(arguments[index + 1], context, pending) }
      }
      guard let other = formula.other else {
        throw EvaluationError(
          "\(computing), TLC encountered a CASE with no conditions true.\n\(location)")
      }
      return try solve(other, context, pending)
    case .functionApply: return try solveFunctionApply(formula, context, pending)
    case .implies:
      let isTrue = try evaluateGuard(arguments[0], context) {
        switch mode {
        case .initial:
          return
            "In computing initial states of a predicate of form P => Q, P was \($0)\n.\(location)"
        case .next:
          return
            "In computing next states of a predicate of the form P => Q, P was\n\($0).\n\(location)"
        case .enabled:
          return
            "While computing ENABLED of an expression of the form P => Q, P was \($0).\n\(location)"
        }
      }
      return try isTrue ? solve(arguments[1], context, pending) : proceed(pending)
    case .equal, .isIn, .isSubset:
      return try solveAssignment(formula, context, pending)
    case .angleAction where mode != .initial:
      countedFormulas.append(formula)
      defer { countedFormulas.removeLast() }
      return try solve(
        arguments[0], context, PendingFormula(arguments[1], context, .changed, pending))
    case .squareAction where mode != .initial:
      countedFormulas.append(formula)
      defer { countedFormulas.removeLast() }
      return try solve(arguments[0], context, pending)
        && solveUnchanged(arguments[1], context, pending)
    case .unchanged where mode != .initial:
      countedFormulas.append(formula)
      defer { countedFormulas.removeLast() }
      return try solveUnchanged(arguments[0], context, pending)
    case .compose: throw EvaluationError(Evaluator.composeMessage)
    case .numeral, .decimal, .string, .at, .operatorArgument:
      if mode == .enabled {
        throw EvaluationError(
          "Attempted to compute ENABLED on a non-boolean expression.\n\(formula.booleanErrorMessageDescription)"
        )
      }
      let relation = mode == .initial ? "init" : "next"
      let found =
        formula.operation == .string
        ? formula.booleanErrorMessageDescription
        : formula.text.isEmpty ? formula.booleanErrorMessageDescription : formula.text
      throw EvaluationError(
        "The \(relation) state relation is not a boolean expression.\n\(found)")
    default: break
    }
    if mode == .enabled {
      switch formula.operation {
      case .strongFairness, .weakFairness, .always, .eventually:
        let name = [
          Operation.strongFairness: "SF", .weakFairness: "WF", .always: "[]", .eventually: "<>",
        ][formula.operation]!
        throw EvaluationError(Code.enabledWrongFormula, [name, location.description])
      case .temporalExists, .temporalForall:
        throw EvaluationError("\(computing), TLC encountered temporal quantifier.\n\(location)")
      case .leadsTo, .guarantees:
        throw EvaluationError(
          "\(computing), TLC encountered a temporal formula (\(formula.operation.temporalForm)).\n\(location)"
        )
      case .unboundedChoose:
        throw EvaluationError(
          "\(computing), TLC encountered unbounded CHOOSE. Make sure that the expression is of form CHOOSE x \\in S: P(x).\n\(location)"
        )
      case .unboundedExists, .unboundedForall:
        let quantifier = formula.operation == .unboundedExists ? "\\E" : "\\A"
        throw EvaluationError(
          "\(computing), TLC encountered unbounded quantifier. Make sure that the expression is of form \(quantifier) x \\in S: P(x).\n\(location)"
        )
      default: break
      }
    }
    let value = try evaluate(formula, context)
    adjustConditionCount(formula, value)
    if mode == .initial, case .bool = value {
    } else if mode == .initial {
      throw EvaluationError(
        "In computing initial states, TLC expected a boolean expression,\nbut instead found \(value).\n\(location)"
      )
    }
    return try check(value, formula, pending)
  }

  private func solveApply(
    _ formula: Expression, _ context: Context?, _ pending: PendingFormula?
  ) throws -> Bool {
    if let symbol = formula.symbol {
      switch evaluator.lookup(symbol, context) {
      case .symbol(let found):
        if let definition = found.definition,
          definition.module == "TLCExt" && definition.name == "PickSuccessor"
        {
          let value = try evaluate(formula, context)
          adjustConditionCount(formula, value)
          return try check(value, formula, pending)
        }
        if let definition = found.definition, definition.builtin == nil {
          if definition.parameters.isEmpty, definition.body.level == .constant {
            let value = try evaluate(formula, context)
            adjustConditionCount(formula, value)
            return try check(value, formula, pending)
          }
          return try solve(
            definition.body,
            evaluator.bindParameters(definition, formula.arguments, context), pending)
        }
      case .lazy(let lazy):
        if let value = lazy.cachedValue(state, next, control) {
          return try check(value, formula, pending)
        }
        return try solve(lazy.expression, lazy.context, pending)
      default: break
      }
    }
    let value = try evaluate(formula, context)
    adjustConditionCount(formula, value)
    return try check(value, formula, pending)
  }

  private func solveFunctionApply(
    _ formula: Expression, _ context: Context?, _ pending: PendingFormula?
  ) throws -> Bool {
    let function: Value
    do {
      function = try evaluate(
        formula.arguments[0], context, mode == .initial ? [] : .keepsLazy)
    } catch let error as EvaluationError {
      throw error.fingerprinted()
    } catch {
      throw FingerprintFailure(error: error)
    }
    guard function.isFunctionLike else {
      throw EvaluationError(
        "In computing \(mode.rawValue), a non-function (\(function.kindDescription)) was applied as a function.\n\(formula.location)"
      )
    }
    let argument = try evaluate(formula.arguments[1], context)
    if case .lambda(let lambda) = function, lambda.converted == nil,
      mode == .initial || lambda.closure.body.level >= .action
    {
      let match = try lambda.matchUpdates(argument)
      var bound: Context? = nil
      do {
        bound = try lambda.bind(argument, isStrict: true)
      } catch let error as EvaluationError {
        if error.message.contains("which is not in its domain.") {
          if let location = lambda.location { evaluator.removeTrace(location) }
          let message = error.message.replacingOccurrences(
            of: "\nwhich is not in its domain.", with: "which is not in its domain.")
            .trimmingCharacters(in: .newlines)
          throw EvaluationError(
            message + "\n\(formula.arguments[0].location.description)")
        }
        if lambda.closure.body.level >= .action {
          throw EvaluationError(
            error.message + formula.arguments[0].location.description)
        }
        throw error
      }
      if match.replacement == nil, match.suffixes.isEmpty, let extended = bound {
        do {
          return try solve(lambda.closure.body, extended, pending)
        } catch let error as EvaluationError {
          throw error.fingerprinted()
        } catch {
          throw FingerprintFailure(error: error)
        }
      }
    }
    let result: Value
    do {
      result = try evaluator.nest(formula.arguments[0].location) {
        try function.apply(argument, control: control)
      }
    } catch let error as EvaluationError where function.isFunctionLike {
      throw error.fingerprinted()
    } catch {
      if function.isFunctionLike { throw FingerprintFailure(error: error) }
      throw error
    }
    guard case .bool(let isTrue) = result else {
      throw EvaluationError(
        Code.expectedExpressionInComputing2,
        [mode.rawValue, "boolean", formula.location.description])
    }
    return try isTrue ? proceed(pending) : true
  }

  private func solveAssignment(
    _ formula: Expression, _ context: Context?, _ pending: PendingFormula?
  ) throws -> Bool {
    let target = formula.arguments[0]
    let variable =
      mode == .initial
      ? evaluator.findVariable(target, context)
      : evaluator.findPrimedVariable(target, context, stopsAtBranch: mode == .enabled)
    guard let variable, variable.index >= 0 || mode == .enabled else {
      let value = try evaluate(formula, context)
      adjustConditionCount(formula, value)
      guard case .bool(true) = value else { return true }
      return try proceed(pending)
    }
    let existing = solution[variable]
    let right = try evaluate(formula.arguments[1], context)
    if formula.operation == .equal {
      guard let existing else {
        evaluator.coverage?.count(formula)
        return try assign(right, to: variable, pending)
      }
      if try existing.isEqual(to: right) {
        evaluator.coverage?.count(formula)
        return try proceed(pending)
      }
      return true
    }
    if let existing {
      do {
        let contains: Bool
        if formula.operation == .isSubset {
          contains = try existing.isSubset(of: right)
        } else if let direct = try evaluator.containsAssigned(
          existing, in: formula.arguments[1], context)
        {
          contains = direct
        } else {
          contains = try right.contains(existing)
        }
        if contains {
          evaluator.coverage?.count(formula)
          return try proceed(pending)
        }
      } catch let error as EvaluationError where !error.isFingerprint {
        throw error.fingerprinted([formula.location, formula.arguments[1].location])
      }
      return true
    }
    let domain = formula.operation == .isSubset ? Value.powerset(Powerset(right)) : right
    guard domain.isEnumerable else {
      throw EvaluationError(
        mode == .enabled
          ? "The right side of \\IN is not enumerable.\n\(formula.location)"
          : "In computing \(mode.rawValue), the right side of \\IN is not enumerable.\n\(formula.location)"
      )
    }
    if generator != nil {
      let kept = generator!.kept
      func drawLazily(_ value: Value) throws -> Bool {
        let chosen = try evaluator.session.randomization.someRandomElement(value)
        guard let chosen else { return true }
        if try !assign(chosen, to: variable, pending) { return false }
        return generator!.kept <= kept
      }
      switch domain {
      case .functionSet, .recordSet, .tupleSet:
        return try drawLazily(domain)
      case .interval(let interval):
        let size = try interval.size()
        if size > 1_000_000 {
          if let order = try evaluator.session.randomization.makeElementOrder(domain) {
            while let chosen = order.next() {
              if try !assign(chosen, to: variable, pending) { return false }
              if generator!.kept > kept { return false }
            }
            return true
          }
          return try drawLazily(domain)
        }
      default: break
      }
      let elements = try domain.enumerateNormalized()
      guard !elements.isEmpty else { return true }
      let chosen = try evaluator.session.randomization.someRandomElement(domain)
      var start = 0
      if let chosen {
        for (index, element) in elements.enumerated()
        where (try? element.isEqual(to: chosen)) == true {
          start = index
          break
        }

      }
      for offset in 0..<elements.count {
        let element = elements[(start + offset) % elements.count]
        if try !assign(element, to: variable, pending) { return false }
        if generator!.kept > kept { return false }
      }
      return true
    }
    var assigning = false
    do {
      if let coverage = evaluator.coverage {
        if let set = try? domain.convertToCachedSet(), formula.operation == .isIn {
          coverage.charge(formula.arguments[1], set.elements.count + 1)
        }
        let counted = try domain.forEachElement { element in
          assigning = true
          coverage.count(formula)
          let result = try assign(element, to: variable, pending)
          assigning = false
          return result
        }
        return counted
      }
      return try domain.forEachElement { element in
        assigning = true
        let result = try assign(element, to: variable, pending)
        assigning = false
        return result
      }
    } catch let error as EvaluationError
      where !error.isFingerprint && !assigning
        && error.message.hasPrefix(
          "Attempted to compute the number of elements in the overridden value")
    {
      throw error.fingerprinted([formula.location, formula.arguments[1].location])
    }
  }

  private func solveUnchanged(
    _ expression: Expression, _ context: Context?, _ pending: PendingFormula?
  ) throws -> Bool {
    try evaluator.nest(expression.location) {
      switch expression.operation {
      case .label:
        return try solveUnchanged(expression.arguments[0], context, pending)
      case .letIn where mode != .enabled:
        return try solveUnchanged(
          expression.arguments[0], evaluator.bindDefinitions(expression, context), pending)
      case .substitution:
        return try solveUnchanged(
          expression.arguments[0],
          evaluator.bindSubstitutions(expression, context, isCachable: false), pending)
      default:
        break
      }
      let hasOperatorArguments =
        expression.operation == .apply && !expression.arguments.isEmpty
      if mode == .enabled || !hasOperatorArguments,
        let variable = evaluator.findVariable(
          expression, context, stopsAtBranch: mode == .enabled)
      {
        let before =
          mode == .enabled ? try evaluate(expression, context) : current?[variable]
        guard let before else { return true }
        guard let after = solution[variable] else {
          return try assign(before, to: variable, pending)
        }
        if try before.isEqual(to: after) { return try proceed(pending) }
        let parameters = [variable.name, expression.location.description]
        if EvaluationError.reporter.errorCodes.contains(Code.unchangedVariableChanged) {
          EvaluationError.reporter.warnDuringEvaluation(
            Code.unchangedVariableChanged, parameters)
          throw EvaluationError("")
        }
        EvaluationError.reporter.warn(Code.unchangedVariableChanged, parameters)
        return true
      }
      if expression.operation == .tuple {
        guard let first = expression.arguments.first else { return try proceed(pending) }
        var rest = pending
        for argument in expression.arguments.dropFirst().reversed() {
          rest = PendingFormula(argument, context, .unchanged, rest)
        }
        return try solveUnchanged(first, context, rest)
      }
      if expression.operation == .apply, expression.arguments.isEmpty,
        let symbol = expression.symbol
      {
        switch evaluator.lookup(symbol, context) {
        case .lazy(let lazy): return try solveUnchanged(lazy.expression, lazy.context, pending)
        case .symbol(let found):
          if let definition = found.definition, definition.builtin == nil {
            return try solveUnchanged(definition.body, context, pending)
          }
        default: break
        }
      }
      let before = try evaluator.evaluate(expression, context, current, nil, control)
      let after = try evaluator.evaluate(expression, context, solution, nil, control.priming)
      return try before.isEqual(to: after) ? proceed(pending) : true
    }
  }
}

final class Action {
  let expression: Expression
  let context: Context?
  let definition: OperatorDefinition?
  let parameters: [Value]
  let name: String?
  let labelLocation: Location?
  let propertyName: String?

  init(
    _ expression: Expression, _ context: Context?, _ definition: OperatorDefinition?,
    parameters: [Value] = [], name: String? = nil, labelLocation: Location? = nil,
    propertyName: String? = nil
  ) {
    self.expression = expression
    self.context = context
    self.definition = definition
    self.parameters = parameters
    self.name = name
    self.labelLocation = labelLocation
    self.propertyName = propertyName
  }

  /// How a trace names the step, such as `Next line 3, col 9 to line 3, col 12 of module M`.
  var label: String {
    let location = (labelLocation ?? expression.location).description
    let args =
      parameters.isEmpty ? "" : "(\(parameters.map(\.description).joined(separator: ",")))"
    if let name { return "\(name)\(args) \(location)" }
    return definition.map { "\($0.name)\(args) \(location)" } ?? "Action \(location)"
  }
}

extension Evaluator {
  /// Splits a next-state relation into the actions TLC reports separately.
  func splitActions(
    _ formula: Expression, _ context: Context?, _ definition: OperatorDefinition?,
    _ parameters: [Value] = [], _ name: String? = nil, _ labelLocation: Location? = nil
  ) -> [Action] {
    let current = Action(
      formula, context, definition, parameters: parameters, name: name,
      labelLocation: labelLocation)
    let whole = [current]
    switch formula.operation {
    case .letIn, .label:
      return splitActions(
        formula.arguments[0], context, definition, parameters, name, labelLocation)
    case .or, .disjunctionList:
      return formula.arguments.flatMap { branch in
        let branchName = name ?? branch.symbol?.name ?? branch.parts.first?.name
        return splitActions(
          branch, context, definition, parameters, branchName, labelLocation)
      }
    case .boundedExists:
      var total = 1
      for bound in formula.bounds {
        guard let domainExpression = bound.domain,
          let domain = try? evaluate(domainExpression, context, nil, nil, []),
          let size = try? domain.size(), size <= 512 else { return whole }
        total *= max(1, size)
        if total > 512 { return whole }
      }
      var actions: [Action] = []
      let isExhausted = try? forEachContext(formula, context, nil, nil, []) {
        actions += splitActions(
          formula.arguments[0], $0, definition, parameters, name, labelLocation)
        return true
      }
      return isExhausted == nil || actions.isEmpty ? whole : actions
    case .apply:
      guard let symbol = formula.symbol, case .symbol(let found) = lookup(symbol, context),
        let called = found.definition, called.builtin == nil
      else { return whole }
      if formula.arguments.allSatisfy({ $0.level == .constant }) {
        var extended = context
        var values: [Value] = []
        var hasFailed = false
        for (parameter, argument) in zip(called.parameters, formula.arguments) {
          if argument.operation == .operatorArgument {
            extended = Context(parameter, bind(argument, context), extended)
            hasFailed = true
          } else if let value = try? evaluate(argument, context) {
            extended = Context(parameter, .value(value), extended)
            values.append(value)
          } else {
            hasFailed = true
          }
        }
        if !hasFailed {
          return splitActions(
            called.body, extended, called, values,
            symbol.instanceSource == nil ? called.name : symbol.name,
            symbol.instanceSource == nil ? nil : symbol.location)
        }
      }
      return [Action(formula, context, called)]
    default: return whole
    }
  }
}
