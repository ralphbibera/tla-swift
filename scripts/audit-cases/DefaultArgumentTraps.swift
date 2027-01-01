// audit: refused
nonisolated(unsafe) private(set) var balance = 0
func earn() { if balance < 2 { balance += 1 } }
private func far() -> Int { [1, 2, 3].count }
func pay(_ n: Int = [1, 2, 3][far()]) {}
/// @always
func isSolvent() -> Bool { balance >= 0 }
