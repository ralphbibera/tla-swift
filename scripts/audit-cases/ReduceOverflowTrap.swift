var xs = [Int.max, 1]
func step() {
  _ = xs.reduce(0, +)
}
/// @always
func ok() -> Bool { true }
