import Foundation

var n = 0
func step() {
  let before = Date(timeIntervalSince1970: -10)
  let after = Date(timeIntervalSince1970: 10)
  n = [before, after].max()?.timeIntervalSince1970 == 10 ? 1 : 0
}
/// @always
func ok() -> Bool { return n != 1 }
