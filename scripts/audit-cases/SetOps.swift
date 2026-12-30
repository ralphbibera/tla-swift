var s: Set<Int> = [1, 2]
var n: Int = 0
func step() { if n == 0 { let h = s.contains(2); let m = s.contains(9); let r1 = s.insert(2); let r2 = s.insert(3); let rem = s.remove(1) ?? 0; let miss = s.remove(9) ?? 5; n = (h && !m && !r1.inserted && r1.memberAfterInsert == 2 && r2.inserted && r2.memberAfterInsert == 3 ? 100 : 0) + rem * 10 + miss + s.count } }
/// @always
func ok() -> Bool { return n != 117 }
