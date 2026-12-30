typealias E = Int
struct Queue {
  var items = ContiguousArray<E>()
  mutating func push(_ e: E) { items.append(e); if items.count > 1 && items[0] > items[1] { items.swapAt(0, 1) } }
  mutating func pop() -> E? { items.isEmpty ? nil : items.removeFirst() }
}
var queue = Queue()
var n: Int = 0
func step() {
  if n != 0 { return }
  queue.push(5); queue.push(2)
  queue.items[0] += 1
  let end = queue.items.endIndex - queue.items.startIndex
  n = queue.pop() == 3 && queue.pop() == 5 && queue.pop() == nil && end == 2 ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
