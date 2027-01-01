// audit: refused
nonisolated(unsafe) private(set) var got = 0
func use() { var x = 0; got = withUnsafePointer(to: &x) { (Int(bitPattern: $0) >> 14) & 1 } }
/// @always
func isZero() -> Bool { got == 0 }
