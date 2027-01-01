struct Down: Sequence, IteratorProtocol { var n: Int; mutating func next() -> Int? { if n == 0 { return nil }; n -= 1; return n + 1 } }
var r = 0
func step() { var s = Set(Down(n: 3)); s.formUnion(Down(n: 5)); r = s.count * 10 + Down(n: 4).sorted()[0] + s.union(Down(n: 6)).count * 100 }
/// @always
func ok() -> Bool { r != 651 }
