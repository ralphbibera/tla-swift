var xs = [1, 2, 3]
func step() {
  xs.removeAll { value in
    if value == 2 { fatalError("predicate traps") }
    return value == 1
  }
}
/// @always
func ok() -> Bool { return true }
