/// tla-ts src/typescript/spec/proof-branches.ts
import Foundation

struct ProofBranchDecision {
  let text: String
  let value: Bool
}

struct ProofBranch {
  let decisions: [ProofBranchDecision]
  let lines: [String]
  let forks: [Int]
}

private struct BranchLevel {
  let first: Int
  let level: Int
}

private struct BranchPosition {
  let line: Int
  let levels: [BranchLevel]
  let cases: [String]
}

private func isDigitUnit(_ unit: UInt16) -> Bool {
  unit >= 48 && unit <= 57
}

private func getStepNumber(_ branch: ProofBranch, _ line: Int) -> Int {
  guard line < branch.lines.count else { return 1 }
  for index in line..<branch.lines.count {
    let units = Array(branch.lines[index].utf16)
    if units.count >= 4 && units[0] == 60 && units[1] == 50 && units[2] == 62 {
      var end = 3
      while end < units.count && isDigitUnit(units[end]) { end += 1 }
      if end > 3 && end < units.count && units[end] == 46 {
        let digits = String(decoding: units[3..<end], as: UTF16.self)
        if let value = Int(digits) { return value }
      }
    }
  }
  return 1
}

private func replaceLabels(_ line: String, _ position: BranchPosition) -> String {
  let depth = position.levels.count
  let units = Array(line.utf16)
  var out = ""
  var index = 0
  while index < units.count {
    if units[index] == 60 && (index == 0 || units[index - 1] != 60) {
      var levelEnd = index + 1
      while levelEnd < units.count && isDigitUnit(units[levelEnd]) { levelEnd += 1 }
      if levelEnd > index + 1 && levelEnd < units.count && units[levelEnd] == 62 {
        var stepEnd = levelEnd + 1
        while stepEnd < units.count && isDigitUnit(units[stepEnd]) { stepEnd += 1 }
        let levelText = String(decoding: units[(index + 1)..<levelEnd], as: UTF16.self)
        let stepText = String(decoding: units[(levelEnd + 1)..<stepEnd], as: UTF16.self)
        let replacement: String
        if levelText == "0", let stepIndex = Int(stepText),
          stepIndex >= 1 && stepIndex <= position.cases.count
        {
          replacement = position.cases[stepIndex - 1]
        } else if levelText == "1" {
          replacement = "<1>\(stepText)"
        } else if levelText != "2" || stepText.isEmpty {
          let levelNum = Int(levelText) ?? 0
          replacement = "<\(levelNum + depth - 1)>\(stepText)"
        } else {
          let number = Int(stepText) ?? 0
          let mapped = position.levels.last(where: { $0.first <= number })?.level ?? 2
          replacement = "<\(mapped)>\(stepText)"
        }
        out += replacement
        index = stepEnd
        continue
      }
    }
    if let scalar = Unicode.Scalar(units[index]) {
      out.unicodeScalars.append(scalar)
    } else {
      out += String(decoding: [units[index]], as: UTF16.self)
    }
    index += 1
  }
  return out
}

private func writeLine(_ line: String, _ position: BranchPosition) -> String {
  let indent = String(repeating: "  ", count: max(0, position.levels.count - 1))
  return indent + replaceLabels(line, position)
}

private func findFork(_ branches: [ProofBranch], _ start: Int, _ limit: Int) -> Int {
  let first = branches[0].lines
  var fork = start
  guard start <= limit else { return fork }
  for line in start...limit {
    if line == limit || (line < first.count && first[line].hasPrefix("<")) {
      fork = line
    }
    if line < first.count
      && branches.contains(where: { line >= $0.lines.count || $0.lines[line] != first[line] })
    {
      return fork
    }
  }
  return fork
}

private func writeFrom(_ branches: [ProofBranch], _ position: BranchPosition) -> [String] {
  guard let first = branches.first else { return [] }
  if branches.count == 1 {
    guard position.line < first.lines.count else { return [] }
    return first.lines[position.line...].map { writeLine($0, position) }
  }
  let index = position.cases.count
  var minFork = Int.max
  for branch in branches where index < branch.forks.count {
    minFork = min(minFork, branch.forks[index])
  }
  if minFork == Int.max { minFork = first.lines.count }
  let fork = findFork(branches, position.line, minFork)
  let level = position.levels.count + 1
  let step = getStepNumber(first, fork)
  let labels = ["<\(level)>\(step)", "<\(level)>\(step + 1)"]
  let indent = String(repeating: "  ", count: max(0, level - 2))
  let text = first.decisions[index].text
  var output: [String] = []
  if position.line < fork {
    let end = min(fork, first.lines.count)
    for line in first.lines[position.line..<end] {
      output.append(writeLine(line, position))
    }
  }
  for (side, value) in [true, false].enumerated() {
    output.append("\(indent)\(labels[side]). CASE \(value ? "" : "~")(\(text))")
    let matching = branches.filter {
      index < $0.decisions.count && $0.decisions[index].value == value
    }
    let nextPosition = BranchPosition(
      line: fork,
      levels: position.levels + [BranchLevel(first: step, level: level + 1)],
      cases: position.cases + [labels[side]])
    output.append(contentsOf: writeFrom(matching, nextPosition))
  }
  output.append("\(indent)<\(level)> QED BY JsSMT, \(labels.joined(separator: ", ")), <1>0")
  return output
}

func writeBranches(_ branches: [ProofBranch]) -> [String] {
  writeFrom(branches, BranchPosition(line: 0, levels: [BranchLevel(first: 0, level: 2)], cases: []))
}
