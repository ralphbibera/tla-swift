// audit: refused
import Foundation
var text = "AaA"
func step() {
  text = text.replacingOccurrences(of: "a", with: "b", options: .caseInsensitive)
}
/// @always
func ok() -> Bool { text != "bbb" }
