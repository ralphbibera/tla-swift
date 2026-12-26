import Foundation

/// Bundled CommunityModules sources and their Java operator overrides.
enum CommunityModules {
  static let names: Set<String> = [
    "Bitwise", "CSV", "FiniteSetsExt", "Folds", "Functions", "IOUtils", "SequencesExt",
    "UndirectedGraphs",
  ]

  static func read(_ name: String) -> String? {
    guard names.contains(name) else { return nil }
    return StandardModules.readResource(name)
  }

  static func addBuiltins(to module: Module) -> Bool {
    switch module.name {
    case "CSV":
      CSV.attach(to: module)
      return true
    default:
      return false
    }
  }
}
