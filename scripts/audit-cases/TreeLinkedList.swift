enum List<Element> { case end; indirect case cons(Element, List<Element>)
  mutating func push(_ x: Element) { self = .cons(x, self) }
  mutating func pop() -> Element? { guard case let .cons(x, rest) = self else { return nil }; self = rest; return x }
  mutating func reverse() { var out = List.end; while let x = pop() { out.push(x) }; self = out } }
var r = 0
func step() { var l = List<Int>.end; for x in 1...4 { l.push(x) }; let old = l; l.reverse(); _ = l.pop(); var o = old; while let x = l.pop() { r = r * 10 + x }; r = r * 10 + (o.pop() ?? 0) }
/// @always
func ok() -> Bool { r != 2344 }
