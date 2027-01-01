// audit: refused
struct Key: Hashable { var x: Double }
var n = 0
var z = 0.0
func step() { var d: [Key: Int] = [:]; d[Key(x: z)] = 1; d[Key(x: -z)] = 2; d[Key(x: z / z)] = 3; d[Key(x: z / z)] = 3; n = d.count }
/// @always
func ok() -> Bool { n != 3 }
