enum Fail: Error { case big, small(Int) }
var n = 0
func bump(_ x: Int) throws(Fail) -> Int { if x > 2 { throw .big }; if x < 0 { throw .small(x) }; return x + 1 }
func attempt(_ x: Int) -> Int {
  do throws(Fail) { return try bump(x) } catch { switch error { case .big: return 7; case .small(let v): return -v } }
}
func step() {
  n = attempt(1) * 100 + attempt(5) * 10 + attempt(-3)
  do throws(Fail) { n += try [9].map { value throws(Fail) in try bump(value) }[0] } catch { n += 1000 }
}
/// @always
func ok() -> Bool { n != 1273 }
