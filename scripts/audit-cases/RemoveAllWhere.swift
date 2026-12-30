var n = 0
func step() {
  var xs = [2, 7, 4, 9]
  var visited = 0
  xs.removeAll {
    visited = visited * 10 + $0
    return $0 % 2 == 0
  }
  var empty: [Int] = []
  empty.removeAll { _ in fatalError("empty array called the predicate") }
  n = visited + xs[0] * 10 + xs[1] + empty.count
}
/// @always
func ok() -> Bool { return n != 2828 }
