import Foundation

struct SilRefinement {
  let module: Module
  let source: String
  let config: ModelConfig

  init(_ path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard url.pathExtension == "tla", FileManager.default.fileExists(atPath: path) else {
      throw SilError(description: "@refines needs a readable .tla or .swift file: \(path)")
    }
    source = try String(contentsOf: url, encoding: .utf8)
    module = try parseModule(source)
    guard !module.variables.isEmpty, module.name != "Program", module.name != silLibraryModuleName
    else {
      throw SilError(
        description: "@refines needs an abstract module with state variables and a distinct name")
    }
    let cfg = url.deletingPathExtension().appendingPathExtension("cfg")
    config = try parseConfig(
      FileManager.default.fileExists(atPath: cfg.path)
        ? String(contentsOf: cfg, encoding: .utf8) : "")
    guard config.specification == nil || (config.`init` == nil && config.next == nil) else {
      throw SilError(description: "@refines cannot combine SPECIFICATION with INIT or NEXT")
    }
  }
}

/// A Swift file that `@refines` names, with the tags that bound its actions.
struct SilAbstractProgram {
  let file: String
  let source: String
  let tags: SilTags

  func declares(_ type: String) -> Bool {
    let name = type.split(separator: ".").last.map(String.init) ?? type
    return ["struct", "enum", "class", "actor"].contains { kind in
      source.components(separatedBy: "\(kind) \(name)").dropFirst().contains { rest in
        !(rest.first.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false)
      }
    }
  }
}

extension SilTags {
  /// The Swift files that the rules refine, by path, and the ones that those files refine.
  func readAbstractPrograms(checking files: [String]) throws -> [String: SilAbstractProgram] {
    var programs: [String: SilAbstractProgram] = [:]
    for rule in rules {
      guard case .refines(let path)? = properties[rule], path.hasSuffix(".swift") else { continue }
      let url = URL(fileURLWithPath: path)
      let file = url.lastPathComponent
      guard !files.contains(path) else {
        throw SilError(
          description: "@refines names \(file), which is already being checked in this run")
      }
      guard FileManager.default.fileExists(atPath: path) else {
        throw SilError(description: "@refines needs a readable .tla or .swift file: \(path)")
      }
      let source = try String(contentsOf: url, encoding: .utf8)
      var tags = SilTags()
      try tags.read(
        source, directory: url.deletingLastPathComponent(), file: url.lastPathComponent)
      try tags.checkAbstractTags(file)
      for name in tags.rules where properties[name] != nil {
        throw SilError(description: "the rule \(name) is also declared in \(file); rename one")
      }
      programs[path] = SilAbstractProgram(file: file, source: source, tags: tags)
      let nested = try tags.readAbstractPrograms(checking: files + [path])
      programs.merge(nested) { first, _ in first }
    }
    return programs
  }

  /// Tags that change which steps a program can take, or that only a search of it could check.
  private func checkAbstractTags(_ file: String) throws {
    var unsupported: String?
    if !fairness.isEmpty { unsupported = "@fair and @strongFair" }
    if !symmetric.isEmpty { unsupported = "@symmetric" }
    if properties.values.contains(.constraint) { unsupported = "@constraint" }
    if properties.values.contains(.view) { unsupported = "@view" }
    if let unsupported {
      throw SilError(
        description: "@refines \(file): \(unsupported) in an abstract program is not translated yet"
      )
    }
  }
}
