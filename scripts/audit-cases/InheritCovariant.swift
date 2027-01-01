// audit: refused
class Base { var tag: Int { 1 }; func next(_ x: Sub) -> Base? { nil }; func size() -> Int? { nil } }
class Sub: Base { override var tag: Int { 2 }; override func next(_ x: Base) -> Sub { self }; override func size() -> Int { 20 } }
final class Leaf: Sub { override var tag: Int { 3 }; override func next(_ x: Base) -> Leaf { Leaf() }; override func size() -> Int { 300 } }
var n = 0
func step() {
  let subs: [Sub] = [Sub(), Leaf()]
  for s in subs { n += s.next(s).tag * 10000 + s.size() }
  let bases: [Base] = [Base(), Sub(), Leaf()]
  for b in bases { n += (b.next(subs[0])?.tag ?? 7) * 1000 + (b.size() ?? 5) }
}
/// @always
func ok() -> Bool { n != 62645 }
