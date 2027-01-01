nonisolated(unsafe) private(set) var balance = 0
func earn() { if balance < 2 { balance += 1 } }
func pay(_ n: Int = { balance = -1; return 1 }()) {}
/// @always
func isSolvent() -> Bool { balance >= 0 }
