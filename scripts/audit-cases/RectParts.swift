#if canImport(CoreGraphics)
  import CoreGraphics
#else
  import Foundation
#endif
var n = 0
func step() {
  let r = CGRect(x: 10, y: 10, width: -4, height: 6); n = Int(r.width * 1000 + r.minX * 100 + r.maxX * 10 + r.midY) + (r == CGRect(x: 6, y: 10, width: 4, height: 6) ? 1 : 0) + (r.contains(CGPoint(x: 6, y: 10)) ? 2 : 0) + (r.contains(CGPoint(x: 10, y: 12)) ? 4 : 0) + Int(r.insetBy(dx: 1, dy: 1).width + r.offsetBy(dx: 1, dy: 0).minX) + (r.isEmpty ? 50 : 0)
}
/// @always
func ok() -> Bool { n != 4725 }
