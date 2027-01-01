// audit: refused
struct Item: Equatable { var price: Double; var note = "" }
enum Value: Equatable { case none, some(Double) }
var n = 0
var z = 0.0
func step() {
  let x = z / z
  let list = [1.0, z]
  let maybe: Double? = x
  n = (maybe == maybe ? 2 : 0)
  n += (list.firstIndex(of: 0) == 1 ? 8 : 0) + (Item(price: z) == Item(price: -z) ? 16 : 0)
  n += (Value.some(x) == Value.some(x) ? 32 : 0) + (Value.some(z) == Value.some(-z) ? 64 : 0)
  n += ((x, 1) == (x, 1) ? 128 : 0) + (maybe == nil ? 256 : 0)
}
/// @always
func ok() -> Bool { n != 88 }
