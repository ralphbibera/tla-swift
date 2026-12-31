struct Pair: Collection { var a: Int; var b: Int; var startIndex: Int { 0 }; var endIndex: Int { 2 }; func index(after i: Int) -> Int { i + 1 }; subscript(i: Int) -> Int { i == 0 ? a : b } }
var n = 0
func step() {
  let c = Pair(a: 1, b: 2); n = c.map { $0 * 10 }.reduce(0, +) + (c.contains(2) ? 1 : 0)
}
/// @always
func ok() -> Bool { n != 31 }
