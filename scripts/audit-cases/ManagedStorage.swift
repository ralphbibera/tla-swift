final class Storage: ManagedBuffer<Int, Int> {}
struct Stack {
  var storage: Storage
  init(capacity: Int) {
    storage = unsafeDowncast(Storage.create(minimumCapacity: capacity) { _ in 0 }, to: Storage.self)
  }
  var count: Int { storage.header }
  mutating func push(_ x: Int) {
    if !isKnownUniquelyReferenced(&storage) {
      let new = unsafeDowncast(Storage.create(minimumCapacity: 4) { _ in storage.header }, to: Storage.self)
      storage.withUnsafeMutablePointers { header, elements in
        let count = header.pointee
        new.withUnsafeMutablePointerToElements { $0.initialize(from: elements, count: count) }
      }
      storage = new
    }
    storage.withUnsafeMutablePointers { header, elements in
      (elements + header.pointee).initialize(to: x)
      header.pointee += 1
    }
  }
  subscript(i: Int) -> Int { storage.withUnsafeMutablePointerToElements { $0[i] } }
}
var n: Int = 0
func step() {
  if n != 0 { return }
  var a = Stack(capacity: 4)
  a.push(3)
  var b = a
  b.push(4)
  a.push(5)
  n = a.count == 2 && b.count == 2 && a[1] == 5 && b[1] == 4 && a[0] + b[0] == 6 ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
