struct Can {
  var black: Int
  var white: Int
}

var can: Can

private func beanCount() -> Int {
  return can.black + can.white
}

/// @fair
func pickSameColorWhite() {
  if beanCount() <= 1 || can.white < 2 { return }
  can.black += 1
  can.white -= 2
}

/// @fair
func pickSameColorBlack() {
  if beanCount() <= 1 || can.black < 2 { return }
  can.black -= 1
}

/// @fair
func pickDifferentColor() {
  if beanCount() <= 1 || can.black < 1 || can.white < 1 { return }
  can.black -= 1
}

func termination() {
  if beanCount() != 1 { return }
  can = can
}

/// @always
func monotonicDecrease(before: (can: Can)) -> Bool {
  return can.black + can.white < before.can.black + before.can.white
}

/// @eventually
func eventuallyTerminates() -> Bool {
  return beanCount() == 1
}

/// @always
func loopInvariant(before: (can: Can)) -> Bool {
  return (before.can.white % 2 == 0) == (can.white % 2 == 0)
}

/// @eventually
func terminationHypothesis() -> Bool {
  return can.white % 2 == 0 ? can.black == 1 && can.white == 0 : can.black == 0 && can.white == 1
}

/// @always
func typeInvariant() -> Bool {
  return can.black >= 0 && can.black <= 100 && can.white >= 0 && can.white <= 100
}
