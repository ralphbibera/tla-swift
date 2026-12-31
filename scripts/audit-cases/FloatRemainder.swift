import Foundation
var d = 0.0
func step() {
  d = (5.5).truncatingRemainder(dividingBy: 2) + fmod(-7, 4) * 10
}
/// @always
func ok() -> Bool { d != -28.5 }
