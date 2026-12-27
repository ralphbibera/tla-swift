private func weighs(_ seq: [Int], _ weight: Int) -> Bool {
  return seq.isEmpty
    ? weight == 0
    : [-1, 0, 1].contains { coefficient in
      weighs(Array(seq.dropFirst()), weight - coefficient * seq[0])
    }
}

private func hasSolution(_ seq: [Int], _ weight: Int) -> Bool {
  if seq.count == 4 {
    return (1...40).allSatisfy { weighs(seq, $0) }
  }
  let remaining = 4 - seq.count
  let maximum = seq.isEmpty ? weight : seq[0]
  return (1...maximum).contains { x in
    remaining - 1 <= weight - x && weight <= x * remaining
      && hasSolution([x] + seq, weight - x)
  }
}

func isSolvable() -> Bool {
  return hasSolution([], 40)
}
