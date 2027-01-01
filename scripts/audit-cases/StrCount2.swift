// audit: refused
var s: String = ""
var n: Int = 0
func step() { s = "👨‍👩‍👧a"; n = s.count }
/// @always
func ok() -> Bool { return n != 2 }
