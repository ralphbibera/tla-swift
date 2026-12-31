var d = ["a": 1, "b": 2]
func step() {
  d.merge(["b": 10, "c": 3]) { $0 - $1 }
}
/// @always
func ok() -> Bool { d != ["a": 1, "b": -8, "c": 3] }
