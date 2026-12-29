/// JavaScript's `x | 0`.
@inline(__always) func toInt32(_ value: Int) -> Int32 { Int32(truncatingIfNeeded: value) }
@inline(__always) func imul(_ left: Int32, _ right: Int32) -> Int32 { left &* right }
/// JavaScript's `value >>> count`.
@inline(__always) func shiftUnsigned(_ value: Int32, _ count: Int32) -> Int32 {
  Int32(bitPattern: UInt32(bitPattern: value) >> UInt32(count))
}
@inline(__always) func hex(_ value: UInt32) -> Int32 { Int32(bitPattern: value) }
