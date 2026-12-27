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
  public var scheduler: String = "random"
  public var actionStatistics: ActionStatistics? = nil
  public var mode: String = "simulate"
  public var coverage: Int? = nil

  public init(
    seed: Int64 = 0, traceDepth: Int = 100, traceLimit: Int = Int.max, aril: Int = 0,
    checksDeadlock: Bool = true, continuesAfterViolation: Bool = false,
    behaviorFile: String? = nil, constantPostconditions: [String] = [],
    diffTrace: Bool = false, scheduler: String = "random",
    actionStatistics: ActionStatistics? = nil, mode: String = "simulate",
    coverage: Int? = nil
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
    self.scheduler = scheduler
    self.actionStatistics = actionStatistics
    self.mode = mode
    self.coverage = coverage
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

private enum SimulationSchedulerKind: String {
  case random, rl, rlaction
}

private enum SimulationSchedulerKey: Hashable {
  case state(UInt64)
  case action(Int)
}

private final class SimulationScheduler {
  private static let alpha = 0.3
  private static let gamma = 0.7
  private static let fallbackReward = -10.0

  private let kind: SimulationSchedulerKind
  private let actions: [Action]
  private let evaluator: Evaluator
  private let reward: OperatorDefinition?
  private var actionIndices: [ObjectIdentifier: Int] = [:]
  private var qualities: [[SimulationSchedulerKey: Double]]

  init(
    kind: String, actions: [Action], evaluator: Evaluator, reward: OperatorDefinition?
  ) {
    self.kind = SimulationSchedulerKind(rawValue: kind) ?? .random
    self.actions = actions
    self.evaluator = evaluator
    self.reward = reward
    qualities = Array(repeating: [:], count: actions.count)
    for (index, action) in actions.enumerated() {
      actionIndices[ObjectIdentifier(action)] = index
    }
  }

  private func actionIndex(_ action: Action?) -> Int {
    guard let action, let index = actionIndices[ObjectIdentifier(action)] else { return -1 }
    return index
  }

  private func key(state: State, action: Action?) -> SimulationSchedulerKey {
    switch kind {
    case .rl: return .state((try? state.getFingerprint()) ?? 0)
    case .rlaction: return .action(actionIndex(action))
    case .random: return .state(0)
    }
  }

  private func evaluatedReward(previous: State?, next: State) throws -> Double {
    guard let reward else { return Self.fallbackReward }
    let value = try evaluator.evaluate(reward.body, nil, previous, next)
    guard case .integer(let number) = value else {
      throw EvaluationError(Code.expectedValue, ["integer", reward.body.location.description])
    }
    return Double(number)
  }

  func getNextActionIndex(for node: SimulationNode, random: inout Randomization.JavaRandom) -> Int {
    if kind == .random || actions.isEmpty {
      return Int(random.nextDouble() * Double(actions.count))
    }
    let qualityKey = key(state: node.state, action: node.action)
    for index in qualities.indices where qualities[index][qualityKey] == nil {
      qualities[index][qualityKey] = 0
    }
    let weights = qualities.indices.map { exp(qualities[$0][qualityKey] ?? 0) }
    let total = weights.reduce(0, +)
    let ranked = weights.enumerated().map { (index: $0.offset, weight: $0.element / total) }
      .sorted { left, right in
        if left.weight == right.weight { return left.index < right.index }
        return left.weight > right.weight
      }
    let threshold = random.nextDouble()
    var cumulative = 0.0
    for item in ranked {
      cumulative += item.weight
      if cumulative >= threshold { return item.index }
    }
    return ranked.last?.index ?? 0
  }

  func markDisabled(
    _ index: Int, for node: SimulationNode, previous: State?
  ) throws {
    if kind == .random { return }
    if kind == .rlaction { _ = try evaluatedReward(previous: previous, next: node.state) }
    qualities[index][key(state: node.state, action: node.action)] = -Double.greatestFiniteMagnitude
  }

  func learnTrace(_ nodes: [SimulationNode]) throws {
    guard kind == .rl, nodes.count > 1 else { return }
    for position in stride(from: nodes.count - 1, through: 1, by: -1) {
      let node = nodes[position]
      let qualityKey = key(state: node.state, action: node.action)
      let maxQuality = qualities.map { $0[qualityKey] ?? -Double.greatestFiniteMagnitude }.max()
        ?? -Double.greatestFiniteMagnitude
      let index = actionIndex(node.action)
      guard index >= 0 else { continue }
      let predecessorKey = key(state: nodes[position - 1].state, action: nodes[position - 1].action)
      let previous = qualities[index][predecessorKey] ?? 0
      let rewardValue = try evaluatedReward(
        previous: nodes[position - 1].state, next: node.state)
      qualities[index][predecessorKey] =
        (1 - Self.alpha) * previous + Self.alpha * (rewardValue + Self.gamma * maxQuality)
    }
  }
}

private struct SimulationFailure {
  let code: Int
  let trace: [SimulationNode]
  let parameters: [String]?
  let showsBehavior: Bool
  var fatal: Bool = false
  var body: String? = nil
  var skipsSummary: Bool = false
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
  private var reportedInitProgress = false
  private var visitedStates: [State] = []
  private var live: LiveLivenessChecker? = nil
  private var actionFlowActions: [ActionFlowAction] = []
  private var initActionCount = 0
  private var actionFlowStats: [Double] = []
  private let scheduler: SimulationScheduler
  private let coverage: Coverage?
  private var periodicReported = false
  private var diffTraceFailureCode: Int?
  private(set) var periodicFailureCode: Int?
  private var coverageNodes: [CoverageKind: [ObjectIdentifier: Int]] = [:]

  init(_ specification: Specification, _ options: SimulationOptions, _ reporter: Reporter) {
    self.specification = specification
    evaluator = specification.evaluator
    self.options = options
    self.reporter = reporter
    statistics = SimulationStatistics(seed: options.seed, aril: options.aril)
    scheduler = SimulationScheduler(
      kind: options.scheduler, actions: specification.actions, evaluator: evaluator,
      reward: specification.rlReward)
    let session = CheckSession.current
    session.reseedRandomByState = false
    session.configMode = options.mode
    session.shouldStop = false
    session.isStopped = false
    session.currentAction = nil
    session.pendingDeferred = nil
    session.isSimulation = true
    session.simulationTraceProvider = nil
    session.checkDeadlock = options.checksDeadlock
    let fieldOrder = [
      "behavior", "install", "mode", "deadlock", "seed", "worker", "traces", "id", "actions",
      "duration", "generated", "distinct", "retries", "distinctvalues", "depth", "aril",
      "sched", "levelmean", "levelvariance",
    ]
    for field in fieldOrder { _ = InternedString.get(field) }
    let depth = options.traceDepth == -1 || options.traceDepth == Int(Int32.max)
      ? -1 : options.traceDepth
    let traces = Int32(truncatingIfNeeded: options.traceLimit)
    let fields: [(String, Value)] = [
      ("install", .string("unknown")),
      ("mode", .string(options.mode)),
      ("deadlock", .bool(options.checksDeadlock)),
      ("seed", .string(String(options.seed))),
      ("worker", .integer(1)),
      ("traces", .integer(traces)),
      ("depth", .integer(Int32(depth))),
      ("aril", .string(String(options.aril))),
      ("sched", .string(options.scheduler)),
    ]
    session.simulationConfigValue = .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map(\.1),
        isNormalized: false))
    session.simulationBehaviorActions = []
    session.simulationTraces = 0
    session.simulationLevelMean = 0
    session.simulationLevelVariance = 0
    session.counterexampleRecord = nil
    if options.coverage != nil {
      let coverage = Coverage(module: specification.module)
      self.coverage = coverage
      evaluator.coverage = coverage
      coverage.tree.countsCost = false
      coverageNodes = registerCoverageRelations(specification, coverage)
    } else {
      coverage = nil
    }
  }

  private func coverageNode(_ kind: CoverageKind, _ expression: Expression) -> Int? {
    coverageNodes[kind]?[ObjectIdentifier(expression)]
  }

  func run() -> SimulationResult {
    if options.actionStatistics != nil {
      let initialActions = specification.initial
      let actions = initialActions + specification.actions
      initActionCount = initialActions.count
      actionFlowActions = actions.map(actionFlowAction)
      actionFlowStats = [Double](repeating: 0, count: actions.count * actions.count)
    }
    if let code = checkAssumptions() {
      return SimulationResult(errorCode: code, statistics: statistics, trace: [])
    }
    if !specification.impliedTemporals.isEmpty || !specification.temporals.isEmpty {
      do {
        let properties = specification.impliedTemporals.map {
          LiveTemporalProperty(name: $0.name, expression: $0.action.expression, context: $0.action.context)
        }
        let temporals = specification.temporals.map {
          LiveTemporalProperty(name: $0.name, expression: $0.action.expression, context: $0.action.context)
        }
        let checker = try LiveLivenessChecker(
          properties: properties, temporals: temporals, spec: specification,
          allowsEmptySolutions: true)
        live = checker
        if !checker.solutions.isEmpty {
          reporter.report(Code.liveImplied, .none, [String(checker.solutions.count)])
        }
      } catch let error as ConfigError {
        reporter.error(error.code, error.parameters)
        return SimulationResult(errorCode: error.code, statistics: statistics, trace: [])
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
        return SimulationResult(errorCode: Code.general, statistics: statistics, trace: [])
      }
    }
    let (initials, initialFailure) = findInitialStates()
    if !reportedInitProgress && (statistics.generatedStates > 0 || !initEvaluationError) {
      reporter.report(Code.computingInitProgress, .none, [String(statistics.generatedStates)])
      reportedInitProgress = true
    }
    if let initialFailure {
      let trace = printFailure(initialFailure)
      setCounterexample(initialFailure.trace)
      do {
        try specification.resolvePostconditions()
      } catch let error as ConfigError {
        reporter.error(error.code, error.parameters)
        return SimulationResult(errorCode: 255, statistics: statistics, trace: trace)
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
        return SimulationResult(errorCode: 255, statistics: statistics, trace: trace)
      }
      _ = checkPostconditions()
      if initEvaluationError {
        reportSummary()
      }
      return SimulationResult(
        errorCode: initialFailure.code, statistics: statistics, trace: trace)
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
    reporter.report(Code.initGenerated1, .none, [String(initials.count), ""])
    do {
      try specification.resolvePostconditions()
    } catch let error as ConfigError {
      reporter.error(error.code, error.parameters)
      return SimulationResult(errorCode: error.code, statistics: statistics, trace: [])
    } catch {
      reporter.error(Code.general, [Self.describe(error)])
      return SimulationResult(errorCode: Code.general, statistics: statistics, trace: [])
    }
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
    let isUnboundedDepth =
      options.traceDepth == -1 || options.traceDepth == Int(Int32.max)
    let maxDepth = isUnboundedDepth ? Int.max : max(0, options.traceDepth)
    let initialAction = specification.initial.last
    var lastTrace: [SimulationNode] = [
      SimulationNode(state: initials[0], action: initialAction, level: 1)
    ]
    var simulationFailure: SimulationFailure?
    var continuedFailures: [SimulationFailure] = []
    let workerCount = max(1, Int(CheckSession.current.configWorker))
    let initialRegisters = CheckSession.current.registers
    let initialNamed = CheckSession.current.namedRegisters
    var workerRegisters = Array(repeating: initialRegisters, count: workerCount)
    var workerNamed = Array(repeating: initialNamed, count: workerCount)
    let traceLimit: Int
    if workerCount > 1, options.traceLimit != Int.max,
      options.traceLimit <= Int.max / workerCount
    {
      traceLimit = options.traceLimit * workerCount
    } else {
      traceLimit = options.traceLimit
    }
    func selectWorker(_ index: Int) {
      let session = CheckSession.current
      session.simulationWorker = Int32(index)
      session.registers = workerRegisters[index]
      session.namedRegisters = workerNamed[index]
      if workerCount > 1 {
        let other = (index + 1) % workerCount
        session.idleRegisters = workerRegisters[other]
        session.idleNamedRegisters = workerNamed[other]
      }
    }
    var more = true
    while more {
      statistics.traces += 1
      let workerIndex = workerCount > 1 ? (statistics.traces - 1) % workerCount : 0
      selectWorker(workerIndex)
      let session = CheckSession.current
      session.simulationTraces = statistics.traces
      session.diameter = statistics.traces
      session.generated = statistics.generatedStates
      session.simulationLevelMean = Int(statistics.levelMean)
      session.simulationLevelVariance = Int(
        statistics.levelM2 / Double(max(statistics.traces, 1)))
      let traceResult = simulateTrace(
        initials: initials, initialAction: initialAction, random: &random, maxDepth: maxDepth)
      workerRegisters[workerIndex] = CheckSession.current.registers
      workerNamed[workerIndex] = CheckSession.current.namedRegisters
      switch traceResult {
      case .success(let nodes, let length):
        lastTrace = nodes
        recordTraceLength(length)
        if let code = checkLivenessTrace(nodes), code != 0 {
          if let failure = simulationFailure {
            _ = printFailure(failure)
            if !failure.skipsSummary { reportSummary() }
          }
          if code == Code.general {
            return SimulationResult(
              errorCode: diffTraceFailureCode ?? simulationFailure?.code ?? code,
              statistics: statistics, trace: visibleTrace(nodes))
          }
          reportSummary()
          reportProgress()
          return SimulationResult(
            errorCode: diffTraceFailureCode ?? simulationFailure?.code ?? code,
            statistics: statistics, trace: visibleTrace(nodes))
        }
        do {
          try scheduler.learnTrace(nodes)
        } catch {
          let failure = schedulerFailure(error, trace: nodes)
          simulationFailure = failure
          more = false
          continue
        }
        if let behaviorFile = options.behaviorFile,
          !writeBehaviorFile(nodes, prefix: behaviorFile, index: statistics.traces - 1)
        {
          let name = "\(behaviorFile)_0_\(statistics.traces - 1)"
          reporter.line("Error: Unable to write to file \(name)")
          let failure = SimulationFailure(
            code: Code.general, trace: nodes, parameters: nil, showsBehavior: true, fatal: true,
            body: unexpectedExceptionBody(
              NSError(domain: NSPOSIXErrorDomain, code: 2, userInfo: [
                NSLocalizedDescriptionKey: "\(name) (No such file or directory)"
              ]), runtimeException: false))
          _ = printFailure(failure)
          reportProgress()
          return SimulationResult(
            errorCode: Code.general, statistics: statistics, trace: visibleTrace(nodes))
        }
      case .failure(let failure):
        lastTrace = failure.trace
        if live != nil, failure.code != Code.temporalPropertyViolated {
          if simulationFailure == nil { simulationFailure = failure }
        } else if options.continuesAfterViolation && !failure.fatal {
          continuedFailures.append(failure)
        } else {
          simulationFailure = failure
          more = false
          continue
        }
      }
      more = statistics.traces < traceLimit
    }
    if workerCount > 1 { selectWorker(0) }
    if !continuedFailures.isEmpty {
      for failure in continuedFailures {
        _ = printFailure(failure)
        if !failure.skipsSummary { reportSummary() }
      }
      setCounterexample(lastTrace)
      let postcondition = checkPossible() ?? checkPostconditions()
      reportProgress()
      return SimulationResult(
        errorCode: diffTraceFailureCode ?? postcondition ?? continuedFailures.first?.code ?? 0,
        statistics: statistics, trace: visibleTrace(lastTrace))
    }
    if let failure = simulationFailure {
      _ = printFailure(failure)
      let progress = failure.code == Code.stateNotCompletelySpecifiedNext
        ? max(1, options.traceLimit) : statistics.traces
      if failure.code == Code.moduleValueJavaMethodOverride || failure.skipsSummary {
        reportProgress(number: progress)
        return SimulationResult(
          errorCode: failure.code, statistics: statistics, trace: visibleTrace(lastTrace))
      }
      reportSummary(progress: progress)
      setCounterexample(failure.trace)
      let postcondition = checkPostconditions()
      reportProgress(number: progress)
      let code = diffTraceFailureCode
        ?? postcondition.map { combine(failure.code, $0) } ?? failure.code
      return SimulationResult(
        errorCode: code, statistics: statistics, trace: visibleTrace(lastTrace))
    }
    setCounterexample(lastTrace)
    if workerCount > 1 { selectWorker(0) }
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
    reportSummary()
    return SimulationResult(
      errorCode: 0, statistics: statistics, trace: visibleTrace(lastTrace))
  }


  private func checkLivenessTrace(_ nodes: [SimulationNode]) -> Int? {
    guard let live else { return nil }
    var states: [State] = []
    var fingerprints: [UInt64] = []
    var levels: [Int] = []
    var indices: [UInt64: Int] = [:]
    var transitions: [[LiveStep]] = []
    var previous: Int?
    for node in nodes {
      let fingerprint = (try? specification.fingerprint(of: node.state)) ?? 0
      let index: Int
      if let existing = indices[fingerprint] {
        index = existing
      } else {
        index = states.count
        indices[fingerprint] = index
        states.append(node.state)
        fingerprints.append(fingerprint)
        levels.append(node.level)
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
    var successorLists = states.indices.map { _ in LiveSuccessorList([]) }
    for (from, steps) in transitions.enumerated() {
      for step in steps {
        let nextState: State
        if let explicit = step.nextState {
          nextState = explicit
        } else if step.state < states.count {
          nextState = states[step.state]
        } else {
          continue
        }
        successorLists[from].items.append(
          LiveSuccessor(index: step.state, state: nextState, action: step.action))
      }
    }
    let lasso: LiveLasso?
    do {
      let checker = try LiveLivenessChecker(
        properties: live.properties, temporals: live.temporals, spec: specification,
        allowsEmptySolutions: true,
        getFingerprint: { successor in
          successor.index < fingerprints.count ? fingerprints[successor.index] : 0
        },
        getLevel: { index in index < levels.count ? levels[index] : 1 },
        forEachActionSuccessors: { source, onSuccessors in
          guard source.index >= 0, source.index < successorLists.count else { return }
          try onSuccessors(successorLists[source.index].items)
        },
        actions: specification.actions)
      if !states.isEmpty { try checker.addInitialState(0, states[0]) }
      for index in states.indices {
        _ = try checker.addState(index, states[index], successorLists[index], isExpanded: true)
      }
      lasso = try checker.findViolation()
    } catch {
      let evaluation = error as? EvaluationError
      let failure = SimulationFailure(
        code: evaluation?.code ?? Code.general,
        trace: nodes, parameters: evaluation?.parameters, showsBehavior: true, fatal: true,
        body: evaluation == nil ? Self.describe(error) : nil)
      _ = printFailure(failure)
      reportProgress(number: 1)
      return Code.general
    }
    guard let lasso else { return nil }
    let sequence = lasso.prefix + lasso.cycle
    let names = (try? live.getViolatedProperties(
      states: states, path: sequence, cycleStart: lasso.prefix.count)) ?? []
    var path: [LiveStep] = []
    var full = sequence
    if let first = lasso.cycle.first { full.append(first) }
    for (offset, stateIndex) in full.enumerated() {
      if offset == 0 {
        path.append(LiveStep(stateIndex, nil))
      } else {
        let previous = full[offset - 1]
        let action = transitions[previous].first(where: {
          $0.state == stateIndex && $0.action != nil
        })?.action
        path.append(LiveStep(stateIndex, action))
      }
    }
    let witness = TemporalWitness(names: names, path: path, loop: lasso.prefix.count)
    reporter.error(Code.temporalPropertyViolated, witness.names)
    reporter.error(Code.counterExample)
    for (offset, step) in witness.path.dropLast().enumerated() {
      let action = step.action ?? (offset == 0 ? nodes.first?.action : nil)
      let label = traceLabel(action, initial: offset == 0)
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
    setCounterexample(failure.trace)
    _ = checkPostconditions()
    return SimulationResult(errorCode: failure.code, statistics: statistics, trace: trace)
  }

  private func combine(_ first: Int, _ second: Int) -> Int {
    ExitStatus.get(for: second) > ExitStatus.get(for: first) ? second : first
  }

  private func findInitialStates() -> ([State], SimulationFailure?) {
    var generated: [State] = []
    var initials: [State] = []
    var failure: SimulationFailure?
    var incomplete: State?
    let savedAction = CheckSession.current.currentAction
    CheckSession.current.currentAction = specification.initial.last
    CheckSession.current.level = 1
    defer { CheckSession.current.currentAction = savedAction }
    do {
      try evaluator.forEachInitialState(
        specification.initial, variableCount: specification.module.variables.count
      ) { state in
        if generated.count == SetBound.value { throw TooManyPossibleStatesError() }
        self.statistics.generatedStates += 1
        CheckSession.current.generated = self.statistics.generatedStates
        if let coverage = self.coverage, let action = self.specification.initial.first,
          let node = self.coverageNode(.initial, action.expression)
        {
          coverage.tree.add(primary: 1, to: node)
        }
        generated.append(state)
        return true
      }
    } catch {
      if incomplete == nil {
        initEvaluationError = true
        if error is TooManyPossibleStatesError { statistics.generatedStates = 0 }
        failure = SimulationFailure(
          code: Code.general, trace: [], parameters: nil, showsBehavior: false, fatal: true,
          body: unexpectedExceptionBody(error))
      }
      return (initials, failure)
    }
    for state in generated {
      guard state.isComplete else {
        failure = SimulationFailure(
          code: Code.stateNotCompletelySpecifiedInitial,
          trace: [SimulationNode(state: state, action: self.specification.initial.last, level: 1)],
          parameters: [self.describe(state)], showsBehavior: false)
        incomplete = state
        return (initials, failure)
      }
      do {
        let initialNode = SimulationNode(
          state: state, action: self.specification.initial.last, level: 1)
        CheckSession.current.simulationTraceProvider = { [weak self] in
          self?.traceValue([initialNode]) ?? .emptyTuple
        }
        for (name, invariant) in self.specification.invariants {
          guard try self.holds(invariant, state) else {
            failure = SimulationFailure(
              code: Code.invariantViolatedInitial,
              trace: [initialNode],
              parameters: [name, self.describe(state)], showsBehavior: false)
            incomplete = state
            return (initials, failure)
          }
        }
        if try self.isInModel(state) {
          initials.append(state)
        }
      } catch {
        self.initEvaluationError = true
        let body = "While working on the initial state:\n\(self.describe(state))\(self.nestedText(error))"
        failure = SimulationFailure(
          code: Code.initialState, trace: [SimulationNode(state: state, action: self.specification.initial.last, level: 1)],
          parameters: nil, showsBehavior: false, fatal: true, body: body)
        incomplete = state
        return (initials, failure)
      }
    }
    let checkStates = initials
    for state in checkStates {
      let initialNode = SimulationNode(
        state: state, action: self.specification.initial.last, level: 1)
      for (name, property) in self.specification.impliedInitials {
        let savedCoverage = self.evaluator.coverage
        self.evaluator.coverage = nil
        defer { self.evaluator.coverage = savedCoverage }
        do {
          guard try self.holds(property, state) else {
            failure = SimulationFailure(
              code: Code.propertyViolatedInitial,
              trace: [initialNode],
              parameters: [name, self.describe(state)], showsBehavior: false)
            incomplete = state
            return (initials, failure)
          }
        } catch {
          self.initEvaluationError = true
          let body = "While working on the initial state:\n\(self.describe(state))\(self.nestedText(error))"
          failure = SimulationFailure(
            code: Code.initialState, trace: [initialNode],
            parameters: nil, showsBehavior: false, fatal: true, body: body)
          incomplete = state
          return (initials, failure)
        }
      }
    }
    for state in initials {
      for value in state.values {
        do {
          try value?.normalizeDeeply()
        } catch {
          return (
            initials,
            SimulationFailure(
              code: Code.general, trace: [], parameters: nil, showsBehavior: false, fatal: true,
              body: unexpectedExceptionBody(error, runtimeException: true))
          )
        }
      }
    }
    if initials.isEmpty && !generated.isEmpty && incomplete == nil {
      return (initials, nil)
    }
    return (initials, failure)
  }

  private func writeBehaviorFile(_ nodes: [SimulationNode], prefix: String, index: Int) -> Bool {
    let name = "\(prefix)_0_\(index)"
    var text = "---------------- MODULE \(name) -----------------\n"
    for (position, step) in visibleTrace(nodes).enumerated() {
      if let action = step.action { text += "\\* <\(action.label)>\n" }
      text += "STATE_\(position + 1) == \n\(describe(step.state))\n\n"
    }
    text += "=================================================\n"
    do {
      try text.write(toFile: name, atomically: true, encoding: .utf8)
      return true
    } catch {
      return false
    }
  }


  private func aliasOutput(
    _ state: State, _ next: State?
  ) -> (fields: [(String, Value)], format: String?)? {
    guard specification.aliasName != nil,
      let definition = try? specification.traceAliasDefinition()
    else { return nil }
    let value: Value
    do {
      value = try evaluator.evaluate(definition.body, nil, state, next)
    } catch {
      let message: String
      if let configError = error as? ConfigError {
        message = EvaluationError(configError.code, configError.parameters).message
      } else if let evaluationError = error as? EvaluationError {
        message = evaluationError.message
      } else {
        message = "\(error)"
      }
      return (stateFields(state) + [("_ALIASEvalError", .string(message))], nil)
    }
    var fields: [(String, Value)] = []
    switch value {
    case .record(let record):
      for (name, item) in zip(record.names, record.values) {
        fields.append((name.text, item))
      }
    case .function(let function):
      guard function.interval == nil else { return nil }
      let keys = function.domainElements
      let values = function.values
      guard keys.count == values.count else { return nil }
      for (key, item) in zip(keys, values) {
        guard case .string(let name) = key else { return nil }
        fields.append((name.text, item))
      }
    default:
      return nil
    }
    if let index = fields.firstIndex(where: { $0.0 == "_format" }) {
      let format = fields.remove(at: index).1
      guard case .string(let text) = format else { return nil }
      return (fields, text.text)
    }
    return (fields, nil)
  }

  private func setCounterexample(_ nodes: [SimulationNode]) {
    let steps = visibleTrace(nodes)
    let names = specification.orderedVariables.map { InternedString.get($0.name) }
    let states = steps.map { step -> Value in
      let values = specification.orderedVariables.map { variable in
        step.state[variable] ?? .model(ModelValue("null"))
      }
      return .tuple(
        TupleValue([
          .integer(Int32(step.level)),
          .record(RecordValue(names: names, values: values, isNormalized: false)),
        ]))
    }
    var actions: [Value] = []
    if steps.count > 1 {
      for index in 1..<steps.count {
        if let action = steps[index].action {
          let location = action.expression.location
          let actionRecord = Value.record(
            RecordValue(
              names: [
                InternedString.get("name"), InternedString.get("location"),
              ],
              values: [
                .string(action.name ?? action.definition?.name ?? "UnnamedAction"),
                .record(
                  RecordValue(
                    names: [
                      InternedString.get("beginLine"), InternedString.get("beginColumn"),
                      InternedString.get("endLine"), InternedString.get("endColumn"),
                      InternedString.get("module"),
                    ],
                    values: [
                      .integer(Int32(location.beginLine)),
                      .integer(Int32(location.beginColumn)),
                      .integer(Int32(location.endLine)),
                      .integer(Int32(location.endColumn)),
                      .string(location.module),
                    ],
                    isNormalized: false)),
              ],
              isNormalized: false))
          actions.append(
            .tuple(TupleValue([states[index - 1], actionRecord, states[index]])))
        }
      }
    }
    let stateSet = Value.set(
      EnumeratedSet(states, isNormalized: false))
    let actionSet = Value.set(
      EnumeratedSet(actions, isNormalized: actions.isEmpty))
    let record = RecordValue(
      names: [InternedString.get("action"), InternedString.get("state")],
      values: [actionSet, stateSet], isNormalized: false)
    CheckSession.current.counterexampleRecord = record
  }

  private func traceValue(_ nodes: [SimulationNode]) -> Value {
    .tuple(
      TupleValue(
        nodes.map { node in
          var fields = stateFields(node.state)
          if let action = node.action {
            let location = action.expression.location
            let actionRecord = Value.record(
              RecordValue(
                names: [InternedString.get("name"), InternedString.get("location")],
                values: [
                  .string(action.name ?? action.definition?.name ?? "UnnamedAction"),
                  .record(
                    RecordValue(
                      names: [
                        InternedString.get("beginLine"), InternedString.get("beginColumn"),
                        InternedString.get("endLine"), InternedString.get("endColumn"),
                        InternedString.get("module"),
                      ],
                      values: [
                        .integer(Int32(location.beginLine)),
                        .integer(Int32(location.beginColumn)),
                        .integer(Int32(location.endLine)),
                        .integer(Int32(location.endColumn)),
                        .string(location.module),
                      ], isNormalized: false)),
                ], isNormalized: false))
            fields.append(("_action", actionRecord))
          }
          return .record(
            RecordValue(
              names: fields.map { InternedString.get($0.0) },
              values: fields.map(\.1), isNormalized: false))
        }))
  }

  private func stateFields(_ state: State) -> [(String, Value)] {
    specification.orderedVariables.map { variable in
      (variable.name, state[variable] ?? .model(ModelValue("null")))
    }
  }

  private func aliasFields(_ state: State, next: State? = nil) -> [(String, Value)]? {
    guard let output = aliasOutput(state, next) else { return nil }
    return output.fields
  }

  private func describeChanges(from previous: State, to current: State) -> String {
    if let afterFields = aliasFields(current) {
      let beforeFields = aliasFields(previous) ?? []
      let fields = afterFields.filter { field in
        if field.0 == "_ALIASEvalError" { return true }
        return !beforeFields.contains { old in
          old.0 == field.0 && ((try? old.1.isEqual(to: field.1)) ?? false)
        }
      }
      let prefix = fields.count > 1 ? "/\\ " : ""
      return fields.map { "\(prefix)\($0.0) = \($0.1.printed)\n" }.joined()
    }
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
    return lines.isEmpty ? "" : lines.joined()
  }

  private func nestedText(_ error: Error) -> String {
    if error is TooManyPossibleStatesError {
      return "\(Code.tooMnyPossibleStates):0 \(reporter.format(Code.tooMnyPossibleStates, []))"
    }
    if let error = error as? EvaluationError {
      if error.isFromModule || error.code == Code.moduleValueJavaMethodOverride {
        return "\(error.code):0 \(reporter.format(error.code, error.parameters ?? []))"
      }
    }
    return "1000:0 \(Self.describe(error))"
  }

  private func unexpectedExceptionBody(_ error: Error, runtimeException: Bool = false) -> String {
    let moduleOverride = (error as? EvaluationError)?.code == Code.moduleValueJavaMethodOverride
    let exception =
      error is TooManyPossibleStatesError || runtimeException || moduleOverride
      ? "java.lang.RuntimeException" : "tlc2.tool.EvalException"
    if runtimeException, let evaluation = error as? EvaluationError,
      !evaluation.isFromModule
    {
      return """
        TLC threw an unexpected exception.
        This was probably caused by an error in the spec or model.
        See the User Output or TLC Console for clues to what happened.
        The exception was a \(exception)
        : \(evaluation.message)
        """
    }
    return """
      TLC threw an unexpected exception.
      This was probably caused by an error in the spec or model.
      See the User Output or TLC Console for clues to what happened.
      The exception was a \(exception)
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
    var currentActionId = max(initActionCount - 1, 0)
    var behaviorActionCounts: [String: Int] = [:]
    var step = 0
    while step < maxDepth {
      if CheckSession.current.isStopped {
        return .success(nodes, min(maxDepth, currentLevel))
      }
      let actions = specification.actions
      guard !actions.isEmpty else {
        if options.checksDeadlock {
          return .failure(
            SimulationFailure(
              code: Code.deadlockReached, trace: nodes, parameters: nil, showsBehavior: true))
        }
        break
      }
      let currentNode = nodes[nodes.count - 1]
      CheckSession.current.level = currentNode.level
      CheckSession.current.simulationBehaviorActions = behaviorActionCounts.map {
        ($0.key, $0.value)
      }
      CheckSession.current.generated = statistics.generatedStates
      var actionIndex = scheduler.getNextActionIndex(for: currentNode, random: &random)
      let prime = random.nextPrime()
      var candidates: [(state: State, deferred: ((State) throws -> Void)?)] = []
      var chosenAction: Action?
      let generator = options.mode == "generate" ? SuccessorGenerator() : nil
      generator?.random = random
      for _ in 0..<actions.count {
        let action = actions[actionIndex]
        var produced: [(state: State, deferred: ((State) throws -> Void)?)] = []
        var failure: SimulationFailure?
        generator?.kept = 0
        CheckSession.current.pendingDeferred = nil
        let previousAction = currentNode.action
        CheckSession.current.currentAction = previousAction
        do {
          try evaluator.forEachSuccessor(of: currentState, action, generator: generator) { state in
            CheckSession.current.currentAction = action
            CheckSession.current.level = currentLevel + 1
            if let coverage = self.coverage,
              let node = self.coverageNode(.next, action.expression)
            {
              coverage.tree.add(primary: 1, to: node)
              coverage.tree.add(secondary: 1, to: node)
            }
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
            CheckSession.current.generated = self.statistics.generatedStates
            let nextNode = SimulationNode(
              state: state, action: action, level: currentLevel + 1)
            CheckSession.current.simulationTraceProvider = { [weak self] in
              guard let self else { return .emptyTuple }
              return self.traceValue(nodes + [nextNode])
            }
            for (name, invariant) in self.specification.invariants {
              let valid: Bool
              do {
                valid = try self.holds(invariant, state)
              } catch {
                failure = SimulationFailure(
                  code: Code.invariantEvaluationFailed, trace: nodes + [nextNode], parameters: nil,
                  showsBehavior: true, fatal: true,
                  body: "Evaluating invariant \(name) failed.\n\(self.nestedText(error))")
                return false
              }
              guard valid else {
                failure = SimulationFailure(
                  code: Code.invariantViolatedBehavior, trace: nodes + [nextNode], parameters: [name],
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
                  code: Code.actionPropertyEvaluationFailed, trace: nodes + [nextNode], parameters: nil,
                  showsBehavior: true, fatal: true,
                  body: "Evaluating action property \(name) failed.\n\(self.nestedText(error))")
                return false
              }
              guard valid else {
                failure = SimulationFailure(
                  code: Code.actionPropertyViolatedBehavior, trace: nodes + [nextNode], parameters: [name],
                  showsBehavior: true)
                return false
              }
            }
            do {
              if try self.isInModel(state) && self.isInActions(currentState, state) {
                if produced.count == SetBound.value {
                  throw TooManyPossibleStatesError()
                }
                produced.append((state, CheckSession.current.pendingDeferred))
                CheckSession.current.pendingDeferred = nil
                if let generator {
                  generator.kept += 1
                  return true
                }
              }
            } catch {
              if error is TooManyPossibleStatesError { throw error }
              failure = SimulationFailure(
                code: Code.general, trace: nodes + [nextNode], parameters: nil, showsBehavior: true,
                fatal: true, body: self.unexpectedExceptionBody(error))
              return false
            }
            CheckSession.current.currentAction = previousAction
            return true
          }
        } catch {
          let trace = nodes + [
            SimulationNode(state: currentState, action: action, level: currentLevel)
          ]
          if error is TooManyPossibleStatesError {
            return .failure(
              SimulationFailure(
                code: Code.tooMnyPossibleStates, trace: nodes, parameters: nil,
                showsBehavior: true, fatal: true, skipsSummary: true))
          }
          if let error = error as? EvaluationError,
            error.code == Code.moduleValueJavaMethodOverride
          {
            return .failure(
              SimulationFailure(
                code: error.code, trace: trace, parameters: nil, showsBehavior: true, fatal: true,
                body: reporter.format(error.code, error.parameters ?? [])))
          }
          if let error = error as? EvaluationError, error.code != Code.general {
            return .failure(
              SimulationFailure(
                code: error.code, trace: trace, parameters: error.parameters,
                showsBehavior: true, fatal: true,
                skipsSummary: options.mode == "generate"))
          }
          return .failure(
            SimulationFailure(
              code: Code.general, trace: trace, parameters: nil, showsBehavior: true, fatal: true,
              body: unexpectedExceptionBody(
                error, runtimeException: options.mode == "generate"),
              skipsSummary: options.mode == "generate"))
        }
        if let generator, let updated = generator.random { random = updated }
        if let failure { return .failure(failure) }
        CheckSession.current.currentAction = nil
        CheckSession.current.pendingDeferred = nil
        if !produced.isEmpty {
          candidates = produced
          chosenAction = action
          break
        }
        do {
          try scheduler.markDisabled(
            actionIndex, for: currentNode,
            previous: nodes.count > 1 ? nodes[nodes.count - 2].state : nil)
        } catch {
          return .failure(schedulerFailure(error, trace: nodes))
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
      let chosen = candidates[chosenIndex]
      if let deferred = chosen.deferred {
        do {
          try deferred(chosen.state)
        } catch {
          let message = (error as? EvaluationError)?.message ?? Self.describe(error)
          return .failure(
            SimulationFailure(
              code: Code.general, trace: nodes, parameters: nil, showsBehavior: true,
              fatal: true,
              body: """
                TLC threw an unexpected exception.
                This was probably caused by an error in the spec or model.
                See the User Output or TLC Console for clues to what happened.
                The exception was a tlc2.tool.EvalException
                : \(message)
                """))
        }
      }
      currentState = chosen.state
      visitedStates.append(currentState)
      if options.actionStatistics != nil && !actionFlowActions.isEmpty {
        let nextActionId = initActionCount + actionIndex
        actionFlowStats[currentActionId * actionFlowActions.count + nextActionId] += 1
        currentActionId = nextActionId
      }
      currentLevel += 1
      CheckSession.current.simulationTraceProvider = nil
      nodes.append(
        SimulationNode(state: currentState, action: chosenAction, level: currentLevel))
      if let chosenAction {
        let name = chosenAction.name ?? chosenAction.definition?.name ?? "UnnamedAction"
        behaviorActionCounts[name, default: 0] += 1
      }
      step += 1
    }
    if CheckSession.current.isStopped {
      return .success(nodes, min(maxDepth, currentLevel))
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

  private func schedulerFailure(_ error: Error, trace: [SimulationNode]) -> SimulationFailure {
    if let error = error as? EvaluationError, error.code == Code.expectedValue {
      return SimulationFailure(
        code: error.code, trace: trace, parameters: error.parameters, showsBehavior: true,
        fatal: true, skipsSummary: true)
    }
    return simulationFailure(error, trace: trace)
  }

  private func traceLabel(_ action: Action?, initial: Bool) -> String {
    if initial, let action {
      let label = action.label
      if label.hasPrefix("Action ") {
        return "<Initial predicate \(action.expression.location.description)>"
      }
      return "<\(label)>"
    }
    return action.map { "<\($0.label)>" } ?? "<Initial predicate>"
  }

  private func printFailure(_ failure: SimulationFailure) -> [SimulationStep] {
    if options.diffTrace, let view = specification.view {
      for step in failure.trace {
        do {
          _ = try evaluator.evaluate(view.body, nil, step.state, nil, [])
        } catch {
          diffTraceFailureCode = 255
          reporter.unexpectedException(
            "java.lang.RuntimeException", Self.describe(error))
          return []
        }
      }
    }
    if let body = failure.body {
      reporter.line(reporter.wrap(failure.code, .error, body))
    } else if let parameters = failure.parameters {
      reporter.error(failure.code, parameters)
    } else {
      reporter.error(failure.code)
    }
    let trace = visibleTrace(failure.trace)
    if failure.showsBehavior {
      if (options.traceDepth == -1 || options.traceDepth == Int(Int32.max)),
        let last = failure.trace.last
      {
        reporter.report(Code.errorState, .none)
        reporter.report(Code.statePrint1, .state, ["", describe(last.state)])
      } else {
        reporter.error(Code.behaviorUpToThisPoint)
        for (number, step) in trace.enumerated() {
          let label = traceLabel(step.action, initial: number == 0)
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
    let variance = statistics.levelM2 / Double(statistics.traces + 1)
    reporter.report(
      Code.progressSimulation, .none,
      [
        String(statistics.generatedStates), String(number ?? max(1, statistics.traces)),
        String(Int(statistics.levelMean)), String(Int(variance.rounded())),
        String(Int(variance.squareRoot().rounded())),
      ])
    if !periodicReported, let periodic = specification.periodic {
      periodicReported = true
      do {
        let state = State(count: specification.module.variables.count)
        let value = try evaluator.evaluate(periodic.body, nil, state, nil, [])
        if case .bool(let isTrue) = value {
          if !isTrue {
            reporter.error(Code.assumptionFalse, [periodic.body.location.description])
            periodicFailureCode = Code.assumptionFalse
          }
        } else {
          reporter.line("TLC Bug: Progress report thread died.")
          periodicFailureCode = Code.general
        }
      } catch {
        reporter.line("TLC Bug: Progress report thread died.")
        periodicFailureCode = Code.general
      }
    }
  }

  private func actionFlowAction(_ action: Action) -> ActionFlowAction {
    var bindings: [(String, Value)] = []
    var current = action.context
    while let context = current {
      if let symbol = context.symbol, let binding = context.binding {
        switch binding {
        case .value(let value):
          bindings.append((symbol.name, value))
        case .lazy(let lazy):
          if let value = try? lazy.evaluate(evaluator, nil, nil, []) {
            bindings.append((symbol.name, value))
          }
        case .symbol: break
        }
      }
      current = context.next
    }
    bindings.reverse()
    let name = action.definition?.name ?? action.name
    let location = action.labelLocation ?? action.expression.location
    return ActionFlowAction(
      name: name, label: action.label, location: location, context: bindings)
  }

  private func writeActionFlowGraph() {
    guard let statistics = options.actionStatistics, !actionFlowActions.isEmpty else { return }
    let flow = ActionFlow(
      statistics: statistics, actions: actionFlowActions, initCount: initActionCount,
      actionStats: actionFlowStats)
    let path = "\(specification.module.name)_actions.dot"
    do {
      try getActionFlowGraph(flow).write(
        to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
    } catch {
      reporter.line("Error: Unable to write to file \(path)")
    }
  }

  private func reportCoverage() {
    guard let coverage else { return }
    let report = coverage.report(variableOrder: Array(specification.module.variables.indices))
    let formatter = CoverageOutputFormatter(timestamp: Reporter.timestamp)
    formatter.write(report, to: reporter)
    formatter.write(report, to: reporter)
  }

  private func reportSummary(progress: Int? = nil) {
    writeActionFlowGraph()
    reportCoverage()
    if reporter.isToolMode { reportProgress(number: progress ?? statistics.traces) }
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
    let session = CheckSession.current
    session.level = 0
    session.simulationTraces = statistics.traces
    session.generated = statistics.generatedStates
    session.simulationLevelMean = Int(statistics.levelMean)
    session.simulationLevelVariance = Int(
      statistics.levelM2 / Double(max(statistics.traces, 1)))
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
      parameters.insert(action.name ?? action.definition?.name ?? "Action", at: 0)
    }
    return parameters
  }

  private func describe(_ state: State, next: State? = nil) -> String {
    if let fields = aliasFields(state, next: next) {
      let prefix = fields.count == 1 ? "" : "/\\ "
      return fields.map { "\(prefix)\($0.0) = \($0.1.printed)\n" }.joined()
    }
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


