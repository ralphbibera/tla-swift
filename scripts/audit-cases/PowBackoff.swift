import Foundation
var delay = 0.0
func step() {
  delay = min(pow(2.0, 5.0), 30) + pow(2.0, -2.0)
}
/// @always
func ok() -> Bool { delay != 30.25 }
