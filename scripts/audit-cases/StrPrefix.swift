var a: String = "garden"
var n: Int = 0
func step() { n = (a.hasPrefix("gar") ? 100 : 0) + (a.hasSuffix("den") ? 10 : 0) + (a.hasPrefix("gardens") ? 1 : 0) }
/// @always
func ok() -> Bool { return n != 110 }
