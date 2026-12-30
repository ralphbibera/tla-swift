/// tla-ts src/check.ts

struct StateDump {
  var path: String
  var dot: Bool?
  var colorize: Bool?
  var actionLabels: Bool?
  var snapshot: Bool?
  var constrained: Bool?
  var stuttering: Bool?
  var strict: Bool?
  /// TLC's -difftrace, which labels a successor with the variables its step changes.
  var isDiffTrace: Bool?
  /// The most characters a DOT dump keeps before the check stops with TlaDumpLimitError.
  var maxLength: Int?
}

struct InitialStatesProgress {
  let count: Int
}

struct InitialStateViolation {
  let status: CheckStatus
  let name: String
  let state: StateRecord
  let text: String
}

struct EvaluationWarning {
  let code: Int
  let text: String
}

struct ViolationProgress {
  let status: CheckStatus
  let violation: Violation
}

struct EndlessCounter {
  let name: String
  let isCountingUp: Bool
}

enum OutputLine {
  case text(String)
  case initialStatesProgress(InitialStatesProgress)
  case initialStateViolation(InitialStateViolation)
  case warning(EvaluationWarning)
  case exception(FailureMessage)
  case violation(ViolationProgress)
}

enum CheckProgress {
  case parsed
  case constantLevelInvariant(name: String)
  case stateLevelProperty(name: String)
  case livenessInitializing(isSymmetric: Bool, isConstrained: Bool)
  case livenessPrepared(branches: Int)
  case initialStatesStarted
  case initialStatesProgress(InitialStatesProgress)
  case initialStatesComputed(initialStates: InitialStates)
  case progress(statistics: SearchStatistics)
  case livenessStarted(branches: Int, isComplete: Bool, states: Int, statistics: SearchStatistics)
  case livenessFinished
  case livenessSkipped(statistics: SearchStatistics)
  case endlessCounter(EndlessCounter)
  case sequentialFallback(string: String)
  case oneWorker
  case warning(EvaluationWarning)
  case violation(ViolationProgress)
  case failure(failure: EvaluationFailure)
  case javaOverride(JavaOverride)
}

struct SearchStatistics {
  var generatedStates: Int
  var distinctStates: Int
  var queuedStates: Int
  var depth: Int
  var coverage: CoverageReport?
}

enum CheckStatus: String {
  case success
  case assumptionViolation = "assumption-violation"
  case invariantViolation = "invariant-violation"
  case propertyViolation = "property-violation"
  case livenessViolation = "liveness-violation"
  case postconditionViolation = "postcondition-violation"
  case periodicViolation = "periodic-violation"
  case deadlock
  case error
}

final class TraceStep {
  var action: String?
  /// TLC's name, parameters and location for the action that took this step.
  var label: String?
  var state: StateRecord
  /// The state as TLC prints it, under coverage or where formatting it ran a PrintT.
  var text: String?
  /// What the spec prints before this step as TLC rebuilds the trace, and before it for the first.
  var output: [OutputLine]?
  /// What the ALIAS and VIEW print as TLC evaluates them right before it prints this step.
  var aliasOutput: [OutputLine]?

  init(
    action: String?, label: String?, state: StateRecord, text: String? = nil,
    output: [OutputLine]? = nil, aliasOutput: [OutputLine]? = nil
  ) {
    self.action = action
    self.label = label
    self.state = state
    self.text = text
    self.output = output
    self.aliasOutput = aliasOutput
  }
}

struct Violation {
  var name: String
  /// Every temporal property that a liveness counterexample violates, in the configuration's order.
  var properties: [String]?
  var trace: [TraceStep]
  /// What the spec prints after the trace, as TLC finds the lasso's step back or rebuilds the trace.
  var traceOutput: [OutputLine]?
  /// What the postconditions print, which TLC checks after the lasso's step back.
  var postconditionOutput: [OutputLine]?
  var loopStart: Int?
  var loopLabel: String?
  var message: String?
  var counts: String?
  var unwitnessed: Postcondition?
  /// A POSTCONDITION that is false or fails, which TLC checks as it prints the counterexample.
  var postcondition: Postcondition?
  /// What the spec prints after the postconditions, as TLC's worker adds the state to the behavior graph.
  var trailingOutput: [OutputLine]?
  /// What TLC warns about after a counterexample, with its code.
  var warning: EvaluationWarning?
  /// How TLC fails to rebuild the violating step after it prints the behavior to its predecessor.
  var traceFailure: TraceFailure?
}

struct Postcondition {
  let name: String
  let code: Int
  let message: String
  var counts: String?
}

struct TraceFailure {
  let code: Int
  let message: String
  let toolMessage: String
  /// What the spec prints as TLC rebuilds the step it then fails to print.
  let output: [OutputLine]
}

enum FailureStatistics: String {
  case omitted, first
}

struct Clock {
  var now: () -> Double
}

struct EvaluationFailure {
  var code: Int
  var message: String
  var toolMessage: String
  var trace: [TraceStep]
  var traceOutput: [OutputLine]?
  var initialState: StateRecord?
  var exitCode: Int
  /// The expressions TLC was evaluating, outermost first, when its replay finds them.
  var callStack: [Expression]?
  /// The expressions a failed liveness check was evaluating, which TLC prints before the error.
  var liveCallStack: [Expression]?
  var fingerprint: FingerprintFailure?
  /// How TLC reports failing again as it prints the trace, since it can't fingerprint the state.
  var traceFailure: TraceFailure?
  /// A POSTCONDITION that is false or fails after the trace, which TLC checks as it prints one.
  var postcondition: Postcondition?
  /// What the spec prints after the trace and the postconditions, as TLC adds the state to the behavior graph and replays the error for its call stack.
  var trailingOutput: [OutputLine]?
  /// Where TLC prints the statistics, which otherwise follow the error: "omitted" for an illegal initial state, "first" for a StackOverflowError or an OutOfMemoryError in a final POSTCONDITION.
  var statistics: FailureStatistics?
}

struct InitialStates {
  var generated: Int
  var distinct: Int
}

struct CheckResult {
  var status: CheckStatus
  var violation: Violation?
  var failure: EvaluationFailure?
  var generatedStates: Int
  var distinctStates: Int
  /// Above 0 after a success that a proof about an endless counter ended, which counts only the states before it.
  var queuedStates: Int
  var depth: Int
  /// Once TLC computed all the initial states without a violation or an error.
  var initialStates: InitialStates?
  /// How many expanded states found each number of new states, when TLC prints the outdegree.
  var outDegrees: [Int]?
  /// The smallest distance between two fingerprints, when TLC estimates a collision from them.
  var fingerprintDistance: Int64?
  /// A temporal property TLC finds violated as it adds the state it stopped at to the behavior graph, reported after.
  var additionalViolation: Violation?
  /// Where TLC's worker fails to add the state to the behavior graph after it reports a violation.
  var liveCallStack: [Expression]?
  /// The outdegrees when TLC's workers stop on a violation that TLC 1.7.4 reports as a success.
  var violationOutDegrees: [Int]?
  var traceSpec: String?
  var coverage: CoverageReport?
}

enum FailedLiveState {
  case checked(callStack: [Expression]?)
  case overflowed
}

enum LiveStateReport {
  case added(additional: Violation?)
  case failed(callStack: [Expression]?)
  case continued(failure: CheckResult)
}

struct CounterExampleOptions {
  let isConsole: Bool
}

final class PeriodicWork {
  var at: Double
  var checkedCounts: [Int]
  var runtimeRatio: Double
  var coverageCount: Double

  init(at: Double, checkedCounts: [Int], runtimeRatio: Double, coverageCount: Double) {
    self.at = at
    self.checkedCounts = checkedCounts
    self.runtimeRatio = runtimeRatio
    self.coverageCount = coverageCount
  }
}

final class IdleWorker: WorkerRegisters {
  var registers: OrderedMap<Int, Value>
  var namedRegisters: OrderedMap<String, Value>
  var possibleCounts: OrderedMap<String, Int>

  init(
    registers: OrderedMap<Int, Value>,
    namedRegisters: OrderedMap<String, Value>,
    possibleCounts: OrderedMap<String, Int>
  ) {
    self.registers = registers
    self.namedRegisters = namedRegisters
    self.possibleCounts = possibleCounts
  }
}

/// From check-failure.ts.
struct ReplayFailure {
  let callStack: [Expression]
  let fingerprint: FingerprintFailure?
  var replayError: TlaEvaluationError?
}

/// What TLC was doing: behaviorGraph is a failed next state whose call stack comes from adding the state to the behavior graph, liveness a failed liveness check.
enum FailurePhase {
  case initial, next, behaviorGraph, liveness
}

struct FailureOptions {
  var phase: FailurePhase?
  var initialState: State?
  var outDegrees: [Int]?
  var callStack: [Expression]?
  var liveCallStack: [Expression]?
  var isReplaySkipped: Bool?
  var fingerprint: FingerprintFailure?
  var replayError: TlaEvaluationError?
  var traceFailure: TraceFailure?
}

/// What getUncaughtFailure returns.
struct UncaughtFailure {
  let code: Int
  let message: String
  let toolMessage: String
  let isSummarized: Bool
}
