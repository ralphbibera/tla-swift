final class Node { var next: Node?; init() {} }
struct List {
  private(set) var head: Node?
  init() {}
  mutating func push(_ node: Node) { node.next = head; head = node }
}
/// @always
func ok(_ list: List) -> Bool { list.head == nil || list.head!.next !== list.head }
