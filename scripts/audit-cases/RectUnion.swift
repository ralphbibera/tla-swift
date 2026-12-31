#if canImport(CoreGraphics)
  import CoreGraphics
#else
  import Foundation
#endif
var n = 0.0
func step() {
  let a = CGRect(x: 0, y: 0, width: 1.1, height: 2.2)
  let b = CGRect(x: 1, y: 1, width: 3.3, height: 0.4)
  let i = a.intersection(b)
  n = Double(a.union(b).width + i.width + a.integral.height) + (i.isNull ? 100 : 0)
}
/// @always
func ok() -> Bool { n != 7.4 }
