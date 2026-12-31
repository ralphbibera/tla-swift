var xs = [2, 1]
func step() {
  _ = xs.sorted { a, b in precondition(a > 5); return a < b }
}
/// @always
func ok() -> Bool { true }
