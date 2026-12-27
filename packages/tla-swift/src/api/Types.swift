import Foundation

/// A TLA+ value from a trace, formatted as TLA+ text by `formatValue`.
public struct TlaValue: Sendable, Equatable, CustomStringConvertible {
  public let text: String

  init(_ value: Value) {
    self.text = value.description
  }

  public init(text: String) {
    self.text = text
  }

  public var description: String { text }
}

/// One state of a counterexample and the action that reached it.
public struct TraceStep: Sendable, Equatable {
  /// The action's name, or nil for the initial state.
  public let action: String?
  /// TLC's label for the action, including parameters and source location.
  public let label: String?
  /// Where the action was written.
  public let location: Location?
  /// The state's variables and their values after this step.
  public let state: [String: TlaValue]

  init(action: String?, label: String?, location: Location?, state: [String: TlaValue]) {
    self.action = action
    self.label = label
    self.location = location
    self.state = state
  }
}

/// The violation a check found, with its counterexample trace.
public struct Violation: Sendable, Equatable {
  public let name: String
  public let trace: [TraceStep]
  public let loopStart: Int?
  public let message: String?

  init(name: String, trace: [TraceStep], loopStart: Int? = nil, message: String? = nil) {
    self.name = name
    self.trace = trace
    self.loopStart = loopStart
    self.message = message
  }
}

/// How a check ended.
public enum CheckStatus: String, Sendable, Equatable {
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

/// An evaluation failure during the search, with the behavior up to that state.
public struct EvaluationFailure: Sendable, Equatable {
  public let code: Int
  public let message: String
  public let toolMessage: String
  public let trace: [TraceStep]
  public let initialState: [String: TlaValue]?
  public let exitCode: Int32

  init(
    code: Int, message: String, toolMessage: String, trace: [TraceStep],
    initialState: [String: TlaValue]? = nil, exitCode: Int32 = 255
  ) {
    self.code = code
    self.message = message
    self.toolMessage = toolMessage
    self.trace = trace
    self.initialState = initialState
    self.exitCode = exitCode
  }
}

/// The number of initial states the check computed.
public struct InitialStates: Sendable, Equatable {
  public let generated: Int
  public let distinct: Int

  init(generated: Int, distinct: Int) {
    self.generated = generated
    self.distinct = distinct
  }
}

/// The result of one model check.
public struct CheckResult: Sendable, Equatable {
  public let status: CheckStatus
  public let violation: Violation?
  public let failure: EvaluationFailure?
  public let generatedStates: Int
  public let distinctStates: Int
  public let queuedStates: Int
  public let depth: Int
  public let initialStates: InitialStates?
  public let coverage: CoverageReport?
}

/// A progress event reported while a check runs.
public struct CheckProgress: Sendable, Equatable {
  public enum Kind: String, Sendable {
    case progress
    case violation
    case success
  }

  public let kind: Kind
  public let generatedStates: Int
  public let distinctStates: Int
  public let queuedStates: Int
  public let depth: Int
  public let violation: Violation?
}

/// State collected by the checker for the API and progress callbacks.
final class CheckOutcome {
  var status: CheckStatus = .success
  var violationName: String?
  var violationMessage: String?
  var loopStart: Int?
  var trace: [TraceStep] = []
  var failure: EvaluationFailure?
  var generatedStates = 0
  var distinctStates = 0
  var queuedStates = 0
  var depth = 0
  var initialStates: InitialStates?
  var coverage: CoverageReport?

  func makeResult() -> CheckResult {
    let violation = violationName.map {
      Violation(name: $0, trace: trace, loopStart: loopStart, message: violationMessage)
    }
    return CheckResult(
      status: status, violation: violation, failure: failure, generatedStates: generatedStates,
      distinctStates: distinctStates, queuedStates: queuedStates, depth: depth,
      initialStates: initialStates, coverage: coverage)
  }
}
