import Foundation

/// Bundled CommunityModules sources and their Java operator overrides.
enum CommunityModules {
  static let names: Set<String> = [
    "BagsExt", "Bitwise", "CBOR", "CSV", "Combinatorics", "DyadicRationals", "FiniteSetsExt",
    "Folds", "Functions", "GraphViz", "Graphs", "IOUtils", "Relation", "SequencesExt",
    "Statistics", "SVG", "UndirectedGraphs", "VectorClocks",
  ]

  static func read(_ name: String) -> String? {
    guard names.contains(name) else { return nil }
    return StandardModules.readResource(name)
  }

  static func addBuiltins(to module: Module) -> Bool {
    if CommunityOperators.addBuiltins(to: module) { return true }
    switch module.name {
    case "CBOR":
      Cbor.attach(to: module)
      return true
    case "CSV":
      CSV.attach(to: module)
      return true
    case "SVG":
      SVG.attach(to: module)
      return true
    case "Statistics":
      ChiSquare.attach(to: module)
      return true
    default:
      return false
    }
  }
}
