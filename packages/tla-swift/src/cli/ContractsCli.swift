/// tla-ts src/cli/contracts.ts
import Foundation

struct SpecProgramModule {
  let moduleName: String
}

struct SpecProgram {
  let main: SpecProgramModule
  let modules: [(name: String, text: String)]
  let isContract: Bool
}

struct ContractReportFailure {
  let path: String
  let line: Int
  let message: String
}

struct ContractReportResult {
  let name: String
  let kind: String
  let status: String
  let blockers: [String]
  let failures: [ContractReportFailure]
}

struct ContractReplaySummary {
  let names: [String]
  let states: Int
  let skipped: [String]
  let problem: String?
}

struct ContractReport {
  let results: [ContractReportResult]
  let assumptions: [String]
  let replay: ContractReplaySummary
}

private let languageModules: Set<String> = [
  "tla-ts/language",
  "@aidenybai/tla-ts/language",
  "tla-ts",
]

private func hasNamedTlaImport(_ text: String) -> Bool {
  let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" }
  for rawLine in lines {
    let line = String(rawLine).trimmingCharacters(in: .whitespaces)
    guard line.hasPrefix("import "), line.contains("from "), line.contains("{") else { continue }
    guard let openBrace = line.firstIndex(of: "{"),
      let closeBrace = line.firstIndex(of: "}"),
      openBrace < closeBrace,
      let fromRange = line.range(of: "from ")
    else { continue }
    let specifierPart = line[fromRange.upperBound...].trimmingCharacters(in: .whitespaces)
    guard let quote = specifierPart.first, quote == "\"" || quote == "'" else { continue }
    let rest = specifierPart.dropFirst()
    guard let endQuote = rest.firstIndex(of: quote) else { continue }
    let moduleName = String(rest[..<endQuote])
    guard languageModules.contains(moduleName) else { continue }
    let names = line[line.index(after: openBrace)..<closeBrace].split(separator: ",")
    for entry in names {
      let cleaned = entry.trimmingCharacters(in: .whitespaces)
      let exported =
        cleaned.components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces)
      if exported == "TLA" { return true }
    }
  }
  return false
}

func isLanguageFile(_ path: String) -> Bool {
  guard path.hasSuffix(".tla.ts"), FileManager.default.fileExists(atPath: path) else {
    return false
  }
  guard let data = FileManager.default.contents(atPath: path),
    let text = String(data: data, encoding: .utf8)
  else {
    return false
  }
  return hasNamedTlaImport(text)
}

func readLanguageFile(_ path: String) throws -> SpecProgram {
  let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
  throw TlaUnsupportedError(
    "tla-swift can't parse TypeScript .tla.ts program \(resolved); use Swift Contract specs instead."
  )
}

func checkSpecification<Result>(
  _ program: SpecProgram,
  _ configPath: String,
  _ check: (String) throws -> Result
) throws -> Result {
  let fileManager = FileManager.default
  guard fileManager.fileExists(atPath: configPath) else {
    throw TlaError("Write \(configPath), which says what to check")
  }
  let baseTemp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
  let directory = baseTemp.appendingPathComponent(
    "tla-swift-specification-\(UUID().uuidString)",
    isDirectory: true
  )
  try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    try? fileManager.removeItem(at: directory)
  }
  for module in program.modules {
    let target = directory.appendingPathComponent("\(module.name).tla")
    try Data(module.text.utf8).write(to: target)
  }
  let specURL = directory.appendingPathComponent("\(program.main.moduleName).tla")
  let configURL = directory.appendingPathComponent("\(program.main.moduleName).cfg")
  try fileManager.copyItem(at: URL(fileURLWithPath: configPath), to: configURL)
  return try check(specURL.path)
}

private func relativeDisplayPath(_ path: String) -> String {
  let cwd = FileManager.default.currentDirectoryPath
  let prefix = cwd.hasSuffix("/") ? cwd : cwd + "/"
  if path.hasPrefix(prefix) {
    return String(path.dropFirst(prefix.count))
  }
  return path
}

func formatContractReport(_ report: ContractReport) -> Int {
  for result in report.results {
    let suffix =
      result.status == "blocked"
      ? ": it relies on \(result.blockers.joined(separator: ", "))"
      : ""
    logStdout("\(result.status) \(result.name)\(suffix)")
    for failure in result.failures {
      logStdout("  \(relativeDisplayPath(failure.path)):\(failure.line) \(failure.message)")
    }
  }
  for assumption in report.assumptions {
    logStdout("assumed: \(assumption)")
  }
  let replay = report.replay
  if !replay.names.isEmpty {
    logStdout("JS.tla ran \(replay.names.joined(separator: ", ")) through \(replay.states) states")
  }
  if !replay.skipped.isEmpty {
    logStdout(
      "JS.tla skipped \(replay.skipped.joined(separator: ", ")), whose contracts it can't evaluate"
    )
  }
  if let problem = replay.problem {
    logStdout("JS.tla stopped: \(problem)")
  }
  let unproved = report.results.filter { $0.status != "proved" }
  if unproved.isEmpty {
    return replay.problem == nil ? ExitStatus.success : ExitStatus.specEvaluationFailure
  }
  return unproved.allSatisfy { $0.kind == "liveness" }
    ? ExitStatus.livenessViolation
    : ExitStatus.safetyViolation
}

func checkContracts(_ program: SpecProgram, _ workers: Int?) throws -> Int {
  _ = workers
  throw TlaUnsupportedError(
    "tla-swift can't verify TypeScript contract program \(program.main.moduleName); use Contract.check in Swift."
  )
}
