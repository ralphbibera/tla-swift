var n = 0
func step() {
  let a: Set = [1, 2]; if a.isSuperset(of: [1]) && a.isStrictSubset(of: [1, 2, 3]) && !a.isStrictSubset(of: a) { n = a.symmetricDifference([2, 3]).reduce(0, +) }
}
/// @always
func ok() -> Bool { n != 4 }
