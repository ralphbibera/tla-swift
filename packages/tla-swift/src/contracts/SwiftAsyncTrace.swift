import Foundation

/// Human-readable labels and visible frame metadata for a Swift async model trace.
struct SwiftAsyncTrace {
  struct Frame {
    let variable: String
    let displayName: String
    let callNumber: Int
    let locals: [(field: String, name: String, defaultPrinted: String)]
  }

  let frames: [Frame]
  let actionLabels: [String: String]
  var hiddenVariables: Set<String> = []

  var frameVariables: Set<String> {
    Set(frames.map(\.variable))
  }
}
