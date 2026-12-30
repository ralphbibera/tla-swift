struct P { var v: Int = 1 }
var p: P? = P()
var n: Int = 0
func step() { n = p?.v ?? 7 }
/// @always
func ok() -> Bool { return n != 1 }
