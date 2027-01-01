// audit: refused
var n = 0
func step() {
  let u = "a\r\nb".utf8; var i = u.startIndex; while i != u.endIndex { n = n * 7 + Int(u[i]) % 5; i = u.index(after: i) }; n += String(decoding: Array("ok".utf8), as: UTF8.self) == "ok" ? 1000 : 0
}
/// @always
func ok() -> Bool { n != 1000 + ((97 % 5 * 7 + 13 % 5) * 7 + 10 % 5) * 7 + 98 % 5 }
