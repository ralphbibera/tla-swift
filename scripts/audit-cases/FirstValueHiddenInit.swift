// audit: refused
struct Account {
  private(set) var n = 0
  init() {}
  fileprivate init(raw: Int) { n = raw }
  mutating func add() { if n < 2 { n += 1 } }
}
let bad = Account(raw: -1)
/// @always
func ok(_ a: Account) -> Bool { a.n >= 0 }
