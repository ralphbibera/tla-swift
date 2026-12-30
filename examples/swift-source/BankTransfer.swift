var checking: Int = 2
var savings: Int = 2

func transferToSavings(amount: Int) {
  if checking < amount { return }
  checking -= amount
  savings += amount
}

func transferToChecking(amount: Int) {
  if savings < amount { return }
  savings -= amount
  checking += amount
}

/// @always
func keepsTotal() -> Bool {
  return checking + savings == 4
}

/// @always
func noOverdraft() -> Bool {
  return checking >= 0 && savings >= 0
}
