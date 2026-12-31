var n = 0
func step() {
  let d = ["a": 1, "b": 2, "c": 4]; n = d.values.reduce(0, +) * 10 + d.reduce(0) { $0 + $1.value }
}
/// @always
func ok() -> Bool { n != 77 }
