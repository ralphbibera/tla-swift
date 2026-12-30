var n: Int = 0
var m: Int? = 3
func step() { n = m.flatMap { $0 > 2 ? $0 + 2 : nil } ?? 1 }
/// @always
func ok() -> Bool { return n != 5 }
