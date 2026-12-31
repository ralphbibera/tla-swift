var ns: [Int?] = []
func step() {
  ns = ["", "-", "+5", "-07", " 1", "9223372036854775808", "-9223372036854775808"].map { Int($0) }
}
/// @always
func ok() -> Bool { ns != [nil, nil, 5, -7, nil, nil, Int.min] }
