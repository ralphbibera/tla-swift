class Base: Hashable { let a: Int; init(_ a: Int) { self.a = a }; static func == (x: Base, y: Base) -> Bool { x.isSame(y) }; func isSame(_ o: Base) -> Bool { a == o.a }; func hash(into h: inout Hasher) { h.combine(a) } }
final class Kid: Base { override func isSame(_ o: Base) -> Bool { o is Kid && a == o.a } }
var r = 0
func step() { var s: Set<Base> = [Base(1), Base(1), Kid(2), Kid(2)]; r = s.count; s.insert(Kid(3)); var d: [Kid: Int] = [Kid(5): 1]; d[Kid(5)] = 4; r = r * 100 + s.count * 10 + d.count }
/// @always
func ok() -> Bool { r != 231 }
