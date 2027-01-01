// audit: refused
final class Till {
  fileprivate(set) var cash = 0
  init() {}
  func add() { if cash < 3 { cash += 1 } }
  fileprivate func lose() { cash = -1 }
}
let bad: Till = { let till = Till(); till.lose(); return till }()
/// @always
func isSolvent(_ till: Till) -> Bool { till.cash >= 0 }
