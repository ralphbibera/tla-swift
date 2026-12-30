var totalDeposited: Int = 0
var totalWithdrawn: Int = 0

func deposit(amount: Int) {
  if amount <= 0 { return }
  totalDeposited += amount
}

func withdraw(amount: Int) {
  if amount <= 0 { return }
  if totalDeposited - totalWithdrawn < amount { return }
  totalWithdrawn += amount
}

/// @always
func nonNegativeBalance() -> Bool {
  return totalDeposited >= totalWithdrawn
}

/// @always
func totalsNonNegative() -> Bool {
  return totalDeposited >= 0 && totalWithdrawn >= 0
}
