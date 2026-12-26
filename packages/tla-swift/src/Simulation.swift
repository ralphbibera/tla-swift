import Foundation

/// The options TLC's `-simulate` accepts for one worker.
public struct SimulationOptions {
  public var seed: Int64 = 0
  public var traceDepth: Int = 100
  public var traceLimit: Int = Int.max
  public var aril: Int = 0
  public var checksDeadlock: Bool = true

  public init(
    seed: Int64 = 0, traceDepth: Int = 100, traceLimit: Int = Int.max, aril: Int = 0,
    checksDeadlock: Bool = true
  ) {
    self.seed = seed
    self.traceDepth = traceDepth
    self.traceLimit = traceLimit
    self.aril = aril
    self.checksDeadlock = checksDeadlock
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

/// `java.util.Random`, including the seed scrambling and signed `nextLong` TLC inherits.
struct SimulationRandom {
  private static let multiplier: UInt64 = 0x5_DEEC_E66D
  private static let mask: UInt64 = (1 << 48) - 1
  private static let primes: [Int] = {
    let lower = 1_277_011
    let upper = 1_295_953
    let count = upper - lower + 1
    var isPrime = [Bool](repeating: true, count: count)
    var divisor = 2
    while divisor * divisor <= upper {
      var multiple = max(divisor * divisor, ((lower + divisor - 1) / divisor) * divisor)
      while multiple <= upper {
        isPrime[multiple - lower] = false
        multiple += divisor
      }
      divisor += 1
    }
    var result: [Int] = []
    result.reserveCapacity(1341)
    for offset in 0..<count where isPrime[offset] { result.append(lower + offset) }
    return result
  }()

  private var state: UInt64

  init(seed: Int64) {
    state = (UInt64(bitPattern: seed) ^ Self.multiplier) & Self.mask
  }

  private mutating func nextBits(_ bits: Int) -> UInt32 {
    state = (state &* Self.multiplier &+ 0xB) & Self.mask
    return UInt32(truncatingIfNeeded: state >> UInt64(48 - bits))
  }

  mutating func nextDouble() -> Double {
    let high = UInt64(nextBits(26))
    let low = UInt64(nextBits(27))
    return Double((high << 27) | low) * (1.0 / 9_007_199_254_740_992.0)
  }

  mutating func nextLong() -> Int64 {
    let high = Int64(Int32(bitPattern: nextBits(32)))
    let low = Int64(Int32(bitPattern: nextBits(32)))
    return (high << 32) &+ low
  }

  mutating func nextPrime() -> Int {
    var index = Self.primes.count
    while index == Self.primes.count {
      index = Int(nextDouble() * Double(Self.primes.count))
    }
    return Self.primes[index]
  }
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

  init(_ specification: Specification, _ options: SimulationOptions, _ reporter: Reporter) {
    self.specification = specification
    evaluator = specification.evaluator
    self.options = options
    self.reporter = reporter
    statistics = SimulationStatistics(seed: options.seed, aril: options.aril)
  }

  func run() -> SimulationResult {
    if let code = checkAssumptions() {
      return SimulationResult(errorCode: code, statistics: statistics, trace: [])
    }
    reporter.report(Code.modeSimulation, .none, [String(options.seed), "1", ""])
    let (initials, initialFailure) = findInitialStates()
    reporter.report(Code.computingInitProgress, .none, [String(statistics.generatedStates)])
    if let initialFailure {
      return finish(initialFailure, reportsSummary: true)
    }
    if statistics.generatedStates == 0 {
      return finish(
        SimulationFailure(
          code: Code.noStatesSatisfyingInit, trace: [], parameters: nil, showsBehavior: false),
        reportsSummary: true)
    }
    if initials.isEmpty {
      return finish(
        SimulationFailure(
          code: Code.noStatesSatisfyingInitAndConstraint, trace: [], parameters: nil,
          showsBehavior: false),
        reportsSummary: true)
    }
    let plural = initials.count == 1 ? "" : "s"
    reporter.report(Code.initGenerated1, .none, [String(initials.count), plural])

    var master = SimulationRandom(seed: options.seed)
    if options.aril > 0 {
      for _ in 0..<options.aril { _ = master.nextDouble() }
    }
    var random = SimulationRandom(seed: master.nextLong())
    let maxDepth = options.traceDepth == -1 ? Int.max : max(0, options.traceDepth)
    let initialAction = specification.initial.last
    var lastTrace: [SimulationNode] = [
      SimulationNode(state: initials[0], action: initialAction, level: 1)
    ]
    var more = true
    while more {
      statistics.traces += 1
      switch simulateTrace(
        initials: initials, initialAction: initialAction, random: &random, maxDepth: maxDepth)
      {
      case .success(let nodes, let length):
        lastTrace = nodes
        recordTraceLength(length)
      case .failure(let failure):
        return finish(failure, reportsSummary: true)
      }
      more = statistics.traces < options.traceLimit
    }
    if let postcondition = checkPostconditions() {
      reporter.report(
        Code.statsSimu, .none,
        [String(statistics.generatedStates), String(options.seed), String(options.aril)])
      return SimulationResult(
        errorCode: postcondition, statistics: statistics, trace: visibleTrace(lastTrace))
    }
    reportSummary()
    return SimulationResult(
      errorCode: 0, statistics: statistics, trace: visibleTrace(lastTrace))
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
          if try self.isInModel(state) {
            initials.append(state)
          }
        } catch {
          failure = self.evaluationFailure(error, trace: [
            SimulationNode(state: state, action: self.specification.initial.last, level: 1)
          ])
          incomplete = state
          return false
        }
        return true
      }
    } catch {
      if incomplete == nil {
        failure = evaluationFailure(error, trace: [])
      }
    }
    return (initials, failure)
  }

  private func simulateTrace(
    initials: [State], initialAction: Action?, random: inout SimulationRandom, maxDepth: Int
  ) -> SimulationTraceOutcome {
    let initialIndex = Int(random.nextDouble() * Double(initials.count))
    var currentState = initials[initialIndex]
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
                parameters: self.incompleteParameters(action, state), showsBehavior: true)
              return false
            }
            self.statistics.generatedStates += 1
            do {
              for (name, invariant) in self.specification.invariants {
                guard try self.holds(invariant, state) else {
                  failure = SimulationFailure(
                    code: Code.invariantViolatedBehavior,
                    trace: nodes + [
                      SimulationNode(state: state, action: action, level: currentLevel + 1)
                    ],
                    parameters: [name], showsBehavior: true)
                  return false
                }
              }
              for (name, property) in self.specification.impliedActions {
                guard try self.holds(property, currentState, state) else {
                  failure = SimulationFailure(
                    code: Code.actionPropertyViolatedBehavior,
                    trace: nodes + [
                      SimulationNode(state: state, action: action, level: currentLevel + 1)
                    ],
                    parameters: [name], showsBehavior: true)
                  return false
                }
              }
              if try self.isInModel(state) && self.isInActions(currentState, state) {
                produced.append(state)
              }
            } catch {
              failure = self.evaluationFailure(
                error,
                trace: nodes + [
                  SimulationNode(state: state, action: action, level: currentLevel + 1)
                ])
              return false
            }
            return true
          }
        } catch {
          return .failure(
            evaluationFailure(
              error,
              trace: nodes + [SimulationNode(state: currentState, action: action, level: currentLevel)]
            ))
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
        showsBehavior: !trace.isEmpty)
    }
    return SimulationFailure(
      code: Code.general, trace: trace, parameters: [Self.describe(error)],
      showsBehavior: !trace.isEmpty)
  }

  private func finish(_ failure: SimulationFailure, reportsSummary: Bool) -> SimulationResult {
    if let parameters = failure.parameters {
      reporter.error(failure.code, parameters)
    } else {
      reporter.error(failure.code)
    }
    let trace = visibleTrace(failure.trace)
    if failure.showsBehavior {
      reporter.error(Code.behaviorUpToThisPoint)
      for (number, step) in trace.enumerated() {
        let label = step.action.map { "<\($0.label)>" } ?? "<Initial predicate>"
        reporter.report(
          Code.statePrint2, .state, [String(number + 1), label, describe(step.state)])
      }
    }
    if reportsSummary { reportSummary() }
    return SimulationResult(errorCode: failure.code, statistics: statistics, trace: trace)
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


