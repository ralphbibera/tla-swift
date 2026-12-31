var n = 0
func step() {
  for c in "a1 b2" where c.isNumber { n = n * 10 + (c.wholeNumberValue ?? 0) }
}
/// @always
func ok() -> Bool { n != 12 }
