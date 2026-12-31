var d = ["a": 1, "b": 2]
func step() {
  d = d.filter { $0.value > 1 && $0.key != "a" }
}
/// @always
func ok() -> Bool { d != ["b": 2] }
