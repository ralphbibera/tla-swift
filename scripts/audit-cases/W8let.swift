var r: Bool = false
func step() { let a: UInt8 = 200; let b = a &+ 100; r = b == 44 }
/// @always
func ok() -> Bool { return !r }
