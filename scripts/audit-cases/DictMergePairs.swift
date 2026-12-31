var d = ["a": 1]
func step() {
  d.merge([("a", 5), ("b", 1), ("b", 2)]) { $0 * 10 + $1 }
}
/// @always
func ok() -> Bool { d != ["a": 15, "b": 12] }
