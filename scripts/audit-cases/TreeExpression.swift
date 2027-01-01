indirect enum Expr: Equatable { case number(Int), sum(left: Expr, right: Expr), negated(Expr), all([Expr])
  var value: Int { switch self { case .number(let n): return n; case let .sum(left, right): return left.value + right.value; case .negated(let e): return -e.value; case .all(let list): return list.map(\.value).reduce(0, +) } }
  var simple: Expr { switch self { case .negated(.negated(let e)): return e.simple; case let .sum(l, .number(0)): return l.simple; case let .sum(l, r): return .sum(left: l.simple, right: r.simple); default: return self } }
}
var r = 0
func step() { let e = Expr.sum(left: .negated(.negated(.sum(left: .number(7), right: .number(0)))), right: .all([.number(2), .negated(.number(5))]))
  r = e.value * 100 + e.simple.value * 10 + (e.simple == .sum(left: .number(7), right: .all([.number(2), .negated(.number(5))])) ? 1 : 0) + (e == e.simple ? 5 : 0) }
/// @always
func ok() -> Bool { r != 441 }
