import Foundation

/// The base class of errors the public API throws.
public class TlaError: Error, LocalizedError, CustomStringConvertible, @unchecked Sendable {
  public let message: String
  /// Where the error occurred, when the source has a location.
  public let location: Location?

  public init(_ message: String, location: Location? = nil) {
    self.message = message
    self.location = location
  }

  public var description: String { message }
  public var errorDescription: String? { message }
}

/// A syntax error in a TLA+ module or configuration.
public final class TlaSyntaxError: TlaError, @unchecked Sendable {
  public override init(_ message: String, location: Location? = nil) {
    super.init(message, location: location)
  }
}

/// An error in a TLC configuration.
public final class TlaConfigError: TlaError, @unchecked Sendable {
  public override init(_ message: String, location: Location? = nil) {
    super.init(message, location: location)
  }
}

/// An evaluation failed while the checker evaluated the specification.
public final class TlaEvaluationError: TlaError, @unchecked Sendable {
  public override init(_ message: String, location: Location? = nil) {
    super.init(message, location: location)
  }
}
