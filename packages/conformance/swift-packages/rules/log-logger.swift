extension Logger {
  public init(checkedLabel: String) {
    self.init(label: checkedLabel) { _ in SwiftLogNoOpLogHandler() }
  }
}

/// @always @public @skipsCrashes
func labelIsFixed(_ before: Logger, _ after: Logger) -> Bool { before.label == after.label }
