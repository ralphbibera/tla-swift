var n: Int = 0
var m: Int? = nil
func step() { n = m.map { $0 + 1 } ?? 8 }
/// @always
func ok() -> Bool { return n != 8 }
