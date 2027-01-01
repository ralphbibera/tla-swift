// audit: refused
import Foundation
var n = 0
func step() {
  if "WIDE".localizedCaseInsensitiveContains("wi") { n = 1 }
}
/// @always
func ok() -> Bool { n != 1 }
