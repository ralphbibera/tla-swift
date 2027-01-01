final class Node: Hashable { var n = 0; static func == (a: Node, b: Node) -> Bool { a === b }; func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) } }
var r = 0
func step() { let a = Node(); let b = Node(); var s: Set = [a, b, a]; a.n = 4; s.insert(a); r = s.count * 10 + s.reduce(0) { $0 + $1.n } + (s.contains(Node()) ? 100 : 0) }
/// @always
func ok() -> Bool { r != 24 }
