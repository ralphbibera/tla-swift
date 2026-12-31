import Foundation

let usage =
  "Usage: conformance [--tla PATH] [--compare-tla PATH] [--filter TEXT] [--list FILE] [--limit N] [--timeout SECONDS] [--jobs N] [--reuse-workers] [--reverse] [--shard I/N] [FILE|DIRECTORY ...]"

struct Shard: Equatable {
  let index: Int
  let total: Int

  init?(_ text: String) {
    let parts = text.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let index = Int(parts[0]), let total = Int(parts[1]),
      total > 0, index >= 1, index <= total
    else { return nil }
    self.index = index
    self.total = total
  }

  func includes(_ position: Int) -> Bool {
    position % total == index - 1
  }
}

struct Options: @unchecked Sendable {
  var executable = URL(fileURLWithPath: ".build/debug/tla")
  var reference: URL?
  var filter = ""
  var listPath: URL?
  var limit = Int.max
  var timeout = 30
  var jobs = ProcessInfo.processInfo.activeProcessorCount
  var reuseWorkers = false
  var reverse = false
  var shard: Shard?
  var roots: [URL] = []

  init() throws {
    var args = CommandLine.arguments.dropFirst().makeIterator()
    while let arg = args.next() {
      func value() throws -> String {
        guard let value = args.next() else { throw ReplayError("Missing value for \(arg)") }
        return value
      }
      func positive() throws -> Int {
        guard let number = Int(try value()), number > 0 else { throw ReplayError("Invalid \(arg)") }
        return number
      }
      switch arg {
      case "--help", "-h":
        print(usage)
        exit(0)
      case "--filter": filter = try value()
      case "--list": listPath = URL(fileURLWithPath: try value())
      case "--compare-tla": reference = URL(fileURLWithPath: try value())
      case "--tla": executable = URL(fileURLWithPath: try value())
      case "--limit": limit = try positive()
      case "--timeout": timeout = try positive()
      case "--jobs": jobs = try positive()
      case "--reuse-workers": reuseWorkers = true
      case "--reverse": reverse = true
      case "--shard":
        guard let shard = Shard(try value()) else { throw ReplayError("Invalid --shard") }
        self.shard = shard
      default:
        guard !arg.hasPrefix("-") else { throw ReplayError("Unknown option: \(arg)") }
        roots.append(URL(fileURLWithPath: arg))
      }
    }
    if roots.isEmpty {
      roots = [URL(fileURLWithPath: "packages/conformance/test/tlc")]
    }
    for checker in [executable, reference].compactMap({ $0 })
    where !FileManager.default.isExecutableFile(atPath: checker.path) {
      throw ReplayError("Checker not executable: \(checker.path)")
    }
  }

  func files(at root: URL) throws -> [URL] {
    let info = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    if info.isSymbolicLink == true { return [] }
    if info.isDirectory == true {
      return try FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil,
        options: .skipsHiddenFiles
      ).sorted { $0.path < $1.path }.flatMap(files)
    }
    return root.pathExtension == "tla" && (filter.isEmpty || root.path.contains(filter))
      ? [root] : []
  }
}

func replayTranscript(
  _ replay: Replay, file: URL, executable: URL, timeout: Int, worker: CheckerWorker?
) throws -> String? {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: directory) }
  for name in replay.includes {
    guard !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else {
      throw ReplayError("Invalid include path: \(name)")
    }
    let target = directory.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(
      at: file.deletingLastPathComponent().appendingPathComponent(name), to: target)
  }
  let config = file.deletingPathExtension().lastPathComponent + ".cfg"
  try replay.source.write(
    to: directory.appendingPathComponent(file.lastPathComponent), atomically: true, encoding: .utf8)
  try replay.config.write(
    to: directory.appendingPathComponent(config), atomically: true, encoding: .utf8)
  let metadataDirectory = directory.appendingPathComponent(".meta")
  try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
  let configArgs = replay.args.contains("-config") ? [] : ["-config", config]
  var arguments: [String] = replay.isExitOnly ? [] : ["-tool"]
  arguments += [
    "-workers", "1", "-fp", "0", "-seed", "4", "-lncheck", "final", "-noGenerateSpecTE",
  ]
  arguments += ["-metadir", metadataDirectory.path]
  arguments += replay.args
  arguments += configArgs
  arguments.append(file.lastPathComponent)
  let result = try runProcess(
    executable: executable, arguments: arguments, directory: directory,
    timeout: timeout, worker: worker)
  if result.timedOut {
    throw ReplayError("Checker timed out after \(timeout)s")
  }
  if let signal = result.signal {
    throw ReplayError(
      "Checker killed by signal \(signal) (timeout \(timeout)s)")
  }
  guard result.exitCode == replay.exitCode else {
    throw ReplayError("Expected exit \(replay.exitCode), got \(result.exitCode)")
  }
  for (path, expected) in replay.files {
    let file = directory.appendingPathComponent(path)
    let actual: String?
    if !FileManager.default.fileExists(atPath: file.path) {
      actual = nil
    } else if path.hasSuffix(".bin") {
      actual = (try? Data(contentsOf: file)).map(decodeValueFile)
    } else {
      actual = normalizeFile(
        (try? String(contentsOf: file, encoding: .utf8)) ?? "", directory: directory)
    }
    if actual != expected {
      let left = (expected ?? "null").components(separatedBy: "\n")
      let right = (actual ?? "null").components(separatedBy: "\n")
      let index = zip(left, right).prefix(while: ==).count
      throw ReplayError(
        "File \(path) line \(index + 1)\n- \(index < left.count ? left[index] : "<end>")\n+ \(index < right.count ? right[index] : "<end>")"
      )
    }
  }
  guard replay.transcript != nil else { return nil }
  return try normalize(
    String(decoding: result.stdout, as: UTF8.self), directory: directory,
    model: replay.context == "model")
}

struct ReplayJob: @unchecked Sendable {
  let file: URL
  let replay: Replay?
  let label: String
  let parseError: String?
}

final class OutcomeStore: @unchecked Sendable {
  private let lock = NSLock()
  private var outcomes: [String]
  private var nextJob = 0
  private var next = 0
  private var passed = 0
  private var failed = 0

  init(count: Int) {
    outcomes = Array(repeating: "", count: count)
  }

  func takeJob() -> Int? {
    lock.lock()
    defer { lock.unlock() }
    guard nextJob < outcomes.count else { return nil }
    defer { nextJob += 1 }
    return nextJob
  }

  func record(_ outcome: String, at index: Int) {
    lock.lock()
    defer { lock.unlock() }
    outcomes[index] = outcome
    while next < outcomes.count, !outcomes[next].isEmpty {
      let line = outcomes[next]
      FileHandle.standardOutput.write(Data((line + "\n").utf8))
      if line.hasPrefix("PASS ") { passed += 1 } else { failed += 1 }
      next += 1
    }
  }

  func counts() -> (Int, Int) {
    lock.lock()
    defer { lock.unlock() }
    return (passed, failed)
  }
}

func getTranscriptDifference(_ expected: String, _ actual: String) -> String? {
  if expected.utf8.elementsEqual(actual.utf8) { return nil }
  let left = expected.components(separatedBy: "\n")
  let right = actual.components(separatedBy: "\n")
  let index = zip(left, right).prefix { $0.utf8.elementsEqual($1.utf8) }.count
  return
    "Transcript line \(index + 1)\n- \(index < left.count ? left[index] : "<end>")\n+ \(index < right.count ? right[index] : "<end>")"
}

func outcome(for job: ReplayJob, options: Options, worker: CheckerWorker?) -> String {
  guard let replay = job.replay else { return "FAIL \(job.label): \(job.parseError ?? "")" }
  do {
    let actual = try replayTranscript(
      replay, file: job.file, executable: options.executable, timeout: options.timeout,
      worker: worker)
    guard let expected = replay.transcript, let actual,
      let difference = getTranscriptDifference(expected, actual)
    else { return "PASS \(job.label)" }
    guard let reference = options.reference, !replay.hasCorrection else {
      return "FAIL \(job.label): \(difference)"
    }
    do {
      let other = try replayTranscript(
        replay, file: job.file, executable: reference, timeout: options.timeout, worker: nil)
      let isShared = other.map { getTranscriptDifference($0, actual) == nil } ?? false
      return "\(isShared ? "SHARED" : "FAIL") \(job.label): \(difference)"
    } catch {
      return "FAIL \(job.label): \(difference)\nThe reference checker failed too: \(error)"
    }
  } catch {
    return "FAIL \(job.label): \(error)"
  }
}

do {
  let options = try Options()
  var allFiles = try options.roots.flatMap(options.files).sorted { $0.path < $1.path }
  if let listPath = options.listPath {
    let entries = try String(contentsOf: listPath, encoding: .utf8)
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    let byName = Dictionary(grouping: entries, by: { URL(fileURLWithPath: $0).lastPathComponent })
    allFiles = allFiles.filter { file in
      byName[file.lastPathComponent]?.contains(where: {
        file.path == $0 || file.path.hasSuffix("/" + $0)
      }) == true
    }
  }
  let tlapmFiles = allFiles.filter { $0.path.contains("/tlapm/") }
  let tlcFiles = allFiles.filter { !$0.path.contains("/tlapm/") }
  var tlapmPassed = 0
  var tlapmFailed = 0
  if !tlapmFiles.isEmpty {
    let summary = try runTlapmSuite(
      files: tlapmFiles, compiler: options.executable,
      timeout: options.timeout, jobs: options.jobs)
    tlapmPassed = summary.passed
    tlapmFailed = summary.failed
    if tlcFiles.isEmpty { exit(tlapmFailed == 0 ? 0 : 1) }
  }
  var jobs: [ReplayJob] = []
  for file in tlcFiles {
    do {
      for replay in try replays(in: file) {
        jobs.append(
          ReplayJob(
            file: file, replay: replay, label: "\(file.path) [\(replay.context)]",
            parseError: nil))
      }
    } catch {
      jobs.append(ReplayJob(file: file, replay: nil, label: file.path, parseError: "\(error)"))
    }
  }
  if let shard = options.shard {
    jobs = jobs.enumerated().filter { shard.includes($0.offset) }.map(\.element)
  }
  if jobs.count > options.limit {
    jobs.removeLast(jobs.count - options.limit)
  }
  guard !jobs.isEmpty else { throw ReplayError("No recorded TLC tests selected") }
  if options.reverse { jobs.reverse() }
  let outcomes = OutcomeStore(count: jobs.count)
  let selected = jobs
  DispatchQueue.concurrentPerform(iterations: min(options.jobs, selected.count)) { _ in
    let worker = options.reuseWorkers ? CheckerWorker() : nil
    while let index = outcomes.takeJob() {
      let result = outcome(for: selected[index], options: options, worker: worker)
      outcomes.record(result, at: index)
    }
  }
  let (passed, failed) = outcomes.counts()
  let totalPassed = passed + tlapmPassed
  let totalFailed = failed + tlapmFailed
  print("\(totalPassed) passed, \(totalFailed) failed")
  exit(totalFailed == 0 ? 0 : 1)
} catch {
  FileHandle.standardError.write(Data("\(error)\n\(usage)\n".utf8))
  exit(2)
}
