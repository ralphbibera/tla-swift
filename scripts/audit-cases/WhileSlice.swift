var n = 0
func step() {
  let xs = [9, 1, 2, 9][1...]; let a = xs.prefix { $0 < 5 }; let b = xs.drop { $0 < 5 }; n = a.startIndex * 1000 + a.count * 100 + b.startIndex * 10 + b.count
}
/// @always
func ok() -> Bool { n != 1231 }
