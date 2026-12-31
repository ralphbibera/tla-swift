import Foundation
var text = " Hello, World! "
func step() {
  text = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
}
/// @always
func ok() -> Bool { text != "hello-world" }
