// audit: refused
struct Token: ~Copyable { let n: Int; deinit { precondition(n == 0) } }
struct Shelf {
  private(set) var n = 0
  init() {}
  mutating func add() { let token = Token(n: 1); n = token.n - 1 }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 3 }
