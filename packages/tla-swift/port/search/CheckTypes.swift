/// The types that check.ts shares with the files it calls.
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

enum OutputLine {
  case text(String)
  case initialStatesProgress(InitialStatesProgress)
  case initialStateViolation(InitialStateViolation)
  case warning(EvaluationWarning)
  case exception(FailureMessage)
  case violation(ViolationProgress)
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

struct TraceStep {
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
