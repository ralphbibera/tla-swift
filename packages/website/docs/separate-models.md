# Separate models

Keep rules in a separate Swift file when your existing code exposes the state and actions you want to check. See [Check your app code](/app-code).

Write a separate model when you need to choose exactly where two operations can overlap. Represent each intermediate value explicitly and make each possible step a function. The [race example](/finding-a-race) separates reads from writes.

A result for a separate model applies only to the behavior you encoded. Compare each action and guard with the implementation before drawing conclusions about your app.

## Check one Swift program against a simpler one

Write the behavior you want as a small Swift program, then check that a detailed program follows it. Put the simple program in its own file. This is `examples/refinement/AbstractBank.swift`, where money moves in one step:

```swift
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
```

In the detailed file, write a function that turns the detailed state into the abstract one, and put `/// @refines` with the path of the abstract file above it. The path is relative to the detailed file. `examples/refinement/SplitBank.swift` withdraws and deposits in two separate steps:

```swift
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
```

Pass only the detailed file. The checker compiles the abstract file with it:

```sh
tla examples/refinement/SplitBank.swift
```

It exits with status 13, because after `withdraw` the money is in neither account. No step of `AbstractBank` does that:

```text
state: SplitBank
actions: SplitBank.begin(_:_:), SplitBank.withdraw(), SplitBank.deposit()
rules: movesMoneyAtOnce
movesMoneyAtOnce: each step must be a step of AbstractBank.swift or change nothing there
actions of AbstractBank: AbstractBank.move(_:_:)
NOT COVERED by this result: the rules in AbstractBank.swift. Check that file on its own
NOT COVERED by this result: code in the module that calls SplitBank.init(checking:savings:pendingAmount:pendingTransfer:isWithdrawn:)
tla-swift calls 4 of the 5 functions that can make or change SplitBank: the lines above say why it calls none of the others
search: all reachable states, without a call bound
Starting... (2026-12-31 14:11:20)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-31 14:11:20.
Error: Action property movesMoneyAtOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
state = [ pendingAmount |-> 0,
  savings |-> 2,
  checking |-> 2,
  pendingTransfer |-> [t |-> "checkingToSavings"],
  isWithdrawn |-> FALSE ]

State 2: <begin(1,[t |-> "checkingToSavings"]) line 234, col 3 to line 235, col 21 of module Program>
state = [ pendingAmount |-> 1,
  savings |-> 2,
  checking |-> 2,
  pendingTransfer |-> [t |-> "checkingToSavings"],
  isWithdrawn |-> FALSE ]

State 3: <withdraw line 239, col 3 to line 240, col 21 of module Program>
state = [ pendingAmount |-> 1,
  savings |-> 2,
  checking |-> 1,
  pendingTransfer |-> [t |-> "checkingToSavings"],
  isWithdrawn |-> TRUE ]
```

`examples/refinement/Bank.swift` uses the same mapping but moves the money in one `commit` step. It exits with status 0:

```text
state: Bank
actions: Bank.begin(_:_:), Bank.cancel(), Bank.commit()
rules: movesMoneyAtOnce
movesMoneyAtOnce: each step must be a step of AbstractBank.swift or change nothing there
actions of AbstractBank: AbstractBank.move(_:_:)
NOT COVERED by this result: the rules in AbstractBank.swift. Check that file on its own
NOT COVERED by this result: code in the module that calls Bank.init(checking:savings:pendingAmount:pendingTransfer:)
tla-swift calls 4 of the 5 functions that can make or change Bank: the lines above say why it calls none of the others
search: all reachable states, without a call bound
...
Model checking completed. No error has been found.
...
145 states generated, 24 distinct states found, 0 states left on queue.
```

`begin` and `cancel` leave the mapped state unchanged, which is always allowed.

### What is checked

- Each first state must map to a first state of the abstract program. A failure names the rule with `_init` at the end.
- Each step must map to one call of an abstract action, or leave the abstract state unchanged. A step that needs two abstract calls fails.
- An abstract call that a `precondition` forbids is not an allowed step. Any other crash in an abstract action stops the check with an error.
- The detailed program is searched without a call bound, so `-calls` has no effect. A search that passes 10,000 distinct states stops with an error.
- The abstract program isn't searched. Its actions are tried from each mapped state, so no call bound applies to it and it may have infinitely many states. Its own rules aren't checked. Run `tla` on that file too.

### Bound the abstract arguments

The checker tries only some values of a type such as `Int`, `String` or an array. If an abstract action did that, a correct step with another value would be reported as wrong. The checker therefore refuses such an action until you say which values it allows with `@range`, `@values` or `@maxLength`. It tries every one of them. An abstract action can take `Bool`, an enum without payloads, and an `Optional`, a `Set`, a `Dictionary`, a tuple or an enum payload made of those without a tag.

The values you allow are part of the abstract program. Too few make a correct program fail, and every one of them is an allowed step.

The arguments of the detailed program are still sampled, as in every check. A wrong step that needs a value outside the sample isn't found, so bound those arguments with the values you care about. See [Types and bounds](/types-and-bounds).

### What is refused

The checker stops with an error, and never reports success, when:

- The mapping is async, throws, takes no state, or returns a type that the abstract file doesn't declare. A mapping that crashes for some state also fails the check.
- The abstract state is a class or generic, has no function that changes it, or has no init that sets its first value. An enum needs an `init()`.
- An abstract action or init is async, generic, uses a global variable, or can't be translated.
- An init of the abstract state takes a value the checker can only sample. Make an init that only the mapping uses `private` or `fileprivate`.
- The abstract file uses `@fair`, `@strongFair`, `@symmetric`, `@constraint` or `@view`, or the detailed file uses `@symmetric`.
- The detailed state uses classes, or global variables hold it.
- The abstract file is missing, is also passed on the command line, or refines the detailed file in turn.

To check against a TLA+ specification instead, see [Check Swift against a TLA+ specification](/temporal-properties).
