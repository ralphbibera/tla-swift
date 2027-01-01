struct Tank {
  nonisolated(unsafe) static var made = 0
  static let size: Int = made + 1
  private(set) var fill = 0
  init() {}
  mutating func add() {
    if fill < 3 {
      fill += Tank.size
      Tank.made = 1
    }
  }
}
/// @always
func ok(_ t: Tank) -> Bool { t.fill < 4 }
