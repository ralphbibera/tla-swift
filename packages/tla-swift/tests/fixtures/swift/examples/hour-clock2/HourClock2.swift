enum Hour {
  case one, two, three, four, five, six, seven, eight, nine, ten, eleven, twelve
}

var hr: Hour

private func nextHour(_ hour: Hour) -> Hour {
  switch hour {
  case .one: return .two
  case .two: return .three
  case .three: return .four
  case .four: return .five
  case .five: return .six
  case .six: return .seven
  case .seven: return .eight
  case .eight: return .nine
  case .nine: return .ten
  case .ten: return .eleven
  case .eleven: return .twelve
  case .twelve: return .one
  }
}

func tick() {
  hr = nextHour(hr)
}

/// @always
func isHour() -> Bool {
  return true
}

/// @always
func ticksModulo12(before: (hr: Hour)) -> Bool {
  return hr == nextHour(before.hr)
}
