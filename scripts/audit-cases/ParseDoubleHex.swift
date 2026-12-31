var d = 0.0
func step() {
  d = Double("0x10") ?? 0
}
/// @always
func ok() -> Bool { d != 16 }
