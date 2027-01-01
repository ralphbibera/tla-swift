// audit: refused
nonisolated(unsafe) private(set) var got = 0
final class Buf: ManagedBuffer<Int, Int> {}
func use() { let p = ManagedBufferPointer<Int, Int>(bufferClass: Buf.self, minimumCapacity: 1) { _, _ in 7 }; got = p.header }
/// @always
func isZero() -> Bool { got == 0 }
