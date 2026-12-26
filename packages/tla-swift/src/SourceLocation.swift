public struct Location: Hashable, Sendable, CustomStringConvertible {
  public var module: String
  public var beginLine: Int
  public var beginColumn: Int
  public var endLine: Int
  public var endColumn: Int

  static let unknown = Location(
    module: "", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0)

  func union(_ other: Location) -> Location {
    Location(
      module: module, beginLine: beginLine, beginColumn: beginColumn, endLine: other.endLine,
      endColumn: other.endColumn)
  }

  public var description: String {
    if beginLine == 0 && beginColumn == 0 && endLine == 0 && endColumn == 0 {
      return module.isEmpty ? "Unknown location" : "In module \(module)"
    }
    return "line \(beginLine), col \(beginColumn) to line \(endLine), col \(endColumn) of module \(module)"
  }

  var stackDescription: String {
    "Line \(beginLine), column \(beginColumn) to line \(endLine), column \(endColumn) in \(module)"
  }
}
