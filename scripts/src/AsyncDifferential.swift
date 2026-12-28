import Foundation

enum AsyncMode: String {
  case await
  case asyncLet = "async-let"
  case task

  func makeProgram(id: Int) -> AsyncProgram {
    let seed = id * 104_729 + 31
    switch self {
    case .await: return makeAwaitProgram(id: id, seed: seed)
    case .asyncLet: return makeAsyncLetProgram(id: id, seed: seed)
    case .task: return makeTaskProgram(id: id, seed: seed)
    }
  }
}

/// Compares the end states of random actor programs in the checker with those of the interpreter.
func compareAsyncPrograms(checker: URL, mode: AsyncMode, count: Int, start: Int) throws -> Bool {
  var failures = 0
  var checked = 0
  var finalCount = 0
  for id in start..<(start + count) {
    let program = mode.makeProgram(id: id)
    let expected = finalStates(of: program).finals
    checked += 1
    if let difference = try findDifference(program, expected, checker) {
      failures += 1
      print("FAIL \(id) \(difference)")
      if failures == 5 { break }
    } else {
      finalCount += expected.count
    }
  }
  print(
    "SUMMARY mode=\(mode.rawValue) programs=\(checked) failures=\(failures) final_states=\(finalCount)"
  )
  return failures == 0
}

private func findDifference(_ program: AsyncProgram, _ expected: Set<[Int]>, _ checker: URL)
  throws -> String?
{
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-async-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  let source = directory.appendingPathComponent("program.swift")
  let dump = directory.appendingPathComponent("states")
  try writeText(program.sourceText, to: source)
  let run = try runCommand([checker.path, "-dump", dump.path, source.path], timeout: 120)
  guard let status = run.exitCode, status == 0 || status == 12 else {
    let status = run.exitCode.map { "exit code \($0)" } ?? "timeout"
    return "checker \(status): \(run.allOutput.suffix(800))"
  }
  let dumpFile = directory.appendingPathComponent("states.dump")
  guard files.fileExists(atPath: dumpFile.path) else { return "no state dump" }
  let actual = try readFinalStates(try readText(dumpFile))
  if actual == expected { return nil }
  let missing = expected.subtracting(actual).map(\.description).sorted()
  let invented = actual.subtracting(expected).map(\.description).sorted()
  return "missing \(missing), invented \(invented)"
}

/// The values of x and y in every dumped state in which no call is running.
private func readFinalStates(_ dump: String) throws -> Set<[Int]> {
  let variable = try Pattern(#"/\\ (\w+) = ((?:(?!\n/\\ )[\s\S])*)"#)
  let frameState = try Pattern(#"state\s*\|->\s*(\d+)"#)
  let field = try Pattern(#"(\w+)\s*\|->\s*(-?\d+)"#)
  var finals: Set<[Int]> = []
  for block in try Pattern(#"(?m)^State \d+:\n"#).split(dump).dropFirst() {
    var record: String?
    var isIdle = true
    for match in variable.matches(in: block) {
      guard let name = match[1], let value = match[2] else { continue }
      if name == "box" { record = value }
      if name.hasPrefix("asyncFrame_"), frameState.firstMatch(in: value)?[1] != "0" {
        isIdle = false
      }
    }
    guard isIdle, let record else { continue }
    var values: [String: Int] = [:]
    for match in field.matches(in: record) {
      if let name = match[1], let value = match[2] { values[name] = Int(value) }
    }
    if let x = values["x"], let y = values["y"] { finals.insert([x, y]) }
  }
  return finals
}
