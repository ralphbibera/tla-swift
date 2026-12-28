import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

enum Severity: Int {
  case none = 0
  case error = 1
  case tlcBug = 2
  case warning = 3
  case state = 4
}

/// Where the checker writes its output, in TLC's plain or `-tool` format.
public final class Reporter {
  public var isToolMode = false
  public var showsWarnings = true
  public var suppressedCodes: Set<Int> = []
  public var errorCodes: Set<Int> = []
  public var onWarningAsError: ((Int) -> Void)?
  private let write: (String) -> Void
  private var warningHistory: Set<String> = []
  private var pendingEvaluationWarning: String?
  private var deferredReports: [() -> Void] = []
  private let lock = NSRecursiveLock()

  public init(write: @escaping (String) -> Void) {
    self.write = write
  }

  func line(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    write(text + "\n")
  }

  func append(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    write(text)
  }

  func formatNested(_ code: Int, _ severity: Severity = .none, _ parameters: [String] = [])
    -> String
  {
    let text = format(code, parameters)
    guard isToolMode else { return text }
    return "@!@!@STARTMSG \(code):\(severity.rawValue) @!@!@\n\(text)\n@!@!@ENDMSG \(code) @!@!@"
  }

  func report(_ code: Int, _ severity: Severity = .none, _ parameters: [String] = []) {
    guard !suppressedCodes.contains(code) else { return }
    line(wrap(code, severity, format(code, parameters)))
  }

  func deferReport(_ code: Int, _ severity: Severity = .none, _ parameters: [String] = []) {
    lock.lock()
    defer { lock.unlock() }
    deferredReports.append { [weak self] in self?.report(code, severity, parameters) }
  }

  func flushDeferredReports() {
    lock.lock()
    let reports = deferredReports
    deferredReports = []
    lock.unlock()
    for report in reports { report() }
  }

  func error(_ code: Int, _ parameters: [String] = []) {
    line(wrap(code, .error, format(code, parameters)))
  }

  public func generalError(_ message: String) {
    line(wrap(Code.general, .error, message))
  }

  public func unexpectedException(_ exception: String, _ detail: String) {
    let text = """
      TLC threw an unexpected exception.
      This was probably caused by an error in the spec or model.
      See the User Output or TLC Console for clues to what happened.
      The exception was a \(exception)
      : \(detail)
      """
    line(wrap(Code.general, .error, text))
  }

  public func commandLineError(_ message: String) {
    line(wrap(Code.wrongCommandlineParamsTLC, .error, format(Code.wrongCommandlineParamsTLC, [message])))
  }

  func unexpectedRuntimeError(_ detail: String) {
    let header = """
      TLC threw an unexpected exception.
      This was probably caused by an error in the spec or model.
      See the User Output or TLC Console for clues to what happened.
      The exception was a java.lang.RuntimeException
      """
    if isToolMode {
      line(
        wrap(
          Code.general, .error,
          header + "\n:@!@!@STARTMSG \(Code.general):0 @!@!@\n" + detail
            + "\n@!@!@ENDMSG \(Code.general) @!@!@"))
    } else {
      line(wrap(Code.general, .error, header + "\n: " + detail))
    }
  }

  func runtimeInvariantParseFailure(_ detail: String) {
    let lineTwo = "Parsing or semantic analysis failed." + detail
    if isToolMode {
      line("@!@!@STARTMSG \(Code.parsingFailed2):1 @!@!@")
      line("Parsing or semantic analysis failed.@!@!@STARTMSG \(Code.parsingFailed2):0 @!@!@")
      line(lineTwo)
      line("@!@!@ENDMSG \(Code.parsingFailed2) @!@!@")
      line("@!@!@ENDMSG \(Code.parsingFailed2) @!@!@")
    } else {
      line("Error: Parsing or semantic analysis failed." + lineTwo)
    }
  }

  public static func exitStatus(for code: Int) -> Int32 {
    ExitStatus.get(for: code)
  }

  func warnDuringEvaluation(_ code: Int, _ parameters: [String] = []) {
    let message = wrap(code, .none, format(code, parameters))
    guard warningHistory.insert(message).inserted else { return }
    guard !suppressedCodes.contains(code) else { return }
    pendingEvaluationWarning = message
  }

  func takePendingEvaluationWarning() -> String? {
    defer { pendingEvaluationWarning = nil }
    return pendingEvaluationWarning
  }

  func warn(_ code: Int, _ parameters: [String] = []) {
    if errorCodes.contains(code) {
      line(wrap(code, .error, format(code, parameters)))
      onWarningAsError?(code)
      return
    }
    guard showsWarnings else { return }
    lock.lock()
    defer { lock.unlock() }
    let text = format(code, parameters)
      + (!isToolMode && warningHistory.isEmpty
        ? "\n(Use the -nowarning option to disable this warning.)" : "")
    let message = wrap(code, .warning, text)
    guard warningHistory.insert(message).inserted else { return }
    guard !suppressedCodes.contains(code) else { return }
    line(message)
  }

  func wrap(_ code: Int, _ severity: Severity, _ text: String, tool: Bool = true) -> String {
    if isToolMode && tool {
      return "@!@!@STARTMSG \(code):\(severity.rawValue) @!@!@\n\(text)\n@!@!@ENDMSG \(code) @!@!@"
    }
    let prefix: String
    switch severity {
    case .none: prefix = ""
    case .error: prefix = "Error: "
    case .tlcBug: prefix = "TLC Bug: "
    case .warning: prefix = "Warning: "
    case .state: prefix = "State "
    }
    return prefix + text + (severity == .error && isToolMode ? "\n--End Error." : "")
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
        : count == 2
          ? "Successor state is not completely specified by the next-state action. The following variable%1% not defined: %2%.\n"
          : "Successor state is not completely specified by the next-state action.\n"
    case Code.invariantViolatedLevel:
      template =
        "The invariant %1% is not a state predicate (one with no primes or temporal operators)."
        + (count > 1 ? "%2%" : "")
    case Code.invariantEvaluationFailed:
      template =
        count == 1 ? "Evaluating invariant %1% failed." : count == 2 ? "Evaluating invariant %1% failed.\n%2%" : ""
    case Code.actionPropertyEvaluationFailed:
      template =
        count == 1 ? "Evaluating action property %1% failed." : count == 2 ? "Evaluating action property %1% failed.\n%2%" : ""
    case Code.temporalPropertyViolated:
      if count == 0 { return "Temporal properties were violated.\n" }
      if count == 1 { return "Temporal property \(parameters[0]) was violated.\n" }
      if count == 2 {
        return "Temporal properties \(parameters[0]) and \(parameters[1]) were violated.\n"
      }
      return "Temporal properties " + parameters.dropLast().joined(separator: ", ")
        + ", and \(parameters.last ?? "") were violated.\n"
    case Code.backToState:
      if count == 1 {
        template = isToolMode ? "%1%: Back to state\n" : "Back to state %1%\n"
      } else if count == 2 {
        template = isToolMode ? "%1%: Back to state: %2%\n" : "Back to state %1%: %2%\n"
      } else {
        template = ""
      }
    case Code.checkParamUnrecognized:
      template = count == 1 ? "Unrecognized option: %1%" : count == 2 ? "Unrecognized option in file %2%: %1%" : ""
    case Code.liveCannotHandleFormula:
      template =
        count == 1 ? "TLC cannot handle the temporal formula %1%" : count >= 2 ? "TLC cannot handle the temporal formula %1%:\n%2%" : ""
    case Code.initialState:
      if count >= 1, parameters[0].isEmpty {
        return "While working on the initial state:\n\(count > 1 ? parameters[1] : "")"
      }
      template = "%1%\nWhile working on the initial state:\n%2%"
    case Code.starting: return "Starting... (\(Self.timestamp))"
    case Code.finished: return "Finished in \(parameters[0]) at (\(Self.timestamp))"
    case Code.modeModelChecking:
      template =
        "Running breadth-first search Model-Checking with fp %13% and seed %12% with %1% worker%2% on %3% cores with %10%MB heap and %11%MB offheap memory"
        + (count >= 14 && !parameters[13].isEmpty ? " [pid: %14%]" : "%14%")
        + " (%4% %5% %6%, %7% %8% %9%, %15%, %16%)."
    case Code.modeDepthFirst:
      template =
        "Running depth-first search Model-Checking with fp %13% and seed %12% with %1% worker%2% on %3% cores with %10%MB heap and %11%MB offheap memory"
        + (count >= 14 && !parameters[13].isEmpty ? " [pid: %14%]" : "%14%")
        + " (%4% %5% %6%, %7% %8% %9%)."
    case Code.modeSimulation:
      template =
        "Running %14% Simulation with seed %1% with %2% worker%3% on %4% cores with %11%MB heap and %12%MB offheap memory"
        + (count >= 13 && !parameters[12].isEmpty ? " [pid: %13%]" : "%13%")
        + " (%5% %6% %7%, %8% %9% %10%)."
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
        count == 1
        ? "Model checking completed. No error has been found.\n  Estimates of the probability that TLC did not check all reachable states\n  because two distinct states had the same fingerprint:\n  calculated (optimistic):  %1%"
        : "Model checking completed. No error has been found.\n  Estimates of the probability that TLC did not check all reachable states\n  because two distinct states had the same fingerprint:\n  calculated (optimistic):  %1%\n  based on the actual fingerprints:  %2%"
    case Code.progressStats:
      template =
        count == 6
        ? "Progress(%1%) at \(Self.timestamp): %2% states generated (%5% s/min), %3% distinct states found (%6% ds/min), %4% states left on queue."
        : "Progress(%1%) at \(Self.timestamp): %2% states generated, %3% distinct states found, %4% states left on queue."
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
        count == 1
        ? "TLC requires %1% not to take any argument."
        : count == 2 ? "TLC requires %1% not to take any argument, but one was given: %2%" : ""
    case Code.statePrint2: template = "%1%: %2%\n%3%"
    case Code.statePrint3: template = "%1%: Stuttering"
    default: template = MessageCatalog.templates[code] ?? ""
    }
    return Self.substitute(template, parameters)
  }

  private static func substitute(_ template: String, _ parameters: [String]) -> String {
    var result = template
    for (index, parameter) in parameters.enumerated() {
      result = result.replacingOccurrences(of: "%\(index + 1)%", with: parameter)
    }
    return result
  }
}

extension Reporter {
  static func successParameters(distinct: Int, generated: Int, fingerprints: [UInt64]) -> [String] {
    let optimistic = Double(distinct) * (Double(generated) - Double(distinct)) / 18_446_744_073_709_551_616
    var parameters = ["val = " + formatProbability(optimistic)]
    if optimistic >= 1e-10, let distance = fingerprintDistance(fingerprints), distance > 0 {
      let actual = 1.0 / Double(distance)
      parameters.append("val = " + formatProbability(actual))
    }
    return parameters
  }

  static func fingerprintDistance(_ fingerprints: [UInt64]) -> UInt64? {
    guard fingerprints.count > 1 else { return nil }
    let sorted = fingerprints.map { Int64(bitPattern: $0) }.sorted()
    var narrowest: UInt64?
    for index in 1..<sorted.count {
      let left = sorted[index - 1]
      let right = sorted[index]
      guard (left < 0) == (right < 0) else { continue }
      let gap = UInt64(bitPattern: right &- left)
      if gap > 0, narrowest == nil || gap < narrowest! { narrowest = gap }
    }
    if let narrowest { return narrowest }
    let left = sorted[sorted.count - 1]
    let right = sorted[0]
    return UInt64(bitPattern: right &- left)
  }

  static func formatProbability(_ value: Double) -> String {
    if value == 0 { return "0.0" }
    let magnitude = abs(value)
    var text = String(format: "%.2g", value)
    if text.contains("e") {
      let parts = text.lowercased().split(separator: "e")
      var mantissa = String(parts[0])
      if !mantissa.contains(".") { mantissa += ".0" }
      return "\(mantissa)E\(Int(parts[1])!)"
    }
    if magnitude < 1e-3 {
      let sign = value < 0 ? "-" : ""
      let body = text.drop(while: { $0 == "-" })
      let fraction = body.split(separator: ".").last.map(String.init) ?? ""
      let zeros = fraction.prefix(while: { $0 == "0" }).count
      let digits = fraction.dropFirst(zeros)
      let mantissa = digits.count <= 1 ? "\(digits).0" : String(digits)
      return "\(sign)\(mantissa)E-\(zeros + 1)"
    }
    text = text.replacingOccurrences(of: "E+", with: "E")
    if !text.contains(".") { text += ".0" }
    return text
  }
}

/// Exit codes that TLC gives each kind of outcome.
enum ExitStatus {
  static func get(for code: Int) -> Int32 {
    switch code {
    case 0: return 0
    case Code.liveFormulaTautology: return 77
    case Code.stateNotCompletelySpecifiedNext, Code.statesAndNoNextAction, Code.nestedExpression,
      Code.fingerprintException, Code.moduleCompareValue:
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

extension Reporter {
  public static let buildVersion: String = {
    let now = Date()
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy.MM.dd.HHmmss"
    return formatter.string(from: now)
  }()

  public func printWelcome() {
    report(Code.version, .none, ["Version \(Self.buildVersion) (rev: tla-swift)"])
  }

  static func formatDuration(_ milliseconds: Int) -> String {
    let seconds = (milliseconds / 1000) % 60
    let minutes = (milliseconds / 60_000) % 60
    let hours = milliseconds / 3_600_000
    func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    if milliseconds > 86_400_000 { return "\(hours / 24)d \(pad(hours % 24))h" }
    if milliseconds > 3_600_000 { return "\(pad(hours % 24))h \(pad(minutes))min" }
    if milliseconds > 60_000 { return "\(pad(minutes))min \(pad(seconds))s" }
    return "\(pad(seconds))s"
  }

  private static func swiftCompilerVersion() -> String {
    #if compiler(>=6.3)
    return "6.3"
    #elseif compiler(>=6.2)
    return "6.2"
    #elseif compiler(>=6.1)
    return "6.1"
    #elseif compiler(>=6.0)
    return "6.0"
    #else
    return "5"
    #endif
  }

  private static func unameField<T>(_ value: inout T) -> String {
    withUnsafePointer(to: &value) { pointer in
      pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) {
        String(cString: $0)
      }
    }
  }

  private static func systemDescription() -> String {
    var info = utsname()
    uname(&info)
    let system = unameField(&info.sysname)
    let release = unameField(&info.release)
    let machine = unameField(&info.machine)
    let bits = MemoryLayout<Int>.size * 8
    return "\(system) \(release) \(machine), Swift \(swiftCompilerVersion()) \(bits)bit"
  }

  public func printStartupBanner(_ options: CheckOptions) {
    let cores = ProcessInfo.processInfo.activeProcessorCount
    let heap = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
    let workers = options.workers
    let workersText =
      "\(workers) worker\(workers == 1 ? "" : "s") on \(cores) cores with \(heap)MB heap and 64MB offheap memory [pid: \(ProcessInfo.processInfo.processIdentifier)] (\(Self.systemDescription())"
    let seed = options.seed
    let fp = options.fingerprintPolynomial
    if options.isSimulation {
      let scheduler = options.simulationScheduler == "rl" ? "RL" : "Random"
      line(
        wrap(
          Code.modeSimulation, .none,
          "Running \(scheduler) Simulation with seed \(seed) with \(workersText))."))
    } else if options.depthFirstDepth != nil {
      line(
        wrap(
          Code.modeDepthFirst, .none,
          "Running depth-first search Model-Checking with fp \(fp) and seed \(seed) with \(workersText))."))
    } else {
      line(
        wrap(
          Code.modeModelChecking, .none,
          "Running breadth-first search Model-Checking with fp \(fp) and seed \(seed) with \(workersText), MSBDiskFPSet, DiskStateQueue)."))
    }
  }
}

