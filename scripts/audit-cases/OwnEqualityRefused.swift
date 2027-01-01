// audit: refused
struct Name: Hashable {
  var text: String; var note = 0
  static func == (a: Name, b: Name) -> Bool { a.text == b.text }
  func hash(into h: inout Hasher) { h.combine(text) }
}
var n: Int = 0
func step() {
  if n != 0 { return }
  let a = Name(text: "a", note: 1), b = Name(text: "a", note: 2)
  if [a] == [b] { n += 1 }
  if [a].contains(b) { n += 2 }
  if Optional(a) == Optional(b) { n += 4 }
  var s: Set<Name> = [a]; s.insert(b)
  if s.count == 1 { n += 8 }
  if s.contains(b) { n += 16 }
  let d: [Name: Int] = [a: 1]
  if d[b] != nil { n += 32 }
}
/// @always
func ok() -> Bool { return n != 63 }
