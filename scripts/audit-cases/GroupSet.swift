// audit: refused

var n = 0
func step() {
  n = Dictionary(grouping: Set([1, 2, 3])) { $0 % 2 }[1]!.count
}
/// @always
func ok() -> Bool { n != 2 }
