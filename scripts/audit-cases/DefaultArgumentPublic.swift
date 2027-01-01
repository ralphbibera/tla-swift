nonisolated(unsafe) public private(set) var balance = 0
public func earn() { if balance < 2 { balance += 1 } }
public struct Order { public init() {}; public func pay(_ n: Int = { balance = -1; return 1 }()) {} }
/// @always
func isSolvent() -> Bool { balance >= 0 }
