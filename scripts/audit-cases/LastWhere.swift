var n = 0
func step() {
  let xs = [1, 2, 3, 2]; n = (xs.lastIndex { $0 == 2 } ?? 9) * 10 + (xs.last { $0 < 3 } ?? 9)
}
/// @always
func ok() -> Bool { n != 32 }
