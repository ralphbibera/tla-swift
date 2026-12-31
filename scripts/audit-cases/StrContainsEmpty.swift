import Foundation
var found = true
func step() {
  found = "abc".contains("")
}
/// @always
func ok() -> Bool { found }
