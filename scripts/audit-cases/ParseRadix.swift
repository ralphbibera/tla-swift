var n = 0
func step() {
  n = (Int("-fF", radix: 16) ?? 0) + (Int("12", radix: 2) ?? 7)
}
/// @always
func ok() -> Bool { n != -248 }
