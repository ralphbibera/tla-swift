/// A diagnostic produced while compiling a Swift source contract.
public struct SwiftSourceError: Error, Equatable, CustomStringConvertible {
  public let message: String
  public let line: Int
  public let column: Int

  public init(_ message: String, line: Int, column: Int) {
    self.message = message
    self.line = line
    self.column = column
  }

  public var description: String { "\(line):\(column): \(message)" }
}
