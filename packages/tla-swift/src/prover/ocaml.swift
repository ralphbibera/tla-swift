indirect enum OcamlTerm {
  case number(Int)
  case bigint(Int64)
  case string(String)
  case array([OcamlTerm])
}

private func compareOcamlNames(_ left: String, _ right: String) -> Int {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  for (first, second) in zip(leftUnits, rightUnits) where first != second {
    return first < second ? -1 : 1
  }
  return leftUnits.count - rightUnits.count
}

func compareValues(_ left: OcamlTerm, _ right: OcamlTerm) -> Int {
  switch (left, right) {
  case (.number(let leftNumber), .number(let rightNumber)):
    return leftNumber - rightNumber
  case (.bigint(let leftNumber), .bigint(let rightNumber)):
    return leftNumber < rightNumber ? -1 : leftNumber > rightNumber ? 1 : 0
  case (.string(let leftName), .string(let rightName)):
    return compareOcamlNames(leftName, rightName)
  case (.array(let leftItems), .array(let rightItems)):
    for index in 0..<leftItems.count {
      if index >= rightItems.count { return 1 }
      let comparison = compareValues(leftItems[index], rightItems[index])
      if comparison != 0 { return comparison }
    }
    return leftItems.count - rightItems.count
  default:
    return 0
  }
}
