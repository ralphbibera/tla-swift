var n: Int = 0
struct Handle {
  var buffer: UnsafeMutableBufferPointer<Int>
  func swap(_ a: Int, _ b: Int) {
    let held = (buffer.baseAddress! + a).move()
    (buffer.baseAddress! + a).initialize(to: buffer[b])
    buffer[b] = held
  }
}
func step() {
  if n != 0 { return }
  var a = [5, 6, 7]
  let count = a.withUnsafeMutableBufferPointer { b -> Int in
    let h = Handle(buffer: b)
    h.swap(0, 2)
    b[1] += 10
    return b.count
  }
  if a == [7, 16, 5] && count == 3 { n += 1 }
  if a.withUnsafeBufferPointer({ $0[2] + $0.count }) == 8 { n += 2 }
  let p = UnsafeMutablePointer<Int>.allocate(capacity: 4)
  p.initialize(repeating: 3, count: 4)
  (p + 1).pointee = 9
  p[2] += p[1]
  let q = p.advanced(by: 3)
  if q - p == 3 && p < q && p + 3 == q && p[2] == 12 { n += 4 }
  let r = UnsafeMutablePointer<Int>.allocate(capacity: 2)
  r.moveInitialize(from: p + 1, count: 2)
  if r[0] == 9 && r[1] == 12 { n += 8 }
  r.deinitialize(count: 2)
  r.deallocate()
  p.deallocate()
  var x = 4
  withUnsafeMutablePointer(to: &x) { $0.pointee *= 2 }
  if x == 8 && withUnsafePointer(to: x, { $0.pointee }) == 8 { n += 16 }
}
/// @always
func ok() -> Bool { return n != 31 }
