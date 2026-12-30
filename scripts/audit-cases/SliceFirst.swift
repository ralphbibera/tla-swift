var n = 0
func step() {
  let xs = [7, 8]
  n = (xs.prefix(1).first ?? 0) + (xs.prefix(0).first ?? 10)
}
/// @always
func ok() -> Bool { return n != 17 }
