import Foundation

/// A program whose global variables get their first values from code that reads, changes or traps.
private struct LazyProgram: Sendable {
  let id: Int
  let source: String
  let functions: [String]
  let calls: [Int]
}

/// Records calls of `count` random programs that swiftc compiled, and lets the checker follow them.
/// It has to allow each recording, refuse it with another value, and find each crash.
func compareLazyGlobals(checker: [String], count: Int, start: Int, jobs: Int) throws -> Bool {
  let programs = (start..<start + count).map(makeProgram)
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-lazy-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  let batch = directory.appendingPathComponent("main.swift")
  let binary = directory.appendingPathComponent("batch")
  try writeText(makeRecorder(programs), to: batch)
  for program in programs {
    try writeText(
      program.source, to: directory.appendingPathComponent("Program\(program.id).swift"))
  }
  let sources = programs.map { directory.appendingPathComponent("Program\($0.id).swift").path }
  let compiled = try runCommand(
    ["swiftc", "-suppress-warnings", "-o", binary.path, batch.path] + sources, timeout: 300)
  guard compiled.exitCode == 0 else {
    throw ScriptError("swiftc did not compile the programs:\n\(compiled.errorOutput.suffix(1500))")
  }
  let results = try runInParallel(programs, jobs: jobs) { program in
    try compare(program, binary, checker, in: directory)
  }
  let problems = results.flatMap(\.problems)
  for problem in problems.prefix(5) { print(problem) }
  for problem in problems.dropFirst(5) { print(problem.prefix { $0 != "\n" }) }
  let crashes = results.filter(\.didCrash).count
  let late = results.filter(\.isLate).count
  print(
    "\(count) programs, \(late) with a value computed late, \(crashes) crashes, \(problems.count) differences"
  )
  return problems.isEmpty && late > 0
}

private func compare(
  _ program: LazyProgram, _ binary: URL, _ checker: [String], in directory: URL
) throws -> (problems: [String], didCrash: Bool, isLate: Bool) {
  let file = directory.appendingPathComponent("Program\(program.id).swift").path
  let native = try runCommand([binary.path, "\(program.id)"], timeout: 5)
  var steps = lines(of: native.output).filter { !$0.isEmpty }
  let didCrash = native.exitCode != 0
  var problems: [String] = []
  func follow(_ steps: [String], expecting status: Int32, _ what: String) throws {
    let trace = directory.appendingPathComponent("trace\(program.id).ndjson")
    try writeText(steps.joined(separator: "\n") + "\n", to: trace)
    let run = try runCommand(checker + [file, "--trace", trace.path], timeout: 60)
    guard run.exitCode != status else { return }
    problems.append(
      "DIFFERENCE \(program.id) \(what), exit \(run.exitCode ?? -1)\n\(program.source)\n\(steps.joined(separator: "\n"))\n\(run.allOutput.suffix(900))"
    )
  }
  try follow(steps, expecting: 0, "recorded calls")
  let check = try runCommand(checker + ["-noGenerateSpecTE", file], timeout: 90)
  if didCrash {
    let next = program.functions[program.calls[steps.count - 1]]
    try follow(steps + [#"{"action":"\#(next)"}"#], expecting: 15, "a call that crashed")
    if check.exitCode != 14 {
      problems.append(
        "DIFFERENCE \(program.id) missed crash, exit \(check.exitCode ?? -1)\n\(program.source)")
    }
  } else if let last = steps.last, steps.count > 1 {
    // 1000 in front of the digits, or of the sign.
    let name = #""b\#(program.id)":"#
    steps[steps.count - 1] = last.replacingOccurrences(of: name + "-", with: name)
      .replacingOccurrences(of: name, with: name + "1000")
    try follow(steps, expecting: 15, "another value")
  }
  return (problems, didCrash, check.output.contains("computed when a call first uses it"))
}

private func makeRecorder(_ programs: [LazyProgram]) -> String {
  var text = """
    import Foundation
    func show(_ line: String) { FileHandle.standardOutput.write(Data((line + "\\n").utf8)) }
    switch Int(CommandLine.arguments[1]) {

    """
  for program in programs {
    let id = program.id
    let state = #"{\"a\#(id)\":\(a\#(id)),\"b\#(id)\":\(b\#(id))}"#
    text += "case \(id):\n  show(\"\(state)\")\n"
    for call in program.calls {
      let name = program.functions[call]
      text += "  \(name)()\n"
      text += #"  show("{\"action\":\"\#(name)\",\"state\":\#(state)}")"# + "\n"
    }
  }
  return text + "default: break\n}\n"
}

/// Constants that hold an object of a generic class, of one inside of a generic type or of a
/// subclass, and the places in those objects.
private func makeHolders(_ id: Int) -> (text: String, places: [String]) {
  let text = """
    class Base\(id) { var n = 0 }
    final class Gen\(id)<T>: Base\(id) {}
    final class Ref\(id)<T> { var value: T; init(_ value: T) { self.value = value } }
    struct Outer\(id)<T> { final class Inner { var n = 0 } }
    struct Keep\(id) { let ref = Ref\(id)(0) }
    nonisolated(unsafe) private let gen\(id) = Gen\(id)<Int>()
    nonisolated(unsafe) private let ref\(id) = Ref\(id)(0)
    nonisolated(unsafe) private let inner\(id) = Outer\(id)<String>.Inner()
    nonisolated(unsafe) private let maybe\(id): Gen\(id)<Bool>? = Gen\(id)<Bool>()
    nonisolated(unsafe) private let list\(id) = [Ref\(id)(0)]
    nonisolated(unsafe) private let keep\(id) = Keep\(id)()

    """
  let places = [
    "gen\(id).n", "ref\(id).value", "inner\(id).n", "maybe\(id)!.n", "list\(id)[0].value",
    "keep\(id).ref.value",
  ]
  return (text, places)
}

/// A value that two or three variables or objects decide together.
private func relate(_ id: Int, _ random: inout SeededRandom) -> String {
  var names = ["a\(id)", "b\(id)", "c\(id)"]
  let first = names.remove(at: random.integer(in: 0...2))
  let second = names.remove(at: random.integer(in: 0...1))
  let (x, y, z) = (first, second, names[0])
  return random.choice([
    "\(x) == \(y) ? 1 : 0", "\(x) != \(y) ? 1 : 0", "Set([\(x), \(y), \(z)]).count",
    "[\(x): 1][\(y)] ?? 0", "[\(x), \(z)].contains(\(y)) ? 1 : 0", "\(x) ^ \(y)",
    "(\(x), \(y)) == (\(y), \(z)) ? 1 : 0", "max(\(x), \(y)) - min(\(x), \(y))",
    "\(x) < \(y) ? 1 : 0",
    "left\(id) === right\(id) ? 1 : 0", "left\(id).n == right\(id).n ? 1 : 0",
    "left\(id).n == \(x) ? 1 : 0",
  ])
}

private func makeProgram(id: Int) -> LazyProgram {
  var random = SeededRandom(seed: id * 7919 + 13)
  let (a, b) = ("a\(id)", "b\(id)")
  var text = """
    nonisolated(unsafe) private(set) var \(a) = \(random.integer(in: 0...1))
    nonisolated(unsafe) private(set) var \(b) = 0
    nonisolated(unsafe) private var c\(id) = \(random.integer(in: 0...1))
    private func next\(id)() -> Int { \(a) += 1; return \(a) }
    struct Pair\(id) { var x: Int; var y: Int }
    final class Box\(id) { var n: Int; init(_ n: Int) { self.n = n } }
    nonisolated(unsafe) private var left\(id) = Box\(id)(0)
    nonisolated(unsafe) private var right\(id) = Box\(id)(0)

    """
  // Constants whose objects change, of classes that the compiler names with their arguments.
  let holders = makeHolders(id)
  text += holders.text
  let places = [random.choice(holders.places), random.choice(holders.places)]
  let count = random.integer(in: 2...4)
  // Each can use the others, so some need each other.
  var uses: [String] = []
  var kinds: [(name: String, type: String, value: (inout SeededRandom) -> String)] = []
  func number(_ random: inout SeededRandom, in name: String) -> String {
    // A value that reads itself reads memory that nothing has set.
    random.choice([a, a, b, "3", "(\(a) + \(b))"] + uses.filter { !$0.contains(name) })
  }
  for index in 0..<count {
    let name = "late\(id)_\(index)"
    switch random.choice([
      "number", "next", "divide", "list", "pair", "optional", "box", "relate", "relate", "itself",
      "object", "object",
    ])
    {
    case "next":
      kinds.append((name, "Int", { _ in "next\(id)()" }))
      uses.append(name)
    case "divide":
      kinds.append((name, "Int", { random in "6 / \(number(&random, in: name))" }))
      uses.append(name)
    case "list":
      kinds.append(
        (name, "[Int]", { "[\(number(&$0, in: name)), \(number(&$0, in: name))].map { $0 * 2 }" }))
      uses.append("\(name)[1]")
    case "pair":
      kinds.append((name, "Pair\(id)", { "Pair\(id)(x: \(number(&$0, in: name)), y: 2)" }))
      uses.append("\(name).x")
    case "optional":
      kinds.append((name, "Int?", { "\(a) > 1 ? \(number(&$0, in: name)) : nil" }))
      uses.append("(\(name) ?? 4)")
    case "box":
      kinds.append((name, "Box\(id)", { "Box\(id)(\(number(&$0, in: name)))" }))
      uses.append("\(name).n")
    case "relate":
      kinds.append((name, "Int", { relate(id, &$0) }))
      uses.append(name)
    case "object":
      let place = random.choice(places)
      let form = random.choice(["\(place)", "\(place) * 2 + 1", "6 / (\(place) + 1)"])
      kinds.append((name, "Int", { _ in form }))
      uses.append(name)
    case "itself":
      // Only some of them get to the call.
      text += "private func peek\(name)() -> Int { \(name) }\n"
      kinds.append(
        (
          name, "Int",
          { random in
            "\(random.choice(["true", "\(a) < 2", "false"])) ? peek\(name)() + 1 : \(b)"
          }
        ))
      uses.append(name)
    default:
      kinds.append((name, "Int", { "\(number(&$0, in: name)) * 2 + 1" }))
      uses.append(name)
    }
  }
  var assigned: [String] = []
  for (name, type, value) in kinds {
    let isVariable = type == "Int" && random.fraction() < 0.3
    if isVariable { assigned.append(name) }
    let isStatic = random.fraction() < 0.3 && !isVariable
    let declared = "\(isVariable ? "var" : "let") \(name): \(type) = \(value(&random))"
    if isStatic {
      text += "private enum Hold\(name) { nonisolated(unsafe) static \(declared) }\n"
      text +=
        "private var \(name): \(type) { Hold\(name).\(name) }\n"
    } else {
      text += "nonisolated(unsafe) private \(declared)\n"
    }
  }
  var bodies = [
    "if \(a) < 4 { \(a) += 1 }", "c\(id) = \(random.choice([a, b, "1 - c\(id)"]))",
    random.choice(["left\(id) = right\(id)", "left\(id).n = \(a)", "right\(id) = Box\(id)(\(b))"]),
  ]
  for place in Set(places).sorted() { bodies.append("\(place) = \(a)") }
  for _ in 0..<random.integer(in: 2...4) {
    let use = random.choice(uses)
    bodies.append(
      random.choice([
        "\(b) = \(use) % 50", "if \(a) > 1 { \(b) = \(use) % 50 }",
        "if \(b) < 20 { \(b) += \(use) % 9 }", "\(b) = (\(use) - \(random.choice(uses))) % 50",
      ]))
  }
  if let name = assigned.first { bodies.append("\(name) = 8") }
  if let box = kinds.first(where: { $0.type.hasPrefix("Box") })?.name {
    bodies.append("if \(box).n < 9 { \(box).n += 1 }")
  }
  let names = bodies.indices.map { "step\(id)_\($0)" }
  for (name, body) in zip(names, bodies) { text += "func \(name)() { \(body) }\n" }
  text += "/// @always\nfunc small\(id)() -> Bool { \(a) < 100 }\n"
  let calls = (0..<random.integer(in: 5...9)).map { _ in random.integer(in: 0...bodies.count - 1) }
  return LazyProgram(id: id, source: text, functions: names, calls: calls)
}
