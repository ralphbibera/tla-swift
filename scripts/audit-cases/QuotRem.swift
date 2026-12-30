var n: Int = 0
func step() { let r = (-7).quotientAndRemainder(dividingBy: 2); n = r.quotient * 10 + r.remainder }
/// @always
func ok() -> Bool { return n != -31 }
