var n = 0
func step() {
  n = (3..<6).firstIndex { $0 == 4 } ?? -1
}
/// @always
func ok() -> Bool { n != 4 }
