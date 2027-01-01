nonisolated(unsafe) private(set) var limit = 1
final class Store {
  let limit: Int
  private(set) var items = 0
  init(_ l: Int) { limit = l }
  func add() { if items < limit { items += 1 } }
}
enum App { nonisolated(unsafe) static let store = Store(currentLimit()) }
func currentLimit() -> Int { limit }
func raise() { if limit < 3 { limit += 1 } }
func add() { App.store.add() }
/// @always
func ok() -> Bool { App.store.items < 2 }
