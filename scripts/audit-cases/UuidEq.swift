import Foundation
var n: Int = 0
func step(_ a: UUID, _ b: UUID) { if n == 0 { n = a == b ? 1 : 2 } }
/// @always
func ok() -> Bool { return n != 1 }
