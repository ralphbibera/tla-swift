var s: Set<Int> = [1, 2]
var n: Int = 0
func step() { if n == 0 { for x in s { n += x } } }
/// @always
func ok() -> Bool { return n != 3 }
