import Foundation

enum Severity: Int {
  case none = 0
  case error = 1
  case warning = 3
  case state = 4
}

/// Where the checker writes its output, in TLC's plain or `-tool` format.
public final class Reporter {
  public var isToolMode = false
  public var showsWarnings = true
  public var suppressedCodes: Set<Int> = []
  private let write: (String) -> Void
  private var warningHistory: Set<String> = []

  public init(write: @escaping (String) -> Void) {
    self.write = write
  }

  func line(_ text: String) { write(text + "\n") }

  func report(_ code: Int, _ severity: Severity = .none, _ parameters: [String] = []) {
    guard !suppressedCodes.contains(code) else { return }
    line(wrap(code, severity, format(code, parameters)))
  }

  func error(_ code: Int, _ parameters: [String] = []) {
    line(wrap(code, .error, format(code, parameters)))
  }

  func warn(_ code: Int, _ parameters: [String] = []) {
    guard showsWarnings, !suppressedCodes.contains(code) else { return }
    let text = format(code, parameters)
    guard warningHistory.insert("\(code) \(text)").inserted else { return }
    let isFirst = warningHistory.count == 1
    line(
      wrap(code, .warning, text)
        + (isFirst && !isToolMode
          ? "\n(Use the -nowarning option to disable this warning.)" : ""))
  }

  func wrap(_ code: Int, _ severity: Severity, _ text: String) -> String {
    if isToolMode {
      return "@!@!@STARTMSG \(code):\(severity.rawValue) @!@!@\n\(text)\n@!@!@ENDMSG \(code) @!@!@"
    }
    switch severity {
    case .none: return text
    case .error: return "Error: " + text
    case .warning: return "Warning: " + text
    case .state: return "State " + text
    }
  }

  static var timestamp: String {
    var now = time(nil)
    var fields = tm()
    localtime_r(&now, &fields)
    func pad(_ value: Int32) -> String { value < 10 ? "0\(value)" : "\(value)" }
    return "\(fields.tm_year + 1900)-\(pad(fields.tm_mon + 1))-\(pad(fields.tm_mday))"
      + " \(pad(fields.tm_hour)):\(pad(fields.tm_min)):\(pad(fields.tm_sec))"
  }

  func format(_ code: Int, _ parameters: [String]) -> String {
    let template: String
    let count = parameters.count
    switch code {
    case Code.general:
      return parameters.joined()
    case Code.stateNotCompletelySpecifiedNext:
      template =
        count == 3
        ? "Successor state is not completely specified by action %1% of the next-state relation. The following variable%2% not defined: %3%.\n"
        : "Successor state is not completely specified by the next-state action. The following variable%1% not defined: %2%.\n"
    case Code.invariantViolatedLevel:
      template =
        "The invariant %1% is not a state predicate (one with no primes or temporal operators).\nTo check a temporal formula, use PROPERTY %1% instead."
        + (count > 1
          ? "\nNote that a bug can cause TLC to incorrectly report this error.\nIf you believe your TLA+ or PlusCal specification to be correct,\nplease check if this bug described in LevelNode.java starting at line 590ff affects you."
          : "")
    case Code.invariantEvaluationFailed:
      template = "Evaluating invariant %1% failed." + (count > 1 ? "\n%2%" : "")
    case Code.actionPropertyEvaluationFailed:
      template = "Evaluating action property %1% failed." + (count > 1 ? "\n%2%" : "")
    case Code.temporalPropertyViolated:
      if count == 1 { return "Temporal property \(parameters[0]) was violated.\n" }
      if count == 2 {
        return "Temporal properties \(parameters[0]) and \(parameters[1]) were violated.\n"
      }
      return "Temporal properties " + parameters.dropLast().joined(separator: ", ")
        + ", and \(parameters.last ?? "") were violated.\n"
    case Code.backToState:
      template =
        isToolMode
        ? "%1%: Back to state" + (count > 1 ? ": %2%\n" : "\n")
        : "Back to state %1%" + (count > 1 ? ": %2%\n" : "\n")
    case Code.checkParamUnrecognized:
      template = "Unrecognized option: %1%"
    case Code.liveCannotHandleFormula:
      template = "TLC cannot handle the temporal formula %1%" + (count > 1 ? ":\n%2%" : "")
    case Code.starting: return "Starting... (\(Self.timestamp))"
    case Code.finished: return "Finished in \(parameters[0]) at (\(Self.timestamp))"
    case Code.modeModelChecking:
      template = "Running breadth-first search Model-Checking with seed %1% with %2% worker%3%."
    case Code.modeDepthFirst:
      template = "Running depth-first search Model-Checking with seed %1% with %2% worker%3%."
    case Code.modeSimulation:
      template = "Running Random Simulation with seed %1% with %2% worker%3%."
    case Code.initGenerated1:
      template =
        "Finished computing initial states: %1% distinct state%2% generated at \(Self.timestamp)."
    case Code.initGenerated2:
      template =
        "Finished computing initial states: %1% state%2% generated, with %3% of them distinct at \(Self.timestamp)."
    case Code.checkingTemporalProperties:
      template =
        "Checking %3%temporal properties for the %1% state space with %2% total distinct states at (\(Self.timestamp))"
    case Code.checkingTemporalPropertiesEnd:
      template = "Finished checking temporal properties in %1% at \(Self.timestamp)"
    case Code.success:
      template =
        "Model checking completed. No error has been found.\n  Estimates of the probability that TLC did not check all reachable states\n  because two distinct states had the same fingerprint:\n  calculated (optimistic):  %1%"
    case Code.progressStats:
      template =
        "Progress(%1%) at \(Self.timestamp): %2% states generated, %3% distinct states found, %4% states left on queue."
    case Code.progressStatsDepthFirst:
      template =
        isToolMode
        ? "Progress(-1) at \(Self.timestamp): %1% states generated, %2% distinct states found, -1 states left on queue."
        : "Progress: %1% states generated, %2% distinct states found."
    case Code.progressSimulation:
      template =
        isToolMode
        ? "Progress(%2%) at \(Self.timestamp): %1% states generated, -1 distinct states found, -1 states left on queue."
        : "Progress: %1% states checked, %2% traces generated (trace length: mean=%3%, var(x)=%4%, sd=%5%)"
    case Code.coverageStart:
      return
        "The coverage statistics at \(Self.timestamp) (see https://explain.tlapl.us/module-coverage-statistics for how to interpret the following statistics)."
    case Code.configIdRequiresNoArg:
      template =
        "TLC requires %1% not to take any argument"
        + (count > 1 ? ", but one was given: %2%" : ".")
    case Code.statePrint2: template = "%1%: %2%\n%3%"
    case Code.statePrint3: template = "%1%: Stuttering"
    default: template = MessageCatalog.templates[code] ?? ""
    }
    return Self.substitute(template, parameters)
  }

  private static func substitute(_ template: String, _ parameters: [String]) -> String {
    var result = ""
    var rest = Substring(template)
    while let start = rest.firstIndex(of: "%") {
      result += rest[..<start]
      let after = rest[rest.index(after: start)...]
      if let end = after.firstIndex(of: "%"), let number = Int(after[..<end]), number >= 1 {
        if number <= parameters.count { result += parameters[number - 1] }
        rest = after[after.index(after: end)...]
      } else {
        result += "%"
        rest = after
      }
    }
    return result + rest
  }
}

/// Exit codes that TLC gives each kind of outcome.
enum ExitStatus {
  static func get(for code: Int) -> Int32 {
    switch code {
    case 0: return 0
    case Code.liveFormulaTautology: return 77
    case Code.stateNotCompletelySpecifiedNext, Code.statesAndNoNextAction, Code.nestedExpression,
      Code.fingerprintException:
      return 75
    case Code.invariantEvaluationFailed, Code.invariantViolatedLevel: return 76
    case Code.invariantViolatedInitial, Code.invariantViolatedBehavior: return 12
    case Code.actionPropertyViolatedBehavior, Code.actionPropertyEvaluationFailed,
      Code.temporalPropertyViolated, Code.propertyViolatedInitial:
      return 13
    case Code.deadlockReached: return 11
    case Code.assumptionFalse, Code.assumptionEvaluationError, Code.postconditionFalse,
      Code.postconditionEvaluationError, Code.possibleUnwitnessed:
      return 10
    case Code.valueAssertFailed: return 14
    case 2222...2245, 2272...2274, 2280...2281, 2288, 5001...5007: return 151
    case Code.parsingFailed, Code.parsingFailed2: return 150
    default: return 255
    }
  }
}
