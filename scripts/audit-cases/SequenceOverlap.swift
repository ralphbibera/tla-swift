// audit: refused
var log = [1]
struct Spy: Sequence, IteratorProtocol { var n = 0; mutating func next() -> Int? { n += 1; return n > 2 ? nil : n + log.count } }
var r = 0
func step() { log += Spy(); r = log.count }
/// @always
func ok() -> Bool { r != -999 }
