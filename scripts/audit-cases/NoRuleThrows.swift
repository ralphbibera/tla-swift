enum ParseError: Error { case empty }
func parse(_ text: String) throws -> Int {
  if text.isEmpty { throw ParseError.empty }
  return 10 / text.count
}
