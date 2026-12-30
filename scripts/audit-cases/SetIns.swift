var s: Set<Int> = [1]
var n: Int = 0
func step() { if n == 0 { s.insert(1); s.insert(2); s.remove(1); n = s.count } }
/// @always
func ok() -> Bool { return n != 1 }
