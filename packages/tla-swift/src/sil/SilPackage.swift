import Foundation

/// How to compile the module that a file belongs to.
struct SilBuild {
  let module: String
  let sources: [String]
  let flags: [String]
}

private struct PackageDescription: Decodable {
  struct Target: Decodable {
    let name: String
    let path: String
    let sources: [String]
  }
  let targets: [Target]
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
  while !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path) {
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
  let built = try runSwiftTool([
    "swift", "build", "--package-path", folder.path, "--scratch-path", cache.path, "--target",
    target.name,
  ])
  guard built.status == 0 else {
    throw SilError(
      description: "Swift can't build \(target.name):\n\(String(decoding: built.output, as: UTF8.self))\(built.errors)")
  }
  var modules: Set<String> = []
  var generated: [String] = []
  let search = FileManager.default.enumerator(at: cache, includingPropertiesForKeys: nil)
  while let item = search?.nextObject() as? URL {
    if item.pathExtension == "swiftmodule" {
      modules.insert(item.deletingLastPathComponent().path)
      search?.skipDescendants()
    }
    if item.lastPathComponent == "resource_bundle_accessor.swift",
      item.path.contains("/\(target.name)-t.build/") || item.path.contains("/\(target.name).build/")
    {
      generated.append(item.path)
    }
  }
  return SilBuild(
    module: target.name, sources: files(target) + generated.prefix(1),
    flags: ["-DSWIFT_PACKAGE", "-DDEBUG"] + modules.sorted().flatMap { ["-I", $0] })
}
