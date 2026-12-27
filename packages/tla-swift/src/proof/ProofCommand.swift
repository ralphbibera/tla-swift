import Foundation

func proofError(_ text: String) {
  FileHandle.standardError.write(Data((text + "\n").utf8))
}

private func parseInteger(_ text: String) -> Int? {
  let negative = text.hasPrefix("-")
  var digits = text.dropFirst(negative || text.hasPrefix("+") ? 1 : 0)
  let radix = ["0x": 16, "0o": 8, "0b": 2, "0u": 10][digits.prefix(2).lowercased()]
  if radix != nil { digits = digits.dropFirst(2) }
  guard digits.first != "_", digits.first != "-", digits.first != "+",
    let value = Int(digits.replacingOccurrences(of: "_", with: ""), radix: radix ?? 10)
  else { return nil }
  let signed = negative ? -value : value
  let truncated = (signed << 1) >> 1
  return radix == nil && truncated != signed ? nil : truncated
}

private func methodError(_ text: String) -> String? {
  let methods = [
    "auto", "blast", "force", "zenon", "smt", "z3", "cvc4", "cvc5", "yices",
    "verit", "zipper", "spass", "tptp", "ls4", "fail",
  ]
  for method in text.components(separatedBy: ",") {
    let parts = method.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    if parts.count > 1, Scanner(string: String(parts[1])).scanDouble() == nil {
      return "--method: bad timeout specification: not a number"
    }
    if !methods.contains(String(parts[0])) {
      return "--method: unknown method \(String(reflecting: String(parts[0])))"
    }
  }
  return nil
}

private func usageError(_ problem: String) -> Int {
  let rows = ProofOption.all.map { option in
    let doc = option.documentation
    let prefix = doc.prefix { $0 != " " }
    let cut = prefix.count + doc.dropFirst(prefix.count).prefix { $0 == " " }.count
    return ("  \(option.name) \(doc.prefix(cut))", doc.dropFirst(cut), !doc.isEmpty)
  }
  let width = rows.map { $0.0.count }.max() ?? 0
  var message = "tla tlapm: \(problem).\nUsage: tla tlapm <options> FILE ...\noptions are:\n"
  for (prefix, rest, visible) in rows where visible {
    message += prefix + String(repeating: " ", count: width - prefix.count) + rest + "\n"
  }
  proofError(message)
  return 2
}

struct ProofArguments {
  var files: [String] = []
  var flags: [String: [String]] = [:]
  var includes: [String] = []
  var debug: [String] = []
  var start = 0
  var end = Int.max
  var toolbox: Bool { has("--toolbox") || has("--line") }
  var processing: Bool { !has("-N") && !has("--summary") }
  func has(_ name: String) -> Bool { flags[name] != nil }
  func value(_ name: String) -> String? { flags[name]?.first }
  func values(_ name: String) -> [String]? { flags[name] }
  var workers: Int {
    max(1, value("--threads").flatMap(parseInteger) ?? ProcessInfo.processInfo.activeProcessorCount)
  }

  mutating func parse(_ args: [String]) -> Int? {
    var unsupported: String?
    var iterator = args.makeIterator()
    while let name = iterator.next() {
      guard name.hasPrefix("-") else {
        files.append(name)
        continue
      }
      guard let option = ProofOption.all.first(where: { $0.name == name }) else {
        return usageError("unknown option '\(name)'")
      }
      if name == "--version" {
        print(TLAPM_VERSION)
        return 0
      }
      if !option.supported && unsupported == nil { unsupported = name }
      var values: [String] = []
      for type in option.values {
        guard let value = iterator.next() else {
          return usageError("option '\(name)' needs an argument")
        }
        if type == .int && parseInteger(value) == nil {
          return usageError("wrong argument '\(value)'; option '\(name)' expects an integer")
        }
        if type == .float && Double(value.replacingOccurrences(of: "_", with: "")) == nil {
          return usageError("wrong argument '\(value)'; option '\(name)' expects a float")
        }
        values.append(value)
      }
      flags[name] = values
      switch name {
      case "-I": includes.append(values[0])
      case "--method":
        if values[0] == "help" {
          print(ProofOption.methodHelp)
          return 0
        }
        if let error = methodError(values[0]) { return usageError(error) }
      case "--threads" where (parseInteger(values[0]) ?? 0) < 0:
        return usageError("--threads requires a positive argument")
      case "--debug":
        for flag in values[0].components(separatedBy: ",") {
          if flag == "oldsmt" {
            return usageError("--debug oldsmt: the old SMT encoding has been removed")
          }
          if flag.hasPrefix("-") {
            debug.removeAll { $0 == flag.dropFirst() }
          } else if !debug.contains(flag) {
            debug.append(flag)
          }
        }
      case "--toolbox", "--line":
        start = parseInteger(values[0]) ?? 0
        end = parseInteger(values.last!) ?? 0
        if end == 0 { end = .max }
      default: break
      }
    }
    let rewrite = ["rwsetext", "rw", "rw+"]
    let allowed =
      rewrite + [
        "tempfiles", "hidden", "alldefs", "disable_arithmetic",
        "no_smt_set_extensionality", "smarter_types",
      ]
    if unsupported == nil && processing && has("--printallobs") { unsupported = "--printallobs" }
    if unsupported == nil {
      if debug.contains("smarter_types"), !debug.contains("disable_arithmetic"),
        let flag = rewrite.last(where: debug.contains)
      {
        unsupported = "--debug smarter_types with --debug \(flag)"
      } else if let flag = debug.first(where: { !allowed.contains($0) }) {
        unsupported = "--debug \(flag)"
      }
    }
    if let unsupported {
      proofError("Error: tla tlapm does not support the tlapm option \(unsupported).")
      return 1
    }
    return nil
  }
}

private func quoteArgument(_ value: String) -> String {
  if value.range(of: "^[+,./0-9:=@A-Z_a-z-]+$", options: .regularExpression) != nil { return value }
  return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func tlapmCacheDirectory(_ options: ProofArguments) -> String {
  options.value("--cache-dir") ?? ProcessInfo.processInfo.environment["TLAPM_CACHE_DIR"] ?? ".tlacache"
}

func tlapmFingerprintDirectory(_ options: ProofArguments, moduleName: String) -> String {
  let base = options.value("--fpdir") ?? tlapmCacheDirectory(options)
  return (base as NSString).appendingPathComponent(moduleName + ".tlaps")
}

@discardableResult
func loadTlapmModuleFingerprints(
  _ options: ProofArguments, moduleName: String, total: Int
) throws -> FingerprintTable {
  let directory = tlapmFingerprintDirectory(options, moduleName: moduleName)
  let fingerprintsPath = (directory as NSString).appendingPathComponent("fingerprints")
  try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
  if options.has("--cleanfp") && FileManager.default.fileExists(atPath: fingerprintsPath) {
    try FileManager.default.removeItem(atPath: fingerprintsPath)
    print("(* fingerprints file \(proofJSONString(fingerprintsPath)) removed *)")
  }
  let loadedPath = options.value("--usefp") ?? fingerprintsPath
  var table: FingerprintTable = [:]
  if !options.has("--cleanfp") && FileManager.default.fileExists(atPath: loadedPath) && total != 0 {
    if options.has("--nofp") {
      print(
        "(* will not use fingerprints (because of option `--nofp`), but will now load fingerprints from the file `\(loadedPath)`, in order to overwrite with the new fingerprints, and then save the results at the end. *)"
      )
    } else {
      print("(* loading fingerprints in \(proofJSONString(loadedPath)) *)")
    }
    if let problem = try loadFingerprints(&table, loadedPath, options.has("--safefp")) {
      proofError(problem)
    }
  }
  return table
}

private func proofJSONString(_ text: String) -> String {
  var result = "\""
  for character in text {
    switch character {
    case "\\": result += "\\\\"
    case "\"": result += "\\\""
    case "\n": result += "\\n"
    case "\r": result += "\\r"
    case "\t": result += "\\t"
    default: result.append(character)
    }
  }
  return result + "\""
}

public func runTlapm(_ args: [String]) -> Int {
  runWithLargeStack(session: CheckSession.current) {
    runTlapmCommand(args)
  }
}

private func runTlapmCommand(_ args: [String]) -> Int {
  var options = ProofArguments()
  if let status = options.parse(args) { return status }
  if let path = options.value("--printfp") {
    do {
      let text = try formatTlapmFingerprints(path)
      if !text.isEmpty { print(text) }
      return 0
    } catch {
      proofError("Error: \(error)")
      return 3
    }
  }
  if let erase = options.values("--erasefp") {
    do {
      let erased = try eraseTlapmFingerprintBackend(erase[0], erase[1])
      print(
        "(* erased \(erased) fingerprint result(s) of backend \(proofJSONString(erase[1])) from \(proofJSONString(erase[0])) *)"
      )
      if options.files.isEmpty { return 0 }
    } catch {
      proofError("Error: \(error)")
      return 3
    }
  }
  let environment = ProofEnvironment()
  if options.has("--config") {
    print(environment.configuration(options, version: TLAPM_VERSION))
    return 0
  }
  if options.files.isEmpty {
    proofError(ProofOption.usage)
    return 1
  }
  if options.toolbox {
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let command = (["tla", "tlapm"] + args).map(quoteArgument).joined(separator: " ")
    let header =
      "\n\\* TLAPM version \(TLAPM_VERSION)\n\\* launched at \(date.string(from: Date())) with command line:\n\\* \(command)\n\n"
    FileHandle.standardOutput.write(Data(header.utf8))
  }
  if let swiftFile = options.files.first(where: { $0.hasSuffix(".swift") }) {
    do {
      return try runSwiftProof(swiftFile, args: args, options)
    } catch let error as SwiftSourceError {
      proofError("\(swiftFile):\(error.line):\(error.column): \(error.message)")
      return 1
    } catch let error as ContractError {
      proofError("\(swiftFile):1:1: \(describeContractError(error))")
      return 1
    } catch {
      proofError("Error: \(error)")
      return 3
    }
  }
  do {
    return try inspectObligations(options)
  } catch let error as TlaProofError {
    proofError("\(getAtPrefix(error.locus))Error: \(error.message)")
    proofError(" tlapm ending abnormally with \(error.exception)\n")
    if options.toolbox {
      let location = error.locus.map(getLocusText)
      toolboxMessage([
        "type:warning",
        "msg:\(location.map { "\($0)\n\n" } ?? "")\(error.message)",
      ])
    }
    return 3
  } catch {
    proofError("Error: \(error)")
    return 3
  }
}

private func describeContractError(_ error: ContractError) -> String {
  switch error {
  case .missingVariables: return "the Swift source declares no state variables"
  case .missingActions: return "the Swift source declares no action functions"
  case .invalidName(let name): return "invalid TLA+ name '\(name)'"
  case .duplicateName(let name): return "duplicate TLA+ name '\(name)'"
  case .unknownVariable(let name): return "unknown variable '\(name)'"
  case .unknownAction(let name): return "unknown action '\(name)'"
  case .nonconstantInitialValue(let name): return "initial value of '\(name)' is not constant"
  }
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
) {
  guard let program = try? SwiftSourceParser.parse(source) else { return }
  let actions = program.functions.filter {
    !$0.isPrivate
      && ($0.returnType == nil || SwiftSourceCompiler.containsStateMutation($0.body))
  }
  let invariants = program.functions.filter {
    $0.returnType == .bool && !$0.isPrivate && $0.parameters.isEmpty
  }
  let moduleLines = module.components(separatedBy: "\n")
  var printed = Set<String>()
  for obligation in obligations {
    let text = obligation.text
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
        if printed.insert(line).inserted { proofError(line) }
      }
      if invariants.isEmpty {
        let line = "\(file):\(action.line): action '\(action.name)' can break the state type"
        if printed.insert(line).inserted { proofError(line) }
      }
    } else if text.contains("Init => Inv") {
      for invariant in invariants {
        let line =
          "\(file):\(invariant.line): invariant '\(invariant.name)' can fail in the initial state"
        if printed.insert(line).inserted { proofError(line) }
      }
    } else if invariants.isEmpty {
      let line = "\(file):1: proof failed for the state type"
      if printed.insert(line).inserted { proofError(line) }
    }
  }
}

private func runSwiftProof(_ file: String, args: [String], _ options: ProofArguments) throws -> Int {
  guard options.files.count == 1 else {
    proofError("Error: tla tlapm takes one Swift file at a time.")
    return 1
  }
  let url = URL(fileURLWithPath: file)
  let module = try SwiftProofModule.module(file: url)
  let base = url.deletingPathExtension().lastPathComponent
  let source = try? String(contentsOf: url, encoding: .utf8)
  let directory = url.deletingLastPathComponent().path
  let virtualPath =
    directory.isEmpty || directory == "."
    ? "\(base).tla" : (directory as NSString).appendingPathComponent("\(base).tla")
  var unproved: [PrintedObligation] = []
  let status = try inspectObligations(
    options, virtualSource: (name: file, path: virtualPath, source: module),
    onUnproved: { unproved = $0 })
  if status != 0, let source, !unproved.isEmpty {
    swiftFailureSummary(file: file, source: source, module: module, obligations: unproved)
  }
  if options.processing, status == 0, let source, SwiftProofModule.usesIntArithmetic(source: source)
  {
    print(SwiftProofModule.intOverflowNote)
  }
  return status
}
