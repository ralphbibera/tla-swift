var xs = [(1, "b"), (0, "x"), (1, "a")]
func step() {
  xs.sort { $0.0 < $1.0 }
}
/// @always
func ok() -> Bool { xs.map { $0.1 } != ["x", "b", "a"] }
