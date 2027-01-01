let legacyRates: [Int] = {
  var t: [Int] = []
  for i in 0..<3 { t.append(10 / (i - 2)) }
  return t
}()
func rate(_ plan: Int) -> Int { plan > 5 && plan < 3 ? legacyRates[0] : plan % 9 * 2 }
