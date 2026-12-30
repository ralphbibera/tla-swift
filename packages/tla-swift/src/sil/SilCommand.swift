import Foundation

let silCommandName = "sil"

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
    break
  }
  let rules = try paths.flatMap {
    functionsTagged("always", in: try String(contentsOfFile: $0, encoding: .utf8))
  }
  do {
    return try makeSilModel(try emitSil(build, in: directory), rules: rules, calls: calls)
  } catch let missing as SilMissingInit {
    let caller = directory.appendingPathComponent("TlaSwiftInit.swift")
    try Data("func tlaSwiftInit() { _ = \(missing.type)() }\n".utf8).write(to: caller)
    let module: SilModule
    let extended = SilBuild(
      module: build.module, sources: build.sources + [caller.path], flags: build.flags)
    do { module = try emitSil(extended, in: directory) } catch is SilError {
      throw SilError(description: "\(missing.type) has no init that takes no arguments")
    }
    do { return try makeSilModel(module, rules: rules, calls: calls) } catch is SilMissingInit {
      throw SilError(description: "found no init for \(missing.type)")
    }
  }
}

private func emitSil(_ build: SilBuild, in directory: URL) throws -> SilModule {
  let output = directory.appendingPathComponent("program.sil")
  let compiled = try runSwiftTool(
    ["swiftc", "-emit-sil", "-Onone", "-wmo", "-parse-as-library", "-module-name", build.module,
      "-suppress-warnings", "-o", output.path] + build.flags + build.sources)
  guard compiled.status == 0 else {
    throw SilError(description: "the Swift compiler can't compile this:\n\(compiled.errors)")
  }
  return try parseSil(try String(contentsOf: output, encoding: .utf8))
}

/// Writes the model to a directory and returns the arguments that check it.
func prepareSilRun(_ args: [String]) throws -> [String] {
  var paths: [String] = []
  var options: [String] = []
  var calls = 6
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
      ?? FileManager.default.temporaryDirectory.appendingPathComponent("tla-sil-\(UUID().uuidString)").path)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let file = folder.appendingPathComponent("Program.tla")
  try Data(model.module.utf8).write(to: file)
  try Data(model.config.utf8).write(to: folder.appendingPathComponent("Program.cfg"))
  for note in model.notes { logStdout(note) }
  return options + [file.path]
}
