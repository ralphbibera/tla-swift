struct P { var xs: [Int] = []; mutating func bump() { xs.append(1) } }
var n = 0
func step() {
  var d: [Int: P] = [1: P()]; d[1]?.bump(); d[1]!.xs.append(4); d[3]?.bump(); n = d[1]!.xs.count * 10 + d.count
}
/// @always
func ok() -> Bool { n != 21 }
