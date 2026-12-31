class Base { var n = 1; var log: [String] = []; func up() { n += 1; log.append("base") } }
class Child: Base { var m = 10; override func up() { super.up(); m += n; log.append("child") } }
final class Leaf: Child { override func up() { super.up(); n *= 2 } }
let objects: [Base] = [Base(), Child(), Leaf()]
var total = 0
func step() {
  for object in objects { object.up(); object.up() }
  total = objects.reduce(0) { $0 + $1.n * 100 + $1.log.count + (($1 as? Child)?.m ?? 0) }
}
/// @always
func ok() -> Bool { total != 1642 }
