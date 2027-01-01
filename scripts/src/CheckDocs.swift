import Foundation

struct DocBlock {
  let start: Int
  let end: Int
  let language: String
  let lines: [String]

  var body: String { lines.joined(separator: "\n") }
  var firstLine: String { lines.first ?? "" }
}

struct DocPage {
  let name: String
  let lines: [String]
  let blocks: [DocBlock]

  init(name: String, text: String) throws {
    let fence = try Pattern(#"^```(\S*)\s*$"#)
    let lines = scripts.lines(of: text)
    var blocks: [DocBlock] = []
    var index = 0
    while index < lines.count {
      guard let match = fence.firstMatch(in: lines[index]) else {
        index += 1
        continue
      }
      let end = lines[(index + 1)...].firstIndex { $0.hasPrefix("```") } ?? lines.count
      blocks.append(
        DocBlock(
          start: index, end: end, language: match[1] ?? "", lines: Array(lines[(index + 1)..<end])))
      index = end + 1
    }
    self.name = name
    self.lines = lines
    self.blocks = blocks
  }

  func prose(before index: Int) -> String {
    let start = index > 0 ? blocks[index - 1].end + 1 : 0
    return lines[start..<blocks[index].start].joined(separator: "\n")
  }

  func prose(after index: Int) -> String {
    let start = min(blocks[index].end + 1, lines.count)
    let end = index + 1 < blocks.count ? blocks[index + 1].start : lines.count
    return lines[start..<end].joined(separator: "\n")
  }
}

// Names of examples whose page does not say how the file is called.
private let namedExamples: [(page: String, prefix: String, file: String)] = [
  ("quickstart.md", "var count: Int = 0\n\nfunc increment() {\n  if count >= 2", "Counter.swift"),
  ("coding-agents.md", "var count: Int = 0\n\nfunc increment() {\n  count += 1", "counter.swift"),
  ("how-it-works.md", "var count: Int = 0\n\nfunc increment() {\n  count += 1", "Counter.swift"),
  ("state-and-actions.md", "typealias Count = Int", "Members.swift"),
  ("state-and-actions.md", "var count: Int = 0\n\nfunc sum()", "Loops.swift"),
  ("state-and-actions.md", "var count: Int = 0\nfunc start()", "Deadlock2.swift"),
  ("types-and-bounds.md", "var xs: [Bool] = [true]", "collections.swift"),
  ("types-and-bounds.md", "var count: Int = 0\nfunc good()", "Skip.swift"),
  ("limits.md", "enum Item {", "Queue.swift"),
  ("limits.md", "func increment() {\n  if count >= 3 { return }", "Guarded.swift"),
]

private let snippetPrefixes = [
  "import TLA", "dependencies: [", "let result = try await TLA.prove",
  "let module = try TLA.parseModule",
  "// Deviation",
]

func normalizedOutput(_ text: String) throws -> [String] {
  let rules: [(Pattern, String)] = [
    (try Pattern(#"\(?\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\)?"#), "<time>"),
    (try Pattern(#"\(<time>\)"#), "<time>"),
    (try Pattern(#"Finished in \d+s at"#), "Finished in 00s at"),
    (
      try Pattern(#"Finished checking temporal properties in \d+(?:ms|s) at"#),
      "Finished checking temporal properties in 0ms at"
    ),
    // The lines of a module made from compiled Swift depend on the version of the compiler.
    (
      try Pattern(#"line \d+, col \d+ to line \d+, col \d+ of module Program>"#),
      "<place> of module Program>"
    ),
    (try Pattern(#"Parsing file /.*/([\w.+-]+\.(?:swift|tla|cfg))"#), "Parsing file /$1"),
    (try Pattern(#"File ".*/([\w.+-]+\.tla)""#), #"File "/path/to/$1""#),
  ]
  return lines(of: text).map { line in
    trimmingTrailingWhitespace(
      rules.reduce(line) { $1.0.replacingMatches(in: $0, with: $1.1) })
  }
}

// The expected lines that do not occur in the output, in order.
func missingLines(expected: String, actual: String) throws -> [String] {
  let output = try normalizedOutput(actual)
  var index = 0
  var missing: [String] = []
  for line in try normalizedOutput(expected) where !isBlank(line) {
    index = output[index...].firstIndex(of: line) ?? output.count
    if index == output.count { missing.append(line) } else { index += 1 }
  }
  return missing
}

func isConfigBlock(_ block: DocBlock) throws -> Bool {
  let keyword = try Pattern(
    #"^(INIT|NEXT|SPECIFICATION|INVARIANT|INVARIANTS|PROPERTY|CONSTANT|CONSTRAINTS|SYMMETRY|VIEW|ALIAS|CHECK_DEADLOCK)\b"#
  )
  return ["text", "properties", "cfg"].contains(block.language)
    && keyword.isFound(in: block.body.trimmingCharacters(in: .whitespacesAndNewlines))
    && !block.body.contains("---- MODULE")
}

func moduleName(in text: String) throws -> String? {
  try Pattern(#"----*\s*MODULE\s+(\w+)"#).firstMatch(in: text)?[1]
}

func configName(in prose: String) throws -> String? {
  try Pattern(#"`([\w./-]+\.cfg)`"#).firstMatch(in: prose)?[1]
}

func exitCodes(in prose: String, subject: String) throws -> Set<Int32> {
  let status = try Pattern(
    #"\b(?:exit(?:s|ed)?\s+(?:with\s+)?(?:status\s+)?|exit code is\s+|exit status is\s+|status is\s+)\d+"#
  )
  let general = try Pattern(
    #"\b(?:command|run|it|the exit code|the exit status)\b"#, ignoringCase: true)
  let number = try Pattern(#"\b(\d{1,3})\b"#)
  var codes: Set<Int32> = []
  for sentence in try Pattern(#"(?<=[.!?])\s+|\n"#).split(prose)
  where status.isFound(in: sentence)
    && (sentence.contains(subject) || general.isFound(in: sentence))
  {
    codes.formUnion(number.matches(in: sentence).compactMap { $0[1].flatMap(Int32.init) })
  }
  return codes
}

func exampleName(page: DocPage, index: Int, expected: String?) throws -> String? {
  let block = page.blocks[index]
  let body = block.body
  if let named = namedExamples.first(where: { $0.page == page.name && body.hasPrefix($0.prefix) }) {
    return named.file
  }
  if block.language == "tla", let module = try moduleName(in: body) { return module + ".tla" }
  if block.language == "swift",
    let name = try Pattern(#"^//\s*([\w./-]+\.swift)"#).firstMatch(in: body)?[1]
  {
    return name
  }
  let before = page.prose(before: index)
  let after = page.prose(after: index)
  var command = ""
  if index + 1 < page.blocks.count,
    ["sh", "shell", "bash"].contains(page.blocks[index + 1].language)
  {
    command = page.blocks[index + 1].body
  }
  let saved = try Pattern(
    #"(?:Save(?:\s+\w+){0,5}\s+as|Saved as|Create|Save the result as|Save it as)\s+`([\w./-]+\.swift)`"#,
    ignoringCase: true)
  let checked = try Pattern(#"\.build/debug/tla\s+(?:-\w+\s+)*([\w./-]+\.swift)"#)
  let candidates =
    [before, after, command].lazy.compactMap { saved.firstMatch(in: $0)?[1] }.first
    ?? [after, before, command].lazy.compactMap { checked.firstMatch(in: $0)?[1] }.first
  if let candidates { return candidates }
  return try Pattern(#"\bmodule ([A-Za-z0-9_]+)"#).firstMatch(in: expected ?? "")?[1]
    .map { $0 + ".swift" }
}

struct DocsReport {
  var errors: [String] = []
  var checked = 0
  var skipped = 0
}

struct DocsChecker {
  let root: URL
  let tla: URL
  let environment = ProcessInfo.processInfo.environment
  var timings: [(seconds: Double, command: String)] = []

  var docs: URL { root.appendingPathComponent("packages/website/docs") }

  mutating func run(_ command: String, in directory: URL, timeout: Double = 60) throws
    -> CommandResult
  {
    let result = try runCommand(["/bin/sh", "-c", command], in: directory, timeout: timeout)
    timings.append((result.seconds, command))
    return result
  }

  func skip(_ message: String, report: inout DocsReport) {
    report.skipped += 1
    if environment["LIST_SKIPPED"] != nil { print("SKIP \(message)") }
  }

  func sharedFiles() throws -> [String: String] {
    let name = "checking-tla.md"
    let page = try DocPage(name: name, text: try readText(docs.appendingPathComponent(name)))
    var shared: [String: String] = [:]
    for (index, block) in page.blocks.enumerated() {
      var file: String?
      if block.language == "tla" {
        file = try moduleName(in: block.body).map { $0 + ".tla" }
      } else if try isConfigBlock(block) {
        file = try configName(in: page.prose(before: index))
      }
      if let file, shared[file] == nil { shared[file] = block.body + "\n" }
    }
    for file in ["Halt.cfg", "Lamp.cfg"] where shared[file] == nil {
      shared[file] = "INIT Init\nNEXT Next\n"
    }
    return shared
  }

  mutating func checkUserDocs() throws -> DocsReport {
    var report = DocsReport()
    let files = FileManager.default
    let shared = try sharedFiles()
    let pages = try files.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }
    for file in pages {
      let page = try DocPage(name: file.lastPathComponent, text: try readText(file))
      if page.blocks.isEmpty { continue }
      let sandbox = files.temporaryDirectory.appendingPathComponent("tla-docs-\(UUID().uuidString)")
      try files.createDirectory(at: sandbox, withIntermediateDirectories: false)
      defer { try? files.removeItem(at: sandbox) }
      let examples = root.appendingPathComponent("examples")
      if isDirectory(examples) {
        try files.copyItem(at: examples, to: sandbox.appendingPathComponent("examples"))
      }
      for (name, content) in shared {
        try writeText(content, to: sandbox.appendingPathComponent(name))
      }
      try check(page, in: sandbox, report: &report)
    }
    print("check-docs: slowest examples:")
    for timing in timings.sorted(by: { $0.seconds > $1.seconds }).prefix(5) {
      print("  \(String(format: "%.1f", timing.seconds))s \(timing.command)")
    }
    return report
  }

  private mutating func check(_ page: DocPage, in sandbox: URL, report: inout DocsReport) throws {
    var claimed: Set<Int> = []
    for (index, block) in page.blocks.enumerated() {
      let isTextNext =
        index + 1 < page.blocks.count && page.blocks[index + 1].language == "text"
      let next = isTextNext && !claimed.contains(index + 1) ? page.blocks[index + 1] : nil
      if try isConfigBlock(block) {
        let name =
          try configName(in: page.prose(before: index)) ?? configName(in: page.prose(after: index))
        if let name { try writeText(block.body + "\n", to: sandbox.appendingPathComponent(name)) }
      } else if block.language == "jsonl" {
        let name = try Pattern(#"Save the trace as `([\w.-]+\.ndjson)`"#)
          .firstMatch(in: page.prose(before: index))?[1]
        if let name { try writeText(block.body + "\n", to: sandbox.appendingPathComponent(name)) }
      } else if block.language == "swift" || block.language == "tla" {
        if try checkExample(page, index: index, next: next, in: sandbox, report: &report) {
          claimed.insert(index + 1)
        }
      } else if ["sh", "shell", "bash"].contains(block.language) {
        if try checkCommands(page, index: index, next: next, in: sandbox, report: &report) {
          claimed.insert(index + 1)
        }
      }
    }
  }

  // Returns whether the next block was used as the expected output.
  private mutating func checkExample(
    _ page: DocPage, index: Int, next: DocBlock?, in sandbox: URL, report: inout DocsReport
  ) throws -> Bool {
    let block = page.blocks[index]
    let body = block.body
    if page.name == "api.md", body.hasPrefix("import Foundation") {
      guard let next else { return false }
      report.checked += 1
      let name = "\(page.name) block \(index)"
      if let error = try checkAPIExample(name, body: body, expected: next.body, in: sandbox) {
        report.errors.append(error)
      }
      return true
    }
    if snippetPrefixes.contains(where: body.hasPrefix) {
      skip("\(page.name): snippet \(block.firstLine.prefix(60))", report: &report)
      return false
    }
    let after = page.prose(after: index)
    let cue = try Pattern(
      "(run|running|prints|gives|reports|fails|passes|exit|output|finishes)", ignoringCase: true)
    var expected: DocBlock?
    if let next, try !isConfigBlock(next), cue.isFound(in: after) { expected = next }
    guard let name = try exampleName(page: page, index: index, expected: expected?.body) else {
      skip("\(page.name): unnamed \(block.firstLine.prefix(60))", report: &report)
      return false
    }
    if page.name == "how-it-works.md", block.language == "tla" {
      let result = try run("\(tla.path) Counter.swift -frame", in: sandbox)
      report.checked += 1
      let missing = try missingLines(expected: body, actual: result.allOutput)
      if !missing.isEmpty {
        report.errors.append("\(page.name): generated module missing lines: \(missing.prefix(4))")
      }
      return false
    }
    try writeText(body + "\n", to: sandbox.appendingPathComponent(name))
    guard let expected else { return false }
    let reported = try Pattern(#"^Error: ([A-Za-z0-9_.-]+\.swift):\d+:\d+"#)
    if let other = reported.firstMatch(in: expected.body)?[1], other != name {
      report.skipped += 1
      return false
    }
    var flags: [String] = []
    let command = try Pattern(#"(?:Running|Run|run)\s+`?\.build/debug/tla\s+([^`\n]*)"#)
    for match in command.matches(in: after) {
      for token in (match[1] ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
      where token.hasPrefix("-") && !flags.contains(token) {
        flags.append(token)
      }
    }
    if name == "DomainsFrame.swift", !flags.contains("-frame") { flags.append("-frame") }
    let result = try run(([tla.path] + flags + [name]).joined(separator: " "), in: sandbox)
    report.checked += 1
    compare(
      result, label: "\(page.name): \(name)",
      missing: try missingLines(expected: expected.body, actual: result.allOutput),
      codes: try exitCodes(in: after + "\n" + page.prose(after: index + 1), subject: name),
      report: &report)
    return true
  }

  private mutating func checkCommands(
    _ page: DocPage, index: Int, next: DocBlock?, in sandbox: URL, report: inout DocsReport
  ) throws -> Bool {
    let ignored = try Pattern(
      #"^(git clone|cd |swift |npm |npx skills |curl |export |/usr/bin/time|TLA_BIN=|node |#)"#)
    var expected = next
    for command in shellCommands(page.blocks[index].lines) {
      if command.isEmpty || ignored.isFound(in: command) { continue }
      let label = lines(of: command)[0]
      if ["<file>", "conformance ", "tla same <"].contains(where: command.contains) {
        skip("\(page.name): command \(label.prefix(60))", report: &report)
        continue
      }
      var runnable = command.replacingOccurrences(of: ".build/debug/tla", with: tla.path)
      if runnable.hasPrefix("tla ") { runnable = tla.path + runnable.dropFirst(3) }
      let result = try run(runnable, in: sandbox)
      var prose = page.prose(after: index) + "\n"
      var missing: [String] = []
      if let output = expected {
        missing = try missingLines(expected: output.body, actual: result.allOutput)
        prose += page.prose(after: index + 1)
        report.checked += 1
        expected = nil
      }
      report.checked += 1
      compare(
        result, label: "\(page.name): \(label)", missing: missing,
        codes: try exitCodes(in: prose, subject: command), report: &report)
    }
    return next != nil && expected == nil
  }

  private func compare(
    _ result: CommandResult, label: String, missing: [String], codes: Set<Int32>,
    report: inout DocsReport
  ) {
    if !missing.isEmpty {
      report.errors.append("\(label): missing output lines: \(missing.prefix(4))")
    }
    if !codes.isEmpty, !codes.contains(where: { $0 == result.exitCode }) {
      let status = result.exitCode.map(String.init) ?? "timeout"
      report.errors.append("\(label): expected exit status \(codes.sorted()), got \(status)")
    }
  }

  private mutating func checkAPIExample(
    _ name: String, body: String, expected: String, in sandbox: URL
  ) throws -> String? {
    let shown = try runCommand(["swift", "build", "--show-bin-path"], in: root)
    guard shown.exitCode == 0, let path = lines(of: shown.output).last else {
      return "\(name): swift build --show-bin-path failed\n\(shown.allOutput)"
    }
    let build = URL(fileURLWithPath: path)
    let flags = libraryFlags(build)
    guard !flags.isEmpty else {
      return "\(name): API example has no TLA library or object files to link under \(build.path)"
    }
    let source = sandbox.appendingPathComponent("api-example.swift")
    let binary = sandbox.appendingPathComponent("api-example")
    try writeText(body + "\n", to: source)
    let compiled = try runCommand(
      ["swiftc", source.path, "-o", binary.path] + flags, in: sandbox, timeout: 120)
    guard compiled.exitCode == 0 else {
      return "\(name): API example does not compile\n\(compiled.allOutput)"
    }
    let result = try run(binary.path, in: sandbox)
    let missing = try missingLines(expected: expected, actual: result.allOutput)
    if !missing.isEmpty { return "\(name): API example output differs: \(missing.prefix(3))" }
    return result.exitCode == 0
      ? nil : "\(name): API example exited with \(result.exitCode.map(String.init) ?? "timeout")"
  }

  // SwiftPM writes a library on macOS and only object files on Linux.
  private func libraryFlags(_ build: URL) -> [String] {
    let paths =
      FileManager.default.enumerator(at: build, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL } ?? []
    func parents(_ urls: [URL]) -> [String] {
      Set(urls.map { $0.deletingLastPathComponent().path }).sorted()
    }
    let libraries = paths.filter { $0.lastPathComponent.hasPrefix("libTLA.") && !isDirectory($0) }
    let link =
      libraries.isEmpty
      ? paths.filter {
        $0.pathExtension == "o"
          && $0.pathComponents.contains { $0 == "TLA.build" || $0 == "TLA-t.build" }
      }
      .map(\.path).sorted()
      : parents(libraries).flatMap { ["-L", $0] } + ["-lTLA"]
    if link.isEmpty { return [] }
    let modules = parents(paths.filter { $0.lastPathComponent == "TLA.swiftmodule" })
    return (modules.isEmpty ? [build.path] : modules).flatMap { ["-I", $0] } + link
  }

  mutating func checkReference() throws -> DocsReport {
    var report = DocsReport()
    let reference =
      environment["TLA_TS_DIR"].map { URL(fileURLWithPath: $0) }
      ?? root.deletingLastPathComponent().appendingPathComponent("ref/aiden")
    let docs = reference.appendingPathComponent("packages/website/docs")
    let cli = reference.appendingPathComponent("packages/tla-ts/src/cli.ts")
    guard isDirectory(docs), FileManager.default.fileExists(atPath: cli.path),
      try runCommand(["/bin/sh", "-c", "command -v bun"]).exitCode == 0
    else {
      print("check-docs: tla-ts docs, cli or bun not found; skipping TLA+ comparison")
      return report
    }
    let configs = [
      "checking-tla.md": [
        "Counter": "INIT Init\nNEXT Next\nCONSTANT Limit = 3\nINVARIANT Small\n",
        "Stop": "INIT Init\nNEXT Next\n",
      ],
      "how-it-works.md": ["Counter": "INIT Init\nNEXT Next\nINVARIANT small\n"],
      "proving.md": [:],
    ]
    for (name, modules) in configs.sorted(by: { $0.key < $1.key }) {
      let page = try DocPage(name: name, text: try readText(docs.appendingPathComponent(name)))
      for block in page.blocks {
        guard block.language == "tla", let module = try moduleName(in: block.body),
          let config = modules[module]
        else {
          report.skipped += 1
          continue
        }
        let sandbox = FileManager.default.temporaryDirectory
          .appendingPathComponent("tla-docs-ref-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        try writeText(block.body + "\n", to: sandbox.appendingPathComponent("\(module).tla"))
        try writeText(config, to: sandbox.appendingPathComponent("\(module).cfg"))
        let arguments = "-fp 0 -seed 0 \(module).tla"
        let ours = try run("\(tla.path) \(arguments)", in: sandbox)
        let theirs = try run("bun \(cli.path) \(arguments)", in: sandbox)
        report.checked += 1
        let label = "tla-ts \(name) \(module)"
        if ours.exitCode != theirs.exitCode {
          report.errors.append(
            "\(label): exit codes differ\n\(ours.allOutput)\n\(theirs.allOutput)")
          continue
        }
        let left = try comparableOutput(ours.allOutput)
        let right = try comparableOutput(theirs.allOutput)
        if left != right {
          report.errors.append(
            "\(label): outputs differ\n  tla-swift: \(left.prefix(6))\n  tla-ts: \(right.prefix(6))"
          )
        }
      }
    }
    return report
  }
}

func shellCommands(_ lines: [String]) -> [String] {
  var commands: [String] = []
  var current = ""
  for line in lines {
    current += line + "\n"
    if !trimmingTrailingWhitespace(line).hasSuffix("\\") {
      commands.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
      current = ""
    }
  }
  return commands
}

func comparableOutput(_ text: String) throws -> [String] {
  let banner = try Pattern(
    #"^(TLC2 Version|Running breadth-first|Parsing file|Semantic processing of module|Linting of module|Finished in|Progress\(|Trace exploration spec path|Starting SANY|SANY finished|@!@!@)"#
  )
  return try normalizedOutput(text).filter { !isBlank($0) && !banner.isFound(in: $0) }
}

/// The examples show what tla prints on a machine without TLAPS.
private func hideTemporalProver() {
  unsetenv("TLAPM_BACKENDS")
  let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
  let shown = folders.filter { !FileManager.default.fileExists(atPath: "\($0)/ls4") }
  setenv("PATH", shown.joined(separator: ":"), 1)
}

func checkDocs() throws -> Bool {
  hideTemporalProver()
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  let binary = ProcessInfo.processInfo.environment["TLA_BIN"] ?? ".build/debug/tla"
  let tla = URL(fileURLWithPath: binary)
  guard FileManager.default.isExecutableFile(atPath: tla.path) else {
    throw ScriptError(
      "check-docs: missing \(tla.path); run swift build in the repository root first")
  }
  var checker = DocsChecker(root: root, tla: tla)
  let user = try checker.checkUserDocs()
  let reference = try checker.checkReference()
  for error in user.errors + reference.errors { print("FAIL \(error)") }
  print(
    "check-docs: checked \(user.checked) blocks, skipped \(user.skipped); "
      + "tla-ts blocks checked \(reference.checked), skipped \(reference.skipped)")
  return user.errors.isEmpty && reference.errors.isEmpty
}
