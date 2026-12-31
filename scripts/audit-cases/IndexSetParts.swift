import Foundation
var n = 0
func step() {
  var set = IndexSet([3, 1]); set.insert(5); set.remove(9); for i in set { n = n * 10 + i }; n = n * 10 + set.count + (set.insert(1).inserted ? 100 : 0) + (set.first ?? 0)
}
/// @always
func ok() -> Bool { n != 1454 }
