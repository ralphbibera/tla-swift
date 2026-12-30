var n: Int = 0
var m: Int? = 3
func step() { n = m.map { $0 + 1 } ?? 0 }
/// @always
func ok() -> Bool { return n != 4 }
