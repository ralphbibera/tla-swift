import Foundation
struct Draft: Equatable { var due: Date?; var name = "" }
var n: Int = 0
func step() {
  if n != 0 { return }
  let a = Draft(due: Date(timeIntervalSince1970: 1)), b = Draft(due: Date(timeIntervalSince1970: 2))
  n = a == a && a != b && a != Draft(due: nil) ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
