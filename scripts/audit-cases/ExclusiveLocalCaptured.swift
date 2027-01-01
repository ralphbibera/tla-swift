// audit: refused
var total = 0
private func hold(_ x: inout Int, _ f: () -> Void) { f(); x += 1 }
func go() { var n = 0; let set = { n = 5 }; let also: () -> Void = set; hold(&n) { also() }; total = n }
/// @always
func ok() -> Bool { total < 99 }
