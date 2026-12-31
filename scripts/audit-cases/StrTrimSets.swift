import Foundation
var text = "\t a1 \n"
func step() {
  text = text.trimmingCharacters(in: .whitespaces)
}
/// @always
func ok() -> Bool { text != "a1 \n" }
