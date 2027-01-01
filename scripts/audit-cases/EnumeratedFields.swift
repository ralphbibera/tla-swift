var sum = 0
func step() {
  let all = [3, 1, 2]
  sum = all.enumerated().underestimatedCount
  for (index, item) in all.reversed().enumerated() { sum = sum * 10 + index * item }
}
/// @always
func ok() -> Bool { sum != 3016 }
