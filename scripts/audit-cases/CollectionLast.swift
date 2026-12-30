var n = 0
func step() {
  let xs = [7, 8]
  n = (xs.last ?? 0) + (xs.prefix(1).last ?? 0) + (xs.prefix(0).last ?? 10)
}
/// @always
func ok() -> Bool { return n != 25 }
