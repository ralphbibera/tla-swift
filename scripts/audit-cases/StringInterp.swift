var s: String = ""
var n: Int = 7
var t: String = "a"
func step() { if s == "" { s = "x=\(n), s=\(t)" } }
/// @always
func ok() -> Bool { return s != "x=7, s=a" }
