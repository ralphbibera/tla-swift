// audit: refused
final class Till {
  fileprivate(set) var cash = 0
  init() {}
  func add() { if cash < 3 { cash += 1 } }
  fileprivate func lose() { cash = -1 }
}
final class Guard {
  let till: Till
  init(_ till: Till) { self.till = till }
  deinit {
    func undo() { till.lose() }
    defer { undo() }
  }
}
/// @always
func isSolvent(_ till: Till) -> Bool { till.cash >= 0 }
