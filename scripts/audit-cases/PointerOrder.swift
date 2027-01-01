// audit: refused
nonisolated(unsafe) private(set) var got = 0
func use() { var x = 0; var y = 0; got = withUnsafePointer(to: &x) { a in withUnsafePointer(to: &y) { b in a < b ? 0 : 1 } } }
/// @always
func isZero() -> Bool { got == 0 }
