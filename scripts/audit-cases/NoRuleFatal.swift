func name(_ n: Int) -> String {
  switch n {
  case ..<3: return "small"
  default: fatalError("too big")
  }
}
