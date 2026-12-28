/// The text that JavaScript's String(value) gives, from the same shortest digits that Swift prints.
func getNumberText(_ value: Double) -> String {
  if value.isNaN { return "NaN" }
  if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
  if value == 0 { return "0" }
  if value < 0 { return "-\(getNumberText(-value))" }
  let parts = value.description.split(separator: "e")
  let decimal = parts[0].split(separator: ".")
  let fraction = decimal.count > 1 && decimal[1] != "0" ? String(decimal[1]) : ""
  let written = decimal[0] + fraction
  let digits = String(written.drop { $0 == "0" })
  let point =
    decimal[0].count + (parts.count > 1 ? Int(parts[1])! : 0) - (written.count - digits.count)
  let significant = String(digits.reversed().drop { $0 == "0" }.reversed())
  let count = significant.count
  if point > 21 || point <= -6 {
    let exponent = point - 1
    let rest = count > 1 ? ".\(significant.dropFirst())" : ""
    return "\(significant.prefix(1))\(rest)e\(exponent < 0 ? "-" : "+")\(abs(exponent))"
  }
  if point <= 0 { return "0.\(String(repeating: "0", count: -point))\(significant)" }
  if count <= point { return significant + String(repeating: "0", count: point - count) }
  return "\(significant.prefix(point)).\(significant.dropFirst(point))"
}
