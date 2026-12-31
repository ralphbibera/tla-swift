struct SplitBank {
  private(set) var checking = 2
  private(set) var savings = 2
  private(set) var pendingAmount = 0
  private(set) var pendingTransfer = Transfer.checkingToSavings
  private(set) var isWithdrawn = false

  /// @range(1...2)
  mutating func begin(_ amount: Int, _ transfer: Transfer) {
    guard pendingAmount == 0 else { return }
    let available = transfer == .checkingToSavings ? checking : savings
    guard available >= amount else { return }
    pendingAmount = amount
    pendingTransfer = transfer
  }

  mutating func withdraw() {
    guard pendingAmount > 0, !isWithdrawn else { return }
    switch pendingTransfer {
    case .checkingToSavings: checking -= pendingAmount
    case .savingsToChecking: savings -= pendingAmount
    }
    isWithdrawn = true
  }

  mutating func deposit() {
    guard isWithdrawn else { return }
    switch pendingTransfer {
    case .checkingToSavings: savings += pendingAmount
    case .savingsToChecking: checking += pendingAmount
    }
    pendingAmount = 0
    isWithdrawn = false
  }
}

/// @refines AbstractBank.swift
func movesMoneyAtOnce(_ bank: SplitBank) -> AbstractBank {
  AbstractBank(checking: bank.checking, savings: bank.savings)
}
