import Foundation
var s = ""
var a = 0.1
func step() { s = "\(a + 0.2) \(1e16) \(1e-5) \(Float(a)) \(a * 3) \(-a * 0) \(100.0)" }
/// @always
func ok() -> Bool { s != "0.30000000000000004 1e+16 1e-05 0.1 0.30000000000000004 -0.0 100.0" }
