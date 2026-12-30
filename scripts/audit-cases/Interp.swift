var s: String = ""
var n: Int = 7
func step() { s = "n\(n)" }
/// @always
func ok() -> Bool { return s != "n7" }
