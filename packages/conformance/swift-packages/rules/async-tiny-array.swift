/// @always @skipsCrashes
func holdsElements(_ a: _TinyArray<Int>) -> Bool { a.count >= 0 && a.isEmpty == (a.count == 0) }
