final class Box { var v = 0; init() {} }
func flip(_ a: Box, _ b: Box) { swap(&a.v, &b.v) }
var n = 0
/// @always
func ok() -> Bool { n == 0 }
