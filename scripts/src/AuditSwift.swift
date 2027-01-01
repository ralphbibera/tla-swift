import Foundation

enum AuditNativeOutcome: Equatable, Sendable {
  case passed
  case violated
  case trap
  case noCompile(String)
  case unexpected(String)

  var label: String {
    switch self {
    case .passed: return "true"
    case .violated: return "false"
    case .trap: return "trap"
    case .noCompile: return "nocompile"
    case .unexpected(let text): return "unexpected(\(text))"
    }
  }
}

enum AuditCheckerOutcome: Equatable, Sendable {
  case exited(Int32, detail: String)
  /// The checker can't check the case, or passed it without the functions that it calls.
  case refused(String)
  case timedOut

  var label: String {
    switch self {
    case .exited(let code, _): return String(code)
    case .refused: return "refused"
    case .timedOut: return "timeout"
    }
  }

  var detail: String {
    switch self {
    case .exited(_, let detail), .refused(let detail): return detail
    case .timedOut: return "timed out"
    }
  }
}

enum AuditVerdict: String, Equatable, Sendable {
  case ok
  case falsePass = "FALSE-PASS"
  case missedTrap = "MISSED-TRAP"
  case falseTrap = "FALSE-TRAP"
  case check
  case newRefusal = "REFUSED"
  case oldRefusal = "NOT-REFUSED"
  case timeout = "TIMEOUT"
  case noCompile = "NOCOMPILE"
  case nativeUnexpected = "NATIVE-UNEXPECTED"

  var isFailure: Bool {
    switch self {
    case .ok, .check: return false
    case .falsePass, .missedTrap, .falseTrap, .newRefusal, .oldRefusal, .timeout, .noCompile,
      .nativeUnexpected:
      return true
    }
  }
}

struct AuditCaseResult: Sendable {
  let name: String
  let native: AuditNativeOutcome
  let checker: AuditCheckerOutcome
  let verdict: AuditVerdict
}

func auditVerdict(
  native: AuditNativeOutcome, checker: AuditCheckerOutcome, isRefusalExpected: Bool
) -> AuditVerdict {
  switch native {
  case .noCompile: return .noCompile
  case .unexpected: return .nativeUnexpected
  case .passed, .violated, .trap: break
  }
  let code: Int32
  switch checker {
  case .timedOut: return .timeout
  case .refused: return isRefusalExpected ? .ok : .newRefusal
  case .exited(let status, _): code = status
  }
  switch native {
  case .violated where code == 0: return .falsePass
  case .trap where code == 0: return .missedTrap
  case .passed where code == 12: return .check
  case .passed where code != 0: return .falseTrap
  case .violated where code != 12: return .falseTrap
  // Other codes say that the checker itself failed.
  case .trap where ![10, 12, 14].contains(code): return .falseTrap
  default: return isRefusalExpected ? .oldRefusal : .ok
  }
}

func splitCommandLine(_ text: String) throws -> [String] {
  var tokens: [String] = []
  var current = ""
  var quote: Character?
  var isEscaping = false
  var hasToken = false
  for character in text {
    if isEscaping {
      current.append(character)
      isEscaping = false
      hasToken = true
      continue
    }
    if let activeQuote = quote {
      if character == activeQuote {
        quote = nil
      } else if activeQuote == "\"" && character == "\\" {
        isEscaping = true
      } else {
        current.append(character)
      }
      hasToken = true
      continue
    }
    if character == "\\" {
      isEscaping = true
      hasToken = true
    } else if character == "\"" || character == "'" {
      quote = character
      hasToken = true
    } else if character.isWhitespace {
      if hasToken {
        tokens.append(current)
        current = ""
        hasToken = false
      }
    } else {
      current.append(character)
      hasToken = true
    }
  }
  if isEscaping || quote != nil {
    throw ScriptError("Unterminated quote or escape in command line: \(text)")
  }
  if hasToken { tokens.append(current) }
  return tokens
}

func resolveCheckerCommand(_ rawCommand: String?) throws -> [String] {
  let cwd = FileManager.default.currentDirectoryPath
  guard let rawCommand else {
    let executable = URL(fileURLWithPath: debugChecker.path, relativeTo: URL(fileURLWithPath: cwd))
      .standardizedFileURL.path
    return [executable, "-noGenerateSpecTE"]
  }
  var parts = try splitCommandLine(rawCommand)
  guard let first = parts.first, !first.isEmpty else {
    throw ScriptError("--tla needs a non-empty command")
  }
  if first.contains("/") && !first.hasPrefix("/") {
    parts[0] =
      URL(fileURLWithPath: first, relativeTo: URL(fileURLWithPath: cwd))
      .standardizedFileURL.path
  }
  return parts
}

func runSwiftAudit(
  casesDirectory: URL,
  checkerCommand: [String],
  filter: String? = nil,
  timeout: Double = 15,
  jobs: Int = 4
) throws -> Bool {
  let files = FileManager.default
  guard isDirectory(casesDirectory) else {
    throw ScriptError("Audit cases directory not found: \(casesDirectory.path)")
  }
  let entries = try files.contentsOfDirectory(
    at: casesDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
  )
  let names =
    entries
    .filter { $0.pathExtension == "swift" }
    .map { $0.deletingPathExtension().lastPathComponent }
    .filter { name in
      guard let filter, !filter.isEmpty else { return true }
      return name.localizedCaseInsensitiveContains(filter)
    }
    .sorted()
  guard !names.isEmpty else {
    throw ScriptError("No audit cases found in \(casesDirectory.path)")
  }
  let workerCount = max(1, min(jobs, names.count))
  let results = try runInParallel(names, jobs: workerCount) { name in
    try runSingleAuditCase(
      name: name, casesDirectory: casesDirectory, checkerCommand: checkerCommand, timeout: timeout)
  }

  var okCount = 0
  var falsePassCount = 0
  var missedTrapCount = 0
  var falseTrapCount = 0
  var checkCount = 0
  var newRefusalCount = 0
  var oldRefusalCount = 0
  var timeoutCount = 0
  var noCompileCount = 0
  var unexpectedCount = 0
  var tlaPassCount = 0
  var tlaViolateCount = 0
  var tlaTrapCount = 0
  var tlaRefuseCount = 0

  for result in results {
    switch result.verdict {
    case .ok: okCount += 1
    case .falsePass: falsePassCount += 1
    case .missedTrap: missedTrapCount += 1
    case .falseTrap: falseTrapCount += 1
    case .check: checkCount += 1
    case .newRefusal: newRefusalCount += 1
    case .oldRefusal: oldRefusalCount += 1
    case .timeout: timeoutCount += 1
    case .noCompile: noCompileCount += 1
    case .nativeUnexpected: unexpectedCount += 1
    }
    switch result.checker {
    case .refused: tlaRefuseCount += 1
    case .exited(0, _): tlaPassCount += 1
    case .exited(12, _): tlaViolateCount += 1
    case .exited: tlaTrapCount += 1
    case .timedOut: break
    }
    let detail = result.checker.detail
    let suffix = detail.isEmpty ? "" : " \(detail)"
    print(
      "\(result.verdict.rawValue) \(result.name) native=\(result.native.label) tla=\(result.checker.label)\(suffix)"
    )
  }

  print(
    "SUMMARY total=\(results.count) ok=\(okCount) false_pass=\(falsePassCount) missed_trap=\(missedTrapCount) false_trap=\(falseTrapCount) check=\(checkCount) refused=\(newRefusalCount) not_refused=\(oldRefusalCount) timeout=\(timeoutCount) nocompile=\(noCompileCount) unexpected=\(unexpectedCount) tla_pass=\(tlaPassCount) tla_violate=\(tlaViolateCount) tla_trap=\(tlaTrapCount) tla_refuse=\(tlaRefuseCount)"
  )
  return !results.contains { $0.verdict.isFailure }
}

private func runSingleAuditCase(
  name: String,
  casesDirectory: URL,
  checkerCommand: [String],
  timeout: Double
) throws -> AuditCaseResult {
  let files = FileManager.default
  let swiftFile = casesDirectory.appendingPathComponent("\(name).swift")
  let callFile = casesDirectory.appendingPathComponent("\(name).call")
  guard files.fileExists(atPath: callFile.path) else {
    throw ScriptError("Missing .call file for audit case \(name): \(callFile.path)")
  }
  let swiftText = try readText(swiftFile)
  let callText = try readText(callFile)

  let scratch = files.temporaryDirectory.appendingPathComponent(
    "tla-audit-\(name)-\(UUID().uuidString)")
  try files.createDirectory(at: scratch, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: scratch) }

  let caseCopy = scratch.appendingPathComponent("\(name).swift")
  let mainFile = scratch.appendingPathComponent("main.swift")
  let binary = scratch.appendingPathComponent("nat")
  try writeText(swiftText, to: caseCopy)
  // In one file with its calls, a program is a script, and Swift computes its variables at the start.
  let imports = lines(of: swiftText).filter { $0.hasPrefix("import ") }.joined(separator: "\n")
  try writeText(imports + "\n" + callText, to: mainFile)
  var native = try runNativeCase([caseCopy, mainFile], binary: binary, in: scratch)
  if case .noCompile = native {
    // The calls of some cases use private declarations.
    try writeText(swiftText + "\n" + callText, to: mainFile)
    native = try runNativeCase([mainFile], binary: binary, in: scratch)
  }
  let checker = try runCheckerCase(
    command: checkerCommand, caseFileName: "\(name).swift",
    called: findCalledFunctions(callText), in: scratch, timeout: timeout)
  return AuditCaseResult(
    name: name, native: native, checker: checker,
    verdict: auditVerdict(
      native: native, checker: checker,
      isRefusalExpected: try findRefusalMark(swiftText)))
}

/// Whether a case has the line of those that the checker is meant to refuse.
func findRefusalMark(_ swiftText: String) throws -> Bool {
  let marks = lines(of: swiftText).filter { $0.hasPrefix("// audit:") }
  if let unknown = marks.first(where: { $0 != "// audit: refused" }) {
    throw ScriptError("The only audit line is \"// audit: refused\", not \"\(unknown)\"")
  }
  return !marks.isEmpty
}

/// The functions that a `.call` file calls, without those of the library and inits.
func findCalledFunctions(_ callText: String) -> [String] {
  let words: Set = ["print", "do", "catch", "if", "for", "while", "switch"]
  return callText.matches(of: /([A-Za-z_]\w*)\s*[({]/).map { String($0.1) }.filter {
    $0.first?.isUppercase == false && !words.contains($0)
  }
}

/// The first function that a passing check neither called nor looked at.
func findUncalled(_ called: [String], in output: [String]) -> String? {
  // A check that starts again with fewer functions prints its actions again.
  let considered = [
    "actions:", "rules:", "called ", "not called because nothing in them can crash",
  ]
  .compactMap { start in output.last { $0.hasPrefix(start) } }
  let words = Set(
    considered.flatMap { $0.split { !($0.isLetter || $0.isNumber || $0 == "_") } }.map(String.init))
  return called.first { !words.contains($0) }
}

private func runNativeCase(_ sources: [URL], binary: URL, in scratch: URL) throws
  -> AuditNativeOutcome
{
  let compiled = try runCommand(
    ["swiftc", "-swift-version", "5", "-Onone"] + sources.map(\.path) + ["-o", binary.path],
    in: scratch, timeout: 30)
  guard compiled.exitCode == 0 else {
    let message =
      lines(of: compiled.errorOutput).first { $0.contains("error:") }
      ?? lines(of: compiled.errorOutput).first ?? "swiftc failed"
    return .noCompile(String(message.prefix(110)))
  }
  let ran = try runCommand(
    ["SWIFT_BACKTRACE=enable=no", binary.path], in: scratch, timeout: 10)
  guard ran.exitCode == 0 else { return .trap }
  let trimmed = ran.output.trimmingCharacters(in: .whitespacesAndNewlines)
  if trimmed == "true" { return .passed }
  if trimmed == "false" { return .violated }
  if trimmed.isEmpty { return .trap }
  return .unexpected(String(trimmed.prefix(60)))
}

private func runCheckerCase(
  command: [String], caseFileName: String, called: [String], in scratch: URL, timeout: Double
) throws -> AuditCheckerOutcome {
  let ran = try runCommand(command + [caseFileName], in: scratch, timeout: timeout)
  guard let code = ran.exitCode else { return .timedOut }
  let allLines = lines(of: ran.output + "\n" + ran.errorOutput)
  let firstMatch =
    allLines.first { $0.contains("Error") || $0.contains("No error") }
    ?? allLines.first { !isBlank($0) }
    ?? ""
  if code != 0, let limit = allLines.first(where: { $0.contains("tla-swift can't ") }) {
    return .refused(String(limit.prefix(110)))
  }
  if code == 0, let name = findUncalled(called, in: allLines) {
    return .refused("the check passes without a call of \(name)")
  }
  return .exited(code, detail: String(firstMatch.prefix(110)))
}
