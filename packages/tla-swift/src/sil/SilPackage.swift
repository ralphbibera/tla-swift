import Foundation

/// How to compile the module that a file belongs to.
struct SilBuild {
  let module: String
  let sources: [String]
  let flags: [String]
  /// The modules of the same package that this one uses, and where to keep their SIL.
  var dependencies: [SilBuild] = []
  var cache: URL?
}

private struct PackageDescription: Decodable {
  struct Target: Decodable {
    let name: String
    let c99name: String
    let path: String
    let sources: [String]
    let type: String
    let dependencies: [String]?

    enum CodingKeys: String, CodingKey {
      case name, c99name, path, sources, type
      case dependencies = "target_dependencies"
    }
  }
  let targets: [Target]
}

private struct PackageBuildDescription: Decodable {
  struct Command: Decodable {
    let moduleName: String
    let moduleAliases: [String: String]?
    let sources: [String]
    let importPath: String
    let otherArguments: [String]
  }
  let swiftCommands: [String: Command]
}

private let passThroughOptions: Set<String> = [
  "-Xcc", "-Xfrontend", "-Xllvm", "-Xlinker", "-Xclang-linker",
]

private let droppedOptions: Set<String> = [
  "-O", "-Onone", "-Osize", "-Ounchecked", "-emit-objc-header", "-enable-batch-mode", "-g",
  "-incremental", "-parse-as-library", "-parseable-output", "-serialize-diagnostics",
  "-warnings-as-errors",
]

private let droppedOptionsWithValue: Set<String> = [
  "-Werror", "-Wwarning", "-emit-module-interface-path", "-emit-objc-header-path",
  "-index-store-path", "-num-threads",
]

// `emitSil` chooses the outputs, optimization, threads and warnings itself.
private func selectModuleFlags(_ arguments: [String]) -> [String] {
  var flags: [String] = []
  var index = 0
  while index < arguments.count {
    let argument = arguments[index]
    if passThroughOptions.contains(argument) {
      flags += arguments[index...].prefix(2)
      index += 2
    } else if droppedOptionsWithValue.contains(argument) {
      index += 2
    } else {
      let isJobCount = argument.hasPrefix("-j") && Int(argument.dropFirst(2)) != nil
      if !isJobCount && !droppedOptions.contains(argument) { flags.append(argument) }
      index += 1
    }
  }
  return flags
}

private func readSwiftCommand(_ module: String, in file: URL) throws
  -> PackageBuildDescription.Command
{
  let commands: [String: PackageBuildDescription.Command]
  do {
    commands = try JSONDecoder().decode(
      PackageBuildDescription.self, from: try Data(contentsOf: file)
    ).swiftCommands
  } catch {
    throw SilError(description: "can't read SwiftPM's build description \(file.path): \(error)")
  }
  let names = commands.filter { $0.value.moduleName == module }.keys.sorted()
  // SwiftPM lists a module that a macro or plugin also uses twice, and ends the host build in "-tool".
  let name = names.first { !$0.hasSuffix("-tool.module") } ?? names.first
  guard let name, let command = commands[name] else {
    throw SilError(
      description: "SwiftPM's build description \(file.path) doesn't compile \(module)")
  }
  return command
}

func runSwiftTool(_ arguments: [String]) throws -> (status: Int32, output: Data, errors: String) {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("tla-tool-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do { try FileManager.default.removeItem(at: directory) } catch {
      logStderr("Could not remove \(directory.path): \(error)")
    }
  }
  let output = directory.appendingPathComponent("output")
  let errors = directory.appendingPathComponent("errors")
  for file in [output, errors] {
    FileManager.default.createFile(atPath: file.path, contents: nil)
  }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = arguments
  process.standardOutput = try FileHandle(forWritingTo: output)
  process.standardError = try FileHandle(forWritingTo: errors)
  try process.run()
  process.waitUntilExit()
  return (
    process.terminationStatus, try Data(contentsOf: output),
    try String(contentsOf: errors, encoding: .utf8)
  )
}

/// Finds the Swift package that holds a file and builds what its module depends on. Everything
/// built goes to the user's cache folder, not to the package.
func findPackageBuild(_ file: String) throws -> SilBuild? {
  let path = URL(fileURLWithPath: file).standardizedFileURL.path
  var folder = URL(fileURLWithPath: path).deletingLastPathComponent()
  while !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path)
  {
    if folder.path == "/" { return nil }
    folder.deleteLastPathComponent()
  }
  let name = "\(folder.lastPathComponent)-\(try getTemporaryName(folder.path))"
  let cache = try FileManager.default.url(
    for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
  ).appendingPathComponent("tla-swift/\(name)", isDirectory: true)
  let package = ["swift", "package", "--package-path", folder.path, "--scratch-path", cache.path]
  let described = try runSwiftTool(package + ["describe", "--type", "json"])
  guard described.status == 0 else {
    throw SilError(description: "Swift can't read the package \(folder.path):\n\(described.errors)")
  }
  let targets = try JSONDecoder().decode(PackageDescription.self, from: described.output).targets
  func files(_ target: PackageDescription.Target) -> [String] {
    target.sources.map {
      folder.appendingPathComponent(target.path).appendingPathComponent($0).standardizedFileURL.path
    }
  }
  guard let target = targets.first(where: { files($0).contains(path) }) else { return nil }
  // Swift 6.4's default build system keeps the compiler flags only in a private binary file.
  let help = String(decoding: try runSwiftTool(["swift", "build", "--help"]).output, as: UTF8.self)
  let native = help.contains("--build-system") ? ["--build-system", "native"] : []
  let built = try runSwiftTool(
    ["swift", "build"] + native + [
      "--package-path", folder.path, "--scratch-path", cache.path, "--target", target.name,
    ])
  guard built.status == 0 else {
    throw SilError(
      description:
        "Swift can't build \(target.name):\n\(String(decoding: built.output, as: UTF8.self))\(built.errors)"
    )
  }
  func resolve(_ source: String) -> String {
    URL(fileURLWithPath: source).resolvingSymlinksInPath().path
  }
  func build(_ target: PackageDescription.Target) throws -> SilBuild {
    let command = try readSwiftCommand(
      target.c99name, in: cache.appendingPathComponent("debug/description.json"))
    let sources = files(target)
    let own = Set(sources.map(resolve))
    let aliases = (command.moduleAliases ?? [:]).sorted { $0.key < $1.key }
    return SilBuild(
      module: command.moduleName,
      sources: sources + command.sources.filter { !own.contains(resolve($0)) },
      flags: aliases.flatMap { ["-module-alias", "\($0.key)=\($0.value)"] }
        + ["-I", command.importPath] + selectModuleFlags(command.otherArguments))
  }
  var used: [PackageDescription.Target] = []
  var pending = target.dependencies ?? []
  while let name = pending.popLast() {
    guard !used.contains(where: { $0.name == name }),
      let next = targets.first(where: { $0.name == name }), next.type == "library",
      next.sources.contains(where: { $0.hasSuffix(".swift") })
    else { continue }
    used.append(next)
    pending += next.dependencies ?? []
  }
  var result = try build(target)
  result.dependencies = try used.sorted { $0.name < $1.name }.map(build)
  result.cache = cache.appendingPathComponent("sil", isDirectory: true)
  return result
}
