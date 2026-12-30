struct Heap { var _storage: [Int] = [3, 1]; var _buffer: [Int] = [7]; var _value = 5; var native = 2; var count: Int { _storage.count } }
struct Tag { var rawValue: Int; var _guts = 4 }
var heap = Heap()
var n: Int = 0
func step() {
  if n != 0 { return }
  heap._storage.append(4)
  heap._value += 1
  let h = heap, tag = Tag(rawValue: 9)
  n = h.count == 3 && h._buffer.count == 1 && h._value == 6 && h.native == 2 && tag.rawValue + tag._guts == 13 ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
