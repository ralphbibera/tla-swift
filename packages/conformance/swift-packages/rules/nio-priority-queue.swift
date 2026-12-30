/// @always @skipsCrashes
func peekIsSmallest(_ q: PriorityQueue<Int>) -> Bool {
  guard let first = q.peek() else { return q.isEmpty }
  return q._heap.storage.allSatisfy { $0 >= first }
}
