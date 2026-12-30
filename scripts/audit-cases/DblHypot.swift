import Foundation
var n: Int = 0
var a: Double = 3
func step() { n = Int(hypot(a, 4)) }
/// @always
func ok() -> Bool { return n != 5 }
