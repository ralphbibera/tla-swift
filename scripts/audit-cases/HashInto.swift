struct Key: Hashable { var a: Int; var b: String; func hash(into h: inout Hasher) { h.combine(a); h.combine(b) } }
var n = 0
func step() {
  let k = Key(a: 1, b: "x"); n = [k: 3][Key(a: 1, b: "x")] ?? 0
}
/// @always
func ok() -> Bool { n != 3 }
