var n: Int = 0
var by: Int = -1
func step() { n = Array([1, 2].dropFirst(by)).count }
/// @always
func ok() -> Bool { return n != 9 }
