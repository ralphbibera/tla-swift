// audit: refused
final class Box { var v: Int = 0 }
var a: Box? = Box()
var b: Box? = nil
func step() { b = a; b?.v = 5 }
/// @always
func ok() -> Bool { return (a?.v ?? 0) != 5 }
