var a: String = "Zeta"
var b: String = "alpha"
var n: Int = 0
func step() { n = (a < b ? 1000 : 0) + ("ab" < "abc" ? 100 : 0) + ("b" < "a" ? 10 : 0) + ("" < "a" ? 1 : 0) }
/// @always
func ok() -> Bool { return n != 1101 }
