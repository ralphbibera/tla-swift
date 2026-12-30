var n: Int = 0
func step() {
  if n != 0 { return }
  var a = [1, 2, 3, 4, 5]
  let s = a[1..<4]
  if s.startIndex == 1 && s.endIndex == 4 && s[1] == 2 && s.count == 3 && s.first == 2 && s.last == 4 { n += 1 }
  let t = s.dropFirst()
  if t.startIndex == 2 && t[2] == 3 && Array(t.prefix(1)) == [3] && t.suffix(1).startIndex == 3 { n += 2 }
  if Array(a[3...]) == [4, 5] && Array(a[..<2]) == [1, 2] && s[2..<3].first == 3 && a.dropLast(9).isEmpty { n += 4 }
  a.replaceSubrange(0..<2, with: [9])
  a.removeSubrange(1..<2)
  a.insert(contentsOf: s, at: 1)
  if a == [9, 2, 3, 4, 4, 5] { n += 8 }
  a[0..<2] = [7, 8, 9]
  var total = 0
  for x in a.suffix(2) { total += x }
  if a == [7, 8, 9, 3, 4, 4, 5] && total == 9 && a.suffix(from: 5).count == 2 { n += 16 }
  var c: ContiguousArray = [1, 2, 3]
  c.append(contentsOf: c[1..<3])
  if c == [1, 2, 3, 2, 3] { n += 32 }
}
/// @always
func ok() -> Bool { return n != 63 }
