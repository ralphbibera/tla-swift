var n: Int = 0
func step() { let a = [1, 2, 3, 4]; let s = a.dropFirst(2); n = s[n] }
/// @always
func ok() -> Bool { return n != 9 }
