var n = 0
func step() {
  n = [Int]().min { $0 < $1 } ?? 7
}
/// @always
func ok() -> Bool { n != 7 }
