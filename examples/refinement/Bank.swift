struct Bank {
  private(set) var checking = 2
  private(set) var savings = 2
  private(set) var pendingAmount = 0
  private(set) var pendingTransfer = Transfer.checkingToSavings

  /// @range(1...2)
  mutating func begin(_ amount: Int, _ transfer: Transfer) {
    guard pendingAmount == 0 else { return }
    let available = transfer == .checkingToSavings ? checking : savings
    guard available >= amount else { return }
    pendingAmount = amount
    pendingTransfer = transfer
  }

  mutating func cancel() { pendingAmount = 0 }

  mutating func commit() {
    switch pendingTransfer {
    case .checkingToSavings:
      checking -= pendingAmount
      savings += pendingAmount
    case .savingsToChecking:
      savings -= pendingAmount
      checking += pendingAmount
    }
    pendingAmount = 0
  }
}

/// @refines AbstractBank.swift
func movesMoneyAtOnce(_ bank: Bank) -> AbstractBank {
  AbstractBank(checking: bank.checking, savings: bank.savings)
}
