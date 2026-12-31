var d = ["a": 1]
func step() {
  d["a", default: 5] += 1; d["b", default: 5] += 1
}
/// @always
func ok() -> Bool { d != ["a": 2, "b": 6] }
