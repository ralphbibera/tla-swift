struct K: Hashable { var a: Int; var b: Int; static func == (x: K, y: K) -> Bool { x.a == y.a }; func hash(into h: inout Hasher) { h.combine(a) } }
var n = 0
func step() {
  var d: [K: Int] = [:]; d[K(a: 1, b: 1), default: 0] += 1; d[K(a: 1, b: 2), default: 0] += 1; n = d.count
}
/// @always
func ok() -> Bool { n != 1 }
