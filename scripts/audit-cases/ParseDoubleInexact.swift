var d = 0.0
func step() {
  d = Double("0.1") ?? 0
}
/// @always
func ok() -> Bool { d != 0.1 }
