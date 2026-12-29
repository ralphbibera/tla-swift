import Foundation

/// Compiles a pattern that is written in the source, so one that fails is a mistake in the source.
func createPattern(_ source: String) -> NSRegularExpression {
  do { return try NSRegularExpression(pattern: source) } catch {
    preconditionFailure("\(source) is no pattern: \(error)")
  }
}
