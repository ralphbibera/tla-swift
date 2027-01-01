import Synchronization
let names = Mutex(["a": 1])
let total = Mutex(0)
var r = 0
func step() { let n = names.withLock { all -> Int in all["b", default: 4] += 1; return total.withLock { $0 += all.count; return $0 } }; r = n * 100 + names.withLock { $0.values.reduce(0, +) } * 10 + (total.withLockIfAvailable { $0 } ?? 9) }
/// @always
func ok() -> Bool { r != 262 }
