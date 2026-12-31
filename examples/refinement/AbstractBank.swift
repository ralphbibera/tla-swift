enum Transfer {
  case checkingToSavings, savingsToChecking
}

struct AbstractBank {
  var checking = 2
  var savings = 2

  /// @range(1...2)
  mutating func move(_ amount: Int, _ transfer: Transfer) {
    switch transfer {
    case .checkingToSavings:
      guard checking >= amount else { return }
      checking -= amount
      savings += amount
    case .savingsToChecking:
      guard savings >= amount else { return }
      savings -= amount
      checking += amount
    }
  }
}

/// @always
func neverOverdrawn(_ bank: AbstractBank) -> Bool {
  bank.checking >= 0 && bank.savings >= 0
}
