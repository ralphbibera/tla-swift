enum K { static let begin: Int = Counter.total }
actor Counter {
  nonisolated(unsafe) static var total = 0
  private(set) var seen = 0
  init() {}
  func up() { if Counter.total < 2 { Counter.total += 1 } }
  func look() async {
    await Task.yield()
    seen = K.begin
  }
  /// @always
  func ok() -> Bool { seen == 0 }
}
