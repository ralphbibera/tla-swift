import Foundation

struct WorkflowInputs: Encodable {
  let commit: String
  let files: String
}

struct WorkflowRun: Decodable {
  let status: String
  let conclusion: String?
  let url: String
}

func fixturePath(_ line: String) -> String {
  let name = line.trimmingCharacters(in: .whitespaces).prefix { $0 != "\t" }
  var path = splitCaseMode(String(name)).path
  if let marker = path.range(of: "/packages/conformance/test/tlc/") {
    path = String(path[marker.upperBound...])
  }
  if path.hasPrefix("tlc/") { path.removeFirst("tlc/".count) }
  return String(path.drop { $0 == "/" })
}

func uniqueFixturePaths(_ lines: [String]) -> [String] {
  var seen: Set<String> = []
  return lines.map(fixturePath).filter { !$0.isEmpty && seen.insert($0).inserted }
}

func batches(_ paths: [String], maxCharacters: Int) -> [[String]] {
  var batches: [[String]] = []
  var size = 0
  for path in paths {
    if batches.isEmpty || size + path.count + 1 > maxCharacters {
      batches.append([])
      size = 0
    }
    batches[batches.count - 1].append(path)
    size += path.count + 1
  }
  return batches
}

func requireOutput(_ arguments: [String], input: String? = nil) throws -> CommandResult {
  let result = try runCommand(arguments, input: input)
  guard result.exitCode == 0 else {
    throw ScriptError(
      "command failed (\(result.exitCode ?? -1)): \(arguments.joined(separator: " "))\n"
        + result.allOutput)
  }
  return result
}

struct BisectWorkflow {
  let repository: String
  let ref: String
  let name: String

  func dispatch(commit: String, files: [String]) throws -> String {
    let inputs = WorkflowInputs(commit: commit, files: files.joined(separator: "\n"))
    let result = try requireOutput(
      ["gh", "workflow", "run", name, "--repo", repository, "--ref", ref, "--json"],
      input: String(decoding: try JSONEncoder().encode(inputs), as: UTF8.self))
    guard let id = try Pattern(#"/actions/runs/(\d+)"#).firstMatch(in: result.allOutput)?[1] else {
      throw ScriptError("Could not find run id for worker dispatch:\n\(result.allOutput)")
    }
    return id
  }

  func waitForRun(_ id: String) throws -> WorkflowRun {
    while true {
      let result = try requireOutput([
        "gh", "run", "view", id, "--repo", repository, "--json", "status,conclusion,url",
      ])
      let run = try JSONDecoder().decode(WorkflowRun.self, from: Data(result.output.utf8))
      if run.status == "completed" { return run }
      Thread.sleep(forTimeInterval: 5)
    }
  }

  func statuses(ofRun id: String) throws -> [String: String] {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("bisect-\(id)-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    _ = try requireOutput([
      "gh", "run", "download", id, "--repo", repository, "--name", "bisect-result",
      "--dir", directory.path,
    ])
    var statuses: [String: String] = [:]
    for line in lines(of: try readText(directory.appendingPathComponent("results.tsv")))
    where !isBlank(line) {
      let fields = line.split(separator: "\t", maxSplits: 1)
      guard fields.count == 2 else { throw ScriptError("Invalid result of run \(id): \(line)") }
      statuses[String(fields[0])] = String(fields[1])
    }
    return statuses
  }
}

func findLostCommits(_ arguments: [String]) throws {
  let options = try ScriptOptions(
    arguments,
    allowed: [
      "--repo", "--ref", "--good", "--bad", "--files", "--files-file", "--worker-workflow",
      "--max-chars", "--out",
    ])
  let good = try options.required("--good")
  let bad = try options.required("--bad")
  guard let maxCharacters = Int(options["--max-chars"] ?? "20000"), maxCharacters > 0 else {
    throw ScriptError("Invalid --max-chars")
  }
  var requested = lines(of: options["--files"] ?? "")
  if let file = options.file("--files-file") { requested += lines(of: try readText(file)) }
  let files = uniqueFixturePaths(requested)
  guard !files.isEmpty else { throw ScriptError("No fixture files supplied") }
  let commits = lines(
    of: try requireOutput(["git", "rev-list", "--reverse", "--first-parent", "\(good)..\(bad)"])
      .output)
  guard !commits.isEmpty else { throw ScriptError("No commits between \(good) and \(bad)") }
  print("Bisecting \(files.count) files across \(commits.count) commits")

  let workflow = BisectWorkflow(
    repository: options["--repo"] ?? ProcessInfo.processInfo.environment["GITHUB_REPOSITORY"]
      ?? "ralphbibera/tla-swift",
    ref: options["--ref"] ?? "main",
    name: options["--worker-workflow"] ?? "conformance-bisect-worker.yml")
  let firstFailures = try bisect(files, commitCount: commits.count) { groups in
    var runs: [(id: String, index: Int, files: [String])] = []
    for (index, group) in groups {
      for batch in batches(group, maxCharacters: maxCharacters) {
        let id = try workflow.dispatch(commit: commits[index], files: batch)
        print("  dispatched \(commits[index].prefix(12)) / \(batch.count) files -> run \(id)")
        runs.append((id, index, batch))
      }
    }
    var didPass: [String: Bool] = [:]
    for run in runs {
      let result = try workflow.waitForRun(run.id)
      guard result.conclusion == "success" else {
        throw ScriptError(
          "Worker run \(run.id) for \(commits[run.index]) failed: \(result.conclusion ?? "") \(result.url)")
      }
      let statuses = try workflow.statuses(ofRun: run.id)
      for file in run.files {
        guard let status = statuses[file], status == "pass" || status == "fail" else {
          throw ScriptError("Worker run \(run.id) did not report \(file)")
        }
        didPass[file] = status == "pass"
      }
    }
    return didPass
  }

  var report = [
    "# Lost commit attribution", "", "- Good: `\(good)`", "- Bad: `\(bad)`",
    "- Files: \(files.count)",
  ]
  for (index, commit) in commits.enumerated() {
    let paths = files.filter { firstFailures[$0] == index }.sorted()
    if paths.isEmpty { continue }
    let subject = try requireOutput(["git", "log", "-1", "--format=%h %s", commit]).output
    report += ["", "## \(subject.trimmingCharacters(in: .whitespacesAndNewlines))", ""]
    report += paths.map { "- `\($0)`" }
  }
  let text = report.joined(separator: "\n") + "\n"
  print(text)
  if let file = options.file("--out") { try writeText(text, to: file) }
}

// Returns the index of the first failing commit of each file. The last commit is known to fail.
func bisect(
  _ files: [String], commitCount: Int,
  test: ([(index: Int, files: [String])]) throws -> [String: Bool]
) throws -> [String: Int] {
  var lastPass = Dictionary(uniqueKeysWithValues: files.map { ($0, -1) })
  var firstFailure = Dictionary(uniqueKeysWithValues: files.map { ($0, commitCount - 1) })
  while true {
    var groups: [Int: [String]] = [:]
    for file in files {
      guard let low = lastPass[file], let high = firstFailure[file], low + 1 < high else { continue }
      groups[(low + high) / 2, default: []].append(file)
    }
    if groups.isEmpty { return firstFailure }
    let ordered = groups.sorted { $0.key < $1.key }.map { (index: $0.key, files: $0.value) }
    let didPass = try test(ordered)
    for (index, group) in ordered {
      for file in group {
        guard let passed = didPass[file] else { throw ScriptError("No result for \(file)") }
        if passed { lastPass[file] = index } else { firstFailure[file] = index }
      }
    }
  }
}
