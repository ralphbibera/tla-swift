var n = 0
func step() {
  for value in ["a": 5].values { n += value }; n += ["a": 1, "b": 2].flatMap { [$0.value] }.count
}
/// @always
func ok() -> Bool { n != 7 }
