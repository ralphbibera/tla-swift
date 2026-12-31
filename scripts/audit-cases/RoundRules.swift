import Foundation
var d = 0.0
func step() {
  d = (2.5).rounded() * 100 + (2.5).rounded(.toNearestOrEven) * 10 + (0.5).rounded(.up)
}
/// @always
func ok() -> Bool { d != 321 }
