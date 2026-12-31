var d = 0.0
func step() {
  d = (Double("1.25") ?? 0) + (Double("1.2.3") ?? 2) + (Double("") ?? 4)
}
/// @always
func ok() -> Bool { d != 7.25 }
