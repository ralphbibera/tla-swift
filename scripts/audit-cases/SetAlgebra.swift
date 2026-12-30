var n: Int = 0
func step() {
  if n != 0 { return }
  let a = [1, 2, 2, 3]
  var s: Set<Int> = Set(a)
  if s.count == 3 { n += 1 }
  s.formIntersection([2, 3, 4])
  if s == [2, 3] { n += 2 }
  s.formUnion([5])
  s.subtract([2])
  if s == [3, 5] { n += 4 }
  let t = s.union([1]).intersection([1, 3]).subtracting([3])
  if t == [1] && t.isDisjoint(with: s) && !t.isSubset(of: s) && t.subtracting(s).intersection(t).isSubset(of: t) { n += 8 }
  let d = [1: "a", 2: "b"]
  if Set(d.keys) == [1, 2] && d.keys.contains(2) && !d.keys.contains(3) { n += 16 }
  s.removeAll()
  if s.isEmpty { n += 32 }
}
/// @always
func ok() -> Bool { return n != 63 }
