import Foundation

public struct CheckOptions {
  public var checksDeadlock = true
  public var continuesAfterViolation = false

  public init() {}
}

/// Checks a specification breadth first, with TLC's order and output.
final class Checker {
  private struct Entry {
    let state: State
    let predecessor: Int?
    let action: Action?
    let level: Int
  }

  /// Ends the search after the error is already reported.
  private struct Stop: Error {
    let code: Int
  }

  private let specification: Specification
  private let evaluator: Evaluator
  private let options: CheckOptions
  private let reporter: Reporter
  private var seen: [UInt64: Int] = [:]
  private var entries: [Entry] = []
  private var position = 0
  private var generatedCount = 0
  private var outDegrees: [Int: Int] = [:]
  private var level = 1

  init(_ specification: Specification, _ options: CheckOptions, _ reporter: Reporter) {
    self.specification = specification
    evaluator = specification.evaluator
    self.options = options
    self.reporter = reporter
  }

  /// Returns the code of the error found, or 0.
  func run() -> Int {
    if let code = checkAssumptions() { return code }
    reporter.report(Code.computingInit)
    do {
      try findInitialStates()
    } catch let stop as Stop {
      return stop.code
    } catch {
      return reportInitialFailure(error)
    }
    let plural = generatedCount == 1 ? "" : "s"
    if generatedCount == entries.count {
      reporter.report(Code.initGenerated1, .none, [String(generatedCount), plural])
    } else {
      reporter.report(
        Code.initGenerated2, .none, [String(generatedCount), plural, String(entries.count)])
    }
    guard !specification.actions.isEmpty else {
      guard entries.isEmpty else {
        reporter.error(Code.statesAndNoNextAction)
        return Code.statesAndNoNextAction
      }
      reportSuccess()
      return 0
    }
    var result = 0
    do {
      while position < entries.count {
        let index = position
        position += 1
        level = max(level, entries[index].level)
        let before = entries.count
        try expand(index)
        outDegrees[entries.count - before, default: 0] += 1
      }
    } catch let stop as Stop {
      result = stop.code
    } catch {
      result = Code.general
    }
    if result == 0, let code = checkPostconditions() { result = code }
    if result == 0 { reportSuccess() } else { reportSummary() }
    return result
  }

  private func checkAssumptions() -> Int? {
    for assumption in specification.module.assumptions where !assumption.isAxiom {
      let location = assumption.expression.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(assumption.expression, nil, nil, nil) { _ in
          EvaluationError(Code.expectedValue, ["boolean", location])
        }
        guard isTrue else {
          reporter.error(Code.assumptionFalse, [location])
          return Code.assumptionFalse
        }
      } catch {
        reporter.error(Code.assumptionEvaluationError, [location, Self.describe(error)])
        return Code.assumptionEvaluationError
      }
    }
    return nil
  }

  private func checkPostconditions() -> Int? {
    for condition in specification.postconditions {
      let location = condition.body.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(condition.body, nil, nil, nil) { _ in
          EvaluationError(Code.expectedValue, ["boolean", location])
        }
        guard !isTrue else { continue }
        reporter.error(Code.postconditionFalse, [condition.name, location])
        return Code.postconditionFalse
      } catch {
        reporter.error(
          Code.postconditionEvaluationError, [condition.name, location, Self.describe(error)])
        return Code.postconditionEvaluationError
      }
    }
    return nil
  }

  private static let stackOverflowMessage = """
    This was a Java StackOverflowError. It was probably the result
    of an incorrect recursive function definition that caused TLC to enter
    an infinite loop when trying to compute the function or its application
    to an element in its putative domain.
    """

  private static func describe(_ error: Error) -> String {
    (error as? EvaluationError)?.message ?? stackOverflowMessage
  }

  private func holds(
    _ action: Action, _ state: State, _ next: State? = nil
  ) throws -> Bool {
    try evaluator.evaluateBoolean(
      action.expression, action.context, state, next ?? State(count: state.values.count)
    ) { _ in
      EvaluationError(Code.expectedValue, ["boolean", action.expression.location.description])
    }
  }

  private func isInModel(_ state: State) throws -> Bool {
    try specification.constraints.allSatisfy { try holds(Action($0.body, nil, $0), state) }
  }

  private func describe(_ state: State) -> String {
    let variables = specification.module.variables
    let prefix = variables.count == 1 ? "" : "/\\ "
    return variables.map { variable in
      "\(prefix)\(variable.name) = \(state[variable]?.printed ?? "null")\n"
    }.joined()
  }

  // MARK: Initial states

  private var failedInitialState: State?

  private func findInitialStates(forcesChecks: Bool = false) throws {
    try evaluator.forEachInitialState(
      specification.initial, variableCount: specification.module.variables.count
    ) { state in
      self.generatedCount += 1
      self.failedInitialState = state
      try self.addInitialState(state, forcesChecks: forcesChecks)
      self.failedInitialState = nil
      return true
    }
  }

  private func addInitialState(_ state: State, forcesChecks: Bool) throws {
    guard state.isComplete else {
      reporter.error(
        Code.initialState, ["current state is not a legal state", describe(state)])
      throw Stop(code: Code.initialState)
    }
    var isSeen = false
    if try isInModel(state) {
      let fingerprint = try state.getFingerprint()
      isSeen = seen[fingerprint] != nil
      if !isSeen {
        seen[fingerprint] = entries.count
        entries.append(Entry(state: state, predecessor: nil, action: nil, level: 1))
      }
    }
    guard !isSeen || forcesChecks else { return }
    for (name, action) in specification.invariants where try !holds(action, state) {
      reporter.error(Code.invariantViolatedInitial, [name, describe(state)])
      if !options.continuesAfterViolation { throw Stop(code: Code.invariantViolatedInitial) }
    }
    for (name, action) in specification.impliedInitials where try !holds(action, state) {
      reporter.error(Code.propertyViolatedInitial, [name, describe(state)])
      throw Stop(code: Code.propertyViolatedInitial)
    }
  }

  private func reportInitialFailure(_ error: Error) -> Int {
    if let state = failedInitialState {
      reporter.error(Code.initialState, [Self.describe(error), describe(state)])
    } else {
      reporter.error(Code.general, [Self.describe(error)])
    }
    generatedCount = 0
    evaluator.isTracing = true
    do { try findInitialStates(forcesChecks: true) } catch { reportTrace() }
    evaluator.isTracing = false
    reportSummary()
    return Code.nestedExpression
  }

  private func reportTrace() {
    var previous: Location?
    var lines: [String] = []
    for location in evaluator.trace where location != previous {
      lines.append("\(lines.count). \(location.stackDescription)\n")
      previous = location
    }
    reporter.error(
      Code.nestedExpression,
      [lines.isEmpty ? "    The error call stack is empty.\n" : lines.joined() + "\n"])
  }

  // MARK: Successors

  private func expand(_ index: Int) throws {
    var successor: (State, Action)?
    do {
      try expand(index, isRepeat: false) { successor = $0 }
    } catch let stop as Stop {
      throw stop
    } catch {
      try failToExpand(index, successor, error)
    }
  }

  private func expand(
    _ index: Int, isRepeat: Bool, _ track: ((State, Action)?) -> Void
  ) throws {
    let current = entries[index]
    var hasSuccessor = false
    for action in specification.actions {
      var successors: [State] = []
      try evaluator.forEachSuccessor(of: current.state, action) {
        successors.append($0)
        return true
      }
      hasSuccessor = hasSuccessor || !successors.isEmpty
      for state in successors {
        if !isRepeat { generatedCount += 1 }
        track((state, action))
        guard state.isComplete else {
          reportIncomplete(state, action)
          reportBehavior(to: index, then: (state, action))
          throw Stop(code: Code.stateNotCompletelySpecifiedNext)
        }
        try check(state, action, from: index, current)
      }
      track(nil)
    }
    if !hasSuccessor && options.checksDeadlock {
      reporter.error(Code.deadlockReached)
      reportBehavior(to: index, then: nil)
      throw Stop(code: Code.deadlockReached)
    }
  }

  private func check(_ state: State, _ action: Action, from index: Int, _ current: Entry) throws {
    var isUnseen = true
    let isInModel = try isInModel(state)
      && specification.actionConstraints.allSatisfy {
        try holds(Action($0.body, nil, $0), current.state, state)
      }
    var newIndex: Int?
    if isInModel {
      let fingerprint = try state.getFingerprint()
      isUnseen = seen[fingerprint] == nil
      if isUnseen {
        newIndex = entries.count
        seen[fingerprint] = newIndex
      }
    }
    if isUnseen {
      try check(
        specification.invariants, state, nil, action, from: index,
        violation: Code.invariantViolatedBehavior, failure: Code.invariantEvaluationFailed)
    }
    try check(
      specification.impliedActions, current.state, state, action, from: index,
      violation: Code.actionPropertyViolatedBehavior, failure: Code.actionPropertyEvaluationFailed)
    if newIndex != nil {
      entries.append(
        Entry(state: state, predecessor: index, action: action, level: current.level + 1))
    }
  }

  private func check(
    _ checks: [Specification.Check], _ state: State, _ next: State?, _ action: Action,
    from index: Int, violation: Int, failure: Int
  ) throws {
    for (name, formula) in checks {
      let successor = (next ?? state, action)
      do {
        guard try !holds(formula, state, next) else { continue }
      } catch {
        if evaluator.isTracing { throw error }
        reporter.error(failure, [name, Self.describe(error)])
        reportBehavior(to: index, then: successor)
        try retrace(index, fallback: failure)
      }
      level = max(level, entries[index].level + 1)
      reporter.error(violation, [name])
      reportBehavior(to: index, then: successor)
      if options.continuesAfterViolation { return }
      throw Stop(code: violation)
    }
  }

  private func failToExpand(_ index: Int, _ successor: (State, Action)?, _ error: Error) throws {
    guard let error = error as? EvaluationError else {
      reporter.error(Code.systemStackOverflow, [])
      reportBehavior(to: index, then: successor)
      throw Stop(code: Code.systemStackOverflow)
    }
    if error.isFromModule {
      reporter.error(error.code, error.parameters ?? [])
    } else {
      reporter.error(Code.general, [error.message])
    }
    reportBehavior(to: index, then: successor)
    try retrace(index, fallback: error.isFromModule ? error.code : Code.general)
  }

  /// Expands a state again to report the expressions around its error.
  private func retrace(_ index: Int, fallback: Int) throws -> Never {
    evaluator.isTracing = true
    defer { evaluator.isTracing = false }
    do {
      try expand(index, isRepeat: true) { _ in }
    } catch let error as EvaluationError {
      reportTrace()
      throw Stop(code: error.isFromModule ? error.code : Code.nestedExpression)
    }
    throw Stop(code: fallback)
  }

  // MARK: Output

  private func reportIncomplete(_ state: State, _ action: Action) {
    let missing = specification.module.variables.filter { state[$0] == nil }.map(\.name)
    let verb = missing.count > 1 ? "s are" : " is"
    var parameters = [verb, missing.joined(separator: ", ")]
    if specification.actions.count > 1 {
      parameters.insert(action.definition?.name ?? "Action", at: 0)
    }
    reporter.error(Code.stateNotCompletelySpecifiedNext, parameters)
  }

  private func reportBehavior(to index: Int, then successor: (State, Action)?) {
    var path: [Int] = []
    var current: Int? = index
    while let step = current {
      path.append(step)
      current = entries[step].predecessor
    }
    var steps = path.reversed().map { (entries[$0].state, entries[$0].action) }
    if let successor { steps.append((successor.0, successor.1)) }
    reporter.error(Code.behaviorUpToThisPoint)
    for (number, step) in steps.enumerated() {
      let label = step.1.map { "<\($0.label)>" } ?? "<Initial predicate>"
      reporter.report(
        Code.statePrint2, .state, [String(number + 1), label, describe(step.0)])
    }
  }

  private func reportSuccess() {
    let distinct = Double(entries.count)
    let probability = distinct * (Double(generatedCount) - distinct) / 18_446_744_073_709_551_616
    let text = probability == 0 ? "0.0" : String(format: "%.1E", probability)
    reporter.report(Code.success, .none, ["val = " + text])
    reportSummary()
    let degrees = outDegrees.keys.sorted()
    guard let minimum = degrees.first, let maximum = degrees.last else { return }
    let count = outDegrees.values.reduce(0, +)
    let total = outDegrees.reduce(0) { $0 + $1.key * $1.value }
    var cumulative = 0
    let percentile = degrees.first { degree in
      cumulative += outDegrees[degree, default: 0]
      return cumulative > count * 95 / 100
    } ?? maximum
    reporter.report(Code.stateGraphOutdegree, .none, [
      String(minimum), String((total + count / 2) / count), String(percentile), String(maximum),
    ])
  }

  private func reportSummary() {
    reporter.report(
      Code.stats, .none,
      [String(generatedCount), String(seen.count), String(entries.count - position)])
    reporter.report(
      Code.searchDepth, .none, [String(generatedCount == 0 ? 0 : level)])
  }
}

public enum ModelChecker {
  /// Checks a module and returns TLC's exit code.
  public static func run(
    module name: String, config: String, options: CheckOptions, reporter: Reporter,
    readModule: @escaping (String) -> String?
  ) -> Int32 {
    CheckSession.$current.withValue(CheckSession(reporter: reporter)) {
      check(name, config, options, reporter, readModule)
    }
  }

  private static func check(
    _ name: String, _ config: String, _ options: CheckOptions, _ reporter: Reporter,
    _ readModule: @escaping (String) -> String?
  ) -> Int32 {
    var options = options
    do {
      let config = try Config.parse(config)
      if let checksDeadlock = config.checksDeadlock { options.checksDeadlock = checksDeadlock }
      let loader = ModuleLoader { readModule($0) ?? StandardModules.read($0) }
      let module = try loader.load(name)
      reporter.report(Code.starting)
      let specification = try Specification(module: module, config: config)
      guard specification.temporals.isEmpty, specification.impliedTemporals.isEmpty else {
        reporter.line("tla-swift does not check temporal properties yet.")
        return 255
      }
      return ExitStatus.get(for: Checker(specification, options, reporter).run())
    } catch let error as ConfigError {
      reporter.error(error.code, error.parameters)
      return ExitStatus.get(for: error.code)
    } catch let error as SyntaxError {
      reporter.line("***Parse Error***\n\(error.message)")
      return 150
    } catch let error as SemanticError {
      reporter.line("Semantic errors:\n\n\(error.location)\n\n\(error.message)")
      return 150
    } catch {
      reporter.error(Code.general, [String(describing: error)])
      return 255
    }
  }
}
