var n = 0
func step() {
  let xs: [UInt8] = [7, 255, 128]
  let empty: [UInt8] = []
  n = (xs.max() == 255 ? 1 : 0) + (empty.max() == nil ? 2 : 0)
}
/// @always
func ok() -> Bool { return n != 3 }
