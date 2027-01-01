import Synchronization
var r = 0
func step() { let m = Mutex([3, 1, 2]); for i in 0..<3 { m.withLock { $0[i] *= 2 } }; r = m.withLock { $0.sorted().reduce(0) { $0 * 10 + $1 } } }
/// @always
func ok() -> Bool { r != 246 }
