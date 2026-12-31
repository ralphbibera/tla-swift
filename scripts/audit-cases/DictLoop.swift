var n = 0
func step() {
  for (_, value) in ["a": 1, "b": 2] { n += value }
}
/// @always
func ok() -> Bool { n != 3 }
