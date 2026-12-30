var n: Int32 = 2_147_483_000
func step() { n += 500 }
/// @always
func ok() -> Bool { return n != 7 }
