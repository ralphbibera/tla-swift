import Foundation

let usage =
  "Usage: conformance [--tla PATH] [--filter TEXT] [--limit N] [--timeout SECONDS] [--jobs N] [--shard I/N] [FILE|DIRECTORY ...]"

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
  var filter = ""
  var limit = Int.max
  var timeout = 30
  var jobs = ProcessInfo.processInfo.activeProcessorCount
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
      case "--tla": executable = URL(fileURLWithPath: try value())
      case "--limit": limit = try positive()
      case "--timeout": timeout = try positive()
      case "--jobs": jobs = try positive()
      case "--shard":
        guard let shard = Shard(try value()) else { throw ReplayError("Invalid --shard") }
        self.shard = shard
      default:
        guard !arg.hasPrefix("-") else { throw ReplayError("Unknown option: \(arg)") }
        roots.append(URL(fileURLWithPath: arg))
      }
    }
    if roots.isEmpty {
      roots = ["packages/conformance/test/tlc", "packages/conformance/test/tlapm"]
        .map { URL(fileURLWithPath: $0) }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    guard FileManager.default.isExecutableFile(atPath: executable.path) else {
      throw ReplayError("Checker not executable: \(executable.path)")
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

func referencedSiblingModules(from file: URL, source: String) throws -> [String] {
  let directory = file.deletingLastPathComponent()
  let existing = Set(
    try FileManager.default.contentsOfDirectory(atPath: directory.path).filter {
      $0.hasSuffix(".tla")
    })
  let rootName = file.lastPathComponent
  var names: Set<String> = []
  var scanned: Set<String> = []
  var pending: [(String, String)] = [(rootName, source)]
  while !pending.isEmpty {
    let (name, text) = pending.removeFirst()
    guard scanned.insert(name).inserted else { continue }
    for word in text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }) {
      let candidate = String(word) + ".tla"
      guard candidate != rootName, existing.contains(candidate),
        names.insert(candidate).inserted
      else { continue }
      if let nested = try? String(
        contentsOf: directory.appendingPathComponent(candidate), encoding: .utf8)
      {
        pending.append((candidate, nested))
      }
    }
  }
  return names.sorted()
}

func check(_ replay: Replay, file: URL, options: Options) throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: directory) }
  var includes = Set(replay.includes)
  if !replay.features.contains("sany-semantic") {
    includes.formUnion(try referencedSiblingModules(from: file, source: replay.source))
  }
  for name in includes.sorted() {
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
    executable: options.executable, arguments: arguments, directory: directory,
    timeout: options.timeout)
  if result.timedOut {
    throw ReplayError("Checker timed out after \(options.timeout)s")
  }
  if let signal = result.signal {
    throw ReplayError(
      "Checker killed by signal \(signal) (timeout \(options.timeout)s)")
  }
  guard result.exitCode == replay.exitCode else {
    throw ReplayError("Expected exit \(replay.exitCode), got \(result.exitCode)")
  }
  let data = result.stdout
  if let expected = replay.transcript {
    let actual = try normalize(
      String(decoding: data, as: UTF8.self), directory: directory, model: replay.context == "model")
    if expected != actual {
      let left = expected.components(separatedBy: "\n")
      let right = actual.components(separatedBy: "\n")
      let index = zip(left, right).prefix(while: ==).count
      throw ReplayError(
        "Transcript line \(index + 1)\n- \(index < left.count ? left[index] : "<end>")\n+ \(index < right.count ? right[index] : "<end>")"
      )
    }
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
  private var next = 0
  private var passed = 0
  private var failed = 0

  init(count: Int) {
    outcomes = Array(repeating: "", count: count)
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

func outcome(for job: ReplayJob, options: Options) -> String {
  guard let replay = job.replay else { return "FAIL \(job.label): \(job.parseError ?? "")" }
  do {
    try check(replay, file: job.file, options: options)
    return "PASS \(job.label)"
  } catch {
    return "FAIL \(job.label): \(error)"
  }
}

do {
  let options = try Options()
  let allFiles = try options.roots.flatMap(options.files).sorted { $0.path < $1.path }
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
  let outcomes = OutcomeStore(count: jobs.count)
  if options.jobs == 1 {
    for (index, job) in jobs.enumerated() {
      outcomes.record(outcome(for: job, options: options), at: index)
    }
  } else {
    let queue = DispatchQueue(label: "conformance", attributes: .concurrent)
    let group = DispatchGroup()
    let semaphore = DispatchSemaphore(value: options.jobs)
    for (index, job) in jobs.enumerated() {
      semaphore.wait()
      group.enter()
      queue.async {
        let result = outcome(for: job, options: options)
        outcomes.record(result, at: index)
        semaphore.signal()
        group.leave()
      }
    }
    group.wait()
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
