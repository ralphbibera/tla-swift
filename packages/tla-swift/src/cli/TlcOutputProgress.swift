/// tla-ts src/cli/tlc-output.ts
import Foundation

// support/Version.swift currently holds only enum TlcVersion; this mirrors packages/tla-ts/package.json.
let tlcPackageVersion = "0.0.28"

final class Timing {
  var startTime: Int
  var isParsed: Bool
  var livenessStartTime: Int?
  var lastProgress: SearchStatistics?

  init(
    startTime: Int,
    isParsed: Bool = false,
    livenessStartTime: Int? = nil,
    lastProgress: SearchStatistics? = nil
  ) {
    self.startTime = startTime
    self.isParsed = isParsed
    self.livenessStartTime = livenessStartTime
    self.lastProgress = lastProgress
  }
}

func tlcOutputNowMs() -> Int {
  Int((Date().timeIntervalSince1970 * 1000).rounded(.down))
}

func tlcOutputJoinPath(_ first: String, _ second: String) -> String {
  if first.isEmpty { return second }
  if second.isEmpty { return first }
  if second.hasPrefix("/") { return second }
  return first.hasSuffix("/") ? "\(first)\(second)" : "\(first)/\(second)"
}

func tlcOutputResolvePath(_ path: String) -> String {
  let base =
    path.hasPrefix("/")
    ? path : tlcOutputJoinPath(FileManager.default.currentDirectoryPath, path)
  return URL(fileURLWithPath: base).standardizedFileURL.path
}

func printInitialStatesProgress(_ printer: MessagePrinter, _ count: Int) throws {
  try printer.print(
    MessageCode.computingInitProgress,
    .none,
    "Computed \(count) initial states..."
  )
}

func getInitialViolationHeadline(_ status: CheckStatus, _ name: String?) -> (
  code: Int, text: String
) {
  let shownName = name ?? "undefined"
  return status == .invariantViolation
    ? (
      code: MessageCode.invariantViolatedInitial,
      text: "Invariant \(shownName) is violated by the initial state:"
    )
    : (
      code: MessageCode.propertyViolatedInitial,
      text: "Property \(shownName) is violated by the initial state:"
    )
}

private func printInitialStates(_ printer: MessagePrinter, _ initialStates: InitialStates) throws {
  let generated = initialStates.generated
  let distinct = initialStates.distinct
  let date = formatTlcDate(Date())
  if generated == distinct {
    try printer.print(
      MessageCode.initGenerated1,
      .none,
      "Finished computing initial states: \(distinct) distinct state\(distinct == 1 ? "" : "s") generated at \(date)."
    )
    return
  }
  try printer.print(
    MessageCode.initGenerated2,
    .none,
    "Finished computing initial states: \(generated) state\(generated == 1 ? "" : "s") generated, with \(distinct) of them distinct at \(date)."
  )
}

private func formatGroupedCount(_ count: Int) -> String {
  let raw = Array(String(count).utf8)
  let isNegative = raw.first == UInt8(ascii: "-")
  let digitsStart = isNegative ? 1 : 0
  let digitCount = raw.count - digitsStart
  if digitCount <= 3 { return String(count) }
  var result: [UInt8] = []
  result.reserveCapacity(raw.count + (digitCount - 1) / 3)
  if isNegative { result.append(UInt8(ascii: "-")) }
  for index in 0..<digitCount {
    if index > 0 && (digitCount - index) % 3 == 0 {
      result.append(UInt8(ascii: ","))
    }
    result.append(raw[digitsStart + index])
  }
  return String(decoding: result, as: UTF8.self)
}

func printProgress(
  _ printer: MessagePrinter,
  _ statistics: SearchStatistics,
  _ rates: (generated: Int, distinct: Int)? = nil
) throws {
  func getRate(_ rate: Int?, _ unit: String) -> String {
    guard let rate else { return "" }
    return " (\(formatGroupedCount(rate)) \(unit)/min)"
  }
  try printer.print(
    MessageCode.progress,
    .none,
    "Progress(\(max(statistics.depth, 1))) at \(formatTlcDate(Date())): \(formatGroupedCount(statistics.generatedStates)) states generated\(getRate(rates?.generated, "s")), \(formatGroupedCount(statistics.distinctStates)) distinct states found\(getRate(rates?.distinct, "ds")), \(formatGroupedCount(statistics.queuedStates)) states left on queue."
  )
}

private func getCoverageCode(_ kind: CoverageKind) -> Int {
  switch kind {
  case .`init`: return MessageCode.coverageInit
  case .next: return MessageCode.coverageNext
  case .invariant, .implied: return MessageCode.coverageProperty
  case .constraint: return MessageCode.coverageConstraint
  }
}

private let coverageOverhead = 5 * 60_000

func printCoverage(_ printer: MessagePrinter, _ coverage: CoverageReport, _ startTime: Int) throws {
  let is174 = printer.version == .v174
  let heading = "The coverage statistics at \(formatTlcDate(Date()))"
  try printer.print(
    MessageCode.coverageStart,
    .none,
    is174
      ? heading
      : "\(heading) (see https://explain.tlapl.us/module-coverage-statistics for how to interpret the following statistics)."
  )
  if !is174 {
    for variable in coverage.variables {
      try printer.print(
        MessageCode.coverageVariable,
        .none,
        "<\(variable.label)>: \(getNumberText(variable.distinct))"
      )
    }
  }
  for relation in coverage.relations {
    if is174 && (relation.kind == .constraint || relation.kind == .implied) { continue }
    let code = getCoverageCode(relation.kind)
    try printer.print(
      code,
      .none,
      code == MessageCode.coverageProperty
        ? "<\(relation.label)>"
        : "<\(relation.label)>: \(relation.distinct):\(relation.generated)"
    )
    for expression in relation.expressions {
      let location =
        "  \(String(repeating: "|", count: max(0, expression.depth)))\(expression.location)"
      if expression.cost > 0 {
        try printer.print(
          MessageCode.coverageValueCost,
          .none,
          "\(location): \(expression.count):\(expression.cost)"
        )
      } else {
        try printer.print(MessageCode.coverageValue, .none, "\(location): \(expression.count)")
      }
    }
  }
  if tlcOutputNowMs() - startTime > coverageOverhead {
    try printer.print(
      MessageCode.coverageEndOverhead,
      .none,
      "End of statistics (please note that for performance reasons large models\nare best checked with coverage and cost statistics disabled)."
    )
  } else {
    try printer.print(MessageCode.coverageEnd, .none, "End of statistics.")
  }
}

func getClassPath(_ directory: String, _ module: String) -> String {
  tlcOutputJoinPath(directory, "\(module).class")
}

func printCheckProgress(
  _ printer: MessagePrinter,
  _ progress: CheckProgress,
  _ timing: Timing,
  _ directory: String
) throws {
  switch progress {
  case .parsed:
    timing.isParsed = true
    if printer.isTool {
      try printer.print(MessageCode.sanyFinished, .none, "SANY finished.")
    }
    try printer.print(
      MessageCode.starting,
      .none,
      "Starting... (\(formatTlcDate(Date())))"
    )
  case .constantLevelInvariant(let name):
    if printer.version == .v174 { return }
    try printer.print(
      MessageCode.constantLevelInvariant,
      .warning,
      "The invariant \(name) is a constant-level formula (i.e., it contains no variables, primes, or temporal operators) and evaluates to TRUE. To assert constant-level formulas in your spec, use ASSUME ConstInv. If you optionally want to give the assumption a name, write ASSUME YourAssumption == ConstInv instead. See https://explain.tlapl.us/assumptions-and-invariants for additional details."
    )
  case .stateLevelProperty(let name):
    if printer.version == .v174 { return }
    try printer.print(
      MessageCode.stateLevelProperty,
      .warning,
      "The formula \(name) is a state-level formula, but it was used as a PROPERTY (or PROPERTIES), where a temporal formula is typically expected. State-level formulas used as PROPERTY or PROPERTIES are only checked in the initial state. To verify that the formula \(name) holds in all states of every behavior, use INVARIANT \(name) instead. Alternatively, applying the \"always\" temporal operator ([]) to the state-level formula \(name) changes it into a temporal formula, asserting that \(name) holds in all states of every behavior. See https://explain.tlapl.us/invariants-and-properties for additional details."
    )
  case .livenessInitializing(let isSymmetric, let isConstrained):
    if isSymmetric {
      try printer.print(
        MessageCode.livenessSymmetry,
        .warning,
        "Declaring symmetry during liveness checking is dangerous. It might cause TLC to miss violations of the stated liveness properties. Please check liveness without symmetry defined."
      )
    }
    if isConstrained && printer.version == .v174 {
      try printer.print(
        MessageCode.livenessConstraints,
        .warning,
        "Declaring state or action constraints during liveness checking is dangerous: Please read section 14.3.5 on page 247 of Specifying Systems (https://lamport.azurewebsites.net/tla/book.html) and optionally the discussion at https://discuss.tlapl.us/msg00994.html for more details."
      )
    }
  case .livenessPrepared(let branches):
    try printer.print(
      MessageCode.temporalBranches,
      .none,
      "Implied-temporal checking--satisfiability problem has \(branches) branches."
    )
  case .javaOverride(let override):
    let location = URL(
      fileURLWithPath: tlcOutputResolvePath(getClassPath(directory, override.module))
    )
    .absoluteString
    let normalizedLocation =
      location.hasPrefix("file:///") ? "file:/" + location.dropFirst(8) : location
    try printer.print(
      override.isMatched ? MessageCode.javaOverrideLoaded : MessageCode.javaOverrideMismatch,
      override.isMatched ? .none : .warning,
      "\(override.isMatched ? "Loading" : "Failed to match") \(override.operator) operator override from \(normalizedLocation) with signature: <Java Method: \(override.signature)>."
    )
  case .initialStatesStarted:
    try printer.print(MessageCode.computingInit, .none, "Computing initial states...")
  case .initialStatesProgress(let initialProgress):
    try printInitialStatesProgress(printer, initialProgress.count)
  case .initialStatesComputed(let initialStates):
    try printInitialStates(printer, initialStates)
  case .progress(let statistics):
    let last = timing.lastProgress
    timing.lastProgress = statistics
    // TLC divides the states since its last report by its progress interval, whatever the time since.
    try printProgress(
      printer,
      statistics,
      (
        generated: statistics.generatedStates - (last?.generatedStates ?? 0),
        distinct: statistics.distinctStates - (last?.distinctStates ?? 0)
      )
    )
    if let coverage = statistics.coverage {
      try printCoverage(printer, coverage, timing.startTime)
    }
  case .livenessStarted(let branches, let isComplete, let states, let statistics):
    timing.livenessStartTime = tlcOutputNowMs()
    if isComplete { try printProgress(printer, statistics) }
    let branchPrefix = branches > 1 ? "\(branches) branches of " : ""
    try printer.print(
      MessageCode.checkingTemporal,
      .none,
      "Checking \(branchPrefix)temporal properties for the \(isComplete ? "complete" : "current") state space with \(states) total distinct states at (\(formatTlcDate(Date())))"
    )
  case .livenessFinished:
    try printLivenessEnd(printer, timing)
  case .livenessSkipped(let statistics):
    try printProgress(printer, statistics)
  case .endlessCounter:
    return
  case .sequentialFallback(let string):
    writeStderr(
      "Warning: the search ordered the string \(quoteJsonString(string)) against another string it created, so tla-swift checks the model again with one worker. Workers don't agree on the order of strings the search creates.\n"
    )
  case .oneWorker:
    writeStderr(
      "Warning: tla-swift checks this model with one worker, as its workers can't share this search.\n"
    )
  case .warning(let warning):
    try printer.print(warning.code, .warning, warning.text)
  case .violation(let violationProgress):
    _ = try printViolation(violationProgress.status, violationProgress.violation, printer)
  case .failure(let failure):
    try printFailure(failure, printer)
  }
}

func printLivenessEnd(_ printer: MessagePrinter, _ timing: Timing) throws {
  guard let livenessStartTime = timing.livenessStartTime else { return }
  try printer.print(
    MessageCode.checkingTemporalEnd,
    .none,
    "Finished checking temporal properties in \(formatTlcDuration(tlcOutputNowMs() - livenessStartTime)) at \(formatTlcDate(Date()))"
  )
  timing.livenessStartTime = nil
}

func printWelcome(_ printer: MessagePrinter) throws {
  try printer.print(
    MessageCode.version, .none, "TLC2 Version \(tlcPackageVersion) (rev: tla-swift)")
}

func printCommandLineError(_ isTool: Bool, _ innerVersion: TlcVersion, _ message: String) throws
  -> Int
{
  let printer = createMessagePrinter(MessagePrinterOptions(isTool: isTool, version: innerVersion))
  try printWelcome(printer)
  try printer.print(
    MessageCode.commandLineError,
    .error,
    "\(message)\nUsage: java tlc2.TLC [-help] [-option] inputfile"
  )
  return 1
}

private func getSystemInfo() -> (osType: String, osRelease: String, arch: String) {
  var info = utsname()
  uname(&info)
  func decode<T>(_ tuple: T) -> String {
    withUnsafePointer(to: tuple) { pointer in
      pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { cString in
        String(cString: cString)
      }
    }
  }
  return (decode(info.sysname), decode(info.release), decode(info.machine))
}

// TLC prints the JVM's default direct memory limit and its default fingerprint set and state queue.
func printStartupBanner(_ printer: MessagePrinter, _ args: SeededArguments) throws {
  let processInfo = ProcessInfo.processInfo
  let system = getSystemInfo()
  let heapMb = Int(processInfo.physicalMemory / 1024 / 1024)
  let bits = MemoryLayout<Int>.size * 8
  let workers =
    "\(args.workers) worker\(args.workers == 1 ? "" : "s") on \(processInfo.activeProcessorCount) cores with \(heapMb)MB heap and 64MB offheap memory [pid: \(processInfo.processIdentifier)] (\(system.osType) \(system.osRelease) \(system.arch), Swift \(bits)bit"
  if args.mode == .modelCheck && args.dfidDepth != nil {
    try printer.print(
      MessageCode.depthFirstModelChecking,
      .none,
      "Running depth-first search Model-Checking with fp \(args.fingerprintIndex) and seed \(args.seed) with \(workers))."
    )
    return
  }
  if args.mode == .modelCheck {
    try printer.print(
      MessageCode.modelChecking,
      .none,
      "Running breadth-first search Model-Checking with fp \(args.fingerprintIndex) and seed \(args.seed) with \(workers), MSBDiskFPSet, DiskStateQueue)."
    )
    return
  }
  try printer.print(
    MessageCode.simulating,
    .none,
    "Running \(args.scheduler == .rl ? "RL" : "Random") Simulation with seed \(args.seed) with \(workers))."
  )
}
