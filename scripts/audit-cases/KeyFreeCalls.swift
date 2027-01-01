struct C: Hashable { var n: String; var k = 0; static func == (a: C, b: C) -> Bool { a.n == b.n }; func hash(into h: inout Hasher) { h.combine(n) } }
var r = 0
func step() { var s: Set<C> = []; s.reserveCapacity(4); s.insert(C(n: "a")); s.removeAll(); var d: [C: Int] = [:]; d[C(n: "a")] = 1; d.removeAll(keepingCapacity: true); r = s.count + d.values.count + d.keys.count + 1; for c in Set([C(n: "a", k: 3)]) { r += c.k } }
/// @always
func ok() -> Bool { r != 4 }
