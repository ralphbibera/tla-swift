var seen: [Int: Int] = [:]
var kept = Set<Int>()
var n: Int = 0
func step() {
  if n != 0 { return }
  if seen.isEmpty && kept.isEmpty { n += 1 }
  seen[1] = 2
  kept.insert(3)
  if seen == [1: 2] && kept == [3] { n += 2 }
  seen.removeAll()
  if seen == [:] && seen[1] == nil { n += 4 }
  var other = [Int: Int](minimumCapacity: 2)
  other[4] = 5
  if other.count == 1 { n += 8 }
}
/// @always
func ok() -> Bool { return n != 15 }
