struct Q { var z: Int = 4
 var big: Int { z * 2 } }
struct P { var id: Int = 0
 var q: Q = Q()
 var double: Int { id * 2 }
 var isLarge: Bool { id > 2 }
 var next: Int { get { id + 1 } set { id = newValue - 1 } }
}
var ps: [P] = [P(id: 1), P(id: 5)]
var n: Int = 0
func step() {
  let a = ps.map(\.double)
  let b = ps.map(\.q.big)
  let c = ps.map(\.next)
  let d = ps.filter(\.isLarge)
  n = a[1] * 1000 + b[0] * 100 + c[0] * 10 + d.count
}
/// @always
func ok() -> Bool { return n != 10821 }
