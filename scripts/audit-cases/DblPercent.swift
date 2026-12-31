import Foundation
var part = 0.285
var n = 0.0
func step() { n = (part * 100).rounded() / 100 + pow(part, 2) + (part * 100).truncatingRemainder(dividingBy: 1) }
/// @always
func ok() -> Bool { n != 0.8612249999999965 }
