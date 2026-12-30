enum L: Int { case lo = 1, hi = 5 }
var l: L = .lo
var n: Int = 0
func step() { l = .hi; n = l.rawValue }
/// @always
func ok() -> Bool { return n != 5 }
