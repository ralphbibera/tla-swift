var n = 0
func step() {
  let xs: [Int] = [7, -2, -2]
  let empty: [Int] = []
  n = (xs.min() ?? 0) + (empty.min() ?? 10)
}
/// @always
func ok() -> Bool { return n != 8 }
