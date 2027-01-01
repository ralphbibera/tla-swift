import Foundation
var s = ""
func step() { let price = 2.675; s = String(format: "%.2f %.0f %8.1f| %-7.3f| %+.1f %e %g 100%%", price, 2.5, Float(0.1), -0.0, 1e22, 1234.5, 0.00001) + String(format: "%f", Double.infinity) }
/// @always
func ok() -> Bool { s != "2.67 2      0.1| -0.000 | +10000000000000000000000.0 1.234500e+03 1e-05 100%inf" }
