struct P: Equatable { var a: Int = 0
 var s: String? = nil }
var n: Int = 0
private func same<T: Equatable>(_ a: T, _ b: T) -> Int { return a == b ? 1 : 0 }
func step() { n = same(P(a: 1), P(a: 1)) * 10 + same("x", "x") + same(P(a: 1), P(a: 2)) }
/// @always
func ok() -> Bool { return n != 11 }
