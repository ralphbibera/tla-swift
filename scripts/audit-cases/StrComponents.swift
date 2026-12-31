import Foundation
var parts: [String] = []
func step() {
  parts = "aaa".components(separatedBy: "aa") + "".components(separatedBy: ",")
}
/// @always
func ok() -> Bool { parts != ["", "a", ""] }
