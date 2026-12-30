enum E: Int { case a = 1, b = 2 }
enum S: String { case x = "x", y = "y" }
var e: E = .a
var s: S = .x
var n: Int = 0
func step() { if n == 0 { n = (e == .a ? 10 : 0) + (e == .b ? 100 : 0) + (s == .x ? 1 : 0) + (s == .y ? 1000 : 0) } }
/// @always
func ok() -> Bool { return n != 11 }
