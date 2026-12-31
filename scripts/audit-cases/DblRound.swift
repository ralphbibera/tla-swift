import Foundation
var n: Int = 0
var x: Double = 2.5
func step() { n = Int(x.rounded(.toNearestOrEven)) * 1000 + Int((x + 1).rounded()) * 100 + Int((x + 1).rounded(.up)) * 10 + Int((x + 1).rounded(.down)) }
/// @always
func ok() -> Bool { return n != 2443 }
