func split<S: Sequence>(_ s: S, _ k: Int) -> Int where S.Element == Int { Array(s.prefix(k)).reduce(0, +) * 100 + Array(s.dropFirst(k)).reduce(0, +) * 5 + Array(s.prefix(9)).count * 2 }
var n = 0
func step() {
  n = split([4, 5, 6], 2)
}
/// @always
func ok() -> Bool { n != 936 }
