import Foundation

let usage =
  "Usage: conformance [--tla PATH] [--filter TEXT] [--limit N] [--timeout SECONDS] [FILE|DIRECTORY ...]"

struct Options {
  var executable = URL(fileURLWithPath: ".build/debug/tla")
  var filter = ""
  var limit = Int.max
  var timeout = 30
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
      default:
        guard !arg.hasPrefix("-") else { throw ReplayError("Unknown option: \(arg)") }
        roots.append(URL(fileURLWithPath: arg))
      }
    }
    if roots.isEmpty { roots = [URL(fileURLWithPath: "packages/conformance/test/tlc")] }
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

func check(_ replay: Replay, file: URL, options: Options) throws {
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
  let process = Process()
  process.currentDirectoryURL = directory
  process.executableURL = options.executable
  let configArgs = replay.args.contains("-config") ? [] : ["-config", config]
  process.arguments = [file.lastPathComponent] + replay.args + configArgs + ["-tool"]
  let pipe = Pipe()
  process.standardOutput = pipe
  try process.run()
  let timeout = DispatchWorkItem {
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  }
  DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(options.timeout), execute: timeout)
  defer { timeout.cancel() }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationReason == .exit else {
    throw ReplayError(
      "Checker killed by signal \(process.terminationStatus) (timeout \(options.timeout)s)")
  }
  guard process.terminationStatus == replay.exitCode else {
    throw ReplayError("Expected exit \(replay.exitCode), got \(process.terminationStatus)")
  }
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

do {
  let options = try Options()
  var passed = 0
  var failed = 0
  files: for file in try options.roots.flatMap(options.files) {
    if passed + failed >= options.limit { break }
    do {
      for replay in try replays(in: file) {
        if passed + failed >= options.limit { break files }
        let label = "\(file.path) [\(replay.context)]"
        do {
          try check(replay, file: file, options: options)
          print("PASS \(label)")
          passed += 1
        } catch {
          print("FAIL \(label): \(error)")
          failed += 1
        }
      }
    } catch {
      print("FAIL \(file.path): \(error)")
      failed += 1
    }
  }
  guard passed + failed > 0 else { throw ReplayError("No recorded TLC tests selected") }
  print("\(passed) passed, \(failed) failed")
  exit(failed == 0 ? 0 : 1)
} catch {
  FileHandle.standardError.write(Data("\(error)\n\(usage)\n".utf8))
  exit(2)
}
