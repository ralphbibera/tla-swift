var a = [0.3, -0.1, 2, 1e-7, 0.1]
var n = 0.0
func step() { a.sort(); n = a[1] + a.max()! - a.min()! * a.reduce(0, +) }
/// @always
func ok() -> Bool { n != 2.2300001099999998 }
