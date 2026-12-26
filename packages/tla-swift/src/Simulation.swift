import Foundation

/// The options TLC's `-simulate` accepts for one worker.
public struct SimulationOptions {
  public var seed: Int64 = 0
  public var traceDepth: Int = 100
  public var traceLimit: Int = Int.max
  public var aril: Int = 0
  public var checksDeadlock: Bool = true
  public var continuesAfterViolation: Bool = false
  public var behaviorFile: String? = nil
  public var constantPostconditions: [String] = []
  public var diffTrace: Bool = false

  public init(
    seed: Int64 = 0, traceDepth: Int = 100, traceLimit: Int = Int.max, aril: Int = 0,
    checksDeadlock: Bool = true, continuesAfterViolation: Bool = false,
    behaviorFile: String? = nil, constantPostconditions: [String] = [],
    diffTrace: Bool = false
  ) {
    self.seed = seed
    self.traceDepth = traceDepth
    self.traceLimit = traceLimit
    self.aril = aril
    self.checksDeadlock = checksDeadlock
    self.continuesAfterViolation = continuesAfterViolation
    self.behaviorFile = behaviorFile
    self.constantPostconditions = constantPostconditions
    self.diffTrace = diffTrace
  }
}

struct SimulationStatistics {
  var generatedStates = 0
  var traces = 0
  let seed: Int64
  var aril: Int
  var levelMean = 0.0
  var levelM2 = 0.0
}

struct SimulationStep {
  let state: State
  let action: Action?
  let level: Int
}

struct SimulationResult {
  let errorCode: Int
  let statistics: SimulationStatistics
  let trace: [SimulationStep]
}

private struct SimulationNode {
  let state: State
  let action: Action?
  let level: Int
}

private struct SimulationFailure {
  let code: Int
  let trace: [SimulationNode]
  let parameters: [String]?
  let showsBehavior: Bool
  var fatal: Bool = false
  var body: String? = nil
}

private enum SimulationTraceOutcome {
  case success([SimulationNode], Int)
  case failure(SimulationFailure)
}

/// Explores random behaviors with TLC's action, successor and retry selection.
final class Simulator {
  private let specification: Specification
  private let evaluator: Evaluator
  private let options: SimulationOptions
  private let reporter: Reporter
  private var statistics: SimulationStatistics
  private var initEvaluationError = false
  private var visitedStates: [State] = []
  private var live: Liveness? = nil

  init(_ specification: Specification, _ options: SimulationOptions, _ reporter: Reporter) {
    self.specification = specification
    evaluator = specification.evaluator
    self.options = options
    self.reporter = reporter
    statistics = SimulationStatistics(seed: options.seed, aril: options.aril)
    CheckSession.current.reseedRandomByState = false
  }

  func run() -> SimulationResult {
    if let code = checkAssumptions() {
      return SimulationResult(errorCode: code, statistics: statistics, trace: [])
    }
    if !specification.impliedTemporals.isEmpty || !specification.temporals.isEmpty {
      do {
        let checker = try Liveness(specification)
        live = checker
        reporter.report(Code.liveImplied, .none, [String(checker.branches)])
      } catch let error as ConfigError {
        reporter.error(error.code, error.parameters)
        return SimulationResult(errorCode: error.code, statistics: statistics, trace: [])
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
        return SimulationResult(errorCode: Code.general, statistics: statistics, trace: [])
      }
    }
    reporter.report(Code.modeSimulation, .none, [String(options.seed), "1", ""])
    let (initials, initialFailure) = findInitialStates()
    if statistics.generatedStates > 0 || !initEvaluationError {
      reporter.report(Code.computingInitProgress, .none, [String(statistics.generatedStates)])
    }
    if let initialFailure {
      let result = finishInitial(initialFailure)
      if initEvaluationError {
        reportProgress(number: 0)
        reportSummary()
      }
      return result
    }
    if statistics.generatedStates == 0 {
      return finishInitial(
        SimulationFailure(
          code: Code.noStatesSatisfyingInit, trace: [], parameters: nil, showsBehavior: false))
    }
    if initials.isEmpty {
      return finishInitial(
        SimulationFailure(
          code: Code.noStatesSatisfyingInitAndConstraint, trace: [], parameters: nil,
          showsBehavior: false))
    }
    let plural = initials.count == 1 ? "" : "s"
    reporter.report(Code.initGenerated1, .none, [String(initials.count), plural])
    if let name = options.constantPostconditions.first {
      return finishInitial(
        SimulationFailure(
          code: Code.configIdMustNotBeConstant, trace: [],
          parameters: ["post condition", name], showsBehavior: false))
    }
    var master = Randomization.JavaRandom(seed: options.seed)
    if options.aril > 0 {
      for _ in 0..<options.aril { _ = master.nextDouble() }
    }
    var random = Randomization.JavaRandom(seed: master.nextLong())
    let maxDepth = options.traceDepth == -1 ? Int.max : max(0, options.traceDepth)
    let initialAction = specification.initial.last
    var lastTrace: [SimulationNode] = [
      SimulationNode(state: initials[0], action: initialAction, level: 1)
    ]
    var simulationFailure: SimulationFailure?
    var continuedFailures: [SimulationFailure] = []
    var more = true
    while more {
      statistics.traces += 1
      switch simulateTrace(
        initials: initials, initialAction: initialAction, random: &random, maxDepth: maxDepth)
      {
      case .success(let nodes, let length):
        lastTrace = nodes
        recordTraceLength(length)
        if let code = checkLivenessTrace(nodes), code != 0 {
          reportProgress()
          reportSummary()
          reportProgress()
          return SimulationResult(
            errorCode: code, statistics: statistics, trace: visibleTrace(nodes))
        }
        if let behaviorFile = options.behaviorFile {
          writeBehaviorFile(nodes, prefix: behaviorFile, index: statistics.traces - 1)
        }
      case .failure(let failure):
        lastTrace = failure.trace
        if options.continuesAfterViolation && !failure.fatal {
          continuedFailures.append(failure)
        } else {
          simulationFailure = failure
          more = false
          continue
        }
      }
      more = statistics.traces < options.traceLimit
    }
    if !continuedFailures.isEmpty {
      for failure in continuedFailures {
        _ = printFailure(failure)
        reportProgress()
        reportSummary()
      }
      reportProgress()
      return SimulationResult(
        errorCode: continuedFailures.first?.code ?? 0, statistics: statistics,
        trace: visibleTrace(lastTrace))
    }
    if let failure = simulationFailure {
      _ = printFailure(failure)
      let progress = failure.code == Code.stateNotCompletelySpecifiedNext
        ? max(1, options.traceLimit) : statistics.traces
      if failure.code == Code.moduleValueJavaMethodOverride {
        reportProgress(number: progress)
        return SimulationResult(
          errorCode: failure.code, statistics: statistics, trace: visibleTrace(lastTrace))
      }
      reportProgress(number: progress)
      reportSummary()
      let postcondition = checkPostconditions()
      reportProgress(number: progress)
      let code = postcondition.map { combine(failure.code, $0) } ?? failure.code
      return SimulationResult(
        errorCode: code, statistics: statistics, trace: visibleTrace(lastTrace))
    }
    if let postcondition = checkPostconditions() {
      reportProgress()
      return SimulationResult(
        errorCode: postcondition, statistics: statistics, trace: visibleTrace(lastTrace))
    }
    if let possible = checkPossible() {
      reportProgress()
      return SimulationResult(
        errorCode: possible, statistics: statistics, trace: visibleTrace(lastTrace))
    }
    reportProgress()
    reportProgress()
    reportSummary()
    return SimulationResult(
      errorCode: 0, statistics: statistics, trace: visibleTrace(lastTrace))
  }


  private func checkLivenessTrace(_ nodes: [SimulationNode]) -> Int? {
    guard let live else { return nil }
    var states: [State] = []
    var indices: [UInt64: Int] = [:]
    var transitions: [[LiveStep]] = []
    var previous: Int?
    for node in nodes {
      let fingerprint = (try? node.state.getFingerprint()) ?? 0
      let index: Int
      if let existing = indices[fingerprint] {
        index = existing
      } else {
        index = states.count
        indices[fingerprint] = index
        states.append(node.state)
        transitions.append([])
      }
      if let previous {
        if previous == index {
          if !transitions[previous].contains(where: { $0.state == index && $0.action == nil }) {
            transitions[previous].append(LiveStep(index, nil))
          }
        } else if !transitions[previous].contains(where: {
          $0.state == index && $0.action === node.action
        }) {
          transitions[previous].append(LiveStep(index, node.action))
        }
      }
      previous = index
    }
    guard let witness = try? live.check(states, transitions, [0]) else { return nil }
    reporter.error(Code.temporalPropertyViolated, witness.names)
    reporter.error(Code.counterExample)
    for (offset, step) in witness.path.dropLast().enumerated() {
      let action = step.action ?? (offset == 0 ? nodes.first?.action : nil)
      let label = action.map { "<\($0.label)>" } ?? "<Initial predicate>"
      reporter.report(
        Code.statePrint2, .state,
        [String(offset + 1), label, describe(states[step.state])])
    }
    if let action = witness.path.last?.action {
      reporter.report(
        Code.backToState, reporter.isToolMode ? .state : .none,
        [String(witness.loop + 1), "<\(action.label)>"])
    } else {
      reporter.report(Code.statePrint3, .state, [String(witness.path.count)])
    }
    return Code.temporalPropertyViolated
  }

  private func checkPossible() -> Int? {
    guard !specification.possibleChecks.isEmpty else { return nil }
    var counts: [Int] = []
    var failed: [(name: String, location: String)] = []
    for (name, action) in specification.possibleChecks {
      var count = 0
      for state in visitedStates where (try? holds(action, state)) == true { count += 1 }
      counts.append(count)
      if count == 0 { failed.append((name, action.expression.location.description)) }
    }
    guard !failed.isEmpty else { return nil }
    reporter.line(
      "["
        + zip(specification.possibleChecks, counts).map { "\($0.0.name) |-> \($0.1)" }
        .joined(separator: ", ") + "]")
    for (name, location) in failed {
      reporter.error(Code.possibleUnwitnessed, [name, location])
    }
    return Code.possibleUnwitnessed
  }

  private func finishInitial(_ failure: SimulationFailure) -> SimulationResult {
    let trace = printFailure(failure)
    _ = checkPostconditions()
    return SimulationResult(errorCode: failure.code, statistics: statistics, trace: trace)
  }

  private func combine(_ first: Int, _ second: Int) -> Int {
    ExitStatus.get(for: second) > ExitStatus.get(for: first) ? second : first
  }

  private func findInitialStates() -> ([State], SimulationFailure?) {
    var initials: [State] = []
    var failure: SimulationFailure?
    var incomplete: State?
    do {
      try evaluator.forEachInitialState(
        specification.initial, variableCount: specification.module.variables.count
      ) { state in
        self.statistics.generatedStates += 1
        guard state.isComplete else {
          failure = SimulationFailure(
            code: Code.stateNotCompletelySpecifiedInitial,
            trace: [SimulationNode(state: state, action: self.specification.initial.last, level: 1)],
            parameters: [self.describe(state)], showsBehavior: false)
          incomplete = state
          return false
        }
        do {
          for (name, invariant) in self.specification.invariants {
            guard try self.holds(invariant, state) else {
              failure = SimulationFailure(
                code: Code.invariantViolatedInitial,
                trace: [
                  SimulationNode(
                    state: state, action: self.specification.initial.last, level: 1)
                ],
                parameters: [name, self.describe(state)], showsBehavior: false)
              incomplete = state
              return false
            }
          }
          for (name, property) in self.specification.impliedInitials {
            guard try self.holds(property, state) else {
              failure = SimulationFailure(
                code: Code.propertyViolatedInitial,
                trace: [
                  SimulationNode(
                    state: state, action: self.specification.initial.last, level: 1)
                ],
                parameters: [name, self.describe(state)], showsBehavior: false)
              incomplete = state
              return false
            }
          }
          if try self.isInModel(state) {
            initials.append(state)
          }
        } catch {
          self.initEvaluationError = true
          let body = "While working on the initial state:\n\(self.describe(state))\(self.nestedText(error))"
          failure = SimulationFailure(
            code: Code.initialState,
            trace: [
              SimulationNode(state: state, action: self.specification.initial.last, level: 1)
            ],
            parameters: nil, showsBehavior: false, fatal: true, body: body)
          incomplete = state
          return false
        }
        return true
      }
    } catch {
      if incomplete == nil {
        initEvaluationError = true
        failure = SimulationFailure(
          code: Code.general, trace: [], parameters: nil, showsBehavior: false, fatal: true,
          body: unexpectedExceptionBody(error))
      }
    }
    return (initials, failure)
  }


  private func writeBehaviorFile(_ nodes: [SimulationNode], prefix: String, index: Int) {
    let name = "\(prefix)_0_\(index)"
    var text = "---------------- MODULE \(name) -----------------\n"
    for (position, step) in visibleTrace(nodes).enumerated() {
      if let action = step.action { text += "\\* <\(action.label)>\n" }
      text += "STATE_\(position + 1) == \n\(describe(step.state))\n\n"
    }
    text += "=================================================\n"
    try? text.write(toFile: name, atomically: true, encoding: .utf8)
  }


  private func describeChanges(from previous: State, to current: State) -> String {
    let variables = specification.module.variables
    let prefix = variables.count == 1 ? "" : "/\\ "
    var lines: [String] = []
    for variable in variables {
      let before = previous[variable]
      let after = current[variable]
      let equal: Bool
      if let before, let after {
        equal = (try? before.isEqual(to: after)) ?? false
      } else {
        equal = before == nil && after == nil
      }
      if !equal {
        lines.append("\(prefix)\(variable.name) = \(after?.printed ?? "null")\n")
      }
    }
    return lines.isEmpty ? describe(current) : lines.joined()
  }

  private func nestedText(_ error: Error) -> String {
    if let error = error as? EvaluationError, error.isFromModule {
      return "\(error.code):0 \(reporter.format(error.code, error.parameters ?? []))"
    }
    return "1000:0 \(Self.describe(error))"
  }

  private func unexpectedExceptionBody(_ error: Error) -> String {
    """
    TLC threw an unexpected exception.
    This was probably caused by an error in the spec or model.
    See the User Output or TLC Console for clues to what happened.
    The exception was a tlc2.tool.EvalException
    :
    \(nestedText(error))
    """
  }

  private func simulateTrace(
    initials: [State], initialAction: Action?, random: inout Randomization.JavaRandom, maxDepth: Int
  ) -> SimulationTraceOutcome {
    let initialIndex = Int(random.nextDouble() * Double(initials.count))
    var currentState = initials[initialIndex]
    visitedStates.append(currentState)
    var currentLevel = 1
    var nodes = [
      SimulationNode(state: currentState, action: initialAction, level: currentLevel)
    ]
    var step = 0
    while step < maxDepth {
      let actions = specification.actions
      guard !actions.isEmpty else {
        if options.checksDeadlock {
          return .failure(
            SimulationFailure(
              code: Code.deadlockReached, trace: nodes, parameters: nil, showsBehavior: true))
        }
        break
      }
      var actionIndex = Int(random.nextDouble() * Double(actions.count))
      let prime = random.nextPrime()
      var candidates: [State] = []
      var chosenAction: Action?
      for _ in 0..<actions.count {
        let action = actions[actionIndex]
        var produced: [State] = []
        var failure: SimulationFailure?
        do {
          try evaluator.forEachSuccessor(of: currentState, action) { state in
            guard state.isComplete else {
              failure = SimulationFailure(
                code: Code.stateNotCompletelySpecifiedNext,
                trace: nodes + [
                  SimulationNode(state: state, action: action, level: currentLevel + 1)
                ],
                parameters: self.incompleteParameters(action, state), showsBehavior: true,
                fatal: true)
              return false
            }
            self.statistics.generatedStates += 1
            let nextTrace = nodes + [
              SimulationNode(state: state, action: action, level: currentLevel + 1)
            ]
            for (name, invariant) in self.specification.invariants {
              let valid: Bool
              do {
                valid = try self.holds(invariant, state)
              } catch {
                failure = SimulationFailure(
                  code: Code.invariantEvaluationFailed, trace: nextTrace, parameters: nil,
                  showsBehavior: true, fatal: true,
                  body: "Evaluating invariant \(name) failed.\n\(self.nestedText(error))")
                return false
              }
              guard valid else {
                failure = SimulationFailure(
                  code: Code.invariantViolatedBehavior, trace: nextTrace, parameters: [name],
                  showsBehavior: true)
                return false
              }
            }
            for (name, property) in self.specification.impliedActions {
              let valid: Bool
              do {
                valid = try self.holds(property, currentState, state)
              } catch {
                failure = SimulationFailure(
                  code: Code.actionPropertyEvaluationFailed, trace: nextTrace, parameters: nil,
                  showsBehavior: true, fatal: true,
                  body: "Evaluating action property \(name) failed.\n\(self.nestedText(error))")
                return false
              }
              guard valid else {
                failure = SimulationFailure(
                  code: Code.actionPropertyViolatedBehavior, trace: nextTrace, parameters: [name],
                  showsBehavior: true)
                return false
              }
            }
            do {
              if try self.isInModel(state) && self.isInActions(currentState, state) {
                produced.append(state)
              }
            } catch {
              failure = SimulationFailure(
                code: Code.general, trace: nextTrace, parameters: nil, showsBehavior: true,
                fatal: true, body: self.unexpectedExceptionBody(error))
              return false
            }
            return true
          }
        } catch {
          let trace = nodes + [
            SimulationNode(state: currentState, action: action, level: currentLevel)
          ]
          if let error = error as? EvaluationError,
            error.code == Code.moduleValueJavaMethodOverride
          {
            return .failure(
              SimulationFailure(
                code: error.code, trace: trace, parameters: nil, showsBehavior: true, fatal: true,
                body: reporter.format(error.code, error.parameters ?? [])))
          }
          return .failure(
            SimulationFailure(
              code: Code.general, trace: trace, parameters: nil, showsBehavior: true, fatal: true,
              body: unexpectedExceptionBody(error)))
        }
        if let failure { return .failure(failure) }
        if !produced.isEmpty {
          candidates = produced
          chosenAction = action
          break
        }
        actionIndex = (actionIndex + prime) % actions.count
      }
      if candidates.isEmpty {
        if options.checksDeadlock {
          return .failure(
            SimulationFailure(
              code: Code.deadlockReached, trace: nodes, parameters: nil, showsBehavior: true))
        }
        break
      }
      let chosenIndex = Int(random.nextDouble() * Double(candidates.count))
      currentState = candidates[chosenIndex]
      visitedStates.append(currentState)
      currentLevel += 1
      nodes.append(
        SimulationNode(state: currentState, action: chosenAction, level: currentLevel))
      step += 1
    }
    return .success(nodes, min(maxDepth, currentLevel))
  }

  private func evaluationFailure(_ error: Error, trace: [SimulationNode]) -> SimulationFailure {
    simulationFailure(error, trace: trace)
  }

  private func simulationFailure(_ error: Error, trace: [SimulationNode]) -> SimulationFailure {
    if let error = error as? EvaluationError {
      return SimulationFailure(
        code: error.isFromModule ? error.code : Code.general, trace: trace,
        parameters: error.isFromModule ? (error.parameters ?? []) : [error.message],
        showsBehavior: !trace.isEmpty, fatal: true)
    }
    return SimulationFailure(
      code: Code.general, trace: trace, parameters: [Self.describe(error)],
      showsBehavior: !trace.isEmpty, fatal: true)
  }

  private func printFailure(_ failure: SimulationFailure) -> [SimulationStep] {
    if let body = failure.body {
      reporter.line(reporter.wrap(failure.code, .error, body))
    } else if let parameters = failure.parameters {
      reporter.error(failure.code, parameters)
    } else {
      reporter.error(failure.code)
    }
    let trace = visibleTrace(failure.trace)
    if failure.showsBehavior {
      if options.traceDepth == -1, let last = failure.trace.last {
        reporter.report(Code.errorState, .none)
        reporter.report(Code.statePrint1, .state, ["", describe(last.state)])
      } else {
        reporter.error(Code.behaviorUpToThisPoint)
        for (number, step) in trace.enumerated() {
          let label = step.action.map { "<\($0.label)>" } ?? "<Initial predicate>"
          let text: String
          if options.diffTrace, number > 0 {
            text = describeChanges(from: trace[number - 1].state, to: step.state)
          } else {
            text = describe(step.state)
          }
          reporter.report(
            Code.statePrint2, .state, [String(number + 1), label, text])
        }
      }
    }
    return trace
  }

  private func reportProgress(number: Int? = nil) {
    reporter.report(
      Code.progressSimulation, .none,
      [
        String(statistics.generatedStates), String(number ?? max(1, statistics.traces)), "0",
        "0", "0",
      ])
  }

  private func reportSummary() {
    reporter.report(
      Code.statsSimu, .none,
      [String(statistics.generatedStates), String(options.seed), String(options.aril)])
  }

  private func recordTraceLength(_ length: Int) {
    let delta = Double(length) - statistics.levelMean
    let divisor = Double(max(statistics.traces, 1))
    statistics.levelMean += Double(Int(delta / divisor))
    statistics.levelM2 += delta * (Double(length) - statistics.levelMean)
  }

  private func visibleTrace(_ nodes: [SimulationNode]) -> [SimulationStep] {
    var result: [SimulationStep] = []
    var previous: State?
    for node in nodes {
      if let previous, sameState(previous, node.state) { continue }
      result.append(SimulationStep(state: node.state, action: node.action, level: node.level))
      previous = node.state
    }
    return result
  }

  private func sameState(_ left: State, _ right: State) -> Bool {
    guard left.values.count == right.values.count else { return false }
    for (first, second) in zip(left.values, right.values) {
      guard let first, let second else { return false }
      guard let equal = try? first.isEqual(to: second), equal else { return false }
    }
    return true
  }

  private func holds(_ action: Action, _ state: State, _ next: State? = nil) throws -> Bool {
    try evaluator.evaluateBoolean(
      action.expression, action.context, state, next ?? State(count: state.values.count)
    ) { _ in
      EvaluationError(Code.expectedValue, ["boolean", action.expression.location.description])
    }
  }

  private func isInModel(_ state: State) throws -> Bool {
    for constraint in specification.constraints {
      guard try holds(Action(constraint.body, nil, constraint), state) else { return false }
    }
    return true
  }

  private func isInActions(_ state: State, _ next: State) throws -> Bool {
    for constraint in specification.actionConstraints {
      guard try holds(Action(constraint.body, nil, constraint), state, next) else { return false }
    }
    return true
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

  private func incompleteParameters(_ action: Action, _ state: State) -> [String] {
    let missing = specification.module.variables.filter { state[$0] == nil }.map(\.name)
    let verb = missing.count > 1 ? "s are" : " is"
    var parameters = [verb, missing.joined(separator: ", ")]
    if specification.actions.count > 1 {
      parameters.insert(action.definition?.name ?? "Action", at: 0)
    }
    return parameters
  }

  private func describe(_ state: State) -> String {
    let variables = specification.module.variables
    let prefix = variables.count == 1 ? "" : "/\\ "
    return variables.map { variable in
      "\(prefix)\(variable.name) = \(state[variable]?.printed ?? "null")\n"
    }.joined()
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
}


