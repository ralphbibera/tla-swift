var a: Int = 1
var b: Int = 2
func step() { if a == 1 { swap(&a, &b) } }
/// @always
func ok() -> Bool { return !(a == 2 && b == 1) }
