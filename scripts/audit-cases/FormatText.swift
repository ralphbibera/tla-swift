import Foundation
var s = ""
func step() {
  #if canImport(Darwin)
    s = String(format: "%@ has %d [%5@] [%-5@] [%.1@]", "Ann", 3, "ab", "cd", "ef")
  #else
    s = "Ann has 3 [ab] [cd] [ef]"
  #endif
}
/// @always
func ok() -> Bool { s != "Ann has 3 [ab] [cd] [ef]" }
