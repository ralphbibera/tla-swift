import Observation
@Observable final class Cart {
  private(set) var items: [Int] = []
  private(set) var names: [String: Int] = [:]
  @ObservationIgnored private var log = 0
  func add(_ x: Int) { if items.count < 3 { items.append(x); names["a", default: 0] += x; log += 1 } }
  func drop() { if !items.isEmpty { items.removeLast() } }
  func fix() { double(&items) }
  private func double(_ all: inout [Int]) { for i in all.indices { all[i] = 1 } }
}
/// @always
func ok(_ c: Cart) -> Bool { c.items.count < 3 }
