struct Checkout {
  enum Step { case editing, paying, paid }

  private(set) var step = Step.editing
  private(set) var charges = 0
  private(set) var error: String?

  mutating func pay() {
    guard step != .paying else { return }
    step = .paying
    error = nil
  }

  mutating func finish() {
    guard step == .paying else { return }
    charges += 1
    step = .paid
  }

  mutating func fail(_ message: String) {
    guard step == .paying else { return }
    error = message
    step = .editing
  }
}
