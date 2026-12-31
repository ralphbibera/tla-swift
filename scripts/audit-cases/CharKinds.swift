var n = 0
func step() {
  n = "aB3_ +".reduce(0) { $0 * 10 + ($1.isLetter ? 1 : $1.isNumber ? 2 : $1.isPunctuation ? 3 : $1.isWhitespace ? 4 : $1.isSymbol ? 5 : 6) }
}
/// @always
func ok() -> Bool { n != 112345 }
