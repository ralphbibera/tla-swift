var n = 0
func step() {
  let d = ["a": 1, "b": 2, "c": 3]; for (key, value) in zip(d.keys, d.values) where d[key] == value { n += 1 }; if d.map({ $0.key }) == Array(d.keys) { n += 10 }
}
/// @always
func ok() -> Bool { n != 13 }
