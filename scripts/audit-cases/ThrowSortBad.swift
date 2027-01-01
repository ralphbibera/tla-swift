// audit: refused
enum E: Error { case bad }
func check(_ x: Int) throws -> Int { if x > 8 { throw E.bad }; return -x }

var n = 0
func step() {
  do { let a = try [1, 9, 2].sorted { try check($0) < check($1) }; n = a[0] } catch { n = 9 }
}
/// @always
func ok() -> Bool { n != 9 }
