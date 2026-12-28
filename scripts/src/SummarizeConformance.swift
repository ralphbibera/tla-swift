import Foundation

struct ConformanceRecord {
  let label: String
  let didPass: Bool
  let reason: String
  var expected = ""
  var actual = ""

  // The fixture path below the tlc folder, with the mode when there is one.
  var name: String {
    let marker = "/packages/conformance/test/tlc/"
    let relative = label.range(of: marker).map { String(label[$0.upperBound...]) } ?? label
    return "tlc/\(relative)"
  }

  var folder: String {
    let parts = splitCaseMode(name).path.dropFirst("tlc/".count)
      .split(separator: "/", omittingEmptySubsequences: false)
    return parts[0] == "generated" && parts.count > 1 ? "generated/\(parts[1])" : String(parts[0])
  }
}

func parseConformanceLog(_ text: String) throws -> (records: [ConformanceRecord], isComplete: Bool) {
  let total = try Pattern(#"^\d+ passed, \d+ failed$"#)
  var records: [ConformanceRecord] = []
  var isComplete = false
  var isOpen = false
  for line in lines(of: text) {
    if line.hasPrefix("PASS ") {
      records.append(ConformanceRecord(label: String(line.dropFirst(5)), didPass: true, reason: ""))
      isOpen = false
    } else if line.hasPrefix("FAIL ") {
      let body = String(line.dropFirst(5))
      let separator = body.range(of: ": ")
      records.append(
        ConformanceRecord(
          label: separator.map { String(body[..<$0.lowerBound]) } ?? body, didPass: false,
          reason: separator.map { String(body[$0.upperBound...]) } ?? ""))
      isOpen = true
    } else if total.isFound(in: line) {
      isComplete = true
      isOpen = false
    } else if isOpen, line.hasPrefix("- "), records[records.count - 1].expected.isEmpty {
      records[records.count - 1].expected = String(line.dropFirst(2))
    } else if isOpen, line.hasPrefix("+ "), records[records.count - 1].actual.isEmpty {
      records[records.count - 1].actual = String(line.dropFirst(2))
    }
  }
  return (records, isComplete)
}

struct ConformanceSummary {
  let records: [ConformanceRecord]
  let logCount: Int
  let incompleteLogs: [String]
  let expectedShards: Int
  let commit: String
  let previousCommit: String
  let previousFailures: Set<String>
  let commitsBetween: [String]

  var failures: [ConformanceRecord] { records.filter { !$0.didPass } }
  var missingShards: Int { max(0, expectedShards - logCount) }
  var isComplete: Bool { missingShards == 0 && incompleteLogs.isEmpty }

  var lost: [String] {
    previousCommit.isEmpty
      ? [] : Set(failures.map(\.name)).subtracting(previousFailures).sorted()
  }

  func failureTable() -> String {
    let rows = failures.map { record in
      [record.name, record.reason, record.expected, record.actual].map { field in
        field.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      }.joined(separator: "\t") + "\n"
    }
    return "case\treason\texpected\tactual\n" + rows.joined()
  }

  func markdown() throws -> String {
    let lost = lost
    let gotZero = try Pattern(#"Expected exit [1-9]\d*, got 0\b"#)
    let refused = try Pattern(#"Expected exit 0, got [1-9]\d*\b"#)
    let missing = missingShards > 0 ? " (\(missingShards) missing)" : ""
    var output = [
      "# Conformance replay", "",
      "- Commit: `\(commit)`",
      "- Shards completed: \(logCount - incompleteLogs.count)/\(expectedShards)\(missing)",
      "- Total: \(records.count)", "",
      "| Folder | Passed | Failed | Total |",
      "| --- | ---: | ---: | ---: |",
    ]
    let folders = Dictionary(grouping: records, by: \.folder)
    for (folder, records) in folders.sorted(by: { $0.key < $1.key }) {
      let passed = records.filter(\.didPass).count
      let name = folder.replacingOccurrences(of: "|", with: "\\|")
      output.append("| \(name) | \(passed) | \(records.count - passed) | \(records.count) |")
    }
    output += [
      "", "| Measure | Count |", "| --- | ---: |",
      "| Passed | \(records.count - failures.count) |",
      "| Failed | \(failures.count) |",
      "| Broken specs that pass (expected error, got 0) | \(failures.filter { gotZero.isFound(in: $0.reason) }.count) |",
      "| Correct specs refused | \(failures.filter { refused.isFound(in: $0.reason) }.count) |",
      "| Processes killed by a signal | \(failures.filter { $0.reason.contains("Checker killed by signal") }.count) |",
      "",
    ]
    if previousCommit.isEmpty {
      output += ["## Baseline", "", "No previous finished run failure list was available."]
    } else {
      output += ["## Lost since \(previousCommit.prefix(12))", ""]
      if lost.isEmpty {
        output.append("No lost cases.")
      } else {
        output += ["\(lost.count) case(s) that passed in the previous run now fail:", ""]
        output += lost.prefix(200).map { "- `\($0)`" }
        if lost.count > 200 {
          output.append("- ... and \(lost.count - 200) more in the failure artifact")
        }
      }
      if !commitsBetween.isEmpty {
        output += ["", "Commits between the two runs:", ""] + commitsBetween
      }
    }
    if !isComplete {
      output += ["", "## Incomplete shards", "", "Missing shard logs: \(missingShards)"]
      output += incompleteLogs.map { "- `\($0)` did not finish" }
    }
    return output.joined(separator: "\n") + "\n"
  }
}

func summarizeConformance(_ arguments: [String]) throws -> Bool {
  let options = try ScriptOptions(
    arguments,
    allowed: [
      "--logs", "--expected-shards", "--commit", "--previous-failures", "--previous-commit",
      "--commits-file", "--out-failures", "--out-lost-files", "--out-summary",
    ])
  guard let expectedShards = Int(try options.required("--expected-shards")) else {
    throw ScriptError("Invalid --expected-shards")
  }
  let logs = try FileManager.default.contentsOfDirectory(
    at: URL(fileURLWithPath: try options.required("--logs")), includingPropertiesForKeys: nil
  ).filter { $0.lastPathComponent.hasPrefix("result-") && $0.pathExtension == "log" }
    .sorted { $0.path < $1.path }
  var records: [ConformanceRecord] = []
  var incompleteLogs: [String] = []
  for log in logs {
    let parsed = try parseConformanceLog(try readText(log))
    records += parsed.records
    if !parsed.isComplete { incompleteLogs.append(log.lastPathComponent) }
  }
  // Neither file exists after the first run.
  func existingLines(_ option: String) throws -> [String] {
    guard let file = options.file(option), FileManager.default.fileExists(atPath: file.path) else {
      return []
    }
    return lines(of: try readText(file))
  }
  let previousFailures = try existingLines("--previous-failures").dropFirst()
    .filter { !isBlank($0) }.map { String($0.prefix { $0 != "\t" }) }
  let summary = ConformanceSummary(
    records: records, logCount: logs.count, incompleteLogs: incompleteLogs,
    expectedShards: expectedShards, commit: try options.required("--commit"),
    previousCommit: options["--previous-commit"] ?? "",
    previousFailures: Set(previousFailures),
    commitsBetween: try existingLines("--commits-file").filter { !$0.isEmpty })

  try writeText(
    summary.failureTable(), to: URL(fileURLWithPath: try options.required("--out-failures")))
  if let file = options.file("--out-lost-files") {
    let paths = Set(summary.lost.map { splitCaseMode($0).path.dropFirst("tlc/".count) }).sorted()
    try writeText(paths.map { "\($0)\n" }.joined(), to: file)
  }
  try writeText(
    try summary.markdown(), to: URL(fileURLWithPath: try options.required("--out-summary")))
  return summary.lost.isEmpty && summary.isComplete
}
