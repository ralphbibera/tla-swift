// audit: refused
var n = 0
private func hold(_ x: inout Int, _ body: () -> Void) { body(); x = 1 }
func go() { hold(&n) { n = 5 } }
/// @always
func ok() -> Bool { n >= 0 }
