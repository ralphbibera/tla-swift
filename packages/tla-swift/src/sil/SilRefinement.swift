import Foundation

struct SilRefinement {
  let module: Module
  let source: String
  let config: ModelConfig

  init(_ path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard url.pathExtension == "tla", FileManager.default.fileExists(atPath: path) else {
      throw SilError(description: "@refines needs a readable .tla file: \(path)")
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
