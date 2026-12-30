struct C { var v: Int = 0
 mutating func next() -> Int { v += 1; return v } }
var c = C()
var n: Int = 0
func step() { if n == 0 { n = c.next() * 10 + c.next() } }
/// @always
func ok() -> Bool { return n != 12 }
