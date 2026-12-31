final class Account { private(set) var balance = 1; init() {}; func set(_ n: Int) { balance = n } }
var error = 0
func move(_ from: Account, _ to: Account) {
  let (x, y) = (from.balance, to.balance)
  guard from !== to, x > -2, y < 3 else { return }
  from.set(x - 1)
  to.set(y + 1)
  error = from.balance + to.balance - x - y
}
/// @always
func ok() -> Bool { error == 0 }
