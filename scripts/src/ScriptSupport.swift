import Foundation

struct ScriptError: Error, CustomStringConvertible {
  let description: String

  init(_ description: String) {
    self.description = description
  }
}

struct ScriptOptions {
  private var values: [String: String] = [:]

  init(_ arguments: [String], allowed: Set<String>) throws {
    var iterator = arguments.makeIterator()
    while let name = iterator.next() {
      guard allowed.contains(name) else { throw ScriptError("Unknown option: \(name)") }
      guard let value = iterator.next() else { throw ScriptError("Missing value for \(name)") }
      values[name] = value
    }
  }

  subscript(name: String) -> String? { values[name] }

  func required(_ name: String) throws -> String {
    guard let value = values[name] else { throw ScriptError("Missing option: \(name)") }
    return value
  }

  func integer(_ name: String) throws -> Int? {
    guard let value = values[name] else { return nil }
    guard let number = Int(value), number >= 0 else {
      throw ScriptError("\(name) needs a number, not \(value)")
    }
    return number
  }

  func file(_ name: String) -> URL? { values[name].map { URL(fileURLWithPath: $0) } }
}

/// The checker that `swift build` makes in this repository.
let debugChecker = URL(fileURLWithPath: ".build/debug/tla")

struct Pattern {
  private let expression: NSRegularExpression

  init(_ pattern: String, ignoringCase: Bool = false) throws {
    expression = try NSRegularExpression(
      pattern: pattern, options: ignoringCase ? [.caseInsensitive] : [])
  }

  func matches(in text: String) -> [[String?]] {
    let whole = NSRange(text.startIndex..., in: text)
    return expression.matches(in: text, range: whole).map { match in
      (0..<match.numberOfRanges).map { group in
        Range(match.range(at: group), in: text).map { String(text[$0]) }
      }
    }
  }

  func firstMatch(in text: String) -> [String?]? {
    let whole = NSRange(text.startIndex..., in: text)
    guard let match = expression.firstMatch(in: text, range: whole) else { return nil }
    return (0..<match.numberOfRanges).map { group in
      Range(match.range(at: group), in: text).map { String(text[$0]) }
    }
  }

  func isFound(in text: String) -> Bool { firstMatch(in: text) != nil }

  func replacingMatches(in text: String, with template: String) -> String {
    expression.stringByReplacingMatches(
      in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
  }

  func split(_ text: String) -> [String] {
    var parts: [String] = []
    var start = text.startIndex
    for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      guard let range = Range(match.range, in: text) else { continue }
      parts.append(String(text[start..<range.lowerBound]))
      start = range.upperBound
    }
    parts.append(String(text[start...]))
    return parts
  }
}

struct CommandResult {
  let exitCode: Int32?
  let output: String
  let errorOutput: String
  let seconds: Double

  var allOutput: String { output + errorOutput }
}

// `exitCode` is nil when the command was stopped at the timeout.
func runCommand(
  _ arguments: [String], in directory: URL? = nil, input: String? = nil, timeout: Double? = nil
) throws -> CommandResult {
  let files = FileManager.default
  let scratch = files.temporaryDirectory.appendingPathComponent("scripts-\(UUID().uuidString)")
  try files.createDirectory(at: scratch, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: scratch) }
  let output = scratch.appendingPathComponent("output")
  let errorOutput = scratch.appendingPathComponent("error")
  let inputFile = scratch.appendingPathComponent("input")
  try Data().write(to: output)
  try Data().write(to: errorOutput)
  try Data((input ?? "").utf8).write(to: inputFile)

  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = arguments
  if let directory { process.currentDirectoryURL = directory }
  let inputHandle = try FileHandle(forReadingFrom: inputFile)
  defer { try? inputHandle.close() }
  let outputHandle = try FileHandle(forWritingTo: output)
  defer { try? outputHandle.close() }
  let errorHandle = try FileHandle(forWritingTo: errorOutput)
  defer { try? errorHandle.close() }
  process.standardInput = inputHandle
  process.standardOutput = outputHandle
  process.standardError = errorHandle
  let finished = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in finished.signal() }
  let start = Date()
  try process.run()
  var didTimeOut = false
  if let timeout, finished.wait(timeout: .now() + timeout) == .timedOut {
    didTimeOut = true
    kill(process.processIdentifier, SIGKILL)
  }
  process.waitUntilExit()
  return CommandResult(
    exitCode: didTimeOut ? nil : process.terminationStatus,
    output: String(decoding: try Data(contentsOf: output), as: UTF8.self),
    errorOutput: String(decoding: try Data(contentsOf: errorOutput), as: UTF8.self),
    seconds: Date().timeIntervalSince(start))
}

func readText(_ file: URL) throws -> String {
  String(decoding: try Data(contentsOf: file), as: UTF8.self)
}

func writeText(_ text: String, to file: URL) throws {
  try FileManager.default.createDirectory(
    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(text.utf8).write(to: file)
}

func isDirectory(_ url: URL) -> Bool {
  var isDirectory: ObjCBool = false
  return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
    && isDirectory.boolValue
}

func lines(of text: String) -> [String] {
  var lines = text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { line in
    String(decoding: line.last == 13 ? line.dropLast() : line, as: UTF8.self)
  }
  if lines.last == "" { lines.removeLast() }
  return lines
}

func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

func trimmingTrailingWhitespace(_ text: String) -> String {
  var end = text.endIndex
  while end > text.startIndex, text[text.index(before: end)].isWhitespace {
    end = text.index(before: end)
  }
  return String(text[..<end])
}

func splitCaseMode(_ text: String) -> (path: String, mode: String?) {
  guard text.hasSuffix("]"), let separator = text.range(of: " [", options: .backwards) else {
    return (text, nil)
  }
  return (String(text[..<separator.lowerBound]), String(text[separator.upperBound...].dropLast()))
}

/// Hands out the items of a list to several threads.
// The lock guards everything that changes.
private final class WorkQueue<Item: Sendable, Output: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private let items: [Item]
  private var position = 0
  private var results: [Output?]
  private var failure: Error?

  init(_ items: [Item]) {
    self.items = items
    results = [Output?](repeating: nil, count: items.count)
  }

  func next() -> (index: Int, item: Item)? {
    lock.lock()
    defer { lock.unlock() }
    guard failure == nil, position < items.count else { return nil }
    defer { position += 1 }
    return (position, items[position])
  }

  func store(_ result: Output, at index: Int) {
    lock.lock()
    defer { lock.unlock() }
    results[index] = result
  }

  func fail(_ error: Error) {
    lock.lock()
    defer { lock.unlock() }
    failure = failure ?? error
  }

  func finish() throws -> [Output] {
    lock.lock()
    defer { lock.unlock() }
    if let failure { throw failure }
    return results.compactMap { $0 }
  }
}

/// Runs the work on `jobs` threads and returns the results in the order of the items.
func runInParallel<Item: Sendable, Output: Sendable>(
  _ items: [Item], jobs: Int, _ work: @escaping @Sendable (Item) throws -> Output
) throws -> [Output] {
  let queue = WorkQueue<Item, Output>(items)
  let group = DispatchGroup()
  for _ in 0..<jobs {
    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      defer { group.leave() }
      while let (index, item) = queue.next() {
        do { queue.store(try work(item), at: index) } catch { return queue.fail(error) }
      }
    }
  }
  group.wait()
  return try queue.finish()
}
