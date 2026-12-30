struct Tag: RawRepresentable { var rawValue: Int
 var note: Int = 0
 init(rawValue: Int) { self.rawValue = rawValue } }
var a = Tag(rawValue: 1)
var b = Tag(rawValue: 1)
var n: Int = 0
func step() { b.note = 5; if a == b { n = 1 } }
/// @always
func ok() -> Bool { return n != 1 }
