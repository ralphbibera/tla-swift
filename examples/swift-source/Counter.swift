var count: Int = 0

/// @always
func nonNegative() -> Bool { return count >= 0 }

/// @always
func atMostThree() -> Bool { return count <= 3 }

func increment() {
  if count >= 3 { return }
  count += 1
}

func decrement() {
  if count <= 0 { return }
  count -= 1
}
