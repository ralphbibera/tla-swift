struct Down: Sequence, IteratorProtocol { var n: Int; mutating func next() -> Int? { if n == 0 { return nil }; n -= 1; return n + 1 } }
struct Pile<T>: Sequence { var items: [T]; struct Iterator: IteratorProtocol { var left: [T]; mutating func next() -> T? { left.popLast() } }; func makeIterator() -> Iterator { Iterator(left: items) } }
var r = 0
func step() { var a = Array(Down(n: 3)); a += Down(n: 2); a.append(contentsOf: Pile(items: [7, 8])); a += Pile(items: []); a = [9] + a; r = a.reduce(0) { $0 * 10 + $1 } }
/// @always
func ok() -> Bool { r != 93212187 }
