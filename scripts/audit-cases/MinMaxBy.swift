var n = 0
func step() {
  let xs = [-2, 1, 2, -1]; n = (xs.min { abs($0) < abs($1) } ?? 9) * 10 + (xs.max { abs($0) < abs($1) } ?? 9)
}
/// @always
func ok() -> Bool { n != 8 }
