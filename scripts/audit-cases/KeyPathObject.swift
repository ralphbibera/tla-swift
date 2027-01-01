final class Tab {
  let id: Int
  var parent: Tab?
  init(_ id: Int, _ parent: Tab?) { self.id = id; self.parent = parent }
}
final class Manager {
  private(set) var tabs: [Tab] = []
  func add() { if tabs.count < 3 { tabs.append(Tab(tabs.count, tabs.last)) } }
}
/// @always
func ok(_ manager: Manager) -> Bool {
  manager.tabs.map(\.id).count == manager.tabs.count && !manager.tabs.compactMap(\.parent?.id).contains(1)
}
