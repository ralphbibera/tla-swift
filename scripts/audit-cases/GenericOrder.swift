struct Rank: Comparable { var level: Int; static func < (a: Rank, b: Rank) -> Bool { a.level > b.level } }
private func score<T: Comparable>(_ a: T, _ b: T) -> Int { (a < b ? 1 : 0) + (a <= b ? 2 : 0) + (a > b ? 4 : 0) + (a >= b ? 8 : 0) + (a == b ? 16 : 0) }
var n: Int = 0
func step() {
  if n != 0 { return }
  let big: UInt8 = 200, small: UInt8 = 3
  let ints = score(1, 2) == 3 && score(2, 2) == 26 && score(3, 2) == 12
  let bytes = score(small, big) == 3 && score(big, small) == 12
  let text = score("a", "b") == 3 && score("b", "b") == 26
  let own = score(Rank(level: 1), Rank(level: 2)) == 12 && score(Rank(level: 2), Rank(level: 2)) == 26
  n = ints && bytes && text && own ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
