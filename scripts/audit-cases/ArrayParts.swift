var n: Int = 0
func step() {
  if n != 0 { return }
  var a = [1, 2, 3, 2]
  a.reserveCapacity(9)
  if Array(a.dropFirst()) == [2, 3, 2] && Array(a.dropFirst(9)).isEmpty { n += 1 }
  if Array(a.dropLast()) == [1, 2, 3] && Array(a.dropLast(9)) == [] { n += 2 }
  if Array(a.suffix(2)) == [3, 2] && Array(a.suffix(9)) == a { n += 4 }
  if a.firstIndex(of: 2) == 1 && a.lastIndex(of: 2) == 3 && a.firstIndex(of: 7) == nil { n += 8 }
  var b = a + [4]
  b += [5]
  b.append(contentsOf: 6...7)
  if b == [1, 2, 3, 2, 4, 5, 6, 7] { n += 16 }
  var total = 0
  for x in a.dropFirst(2) { total += x }
  b.removeAll()
  if b.isEmpty && total == 5 { n += 32 }
}
/// @always
func ok() -> Bool { return n != 63 }
