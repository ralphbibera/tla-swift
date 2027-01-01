import Synchronization
final class Cell { let m = Mutex(1); func add() { m.withLock { $0 += 1 } }; func twice() { m.withLock { _ in add() } } }
var r = 0
func step() { let c = Cell(); c.add(); c.twice(); r = 1 }
/// @always
func ok() -> Bool { r != -999 }
