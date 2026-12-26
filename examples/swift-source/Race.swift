var value: Int = 0
var leftRead: Int = 0
var rightRead: Int = 0
var leftPending: Bool = false
var rightPending: Bool = false
var leftBegan: Bool = false
var rightBegan: Bool = false
var writes: Int = 0

/// @always
func writesReflectValue() -> Bool {
  return writes != 2 || value == 2
}

func beginLeft() {
  if leftBegan { return }
  leftBegan = true
  leftRead = value
  leftPending = true
}

func beginRight() {
  if rightBegan { return }
  rightBegan = true
  rightRead = value
  rightPending = true
}

func commitLeft() {
  if !leftPending { return }
  value = leftRead + 1
  leftPending = false
  writes += 1
}

func commitRight() {
  if !rightPending { return }
  value = rightRead + 1
  rightPending = false
  writes += 1
}
