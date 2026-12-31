var n = 0
func change(_ body: (inout Int) -> Void) { body(&n) }
/// @always
func ok() -> Bool { n < 3 }
