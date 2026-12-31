import Observation
@Observable final class Cart {
  var total = 0 { didSet { if total != oldValue { changes += 1 } } }
  private(set) var changes = 0
  func bump() { if total < 3 { total += 1 } }
  func reset() { total = 0 }
}
/// @always
func ok(_ c: Cart) -> Bool { c.changes < 2 }
