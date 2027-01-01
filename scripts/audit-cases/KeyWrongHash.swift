// audit: refused
struct K: Hashable { var a: Int; var b: Int; static func == (x: K, y: K) -> Bool { x.a == y.a }; func hash(into h: inout Hasher) { h.combine(b) } }
var r = 0
func step() { var d: [K: Int] = [K(a: 1, b: 1): 1]; d[K(a: 1, b: 2)] = 1; r = d.count }
/// @always
func ok() -> Bool { r != 1 }
