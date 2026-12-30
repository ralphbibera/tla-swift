import Foundation

let TLAPM_OUTCOME_EXITS: [String: [Int32]] = [
  "any": [0, 3, 10, 11, 12],
  "proved": [0],
  "failed": [10],
  "incomplete": [11],
  "empty-target": [12],
  "rejected": [3],
]

private let TLAPM_MODE_ARGUMENTS: [String: [String]] = [
  "obligations": ["-N", "--printallobs"],
  "proof": [],
  "encoding": ["--debug", "tempfiles"],
]

func getTlapmArguments(_ mode: String, _ cacheDirectory: String) -> [String] {
  [
    "--strict", "--toolbox", "0", "0", "--threads", "1", "--cache-dir", cacheDirectory,
  ] + (TLAPM_MODE_ARGUMENTS[mode] ?? [])
}

private let TLAPM_BACKEND_EXTENSIONS: [String: String] = [
  ".smt": "z3", ".smt2": "z3", ".znn": "zenon", ".thy": "isabelle", ".ls4": "ls4",
]

private let TEMPORARY_NAME_RE = (try? NSRegularExpression(pattern: #"\btlapm_[0-9a-f]{6}\b"#))!
private let TIME_USED_RE =
  (try? NSRegularExpression(
    pattern: #"; time-used: [\d.]+ \(\d+%\)"#))!
private let BACKTRACE_LINE_RE =
  (try? NSRegularExpression(
    pattern: #"^(Raised at|Raised by primitive operation at|Called from|Re-raised at) .*\n"#,
    options: [.anchorsMatchLines]))!
private let ZENON_COMMAND_RE =
  (try? NSRegularExpression(
    pattern: #"(\(\* BEGIN ZENON INPUT\n);; .*\n"#))!
private let MISSING_EXECUTABLE_RE =
  (try? NSRegularExpression(
    pattern: #"(not found in this PATH:\n).*\n"#))!
private let SHELL_NOT_FOUND_RE =
  (try? NSRegularExpression(
    pattern: #"^sh: .*type: \S+: not found\n"#, options: [.anchorsMatchLines]))!
private let CONFIG_DUMP_RE =
  (try? NSRegularExpression(
    pattern: #"^version == ".*"\n((?!@!!).*\S.*\n)*"#, options: [.anchorsMatchLines]))!
private let TOOLBOX_BLOCK_RE =
  (try? NSRegularExpression(
    pattern: #"@!!BEGIN\n([\s\S]*?)@!!END\n?"#,
    options: [.dotMatchesLineSeparators]))!
private let TOOLBOX_FIELD_RE = (try? NSRegularExpression(pattern: #"^@!!([a-z]+):(.*)$"#))!

struct ToolboxMessageField: Equatable {
  var name: String
  var value: String
}

struct ToolboxMessage {
  var fields: [ToolboxMessageField] = []

  mutating func set(_ name: String, _ value: String) {
    if let index = fields.firstIndex(where: { $0.name == name }) {
      fields[index].value = value
    } else {
      fields.append(ToolboxMessageField(name: name, value: value))
    }
  }

  func value(_ name: String) -> String? {
    fields.first { $0.name == name }?.value
  }
}

private func regexString(_ regex: NSRegularExpression, _ text: String) -> String {
  let ns = text as NSString
  return regex.stringByReplacingMatches(
    in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
}

private func replaceRegex(
  _ regex: NSRegularExpression, _ text: String, with template: String, firstOnly: Bool = false
) -> String {
  let ns = text as NSString
  let range = NSRange(location: 0, length: ns.length)
  if firstOnly {
    guard let match = regex.firstMatch(in: text, range: range) else { return text }
    return ns.replacingCharacters(
      in: match.range,
      with: regex.replacementString(
        for: match, in: text, offset: 0, template: template))
  }
  return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
}

private func trimEnd(_ text: String) -> String {
  text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
}

func parseToolboxMessage(_ block: String) -> ToolboxMessage {
  var fields = ToolboxMessage()
  var key: String?
  for line in block.components(separatedBy: "\n") {
    let ns = line as NSString
    if let match = TOOLBOX_FIELD_RE.firstMatch(
      in: line, range: NSRange(location: 0, length: ns.length))
    {
      let parsedKey = ns.substring(with: match.range(at: 1))
      let parsedValue = ns.substring(with: match.range(at: 2))
      fields.set(parsedKey, parsedValue)
      key = parsedKey
      continue
    }
    if let key, let current = fields.value(key) {
      fields.set(key, current + "\n" + line)
    }
  }
  for index in fields.fields.indices {
    fields.fields[index].value = trimEnd(fields.fields[index].value)
  }
  return fields
}

func formatToolboxMessage(_ fields: ToolboxMessage) -> String {
  fields.fields.map { "@\($0.name): \($0.value)" }.joined(separator: "\n")
}

func normalizeTlapmTranscript(_ output: String, _ directory: String) -> String {
  var text =
    output
    .replacingOccurrences(of: "/private\(directory)", with: "")
    .replacingOccurrences(of: directory, with: "")
  text = replaceRegex(TEMPORARY_NAME_RE, text, with: "tlapm_<id>")
  text = replaceRegex(TIME_USED_RE, text, with: "")
  text = replaceRegex(SHELL_NOT_FOUND_RE, text, with: "")
  text = replaceRegex(BACKTRACE_LINE_RE, text, with: "")
  text = replaceRegex(CONFIG_DUMP_RE, text, with: "")
  text = replaceRegex(MISSING_EXECUTABLE_RE, text, with: "$1<PATH>\n", firstOnly: true)

  var messages: [ToolboxMessage] = []
  let ns = text as NSString
  var remainder = ""
  var cursor = 0
  for match in TOOLBOX_BLOCK_RE.matches(
    in: text, range: NSRange(location: 0, length: ns.length))
  {
    remainder += ns.substring(
      with: NSRange(location: cursor, length: match.range.location - cursor))
    remainder += "\u{0}"
    messages.append(parseToolboxMessage(ns.substring(with: match.range(at: 1))))
    cursor = match.range.location + match.range.length
  }
  if cursor < ns.length {
    remainder += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
  }

  var lines: [String] = []
  for line in remainder.components(separatedBy: "\n") {
    if line.hasPrefix("\\* ") || line.hasPrefix("(* created new")
      || line.hasPrefix("(* fingerprints written")
    {
      continue
    }
    lines.append(line.replacingOccurrences(of: "\u{0}", with: ""))
  }

  var obligations: [Int: [ToolboxMessage]] = [:]
  var others: [ToolboxMessage] = []
  for message in messages {
    guard message.value("type") == "obligation", let idText = message.value("id"),
      let id = Int(idText)
    else {
      others.append(message)
      continue
    }
    obligations[id, default: []].append(message)
  }
  var obligationText: [String] = []
  for id in obligations.keys.sorted() {
    let entries = obligations[id]!
    let first = entries[0]
    let last = entries.last!
    obligationText.append(formatToolboxMessage(first))
    if entries.count > 1 { obligationText.append(formatToolboxMessage(last)) }
  }
  let log = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(
    separator: "\n")
  let sections =
    obligationText + others.map(formatToolboxMessage) + (log.isEmpty ? [] : [log])
  return sections.joined(separator: "\n\n")
}

func getTlapmStatuses(_ transcript: String) -> String {
  transcript.components(separatedBy: "\n").filter { line in
    ["@status: ", "@prover: ", "@type: ", "@count: "].contains { prefix in
      line.hasPrefix(prefix)
    }
  }.joined(separator: "\n")
}

private func getTlapmBackend(_ path: String) -> String? {
  TLAPM_BACKEND_EXTENSIONS[
    (path as NSString).pathExtension.isEmpty
      ? "" : "." + (path as NSString).pathExtension]
}

func getEncodings(_ cacheDirectory: String, _ moduleName: String) -> String {
  let directory = (cacheDirectory as NSString).appendingPathComponent("\(moduleName).tlaps")
  guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
    return ""
  }
  var encodings: [(backend: String, text: String)] = []
  for name in names {
    guard let backend = getTlapmBackend(name) else { continue }
    let path = (directory as NSString).appendingPathComponent(name)
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
    var text = replaceRegex(TEMPORARY_NAME_RE, source, with: "tlapm_<id>")
    text = replaceRegex(ZENON_COMMAND_RE, text, with: "$1;; <zenon command>\n", firstOnly: true)
    encodings.append((backend, trimEnd(text)))
  }
  encodings.sort { left, right in
    left.backend == right.backend
      ? left.text.localizedCompare(right.text) == .orderedAscending
      : left.backend.localizedCompare(right.backend) == .orderedAscending
  }
  return encodings.map { "--- \($0.backend)\n\($0.text)" }.joined(separator: "\n\n")
}

struct TlapmReplay {
  let path: URL
  let fileName: String
  let moduleName: String
  let mode: String
  let outcome: String
  let args: [String]
  let includes: [String]
  let source: String
  let expectedExit: Int32
  let expectedTranscript: String
}

func tlapmReplay(in file: URL) throws -> TlapmReplay? {
  let text = try String(contentsOf: file, encoding: .utf8)
    .replacingOccurrences(of: "\r\n", with: "\n")
  guard text.hasPrefix("(*---\n") else { return nil }
  guard let header = text.range(of: "\n---*)\n"),
    let start = text.range(of: "\n(*--- recorded\n", options: .backwards),
    let end = text.range(of: "\n---*)", options: .backwards),
    header.upperBound <= start.lowerBound, start.upperBound < end.lowerBound
  else { return nil }
  let metadata = Fields(String(text[..<header.lowerBound].dropFirst(6)))
  let recordings = Fields(String(text[start.upperBound..<end.lowerBound]))
  let corrections = metadata.nested("correct")
  guard let expected = corrections?.nested("all") ?? recordings.nested("all"),
    let exit = Int32(try expected.scalar("exit"))
  else { return nil }
  let source =
    text[..<start.lowerBound].replacingOccurrences(
      of: #"\s+$"#, with: "", options: .regularExpression) + "\n"
  return TlapmReplay(
    path: file,
    fileName: file.lastPathComponent,
    moduleName: file.deletingPathExtension().lastPathComponent,
    mode: try metadata.scalar("mode").isEmpty ? "proof" : metadata.scalar("mode"),
    outcome: try metadata.scalar("outcome"),
    args: try metadata.list("args"),
    includes: try metadata.list("includes"),
    source: source,
    expectedExit: exit,
    expectedTranscript: try expected.scalar("transcript"))
}

private func copyTlapmIncludes(_ test: TlapmReplay, to directory: URL) throws {
  for include in test.includes {
    guard !include.hasPrefix("/"), !include.split(separator: "/").contains("..") else {
      throw ReplayError("Invalid include path: \(include)")
    }
    let target = directory.appendingPathComponent(include)
    try FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(
      at: test.path.deletingLastPathComponent().appendingPathComponent(include), to: target)
  }
}

private func checkTlapmReplay(
  _ test: TlapmReplay, compiler: URL, timeout: Int
) throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: directory) }
  try copyTlapmIncludes(test, to: directory)
  let moduleURL = directory.appendingPathComponent(test.fileName)
  try test.source.write(to: moduleURL, atomically: true, encoding: .utf8)
  let cacheDirectory = directory.appendingPathComponent(".tlacache")
  let stdoutPath = directory.appendingPathComponent(".stdout")
  let stderrPath = directory.appendingPathComponent(".stderr")
  FileManager.default.createFile(atPath: stdoutPath.path, contents: nil)
  FileManager.default.createFile(atPath: stderrPath.path, contents: nil)
  let stdout = try FileHandle(forWritingTo: stdoutPath)
  let stderr = try FileHandle(forWritingTo: stderrPath)
  defer {
    try? stdout.close()
    try? stderr.close()
  }
  let process = Process()
  process.currentDirectoryURL = directory
  process.executableURL = compiler
  process.arguments =
    ["tlapm"] + getTlapmArguments(test.mode, cacheDirectory.path) + test.args
    + [test.fileName]
  process.standardOutput = stdout
  process.standardError = stderr
  try process.run()
  let timer = ProcessTimeout(pid: process.processIdentifier)
  let timeoutWork = DispatchWorkItem { timer.fire() }
  DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout), execute: timeoutWork)
  process.waitUntilExit()
  timeoutWork.cancel()
  timer.finished()
  try stdout.close()
  try stderr.close()
  let standardOutput =
    (try? String(contentsOf: stdoutPath, encoding: .utf8)) ?? ""
  let standardError =
    (try? String(contentsOf: stderrPath, encoding: .utf8)) ?? ""
  if process.terminationReason != .exit {
    let logs = (standardError + standardOutput).trimmingCharacters(
      in: .whitespacesAndNewlines)
    let tail = logs.count > 4000 ? String(logs.suffix(4000)) : logs
    throw ReplayError("tlapm killed by signal \(process.terminationStatus)\n\(tail)")
  }
  if process.terminationStatus != test.expectedExit {
    throw ReplayError("Expected exit \(test.expectedExit), got \(process.terminationStatus)")
  }
  let transcript = normalizeTlapmTranscript(
    standardOutput + "\n" + standardError, directory.path)
  let encodings =
    test.mode == "encoding"
      && FileManager.default.fileExists(
        atPath: cacheDirectory.appendingPathComponent("\(test.moduleName).tlaps").path)
    ? getEncodings(cacheDirectory.path, test.moduleName) : ""
  let actual = encodings.isEmpty ? transcript : "\(transcript)\n\n\(encodings)"
  if getTlapmStatuses(actual) != getTlapmStatuses(test.expectedTranscript) {
    throw ReplayError(
      "TLAPM status mismatch\n- \(getTlapmStatuses(test.expectedTranscript))\n+ \(getTlapmStatuses(actual))"
    )
  }
  if actual != test.expectedTranscript {
    let left = test.expectedTranscript.components(separatedBy: "\n")
    let right = actual.components(separatedBy: "\n")
    let index = zip(left, right).prefix(while: ==).count
    throw ReplayError(
      "Transcript line \(index + 1)\n- \(index < left.count ? left[index] : "<end>")\n+ \(index < right.count ? right[index] : "<end>")"
    )
  }
}

struct TlapmSuiteSummary {
  var passed = 0
  var failed = 0
  var modes: [String: (passed: Int, failed: Int)] = [:]
}

private func tlapmOutcome(
  _ replay: TlapmReplay, compiler: URL, timeout: Int
) -> String {
  do {
    try checkTlapmReplay(replay, compiler: compiler, timeout: timeout)
    return "PASS \(replay.path.path) [\(replay.mode)]"
  } catch {
    return "FAIL \(replay.path.path) [\(replay.mode)]: \(error)"
  }
}

final class TlapmOutcomeStore: @unchecked Sendable {
  private let lock = NSLock()
  private var outcomes: [String]
  private var modes: [String]
  private var next = 0
  private var passed = 0
  private var failed = 0
  private var modeCounts: [String: (passed: Int, failed: Int)] = [:]

  init(count: Int, modes: [String]) {
    outcomes = Array(repeating: "", count: count)
    self.modes = modes
  }

  func record(_ outcome: String, at index: Int) {
    lock.lock()
    defer { lock.unlock() }
    outcomes[index] = outcome
    let mode = modes[index]
    if outcome.hasPrefix("PASS ") {
      passed += 1
      modeCounts[mode, default: (0, 0)].passed += 1
    } else {
      failed += 1
      modeCounts[mode, default: (0, 0)].failed += 1
    }
    while next < outcomes.count, !outcomes[next].isEmpty {
      print(outcomes[next])
      next += 1
    }
  }

  func summary() -> TlapmSuiteSummary {
    lock.lock()
    defer { lock.unlock() }
    return TlapmSuiteSummary(passed: passed, failed: failed, modes: modeCounts)
  }
}

func runTlapmSuite(
  files: [URL], compiler: URL, timeout: Int, jobs: Int
) throws -> TlapmSuiteSummary {
  var replays: [TlapmReplay] = []
  var parseFailures: [String] = []
  for file in files {
    do {
      if let replay = try tlapmReplay(in: file) { replays.append(replay) }
    } catch {
      parseFailures.append("FAIL \(file.path) [unknown]: \(error)")
    }
  }
  let store = TlapmOutcomeStore(count: replays.count, modes: replays.map(\.mode))
  if jobs == 1 {
    for (index, replay) in replays.enumerated() {
      store.record(tlapmOutcome(replay, compiler: compiler, timeout: timeout), at: index)
    }
  } else {
    let queue = DispatchQueue(label: "tlapm-conformance", attributes: .concurrent)
    let group = DispatchGroup()
    let semaphore = DispatchSemaphore(value: jobs)
    for (index, replay) in replays.enumerated() {
      semaphore.wait()
      group.enter()
      queue.async {
        let outcome = tlapmOutcome(replay, compiler: compiler, timeout: timeout)
        store.record(outcome, at: index)
        semaphore.signal()
        group.leave()
      }
    }
    group.wait()
  }
  var summary = store.summary()
  for line in parseFailures {
    print(line)
    summary.failed += 1
    summary.modes["unknown", default: (0, 0)].failed += 1
  }
  print("\(summary.passed) passed, \(summary.failed) failed")
  for mode in summary.modes.keys.sorted() {
    let counts = summary.modes[mode]!
    print("\(mode): \(counts.passed) passed, \(counts.failed) failed")
  }
  return summary
}
