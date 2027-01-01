var n = 0
func step() {
  let u = "a\nb,".utf8; var i = u.startIndex; while i != u.endIndex { n = n * 7 + Int(u[i]) % 5; i = u.index(after: i) }
  n = n * 1000 + Int(u[u.index(u.startIndex, offsetBy: 2)]) + String(decoding: Array("ok".utf8), as: UTF8.self).count
}
/// @always
func ok() -> Bool { n != 711100 }
