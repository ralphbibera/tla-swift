import Foundation


/// A TLC configuration in the form the API can inspect and edit.
public struct TlaConfig: Sendable, Equatable {
  public var initial: String?
  public var next: String?
  public var specification: String?
  public var view: String?
  public var invariants: [String]
  public var properties: [String]
  public var constraints: [String]
  public var actionConstraints: [String]
  public var constants: [String: TlaValue]
  public var checksDeadlock: Bool?

  init(
    initial: String? = nil, next: String? = nil, specification: String? = nil, view: String? = nil,
    invariants: [String] = [], properties: [String] = [], constraints: [String] = [],
    actionConstraints: [String] = [], constants: [String: TlaValue] = [:],
    checksDeadlock: Bool? = nil
  ) {
    self.initial = initial
    self.next = next
    self.specification = specification
    self.view = view
    self.invariants = invariants
    self.properties = properties
    self.constraints = constraints
    self.actionConstraints = actionConstraints
    self.constants = constants
    self.checksDeadlock = checksDeadlock
  }
}

extension TlaConfig {
  static func parse(_ source: String) throws -> TlaConfig {
    do {
      let parsed = try Config.parse(source)
      var constants: [String: TlaValue] = [:]
      for constant in parsed.constants where constant.arguments.isEmpty {
        constants[constant.name] = TlaValue(constant.value)
      }
      return TlaConfig(
        initial: parsed.names["INIT"]?.first, next: parsed.names["NEXT"]?.first,
        specification: parsed.names["SPECIFICATION"]?.first, view: parsed.names["VIEW"]?.first,
        invariants: parsed.names["INVARIANT"] ?? [], properties: parsed.names["PROPERTY"] ?? [],
        constraints: parsed.names["CONSTRAINT"] ?? [],
        actionConstraints: parsed.names["ACTION_CONSTRAINT"] ?? [], constants: constants,
        checksDeadlock: parsed.checksDeadlock)
    } catch let error as ConfigError {
      let reporter = Reporter { _ in }
      throw TlaConfigError(reporter.format(error.code, error.parameters))
    }
  }
}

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

/// How a proof obligation ended.
public enum ProofStatus: String, Sendable, Equatable {
  case proved
  case trivial
  case failed
  case unsupported
}

/// One proof obligation from a module and its result.
public struct ProofObligation: Sendable, Equatable {
  public let id: Int
  public let location: String
  public let text: String
  public let status: ProofStatus
  /// The backend that proved the obligation.
  public let prover: String?
  /// Why a prover could not prove the obligation.
  public let reason: String?

  public init(
    id: Int, location: String, text: String, status: ProofStatus, prover: String? = nil,
    reason: String? = nil
  ) {
    self.id = id
    self.location = location
    self.text = text
    self.status = status
    self.prover = prover
    self.reason = reason
  }
}

/// The result of checking a module's proofs.
public struct ProveResult: Sendable, Equatable {
  public let obligations: [ProofObligation]
  public let missingProofCount: Int
  public let omittedProofCount: Int

  public init(obligations: [ProofObligation], missingProofCount: Int, omittedProofCount: Int) {
    self.obligations = obligations
    self.missingProofCount = missingProofCount
    self.omittedProofCount = omittedProofCount
  }
}

/// Options for checking proofs.
public struct ProveOptions: Sendable {
  public var source: String
  public var workers: Int?
  public var cache: String?
  /// The backends to try in order when an obligation names none.
  public var backends: [String]?
  /// Receives each obligation as soon as it is decided.
  public var onObligation: (@Sendable (ProofObligation) -> Void)?

  public init(source: String) {
    self.source = source
  }
}
