var n = 0
func step() {
  let xs = [7, 8, 7]
  let empty: [Int] = []
  n = Set(xs).count + Set(empty).count
}
/// @always
func ok() -> Bool { return n != 2 }
