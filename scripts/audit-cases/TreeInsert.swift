indirect enum Tree { case leaf, node(Tree, Int, Tree)
  func adding(_ x: Int) -> Tree {
    guard case let .node(l, v, r) = self else { return .node(.leaf, x, .leaf) }
    return x < v ? .node(l.adding(x), v, r) : x > v ? .node(l, v, r.adding(x)) : self
  }
  var all: [Int] { if case let .node(l, v, r) = self { return l.all + [v] + r.all }; return [] }
}
var r = 0
func step() { var t = Tree.leaf; for x in [3, 1, 2, 3, 0] { t = t.adding(x) }; r = t.all.reduce(0) { $0 * 10 + $1 } }
/// @always
func ok() -> Bool { r != 123 }
