final class Purse {
  private(set) var coins = 1
  init() {}
  func empty(_ other: Purse) { if coins < 3 { let all = other.coins; coins += all; other.coins = 0 } }
}
/// @always
func ok(_ purse: Purse) -> Bool { purse.coins > 0 }
