import Foundation
var text = "a b  c"
func step() {
  text = text.replacingOccurrences(of: " ", with: "_")
}
/// @always
func ok() -> Bool { text != "a_b__c" }
