final class Once: Sequence, IteratorProtocol { var n = 0; func next() -> Int? { n += 1; return n > 3 ? nil : n } }
var r = 0
func step() { let o = Once(); let a = Array(o); let b = Array(o); r = a.count * 100 + b.count * 10 + o.n }
/// @always
func ok() -> Bool { r != 305 }
