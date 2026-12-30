/// tla-ts src/cli/tlapm.ts
import Foundation

private enum ArgumentValueKind {
  case int
  case float
  case string
}

private struct TlapmArgument {
  let name: String
  let values: [ArgumentValueKind]
  let doc: String
}

private let blankArgument = TlapmArgument(name: "", values: [], doc: " ")

private let tlapmArguments: [TlapmArgument] = [
  blankArgument,
  TlapmArgument(name: "(basic options)", values: [], doc: " "),
  blankArgument,
  TlapmArgument(name: "--help", values: [], doc: " show this help message and exit"),
  TlapmArgument(name: "-help", values: [], doc: " (same as --help)"),
  TlapmArgument(name: "--version", values: [], doc: " show version number and exit"),
  TlapmArgument(name: "--verbose", values: [], doc: " produce verbose messages"),
  TlapmArgument(name: "-v", values: [], doc: " (same as --verbose)"),
  blankArgument,
  TlapmArgument(name: "--where", values: [], doc: " show location of standard library and exit"),
  TlapmArgument(name: "--config", values: [], doc: " show configuration and exit"),
  TlapmArgument(
    name: "--summary", values: [], doc: " show summary of theorems (implies -N and not -C)"),
  TlapmArgument(
    name: "--strict",
    values: [],
    doc:
      " report incomplete proofs, empty proof targets and failed obligations as errors and exit with a non-zero status"
  ),
  TlapmArgument(name: "--timing", values: [], doc: " show runtime statistics"),
  blankArgument,
  TlapmArgument(name: "-I", values: [.string], doc: "<dir> add <dir> to search path"),
  TlapmArgument(name: "-d", values: [.string], doc: ""),
  blankArgument,
  TlapmArgument(name: "-k", values: [], doc: " keep going on backend failures"),
  TlapmArgument(name: "-N", values: [], doc: " do not run any backend verifiers"),
  TlapmArgument(name: "-C", values: [], doc: " check proofs in Isabelle/TLA+"),
  blankArgument,
  TlapmArgument(
    name: "--threads", values: [.int], doc: "<int> set number of worker threads to <int>"),
  TlapmArgument(
    name: "--method",
    values: [.string],
    doc: "<meth> set default method to <meth> (try --method help)"),
  TlapmArgument(name: "--solver", values: [.string], doc: "<solver> set SMT solver to <solver>"),
  TlapmArgument(name: "--smt-logic", values: [.string], doc: "<logic> set SMT logic to <logic>"),
  TlapmArgument(name: "--stretch", values: [.float], doc: "<f> multiply all timeouts by <f>"),
  TlapmArgument(name: "--fast-isabelle", values: [], doc: ""),
  blankArgument,
  TlapmArgument(name: "(advanced options)", values: [], doc: " "),
  blankArgument,
  TlapmArgument(name: "--noflatten", values: [], doc: " do not flatten obligations"),
  TlapmArgument(
    name: "--nonormal", values: [], doc: " do not normalize obligations before printing"),
  TlapmArgument(
    name: "--debug", values: [.string], doc: "{[-]<flag>} enable/disable debugging flags"),
  TlapmArgument(name: "--paranoid", values: [], doc: ""),
  TlapmArgument(name: "--isaprove", values: [], doc: ""),
  blankArgument,
  TlapmArgument(name: "--toolbox", values: [.int, .int], doc: "<int><int> toolbox mode"),
  TlapmArgument(
    name: "--toolbox-vsn",
    values: [.int],
    doc: "<int> Toolbox protocol version, 1|2, 1 by default."),
  TlapmArgument(name: "--line", values: [.int], doc: "<int> line to prove"),
  TlapmArgument(
    name: "--wait",
    values: [.int],
    doc: "<time> wait for <time> before printing obligations in progress"),
  TlapmArgument(
    name: "--stdin",
    values: [],
    doc:
      " read the tla file from stdin instead of file system. Only applies if single tla file is provided as input."
  ),
  TlapmArgument(
    name: "--prefer-stdlib",
    values: [],
    doc:
      " prefer built-in standard modules if the module search path contains files with the same names as modules in stdlib."
  ),
  TlapmArgument(
    name: "--parser",
    values: [.string],
    doc: " Set parser backend to use: TLAPM (default) or SANY."),
  TlapmArgument(
    name: "--module-jar",
    values: [.string],
    doc:
      " Add a path to a .jar file containing additional TLA+ modules, such\n        as the community modules. Multiple .jar files can be added by using\n        this option multiple times."
  ),
  TlapmArgument(
    name: "--noproving", values: [], doc: " do not prove, report fingerprinted results only"),
  blankArgument,
  TlapmArgument(
    name: "--printallobs", values: [], doc: " print obligations in all toolbox messages"),
  blankArgument,
  TlapmArgument(name: "--fpdir", values: [.string], doc: ""),
  TlapmArgument(
    name: "--safefp", values: [], doc: " check tlapm, zenon, Isabelle versions for fingerprints"),
  TlapmArgument(
    name: "--nofp",
    values: [],
    doc:
      " do not use existing fingerprints, but overwrite any preexisting fingerprints associated with the current proof obligations, using the newly computed fingerprints and results"
  ),
  TlapmArgument(
    name: "--nofpl",
    values: [.int, .int],
    doc: "<int><int> disable fingerprint use between given lines"),
  TlapmArgument(name: "--cleanfp", values: [], doc: " erase fingerprint file before starting"),
  blankArgument,
  TlapmArgument(
    name: "--erasefp",
    values: [.string, .string],
    doc: "<f><back> erase from file <f> all results of backend <back>"),
  TlapmArgument(
    name: "--printfp",
    values: [.string],
    doc: "<f> print the fingerprints stored in file <f> and quit"),
  TlapmArgument(
    name: "--usefp",
    values: [.string],
    doc: "<f> load fingerprints from file <f> (save as usual)"),
  TlapmArgument(
    name: "--fpp", values: [], doc: " print the fingerprints of obligations in toolbox messages"),
  TlapmArgument(
    name: "--cache-dir",
    values: [.string],
    doc:
      "<directory> save auxiliary and temporary files under <directory>. Alternatively, this directory can be defined via the variable `TLAPM_CACHE_DIR` of the runtime environment. The command-line parameter takes precedence over the environment variable. If neither is specified, the default value is \".tlacache\"."
  ),
]

private func printStdout(_ text: String) {
  writeStdout(text + "\n")
}

private func printStderr(_ text: String) {
  writeStderr(text + "\n")
}

private func getMetavariableLength(_ doc: String) -> Int {
  let units = Array(doc.utf16)
  var index = 0
  while index < units.count && units[index] != 32 { index += 1 }
  while index < units.count && units[index] == 32 { index += 1 }
  return index
}

private func getArgumentUsage() -> String {
  var width = 0
  for argument in tlapmArguments {
    width = max(width, argument.name.utf16.count + getMetavariableLength(argument.doc))
  }
  let lines = tlapmArguments.filter { $0.doc != "" }.map { argument in
    let units = Array(argument.doc.utf16)
    let cut = getMetavariableLength(argument.doc)
    let prefix = String(decoding: units[..<cut], as: UTF16.self)
    let rest = String(decoding: units[cut...], as: UTF16.self)
    let padding = String(repeating: " ", count: width - argument.name.utf16.count - cut)
    return "  \(argument.name) \(prefix)\(padding)\(rest)\n"
  }
  return "Usage: tla tlapm <options> FILE ...\noptions are:\n\(lines.joined())"
}

// Deviation from tlapm: it lists CVC4, which has no more releases.
private let methodHelp = """
  configured methods:

    zenon   -- Zenon
    auto    -- Isabelle with "auto" tactic
    blast   -- Isabelle with "blast" tactic
    force   -- Isabelle with "force" tactic
    smt     -- Default SMT solver
    z3      -- Z3
    cvc5    -- cvc5
    yices   -- Yices
    verit   -- VeriT
    spass   -- SPASS
    zipper  -- Zipperposition
    ls4     -- LS4

    fail    -- Dummy method that always fails
  """

private func getArgumentError(_ args: [String]) throws -> String? {
  var index = 0
  while index < args.count {
    defer { index += 1 }
    let name = args[index]
    if name == "--version" { return nil }
    if !name.hasPrefix("-") { continue }
    guard let argument = tlapmArguments.first(where: { $0.name == name }) else {
      return "unknown option '\(name)'"
    }
    for kind in argument.values {
      index += 1
      if index == args.count { return "option '\(name)' needs an argument" }
      let value = args[index]
      if kind == .int && parseOcamlInt(value) == nil {
        return "wrong argument '\(value)'; option '\(name)' expects an integer"
      }
      if kind == .float && parseOcamlFloat(value) == nil {
        return "wrong argument '\(value)'; option '\(name)' expects a float"
      }
    }
    let value = args[index]
    if name == "--threads" && (parseOcamlInt(value) ?? 0) < 0 {
      return "--threads requires a positive argument"
    }
    if name == "--debug"
      && value.split(separator: ",", omittingEmptySubsequences: false).contains("oldsmt")
    {
      return "--debug oldsmt: the old SMT encoding has been removed"
    }
    if name == "--method" {
      if value == "help" { return nil }
      do {
        _ = try parseDefaultMethods(value)
      } catch let error as TlaProverError {
        return try error.message
      }
    }
  }
  return nil
}

private func isImplicit(_ path: String) -> Bool {
  !path.hasPrefix("/") && !path.hasPrefix("./") && !path.hasPrefix("../")
}

private func getDirectoryPrefix(_ directory: String) -> String {
  directory.isEmpty || directory.hasSuffix("/") ? directory : "\(directory)/"
}

private func posixDirname(_ path: String) -> String {
  let bytes = Array(path.utf8)
  guard !bytes.isEmpty else { return "." }
  var end = bytes.count
  while end > 1 && bytes[end - 1] == 47 { end -= 1 }
  var slash = end - 1
  while slash >= 0 && bytes[slash] != 47 { slash -= 1 }
  if slash < 0 { return "." }
  while slash > 0 && bytes[slash - 1] == 47 { slash -= 1 }
  return String(decoding: bytes[..<(slash == 0 ? 1 : slash)], as: UTF8.self)
}

private func posixJoin(_ directory: String, _ name: String) -> String {
  if directory.isEmpty { return name }
  return directory.hasSuffix("/") ? directory + name : "\(directory)/\(name)"
}

private struct TlapmModuleSource {
  let file: String
  let path: String?
  let source: String
}

private func readSource(_ path: String, _ file: String? = nil) throws -> TlapmModuleSource? {
  guard FileManager.default.fileExists(atPath: path) else { return nil }
  let source = try String(contentsOfFile: path, encoding: .utf8)
  return TlapmModuleSource(file: file ?? path, path: path, source: source)
}

private struct SwiftCompileError: Error {
  let message: String
}

private func compilePrograms(_ files: [String]) throws -> (
  programs: OrderedMap<String, TlapmModuleSource>, isCompiled: Bool, swiftFiles: [String]
) {
  let programs = OrderedMap<String, TlapmModuleSource>()
  var swiftFiles: [String] = []
  for file in files {
    guard FileManager.default.fileExists(atPath: file) else { continue }
    if isSwiftSourcePath(file) {
      swiftFiles.append(file)
      continue
    }
    if isProgramPath(file) {
      throw TlaUnsupportedError(
        "tla-swift can't prove TypeScript or JavaScript sources: \(file); use a .swift or .tla file"
      )
    }
  }
  if swiftFiles.isEmpty { return (programs, false, []) }
  for file in swiftFiles {
    let url = URL(fileURLWithPath: file)
    let stem = url.deletingPathExtension().lastPathComponent
    let base = stem.hasSuffix(".tla") ? String(stem.dropLast(4)) : stem
    let module: String
    do {
      module = try SwiftProofModule.module(file: url)
    } catch let error as SwiftSourceError {
      throw SwiftCompileError(message: "\(file):\(error.line):\(error.column): \(error.message)")
    }
    let directory = url.deletingLastPathComponent().path
    let virtualPath =
      directory.isEmpty || directory == "."
      ? "\(base).tla" : tlcOutputJoinPath(directory, "\(base).tla")
    programs.set(file, TlapmModuleSource(file: virtualPath, path: file, source: module))
  }
  return (programs, true, swiftFiles)
}

private func createModuleReader(
  _ files: [String],
  _ parsed: ParsedArgs,
  _ programs: OrderedMap<String, TlapmModuleSource>
) -> (String) throws -> TlapmModuleSource? {
  var prefixList = ["."]
  for option in parsed.options where option.name == "-I" {
    prefixList.append(contentsOf: option.values)
  }
  if let stdlib = findTlapsDirectories(ProcessInfo.processInfo.environment)
    .map({ posixJoin($0, "stdlib") })
    .first(where: { FileManager.default.fileExists(atPath: $0) })
  {
    prefixList.append(stdlib)
  }
  let prefixes = prefixList.map(getDirectoryPrefix)
  let parentSet = OrderedSet<String>()
  for file in files { parentSet.add(posixDirname(file)) }
  let parents = parentSet.items.reversed().map(getDirectoryPrefix)
  return { input in
    if let program = programs.get(input) { return program }
    let path = input.hasSuffix(".tla") ? input : "\(input).tla"
    // Deviation from tlapm: A missing ./Test.tla must not silently prove a different file on the search path.
    if !isImplicit(path) { return try readSource(path) }
    for prefix in prefixes {
      let file = prefix + path
      if let found = try readSource(isImplicit(file) ? "./\(file)" : file) { return found }
    }
    let moduleName = String(path.dropLast(4))
    if let library = tlapmLibrary[moduleName] {
      return TlapmModuleSource(file: path, path: nil, source: library)
    }
    for prefix in parents {
      if let found = try readSource(prefix + path, path) { return found }
    }
    return nil
  }
}

private func printToolboxMessage(_ fields: [String]) {
  printStderr("@!!BEGIN\n\(fields.map { "@!!\($0)\n" }.joined())@!!END\n")
}

private func printObligationMessage(
  _ obligation: PrintedObligation,
  _ status: String,
  _ fields: [String]
) {
  printToolboxMessage(
    [
      "type:obligation",
      "id:\(obligation.id)",
      "loc:\(formatLocus(obligation.locus))",
      "status:\(status)",
    ] + fields)
}

private enum StrictExitStatus {
  static let failed = 10
  static let incomplete = 11
  static let emptyTarget = 12
  static let all = [failed, incomplete, emptyTarget]
}

private func checkStrictly(
  _ module: ModuleObligations,
  _ isTargeted: Bool,
  _ isSummary: Bool
) -> [Int] {
  let summary = module.summary
  if !isSummary {
    for locus in summary.absent { printStderr("Missing proof at \(getLocusText(locus))") }
    for locus in summary.omitted { printStderr("Omitted proof at \(getLocusText(locus))") }
  }
  let isIncomplete = summary.absent.count + summary.omitted.count > 0
  if isIncomplete {
    printStderr(
      "\(getAtPrefix(module.location))[ERROR]: Proof incomplete in module \(toJsonText(module.name)): \(summary.absent.count) missing, \(summary.omitted.count) omitted proof step(s)."
    )
  }
  let isEmpty = isTargeted && module.obligations.isEmpty
  if isEmpty {
    printStderr(
      "\(getAtPrefix(module.location))[ERROR]: No proof obligation found for the selected target."
    )
  }
  var result: [Int] = []
  if isIncomplete { result.append(StrictExitStatus.incomplete) }
  if isEmpty { result.append(StrictExitStatus.emptyTarget) }
  return result
}

private let tlapmFailureStatus = 3

private let tlapmUsageStatus = 2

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

private struct ErrorSetting {
  let location: String?
  let message: String
}

private func reportAbnormalEnding(
  _ error: TlaProofError,
  _ errorSetting: ErrorSetting,
  _ isToolbox: Bool
) {
  printStderr(" tlapm ending abnormally with \(error.exception)\n")
  if isToolbox {
    printToolboxMessage(
      errorSetting.message.isEmpty
        ? [
          "type:error",
          "url:http://tla.msr-inria.inria.fr/bugs",
          "msg:Oops, this seems to be a bug in TLAPM.\nPlease give feedback to developers.\n\n\n \(error.exception)\n",
        ]
        : [
          "type:warning",
          "msg:\(errorSetting.location.map { "\($0)\n\n" } ?? "")\(errorSetting.message)",
        ])
  }
}

private enum Outcome<Value> {
  case done(Value)
  case aborted(TlaProofError)
}

private func generateObligations(_ generate: () throws -> [ModuleObligations]) throws -> Outcome<
  [ModuleObligations]
> {
  do {
    return .done(try generate())
  } catch let error as TlaProofError {
    return .aborted(error)
  }
}

private func formatPrecision6(_ value: Double) -> String {
  let rounded = Double(String(format: "%.6g", value)) ?? value
  return getNumberText(rounded)
}

private func getAttemptMethod(_ attempt: ProofAttempt) -> Method {
  switch attempt {
  case .decided(let method, _, _, _, _, _, _),
    .error(let method),
    .refused(let method, _),
    .unencoded(let method, _),
    .unavailable(let method, _, _),
    .skipped(let method, _),
    .missing(let method, _, _),
    .cached(let method, _, _),
    .stored(let method, _, _, _),
    .reused(let method, _, _, _):
    return method
  }
}

private func normalizePrefixNewlines(_ input: String) -> String {
  let units = Array(input.utf16)
  var out: [UInt16] = []
  out.reserveCapacity(units.count)
  var index = 0
  while index < units.count {
    let unit = units[index]
    if unit == 13 {
      out.append(10)
      if index &+ 1 < units.count && units[index &+ 1] == 10 { index &+= 1 }
    } else {
      out.append(unit)
    }
    index &+= 1
  }
  return String(utf16CodeUnits: out, count: out.count)
}

private func parsePrefixInputs(_ inputs: [ObligationSource], _ onWarning: Warn) throws {
  let counter = Counter(value: 0)
  for input in inputs {
    if moduleHeader.firstMatch(
      in: input.source, range: NSRange(location: 0, length: (input.source as NSString).length)
    ) == nil {
      throw TlaProofError("No tokens in file")
    }
    let source = normalizePrefixNewlines(input.source)
    let failures: [SyntaxFailure]
    do {
      let tokens = try tokenize(source, isTlapm: true)
      let pragmas = createPragmas(input.file)
      do {
        let module = try parse(source, .tlapm, sourceTokens: tokens, pragmas: pragmas)
        let mule = try createModuleConverter(pragmas, source, counter, true)(module)
        let fileName: String
        if let slash = input.file.lastIndex(of: "/") {
          fileName = String(input.file[input.file.index(after: slash)...])
        } else {
          fileName = input.file
        }
        let name = fileName.hasSuffix(".tla") ? String(fileName.dropLast(4)) : fileName
        if mule.name != name {
          onWarning(
            ObligationWarning(
              text:
                "\(getLocusPrefix(mule.location))Warning: module name \(toJsonText(mule.name)) does not match file name \(toJsonText(fileName)).",
              channel: .toolbox, locus: nil
            )
          )
        }
        continue
      } catch let error as TlaSyntaxError {
        guard let failure = error.failure else { throw error }
        if let end = tokens.last, failure.isEnd, end.spelling == "\t" {
          failures = [
            SyntaxFailure(
              reason:
                "Unexpected TAB character. TLAPS does not handle TAB characters in source files.",
              line: end.line,
              column: end.column,
              isEnd: false
            ),
            failure,
          ]
        } else {
          failures = [failure]
        }
      }
    } catch let error as TlaSyntaxError {
      guard let failure = error.failure else { throw error }
      failures = [failure]
    }
    for failure in failures {
      let proof = failure.proof
      let locus = Locus(
        file: input.file,
        startLine: failure.line,
        startColumn: failure.column,
        endLine: proof?.stop.line ?? failure.line,
        endColumn: proof?.stop.column ?? (failure.column &+ 1)
      )
      if let proof {
        onWarning(getErrorNote(locus, proof.printed))
        onWarning(getErrorSetting(locus, failure.reason))
        throw TlaProofError(failure.reason, failure: proof.exception)
      }
      let text = "\(getLocusText(locus))\n\(failure.reason)"
      onWarning(ObligationWarning(text: text, channel: .stderr, locus: nil))
      onWarning(ObligationWarning(text: "\(text)\n", channel: .toolboxOnly, locus: nil))
      onWarning(getErrorSetting(locus, "\(failure.reason)\n"))
    }
    let message = "Could not parse \(toJsonText(input.file)) successfully."
    onWarning(
      ObligationWarning(
        text: "File \"<unknown>\":\nError: \(message)", channel: .stderr, locus: nil))
    throw TlaProofError(message, failure: "Module.Parser.parse_file")
  }
}

private func printAttempt(
  _ obligation: PrintedObligation,
  _ attempt: ProofAttempt,
  _ printing: PrinterOptions
) throws {
  let attemptMethod = getAttemptMethod(attempt)
  let timeLimitMs = attemptMethod.timeLimitMs
  let times: String
  if timeLimitMs == 0 {
    times = ""
  } else {
    let used: String
    if case .decided(_, _, _, let timeUsedMs, _, _, _) = attempt {
      let seconds = String(format: "%.1f", timeUsedMs / 1000)
      let ratio = floor(100 * timeUsedMs / timeLimitMs + 0.5)
      let percent = ratio.isFinite ? String(Int(ratio)) : (ratio.isNaN ? "NaN" : "Infinity")
      used = "; time-used: \(seconds) (\(percent)%)"
    } else {
      used = ""
    }
    let limit = timeLimitMs == .infinity ? "inf" : formatPrecision6(timeLimitMs / 1000)
    times = "time-limit: \(limit)\(used)"
  }
  var methodParts: [String] = []
  if let tactic = attemptMethod.tactic, !tactic.isEmpty { methodParts.append(tactic) }
  if !times.isEmpty { methodParts.append(times) }
  let method = methodParts.joined(separator: "; ")
  let reason = getFailureReason(attempt)
  let isProved = isProvedAttempt(attempt)
  let isReused: Bool
  let note: String?
  let shipped: String?
  switch attempt {
  case .decided(_, _, _, _, _, let attemptNote, _):
    isReused = false
    note = attemptNote
    shipped = nil
  case .refused(_, let refusalReason):
    isReused = false
    note = "\(refusalReason)\nObligation:\n\n"
    shipped = nil
  case .unavailable(_, let warning, let unavailableShipped):
    isReused = false
    note = "\n\\* \(warning)\n"
    shipped = unavailableShipped
  case .reused(_, _, _, let reusedShipped):
    isReused = true
    note = nil
    shipped = reusedShipped
  default:
    isReused = false
    note = nil
    shipped = nil
  }
  var fields = ["prover:\(attemptMethod.prover)"]
  if !method.isEmpty { fields.append("meth:\(method)") }
  if let reason { fields.append("reason:\(reason)") }
  fields.append("already:\(isReused)")
  if !isProved {
    let prefix = isReused ? "" : (note ?? "\n")
    let options = PrinterOptions(
      isShowingHidden: printing.isShowingHidden,
      isShowingAllDefinitions: printing.isShowingAllDefinitions,
      isTemporal: attemptMethod.prover == "ls4")
    fields.append("obl:\(prefix)\(try shipped ?? formatNormalized(obligation, attempt, options))")
  }
  printObligationMessage(obligation, isProved ? "proved" : "failed", fields)
}

private func printWarning(_ warning: ObligationWarning, _ isToolbox: Bool) {
  if warning.channel == .stdout {
    printStdout(warning.text)
    return
  }
  let isToolboxMessage = warning.channel == .toolbox || warning.channel == .toolboxOnly
  if isToolbox && isToolboxMessage {
    printToolboxMessage(["type:warning", "msg:\(warning.text)"])
    return
  }
  if warning.channel != .toolboxOnly { printStderr(warning.text) }
}

private func printFailedObligation(_ obligation: PrintedObligation, _ reason: String) throws {
  printObligationMessage(
    obligation,
    "failed",
    [
      "prover:fail",
      "meth:time-limit: inf",
      "reason:\(reason)",
      "already:false",
      "obl:\(try obligation.text)",
    ])
}

private struct ProvingSettings {
  let isToolbox: Bool
  let isProving: Bool
  let workers: Int
  let isFingerprinted: (PrintedObligation) -> Bool
  let fingerprints: TlapmCacheFingerprintTable
  let backends: BackendSettings
  let printing: PrinterOptions
  let isKeepingFiles: Bool
  let smtCommand: String?
}

private func actionName(in line: String, actions: [SwiftSourceFunction]) -> String? {
  guard line.contains("ASSUME") else { return nil }
  for action in actions {
    if action.parameters.isEmpty {
      if line.contains("ASSUME \(action.name) PROVE")
        || line.contains(", \(action.name) PROVE")
      {
        return action.name
      }
    } else if line.contains("\(action.name)(") {
      return action.name
    }
  }
  return nil
}

private func swiftFailureSummary(
  file: String, source: String, module: String, obligations: [PrintedObligation]
) throws {
  let program: SwiftSourceProgram
  do {
    program = try SwiftSourceParser.parse(source)
  } catch {
    return
  }
  let stateNames = Set(program.variables.map(\.name))
  let helperMap = Dictionary(uniqueKeysWithValues: program.functions.map { ($0.name, $0) })
  let actions = program.functions.filter {
    !$0.isPrivate
      && ($0.returnType == nil
        || SwiftSourceCompiler.containsStateMutation(
          $0.body, stateNames: stateNames, helpers: helperMap,
          locals: Set($0.parameters.map(\.name))))
  }
  let invariants = program.functions.filter {
    $0.returnType == .bool && !$0.isPrivate && $0.parameters.isEmpty
  }
  let moduleLines = module.components(separatedBy: "\n")
  var printed = Set<String>()
  for obligation in obligations {
    let text = try obligation.text
    if text.contains("PTL") && text.contains("=> []") { continue }
    let start = max(0, (obligation.locus?.startLine ?? 1) - 1)
    let isInit = text.contains("Init => Inv")
    var action: SwiftSourceFunction?
    if !isInit {
      let lower = max(0, start - 8)
      let upper = min(moduleLines.count - 1, start + 8)
      for index in stride(from: upper, through: lower, by: -1) {
        if let name = actionName(in: moduleLines[index], actions: actions),
          let found = actions.first(where: { $0.name == name })
        {
          action = found
          break
        }
      }
      if action == nil {
        action = actions.first { candidate in
          if candidate.parameters.isEmpty {
            return text.contains("\(candidate.name) == ")
          }
          return text.contains("\(candidate.name)(")
        }
      }
    }
    if let action {
      for invariant in invariants {
        let line =
          "\(file):\(action.line): action '\(action.name)' can break invariant '\(invariant.name)' (declared at \(file):\(invariant.line))"
        if printed.insert(line).inserted { printStderr(line) }
      }
      if invariants.isEmpty {
        let line = "\(file):\(action.line): action '\(action.name)' can break the state type"
        if printed.insert(line).inserted { printStderr(line) }
      }
    } else if text.contains("Init => Inv") {
      for invariant in invariants {
        let line =
          "\(file):\(invariant.line): invariant '\(invariant.name)' can fail in the initial state"
        if printed.insert(line).inserted { printStderr(line) }
      }
    } else if invariants.isEmpty {
      let line = "\(file):1: proof failed for the state type"
      if printed.insert(line).inserted { printStderr(line) }
    }
  }
}

private func proveModule(
  _ module: ModuleObligations,
  _ directory: String,
  _ fingerprintsPath: String,
  _ settings: ProvingSettings,
  _ onUnproved: (([PrintedObligation]) -> Void)? = nil
) async throws -> Bool {
  let knownResults = getKnownResults(settings.fingerprints)
  let missing = OrderedSet<String>()
  var callbackError: (any Error)?
  let save: ((String, String) -> Void)? =
    settings.isKeepingFiles
    ? { file, text in
      guard callbackError == nil else { return }
      do {
        try Data(text.utf8).write(to: URL(fileURLWithPath: "\(directory)/\(file)"))
      } catch {
        callbackError = error
      }
    }
    : nil
  let reports = try await proveObligations(
    module.obligations,
    ObligationsOptions(
      defaultMethods: settings.backends.defaultMethods,
      stretch: settings.backends.stretch,
      isFlattened: settings.backends.isFlattened,
      smtLogic: settings.backends.smtLogic,
      smtEncoding: settings.backends.smtEncoding,
      onInput: save,
      onOutput: save,
      smtCommand: settings.smtCommand,
      workers: settings.workers,
      onReport: { report, obligation in
        for attempt in report.attempts {
          if case .decided(_, _, _, _, _, _, let errorOutput) = attempt {
            writeStdout(errorOutput)
          }
          if case .missing(_, let reason, let hint) = attempt, !missing.has(hint) {
            missing.add(hint)
            writeStderr("\(reason)\(hint)\n")
          }
          if case .unavailable(_, let warning, _) = attempt {
            writeStderr("\(warning)\n")
          }
        }
        for warning in report.warnings { printWarning(warning, settings.isToolbox) }
        guard settings.isToolbox, callbackError == nil else { return }
        do {
          if case .error = obligation.kind {
            try printFailedObligation(obligation, "user error")
            return
          }
          for attempt in report.attempts {
            try printAttempt(obligation, attempt, settings.printing)
          }
          if report.obligation.status == ProofStatus.trivial {
            printObligationMessage(obligation, "trivial", ["prover:tlapm", "already:false"])
          }
        } catch {
          callbackError = error
        }
      },
      results: knownResults.results,
      isFingerprinted: settings.isFingerprinted,
      isProving: settings.isProving))
  if let callbackError { throw callbackError }
  let theoryPath = "\(directory)/\(module.name).thy"
  let theory = try encodeProofTheory(module.name, reports, module.obligations, settings.backends)
  try Data(theory.utf8).write(to: URL(fileURLWithPath: theoryPath))
  printStdout("(* created new \(toJsonText(theoryPath)) *)")
  try knownResults.save(fingerprintsPath)
  printStdout("(* fingerprints written in \(toJsonText(fingerprintsPath)) *)")
  if !settings.isProving { return false }
  var unproved: [(report: ObligationProofReport, obligation: PrintedObligation)] = []
  for (index, report) in reports.enumerated() {
    let status = report.obligation.status
    let isFailed = status == ProofStatus.failed
    let isUnsupported = status == ProofStatus.unsupported
    if isFailed || isUnsupported {
      unproved.append((report: report, obligation: module.obligations[index]))
    }
  }
  if settings.isToolbox {
    for entry in unproved where entry.report.attempts.isEmpty {
      if case .error = entry.obligation.kind { continue }
      try printFailedObligation(entry.obligation, "unexpected error")
    }
  }
  for entry in unproved.reversed() {
    let sequent = try entry.obligation.sequent
    let rendered = renderDoc(
      format(
        "[ERROR]: @[<v2>Could not prove or check:@,%a@]",
        try printSequent(sequent, settings.printing)),
      35)
    printStderr("\(getAtPrefix(entry.obligation.locus))\(rendered)")
  }
  let total = "\(module.obligations.count) obligation\(module.obligations.count > 1 ? "s" : "")"
  printStderr(
    unproved.isEmpty
      ? "\(getAtPrefix(module.location))[INFO]: All \(total) proved."
      : "\(getAtPrefix(module.location))[ERROR]: \(unproved.count)/\(total) failed.\nThere were backend errors processing module `\(toJsonText(module.name))`."
  )
  if !unproved.isEmpty {
    var blameable: [PrintedObligation] = []
    for entry in unproved {
      let hasMissingBackend = entry.report.attempts.contains { attempt in
        switch attempt {
        case .missing, .unavailable: return true
        default: return false
        }
      }
      if hasMissingBackend { continue }
      let isPtl = entry.report.attempts.contains { getAttemptMethod($0).prover == "ls4" }
      let text = (try? entry.obligation.text) ?? ""
      if isPtl || (text.contains("PTL") && text.contains("=> []")) { continue }
      blameable.append(entry.obligation)
    }
    if !blameable.isEmpty { onUnproved?(blameable) }
  }
  return !unproved.isEmpty
}

private let rewriteFlags = ["rwsetext", "rw", "rw+"]

private let debugFlagNames: Set<String> = [
  "tempfiles",
  "hidden",
  "alldefs",
  "rw+",
  "rw",
  "rwsetext",
  "disable_arithmetic",
  "no_smt_set_extensionality",
  "smarter_types",
]

func runTlapm(_ args: [String]) async throws -> Int {
  let parsed = tlapmCommand.parse(args)
  let isProcessing = !parsed.has("-N") && !parsed.has("--summary")
  let debugFlags = OrderedSet<String>()
  for option in parsed.options where option.name == "--debug" {
    for value in option.values {
      for part in value.split(separator: ",", omittingEmptySubsequences: false) {
        let flag = String(part)
        if flag.hasPrefix("-") {
          debugFlags.delete(String(flag.dropFirst()))
        } else {
          debugFlags.add(flag)
        }
      }
    }
  }
  let printing = PrinterOptions(
    isShowingHidden: debugFlags.has("hidden"),
    isShowingAllDefinitions: debugFlags.has("alldefs"))
  let activeRewriteFlags = rewriteFlags.filter { debugFlags.has($0) }
  let isTyped = debugFlags.has("smarter_types") && !debugFlags.has("disable_arithmetic")
  // tla-swift rewrites sets before it types expressions, though tlapm types them first.
  let unsupportedFlag: String?
  if isTyped && !activeRewriteFlags.isEmpty {
    unsupportedFlag = "smarter_types with --debug \(activeRewriteFlags.last ?? "")"
  } else {
    unsupportedFlag = debugFlags.items.first { !debugFlagNames.contains($0) }
  }
  if let argumentError = try getArgumentError(args) {
    printStderr("tla tlapm: \(argumentError).\n\(getArgumentUsage())")
    return tlapmUsageStatus
  }
  if parsed.has("--version") {
    printStdout(tlapmVersion)
    return ExitStatus.success
  }
  if parsed.get("--method")?.first == "help" {
    printStdout(methodHelp)
    return ExitStatus.success
  }
  let unsupported =
    parsed.unknown.first
    ?? (isProcessing && parsed.has("--printallobs") ? "--printallobs" : nil)
    ?? unsupportedFlag.map { "--debug \($0)" }
  if let unsupported {
    printStderr("Error: tla tlapm does not support the tlapm option \(unsupported).")
    return 1
  }
  let environment = ProcessInfo.processInfo.environment
  let workers = max(
    1,
    parseOcamlInt(parsed.get("--threads")?.first ?? "")
      ?? ProcessInfo.processInfo.activeProcessorCount)
  let smtCommand = parsed.get("--solver")?.first ?? environment["TLAPM_SMT_SOLVER"]
  let flattenEnvironment = environment["TLAPM_FLATTEN"]
  let isFlattened =
    !parsed.has("--noflatten")
    && (flattenEnvironment == nil || flattenEnvironment == "yes" || flattenEnvironment == "true")
  if parsed.has("--config") {
    printStdout(
      formatTlapmConfig(
        TlapmConfig(
          solvers: findSolvers(environment),
          smtCommand: smtCommand,
          workers: workers,
          isFlattened: isFlattened)))
    return ExitStatus.success
  }
  let files = Array(try getInputPaths(parsed.positionals).map { $0.path }.reversed())
  if files.isEmpty {
    printStderr(usage)
    return 1
  }
  let isToolbox = parsed.has("--toolbox") || parsed.has("--line")
  if isToolbox {
    let quotedCommand = (["tla", "tlapm"] + args).map(quoteShellArgument).joined(separator: " ")
    printStdout(
      "\n\\* TLAPM version \(tlapmVersion)\n\\* launched at \(formatTlcDate(Date())) with command line:\n\\* \(quotedCommand)\n"
    )
  }
  var lines = wholeModule
  for option in parsed.options {
    let values = option.values.map { parseOcamlInt($0) ?? 0 }
    if option.name == "--toolbox" {
      let start = values.count > 0 ? values[0] : 0
      let end = values.count > 1 ? values[1] : 0
      lines = LineRange(start: start, end: end == 0 ? Int.max : end)
    } else if option.name == "--line" {
      let start = values.count > 0 ? values[0] : 0
      lines = start == 0 ? wholeModule : LineRange(start: start, end: start)
    }
  }
  let compiled:
    (
      programs: OrderedMap<String, TlapmModuleSource>, isCompiled: Bool, swiftFiles: [String]
    )
  do {
    compiled = try compilePrograms(files)
  } catch let error as SwiftCompileError {
    printStderr(error.message)
    return 1
  }
  let readModule = createModuleReader(files, parsed, compiled.programs)
  let inputPaths = OrderedMap<String, String>()
  let sourceFiles = OrderedSet<String>()
  var errorSettings: [ObligationWarning] = []
  let onWarning: Warn = { warning in
    if warning.channel == .error {
      errorSettings.append(warning)
    } else {
      printWarning(warning, isToolbox)
    }
  }
  let generation = try generateObligations {
    var inputs: [ObligationSource] = []
    var missingFile: String?
    for file in files {
      guard let input = try readModule(file) else {
        missingFile = file
        break
      }
      if let path = input.path { inputPaths.set(input.file, path) }
      inputs.append(ObligationSource(file: input.file, source: input.source))
    }
    if let missingFile {
      try parsePrefixInputs(inputs, onWarning)
      printStderr("File \"<unknown>\":\nError: File \(toJsonText(missingFile)) not found")
      let message = "File \(missingFile) not found"
      errorSettings.append(getErrorSetting(nil, "File \"<unknown>\"\n\n\(message)"))
      throw TlaProofError(message, failure: "Module.Parser.parse_file")
    }
    var loadError: (any Error)?
    let modules = try getObligations(
      inputs,
      { name in
        do {
          guard let dependency = try readModule(name) else { return nil }
          if let path = dependency.path { sourceFiles.add(path) }
          return ObligationSource(file: dependency.file, source: dependency.source)
        } catch {
          loadError = error
          return nil
        }
      },
      // SwiftProofModule emits standard TLA+ proofs rather than contract modules, so keep full context.
      ObligationOptions(
        isRecursionOpaque: false,
        lines: lines,
        onWarning: onWarning,
        printing: printing,
        isContextPruned: false))
    if let loadError { throw loadError }
    return modules
  }
  let modules: [ModuleObligations]
  switch generation {
  case .aborted(let error):
    let lastLocus = errorSettings.last?.locus
    reportAbnormalEnding(
      error,
      ErrorSetting(
        location: lastLocus.map(getLocusText),
        message: errorSettings.reversed().map { "\($0.text)\n\n" }.joined()),
      isToolbox)
    return tlapmFailureStatus
  case .done(let generated):
    modules = generated
  }
  let cacheDirectory =
    parsed.get("--cache-dir")?.first ?? environment["TLAPM_CACHE_DIR"] ?? ".tlacache"
  let rawForgotten: [String]? = parsed.get("--nofpl")
  let forgottenLines: [Int] = rawForgotten?.map { parseOcamlInt($0) ?? 0 } ?? [0, 0]
  let forgottenStart = forgottenLines.count > 0 ? forgottenLines[0] : 0
  let forgottenEnd = forgottenLines.count > 1 ? forgottenLines[1] : 0
  let methodSpec: String? = parsed.get("--method")?.first
  let settings = ProvingSettings(
    isToolbox: isToolbox,
    isProving: !parsed.has("--noproving"),
    workers: workers,
    isFingerprinted: { obligation in
      guard !parsed.has("--nofp") else { return false }
      guard let locus = obligation.locus else { return true }
      return !(locus.startLine >= forgottenStart && locus.endLine <= forgottenEnd)
    },
    fingerprints: TlapmCacheFingerprintTable(),
    backends: BackendSettings(
      defaultMethods: try methodSpec.map(parseDefaultMethods),
      stretch: parseOcamlFloat(parsed.get("--stretch")?.first ?? "1") ?? 1,
      isFlattened: isFlattened,
      smtLogic: debugFlags.has("disable_arithmetic")
        ? "UF"
        : (parsed.get("--smt-logic")?.first ?? "UFNIA"),
      smtEncoding: SmtEncoding(
        isArithmetic: !debugFlags.has("disable_arithmetic"),
        rewriteLevel: (rewriteFlags.lastIndex { debugFlags.has($0) } ?? -1) + 1,
        isSetExtensional: !debugFlags.has("no_smt_set_extensionality"),
        isTyped: isTyped)),
    printing: printing,
    isKeepingFiles: debugFlags.has("tempfiles"),
    smtCommand: smtCommand)
  let manager = FileManager.default
  var statuses: [Int] = []
  for module in modules {
    let directory = "\(cacheDirectory)/\(module.name).tlaps"
    let fingerprintsPath = "\(directory)/fingerprints"
    let loadedPath = parsed.get("--usefp")?.first ?? fingerprintsPath
    try manager.createDirectory(atPath: directory, withIntermediateDirectories: true)
    if parsed.has("--cleanfp") && manager.fileExists(atPath: fingerprintsPath) {
      try manager.removeItem(atPath: fingerprintsPath)
      printStdout("(* fingerprints file \(toJsonText(fingerprintsPath)) removed *)")
    }
    if !parsed.has("--cleanfp") && manager.fileExists(atPath: loadedPath)
      && module.summary.total != 0
    {
      printStdout(
        parsed.has("--nofp")
          ? "(* will not use fingerprints (because of option `--nofp`), but will now load fingerprints from the file `\(loadedPath)`, in order to overwrite with the new fingerprints, and then save the results at the end. *)"
          : "(* loading fingerprints in \(toJsonText(loadedPath)) *)")
      if let problem = try loadFingerprints(
        settings.fingerprints, loadedPath, parsed.has("--safefp"))
      {
        printStderr(problem)
      }
    }
    if parsed.has("--summary") { printStdout(formatSummary(module)) }
    if isToolbox {
      for obligation in module.obligations {
        printObligationMessage(
          obligation,
          "to be proved",
          parsed.has("--printallobs") ? ["obl:\(try obligation.text)"] : [])
      }
      printToolboxMessage(["type:obligationsnumber", "count:\(module.obligations.count)"])
    }
    if parsed.has("--strict") {
      statuses.append(
        contentsOf: checkStrictly(
          module, lines.start > 0 || lines.end < Int.max, parsed.has("--summary")))
    }
    if !isProcessing { continue }
    // Deviation from tlapm: Its history can copy an unrelated file with the same name from the working directory.
    if let inputPath = module.location.flatMap({ inputPaths.get($0.file) }) {
      sourceFiles.add(inputPath)
    }
    try saveHistory(fingerprintsPath, sourceFiles)
    var unproved: [PrintedObligation] = []
    let proving: Outcome<Bool>
    do {
      proving = .done(
        try await proveModule(module, directory, fingerprintsPath, settings) { unproved = $0 })
    } catch let error as TlaProofError {
      proving = .aborted(error)
    }
    switch proving {
    case .aborted(let error):
      printStderr("\(getAtPrefix(error.locus))Error: \(try error.message)")
      reportAbnormalEnding(
        error,
        ErrorSetting(location: error.locus.map(getLocusText), message: try error.message),
        isToolbox)
      return tlapmFailureStatus
    case .done(let isFailed):
      if isFailed && !unproved.isEmpty,
        let inputPath = module.location.flatMap({ inputPaths.get($0.file) }),
        let program = compiled.programs.get(inputPath),
        let source = try? String(contentsOfFile: inputPath, encoding: .utf8)
      {
        try swiftFailureSummary(
          file: inputPath, source: source, module: program.source, obligations: unproved)
      }
      if isFailed && parsed.has("--strict") { statuses.append(StrictExitStatus.failed) }
      if isFailed && !parsed.has("--strict") && !isToolbox {
        printStderr(unprovedEnding)
        return tlapmFailureStatus
      }
    }
  }
  let finalStatus = StrictExitStatus.all.first { statuses.contains($0) } ?? ExitStatus.success
  if isProcessing && finalStatus == ExitStatus.success {
    for swiftFile in compiled.swiftFiles {
      if let source = try? String(contentsOfFile: swiftFile, encoding: .utf8),
        SwiftProofModule.usesIntArithmetic(source: source)
      {
        printStdout(SwiftProofModule.intOverflowNote)
      }
    }
  }
  return finalStatus
}
