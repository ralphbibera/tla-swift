import Foundation

let silCommandName = "sil"
let silDefaultCalls = 6

/// Whether a rule takes the state as a parameter instead of reading global variables.
func hasStateRule(_ paths: [String]) throws -> Bool {
  var isFound = false
  for path in paths where FileManager.default.fileExists(atPath: path) {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    if declaresGlobalVariable(source) { return false }
    if functionsTagged("always", in: source).contains(where: \.takesParameters) { isFound = true }
  }
  return isFound
}

private func declaresGlobalVariable(_ source: String) -> Bool {
  source.split(separator: "\n").contains { line in
    guard line.first?.isWhitespace == false else { return false }
    let words = line.split(separator: " ")
    return words.first {
      !["public", "internal", "private", "fileprivate", "package"].contains($0)
    } == "var"
  }
}

/// Reads Swift with the Swift compiler and writes the TLA+ module that describes it. A file in a
/// Swift package is compiled with the rest of its module.
func compileSil(_ paths: [String], calls: Int) throws -> SilModel {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("tla-sil-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do { try FileManager.default.removeItem(at: directory) } catch {
      logStderr("Could not remove \(directory.path): \(error)")
    }
  }
  var build = SilBuild(module: "Program", sources: paths, flags: [])
  for path in paths {
    guard let found = try findPackageBuild(path) else { continue }
    let own = Set(found.sources)
    build = SilBuild(
      module: found.module,
      sources: found.sources
        + paths.filter { !own.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) },
      flags: found.flags)
    (build.dependencies, build.cache) = (found.dependencies, found.cache)
    break
  }
  let texts = try paths.map { try String(contentsOfFile: $0, encoding: .utf8) }
  let rules = texts.flatMap { functionsTagged("always", in: $0).map(\.name) }
  let isPublicOnly = texts.contains { !functionsTagged("public", in: $0).isEmpty }
  do {
    return try makeSilModel(
      try emitSil(build, in: directory), rules: rules, isPublicOnly: isPublicOnly, calls: calls)
  } catch let missing as SilMissingInit {
    let caller = directory.appendingPathComponent("TlaSwiftInit.swift")
    try Data("func tlaSwiftInit() { _ = \(missing.type)() }\n".utf8).write(to: caller)
    let module: SilModule
    var extended = SilBuild(
      module: build.module, sources: build.sources + [caller.path], flags: build.flags)
    (extended.dependencies, extended.cache) = (build.dependencies, build.cache)
    do { module = try emitSil(extended, in: directory) } catch is SilError {
      throw SilError(description: "\(missing.type) has no init that takes no arguments")
    }
    do {
      return try makeSilModel(module, rules: rules, isPublicOnly: isPublicOnly, calls: calls)
    } catch is SilMissingInit {
      throw SilError(description: "found no init for \(missing.type)")
    }
  }
}

private func emitSil(_ build: SilBuild, in directory: URL) throws -> SilModule {
  // Without testing enabled, older compilers leave out what nothing in the module calls.
  var program = SilBuild(
    module: build.module, sources: build.sources, flags: build.flags + ["-enable-testing"])
  program.cache = build.cache
  var module = try parseSil(
    try compileModule(program, to: directory.appendingPathComponent("program.sil")))
  for dependency in build.dependencies {
    guard let cache = build.cache else { continue }
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let settings = try getTemporaryName(
      (dependency.flags + dependency.sources).joined(separator: "\n"))
    let kept = cache.appendingPathComponent("\(dependency.module)-\(settings).sil")
    func changed(_ path: String) throws -> Date {
      try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        ?? .distantFuture
    }
    let isCurrent =
      try FileManager.default.fileExists(atPath: kept.path)
      && dependency.sources.allSatisfy { try changed($0) < (try changed(kept.path)) }
    module.add(
      try parseSil(
        isCurrent
          ? try String(contentsOf: kept, encoding: .utf8) : try compileModule(dependency, to: kept))
    )
  }
  let modules = Set(
    module.imports + build.dependencies.map(\.module) + [build.module, "Swift", "__C"])
  let copies = Set(module.order + module.externalNames.keys).filter(isSilCopy).sorted()
  module.copies = try readCopies(copies, modules: modules)
  return module
}

/// Optimizer passes that copy generic functions for the types they are used with, and that load
/// the library functions they call. All others are turned off, so the code stays as written.
private let specializingPasses: Set<String> = [
  "performance-linker", "generic-specializer", "devirtualizer", "late-deadfuncelim",
  "allocbox-to-stack",
]

/// Compiler options for a program whose generic code is copied for each type.
private func specializingOptions(in directory: URL) throws -> [String] {
  // A pass is listed when it runs, and some run only on certain code.
  let probe = directory.appendingPathComponent("Probe.swift")
  let source = """
    final class Node { var next: Node?; var items = [1] }
    struct Bag<T: Hashable> { var all: Set<T> = []; mutating func add(_ one: T) { all.insert(one) } }
    var total = 0
    func use(_ node: Node, _ names: [String], _ pick: (String) throws -> Int) rethrows -> String {
      var bag = Bag<Int>()
      for name in names { bag.add(try pick(name)); node.items.append(name.count) }
      total += node.items.filter { $0 > 1 }.map { $0 * 2 }.reduce(0, +)
      return "\\(bag.all.count) \\(node.next == nil)"
    }
    """
  try Data(source.utf8).write(to: probe)
  func passes(_ mode: String) throws -> Set<String> {
    let listed = try runSwiftTool([
      "swiftc", "-emit-sil", "-wmo", "-parse-as-library", mode, "-Xllvm", "-sil-print-pass-name",
      "-o", directory.appendingPathComponent("probe.sil").path, probe.path,
    ])
    guard listed.status == 0 else {
      throw SilError(description: "the Swift compiler can't list its passes:\n\(listed.errors)")
    }
    let text = String(decoding: listed.output, as: UTF8.self) + listed.errors
    return Set(
      text.split(whereSeparator: { !($0.isLetter || $0.isNumber || "-()".contains($0)) })
        .filter { $0.hasPrefix("(") && $0.hasSuffix(")") }.map { String($0.dropFirst().dropLast()) }
    )
  }
  let extra = try passes("-O").subtracting(passes("-Onone")).subtracting(specializingPasses)
  return ["-O", "-assert-config", "Debug"]
    + extra.sorted().filter { !$0.hasPrefix("ownership") }
    .flatMap { ["-Xllvm", "-sil-disable-pass=\($0)"] }
}

private func compileModule(_ build: SilBuild, to output: URL) throws -> String {
  let compiled = try runSwiftTool(
    [
      "swiftc", "-emit-sil", "-wmo", "-parse-as-library", "-module-name", build.module,
      "-suppress-warnings", "-o", output.path,
    ] + specializingOptions(in: output.deletingLastPathComponent()) + build.flags + build.sources)
  guard compiled.status == 0 else {
    throw SilError(description: "the Swift compiler can't compile this:\n\(compiled.errors)")
  }
  return try String(contentsOf: output, encoding: .utf8)
}

/// Writes the model to a directory and returns the arguments that check it.
func prepareSilRun(_ args: [String]) throws -> [String] {
  var paths: [String] = []
  var options: [String] = []
  var calls = silDefaultCalls
  var index = 0
  var directory: String?
  while index < args.count {
    let argument = args[index]
    if argument == "-calls" || argument == "-out", index + 1 < args.count {
      index += 1
      if argument == "-out" { directory = args[index] }
      if argument == "-calls" {
        guard let count = Int(args[index]), count > 0 else {
          throw TlaError("-calls needs a number above 0")
        }
        calls = count
      }
    } else if argument.hasSuffix(".swift") {
      paths.append(argument)
    } else {
      options.append(argument)
    }
    index += 1
  }
  guard !paths.isEmpty else { throw TlaError("Usage: tla sil [-calls N] [-out DIR] FILE.swift...") }
  let model: SilModel
  do { model = try compileSil(paths, calls: calls) } catch let error as SilError {
    throw TlaError("tla-swift can't check this: \(error.description)")
  }
  let folder = URL(
    fileURLWithPath: directory
      ?? FileManager.default.temporaryDirectory.appendingPathComponent(
        "tla-sil-\(UUID().uuidString)"
      ).path)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let file = folder.appendingPathComponent("Program.tla")
  try Data(model.module.utf8).write(to: file)
  try Data(silLibraryModule.utf8).write(
    to: folder.appendingPathComponent("\(silLibraryModuleName).tla"))
  try Data(model.config.utf8).write(to: folder.appendingPathComponent("Program.cfg"))
  for note in model.notes { logStdout(note) }
  return options + [file.path]
}
