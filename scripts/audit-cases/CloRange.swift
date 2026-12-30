var n: Int = 0
func step() { let ys = (0..<5).map { $0 * 2 }; n = ys.reduce(0, +) }
/// @always
func ok() -> Bool { return n != 20 }
