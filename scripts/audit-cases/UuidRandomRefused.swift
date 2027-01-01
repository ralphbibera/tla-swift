// audit: refused
import Foundation
var n: Int = 0
func step() { if n == 0 { _ = UUID(); n = 1 } }
/// @always
func ok() -> Bool { return n != 1 }
