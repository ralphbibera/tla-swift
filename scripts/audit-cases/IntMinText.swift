var x = Int.min
var s = ""
func step() { s = "\(x)" }
/// @always
func ok() -> Bool { s != "-9223372036854775808" }
