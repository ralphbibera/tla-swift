import Foundation

private let rewriteFlagNames = ["rwsetext", "rw", "rw+"]

func tlapmPrinterOptions(_ options: ProofArguments) -> PrinterOptions {
  PrinterOptions(
    isShowingHidden: options.debug.contains("hidden"),
    isShowingAllDefinitions: options.debug.contains("alldefs"),
    isTemporal: false)
}

func tlapmBackendSettings(_ options: ProofArguments) throws -> BackendSettings {
  let environment = ProcessInfo.processInfo.environment
  let isArithmetic = !options.debug.contains("disable_arithmetic")
  var rewriteLevel = 0
  for (index, flag) in rewriteFlagNames.enumerated() where options.debug.contains(flag) {
    rewriteLevel = index + 1
  }
  let isTyped = options.debug.contains("smarter_types") && isArithmetic
  let isFlattened =
    !options.has("--noflatten")
    && ["yes", "true", nil].contains(environment["TLAPM_FLATTEN"])
  return BackendSettings(
    defaultMethods: try options.value("--method").map(parseDefaultMethods),
    stretch: options.value("--stretch").flatMap(parseOcamlFloat) ?? 1,
    isFlattened: isFlattened,
    smtLogic: options.debug.contains("disable_arithmetic")
      ? "UF" : (options.value("--smt-logic") ?? "UFNIA"),
    smtEncoding: SmtEncoding(
      isArithmetic: isArithmetic, rewriteLevel: rewriteLevel,
      isSetExtensional: !options.debug.contains("no_smt_set_extensionality"),
      isTyped: isTyped))
}

private func tlapmIsFingerprinted(_ options: ProofArguments) -> (PrintedObligation) -> Bool {
  let forgotten: [Int]
  if let values = options.values("--nofpl") {
    forgotten = values.map { parseOcamlInt($0) ?? 0 }
  } else {
    forgotten = [0, 0]
  }
  let start = forgotten.count > 0 ? forgotten[0] : 0
  let end = forgotten.count > 1 ? forgotten[1] : 0
  return { obligation in
    if options.has("--nofp") { return false }
    if let locus = obligation.locus, locus.startLine >= start, locus.endLine <= end {
      return false
    }
    return true
  }
}

private func compactSeconds(_ milliseconds: Double) -> String {
  if milliseconds.isInfinite { return "inf" }
  return String(format: "%.6g", milliseconds / 1000)
}

private func printAttempt(
  _ obligation: PrintedObligation, _ attempt: ProofAttempt, _ printing: PrinterOptions
) {
  let method = attempt.method
  let timeLimitMs = method.timeLimitMs
  let isDecided: Bool
  var timeUsedMs: Double?
  switch attempt {
  case .decided(_, _, _, let used, _, _, _):
    isDecided = true
    timeUsedMs = used
  default:
    isDecided = false
  }
  let used: String
  if isDecided, let timeUsedMs {
    let percent: Int
    if timeLimitMs.isFinite && timeLimitMs > 0 {
      percent = Int((100 * timeUsedMs / timeLimitMs).rounded())
    } else {
      percent = 0
    }
    used = "; time-used: \(String(format: "%.1f", timeUsedMs / 1000)) (\(percent)%)"
  } else {
    used = ""
  }
  let times: String
  if timeLimitMs == 0 {
    times = ""
  } else {
    times = "time-limit: \(compactSeconds(timeLimitMs))\(used)"
  }
  let methodText = [method.tactic, times].compactMap { $0 }.filter { !$0.isEmpty }.joined(
    separator: "; ")
  let reason = getFailureReason(attempt)
  let isProved = isProvedAttempt(attempt)
  var isReused = false
  var note: String?
  var shipped: String?
  switch attempt {
  case .decided(_, _, _, _, _, let decidedNote, _):
    note = decidedNote
  case .refused(_, let refusal):
    note = "\(refusal)\nObligation:\n\n"
  case .unavailable(_, let warning, let unavailableShipped):
    note = "\n\\* \(warning)\n"
    shipped = unavailableShipped
  case .reused(_, _, _, let reusedShipped):
    isReused = true
    shipped = reusedShipped
  default:
    break
  }
  var fields = ["prover:\(method.prover)"]
  if !methodText.isEmpty { fields.append("meth:\(methodText)") }
  if let reason { fields.append("reason:\(reason)") }
  fields.append("already:\(isReused)")
  if !isProved {
    let body: String
    if let shipped {
      body = shipped
    } else {
      var temporalPrinting = printing
      temporalPrinting.isTemporal = method.prover == "ls4"
      body = (try? formatNormalized(obligation, attempt, temporalPrinting)) ?? obligation.text
    }
    let prefix = isReused ? "" : (note ?? "\n")
    fields.append("obl:\(prefix)\(body)")
  }
  toolboxMessage([
    "type:obligation", "id:\(obligation.id)", "loc:\(formatLocus(obligation.locus))",
    "status:\(isProved ? "proved" : "failed")",
  ] + fields)
}

private func printFailedObligation(_ obligation: PrintedObligation, _ reason: String) {
  toolboxMessage([
    "type:obligation", "id:\(obligation.id)", "loc:\(formatLocus(obligation.locus))",
    "status:failed", "prover:fail", "meth:time-limit: inf", "reason:\(reason)",
    "already:false", "obl:\(obligation.text)",
  ])
}

private func printObligationMessage(
  _ obligation: PrintedObligation, _ status: String, _ fields: [String]
) {
  toolboxMessage(
    [
      "type:obligation", "id:\(obligation.id)", "loc:\(formatLocus(obligation.locus))",
      "status:\(status)",
    ] + fields)
}

private func printProofWarning(_ warning: ObligationWarning, _ isToolbox: Bool) {
  switch warning.channel {
  case .stdout:
    print(warning.text)
  case .toolbox:
    if isToolbox {
      toolboxMessage(["type:warning", "msg:\(warning.text)"])
    } else {
      proofError(warning.text)
    }
  case .toolboxOnly:
    if isToolbox { toolboxMessage(["type:warning", "msg:\(warning.text)"]) }
  case .stderr, .error:
    proofError(warning.text)
  }
}

struct ProofModuleInput {
  let name: String
  let location: Locus?
  let obligations: [PrintedObligation]
  let summary: ModuleSummary
  let file: String
  let sources: Set<String>
}

typealias InspectedProofModule = ProofModuleInput

private struct ProofModuleSettings {
  let isToolbox: Bool
  let isProving: Bool
  let workers: Int
  let isFingerprinted: (PrintedObligation) -> Bool
  let fingerprints: FingerprintStore
  let backends: BackendSettings
  let printing: PrinterOptions
  let isKeepingFiles: Bool
  let smtCommand: String?
}

private func proveModule(
  _ module: ProofModuleInput, _ directory: String, _ fingerprintsPath: String,
  _ settings: ProofModuleSettings, onUnproved: (([PrintedObligation]) -> Void)? = nil
) async throws -> Bool {
  let knownResults = getKnownResults(settings.fingerprints.table)
  let save: ((String, String) -> Void)?
  if settings.isKeepingFiles {
    save = { file, text in
      try? text.write(
        toFile: (directory as NSString).appendingPathComponent(file), atomically: true,
        encoding: .utf8)
    }
  } else {
    save = nil
  }
  var missingHints = Set<String>()
  let reports = try await proveObligations(
    module.obligations,
    ObligationsOptions(
      defaultMethods: settings.backends.defaultMethods,
      stretch: settings.backends.stretch,
      isFlattened: settings.backends.isFlattened,
      smtLogic: settings.backends.smtLogic,
      smtEncoding: settings.backends.smtEncoding,
      workers: settings.workers,
      onReport: { report, obligation in
        for attempt in report.attempts {
          switch attempt {
          case .decided(_, _, _, _, _, _, let errorOutput):
            FileHandle.standardOutput.write(Data(errorOutput.utf8))
          case .missing(_, let reason, let hint):
            if !missingHints.contains(hint) {
              missingHints.insert(hint)
              FileHandle.standardError.write(Data("\(reason)\(hint)\n".utf8))
            }
          case .unavailable(_, let warning, _):
            FileHandle.standardError.write(Data("\(warning)\n".utf8))
          default:
            break
          }
        }
        for warning in report.warnings { printProofWarning(warning, settings.isToolbox) }
        if !settings.isToolbox { return }
        if case .error = obligation.kind {
          printFailedObligation(obligation, "user error")
          return
        }
        for attempt in report.attempts {
          printAttempt(obligation, attempt, settings.printing)
        }
        if case .trivial = report.obligation.status {
          printObligationMessage(obligation, "trivial", ["prover:tlapm", "already:false"])
        }
      },
      results: knownResults.results,
      isFingerprinted: settings.isFingerprinted,
      isProving: settings.isProving,
      onInput: save,
      onOutput: save,
      smtCommand: settings.smtCommand,
      onResults: { knownResults.results = $0 }))
  let theoryPath = (directory as NSString).appendingPathComponent("\(module.name).thy")
  let theory = try encodeProofTheory(
    module.name, reports, module.obligations, settings.backends)
  try theory.write(toFile: theoryPath, atomically: true, encoding: .utf8)
  print("(* created new \(jsonString(theoryPath)) *)")
  try knownResults.save(fingerprintsPath)
  settings.fingerprints.table = knownResults.currentTable
  print("(* fingerprints written in \(jsonString(fingerprintsPath)) *)")
  if !settings.isProving { return false }
  var unproved: [(report: ObligationProofReport, obligation: PrintedObligation)] = []
  for (index, report) in reports.enumerated() {
    switch report.obligation.status {
    case .failed, .unsupported:
      unproved.append((report, module.obligations[index]))
    default:
      break
    }
  }
  onUnproved?(unproved.map(\.obligation))
  if settings.isToolbox {
    for entry in unproved where entry.report.attempts.isEmpty {
      if case .error = entry.obligation.kind { continue }
      printFailedObligation(entry.obligation, "unexpected error")
    }
  }
  for entry in unproved.reversed() {
    let message = renderDoc(
      format(
        "[ERROR]: @[<v2>Could not prove or check:@,%a@]",
        printSequent(entry.obligation.sequent, settings.printing)), maxIndent: 35)
    FileHandle.standardError.write(
      Data("\(getAtPrefix(entry.obligation.locus))\(message)\n".utf8))
  }
  let total = "\(module.obligations.count) obligation\(module.obligations.count > 1 ? "s" : "")"
  if unproved.isEmpty {
    FileHandle.standardError.write(
      Data("\(getAtPrefix(module.location))[INFO]: All \(total) proved.\n".utf8))
  } else {
    FileHandle.standardError.write(
      Data(
        "\(getAtPrefix(module.location))[ERROR]: \(unproved.count)/\(total) failed.\nThere were backend errors processing module `\(jsonString(module.name))`.\n"
          .utf8))
  }
  return !unproved.isEmpty
}

private func runAsyncSynchronously<T>(_ operation: @escaping () async throws -> T) throws -> T {
  let semaphore = DispatchSemaphore(value: 0)
  var result: Result<T, Error>!
  let start: () -> Void = {
    Task {
      do {
        result = .success(try await operation())
      } catch {
        result = .failure(error)
      }
      semaphore.signal()
    }
  }
  if #available(macOS 15.0, *) {
    Task(executorPreference: LargeStackExecutor.shared) {
      do {
        result = .success(try await operation())
      } catch {
        result = .failure(error)
      }
      semaphore.signal()
    }
  } else {
    start()
  }
  semaphore.wait()
  return try result.get()
}

private let unprovedEnding = [
  " tlapm ending abnormally with Failure(\"backend errors: there are unproved obligations\")",
  "Raised at Stdlib.failwith in file \"stdlib.ml\", line 29, characters 17-33",
  "Called from Tlapm_lib.process_module in file \"src/tlapm_lib.ml\", lines 492-493, characters 12-37",
  "Called from Tlapm_lib.main.f in file \"src/tlapm_lib.ml\", line 640, characters 23-43",
  "Called from Stdlib__List.fold_left in file \"list.ml\", line 125, characters 24-34",
  "Called from Tlapm_lib.main in file \"src/tlapm_lib.ml\", line 643, characters 13-40",
  "Called from Tlapm_lib.init in file \"src/tlapm_lib.ml\", line 659, characters 8-59",
  "",
].joined(separator: "\n")

func runProveModule(
  _ module: ProofModuleInput, _ directory: String, _ fingerprintsPath: String,
  _ options: ProofArguments, _ fingerprints: FingerprintStore,
  onUnproved: (([PrintedObligation]) -> Void)? = nil
) throws -> Bool {
  let backends = try tlapmBackendSettings(options)
  let settings = ProofModuleSettings(
    isToolbox: options.toolbox, isProving: !options.has("--noproving"),
    workers: options.workers, isFingerprinted: tlapmIsFingerprinted(options),
    fingerprints: fingerprints, backends: backends, printing: tlapmPrinterOptions(options),
    isKeepingFiles: options.debug.contains("tempfiles"),
    smtCommand: options.value("--solver") ?? ProcessInfo.processInfo.environment["TLAPM_SMT_SOLVER"])
  return try runAsyncSynchronously {
    try await proveModule(
      module, directory, fingerprintsPath, settings, onUnproved: onUnproved)
  }
}

func printUnprovedEnding() {
  proofError(unprovedEnding)
}
